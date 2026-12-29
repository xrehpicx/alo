package com.yapdictate.android.core

import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.ByteArrayInputStream
import java.io.File
import java.io.IOException
import java.net.HttpURLConnection
import java.net.InetAddress
import java.net.Proxy
import java.net.ProxySelector
import java.net.ServerSocket
import java.net.SocketAddress
import java.net.URI
import java.net.URL
import java.util.Collections
import kotlin.concurrent.thread

class LanHttpTest {
    private fun at(address: String) = InetAddress.getByName(address)
    private val ping = MacRequest("GET", "/v1/ping", connectTimeoutMs = 2_000, readTimeoutMs = 2_000)
    private val servers = mutableListOf<ServerSocket>()

    /** A Mac on this machine that gives everyone the same answer, and remembers what it was asked. */
    private inner class Mac(val answer: String) {
        val asked: MutableList<String> = Collections.synchronizedList(mutableListOf())
        private val socket = ServerSocket(0, 10, at("127.0.0.1")).also { servers += it }
        val port get() = socket.localPort

        init {
            thread(isDaemon = true) {
                while (true) {
                    val client = try { socket.accept() } catch (e: IOException) { return@thread }
                    client.use {
                        val reader = it.getInputStream().bufferedReader()
                        asked += reader.readLine().orEmpty()
                        while (!reader.readLine().isNullOrEmpty()) Unit
                        it.getOutputStream().write(answer.toByteArray())
                        it.getOutputStream().flush()
                    }
                }
            }
        }
    }
    private fun ok(body: String) = "HTTP/1.1 200 OK\r\nContent-Length: ${body.length}\r\nConnection: close\r\n\r\n$body"

    /** Notes where it was sent, and goes nowhere. */
    private class Noted(url: URL) : HttpURLConnection(url) {
        override fun connect() = Unit
        override fun disconnect() = Unit
        override fun usingProxy() = false
        override fun getResponseCode() = 200
        override fun getInputStream() = ByteArrayInputStream(ByteArray(0))
        override fun getHeaderFields() = emptyMap<String, List<String>>()
    }
    private val wifi = PhoneNetwork(isVpn = false, listOf(at("192.168.1.40"), at("fe80::40")))
    private val tailscale = PhoneNetwork(isVpn = true, listOf(at("100.90.1.2"), at("fd7a:115c:a1e0::1")))
    private fun noting(opened: MutableList<Noted>, over: PhoneNetwork? = wifi, resolve: (String) -> List<InetAddress>) =
        LanHttp(resolve, network = { over }, open = { url -> Noted(url).also { opened += it } })

    private val systemProxy = ProxySelector.getDefault()
    @After fun tidy() {
        ProxySelector.setDefault(systemProxy)
        servers.forEach { it.close() }
    }

    @Test fun aNameIsLookedUpOnceAndThatAddressIsUsed() {
        val mac = Mac(ok("the Mac"))
        var lookups = 0
        // Rebinding: a private address for whoever checks, a public one for whoever connects.
        val lan = LanHttp(resolve = { if (lookups++ == 0) listOf(at("127.0.0.1")) else listOf(at("203.0.113.9")) })
        assertEquals("the Mac", String(lan.send(ping, "rebound.example", mac.port).body))
        assertEquals(1, lookups)
        assertEquals(listOf("GET /v1/ping HTTP/1.1"), mac.asked)
    }

    @Test fun theConnectionIsToTheAddressAndKeepsTheName() {
        val opened = mutableListOf<Noted>()
        noting(opened) { listOf(at("192.168.1.17")) }.send(ping, "my-mac.local", 48391)
        val conn = opened.single()
        assertEquals("http://192.168.1.17:48391/v1/ping", conn.url.toString())
        assertEquals("my-mac.local:48391", conn.getRequestProperty("Host"))
        assertFalse(conn.instanceFollowRedirects)

        noting(opened) { listOf(at("fd00::17")) }.send(ping, "fd00::17", 48391)
        assertEquals("[fd00:0:0:0:0:0:0:17]", opened.last().url.host)
        assertEquals("[fd00::17]:48391", opened.last().getRequestProperty("Host"))
    }

    @Test fun aPublicAddressIsRefusedEvenOnThePhonesOwnNetwork() {
        val opened = mutableListOf<Noted>()
        // Every address this machine really has counts as on-link; none makes a public one all right.
        for (address in listOf("18.9.22.7", "203.0.113.9", "2001:db8::1", "0.0.0.0")) {
            val e = assertThrows(IllegalStateException::class.java) { noting(opened, over = tailscale) { listOf(at(address)) }.send(ping, "mac.example", 48391) }
            assertTrue(e.message, "isn't on your own network" in e.message!!)
        }
        assertEquals(0, opened.size)
        val source = File("src/main/java").walk().filter { it.extension == "kt" }.joinToString("\n") { it.readText() }
        assertFalse("onLink" in source || "interfaceAddresses" in source)
    }

    @Test fun aPublicAddressNextToAPrivateOneIsPassedOver() {
        val opened = mutableListOf<Noted>()
        noting(opened) { listOf(at("2001:db8::1"), at("fe80::1"), at("fd00::1"), at("192.168.1.17")) }.send(ping, "my-mac.local", 48391)
        assertEquals("192.168.1.17", opened.single().url.host)
    }

    @Test fun tailscaleNeedsItsVpn() {
        val opened = mutableListOf<Noted>()
        noting(opened, over = tailscale) { listOf(at("100.101.102.103")) }.send(ping, "100.101.102.103", 48391)
        assertEquals("100.101.102.103", opened.single().url.host)

        val others = mapOf(
            "Wi-Fi" to wifi,
            "a carrier that uses the same range" to PhoneNetwork(isVpn = false, listOf(at("100.72.3.4"))),
            "some other VPN" to PhoneNetwork(isVpn = true, listOf(at("10.8.0.2"))),
            "a VPN just outside the range" to PhoneNetwork(isVpn = true, listOf(at("100.63.255.255"), at("100.128.0.1"))),
            "a VPN with no address yet" to PhoneNetwork(isVpn = true, emptyList()),
            "no network" to null,
        )
        for ((what, network) in others) {
            val e = assertThrows(what, IllegalStateException::class.java) { noting(opened, over = network) { listOf(at("100.101.102.103")) }.send(ping, "100.101.102.103", 48391) }
            assertTrue(what, "Turn Tailscale on" in e.message!!)
        }
        assertThrows("nobody said", IllegalStateException::class.java) { LanHttp(resolve = { listOf(at("100.101.102.103")) }).locate("mac.tail1234.ts.net") }
        assertEquals(1, opened.size)
    }

    /** Switched off between two requests: the second one isn't let through on the first one's account. */
    @Test fun theVpnIsLookedAtEveryTime() {
        var over: PhoneNetwork? = tailscale
        val lan = LanHttp(resolve = { listOf(at("100.101.102.103")) }, network = { over })
        lan.locate("my-mac")
        over = wifi
        assertThrows(IllegalStateException::class.java) { lan.locate("my-mac") }
    }

    /** Only a phone has a ConnectivityManager, so this holds the question it's asked to the source. */
    @Test fun androidSaysWhatIsAVpnNotTheInterfacesName() {
        val source = File("src/main/java/com/yapdictate/android/core/LanHttp.kt").readText()
        val asked = source.substringAfter("fun activeNetwork(")
        for (part in listOf("manager.activeNetwork", "hasTransport(NetworkCapabilities.TRANSPORT_VPN)", "getLinkProperties(active)?.linkAddresses")) assertTrue(part, part in asked)
        assertFalse("NetworkInterface" in source || "\"tun" in source)
        assertTrue("network = { activeNetwork(context) }" in File("src/main/java/com/yapdictate/android/core/YapMacSyncClient.kt").readText())
    }

    @Test fun aProxySetOnThePhoneIsPassedBy() {
        val proxy = Mac(ok("the proxy"))
        val mac = Mac(ok("the Mac"))
        val consulted = mutableListOf<URI>()
        ProxySelector.setDefault(object : ProxySelector() {
            override fun select(uri: URI): List<Proxy> { consulted += uri; return listOf(Proxy(Proxy.Type.HTTP, java.net.InetSocketAddress("127.0.0.1", proxy.port))) }
            override fun connectFailed(uri: URI?, sa: SocketAddress?, e: IOException?) = Unit
        })
        val address = "http://127.0.0.1:${mac.port}/v1/ping"
        assertEquals("the trap works", "the proxy", URI(address).toURL().openStream().reader().readText())
        consulted.clear()

        assertEquals("the Mac", String(LanHttp().send(ping, "127.0.0.1", mac.port).body))
        assertEquals(emptyList<URI>(), consulted)
        assertEquals(1, proxy.asked.size)
    }

    @Test fun aRedirectIsAnAnswerNotAnOrder() {
        val elsewhere = Mac(ok("elsewhere"))
        val mac = Mac("HTTP/1.1 302 Found\r\nLocation: http://127.0.0.1:${elsewhere.port}/\r\nContent-Length: 0\r\nConnection: close\r\n\r\n")
        assertEquals(302, LanHttp().send(ping, "127.0.0.1", mac.port).status)
        assertEquals(emptyList<String>(), elsewhere.asked)
    }

    // ---------- answers that are too long ----------

    /** Answers with [head], then goes on for as long as anybody listens, up to [most]. */
    private inner class Endless(head: String, private val chunked: Boolean, private val most: Long = 64L * 1024 * 1024) {
        @Volatile var sent = 0L
        private val socket = ServerSocket(0, 10, at("127.0.0.1")).also { servers += it }
        val port get() = socket.localPort
        val talking = thread(isDaemon = true) {
            try {
                socket.accept().use { client ->
                    val reader = client.getInputStream().bufferedReader()
                    while (!reader.readLine().isNullOrEmpty()) Unit
                    val out = client.getOutputStream()
                    out.write("HTTP/1.1 $head\r\nConnection: close\r\n\r\n".toByteArray())
                    val some = ByteArray(8 * 1024) { 'x'.code.toByte() }
                    while (sent < most) {
                        if (chunked) out.write("2000\r\n".toByteArray())
                        out.write(some)
                        if (chunked) out.write("\r\n".toByteArray())
                        sent += some.size
                    }
                }
            } catch (e: IOException) { /* hung up on */ }
        }
    }
    private fun small(maxBytes: Int) = MacRequest("GET", "/v1/ping", connectTimeoutMs = 2_000, readTimeoutMs = 2_000, maxBytes = maxBytes)

    @Test fun anAnswerThatNeverEndsIsHungUpOn() {
        // Of a length it doesn't say, either way, and in what's sent along with a refusal too.
        for ((head, chunked) in listOf(
            "200 OK\r\nTransfer-Encoding: chunked" to true, "200 OK" to false,
            "500 Oops\r\nTransfer-Encoding: chunked" to true, "401 Unauthorized" to false,
        )) {
            val mac = Endless(head, chunked)
            assertThrows(head, AnswerTooLargeException::class.java) { LanHttp().send(small(100_000), "127.0.0.1", mac.port) }
            mac.talking.join(5_000)
            assertFalse("$head: hung up", mac.talking.isAlive)
            assertTrue("$head: ${mac.sent} bytes went out", mac.sent < 32L * 1024 * 1024)
        }
    }

    /** A connection that counts what's taken from it. */
    private class Counted(url: URL, private val status: Int, private val length: String?) : HttpURLConnection(url) {
        var opened = 0
        var taken = 0L
        var isOver = false
        private val body = object : java.io.InputStream() {
            override fun read(): Int { taken++; return 'x'.code }
            override fun read(b: ByteArray, off: Int, len: Int): Int { taken += len; return len }
        }
        override fun connect() = Unit
        override fun disconnect() { isOver = true }
        override fun usingProxy() = false
        override fun getResponseCode() = status
        override fun getInputStream() = body.also { opened++ }
        override fun getErrorStream() = body.also { opened++ }
        override fun getHeaderField(name: String?) = length.takeIf { name.equals("content-length", ignoreCase = true) }
        override fun getHeaderFields() = emptyMap<String, List<String>>()
    }
    private fun counted(request: MacRequest, status: Int, length: String?): Counted {
        lateinit var conn: Counted
        val lan = LanHttp(resolve = { listOf(at("192.168.1.17")) }, open = { url -> Counted(url, status, length).also { conn = it } })
        assertThrows("$status $length", AnswerTooLargeException::class.java) { lan.send(request, "my-mac.local", 48391) }
        assertTrue(conn.isOver)
        return conn
    }

    @Test fun oneThatSaysItsTooLongIsntRead() {
        for (status in listOf(200, 500)) {
            assertEquals(0, counted(small(1_000), status, "1001").opened)
            // More than an Int holds.
            assertEquals(0, counted(small(1_000), status, "5000000000").opened)
        }
        assertEquals("what's sealed is never longer", 0, counted(ping, 200, "${40 * 1024 * 1024 + 1}").opened)
    }

    @Test fun noMoreIsTakenThanMayBeKept() {
        for (length in listOf(null, "10", "not a number")) assertEquals(1_001, counted(small(1_000), 200, length).taken)
        // A refusal is a sentence, however long the answer might have been.
        assertEquals(64L * 1024 + 1, counted(ping, 503, null).taken)
    }

    @Test fun anAnswerOfJustTheLengthIsFine() {
        val mac = Mac(ok("x".repeat(1_000)))
        assertEquals(1_000, LanHttp().send(small(1_000), "127.0.0.1", mac.port).body.size)
        assertThrows(AnswerTooLargeException::class.java) { LanHttp().send(small(999), "127.0.0.1", mac.port) }
    }

    /** There's one door, and it's this one. */
    @Test fun nothingElseOpensAConnection() {
        val doors = File("src/main/java").walk().filter { it.extension == "kt" }
            .filter { Regex("""openConnection\(|openStream\(|HttpURLConnection""").containsMatchIn(it.readText()) }.map { it.name }.toList()
        assertEquals(listOf("LanHttp.kt"), doors)
    }
}

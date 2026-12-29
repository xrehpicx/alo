package com.yapdictate.android.core

import android.content.Context
import android.net.nsd.NsdManager
import android.net.nsd.NsdServiceInfo
import android.net.wifi.WifiManager
import android.os.Build
import com.yapdictate.android.BuildConfig
import com.yapdictate.android.yapper.MacTrouble
import com.yapdictate.android.yapper.YapperHandoff
import com.yapdictate.android.yapper.YapperPairing
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.sync.Semaphore
import kotlinx.coroutines.sync.withPermit
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import java.net.Inet4Address
import java.net.InetSocketAddress
import java.net.NetworkInterface
import java.net.Proxy
import java.net.Socket
import java.util.concurrent.Executors
import java.util.concurrent.ConcurrentHashMap
import kotlin.concurrent.thread
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException

// Wire-compatible with Yap macOS PhoneSyncServer.swift and iOS YapPeerSync.swift!
// Endpoints:
//   GET  /v1/ping
//   POST /v1/pair/challenge, /v1/pair/finish   (SealedPairing: neither the PIN nor the token is sent)
//   POST /v1/pair   (how a Mac from before that pairs: both cross the network in the clear)
//   POST /v1/sync   (sealed with the pairing's key, or Authorization: Bearer <token>)
//   POST /v1/paste  (the same)
// SealedTransport decides which: a Mac that can encrypt never gets anything else.

const val YAP_SYNC_SERVICE_TYPE = "_yap-sync._tcp."
const val YAP_SYNC_DEFAULT_PORT = 48391

/**
 * Which Yap this is, said with every request to a paired Mac. A Mac syncs nothing with one that
 * doesn't say, or that speaks an older version than it needs. The same numbers as
 * `YapSyncVersionGate` in `YapSyncVersionGate.swift`; names are lowercase.
 */
internal val SYNC_VERSION_HEADERS = mapOf(
    "x-yap-peer" to "android",
    "x-yap-app-version" to BuildConfig.VERSION_NAME,
    "x-yap-sync-version" to "2",
)

@Serializable
data class YapSyncPing(
    val app: String = "",
    val version: String = "1",
    val macName: String = "Mac",
    val pairingActive: Boolean = false,
    /** Paired phones may use its speech model, which is loaded and free. Left out by an older Mac. */
    val computeAvailable: Boolean = false
) {
    val isYap: Boolean get() = app.equals("yap", ignoreCase = true)
}

@Serializable
data class YapSyncPairRequest(
    val pin: String,
    val deviceName: String,
    val deviceId: String
)

@Serializable
data class YapSyncPairResponse(
    val token: String,
    val macName: String = "Mac",
    val host: String? = null,
    val port: Int? = null,
    val macId: String? = null,
    /** The Mac's lasting key. Only in an answer that came sealed. */
    val macE2EEPubKey: String? = null,
)

/** One of the two can only pair with the PIN and the token in the clear. You decide whether to. */
class PairingCantBeSealed(why: String) : Exception(why)

@Serializable
data class YapSyncDictationWire(
    val id: String,
    val text: String,
    val rawText: String,
    val createdAt: Double,
    val source: String,
    val wordCount: Int
)

@Serializable
data class YapSyncVocabularyWire(
    val id: String,
    val spoken: String,
    val replacement: String,
    val updatedAt: Double,
    val deleted: Boolean = false
)

@Serializable
data class YapSyncSnippetWire(
    val id: String,
    val trigger: String,
    val expansion: String,
    val updatedAt: Double,
    val deleted: Boolean = false
)

@Serializable
data class YapSyncAmbientTurnWire(
    val id: String,
    val speaker: String,
    val text: String,
    val timestamp: Double,
    val source: String
)

@Serializable
data class YapSyncPayload(
    val deviceId: String,
    val deviceName: String,
    val since: Double,
    val dictations: List<YapSyncDictationWire> = emptyList(),
    val vocabulary: List<YapSyncVocabularyWire> = emptyList(),
    val snippets: List<YapSyncSnippetWire> = emptyList(),
    /** Always empty: a Mac makes no use of what a phone heard, so it stays on this one. */
    val ambientTurns: List<YapSyncAmbientTurnWire> = emptyList()
)

@Serializable
data class YapSyncResponse(
    val deviceId: String = "",
    val deviceName: String = "",
    val since: Double = 0.0,
    val dictations: List<YapSyncDictationWire> = emptyList(),
    val vocabulary: List<YapSyncVocabularyWire> = emptyList(),
    val snippets: List<YapSyncSnippetWire> = emptyList(),
    val ambientTurns: List<YapSyncAmbientTurnWire> = emptyList(),
    val serverTime: Double = 0.0,
    val macName: String = "Mac"
)

@Serializable
data class YapMacPasteRequest(
    val id: String,
    val text: String,
    val rawText: String,
    val source: String,
    val deviceName: String
)

@Serializable
data class YapMacPasteResponse(
    val pasted: Boolean = false,
    val copied: Boolean = false,
    val reason: String? = null
)

data class DiscoveredMac(
    val serviceName: String,
    val host: String,
    val port: Int,
    val pairingActive: Boolean? = null,
)

/** Android 17+ silently drops LAN traffic from apps that lack ACCESS_LOCAL_NETWORK. */
const val LOCAL_NETWORK_PERMISSION = "android.permission.ACCESS_LOCAL_NETWORK"
internal const val LOCAL_NETWORK_BLOCKED =
    "Android is blocking alo from your Wi-Fi network. Allow \"Nearby devices\" for alo, then try again."

/** Whether reaching [host] counts as local-network access. VPN addresses (Tailscale) don't. */
fun isLocalNetworkHost(host: String): Boolean {
    val h = host.trim().trim('[', ']').lowercase()
    if (h == "localhost" || h.startsWith("127.")) return false
    if (h.endsWith(".local") || h.startsWith("fe80:") || h.startsWith("fd") && ':' in h) return true
    val o = h.split('.').map { it.toIntOrNull() ?: return false }
    if (o.size != 4) return false
    return o[0] == 10 || (o[0] == 172 && o[1] in 16..31) || (o[0] == 192 && o[1] == 168) || (o[0] == 169 && o[1] == 254)
}

@Serializable
private data class MacVoicesAnswer(val records: List<MacVoiceRecord>)
/** The Mac merges what it's sent with what it has, so an empty list changes nothing there. */
private const val VOICES_PLEASE = """{"records":[],"selfProfiles":true}"""

@Serializable
private data class YapSyncErrorBody(val error: String = "")

sealed interface SyncActivity {
    data object Idle : SyncActivity
    data object Syncing : SyncActivity
    data class Failed(val message: String) : SyncActivity
}

sealed interface DiscoveryStatus {
    data object Idle : DiscoveryStatus
    data object Scanning : DiscoveryStatus
    data object FinishedEmpty : DiscoveryStatus
    data class Error(val message: String) : DiscoveryStatus
}

class YapMacSyncClient(
    private val context: Context,
    private val repository: YapRepository
) {
    private val json = Json {
        ignoreUnknownKeys = true
        encodeDefaults = true
    }

    private val nsdManager by lazy {
        context.applicationContext.getSystemService(Context.NSD_SERVICE) as NsdManager
    }

    private val _discovered = MutableStateFlow<List<DiscoveredMac>>(emptyList())
    val discovered: StateFlow<List<DiscoveredMac>> = _discovered.asStateFlow()

    private val _discoveryStatus = MutableStateFlow<DiscoveryStatus>(DiscoveryStatus.Idle)
    val discoveryStatus: StateFlow<DiscoveryStatus> = _discoveryStatus.asStateFlow()

    private val _activity = MutableStateFlow<SyncActivity>(SyncActivity.Idle)
    val activity: StateFlow<SyncActivity> = _activity.asStateFlow()

    private var discoveryListener: NsdManager.DiscoveryListener? = null
    private var multicastLock: WifiManager.MulticastLock? = null
    private val nsdExecutor = Executors.newSingleThreadExecutor()
    private val serviceCallbacks = mutableListOf<Any>()

    val deviceName: String
        get() = "${Build.MANUFACTURER} ${Build.MODEL}".trim().ifBlank { "Android" }

    val hasLocalNetworkAccess: Boolean
        get() = Build.VERSION.SDK_INT < 37 ||
            context.checkSelfPermission(LOCAL_NETWORK_PERMISSION) == android.content.pm.PackageManager.PERMISSION_GRANTED

    fun parseHostAndPort(raw: String): Pair<String, Int>? {
        val cleaned = raw.trim()
            .removePrefix("http://")
            .removePrefix("https://")
            .substringBefore("/")
        if (cleaned.isBlank()) return null
        val idx = cleaned.lastIndexOf(':')
        return if (idx > 0 && cleaned.indexOf(':') == idx) {
            val host = cleaned.substring(0, idx).trim()
            val port = cleaned.substring(idx + 1).trim().toIntOrNull() ?: return null
            if (host.isBlank() || port !in 1..65535) null else host to port
        } else {
            cleaned to YAP_SYNC_DEFAULT_PORT
        }
    }

    fun startDiscovery() {
        if (discoveryListener != null) return
        _discoveryStatus.value = DiscoveryStatus.Scanning
        runCatching {
            val wm = context.applicationContext.getSystemService(Context.WIFI_SERVICE) as? WifiManager
            multicastLock = wm?.createMulticastLock("yap-sync-mdns")?.apply {
                setReferenceCounted(false)
                acquire()
            }
        }
        val listener = object : NsdManager.DiscoveryListener {
            override fun onDiscoveryStarted(regType: String) {}
            override fun onServiceFound(service: NsdServiceInfo) {
                if (!service.serviceType.contains("_yap-sync")) return
                if (Build.VERSION.SDK_INT >= 34) {
                    val cb = object : NsdManager.ServiceInfoCallback {
                        override fun onServiceInfoCallbackRegistrationFailed(errorCode: Int) {}
                        override fun onServiceUpdated(info: NsdServiceInfo) {
                            val addrs = info.hostAddresses.filter { !it.isLoopbackAddress && placeOf(it) != SyncPlace.Public }
                            val best = addrs.firstOrNull { it is Inet4Address } ?: addrs.firstOrNull() ?: return
                            val host = best.hostAddress?.substringBefore('%') ?: return
                            val port = info.port.takeIf { it > 0 } ?: YAP_SYNC_DEFAULT_PORT
                            upsertDiscovered(DiscoveredMac(info.serviceName, host, port))
                        }
                        override fun onServiceLost() {
                            _discovered.value = _discovered.value.filterNot { it.serviceName == service.serviceName }
                        }
                        override fun onServiceInfoCallbackUnregistered() {}
                    }
                    serviceCallbacks += cb
                    runCatching { nsdManager.registerServiceInfoCallback(service, nsdExecutor, cb) }
                } else {
                    @Suppress("DEPRECATION")
                    nsdManager.resolveService(service, object : NsdManager.ResolveListener {
                        override fun onResolveFailed(serviceInfo: NsdServiceInfo, errorCode: Int) {}
                        override fun onServiceResolved(serviceInfo: NsdServiceInfo) {
                            @Suppress("DEPRECATION")
                            val host = serviceInfo.host?.hostAddress?.substringBefore('%') ?: return
                            val port = serviceInfo.port.takeIf { it > 0 } ?: YAP_SYNC_DEFAULT_PORT
                            upsertDiscovered(DiscoveredMac(serviceInfo.serviceName, host, port))
                        }
                    })
                }
            }

            override fun onServiceLost(service: NsdServiceInfo) {
                _discovered.value = _discovered.value.filterNot { it.serviceName == service.serviceName }
            }

            override fun onDiscoveryStopped(serviceType: String) {}
            override fun onStartDiscoveryFailed(serviceType: String, errorCode: Int) {
                stopDiscovery()
            }

            override fun onStopDiscoveryFailed(serviceType: String, errorCode: Int) {
                discoveryListener = null
            }
        }
        discoveryListener = listener
        runCatching {
            nsdManager.discoverServices(YAP_SYNC_SERVICE_TYPE, NsdManager.PROTOCOL_DNS_SD, listener)
        }
    }

    /**
     * Active LAN sweep on the current Wi-Fi /24 subnet for port 48391.
     * Bypasses mDNS / Android 17 NSD picker quirks and returns live Mac name + pairing status.
     */
    suspend fun scanWifiForMacs(): List<DiscoveredMac> = withContext(Dispatchers.IO) {
        if (!hasLocalNetworkAccess) {
            _discoveryStatus.value = DiscoveryStatus.Error(LOCAL_NETWORK_BLOCKED)
            return@withContext emptyList()
        }
        _discoveryStatus.value = DiscoveryStatus.Scanning
        _discovered.value = emptyList()
        val localIp = localWifiIpv4()
        if (localIp == null) {
            _discoveryStatus.value = DiscoveryStatus.Error("Not connected to Wi-Fi — enter your Mac's Tailscale or LAN IP manually.")
            return@withContext _discovered.value
        }
        val prefix = localIp.substringBeforeLast('.')
        val selfOctet = localIp.substringAfterLast('.').toIntOrNull() ?: -1
        val sem = Semaphore(48)
        val found = coroutineScope {
            (1..254).filter { it != selfOctet }.map { lastOctet ->
                async {
                    sem.withPermit {
                        val candidate = "$prefix.$lastOctet"
                        if (!isPortOpen(candidate, YAP_SYNC_DEFAULT_PORT, timeoutMs = 240)) return@withPermit null
                        val ping = runCatching {
                            val ping = MacRequest("GET", SealedTransport.PING_PATH, connectTimeoutMs = 900, readTimeoutMs = 1_500, maxBytes = SealedTransport.SMALL_ANSWER)
                            json.decodeFromString<YapSyncPing>(textOf(http(ping, candidate, YAP_SYNC_DEFAULT_PORT)))
                        }.getOrNull() ?: return@withPermit null
                        if (!ping.isYap) return@withPermit null
                        DiscoveredMac(
                            serviceName = ping.macName.ifBlank { "Mac" },
                            host = candidate,
                            port = YAP_SYNC_DEFAULT_PORT,
                            pairingActive = ping.pairingActive,
                        )
                    }
                }
            }.awaitAll().filterNotNull()
        }
        found.forEach(::upsertDiscovered)
        if (_discovered.value.isEmpty()) {
            _discoveryStatus.value = DiscoveryStatus.FinishedEmpty
        } else {
            _discoveryStatus.value = DiscoveryStatus.Idle
        }
        _discovered.value
    }

    private fun upsertDiscovered(mac: DiscoveredMac) {
        val current = _discovered.value.filterNot { it.host == mac.host && it.port == mac.port }
        _discovered.value = current + mac
        _discoveryStatus.value = DiscoveryStatus.Idle
    }

    private fun isPortOpen(host: String, port: Int, timeoutMs: Int): Boolean = runCatching {
        Socket(Proxy.NO_PROXY).use { s ->
            s.connect(InetSocketAddress(lan.locate(host), port), timeoutMs)
            true
        }
    }.getOrDefault(false)

    private fun localWifiIpv4(): String? = runCatching {
        val interfaces = NetworkInterface.getNetworkInterfaces()?.toList().orEmpty()
        val preferred = interfaces.sortedBy { if (it.name.startsWith("wlan")) 0 else 1 }
        for (iface in preferred) {
            if (!iface.isUp || iface.isLoopback) continue
            for (addr in iface.inetAddresses.toList()) {
                if (addr is Inet4Address && !addr.isLoopbackAddress && addr.isSiteLocalAddress) {
                    return@runCatching addr.hostAddress
                }
            }
        }
        null
    }.getOrNull()

    fun stopDiscovery() {
        val listener = discoveryListener
        discoveryListener = null
        if (listener != null) {
            runCatching { nsdManager.stopServiceDiscovery(listener) }
        }
        if (Build.VERSION.SDK_INT >= 34) {
            serviceCallbacks.forEach { cb ->
                runCatching { nsdManager.unregisterServiceInfoCallback(cb as NsdManager.ServiceInfoCallback) }
            }
            serviceCallbacks.clear()
        }
        runCatching { multicastLock?.release() }
        multicastLock = null
        if (_discoveryStatus.value == DiscoveryStatus.Scanning) {
            _discoveryStatus.value = DiscoveryStatus.Idle
        }
    }

    suspend fun ping(host: String, port: Int = YAP_SYNC_DEFAULT_PORT): Result<YapSyncPing> =
        withContext(Dispatchers.IO) {
            runCatching {
                val answer = transport.sendOpen(MacRequest("GET", SealedTransport.PING_PATH, maxBytes = SealedTransport.SMALL_ANSWER), host, port)
                val ping = json.decodeFromString<YapSyncPing>(textOf(answer))
                require(ping.isYap) { "Host is not running alo." }
                ping
            }
        }

    /**
     * Pairs with the Mac at [host] without sending it the PIN: the Mac shows that it knows it, then
     * this phone does, and the token comes back sealed. When this returns, the pairing is already
     * held to encryption.
     *
     * [confirm] is shown the four digits your Mac shows too, and says whether they're the same.
     * Nothing the Mac sent is used before that. [inTheClear] pairs with an older Mac the way it
     * knows, and is only for when you've said so: anyone on the network can say they're an old Mac.
     */
    suspend fun pair(
        host: String,
        port: Int,
        pin: String,
        inTheClear: Boolean = false,
        confirm: suspend (matchCode: String) -> Boolean = { false },
    ): Result<YapSyncPairResponse> {
        val digits = pin.filter { it.isDigit() }.take(6)
        return try {
            Result.success(if (inTheClear) pairInTheClear(host, port, digits) else pairSealed(host, port, digits, confirm))
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            Result.failure(e)
        }
    }

    private suspend fun pairSealed(host: String, port: Int, pin: String, confirm: suspend (String) -> Boolean): YapSyncPairResponse {
        if (!SealedPairing.PrivateKey.isSupported) throw PairingCantBeSealed(SealedPairingClient.OLDER_PHONE)
        val state = repository.syncState.value
        val identity = state.identityKey?.let(SealedPairing.PrivateKey::decoded) ?: SealedPairing.PrivateKey().also { new ->
            check(repository.savePairing { it.copy(identityKey = new.encoded()) }) { "Could not save the pairing key." }
        }
        val paired = SealedPairingClient { request -> transport.sendOpen(request, host, port) }
            .pair(identity, pin, state.deviceId, deviceName, confirm)
        val saved = repository.savePairing {
            it.copy(
                macName = paired.macName, host = host, port = port, token = paired.token,
                // From the start: there's no way to use this token but sealed.
                sealedKey = SealedSync.Keys(paired.token).name, macPublicKey = paired.macE2EEPubKey,
                lastSyncedAtSeconds = null, lastErrorMessage = null,
            )
        }
        if (!saved) throw MacSyncException("alo couldn't save the pairing. Check this phone's free storage, then pair again.")
        return paired
    }

    /** As a Mac from before knows it: the PIN goes out and the token comes back for anyone to read. */
    private suspend fun pairInTheClear(host: String, port: Int, pin: String): YapSyncPairResponse = withContext(Dispatchers.IO) {
        // No network of yours, just whoever is close by.
        if (lan.locate(host).isLinkLocalAddress) throw MacSyncException("alo only pairs without encryption on your own Wi-Fi or Tailscale. Update alo on your Mac to pair with it here.")
        val req = YapSyncPairRequest(pin = pin, deviceName = deviceName, deviceId = repository.syncState.value.deviceId)
        val answer = transport.sendOpen(MacRequest("POST", "/v1/pair", json.encodeToString(req).toByteArray(), maxBytes = SealedTransport.SMALL_ANSWER), host, port)
        val resp = json.decodeFromString<YapSyncPairResponse>(textOf(answer, refused = SealedPairingClient.WRONG_PIN))
        val saved = repository.savePairing {
            it.copy(
                macName = resp.macName,
                // The address that just worked. The Mac may report a different one (e.g. Tailscale).
                host = host,
                port = port,
                token = resp.token,
                sealedKey = null,
                macPublicKey = null,
                lastSyncedAtSeconds = null,
                lastErrorMessage = null
            )
        }
        check(saved) { "Could not save the pairing." }
        resp
    }

    /** Fetches what's new without a word of it on screen, whether it works or not. True if the Mac answered. */
    suspend fun syncQuietly(): Boolean = if (_activity.value == SyncActivity.Syncing) false else sync(full = false, quiet = true).isSuccess

    /**
     * Whose voices the Mac knows, by name. Nothing about this phone's people or chats is said to it:
     * the list it's sent is empty. Only asked when both of you encrypt.
     */
    internal suspend fun voices(): Result<List<MacVoiceRecord>> = withContext(Dispatchers.IO) {
        runCatching {
            val state = repository.syncState.value
            check(state.isSealed) { "Your Mac doesn't encrypt yet." }
            val request = MacRequest("POST", "/v1/sync/voiceprints", VOICES_PLEASE.toByteArray(), SYNC_VERSION_HEADERS, readTimeoutMs = 10_000)
            json.decodeFromString<MacVoicesAnswer>(textOf(transport.send(request, checkNotNull(state.token), checkNotNull(state.host), state.port))).records
        }
    }

    /** The keys an alo ID is sealed with, where this pairing has proved them both. */
    internal fun idPairing(): YapperPairing {
        val state = repository.syncState.value
        if (!state.isPaired) throw MacTrouble(MacTrouble.Kind.NOT_PAIRED)
        val phone = state.identityKey?.let(SealedPairing.PrivateKey::decoded)
        val mac = state.macPublicKey?.let { runCatching { java.util.Base64.getDecoder().decode(it) }.getOrNull() }?.takeIf { it.size == 32 }
        if (!state.isSealed || phone == null || mac == null) throw MacTrouble(MacTrouble.Kind.PAIR_AGAIN)
        return YapperPairing(phone, mac)
    }

    /** Asks the Mac about an alo ID. Never but sealed. Cancelling hangs up, so that the Mac takes its question back. */
    internal suspend fun handOff(body: String, timeoutMs: Int): MacAnswer = suspendCancellableCoroutine { waiting ->
        val call = MacCall()
        waiting.invokeOnCancellation { thread(name = "yap-hang-up", isDaemon = true) { call.cancel() } }
        thread(name = "yap-id", isDaemon = true) {
            val answer = runCatching {
                val state = repository.syncState.value
                val token = checkNotNull(state.token)
                if (!transport.mustSeal(token)) throw MacTrouble(MacTrouble.Kind.PAIR_AGAIN)
                try {
                    transport.send(MacRequest("POST", YapperHandoff.PATH, body.toByteArray(), SYNC_VERSION_HEADERS, readTimeoutMs = timeoutMs, call = call), token, checkNotNull(state.host), state.port)
                } catch (e: MacSyncException) {
                    throw MacTrouble(MacTrouble.Kind.FAILED, e.message.orEmpty())
                } catch (e: java.io.IOException) {
                    throw MacTrouble(MacTrouble.Kind.FAILED, "Your Mac didn't answer. Open alo on it, on the same Wi-Fi, and try again.")
                } catch (e: IllegalStateException) {
                    throw MacTrouble(MacTrouble.Kind.FAILED, e.message ?: MacTrouble.Kind.FAILED.words)
                }
            }
            answer.fold({ waiting.resume(it) }, { waiting.resumeWithException(it) })
        }
    }

    // Transport may negotiate or retry before sending the payload. Check the original
    // permission at each HTTP attempt and let a lock interrupt an open socket.
    private val pending = ConcurrentHashMap<MacCall, () -> Boolean>()

    internal fun cancelPending() {
        pending.keys.forEach { it.cancel() }
    }

    private fun sendChecked(path: String, bytes: ByteArray, token: String, host: String, port: Int, allowed: () -> Boolean): MacAnswer {
        val call = MacCall()
        pending[call] = allowed
        try {
            check(allowed()) { "Privacy Lock is on" }
            val request = MacRequest("POST", path, bytes, SYNC_VERSION_HEADERS, call = call)
            return transport.send(request, token, host, port).also { check(allowed()) { "Privacy Lock is on" } }
        } finally {
            pending.remove(call)
        }
    }

    suspend fun syncNow(full: Boolean = false): Result<YapSyncResponse> = sync(full, quiet = false)

    private suspend fun sync(full: Boolean, quiet: Boolean): Result<YapSyncResponse> {
        val pass = repository.openCapture() ?: return Result.failure(IllegalStateException("Privacy Lock is on"))
        return withContext(Dispatchers.IO) {
            val state = repository.syncState.value
            val host = state.host
            val token = state.token
            if (host.isNullOrBlank() || token.isNullOrBlank()) {
                return@withContext Result.failure(IllegalStateException("Not paired with a Mac."))
            }
            if (!quiet) _activity.value = SyncActivity.Syncing
            val result = runCatching {
                check(pass.isOpen) { "Privacy Lock is on" }
                val settings = repository.settings.value
                val payload = YapSyncPayload(
                    deviceId = state.deviceId,
                    deviceName = deviceName,
                    since = if (full) 0.0 else (state.lastSyncedAtSeconds ?: 0.0),
                    dictations = repository.history.value.map {
                        YapSyncDictationWire(
                            id = it.id,
                            text = it.formattedText,
                            rawText = it.rawText,
                            createdAt = it.createdAtMillis / 1000.0,
                            source = it.source.wireValue,
                            wordCount = it.wordCount
                        )
                    },
                    vocabulary = settings.vocabulary.map {
                        YapSyncVocabularyWire(
                            id = it.id,
                            spoken = it.spokenForm,
                            replacement = it.replacement,
                            updatedAt = it.updatedAtSeconds,
                            deleted = it.isDeleted
                        )
                    },
                    snippets = settings.snippets.map {
                        YapSyncSnippetWire(
                            id = it.id,
                            trigger = it.trigger,
                            expansion = it.expansion,
                            updatedAt = it.updatedAtSeconds,
                            deleted = it.isDeleted
                        )
                    }
                )
                val answer = sendChecked("/v1/sync", json.encodeToString(payload).toByteArray(), token, host, state.port) { pass.isOpen }
                val resp = json.decodeFromString<YapSyncResponse>(textOf(answer))
                pass.keep {
                    check(repository.syncState.value.token == token) { "Pairing changed" }
                    repository.mergeSyncResponse(resp)
                    resp
                } ?: error("Privacy Lock is on")
            }
            if (!pass.isOpen) {
                if (!quiet) _activity.value = SyncActivity.Idle
                return@withContext Result.failure(IllegalStateException("Privacy Lock is on"))
            }
            // It did work, so what went wrong before is over.
            if (quiet) { if (result.isSuccess && _activity.value is SyncActivity.Failed) _activity.value = SyncActivity.Idle }
            else _activity.value = result.fold(
                onSuccess = { SyncActivity.Idle },
                onFailure = { err ->
                    val msg = err.message ?: "Couldn't reach Mac"
                    pass.keep { repository.updateSyncState { it.copy(lastErrorMessage = msg) } }
                    SyncActivity.Failed(msg)
                }
            )
            result
        }
    }

    suspend fun pasteToMac(item: YapDictationItem): Result<YapMacPasteResponse> {
        val generation = repository.timesLocked
        fun allowed() = generation == repository.timesLocked && (!repository.isPrivacyLocked() || repository.settings.value.macWhileLocked)
        if (!allowed()) return Result.failure(IllegalStateException("Privacy Lock is on"))
        return withContext(Dispatchers.IO) {
            if (!allowed()) return@withContext Result.failure(IllegalStateException("Privacy Lock is on"))
            val state = repository.syncState.value
            val host = state.host
            val token = state.token
            if (host.isNullOrBlank() || token.isNullOrBlank()) {
                return@withContext Result.failure(IllegalStateException("Not paired"))
            }
            runCatching {
                val req = YapMacPasteRequest(
                    id = item.id,
                    text = item.formattedText,
                    rawText = item.rawText,
                    source = item.source.wireValue,
                    deviceName = deviceName
                )
                val answer = sendChecked("/v1/paste", json.encodeToString(req).toByteArray(), token, host, state.port, ::allowed)
                json.decodeFromString<YapMacPasteResponse>(textOf(answer))
            }
        }
    }

    /** Whether the paired Mac would read a dictation for this phone right now. Blocking. */
    internal fun canDictate(): Boolean {
        val state = repository.syncState.value
        val host = state.host?.takeIf { state.isPaired } ?: return false
        return runCatching {
            val ping = MacRequest("GET", SealedTransport.PING_PATH, connectTimeoutMs = 800, readTimeoutMs = 1_200, maxBytes = SealedTransport.SMALL_ANSWER)
            json.decodeFromString<YapSyncPing>(textOf(transport.sendOpen(ping, host, state.port))).run { isYap && computeAvailable }
        }.getOrDefault(false)
    }

    /** Ask the paired Mac something and wait for the answer. Blocking. */
    internal fun ask(path: String, body: String, timeoutMs: Int): String {
        val state = repository.syncState.value
        val token = checkNotNull(state.token) { "Not paired with a Mac." }
        val host = checkNotNull(state.host) { "Not paired with a Mac." }
        val request = MacRequest("POST", path, body.toByteArray(), SYNC_VERSION_HEADERS, connectTimeoutMs = 1_500, readTimeoutMs = timeoutMs)
        return textOf(transport.send(request, token, host, state.port))
    }

    /** The Mac moved to a new address on this Wi-Fi: point at it again without re-pairing. */
    suspend fun findPairedMacAgain(): Boolean {
        val name = repository.syncState.value.macName ?: return false
        val mac = scanWifiForMacs().firstOrNull { it.serviceName == name } ?: return false
        repository.updateSyncState { it.copy(host = mac.host, port = mac.port, lastErrorMessage = null) }
        return syncNow().isSuccess
    }

    fun unpair() {
        repository.updateSyncState {
            it.copy(
                macName = null,
                host = null,
                token = null,
                sealedKey = null,
                macPublicKey = null,
                lastSyncedAtSeconds = null,
                lastErrorMessage = null
            )
        }
        _activity.value = SyncActivity.Idle
    }

    // ---------- the wire ----------

    private val transport = SealedTransport(
        http = { request, host, port -> http(request, host, port) },
        pins = object : SealPins {
            override fun has(keyName: String) = repository.syncState.value.sealedKey == keyName
            override fun keep(keyName: String) {
                val token = repository.syncState.value.token ?: return
                // Paired again in the meantime: this key is history.
                if (SealedSync.Keys(token).name != keyName) return
                if (!repository.keepSealed(token, keyName)) {
                    throw MacSyncException("alo couldn't save that your Mac encrypts, so nothing was sent. Check this phone's free storage.")
                }
            }
        }
    )

    private val lan = LanHttp(
        network = { activeNetwork(context) },
        mayReach = { hasLocalNetworkAccess || !isLocalNetworkHost(it.hostAddress.orEmpty()) },
    )

    private fun http(request: MacRequest, host: String, port: Int): MacAnswer {
        // Without it, looking up a .local name fails before the address is known.
        check(hasLocalNetworkAccess || !isLocalNetworkHost(host)) { LOCAL_NETWORK_BLOCKED }
        request.call?.let { check(pending[it]?.invoke() != false) { "Privacy Lock is on" } }
        return lan.send(request, host, port)
    }

    /** What the Mac answered, or why it wouldn't. */
    private fun textOf(answer: MacAnswer, refused: String = "Your Mac no longer knows this phone. Unpair here, then pair again."): String {
        val text = String(answer.body, Charsets.UTF_8)
        if (answer.status in 200..299) return text
        val said = runCatching { json.decodeFromString<YapSyncErrorBody>(text).error }.getOrNull()?.takeIf { it.isNotBlank() && it != "Unauthorized" }
        throw IllegalStateException(
            said ?: when (answer.status) {
                401 -> refused
                403 -> "Pairing isn't active on your Mac — click Pair iPhone first."
                else -> "Mac returned HTTP ${answer.status}"
            }
        )
    }
}

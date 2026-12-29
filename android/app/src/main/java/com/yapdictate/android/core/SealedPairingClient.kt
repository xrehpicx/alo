package com.yapdictate.android.core

import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable
import kotlinx.serialization.SerializationException
import kotlinx.serialization.decodeFromString
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import kotlin.concurrent.thread
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException

/** Takes a pairing through its two requests ([SealedPairing]), and asks you about the four digits in between. */
internal class SealedPairingClient(private val send: (MacRequest) -> MacAnswer) {
    private val json = Json { ignoreUnknownKeys = true; encodeDefaults = true }

    suspend fun pair(
        identity: SealedPairing.PrivateKey,
        pin: String,
        deviceId: String,
        deviceName: String,
        confirm: suspend (matchCode: String) -> Boolean,
    ): YapSyncPairResponse {
        val phone = SealedPairing.Phone(identity)
        val challenged = ask(SealedPairing.CHALLENGE_PATH, json.encodeToString(phone.request), timeoutMs = 8_000)
        if (challenged.status == 404 || challenged.status == 405) throw PairingCantBeSealed(SealedPairingClient.OLDER_MAC)
        accept(challenged)
        val mac = try {
            val answer = decode<SealedPairing.ChallengeResponse>(challenged.body)
            withContext(Dispatchers.Default) { phone.verify(answer, pin) }
        } catch (e: SealedPairing.NotAuthentic) {
            // A mistyped PIN, or something that isn't your Mac. It learned neither the PIN nor who this is.
            throw MacSyncException(WRONG_PIN)
        } catch (e: SealedPairing.Malformed) {
            throw MacSyncException(NOT_AN_ANSWER)
        }

        val finish = json.encodeToString(mac.finish(deviceId, deviceName))
        // Asked here while the Mac asks there. A no on either side ends it on both: the connection
        // closes, and the Mac takes its question back.
        val finished = coroutineScope {
            // Under way before you're asked. If the Mac says no while you're still looking, that ends the question.
            val answer = async(start = CoroutineStart.UNDISPATCHED) { ask(SealedPairing.FINISH_PATH, finish, timeoutMs = APPROVAL_MS).also(::accept) }
            if (!confirm(mac.matchCode)) throw MacSyncException(DECLINED_HERE)
            answer.await()
        }
        val paired = try {
            decode<YapSyncPairResponse>(mac.open(decode(finished.body)))
        } catch (e: SealedPairing.NotAuthentic) {
            throw MacSyncException(SealedTransport.NOT_BELIEVED)
        } catch (e: SealedPairing.Malformed) {
            throw MacSyncException(NOT_AN_ANSWER)
        }
        if (paired.token.isBlank() || paired.macId.orEmpty() != mac.macId || paired.macE2EEPubKey != mac.publicKey) {
            throw MacSyncException(SealedTransport.NOT_BELIEVED)
        }
        return paired
    }

    /** One request. Cancelling hangs up, so that the Mac stops waiting for an answer as well. */
    private suspend fun ask(path: String, body: String, timeoutMs: Int): MacAnswer = suspendCancellableCoroutine { waiting ->
        val call = MacCall()
        // Not on the thread that cancels, which may be the screen's.
        waiting.invokeOnCancellation { thread(name = "yap-hang-up", isDaemon = true) { call.cancel() } }
        thread(name = "yap-pairing", isDaemon = true) {
            val answer = runCatching { send(MacRequest("POST", path, body.toByteArray(), readTimeoutMs = timeoutMs, call = call, maxBytes = SealedTransport.SMALL_ANSWER)) }
            answer.fold({ waiting.resume(it) }, { waiting.resumeWithException(it) })
        }
    }

    /** Throws, in words, unless the Mac did what it was asked. */
    private fun accept(answer: MacAnswer) {
        if (answer.status in 200..299) return
        val said = runCatching { json.decodeFromString<Refusal>(String(answer.body)).error }.getOrNull().orEmpty()
        throw MacSyncException(
            when (answer.status) {
                403 -> if (said.contains("declined", ignoreCase = true)) DECLINED_THERE else NO_CODE
                408, 429, 503 -> "Your Mac is busy. Try again in a moment."
                else -> said.ifBlank { "Mac returned HTTP ${answer.status}" }
            }
        )
    }

    private inline fun <reified T> decode(body: ByteArray): T = try {
        json.decodeFromString<T>(String(body, Charsets.UTF_8))
    } catch (e: SerializationException) {
        throw SealedPairing.Malformed()
    }

    @Serializable
    private data class Refusal(val error: String = "")

    companion object {
        /** Longer than the Mac gives you to answer there. */
        const val APPROVAL_MS = 75_000
        const val WRONG_PIN = "That PIN didn't match or has expired. Check it on your Mac, or choose Pair iPhone there for a new one."
        const val NO_CODE = "Your Mac isn't showing a PIN, or it has expired. Choose Pair iPhone there for a new one."
        const val OLDER_MAC = "This Mac has an older alo that can't encrypt pairing."
        const val OLDER_PHONE = "This phone's Android is too old to encrypt pairing."
        const val DECLINED_HERE = "Not paired. The number has to be the same on your phone and your Mac."
        const val DECLINED_THERE = "The pairing wasn't approved on your Mac. Choose Pair iPhone there to try again."
        const val NOT_AN_ANSWER = "Your Mac's answer made no sense to alo. Update alo on both, then try again."
    }
}

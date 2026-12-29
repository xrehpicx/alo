package com.yapdictate.android.ghost

import com.yapdictate.android.core.readTextBounded
import com.yapdictate.android.core.writeBytesBounded
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import java.io.File

/** Where it's written down whether Ghost Mode is on, and until when. */
internal class GhostFile(private val file: File) {
    private val json = Json { ignoreUnknownKeys = true; encodeDefaults = true }

    /**
     * Null if it was never on. Something that's there and can't be read is taken for on, until you turn
     * it off: you may have asked not to be recorded, and nobody else would tell you that it stopped.
     */
    fun read(): GhostState? {
        if (!file.exists()) return null
        return runCatching { json.decodeFromString<GhostState>(readTextBounded(file, MAX_BYTES)) }.getOrDefault(GhostState(active = true))
    }

    fun save(state: GhostState) {
        runCatching { writeBytesBounded(file, json.encodeToString(state).encodeToByteArray(), MAX_BYTES) }
    }

    companion object {
        /** It's two values. */
        const val MAX_BYTES = 512 * 1024
    }
}

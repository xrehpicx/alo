package com.yapdictate.android.core

import android.util.Log
import java.io.File
import java.io.IOException
import java.io.InputStream

/*
 * The only way alo reads its own files. A file that has grown past anything alo writes there is
 * damaged or somebody else's work, and reading all of it would take the whole process down: running
 * out of memory isn't an exception that a store can shrug off. So each has a most it may be, held to
 * when it's read and when it's written, and what's written can always be read again.
 */

/** There's more of it than there may be. None of it was used. */
class FileTooLargeException(file: File, maxBytes: Int) : IOException("${file.name} is over $maxBytes bytes")

/** All of [file], or [FileTooLargeException]. Never holds more than [maxBytes] of it, whatever its length is said to be. */
fun readBytesBounded(file: File, maxBytes: Int): ByteArray {
    val length = file.length()
    if (length > maxBytes) throw FileTooLargeException(file, maxBytes)
    // It may grow meanwhile, and some files don't know their length: what counts is what comes out.
    return file.inputStream().use { it.readAtMost(maxBytes, expected = length.toInt()) } ?: throw FileTooLargeException(file, maxBytes)
}

fun readTextBounded(file: File, maxBytes: Int): String = readBytesBounded(file, maxBytes).decodeToString()

/** All of it or none: what was there before stays until the new one is complete. False if it couldn't take its place. */
fun writeBytesBounded(file: File, bytes: ByteArray, maxBytes: Int): Boolean {
    if (bytes.size > maxBytes) throw FileTooLargeException(file, maxBytes)
    file.parentFile?.mkdirs()
    val tmp = File(file.parentFile, "${file.name}.tmp")
    tmp.writeBytes(bytes)
    return tmp.renameTo(file)
}

/**
 * What [decode] makes of [file], or null if there's no such file or it can't be read. One that can't is
 * never written over: it's set aside, and there may yet be a way to read it. Not for the settings or
 * Ghost Mode, where not being able to tell means something.
 */
inline fun <T> readOrSetAside(file: File, maxBytes: Int, decode: (String) -> T): T? {
    if (!file.exists()) return null
    return runCatching { decode(readTextBounded(file, maxBytes)) }.getOrElse {
        logUnreadable(file, it)
        setAside(file)
        null
    }
}

fun setAside(file: File): Boolean = file.renameTo(File(file.parentFile, "${file.name}.unreadable-${System.currentTimeMillis()}"))

/** Those that were [setAside] in place of [file]. Whoever forgets what's in it forgets these as well. */
fun asidesOf(file: File): List<File> = file.parentFile?.listFiles { f -> f.name.startsWith("${file.name}.unreadable-") }.orEmpty().toList()

fun logUnreadable(file: File, why: Throwable) = log("couldn't read ${file.name}", why)
internal fun logNotWritten(file: File, why: Throwable) = log("couldn't write ${file.name}", why)

/** Only what kind of trouble it was. Not the message: a parser's quotes what it was reading. */
private fun log(what: String, why: Throwable) {
    // There's no log in a host test.
    runCatching { Log.w("YapFiles", "$what: ${why.javaClass.simpleName}") }
}

/** Everything that's left, or null as soon as it turns out to be more than [maxBytes]. [expected] is only a hint. */
internal fun InputStream.readAtMost(maxBytes: Int, expected: Int = CHUNK): ByteArray? {
    var buffer = ByteArray(expected.coerceIn(0, maxBytes))
    var size = 0
    while (true) {
        if (size == buffer.size) {
            // Full. Only one more byte tells whether that was all.
            val next = read()
            if (next < 0) return buffer
            if (size == maxBytes) return null
            buffer = buffer.copyOf(maxOf(size * 2L, CHUNK.toLong()).coerceAtMost(maxBytes.toLong()).toInt())
            buffer[size++] = next.toByte()
            continue
        }
        val got = read(buffer, size, minOf(CHUNK, buffer.size - size))
        if (got < 0) return buffer.copyOf(size)
        size += got
    }
}

private const val CHUNK = 64 * 1024

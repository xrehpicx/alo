package com.yapdictate.android.core

import android.content.Context
import com.yapdictate.android.yap
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch
import kotlinx.serialization.Serializable
import kotlinx.serialization.builtins.ListSerializer
import kotlinx.serialization.json.Json
import java.io.File
import java.util.UUID

@Serializable
data class YapNote(
    val id: String = UUID.randomUUID().toString(),
    val text: String = "",
    val marks: List<NoteMark> = emptyList(),
    /** Which paper it's on: the theme's own come first, then the ones that are the same in every theme. */
    val paper: Int = 0,
    /** Its first line is the title, even while there's nothing on it. Older notes get theirs when they're next opened. */
    val titled: Boolean = false,
    val pinned: Boolean = false,
    /** The id of the person it's about, if it's about one. */
    val person: String? = null,
    val createdAtMillis: Long = System.currentTimeMillis(),
    val updatedAtMillis: Long = createdAtMillis,
) {
    val isBlank: Boolean get() = text.isBlank()

    /** With a first line for the title: the one it has, if that was styled as one, or else a new one above what's there. */
    fun withTitle(): YapNote = when {
        titled && '\n' in text -> this
        titled || marks.any { it.style == NoteStyle.Title && it.start == 0 } -> copy(text = if ('\n' in text) text else text + "\n", titled = true)
        else -> copy(text = "\n" + text, marks = marks.map { it.copy(start = it.start + 1, end = it.end + 1) }, titled = true)
    }

    /** To look at rather than write in: no empty line where a title would go, nor any at the end. */
    fun forShow(): YapNote {
        val from = text.length - text.trimStart('\n').length
        val end = text.trimEnd().length.coerceAtLeast(from)
        return copy(
            text = text.substring(from, end),
            marks = marks.map { it.copy(start = (it.start - from).coerceAtLeast(0), end = minOf(it.end, end) - from) }.filter { it.end > it.start }
        )
    }

    companion object {
        /** Papers that follow the theme. */
        const val THEME_PAPERS = 4
        const val PAPERS = THEME_PAPERS + 11
    }
}

/** Your notes, on this phone. The keyboard and the app write the same ones. */
class YapNotes internal constructor(
    private val dir: File,
    private val scope: CoroutineScope,
    private val vault: Vault,
    private val isLocked: () -> Boolean,
) {
    constructor(context: Context, scope: CoroutineScope) :
        this(File(context.filesDir, "yap_store"), scope, Vault(), context.yap.repository::isPrivacyLocked)

    private val file = File(dir, "notes.json")
    private val sealed = File(dir, "notes.sealed")
    private var unreadable = false
    private val json = Json { ignoreUnknownKeys = true; encodeDefaults = true }
    private val list = ListSerializer(YapNote.serializer())
    private var saving: Job? = null

    private val _notes = MutableStateFlow(if (isLocked()) emptyList() else read())
    /** Pinned first, then the one you touched last. */
    val notes: StateFlow<List<YapNote>> = _notes.asStateFlow()

    @Synchronized
    internal fun lockChanged() {
        saving?.cancel()
        saving = null
        _notes.value = if (isLocked()) emptyList() else read()
    }

    fun find(id: String): YapNote? = if (isLocked()) null else _notes.value.firstOrNull { it.id == id }

    /** Keeps [note] as it is now. An empty one that was never kept isn't worth it. */
    @Synchronized
    fun put(note: YapNote) {
        if (isLocked()) return
        val old = find(note.id)
        if (old == note || old == null && note.isBlank) return
        set(_notes.value.filterNot { it.id == note.id } + note)
    }

    @Synchronized
    fun remove(id: String): YapNote? {
        if (isLocked()) return null
        val note = find(id) ?: return null
        set(_notes.value - note)
        return note
    }

    /** Notes about [from] are about [to] now. */
    @Synchronized
    fun movePerson(from: String, to: String) {
        if (isLocked()) return
        if (_notes.value.any { it.person == from }) set(_notes.value.map { if (it.person == from) it.copy(person = to) else it })
    }

    @Synchronized
    fun withoutPerson(id: String) {
        if (isLocked()) return
        if (_notes.value.any { it.person == id }) set(_notes.value.map { if (it.person == id) it.copy(person = null) else it })
    }

    /** The paper for the next note: one of the theme's, and not the same as the last one's. */
    fun nextPaper(): Int = if (isLocked()) 0 else ((_notes.value.maxByOrNull { it.createdAtMillis }?.paper ?: -1) + 1) % YapNote.THEME_PAPERS

    private fun set(notes: List<YapNote>) {
        if (isLocked() || unreadable) return
        _notes.value = notes.sortedWith(ORDER)
        saving?.cancel()
        saving = scope.launch(Dispatchers.IO) {
            // Typing changes a note several times a second.
            delay(400)
            write()
        }
    }

    /** Writes what's waiting now, for when the keyboard or the app goes away. */
    @Synchronized
    fun flush() {
        if (isLocked() || saving?.isActive != true) return
        saving?.cancel()
        saving = scope.launch(Dispatchers.IO) { write() }
    }

    @Synchronized
    private fun write() {
        if (isLocked() || unreadable) return
        runCatching { seal(_notes.value) }.onFailure { logNotWritten(sealed, it) }
    }

    private fun seal(notes: List<YapNote>) {
        val bytes = json.encodeToString(list, notes).encodeToByteArray()
        if (isLocked()) return
        vault.write(sealed, bytes)
        file.delete()
    }

    private fun read(): List<YapNote> {
        if (isLocked()) return emptyList()
        unreadable = false
        // Once sealed, never fall back to an older plaintext copy or overwrite unreadable notes.
        val existing = runCatching {
            val bytes = vault.read(sealed) ?: if (file.exists()) readBytesBounded(file, Vault.MAX_BYTES) else return emptyList()
            json.decodeFromString(list, bytes.decodeToString()).sortedWith(ORDER)
        }.getOrElse {
            logUnreadable(if (sealed.exists()) sealed else file, it)
            unreadable = true
            return emptyList()
        }
        if (isLocked()) return emptyList()
        if (!sealed.exists()) runCatching { seal(existing) } else file.delete()
        return existing
    }

    private companion object {
        val ORDER = compareByDescending<YapNote> { it.pinned }.thenByDescending { it.updatedAtMillis }
    }
}

package com.yapdictate.android.core

import android.content.Context
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.SharingCommand
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.flow.SharingStarted
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.stateIn
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import java.io.File
import java.util.concurrent.Executors
import java.util.UUID
import kotlinx.serialization.Serializable

/**
 * Shared local JSON repository accessed directly by the main Compose app, YapKeyboard IME,
 * Ambient foreground service, and Glance widgets — all running inside one process on Android!
 *
 * The keyboard and the app write from the main thread while a sync with the Mac is merged on
 * another. Every change is read, made and written to disk under one [lock], so none is lost to
 * another made at the same moment, and what's on disk is what was changed last.
 */
class YapRepository internal constructor(private val dir: File, private val vault: Vault?, private val now: () -> Long = System::currentTimeMillis) {

    internal constructor(dir: File, now: () -> Long = System::currentTimeMillis) : this(dir, null, now)

    constructor(context: Context) : this(File(context.applicationContext.filesDir, "yap_store"), Vault())

    init { dir.mkdirs() }

    /** Held for every change. Reentrant, so one change may be part of another. */
    private val lock = Any()
    private val json = Json {
        prettyPrint = false
        ignoreUnknownKeys = true
        // An unknown theme or mode falls back to its default instead of discarding every setting.
        coerceInputValues = true
        encodeDefaults = true
    }

    private val historyFile = File(dir, "history.json")
    private val turnsFile = File(dir, "turns.json")
    /** What a Mac heard has a file of its own: it only changes with a sync, and gets long. */
    private val macTurnsFile = File(dir, "turns.mac.json")
    private val bookmarksFile = File(dir, "bookmarks.json")
    private val forgottenFile = File(dir, "forgotten.json")
    private val daysFile = File(dir, "days.json")
    private val turnsWriter = Executors.newSingleThreadExecutor { Thread(it, "yap-turns").apply { isDaemon = true } }
    private val settingsFile = File(dir, "settings.json")
    /** The settings as they were last read, for the day the file itself can't be. */
    private val settingsCopy = File(dir, "settings.last.json")
    /** There while Privacy Lock is on. It takes no room, so it's made even when the phone is too full to save a setting. */
    private val lockMark = File(dir, "locked")
    private val syncFile = File(dir, "sync.json")
    private val clipboardFile = File(dir, "clipboard.json")

    /** The most each may be, read or written. */
    private fun limitOf(file: File): Int = when (file) {
        // 200 dictations, and thousands of lines of talk.
        historyFile, turnsFile, macTurnsFile -> 16 * MB
        clipboardFile -> 8 * MB
        // Your words and snippets are in it, and a Mac's.
        settingsFile, settingsCopy -> 4 * MB
        else -> MB
    }

    private val _lockedItself = MutableStateFlow(false)
    /** The settings couldn't be read, so there's no telling whether Privacy Lock was on. It is, until you turn it off. */
    val lockedItself: StateFlow<Boolean> = _lockedItself.asStateFlow()

    /* Settings are resolved before any sensitive file is opened. */
    private val _settings = MutableStateFlow(openSettings())
    val settings: StateFlow<YapSettings> = _settings.asStateFlow()

    fun isPrivacyLocked(): Boolean = lockMark.exists() || _settings.value.privacyLockEnabled

    private val _history = MutableStateFlow<List<YapDictationItem>>(emptyList())
    val history: StateFlow<List<YapDictationItem>> = _history.asStateFlow()

    private val _days = MutableStateFlow<List<DayCount>>(emptyList())
    /** How much you said each day, for longer than what you said is kept. */
    val days: StateFlow<List<DayCount>> = _days.asStateFlow()

    private val _clipboardHistory = MutableStateFlow<List<YapClipboardItem>>(emptyList())
    val clipboardHistory: StateFlow<List<YapClipboardItem>> = _clipboardHistory.asStateFlow()

    private val _turns = MutableStateFlow<List<YapTranscriptTurn>>(emptyList())
    /** Everything that was heard, by this phone and by a Mac. */
    val turns: StateFlow<List<YapTranscriptTurn>> = _turns.asStateFlow()
    /** The people you've linked to their voices. */
    val who = MutableStateFlow(WhoSaid())
    /** How long what was heard is kept at hand, see [untilLocked]. */
    internal val whileUnlocked = untilLocked(settings.map { isPrivacyLocked() })
    /** The same, by the names you know people by, and which of it is there twice. Only worked out while somebody looks. Until it is, it's [Overheard.NOT_YET]. */
    val heard: StateFlow<Overheard> = combine(_turns.map { OneRoom.of(it) }, who) { heard, who -> who.named(heard) }
        .stateIn(CoroutineScope(SupervisorJob() + Dispatchers.Default), whileUnlocked, Overheard.NOT_YET)

    /**
     * [heard], once it's worked out. Null under Privacy Lock, also when that comes on while this waits:
     * nothing is worked out then, so it would wait until the lock is off again.
     */
    suspend fun heardUnlessLocked(): Overheard? = unlessLocked(heard, settings, ::isPrivacyLocked)

    private val _bookmarks = MutableStateFlow<List<YapMomentBookmark>>(emptyList())
    val bookmarks: StateFlow<List<YapMomentBookmark>> = _bookmarks.asStateFlow()

    private val _forgotten = MutableStateFlow<List<ForgottenSpan>>(emptyList())

    private fun openSettings(): YapSettings {
        // Never saved is not the same as lost: a new Yap has neither file.
        val saved = if (settingsFile.exists() || settingsCopy.exists()) readJson<YapSettings>(settingsFile) else YapSettings()
        if (saved != null) {
            if (settingsFile.exists()) runCatching { settingsFile.copyTo(settingsCopy, overwrite = true) }
            _lockedItself.value = lockMark.length() > 0
            return if (lockMark.exists()) saved.copy(privacyLockEnabled = true) else saved
        }
        _lockedItself.value = true
        // Something in it, so that this is still known once the settings have been saved again.
        runCatching { lockMark.writeText("unreadable") }
        return (readJson<YapSettings>(settingsCopy) ?: YapSettings()).copy(privacyLockEnabled = true)
    }

    private val _syncState = MutableStateFlow(YapSyncState())
    val syncState: StateFlow<YapSyncState> = _syncState.asStateFlow()

    private val _isAmbientListening = MutableStateFlow(false)
    val isAmbientListening: StateFlow<Boolean> = _isAmbientListening.asStateFlow()

    private val _ambientHold = MutableStateFlow<Hold?>(null)
    /** Why the microphone is off while capture is on, or null while it's hearing things. */
    val ambientHold: StateFlow<Hold?> = _ambientHold.asStateFlow()

    fun setAmbientHold(hold: Hold?) {
        _ambientHold.value = hold
    }

    private val _activeMeetingStartedAt = MutableStateFlow<Long?>(null)
    val activeMeetingStartedAt: StateFlow<Long?> = _activeMeetingStartedAt.asStateFlow()

    private val _ambientLiveText = MutableStateFlow("")
    val ambientLiveText: StateFlow<String> = _ambientLiveText.asStateFlow()

    private val _ambientAudioLevel = MutableStateFlow(0f)
    val ambientAudioLevel: StateFlow<Float> = _ambientAudioLevel.asStateFlow()

    /** How often Privacy Lock has been turned on: a capture from before the last time is over for good. */
    @Volatile internal var timesLocked = 0L
        private set

    /** Permission to capture from here on, or null while Privacy Lock is on. */
    fun openCapture(): CapturePass? = synchronized(lock) {
        val since = timesLocked
        if (isPrivacyLocked()) null
        else CapturePass(lock) { !isPrivacyLocked() && timesLocked == since }
    }

    /** You're in a meeting right now, and Privacy Lock is off: the only time another phone is told anything. */
    val isMeetingOpen: Boolean
        get() = _isAmbientListening.value && _activeMeetingStartedAt.value != null && !isPrivacyLocked()

    private val _ambientSince = MutableStateFlow<Long?>(null)
    /** When it began listening, or null while it isn't. */
    val ambientSince: StateFlow<Long?> = _ambientSince.asStateFlow()

    fun setAmbientState(listening: Boolean, meetingStartedAt: Long? = _activeMeetingStartedAt.value) {
        if (listening != _isAmbientListening.value) _ambientSince.value = if (listening) now() else null
        _isAmbientListening.value = listening
        _activeMeetingStartedAt.value = meetingStartedAt
    }

    fun updateAmbientLive(partial: String, level: Float) = synchronized(lock) {
        if (isPrivacyLocked()) return@synchronized
        _ambientLiveText.value = partial
        _ambientAudioLevel.value = level
    }

    fun formatDictation(raw: String): String {
        val s = _settings.value
        return YapTextFormatter.format(
            rawText = raw,
            config = s.formatting,
            vocabulary = s.activeVocabulary,
            snippets = s.activeSnippets
        )
    }

    fun addDictation(rawText: String, formattedText: String, source: YapDictationSource): YapDictationItem {
        val item = YapDictationItem(
            formattedText = formattedText,
            rawText = rawText,
            source = source
        )
        if (!_history.change(historyFile) { (listOf(item) + it).take(200) }) return item
        _days.change(daysFile) { Rhythm.add(it, Rhythm.dayOf(now()), item.wordCount) }
        return item
    }

    fun updateDictation(id: String, transform: (YapDictationItem) -> YapDictationItem): YapDictationItem? {
        var updatedItem: YapDictationItem? = null
        val saved = _history.change(historyFile) { items ->
            items.map { if (it.id == id) transform(it).also { n -> updatedItem = n } else it }
        }
        return updatedItem.takeIf { saved }
    }

    fun deleteDictation(id: String) = synchronized(lock) {
        // Noted first: a sync that comes in next must not bring it back.
        updateSyncState { it.copy(deletedDictationIds = (it.deletedDictationIds + id).distinct().takeLast(500)) }
        _history.change(historyFile) { items -> items.filterNot { it.id == id } }
        Unit
    }

    /** Every one of them, and none comes back with a sync. How much you said each day goes as well. */
    fun clearHistory() = synchronized(lock) {
        updateSyncState { it.copy(deletedDictationIds = (it.deletedDictationIds + _history.value.map { d -> d.id }).distinct().takeLast(500)) }
        _history.change(historyFile) { emptyList() }
        _days.change(daysFile) { emptyList() }
        forgetAsides(historyFile, daysFile)
    }

    fun restoreDictation(item: YapDictationItem): Unit = synchronized(lock) {
        if (_history.value.any { it.id == item.id }) return
        _history.change(historyFile) { items -> (items + item).sortedByDescending { it.createdAtMillis }.take(200) }

        if (item.id in _syncState.value.deletedDictationIds) {
            updateSyncState { it.copy(deletedDictationIds = it.deletedDictationIds - item.id) }
        }
    }

    /**
     * Keep [rawText], copied at [copiedAt], in clipboard history. Null if it isn't something to
     * keep: a code, a card number or a password (see [ClipSecrets]), or a copy whose time is up.
     */
    fun recordClipboard(rawText: String, copiedAt: Long = now()): YapClipboardItem? {
        if (isPrivacyLocked()) return null
        val text = rawText.trim()
        if (text.isEmpty() || text.length > 4_000 || ClipSecrets.isSecret(text)) return null
        return synchronized(lock) {
            if (isPrivacyLocked()) return null
            val clips = _clipboardHistory.value
            val existing = clips.firstOrNull { it.text == text }
            val item = existing?.copy(createdAtMillis = maxOf(existing.createdAtMillis, copiedAt)) ?: YapClipboardItem(text = text, createdAtMillis = copiedAt)
            val kept = (listOf(item) + clips.filterNot { it.text == text }).filterNot { isOver(it) }
            setClipboard(kept.filter { it.pinned } + kept.filterNot { it.pinned }.sortedByDescending { it.createdAtMillis }.take(24))
            item.takeIf { it in _clipboardHistory.value }
        }
    }

    /**
     * The pin was all that kept an old clip, or one that Yap wouldn't keep today. Without it, it's
     * judged like any other, by when it was copied: over its time or a secret, and it's gone.
     */
    fun togglePinClipboard(id: String) = changeClipboard { clips ->
        clips.mapNotNull { clip ->
            when {
                clip.id != id -> clip
                !clip.pinned -> clip.copy(pinned = true)
                ClipSecrets.isSecret(clip.text) -> null
                else -> clip.copy(pinned = false)
            }
        }
    }

    fun deleteClipboard(id: String) = changeClipboard { clips -> clips.filterNot { it.id == id } }

    fun clearUnpinnedClipboard() = changeClipboard { clips -> clips.filter { it.pinned } }

    /** Pinned clips too. */
    fun clearClipboard() {
        changeClipboard { emptyList() }
        forgetAsides(clipboardFile)
    }

    /** Takes what has run out off the disk. Cheap when there's nothing to do. */
    fun purgeClipboard() = purgeClipboard(alsoSecrets = false)

    private fun purgeClipboard(alsoSecrets: Boolean): Unit = synchronized(lock) {
        val clips = _clipboardHistory.value
        // One you pinned yourself is yours to keep or clear.
        val kept = clips.filterNot { isOver(it) || alsoSecrets && !it.pinned && ClipSecrets.isSecret(it.text) }
        if (kept.size != clips.size) setClipboard(kept)
        // Clips that can't be read run out like the rest.
        asidesOf(clipboardFile).filter { now() - it.lastModified() !in -CLOCK_SLACK_MS until _settings.value.clipboardKeep.millis }.forEach { it.delete() }
    }

    private fun isOver(clip: YapClipboardItem): Boolean {
        val s = _settings.value
        if (clip.pinned && !s.clipboardPinsExpire) return false
        val age = now() - clip.createdAtMillis
        // From the future means the clock was wrong, and its real age can't be told.
        return age >= s.clipboardKeep.millis || age < -CLOCK_SLACK_MS
    }

    private fun changeClipboard(transform: (List<YapClipboardItem>) -> List<YapClipboardItem>): Unit = synchronized(lock) {
        setClipboard(transform(_clipboardHistory.value).filterNot { isOver(it) })
    }

    private fun setClipboard(clips: List<YapClipboardItem>) {
        _clipboardHistory.change(clipboardFile) {
            clips.sortedWith(compareByDescending<YapClipboardItem> { it.pinned }.thenByDescending { it.createdAtMillis })
        }
    }

    fun addTurn(
        text: String,
        speaker: String = "You",
        source: YapTurnSource = if (_activeMeetingStartedAt.value != null) YapTurnSource.MEETING else YapTurnSource.AMBIENT,
        tags: List<YapSoundTag> = inferTags(text),
        timestampMillis: Long = System.currentTimeMillis(),
        speakerKey: String? = null,
    ): YapTranscriptTurn {
        val turn = YapTranscriptTurn(
            speaker = speaker,
            text = text,
            source = source,
            soundTags = tags,
            timestampMillis = timestampMillis,
            speakerKey = speakerKey,
        )
        changeTurns { turns -> kept(turns + turn) }
        return turn
    }

    fun updateTurn(id: String, transform: (YapTranscriptTurn) -> YapTranscriptTurn) {
        changeTurns { turns -> turns.map { if (it.id == id) transform(it) else it } }
    }

    fun addBookmark(note: String = "", now: Long = System.currentTimeMillis()): YapMomentBookmark {
        val meetingStart = _activeMeetingStartedAt.value
        val offsetSec = if (meetingStart != null) ((now - meetingStart) / 1000L).toInt().coerceAtLeast(0) else 0
        val source = if (meetingStart != null) YapTurnSource.MEETING else YapTurnSource.AMBIENT
        val bm = YapMomentBookmark(
            timestampMillis = now,
            offsetSeconds = offsetSec,
            source = source,
            note = note
        )
        _bookmarks.change(bookmarksFile) { (it + bm).takeLast(200) }
        return bm
    }

    /** Rename a voice everywhere it appears (by cluster key, or by its old label for older turns). */
    fun renameSpeaker(key: String?, oldName: String, newName: String) {
        changeTurns { turns ->
            turns.map { if ((key != null && it.speakerKey == key) || (key == null && it.speaker == oldName)) it.copy(speaker = newName) else it }
        }
    }

    /** These lines are [name]'s, or [person]'s if they're in People, and then keep what they were called. Nothing is learned from it: a Mac's voices are for the Mac to know. */
    fun renameLines(ids: Set<String>, name: String, person: String? = null) = changeTurns { turns -> turns.map { if (it.id in ids) it.copy(speaker = if (person == null) name else it.speaker, person = person) else it } }

    /** [other] is [person] now, or nobody you know if that's null. */
    fun movePerson(other: String, person: String?) {
        if (_turns.value.any { it.person == other }) changeTurns { turns -> turns.map { if (it.person == other) it.copy(person = person) else it } }
    }

    /** Two voice clusters turned out to be one person: relabel the absorbed one's turns. */
    fun mergeSpeakers(fromKeys: List<String>, toKey: String, toName: String) {
        if (fromKeys.isEmpty()) return
        val keys = fromKeys.toSet()
        changeTurns { turns ->
            turns.map { if (it.speakerKey in keys || it.speakerKey == toKey) it.copy(speakerKey = toKey, speaker = toName) else it }
        }
    }

    /** Everything that was heard is forgotten, and what a Mac heard up to now doesn't come back with a sync. */
    fun clearTimeline() {
        forgetTalk(0, maxOf(now(), _turns.value.maxOfOrNull { it.timestampMillis } ?: 0, _bookmarks.value.maxOfOrNull { it.timestampMillis } ?: 0))
        forgetAsides(turnsFile, macTurnsFile, bookmarksFile)
    }

    /** Forgets what was said and marked between these two moments. Off the disk too, by the time it returns. */
    fun forgetTalk(fromMillis: Long, toMillis: Long) {
        // Yap may only just have started, with a Mac's lines still to come from the disk.
        flushTurns()
        synchronized(lock) {
            _forgotten.change(forgottenFile) { spans ->
                // One that covers others takes their place.
                (spans.filterNot { it.from >= fromMillis && it.to <= toMillis } + ForgottenSpan(fromMillis, toMillis)).takeLast(200)
            }
            changeTurns { turns -> turns.filterNot { it.timestampMillis in fromMillis..toMillis } }
            _bookmarks.change(bookmarksFile) { marks -> marks.filterNot { it.timestampMillis in fromMillis..toMillis } }
        }
        flushTurns()
    }

    /**
     * Forgets one talk, with every copy of it, and nothing else that was said meanwhile somewhere else.
     * What a Mac hasn't sent of that time yet won't come any more. Off the disk too, by the time it returns.
     */
    fun forgetTalk(talk: Talk) {
        flushTurns()
        synchronized(lock) {
            val ids = (talk.lines + talk.copies).map { it.id }.toHashSet()
            val from = (talk.lines + talk.copies).minOf { it.timestampMillis }
            val to = (talk.lines + talk.copies).maxOf { it.timestampMillis }
            _forgotten.change(forgottenFile) { spans -> (spans.filterNot { it.from >= from && it.to <= to } + ForgottenSpan(from, to)).takeLast(200) }
            changeTurns { turns -> turns.filterNot { it.id in ids } }
            // You mark what this phone hears.
            if (talk.ears != Ears.MAC) _bookmarks.change(bookmarksFile) { marks -> marks.filterNot { it.timestampMillis in from..to } }
        }
        flushTurns()
    }

    /** Somebody near didn't want to be recorded. Off the disk too, by the time it returns, and unlike [forgetTalk] it leaves no word of when that was. */
    fun dropTurns(ids: Set<String>) {
        if (ids.isEmpty()) return
        changeTurns { turns -> turns.filterNot { it.id in ids } }
        flushTurns()
    }

    // A queued write must never read the empty list published by Privacy Lock.
    private var pendingTurns: List<YapTranscriptTurn>? = null
    private var writingTurns: List<YapTranscriptTurn>? = null
    private var macWritten: List<YapTranscriptTurn>? = null
    private var ownWritten: List<YapTranscriptTurn>? = null

    private fun changeTurns(transform: (List<YapTranscriptTurn>) -> List<YapTranscriptTurn>): Unit = synchronized(lock) {
        if (isPrivacyLocked()) return
        val queue = pendingTurns == null
        val updated = transform(_turns.value)
        pendingTurns = updated
        _turns.value = updated
        if (queue) turnsWriter.execute {
            val snapshot = synchronized(lock) {
                checkNotNull(pendingTurns).also { writingTurns = it; pendingTurns = null }
            }
            val (mac, own) = snapshot.partition { it.mac }
            if (mac != macWritten && writeTurns(macTurnsFile, mac)) macWritten = mac
            if (own != ownWritten && writeTurns(turnsFile, own)) ownWritten = own
            synchronized(lock) { writingTurns = null }
        }
    }

    /** Without the oldest, if they're too long to be read again. */
    private fun writeTurns(file: File, turns: List<YapTranscriptTurn>): Boolean {
        var left = turns
        while (true) {
            try {
                return writeBytesBounded(file, json.encodeToString(left).encodeToByteArray(), limitOf(file))
            } catch (e: FileTooLargeException) {
                left = left.drop(left.size / 4 + 1)
            } catch (e: Throwable) {
                return false
            }
        }
    }

    /** In order, without the oldest of what's too much. A Mac that hears a lot doesn't push out what this phone heard. */
    private fun kept(turns: List<YapTranscriptTurn>): List<YapTranscriptTurn> {
        val all = turns.sortedBy { it.timestampMillis }
        var mac = all.count { it.mac } - MAC_TURNS_KEPT
        var own = all.size - all.count { it.mac } - TURNS_KEPT
        return if (mac <= 0 && own <= 0) all else all.filter { if (it.mac) mac-- <= 0 else own-- <= 0 }
    }

    /** Waits until what was heard is on the disk. Not to be called while holding [lock]. */
    internal fun flushTurns() {
        turnsWriter.submit {}.get()
    }

    fun seedSampleConversation() {
        val now = System.currentTimeMillis()
        val sample = listOf(
            YapTranscriptTurn(
                speaker = "Alex",
                text = "Should we ship the Material 3 Expressive keyboard and Glance widgets together for Android?",
                timestampMillis = now - 360_000L,
                source = YapTurnSource.MEETING,
                soundTags = listOf(YapSoundTag.QUESTION)
            ),
            YapTranscriptTurn(
                speaker = "Sam",
                text = "Yes, let's build both natively on the Pixel 9 Pro and hook straight into the Mac Sync protocol.",
                timestampMillis = now - 280_000L,
                source = YapTurnSource.MEETING,
                soundTags = listOf(YapSoundTag.DECISION)
            ),
            YapTranscriptTurn(
                speaker = "Alex",
                text = "Awesome — make sure Auto-Paste to Mac works from the Quick Dictate widget and the keyboard too.",
                timestampMillis = now - 160_000L,
                source = YapTurnSource.MEETING,
                soundTags = listOf(YapSoundTag.ACTION_ITEM)
            ),
            YapTranscriptTurn(
                speaker = "Sam",
                text = "Done, we'll also add a Quick Settings tile and real-time audio waveform feedback.",
                timestampMillis = now - 60_000L,
                source = YapTurnSource.MEETING,
                soundTags = listOf(YapSoundTag.FOCUS)
            )
        )
        changeTurns { turns -> kept(turns + sample) }
    }

    fun updateSettings(transform: (YapSettings) -> YapSettings): Unit = synchronized(lock) {
        val before = _settings.value
        val wasLocked = before.privacyLockEnabled
        // A newly discovered marker cannot be lifted by an unrelated settings change.
        val next = transform(before).let {
            when {
                !wasLocked && lockMark.exists() -> it.copy(privacyLockEnabled = true)
                wasLocked && !it.privacyLockEnabled -> it.copy(peopleSinceMillis = now())
                else -> it
            }
        }
        if (next.privacyLockEnabled) {
            runCatching { lockMark.createNewFile() }
            if (!wasLocked) {
                timesLocked++
                clearSensitiveFlows()
            }
            // Even a full disk must not leave the app open.
            val saved = if (writeJson(settingsFile, next)) next else before.copy(privacyLockEnabled = true)
            if (!saved.macWhileLocked) _syncState.value = YapSyncState()
            else if (!wasLocked || !before.macWhileLocked) _syncState.value = readSync()
            _settings.value = saved
            return
        }
        if (!writeJson(settingsFile, next)) return
        if (wasLocked) {
            runCatching { lockMark.delete() }
            if (lockMark.exists()) return
            _lockedItself.value = false
        }
        _settings.value = next
        if (wasLocked) reloadSensitiveFlows()
        else if (next.clipboardKeep != before.clipboardKeep || next.clipboardPinsExpire != before.clipboardPinsExpire) purgeClipboard()
    }

    private fun clearSensitiveFlows() {
        _history.value = emptyList()
        _clipboardHistory.value = emptyList()
        _turns.value = emptyList()
        _bookmarks.value = emptyList()
        _forgotten.value = emptyList()
        _days.value = emptyList()
        _ambientLiveText.value = ""
        _ambientAudioLevel.value = 0f
    }

    private fun reloadSensitiveFlows() {
        if (isPrivacyLocked()) return
        _history.value = readKept(historyFile) ?: emptyList()
        _days.value = readKept(daysFile) ?: Rhythm.of(_history.value)
        val clips = readKept<List<YapClipboardItem>>(clipboardFile).orEmpty()
        val keptClips = clips.filterNot { isOver(it) || !it.pinned && ClipSecrets.isSecret(it.text) }
        if (clips.size != keptClips.size) writeJson(clipboardFile, keptClips)
        _clipboardHistory.value = keptClips
        _bookmarks.value = readKept(bookmarksFile) ?: emptyList()
        _forgotten.value = readKept(forgottenFile) ?: emptyList()
        _syncState.value = readSync()
        val queued = pendingTurns ?: writingTurns
        if (queued != null) {
            _turns.value = queued
            return
        }
        _turns.value = readKept<List<YapTranscriptTurn>>(turnsFile).orEmpty().map { it.withOrigin() }
        // The large Mac file opens off the keyboard thread, ahead of any new writes.
        val generation = timesLocked
        turnsWriter.execute {
            val mac = readKept<List<YapTranscriptTurn>>(macTurnsFile) ?: return@execute
            synchronized(lock) {
                fun merged(lines: List<YapTranscriptTurn>): List<YapTranscriptTurn> {
                    val here = lines.mapTo(HashSet()) { it.id }
                    return kept(lines + mac.filter { it.id !in here })
                }
                macWritten = mac
                pendingTurns = pendingTurns?.let(::merged)
                if (!isPrivacyLocked() && (generation == timesLocked || pendingTurns != null)) {
                    _turns.value = pendingTurns ?: merged(_turns.value)
                }
            }
        }
    }

    @Serializable
    private data class SyncIndex(val macName: String?, val host: String?, val port: Int, val revision: String)

    private var revision: String? = null
    private var syncUnreadable = false

    init {
        if (!isPrivacyLocked()) reloadSensitiveFlows()
        else if (_settings.value.macWhileLocked) _syncState.value = readSync()
    }

    private fun sealedSync(id: String) = File(dir, "sync-${UUID.fromString(id)}.sealed")

    private fun readSync(): YapSyncState {
        syncUnreadable = false
        if (!syncFile.exists()) return YapSyncState()
        val index = readJson<SyncIndex>(syncFile)
        revision = index?.revision
        val state = if (index != null) runCatching {
            val bytes = checkNotNull(vault?.read(sealedSync(index.revision)))
            json.decodeFromString<YapSyncState>(bytes.decodeToString())
        }.getOrNull() else readJson<YapSyncState>(syncFile)
        if (state == null) {
            syncUnreadable = true
            return YapSyncState()
        }
        if (index == null && vault != null && !isPrivacyLocked()) writeSync(state)
        return state
    }

    // Only the file-based host test constructor may omit a vault. A Keystore failure
    // on Android must never cause new secrets to be written in the clear.
    private fun writeSync(state: YapSyncState): Boolean {
        if (syncUnreadable) return false
        val storage = vault ?: return writeJson(syncFile, state)
        val id = UUID.randomUUID().toString()
        val file = sealedSync(id)
        // Commit the pointer last, so a failed update leaves the previous pairing intact.
        val saved = runCatching {
            storage.write(file, json.encodeToString(state).encodeToByteArray())
            writeJson(syncFile, SyncIndex(state.macName, state.host, state.port, id))
        }.getOrDefault(false)
        if (saved) {
            revision?.let { sealedSync(it).delete() }
            revision = id
        } else file.delete()
        return saved
    }

    fun updateSyncState(transform: (YapSyncState) -> YapSyncState) {
        savePairing(transform)
    }

    fun keepSealed(token: String, keyName: String): Boolean = synchronized(lock) {
        if (_syncState.value.token != token) return false
        savePairing { it.copy(sealedKey = keyName) }
    }

    fun savePairing(transform: (YapSyncState) -> YapSyncState): Boolean = synchronized(lock) {
        if (isPrivacyLocked()) return false
        val next = transform(_syncState.value)
        if (!writeSync(next)) return false
        _syncState.value = next
        true
    }

    /** All of it in one go: nothing you change meanwhile falls between the parts. */
    fun mergeSyncResponse(response: YapSyncResponse): Unit = synchronized(lock) {
        if (isPrivacyLocked()) return
        val deletedIds = _syncState.value.deletedDictationIds.toSet()

        // 1. Union dictations by ID
        val dictMap = _history.value.associateBy { it.id }.toMutableMap()
        for (remote in response.dictations) {
            if (remote.id in deletedIds) continue
            if (!dictMap.containsKey(remote.id)) {
                dictMap[remote.id] = YapDictationItem(
                    id = remote.id,
                    formattedText = remote.text,
                    rawText = remote.rawText.ifBlank { remote.text },
                    createdAtMillis = (remote.createdAt * 1000.0).toLong(),
                    source = YapDictationSource.fromWire(remote.source),
                    wordCount = remote.wordCount.takeIf { it > 0 } ?: YapDictationItem.countWords(remote.text)
                )
            }
        }
        val mergedHistory = dictMap.values.sortedByDescending { it.createdAtMillis }.take(200)
        _history.change(historyFile) { mergedHistory }

        // 2. What it heard that isn't here yet. Under Privacy Lock nothing of what's said around you is kept, whoever heard it.
        val here = _turns.value.associateBy { it.id }.toMutableMap()
        val forgotten = _forgotten.value
        val better = HashMap<String, YapTranscriptTurn>()
        val new = response.ambientTurns.mapNotNull { remote ->
            val at = (remote.timestamp * 1000.0).toLong()
            if (remote.text.isBlank() || forgotten.any { at in it.from..it.to }) return@mapNotNull null
            val speaker = YapTranscriptTurn.macVoice(remote.speaker)
            here[remote.id]?.let { had ->
                // It has listened again since, or knows who it was by now. A name you gave stays.
                val name = if (had.speaker != speaker && had.speaker.endsWith(YapTranscriptTurn.ON_MAC)) speaker else had.speaker
                if (had.mac && (had.text != remote.text || had.speaker != name)) better[remote.id] = had.copy(text = remote.text, speaker = name, soundTags = inferTags(remote.text))
                return@mapNotNull null
            }
            YapTranscriptTurn(
                id = remote.id,
                speaker = speaker,
                text = remote.text,
                timestampMillis = at,
                source = YapTurnSource.fromWire(remote.source),
                soundTags = inferTags(remote.text),
                mac = true,
            ).also { here[it.id] = it }
        }
        if (new.isNotEmpty() || better.isNotEmpty()) changeTurns { turns -> kept(turns.map { better[it.id] ?: it } + new) }

        // 3. Last-write-wins vocabulary & snippets
        updateSettings { current ->
            val vocabMap = current.vocabulary.associateBy { it.id }.toMutableMap()
            for (rv in response.vocabulary) {
                val local = vocabMap[rv.id]
                if (local == null || rv.updatedAt >= local.updatedAtSeconds) {
                    vocabMap[rv.id] = YapVocabularyEntry(
                        id = rv.id,
                        spokenForm = rv.spoken,
                        replacement = rv.replacement,
                        updatedAtSeconds = rv.updatedAt,
                        isDeleted = rv.deleted
                    )
                }
            }

            val snipMap = current.snippets.associateBy { it.id }.toMutableMap()
            for (rs in response.snippets) {
                val local = snipMap[rs.id]
                if (local == null || rs.updatedAt >= local.updatedAtSeconds) {
                    snipMap[rs.id] = YapSnippet(
                        id = rs.id,
                        trigger = rs.trigger,
                        expansion = rs.expansion,
                        updatedAtSeconds = rs.updatedAt,
                        isDeleted = rs.deleted
                    )
                }
            }

            current.copy(
                vocabulary = vocabMap.values.toList(),
                snippets = snipMap.values.toList()
            )
        }

        updateSyncState {
            it.copy(
                macName = response.macName.ifBlank { it.macName },
                lastSyncedAtSeconds = if (response.serverTime > 0) response.serverTime else System.currentTimeMillis() / 1000.0,
                lastErrorMessage = null
            )
        }
    }

    private fun inferTags(text: String): List<YapSoundTag> {
        val lower = text.lowercase()
        val tags = mutableListOf<YapSoundTag>()
        if (lower.contains("decided") || lower.contains("let's go with") || lower.contains("agreed")) {
            tags.add(YapSoundTag.DECISION)
        }
        if (lower.contains("todo") || lower.contains("need to") || lower.contains("make sure") || lower.contains("action")) {
            tags.add(YapSoundTag.ACTION_ITEM)
        }
        if (text.contains("?")) {
            tags.add(YapSoundTag.QUESTION)
        }
        return tags
    }

    /** The one way anything here changes: from what it is now, under the lock, and onto the disk. */
    private inline fun <reified T> MutableStateFlow<T>.change(file: File, transform: (T) -> T): Boolean =
        synchronized(lock) {
            if (isPrivacyLocked()) return@synchronized false
            val updated = transform(value)
            if (!writeJson(file, updated)) return@synchronized false
            value = updated
            true
        }

    /** Null too if it can't be read, which for the settings and the pairing isn't the same as not being there. */
    private inline fun <reified T> readJson(file: File): T? {
        if (!file.exists()) return null
        return runCatching { json.decodeFromString<T>(readTextBounded(file, limitOf(file))) }.onFailure { logUnreadable(file, it) }.getOrNull()
    }

    /** For what you've said and kept: one that can't be read makes room for a new one, and isn't lost. */
    private inline fun <reified T> readKept(file: File): T? = readOrSetAside(file, limitOf(file)) { json.decodeFromString<T>(it) }

    /** What was in [files] is forgotten, so what couldn't be read of it goes as well. */
    private fun forgetAsides(vararg files: File) {
        if (!isPrivacyLocked()) files.flatMap(::asidesOf).forEach { it.delete() }
    }

    /** False if it couldn't be, and what was there before still is. */
    private inline fun <reified T> writeJson(file: File, value: T): Boolean = runCatching {
        writeBytesBounded(file, json.encodeToString(value).encodeToByteArray(), limitOf(file))
    }.getOrDefault(false)

    companion object {
        /**
         * Worked out while somebody looks. What came of it stays at hand after that, so a page opens on
         * what was there and not on nothing. Under Privacy Lock it's dropped at once, whoever is looking, and
         * nothing is worked out until that's off.
         */
        internal fun untilLocked(locked: Flow<Boolean>, lingerMillis: Long = 5_000) = SharingStarted { looking ->
            combine(SharingStarted.WhileSubscribed(lingerMillis).command(looking), locked) { command, isLocked ->
                if (isLocked) SharingCommand.STOP_AND_RESET_REPLAY_CACHE else command
            }.distinctUntilChanged()
        }

        /** The first of [heard] that's worked out, or null once it's locked. [changes]: whenever [isLocked] may be another. */
        internal suspend fun unlessLocked(heard: Flow<Overheard>, changes: Flow<*>, isLocked: () -> Boolean): Overheard? =
            combine(heard, changes) { it, _ -> it.takeUnless { isLocked() } }.first { it !== Overheard.NOT_YET }.takeUnless { isLocked() }

        /** How often expired clips are looked for while Yap is running. */
        const val CLIPBOARD_SWEEP_MS = 10 * 60_000L
        /** Lines of talk that are kept, about a day's worth. The oldest go first. */
        const val TURNS_KEPT = 4_000
        /** And of what a Mac heard, which goes on listening when you're out: a few days. */
        const val MAC_TURNS_KEPT = 12_000
        private const val CLOCK_SLACK_MS = 60_000L
        private const val MB = 1024 * 1024
    }
}

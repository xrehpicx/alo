package com.yapdictate.android

import android.content.Intent
import android.os.PowerManager
import android.content.IntentFilter
import android.content.BroadcastReceiver
import kotlinx.coroutines.channels.awaitClose
import kotlinx.coroutines.flow.callbackFlow
import com.yapdictate.android.service.NearNotice
import com.yapdictate.android.yapper.YapperId
import com.yapdictate.android.mesh.PhoneDb
import com.yapdictate.android.mesh.MeshNearby
import com.yapdictate.android.people.NearChats
import com.yapdictate.android.core.YapStyle
import com.yapdictate.android.ui.theme.Swing
import android.app.Application
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.os.Build
import android.os.PersistableBundle
import android.os.SystemClock
import android.content.ClipDescription
import com.yapdictate.android.core.ChatBook
import com.yapdictate.android.core.ChatLink
import com.yapdictate.android.core.MacFollower
import com.yapdictate.android.core.AmbientTalk
import com.yapdictate.android.core.KnownVoices
import com.yapdictate.android.core.MacVoices
import kotlinx.coroutines.flow.SharingStarted
import kotlinx.coroutines.flow.stateIn
import com.yapdictate.android.core.WhoSaid
import com.yapdictate.android.core.VOICE_ON_MAC
import com.yapdictate.android.core.Match
import com.yapdictate.android.core.mayFollowMac
import com.yapdictate.android.service.MacFollowJob
import com.yapdictate.android.core.YapPerson
import com.yapdictate.android.ui.screens.themeForSomeoneNew
import com.yapdictate.android.core.ChatSense
import com.yapdictate.android.core.Faces
import com.yapdictate.android.core.Vault
import com.yapdictate.android.core.YapDictationItem
import com.yapdictate.android.core.YapDictationSource
import com.yapdictate.android.core.YapMacCompute
import com.yapdictate.android.core.YapMacSyncClient
import com.yapdictate.android.core.YapNotes
import com.yapdictate.android.core.StickerBox
import com.yapdictate.android.core.Trick
import com.yapdictate.android.core.YapPeople
import com.yapdictate.android.ime.WritingAids
import com.yapdictate.android.core.YapRepository
import com.yapdictate.android.ai.NanoStatus
import com.yapdictate.android.ai.RewriteStyle
import com.yapdictate.android.ai.YapNano
import com.yapdictate.android.speech.YapSpeechSupport
import com.yapdictate.android.speech.YapMic
import com.yapdictate.android.gestures.KnockListener
import com.yapdictate.android.gestures.YapGestures
import com.yapdictate.android.ghost.GhostBluetooth
import com.yapdictate.android.ghost.GhostFile
import com.yapdictate.android.ghost.YapGhost
import com.yapdictate.android.service.SoundPack
import com.yapdictate.android.service.YapAmbientService
import com.yapdictate.android.service.YapGhostService
import com.yapdictate.android.meeting.YapMeetingLink
import com.yapdictate.android.speech.YapSpeakers
import com.yapdictate.android.speech.DictationState
import com.yapdictate.android.ime.YapClipboardMonitor
import com.yapdictate.android.ime.Keys
import com.yapdictate.android.ime.YapKeyReachability
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.yapdictate.android.camera.Brought
import com.yapdictate.android.camera.CameraActivity
import com.yapdictate.android.core.Fresh
import com.yapdictate.android.service.EarVoice
import com.yapdictate.android.service.YapHaptic
import com.yapdictate.android.service.YapChats
import kotlinx.coroutines.cancelChildren
import kotlinx.coroutines.async
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.drop
import kotlinx.coroutines.flow.map
import com.yapdictate.android.service.YapHaptics
import com.yapdictate.android.service.YapSounds
import com.yapdictate.android.service.YapTtsSpeaker
import com.yapdictate.android.widget.YapWidgets
import com.yapdictate.android.core.ChatLinking
import com.yapdictate.android.core.YAPPER_ID
import com.yapdictate.android.yapper.YapperContact
import com.yapdictate.android.yapper.YapperDesk
import com.yapdictate.android.yapper.YapperMac
import com.yapdictate.android.yapper.YapperVault
import com.yapdictate.android.yapper.link
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharedFlow
import kotlinx.coroutines.flow.asSharedFlow
import kotlinx.coroutines.launch
import java.io.File
import kotlinx.coroutines.withContext

class YapApplication : Application() {
    lateinit var repository: YapRepository
        private set
    lateinit var syncClient: YapMacSyncClient
        private set
    lateinit var macCompute: YapMacCompute
        private set
    /** Read in the background as alo starts, as there may be many. Whoever needs them before that waits for them. */
    val notes by lazy { YapNotes(this, scope) }
    lateinit var haptics: YapHaptics
        private set
    lateinit var tts: YapTtsSpeaker
        private set
    lateinit var sounds: YapSounds
        private set
    lateinit var ghost: YapGhost
        private set
    lateinit var knocks: KnockListener
        private set
    /** Yap's own page is what you're looking at. */
    val inFront = MutableStateFlow(false)
    lateinit var clipboard: YapClipboardMonitor
        private set

    /** Opening the vault takes a moment, so it's done in the background as Yap starts. */
    val people by lazy { YapPeople(File(filesDir, "yap_store/people"), Vault(), scope) }
    val faces by lazy { Faces(File(filesDir, "yap_store/people"), Vault(), scope) }
    /** Whose voices the Mac knows, by name. */
    val macVoices by lazy { MacVoices(File(filesDir, "yap_store/people"), Vault(), scope) }
    /** Your alo ID, and the people whose card you have. */
    val yapper by lazy {
        val vault = YapperVault(File(filesDir, "yap_store/id/yapper.sealed"), Vault(), { repository.isPrivacyLocked() })
        YapperDesk(vault, YapperMac(vault, syncClient::idPairing, syncClient::handOff), scope, say = ::emit)
    }
    val chats by lazy { YapChats(this, repository, people, faces, scope, ChatSense(), ChatBook(File(filesDir, "yap_store/people"), Vault(), scope)) }
    /** Chats from alo to alo. */
    val near by lazy {
        NearChats(
            File(filesDir, "yap_store/mesh"), Vault(), yapper.vault, people, repository.settings, { repository.isPrivacyLocked() }, MeshNearby(this), ::PhoneDb, scope,
            timesLocked = { repository.timesLocked }, pass = repository::openCapture, say = ::emit,
        )
    }
    internal val writing by lazy { WritingAids(File(filesDir, "yap_store/writing"), Vault(), { repository.isPrivacyLocked() }, scope) }
    /** What's new from whoever's conversation is up. */
    val fresh = Fresh()
    val earVoice by lazy { EarVoice(this) }
    /** Whose conversation is up in alo itself. */
    var talkingWith by mutableStateOf<String?>(null)
    /** What you said to somebody and wasn't sent, by who it's for, until there's a bar to put it in. */
    val unsent = mutableStateMapOf<String, String>()
    /** From the camera, for the keyboard or somebody's message bar to take. */
    @Volatile var brought: Brought? = null
    val stickers by lazy { StickerBox(File(filesDir, "yap_store/stickers"), scope, isLocked = { repository.isPrivacyLocked() }) }

    private val _tricks = MutableSharedFlow<Trick>(extraBufferCapacity = 16)
    /** What the keyboard has just done, as it does it. The Playground is watching. */
    val tricks: SharedFlow<Trick> = _tricks.asSharedFlow()
    /** The message you're practising on, while the Playground has one up, and empty once you've answered: there's nobody real behind it. */
    @Volatile var practising: String? = null

    /** The Ambient page is in front of you, so nothing said needs pointing out. */
    val reading = MutableStateFlow(false)

    /** Keeps up with what the paired Mac hears. */
    val follower by lazy {
        MacFollower({ mayFollowMac(repository.settings.value, repository.syncState.value) }, SystemClock::elapsedRealtime) {
            val before = repository.turns.value.size
            syncClient.syncQuietly().also {
                if (it && repository.turns.value.size != before) YapWidgets.refresh(this@YapApplication)
                if (it) { learnVoices(); yapper.keepInStep() }
            }
        }
    }

    /** Everybody who's known by voice and isn't you. Only worked out while somebody looks. */
    val voicesHeard by lazy {
        combine(repository.turns, macVoices.all, YapSpeakers.profiles) { turns, mac, phone -> KnownVoices.of(turns, mac, phone.map { it.id to it.name }) }
            .stateIn(CoroutineScope(SupervisorJob() + Dispatchers.Default), SharingStarted.WhileSubscribed(5_000), emptyList())
    }
    /** What was heard, talk by talk. The same. */
    val talks by lazy {
        repository.heard.map { AmbientTalk.talks(it) }.stateIn(CoroutineScope(SupervisorJob() + Dispatchers.Default), repository.whileUnlocked, emptyList())
    }

    private var askingForVoices = false
    /** Asks the Mac who it knows by voice, if it's time to or you've just asked for the latest. One that can't say is asked again another time. */
    suspend fun learnVoices(now: Boolean = false) {
        if (askingForVoices || !repository.syncState.value.isSealed || repository.isPrivacyLocked()) return
        val known = withContext(Dispatchers.IO) { macVoices }
        if (!now && !known.isDue(repository.turns.value, System.currentTimeMillis())) return
        askingForVoices = true
        try {
            syncClient.voices().onSuccess { records ->
                // It may have been locked, or unpaired, while the Mac was answering.
                if (repository.syncState.value.isSealed && !repository.isPrivacyLocked()) known.learned(records, System.currentTimeMillis())
            }
        } finally {
            askingForVoices = false
        }
    }

    /** Whether Ambient was looked at once already, for starting by itself. */
    var listenedOnOpen = false

    fun did(trick: Trick) {
        _tricks.tryEmit(trick)
        if (trick.name !in repository.settings.value.tricks.done) repository.updateSettings { it.copy(tricks = it.tricks.copy(done = it.tricks.done + trick.name)) }
    }

    lateinit var gestures: YapGestures
        private set
    lateinit var meetingLink: YapMeetingLink
        private set

    val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private val dictations = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)

    private val _events = MutableSharedFlow<String>(extraBufferCapacity = 8)
    /** Short user-facing status messages ("Pasted on Mac", …) for snackbars. */
    val events: SharedFlow<String> = _events.asSharedFlow()

    override fun onCreate() {
        super.onCreate()
        repository = YapRepository(this)
        Swing.isCalm = repository.settings.value.style == YapStyle.ORIGINALS
        scope.launch { repository.settings.collect { Swing.isCalm = it.style == YapStyle.ORIGINALS } }
        syncClient = YapMacSyncClient(this, repository)
        macCompute = YapMacCompute(syncClient, repository, scope)
        scope.launch(Dispatchers.IO) { notes }
        haptics = YapHaptics(this, repository)
        tts = YapTtsSpeaker(this)
        sounds = YapSounds(this, scope)
        scope.launch { repository.settings.map { s -> SoundPack.of(s.soundPack).takeIf { s.sounds } }.distinctUntilChanged().collect(sounds::use) }
        knocks = KnockListener(this) { repository.isPrivacyLocked() }
        haptics.onBuzz = { knocks.ignore(300) }
        ghost = openGhost()
        scope.launch { YapGhostService.follow(this@YapApplication) }
        clipboard = YapClipboardMonitor(this, repository).also { it.start() }
        repository.settings.value.tricks.layout.let { Keys.layout = it; YapKeyReachability.init(this, it) }
        scope.launch {
            repository.settings.map { it.tricks.layout }.distinctUntilChanged().drop(1).collect { Keys.layout = it; YapKeyReachability.use(it) }
        }
        scope.launch {
            YapNano.refresh(this@YapApplication)
            if (YapNano.status.value == NanoStatus.Downloadable) YapNano.download(this@YapApplication, scope)
        }
        gestures = YapGestures(this, repository, scope)
        meetingLink = YapMeetingLink(this, repository, scope)
        YapSpeechSupport.restore(this)
        feelTheMic()
        // Widgets live on the home screen, so they need telling when the theme changes.
        scope.launch {
            repository.settings.map { it.look }.distinctUntilChanged().drop(1).collect { YapWidgets.refresh(this@YapApplication) }
        }
        // Cloud recognition was switched off: whoever is using it stops now, not at the next pause.
        scope.launch {
            repository.settings.map { it.allowCloudRecognition }.distinctUntilChanged().drop(1).collect { YapMic.owner.value?.enforcePolicy() }
        }
        // What's in clipboard history goes when its time is up, whether or not anyone looks.
        scope.launch(Dispatchers.IO) {
            while (true) {
                delay(YapRepository.CLIPBOARD_SWEEP_MS)
                repository.purgeClipboard()
                people.purge(repository.settings.value.peopleKeep)
            }
        }
        scope.launch {
            var initial = true
            repository.settings.map { it.privacyLockEnabled }.distinctUntilChanged().collect { locked ->
                val starting = initial
                initial = false
                if (starting && !locked) return@collect
                if (locked) {
                    dictations.coroutineContext.cancelChildren()
                    syncClient.cancelPending()
                    clipboard.consumeFresh()
                }
                notes.lockChanged()
                stickers.lockChanged()
                if (locked) {
                    tts.stop()
                    earVoice.forget()
                    unsent.clear()
                    brought = null
                    launch(Dispatchers.IO) { CameraActivity.sweep(this@YapApplication, all = true) }
                    YapAmbientService.hideWords(this@YapApplication)
                    NearNotice.clear(this@YapApplication)
                }
                writing.lockChanged()
                yapper.lockChanged(locked)
                ghost.refresh()
                launch { YapWidgets.refresh(this@YapApplication) }
            }
        }
        // Your contacts, and what became of them where they're linked to somebody.
        scope.launch {
            val desk = withContext(Dispatchers.IO) { yapper.also { it.vault.open() } }
            desk.me.collect { me -> if (me != null && !me.isUnreadable) people.followIds { id -> me.book.contact(id)?.link } }
        }
        val following = combine(repository.settings, repository.syncState) { s, sync -> mayFollowMac(s, sync) to sync.host }.distinctUntilChanged()
        scope.launch { follower.follow(inFront, reading, following.map { it.first }) }
        scope.launch { following.collect { (may, host) -> MacFollowJob.set(this@YapApplication, host.takeIf { may }) } }
        // Who's who in what was heard.
        scope.launch {
            val voices = withContext(Dispatchers.IO) { macVoices }
            launch { repository.syncState.map { it.isPaired }.distinctUntilChanged().collect { if (!it && !repository.isPrivacyLocked()) voices.forget(people.people.value.flatMap { p -> p.voices.filter { v -> v.app == VOICE_ON_MAC }.map { v -> v.key } }.toSet()) } }
            combine(people.people.distinctUntilChanged { a, b -> WhoSaid.matters(a) == WhoSaid.matters(b) }, voices.all) { p, v -> WhoSaid(p, v) }.collect { repository.who.value = it }
        }
        // Switched off, or locked: nothing is known of any chat from that moment on.
        scope.launch {
            withContext(Dispatchers.IO) { chats }
            chats.onWrote = ::feel
            startNearChats()
            launch { people.people.collect { faces.keepOnly(it) } }
            repository.settings.map { it.peopleChats && !it.privacyLockEnabled }.distinctUntilChanged().collect { if (it) chats.catchUp() else { chats.forget(); com.yapdictate.android.people.forgetWhatWasRead() } }
        }
        scope.launch {
            withContext(Dispatchers.IO) { chats }
            // Switched off, the names of chats go as well. A lock only hides them.
            repository.settings.map { it.peopleChats }.distinctUntilChanged().collect { if (!it) chats.forgetChats() }
        }
        scope.launch(Dispatchers.IO) {
            // The first to ask for them, here.
            repository.settings.map { it.peopleKeep }.distinctUntilChanged().collect(people::purge)
        }
        YapSpeakers.init(this)
    }

    /** Whether it's on, and until when, is all that's written down. */
    private fun openGhost(): YapGhost {
        val file = GhostFile(File(filesDir, "yap_store/ghost.json"))
        return YapGhost(
            GhostBluetooth(this), scope,
            stored = file.read(),
            save = file::save,
            tokens = { listOfNotNull(repository.syncState.value.token) },
            isLocked = { repository.isPrivacyLocked() },
            uptime = SystemClock::elapsedRealtime,
        )
    }

    /** While the phone is in use, and for a little after: whoever is near finds it then, and what waited goes. */
    private suspend fun startNearChats() {
        withContext(Dispatchers.IO) { yapper; near }
        chats.near = near
        near.onChange = chats::nearChanged
        near.onArrival = { new, pass -> people.whose(YAPPER_ID, YapperId.id(new.card.identityKey)).let { who -> NearNotice.show(this, new, who, pass); if (!new.isMuted && pass.isOpen) who?.let(::feel) } }
        near.start()
        askedForNetwork()
        val inUse = callbackFlow {
            val power = getSystemService(PowerManager::class.java)
            val heard = object : BroadcastReceiver() { override fun onReceive(context: Context, intent: Intent) { trySend(power.isInteractive) } }
            registerReceiver(heard, IntentFilter(Intent.ACTION_SCREEN_ON).apply { addAction(Intent.ACTION_SCREEN_OFF) })
            trySend(power.isInteractive)
            awaitClose { unregisterReceiver(heard) }
        }.distinctUntilChanged()
        scope.launch { inUse.collectLatest { on -> if (!on) delay(LINGER_MS); isInUse.value = on } }
        scope.launch {
            combine(isInUse, ghost.status.map { it.isOn || it.isTurningOn }.distinctUntilChanged(), mayUseNetwork) { used, isGhost, may -> used && !isGhost && may }.collect { near.mayBeNoticed = it }
        }
    }
    private val isInUse = MutableStateFlow(true)
    /** Android asks before an app may talk to what's on the same Wi-Fi. */
    val mayUseNetwork = MutableStateFlow(false)
    fun askedForNetwork() { mayUseNetwork.value = syncClient.hasLocalNetworkAccess }

    private var felt = 0L
    /** Somebody wrote: the way they buzz, once their app is done with its own. */
    private fun feel(who: YapPerson) {
        val buzz = who.buzz ?: return
        val now = SystemClock.elapsedRealtime()
        if (now - felt < FEEL_AGAIN_MS) return
        felt = now
        scope.launch { delay(AFTER_THEIR_APP_MS); haptics.play(buzz, arriving = true) }
    }

    /**
     * Whoever holds the mic, you feel it: a heartbeat the instant audio is live, then a soft tap
     * on each syllable you speak. (Ambient capture stays silent — it runs in the background.)
     */
    private fun feelTheMic() {
        scope.launch {
            // Raw dB straight from the recognizer callback: no smoothing, no dropped samples.
            YapMic.rmsListener = { engine, rms -> if (engine.tag != "ambient") haptics.voiceRms(rms) }
            YapMic.owner.collectLatest { engine ->
                haptics.resetVoice()
                if (engine == null || engine.tag == "ambient") return@collectLatest
                var wasLive = false
                engine.state.collect { s ->
                    val live = s is DictationState.Listening && s.ready
                    if (live && !wasLive) haptics.micLive()
                    wasLive = live
                }
            }
        }
    }

    /**
     * Everything that happens after speech lands, from any surface: format, save, copy,
     * hand off to the Mac, and refresh widgets.
     */
    fun commitDictation(
        raw: String,
        source: YapDictationSource,
        copyToClipboard: Boolean = repository.settings.value.autoCopyDictations,
        polish: Boolean = true,
        /** Off for a private field: the words go into it and nowhere else. */
        keep: Boolean = true,
        /** What [raw] came to, where that's been settled already. */
        formatted: String = repository.formatDictation(raw),
    ): YapDictationItem? {
        if (formatted.isBlank()) return null
        val pass = repository.openCapture()
        if (!keep || pass == null) {
            haptics.dictationLanded()
            return YapDictationItem(formattedText = formatted, rawText = raw, source = source)
        }
        val item = pass.keep { repository.addDictation(raw, formatted, source) } ?: return null
        haptics.dictationLanded()
        if (copyToClipboard) pass.keep { copyToClipboard(formatted) }

        val settings = repository.settings.value
        val paired = repository.syncState.value.isPaired
        dictations.launch {
            if (!pass.isOpen) return@launch
            YapWidgets.refresh(this@YapApplication)
            var final = item
            if (pass.isOpen && polish && settings.aiPolishDictations && source != YapDictationSource.KEYBOARD) {
                YapNano.polish(this@YapApplication, formatted)?.let { better ->
                    final = pass.keep {
                        repository.updateDictation(item.id) {
                            it.copy(formattedText = better, wordCount = YapDictationItem.countWords(better), polished = true)
                        }
                    } ?: return@launch
                    if (copyToClipboard) pass.keep { copyToClipboard(better) }
                    if (!pass.isOpen) return@launch
                    haptics.play(YapHaptic.SPARKLE)
                    YapWidgets.refresh(this@YapApplication)
                }
            }
            if (pass.isOpen && paired && settings.autoPasteToMacEnabled) {
                syncClient.pasteToMac(final)
                    .onSuccess { if (pass.isOpen && it.pasted) _events.tryEmit("Pasted on your Mac") }
            }
            if (pass.isOpen && paired && settings.autoSyncEnabled) syncClient.syncNow()
        }
        return item
    }

    /** You say [chats] are all with one person. Somebody you'd added twice is one from here on, notes and all. */
    fun samePerson(match: Match, chats: List<ChatLink> = match.chats): YapPerson {
        val theme = themeForSomeoneNew(people.people.value, repository.settings.value.look.mode)
        val person = this.chats.confirm(match, chats, theme)
        match.other?.let { notes.movePerson(it.id, person.id); repository.movePerson(it.id, person.id) }
        return person
    }

    /**
     * Puts somebody's alo ID with the person it's of: [person], whoever has it already, or somebody new.
     * Null if they may be one of those you've added: only you can say.
     */
    fun place(contact: YapperContact, person: YapPerson? = null): YapPerson? {
        val who = person ?: people.whose(YAPPER_ID, contact.id)
            ?: if (people.people.value.any { it.ids.isEmpty() && ChatLinking.likeness(contact.link, it) != null }) return null
            else people.add(contact.name, themeForSomeoneNew(people.people.value, repository.settings.value.look.mode))
        people.link(who.id, contact.link)
        yapper.placed()
        return people.find(who.id)
    }

    fun copyToClipboard(text: String, sensitive: Boolean = false) {
        val cm = getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
        val clip = ClipData.newPlainText("alo", text)
        if (sensitive && Build.VERSION.SDK_INT >= 33) {
            clip.description.extras = PersistableBundle().apply {
                putBoolean(ClipDescription.EXTRA_IS_SENSITIVE, true)
            }
        }
        if (!repository.isPrivacyLocked()) cm.setPrimaryClip(clip)
    }

    /** Rewrite a saved dictation in a new tone with Gemini Nano; updates history and the clipboard. */
    suspend fun rewriteDictation(id: String, style: RewriteStyle): YapDictationItem? {
        val pass = repository.openCapture() ?: return null
        val item = repository.history.value.firstOrNull { it.id == id } ?: return null
        val work = dictations.async {
            if (pass.isOpen) YapNano.rewrite(this@YapApplication, item.formattedText, style) else null
        }
        val rewritten = try {
            work.await()
        } finally {
            work.cancel()
        } ?: return null
        val updated = pass.keep {
            repository.updateDictation(id) {
                it.copy(formattedText = rewritten, wordCount = YapDictationItem.countWords(rewritten), polished = true)
            }
        } ?: return null
        pass.keep { copyToClipboard(rewritten) } ?: return null
        if (!pass.isOpen) return null
        haptics.play(YapHaptic.SPIN)
        YapWidgets.refresh(this)
        return updated
    }

    fun emit(message: String) {
        _events.tryEmit(message)
    }

    private companion object {
        /** Several messages in a row are one. */
        const val FEEL_AGAIN_MS = 6_000L
        const val AFTER_THEIR_APP_MS = 1_100L
        /** So long after the screen goes dark somebody nearby can still be reached. */
        const val LINGER_MS = 120_000L
    }
}

val Context.yap: YapApplication get() = applicationContext as YapApplication

import Foundation
import ServiceManagement

enum Paths {
    /// Respects `YAP_HOME_DIR` when set to an absolute path so CLI evaluations and fixtures run in complete isolation
    /// from the user's real `~/.config/yap` and `~/Library/Application Support/yap`.
    static let home: URL = {
        if let raw = ProcessInfo.processInfo.environment["YAP_HOME_DIR"]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !raw.isEmpty, raw.hasPrefix("/")
        {
            return URL(fileURLWithPath: raw, isDirectory: true)
        }
        return FileManager.default.homeDirectoryForCurrentUser
    }()

    static let config = home.appendingPathComponent(".config/yap/config.json")
    static let support = home.appendingPathComponent("Library/Application Support/yap", isDirectory: true)
    static let state = support.appendingPathComponent("state.json")
    static let history = support.appendingPathComponent("history.jsonl")
    static let log = home.appendingPathComponent("Library/Logs/yap/yap.log")
    /// Diagnostic lines sent by paired iPhones, written only by iPhone Sync (mode 0600, rotated at 5 MB).
    static let phoneLog = home.appendingPathComponent("Library/Logs/yap/iphone.log")
    /// Privacy-safe Pebble Watch BLE, battery & audio optimization telemetry log (mode 0600, rotated at 2 MB).
    static let watchLog = home.appendingPathComponent("Library/Logs/yap/watch.log")
    /// Local event hooks, written only by the Swift binary (sidecar lock + atomic rename, mode 0600).
    static let hooks = home.appendingPathComponent(".config/yap/hooks.json")
    /// Non-unlinked sidecar `flock` file that serializes every `hooks.json` writer.
    static let hooksLock = home.appendingPathComponent(".config/yap/.hooks.lock")
    /// What Ambient Events listen for (`yap event`), sealed like the hooks.
    static let ambientEvents = home.appendingPathComponent(".config/yap/ambient-events.json")
    /// Append-only JSONL log of hook runs (rotated at 2 MB).
    static let hookHistory = support.appendingPathComponent("hooks-history.jsonl")
    /// Append-only daily JSONL resource usage telemetry (`YYYY-MM-DD.jsonl`, 7-day retention).
    static let telemetry = support.appendingPathComponent("telemetry", isDirectory: true)

    /// How long dictations took from start to send: times and word counts, never text.
    static let sendTimes = support.appendingPathComponent("send-times", isDirectory: true)

    static func ensureDirectories() {
        for url in [support, log.deletingLastPathComponent(), config.deletingLastPathComponent()] {
            try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        }
    }
}

enum LoginItem {
    static var isEnabled: Bool {
        SMAppService.mainApp.status == .enabled
    }

    static var statusDescription: String {
        switch SMAppService.mainApp.status {
        case .enabled: return "Enabled"
        case .requiresApproval: return "Needs approval in System Settings"
        case .notRegistered, .notFound: return "Off"
        @unknown default: return "Unknown"
        }
    }

    @discardableResult
    static func setEnabled(_ enabled: Bool) -> Error? {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            return nil
        } catch {
            Log.info("login item \(enabled ? "enable" : "disable") failed: \(error.localizedDescription)")
            return error
        }
    }
}

enum SystemChecks {
    /// Reads macOS Keyboard → "Press 🌐 key to": 0 = Do Nothing, 1 = Change Input Source, 2 = Emoji, 3 = Dictation.
    static var fnKeyUsageType: Int {
        guard let suite = UserDefaults(suiteName: "com.apple.HIToolbox"),
              let raw = suite.object(forKey: "AppleFnUsageType")
        else { return 0 }
        if let value = raw as? Int { return value }
        if let value = raw as? NSNumber { return value.intValue }
        return 0
    }

    static var isFnKeyFree: Bool { fnKeyUsageType == 0 }
}

/// Hard safety net: while running under XCTest, nothing may read-modify-write the user's real
/// `~/Library/Application Support/yap` data (a test once swept and rewrote real Meetings).
enum TestDataGuard {
    /// True inside an XCTest host (`XCTestConfigurationFilePath` is set by Xcode / `xctest`;
    /// `swift test` may not set it, so a loaded `XCTestCase` class counts too).
    static let isRunningUnderXCTest: Bool =
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
            || NSClassFromString("XCTestCase") != nil

    /// True when `url` is the real Yap support directory or anything inside it.
    static func isInsideRealSupportDirectory(_ url: URL) -> Bool {
        let realSupport = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/yap", isDirectory: true)
            .standardizedFileURL.resolvingSymlinksInPath().path
        let path = url.standardizedFileURL.resolvingSymlinksInPath().path
        return path == realSupport || path.hasPrefix(realSupport + "/")
    }

    /// Whether maintenance (crash sweep, clock repair, recovery) must refuse to touch `url`.
    static func refusesToTouch(_ url: URL, underTest: Bool = isRunningUnderXCTest) -> Bool {
        underTest && isInsideRealSupportDirectory(url)
    }
}

/// Yap's own files, read whole only when they are no larger than they should be. Links are
/// followed: people keep their settings in a dotfiles folder.
enum BoundedFile {
    /// Looks at the size before anything is read, so a file that is far too large costs nothing.
    static func read(_ url: URL, maxBytes: Int) -> NoFollowFile.Contents {
        // Non-blocking, so a pipe left under the name cannot hang the caller.
        let file = open(url.path, O_RDONLY | O_NONBLOCK | O_CLOEXEC)
        guard file >= 0 else { return errno == ENOENT ? .missing : .failed }
        defer { close(file) }
        return NoFollowFile.read(file, maxBytes: maxBytes)
    }

    /// How large the plain file at `url` is. Nil when there is none, or it cannot be looked at.
    static func size(of url: URL) -> Int64? {
        var info = stat()
        guard stat(url.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { return nil }
        return info.st_size
    }

    /// Gives the file at `url` a second name beside it, without reading it, so that replacing it
    /// loses nothing. It keeps its own name until then: one that is gone for a moment, or for good
    /// after a failed write, would pass for one that never was. Nil when that is not possible.
    static func keepBeside(_ url: URL) -> URL? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let name = "\(url.lastPathComponent).unreadable-\(formatter.string(from: Date()))-\(UUID().uuidString.prefix(4))"
        let aside = url.deletingLastPathComponent().appendingPathComponent(name)
        return linkat(AT_FDCWD, url.path, AT_FDCWD, aside.path, AT_SYMLINK_FOLLOW) == 0 ? aside : nil
    }
}

/// Pipe drains that can never spin on EOF.
///
/// A `FileHandle.readabilityHandler` that keeps reading `availableData` after the writer
/// closes is re-invoked forever with empty data, pinning a `com.apple.NSFileHandle.fd_monitoring`
/// thread at 100% CPU. Every drain installed through here self-detaches on EOF, and
/// `detach(_:)` lets owners clear the handler deterministically when they tear the child down.
enum PipeDrain {
    /// Installs a handler on `handle` that forwards non-empty chunks to `onData` (or discards
    /// them) and removes itself the moment EOF (empty `availableData`) is observed.
    static func install(on handle: FileHandle, onData: ((Data) -> Void)? = nil) {
        handle.readabilityHandler = { fh in
            let data = fh.availableData
            if data.isEmpty {
                fh.readabilityHandler = nil
                return
            }
            onData?(data)
        }
    }

    /// Clears any readability handler on `handle`. Safe to call repeatedly or with `nil`.
    static func detach(_ handle: FileHandle?) {
        handle?.readabilityHandler = nil
    }
}

enum Log {
    private static let queue = DispatchQueue(label: "yap.log")
    private static let maxLogBytes: UInt64 = 5 * 1024 * 1024
    private static var fileHandle: FileHandle?
    private static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        return f
    }()

    /// When true, lines are appended to `Paths.log` as well as stderr.
    static var writesToFile = false

    /// What may be written: codes, cards, keys and passwords become a placeholder. Not a reason to
    /// log what somebody said, only the last thing in the way of a line that does.
    static func scrubbed(_ message: String) -> String { PrivacyScrubber.scrubDiagnostic(message) }

    static func info(_ message: String) {
        queue.async {
            let line = "\(formatter.string(from: Date())) \(scrubbed(message))\n"
            let data = Data(line.utf8)
            FileHandle.standardError.write(data)
            guard writesToFile else { return }
            appendToLogFile(data)
        }
    }

    /// Waits for what was logged so far to be written. Tests only.
    static func drain() { queue.sync {} }

    private static func appendToLogFile(_ data: Data) {
        let fm = FileManager.default
        let url = Paths.log
        // Rotate at 5 MB so yap.log never grows unboundedly.
        if let attrs = try? fm.attributesOfItem(atPath: url.path),
            let size = attrs[.size] as? NSNumber, size.uint64Value >= maxLogBytes
        {
            try? fileHandle?.close()
            fileHandle = nil
            let rotated = url.deletingLastPathComponent().appendingPathComponent("yap.log.1")
            try? fm.removeItem(at: rotated)
            try? fm.moveItem(at: url, to: rotated)
        }

        if fileHandle == nil || !fm.fileExists(atPath: url.path) {
            try? fileHandle?.close()
            fileHandle = nil
            try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            if !fm.fileExists(atPath: url.path) {
                fm.createFile(atPath: url.path, contents: nil, attributes: [.posixPermissions: 0o600])
            }
            if let handle = try? FileHandle(forWritingTo: url) {
                _ = try? handle.seekToEnd()
                fileHandle = handle
            }
        }
        if let handle = fileHandle {
            do {
                try handle.write(contentsOf: data)
            } catch {
                try? handle.close()
                fileHandle = nil
            }
        }
    }
}

struct Config: Codable, Equatable {
    enum Mode: String, Codable, CaseIterable {
        case hold, toggle

        var label: String {
            switch self {
            case .hold: return "Hold to talk"
            case .toggle: return "Press to toggle"
            }
        }
    }

    enum Paste: String, Codable, CaseIterable {
        case auto, always, clipboard

        var label: String {
            switch self {
            case .auto: return "Auto (paste into text fields, copy otherwise)"
            case .always: return "Always paste"
            case .clipboard: return "Clipboard only"
            }
        }
    }

    /// How many hotkeys can start a dictation, the main one included.
    static let maxHotkeys = 5

    /// The main hotkey, the one menus and hints name.
    var hotkey = "fn"
    /// More hotkeys that also start a dictation, up to `maxHotkeys - 1` of them.
    var extraHotkeys: [String] = []
    /// Off from the menu bar switch or `yap off`: no hotkey, no screen reading, microphone released.
    var paused = false
    var mode = Mode.hold
    var model = ModelID.fluidPro.rawValue
    /// Spoken language code for the optional TinyASR engine (e.g. "en", "hi", "ja", "ar", or "auto").
    var tinyAsrLanguage = "en"
    var paste = Paste.auto
    var format = true
    /// Use the on-device MLX language model (see `localLLMModel`) to format and polish dictation
    /// with app-aware tone. Enabled by default — speculative KV-cache + prompt-lookup decoding runs
    /// while you finish speaking (~0–16 ms at key-up).
    var localPolish = true
    /// Write a short on-device brief (summary, decisions, open questions, action items) into the
    /// meeting rail when a meeting ends and no agent has written panels.
    var meetingBrief = true
    var meetingAutoReminders = false
    var meetingReminderSync = false
    /// On-device language model for polish, Read Aloud rewording, titles, and moments. `.auto` picks
    /// by this Mac's memory (Qwen 3.5 0.8B under 16 GB, Gemma 4 E2B otherwise).
    var localLLMModel = LocalLLMModelChoice.auto
    /// On-device image model for album covers and Speak-an-Image.
    var localImageModel: LocalImageModelChoice = .flux2Klein4B
    /// Chosen 3-tier local model storage pack (`core`, `smart`, or `studio`). Nil until the user
    /// confirms a tier in Onboarding or Settings → Models (defaults to the hardware recommendation).
    var selectedModelTier: ModelStorageTier? = nil
    /// Inverse text normalization: write spoken amounts, dates, and percentages the way people type
    /// them ("five dollars and fifty cents" → "$5.50") with a native ~0.1 ms pass. Code identifiers,
    /// file names, and URLs are never touched.
    var enableITN = true
    var restoreClipboard = true
    /// When no text input is focused in Auto mode, copy dictated text to the clipboard automatically.
    /// When false, leaves the clipboard untouched and shows an interactive Copy button on the HUD pill.
    var autoCopyWhenNoField = true
    var trailingSpace = true
    /// Stream stabilized words directly into the focused input while holding the hotkey without
    /// touching the clipboard ("Type as you speak"). Opt-in while users try it.
    var liveTypeAsYouSpeak = false
    /// Sweep a warm golden-amber Liquid Ink Shimmer across each newly live-typed word (word-only;
    /// never draws a synthetic caret). Disabled by default so live typing stays zero-overhead.
    var typingShimmerAnimation = false
    /// Show the dictation pill beside the text caret when the focused app says where that is, and
    /// at the bottom of the screen otherwise.
    var anchorPillAtCaret = true
    /// "Speak Spanish, paste English", all on this Mac: in the speech model where it can translate
    /// (Canary), otherwise with the language packs macOS has. Off until asked for.
    var dictationTranslateEnabled = false
    /// The language dictated in, or "auto" to tell from the words.
    var dictationTranslateSource = DictationTranslationPlan.automatic
    var dictationTranslateTarget = "en"
    /// A translated line under Ambient and meeting turns in another language. Never saved.
    var ambientBilingualSubtitlesEnabled = false
    var ambientBilingualSubtitleTarget = "en"
    var sounds = true
    /// Which sounds Yap plays: a `SoundPack` id. One this build does not know plays as Classic.
    var soundPack = SoundPack.classic.rawValue
    var hud = true
    var history = true
    /// Bundle identifiers of apps where Yap presses Return after pasting; "*" means every app.
    var sendApps: [String] = []
    /// Read the words on screen and listen for them, so names and jargon come out right.
    var screenContext = true
    /// Watch briefly after pasting and automatically learn spelling fixes you make.
    var learnFromEdits = true
    /// Check GitHub Releases in the background and notify when a newer version is available.
    var checkForUpdates = true
    /// Automatically download, verify, install, and relaunch when a newer release is found.
    var autoUpdate = true
    /// Words to always listen for, in addition to those on screen.
    var vocabulary: [String] = []
    /// Log extra detail, including the words picked from the screen. Off by default.
    var debug = false
    var replacements: [String: String] = [:]
    /// Spoken trigger → expansion text, shared with a paired iPhone. Applied like a replacement
    /// (an explicit `replacements` entry for the same phrase wins).
    var snippets: [String: String] = [:]
    /// Enable trailing spoken voice commands (e.g. "send message" presses Return automatically).
    var voiceCommandsEnabled = true
    /// User-configurable spoken voice commands triggered at the end of a dictation take.
    var voiceCommands: [VoiceCommandRule] = VoiceCommandRule.defaults
    /// Automatically detect Online Call vs Room Mic (captures call audio while ignoring music/media apps).
    var meetingCaptureAuto = true
    /// Meeting recording capture mode when `meetingCaptureAuto` is off ("dual-channel" = mic + system audio, "single-mic" = room meeting).
    var meetingCaptureMode = MeetingCaptureMode.dualChannel
    /// Meeting language mode ("auto", "en", or "multilingual" for Hinglish / code-switching).
    var meetingLanguage = MeetingLanguageMode.auto
    /// ASR model used when finalizing meeting recordings.
    var meetingASRModel = MeetingASREngineID.fluidPro.rawValue
    /// Speaker diarizer used when finalizing meeting recordings.
    var meetingDiarizer = MeetingDiarizerID.nemotron3Rolling.rawValue
    /// Tag each finalized meeting turn with an emotion (SenseVoice on the Neural Engine) and draw a
    /// Mood ribbon above the timeline. Enabled by default; downloads SenseVoice in the background.
    var meetingEmotionHeatmap = true
    /// Clean noisy-room audio with LocalVQE before diarization and transcription (stored audio is
    /// never modified). Enabled by default; runs once the LocalVQE model is downloaded.
    var meetingDenoiseBeforeTranscribe = true
    /// Leave music and song lyrics out of meeting and Ambient transcripts. On for everyone,
    /// including configs written before this existed; the recording itself keeps the music.
    var meetingMusicSuppression = true
    /// Move a meeting to a better microphone by itself, during a pause.
    var meetingAutoMicSwitch = true
    /// Let a squeeze of an AirPods stem mute the mic or mark the moment while a meeting is
    /// recorded. Off unless it is switched on: until then Yap does not ask macOS for the squeeze.
    var airPodsStemPinchEnabled = false
    /// What that squeeze does.
    var airPodsStemPinchMode = AirPodsStemPinchMode.privacyMute
    /// Speaker embedder for cross-slice speaker stitching: "auto" (CAM++ when downloaded, else
    /// WeSpeaker), "campplus", or "wespeaker". Saved Voice IDs always stay WeSpeaker.
    var meetingSpeakerEmbedder = "auto"
    /// How readily enrolled voices are auto-labeled in meetings and Ambient: `strict`, `balanced`
    /// (default) or `relaxed`. Unsure matches show the assumed name with a `?` to confirm.
    var speakerMatchSensitivity = SpeakerMatchSensitivity.balanced

    /// Exclude private hold-to-talk dictations made during a meeting from the "You" transcript.
    var meetingExcludeDictation = true
    /// Optional global shortcut to start/stop meeting recording (e.g. "double:right_option", "f19").
    var meetingHotkey: String? = "double:right_option"
    /// Optional global shortcut to read the clipboard aloud (or stop reading if active).
    var readClipboardHotkey: String? = "right_option"
    /// Optional shortcut that drops an instant timestamped bookmark while a meeting records.
    /// Only intercepted during a live meeting; otherwise the keys reach other apps untouched.
    var meetingBookmarkHotkey: String? = "right_command"
    /// Optional shortcut that drops a bookmark and opens the Quick-Note composer during a meeting.
    var meetingNoteHotkey: String? = "double:right_command"
    /// Optional global shortcut for Speak-an-Image (`⌥⇧I` by default).
    var speakImageHotkey: String? = "option+shift+i"
    /// Optional global shortcut for Quick Catch-Up (5 / 10 / 15 min summary floating panel).
    /// Supports any `HotkeySpec` (single chord, single/double/triple modifier tap, or mouse click).
    var recapHotkey: String? = nil
    /// Optional global shortcut that rewrites the selected text and shows the result beside it.
    var rewriteSelectionHotkey: String? = nil
    /// Optional global shortcut for Scan to Cursor: text from the camera, into the focused field.
    var scanToCursorHotkey: String? = nil
    /// Default lookback window in minutes for Quick Catch-Up (`5`, `10`, or `15`; defaults to `5`).
    var recapWindowMinutes: Int = 5

    static let allowedRecapWindows: [Int] = [5, 10, 15]

    /// Normalizes a Quick Catch-Up lookback duration to one of the supported presets (`5`, `10`, `15`).
    static func clampedRecapWindowMinutes(_ minutes: Int) -> Int {
        if minutes <= 7 { return 5 }
        if minutes <= 12 { return 10 }
        return 15
    }
    /// Auto-generate per-day `512×512` square album art in Ambient Timeline when the local image model is installed.
    var ambientAlbumArtEnabled = true
    /// Auto-generate per-meeting `512×512` square cover art when the local image model is installed.
    var meetingAlbumArtEnabled = true
    /// Auto-generate persona `512×512` square cover art in Voice Vibes when the local image model is installed.
    var vibeAlbumArtEnabled = true
    /// Curated Home `B. Horizon` daily cover aesthetic (5 approved options; defaults to `.thermalGlass`).
    var homeCoverAesthetic: HomeCoverAesthetic = .default
    /// Preferred narration playback speed (1.0, 1.25, 1.5, 1.75, 2.0).
    var speechRate: Double = 1.0
    /// Opt-in mood-tuned background music for long Read Aloud narrations (>20 s). Off by default.
    var narrationMusic = false
    /// Perceived background music loudness relative to voice: "subtle" (-15.0 dB, default), "balanced" (-11.0 dB), or "present" (-7.5 dB).
    var narrationMusicLevel: String = NarrationMusicLevel.default.rawValue
    /// Stored TTSEngineID for Read Aloud. Caramel also applies to private MAKIMA narration.
    var ttsEngine = TTSEngineID.default.rawValue
    var caramelAutomaticDelivery = true
    /// NeuTTS-2E emotion ("neutral", "happy", "sad", "angry", "surprised", "fearful", "disgusted").
    var ttsEmotion: String?
    /// Engine speaker/voice (NeuTTS: emily/paul/sophie/steven; Supertonic-3: f1–f5, m1–m5).
    var ttsSpeaker: String?
    /// ISO 639-1 language for Supertonic-3 / Chatterbox (e.g. "de", "fr").
    var ttsLanguage: String?
    /// Nearby: find other Yap Macs on this network for Voice ID sync and multi-mic rooms. Discovery
    /// runs on a background queue and starts only after the walkthrough has explained it.
    var collabEnabled = true
    /// Advertise this Mac to nearby Yap Macs (browsing still works when off).
    var collabVisible = true
    /// Name other Macs see after connecting. Empty means the macOS user's first name.
    var collabDisplayName = ""
    /// Let Trusted Macs connect without an Allow prompt.
    var collabAutoAcceptTrusted = false
    /// In a room, also share this Mac's call audio (system audio) with the host.
    var collabShareSystemAudio = true
    /// After a shared room meeting, share and apply names and voice samples for the people who spoke
    /// in it (only confident matches, never the rest of the voiceprint library).
    var collabAutoSyncRoomSpeakers = true
    /// Only let a Mac join after this Mac heard its Yap Chime or spoken words (or you typed the code
    /// shown on it). Off: you may also allow an unverified Mac.
    var collabRequireSameRoom = true
    /// iPhone Sync: run the local `_yap-sync._tcp` server so a paired iPhone can sync dictations,
    /// vocabulary, snippets and recent turns over Wi-Fi or Tailscale. Off until the user turns it
    /// on or pairs an iPhone.
    var phoneSyncEnabled = false
    /// iPhone Sync: let a paired iPhone type an Action Button dictation into the text input that
    /// has keyboard focus on this Mac. Only matters while `phoneSyncEnabled` is on.
    var phoneSyncAutoPasteEnabled = true
    /// iPhone Sync: let a paired iPhone send its audio or text to this Mac's speech models and
    /// local LLM, and get the transcript back. Only matters while `phoneSyncEnabled` is on.
    var phoneSyncComputeEnabled = true
    /// Privacy Lock: let a paired Linux server be asked while it is on. Off until somebody turns it
    /// on, and off whenever this file cannot be read.
    var computeServersWhileLocked = false
    /// Opt-in Always-On Ambient recording (VAD-gated episodes, AirPods HFP protected, local-only).
    var ambientEnabled = false
    // Independent opt-ins. Disabling the assistant revokes send & computer-control permissions.
    var lylaEnabled = false {
        didSet {
            if !lylaEnabled {
                lylaAllowSend = false
                lylaComputerControlEnabled = false
            }
        }
    }
    var lylaAllowSend = false
    /// Opt-in fast zero-LLM local computer control for MAKIMA (T0–T2 + deterministic SafetyGate).
    var lylaComputerControlEnabled = false
    /// Delegation mode for MAKIMA Computer Control (defaults to `.assist`: safe nav/scroll/tile/open run immediately; clicks/typing confirm).
    var lylaComputerControlMode: MakimaControlMode = .assist
    /// Defer background ambient finalization when on battery below 30% or macOS thermal state >= serious.
    var ambientDeferOnBatteryThermal = true
    /// Headphones-On Awareness: spot door knocks, alarms, phone rings, and someone calling your name while Ambient is on.
    var ambientRoomAlerts = true
    var ambientLiveSearch = false
    var ambientSearchTopics = false
    var meetingQuestionSearch: MeetingQuestionMode = .off
    var ambientSearchOwnerID = ""
    var ambientLocalAnswers = true
    var ambientWebSearch = false {
        didSet { if !ambientWebSearch { ambientWebAnswers = false } }
    }
    // A previous opt-in only approved opening a query on click.
    var ambientWebAnswers = false
    var ambientWebEngine: AmbientWebEngine = .duckDuckGo
    /// Optional extra comma-separated wake names for Ambient name-call alerts (in addition to your Voice ID name).
    var ambientAlertNames = ""
    /// How this Mac's recognizer misspells the names above, learned from hearing each said three times.
    var ambientNameAliases = NamePhoneticAliases()
    /// Automatically extract spoken commitments ("I'll send…", "Remind me to…") into Home → Open Loops.
    var ambientExtractOpenLoops = true
    /// Opt-in rolling 15-minute local transcript at `~/.yap/ambient/recent.md` for coding agents (scrubbed on Privacy Mute / Forget).
    var ambientAgentContext = false
    /// Bundle identifiers of apps excluded from ambient system-audio capture (in addition to default media apps).
    var ambientExcludedApps: [String] = []
    /// Encrypt Ambient moments on disk with this Mac's Secure Enclave chip (Apple Silicon / T2)
    /// and require Touch ID per access to decrypt and view.
    var ambientEncryptWithSecureEnclave = false
    /// Ambient Trace: which app and document was in front, and nothing that was in it. Off until
    /// it is switched on, and so are Places and Neighbourhood Names, each by itself.
    var traceEnabled = false
    var tracePlaces = false
    /// Asks Apple Maps what a place nobody named is called, with a position blurred to about 1 km.
    var traceNeighborhoodNames = false
    /// One to three terms from what is on screen, read once and thrown away. Off is Strict: the
    /// contents of a window are never read.
    var traceTopics = true
    var traceWebsiteNames = true
    /// Bundle identifiers left out of Trace only. `ambientExcludedApps` are left out of it as well.
    var traceExcludedApps: [String] = []
    /// `github.com`, and every site under it.
    var traceExcludedHosts: [String] = []
    /// 7 or 30. 0 keeps Trace in memory until Yap quits, and nothing of it is written or synced.
    var traceRetentionDays = 7
    var traceShowInAll = false
    /// Snaps, scans, dictations and places from a paired iPhone.
    var tracePhoneEvents = true
    /// What to call where a Mac that never moves stands.
    var traceDeskLabel = ""
    /// Seconds since 1970. Outlives a relaunch, or quitting Yap would end a pause.
    var tracePausedUntil: Double = 0
    /// Total disk budget (GB) for stored meeting & ambient audio. Oldest unpinned audio is evicted first;
    /// transcripts, notes, moments, and waveforms are always preserved.
    var meetingStorageBudgetGB: Double = 2.0
    /// Optional audio retention age limit in days (`0` = keep audio until disk budget is reached).
    var meetingAudioRetentionDays: Int = 0
    /// What Yap does with macOS itself: Services, trackpad, hardware and widgets.
    var system = MacSystemConfig()
    /// Configurable coding-agent detection and global `SKILL.md` installation settings.
    var agentSkills = AgentSkillConfig()
    /// Master kill switch for local event hooks (in addition to `hooks.json` fail-closed state).
    var hooksEnabled = true
    /// Optional user-configured custom URL schemes allowed in meeting agent panel links
    /// (beyond the default safe set: `https`, `http`, `mailto`). E.g. `["linear", "obsidian", "slack"]`.
    var allowedAgentURLSchemes: [String] = []

    init() {}

    // Every key is optional and decoded resiliently so a single malformed key (e.g. from a hand
    // edit) falls back to its default without wiping unrelated privacy settings like history=false.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func decode<T: Decodable>(_ type: T.Type, forKey key: CodingKeys, default fallback: T) -> T {
            do {
                return try c.decodeIfPresent(type, forKey: key) ?? fallback
            } catch {
                Log.info("config: ignoring invalid value for \"\(key.stringValue)\" (\(error.localizedDescription))")
                return fallback
            }
        }
        hotkey = decode(String.self, forKey: .hotkey, default: hotkey)
        extraHotkeys = decode([String].self, forKey: .extraHotkeys, default: extraHotkeys)
        paused = decode(Bool.self, forKey: .paused, default: paused)
        mode = decode(Mode.self, forKey: .mode, default: mode)
        model = decode(String.self, forKey: .model, default: model)
        tinyAsrLanguage = decode(String.self, forKey: .tinyAsrLanguage, default: tinyAsrLanguage)
        paste = decode(Paste.self, forKey: .paste, default: paste)
        format = decode(Bool.self, forKey: .format, default: format)
        localPolish = decode(Bool.self, forKey: .localPolish, default: localPolish)
        meetingAutoReminders = decode(Bool.self, forKey: .meetingAutoReminders, default: false)
        meetingReminderSync = decode(Bool.self, forKey: .meetingReminderSync, default: false)
        meetingBrief = decode(Bool.self, forKey: .meetingBrief, default: meetingBrief)
        localLLMModel = decode(LocalLLMModelChoice.self, forKey: .localLLMModel, default: localLLMModel)
        localImageModel = decode(LocalImageModelChoice.self, forKey: .localImageModel, default: localImageModel)
        selectedModelTier = decode(ModelStorageTier?.self, forKey: .selectedModelTier, default: nil)
        enableITN = decode(Bool.self, forKey: .enableITN, default: enableITN)
        restoreClipboard = decode(Bool.self, forKey: .restoreClipboard, default: restoreClipboard)
        autoCopyWhenNoField = decode(Bool.self, forKey: .autoCopyWhenNoField, default: autoCopyWhenNoField)
        trailingSpace = decode(Bool.self, forKey: .trailingSpace, default: trailingSpace)
        liveTypeAsYouSpeak = decode(Bool.self, forKey: .liveTypeAsYouSpeak, default: liveTypeAsYouSpeak)
        typingShimmerAnimation = decode(Bool.self, forKey: .typingShimmerAnimation, default: typingShimmerAnimation)
        anchorPillAtCaret = decode(Bool.self, forKey: .anchorPillAtCaret, default: anchorPillAtCaret)
        dictationTranslateEnabled = decode(Bool.self, forKey: .dictationTranslateEnabled, default: false)
        dictationTranslateSource = TranslationLanguage(
            decode(String.self, forKey: .dictationTranslateSource, default: dictationTranslateSource))?.tag
            ?? DictationTranslationPlan.automatic
        dictationTranslateTarget = TranslationLanguage(
            decode(String.self, forKey: .dictationTranslateTarget, default: "en"))?.tag ?? "en"
        ambientBilingualSubtitlesEnabled = decode(Bool.self, forKey: .ambientBilingualSubtitlesEnabled, default: false)
        ambientBilingualSubtitleTarget = TranslationLanguage(
            decode(String.self, forKey: .ambientBilingualSubtitleTarget, default: "en"))?.tag ?? "en"
        sounds = decode(Bool.self, forKey: .sounds, default: sounds)
        soundPack = decode(String.self, forKey: .soundPack, default: soundPack)
        hud = decode(Bool.self, forKey: .hud, default: hud)
        history = decode(Bool.self, forKey: .history, default: history)
        sendApps = decode([String].self, forKey: .sendApps, default: sendApps)
        screenContext = decode(Bool.self, forKey: .screenContext, default: screenContext)
        learnFromEdits = decode(Bool.self, forKey: .learnFromEdits, default: learnFromEdits)
        checkForUpdates = decode(Bool.self, forKey: .checkForUpdates, default: checkForUpdates)
        autoUpdate = decode(Bool.self, forKey: .autoUpdate, default: autoUpdate)
        vocabulary = decode([String].self, forKey: .vocabulary, default: vocabulary)
        debug = decode(Bool.self, forKey: .debug, default: debug)
        replacements = decode([String: String].self, forKey: .replacements, default: replacements)
        snippets = decode([String: String].self, forKey: .snippets, default: snippets)
        phoneSyncEnabled = decode(Bool.self, forKey: .phoneSyncEnabled, default: false)
        phoneSyncAutoPasteEnabled = decode(Bool.self, forKey: .phoneSyncAutoPasteEnabled, default: true)
        phoneSyncComputeEnabled = decode(Bool.self, forKey: .phoneSyncComputeEnabled, default: true)
        computeServersWhileLocked = decode(Bool.self, forKey: .computeServersWhileLocked, default: false)
        voiceCommandsEnabled = decode(Bool.self, forKey: .voiceCommandsEnabled, default: voiceCommandsEnabled)
        voiceCommands = decode([VoiceCommandRule].self, forKey: .voiceCommands, default: voiceCommands)
        meetingCaptureAuto = decode(Bool.self, forKey: .meetingCaptureAuto, default: meetingCaptureAuto)
        meetingCaptureMode = decode(MeetingCaptureMode.self, forKey: .meetingCaptureMode, default: meetingCaptureMode)
        meetingLanguage = decode(MeetingLanguageMode.self, forKey: .meetingLanguage, default: meetingLanguage)
        meetingASRModel = decode(String.self, forKey: .meetingASRModel, default: meetingASRModel)
        meetingDiarizer = decode(String.self, forKey: .meetingDiarizer, default: meetingDiarizer)
        meetingEmotionHeatmap = decode(Bool.self, forKey: .meetingEmotionHeatmap, default: meetingEmotionHeatmap)
        meetingDenoiseBeforeTranscribe = decode(
            Bool.self, forKey: .meetingDenoiseBeforeTranscribe, default: meetingDenoiseBeforeTranscribe)
        meetingMusicSuppression = decode(
            Bool.self, forKey: .meetingMusicSuppression, default: meetingMusicSuppression)
        meetingAutoMicSwitch = decode(Bool.self, forKey: .meetingAutoMicSwitch, default: meetingAutoMicSwitch)
        airPodsStemPinchEnabled = decode(Bool.self, forKey: .airPodsStemPinchEnabled, default: false)
        airPodsStemPinchMode = decode(
            AirPodsStemPinchMode.self, forKey: .airPodsStemPinchMode, default: airPodsStemPinchMode)
        meetingSpeakerEmbedder = MeetingSpeakerEmbedderChoice(
            configValue: decode(String.self, forKey: .meetingSpeakerEmbedder, default: meetingSpeakerEmbedder)
        ).rawValue
        speakerMatchSensitivity = decode(
            SpeakerMatchSensitivity.self, forKey: .speakerMatchSensitivity, default: speakerMatchSensitivity)
        meetingExcludeDictation = decode(Bool.self, forKey: .meetingExcludeDictation, default: meetingExcludeDictation)
        func optionalHotkey(_ key: CodingKeys, default fallback: String? = nil) -> String? {
            guard c.contains(key) else { return fallback }
            if (try? c.decodeNil(forKey: key)) == true { return nil }
            guard let raw = try? c.decodeIfPresent(String.self, forKey: key) else { return nil }
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
        meetingHotkey = optionalHotkey(.meetingHotkey, default: meetingHotkey)
        readClipboardHotkey = optionalHotkey(.readClipboardHotkey, default: readClipboardHotkey)
        meetingBookmarkHotkey = optionalHotkey(.meetingBookmarkHotkey, default: meetingBookmarkHotkey)
        meetingNoteHotkey = optionalHotkey(.meetingNoteHotkey, default: meetingNoteHotkey)
        speakImageHotkey = optionalHotkey(.speakImageHotkey, default: speakImageHotkey)
        recapHotkey = optionalHotkey(.recapHotkey, default: recapHotkey)
        rewriteSelectionHotkey = optionalHotkey(.rewriteSelectionHotkey)
        scanToCursorHotkey = optionalHotkey(.scanToCursorHotkey)
        recapWindowMinutes = Self.clampedRecapWindowMinutes(
            decode(Int.self, forKey: .recapWindowMinutes, default: recapWindowMinutes))
        ambientAlbumArtEnabled = decode(Bool.self, forKey: .ambientAlbumArtEnabled, default: ambientAlbumArtEnabled)
        meetingAlbumArtEnabled = decode(Bool.self, forKey: .meetingAlbumArtEnabled, default: meetingAlbumArtEnabled)
        vibeAlbumArtEnabled = decode(Bool.self, forKey: .vibeAlbumArtEnabled, default: vibeAlbumArtEnabled)
        homeCoverAesthetic = decode(HomeCoverAesthetic.self, forKey: .homeCoverAesthetic, default: homeCoverAesthetic)
        let decodedRate = decode(Double.self, forKey: .speechRate, default: speechRate)
        speechRate = Double(Speaker.clampedRate(Float(decodedRate)))
        narrationMusic = decode(Bool.self, forKey: .narrationMusic, default: narrationMusic)
        narrationMusicLevel = NarrationMusicLevel(
            configValue: decode(String.self, forKey: .narrationMusicLevel, default: narrationMusicLevel)
        ).rawValue
        ttsEngine = decode(String.self, forKey: .ttsEngine, default: ttsEngine)
        caramelAutomaticDelivery = decode(Bool.self, forKey: .caramelAutomaticDelivery, default: true)
        ttsEmotion = decode(String?.self, forKey: .ttsEmotion, default: nil)
        ttsSpeaker = decode(String?.self, forKey: .ttsSpeaker, default: nil)
        ttsLanguage = decode(String?.self, forKey: .ttsLanguage, default: nil)
        collabEnabled = decode(Bool.self, forKey: .collabEnabled, default: collabEnabled)
        collabVisible = decode(Bool.self, forKey: .collabVisible, default: collabVisible)
        collabDisplayName = String(
            decode(String.self, forKey: .collabDisplayName, default: collabDisplayName)
                .trimmingCharacters(in: .whitespacesAndNewlines).prefix(48))
        collabAutoAcceptTrusted = decode(Bool.self, forKey: .collabAutoAcceptTrusted, default: collabAutoAcceptTrusted)
        collabShareSystemAudio = decode(Bool.self, forKey: .collabShareSystemAudio, default: collabShareSystemAudio)
        collabAutoSyncRoomSpeakers = decode(Bool.self, forKey: .collabAutoSyncRoomSpeakers, default: collabAutoSyncRoomSpeakers)
        collabRequireSameRoom = decode(Bool.self, forKey: .collabRequireSameRoom, default: collabRequireSameRoom)
        ambientEnabled = decode(Bool.self, forKey: .ambientEnabled, default: ambientEnabled)
        lylaEnabled = decode(Bool.self, forKey: .lylaEnabled, default: false)
        lylaAllowSend = lylaEnabled && decode(Bool.self, forKey: .lylaAllowSend, default: false)
        lylaComputerControlEnabled = lylaEnabled && decode(Bool.self, forKey: .lylaComputerControlEnabled, default: false)
        lylaComputerControlMode = decode(MakimaControlMode.self, forKey: .lylaComputerControlMode, default: .assist)
        ambientDeferOnBatteryThermal = decode(
            Bool.self, forKey: .ambientDeferOnBatteryThermal, default: ambientDeferOnBatteryThermal)
        ambientSearchTopics = decode(Bool.self, forKey: .ambientSearchTopics, default: false)
        meetingQuestionSearch = decode(MeetingQuestionMode.self, forKey: .meetingQuestionSearch, default: .off)
        ambientLiveSearch = decode(Bool.self, forKey: .ambientLiveSearch, default: false)
        ambientSearchOwnerID = decode(String.self, forKey: .ambientSearchOwnerID, default: "")
        ambientLocalAnswers = decode(Bool.self, forKey: .ambientLocalAnswers, default: true)
        ambientWebSearch = decode(Bool.self, forKey: .ambientWebSearch, default: false)
        ambientWebAnswers = ambientWebSearch && decode(Bool.self, forKey: .ambientWebAnswers, default: false)
        ambientWebEngine = decode(AmbientWebEngine.self, forKey: .ambientWebEngine, default: .duckDuckGo)
        ambientRoomAlerts = decode(Bool.self, forKey: .ambientRoomAlerts, default: ambientRoomAlerts)
        ambientAlertNames = String(
            decode(String.self, forKey: .ambientAlertNames, default: ambientAlertNames)
                .trimmingCharacters(in: .whitespacesAndNewlines).prefix(120))
        ambientNameAliases = decode(NamePhoneticAliases.self, forKey: .ambientNameAliases, default: ambientNameAliases)
        ambientExtractOpenLoops = decode(
            Bool.self, forKey: .ambientExtractOpenLoops, default: ambientExtractOpenLoops)
        ambientAgentContext = decode(
            Bool.self, forKey: .ambientAgentContext, default: ambientAgentContext)
        ambientExcludedApps = decode([String].self, forKey: .ambientExcludedApps, default: ambientExcludedApps)
        // Privacy Lock: one that is there and is not plainly `false` is on, as `JournalCLI` has it.
        ambientEncryptWithSecureEnclave = c.contains(.ambientEncryptWithSecureEnclave)
            && (try? c.decode(Bool.self, forKey: .ambientEncryptWithSecureEnclave)) != false
        traceEnabled = decode(Bool.self, forKey: .traceEnabled, default: false)
        tracePlaces = decode(Bool.self, forKey: .tracePlaces, default: false)
        traceNeighborhoodNames = decode(Bool.self, forKey: .traceNeighborhoodNames, default: false)
        traceTopics = decode(Bool.self, forKey: .traceTopics, default: true)
        traceWebsiteNames = decode(Bool.self, forKey: .traceWebsiteNames, default: true)
        traceExcludedApps = decode([String].self, forKey: .traceExcludedApps, default: [])
        traceExcludedHosts = decode([String].self, forKey: .traceExcludedHosts, default: [])
        let retention = decode(Int.self, forKey: .traceRetentionDays, default: 7)
        traceRetentionDays = [0, 7, 30].contains(retention) ? retention : 7
        traceShowInAll = decode(Bool.self, forKey: .traceShowInAll, default: false)
        tracePhoneEvents = decode(Bool.self, forKey: .tracePhoneEvents, default: true)
        traceDeskLabel = String(decode(String.self, forKey: .traceDeskLabel, default: "").prefix(48))
        tracePausedUntil = decode(Double.self, forKey: .tracePausedUntil, default: 0)
        let decodedBudget = decode(Double.self, forKey: .meetingStorageBudgetGB, default: meetingStorageBudgetGB)
        meetingStorageBudgetGB = max(0.5, min(100.0, decodedBudget))
        let decodedRetention = decode(Int.self, forKey: .meetingAudioRetentionDays, default: meetingAudioRetentionDays)
        meetingAudioRetentionDays = max(0, min(3650, decodedRetention))
        system = decode(MacSystemConfig.self, forKey: .system, default: system)
        agentSkills = decode(AgentSkillConfig.self, forKey: .agentSkills, default: agentSkills)
        hooksEnabled = decode(Bool.self, forKey: .hooksEnabled, default: hooksEnabled)
        allowedAgentURLSchemes = decode([String].self, forKey: .allowedAgentURLSchemes, default: allowedAgentURLSchemes)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
            .filter { !$0.isEmpty }
    }

    /// The name other Macs see: the configured one, or the macOS user's first name.
    var resolvedCollabDisplayName: String {
        let trimmed = collabDisplayName.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? CollabNames.defaultDisplayName : trimmed
    }

    var usesVocabulary: Bool { screenContext || !vocabulary.isEmpty }

    /// What dictation rewrites: snippets, then replacements on top so an explicit replacement for
    /// the same phrase wins.
    var effectiveReplacements: [String: String] {
        snippets.isEmpty ? replacements : snippets.merging(replacements) { _, replacement in replacement }
    }

    /// Every hotkey, the main one first. Setting it makes the first one the main hotkey and drops
    /// repeats, however they are spelled; an empty list falls back to fn.
    var hotkeys: [String] {
        get { [hotkey] + extraHotkeys }
        set {
            var unique: [String] = []
            for hotkey in newValue where !unique.contains(where: { HotkeySpec.same($0, hotkey) }) {
                unique.append(hotkey)
            }
            hotkey = unique.first ?? "fn"
            extraHotkeys = Array(unique.dropFirst().prefix(Self.maxHotkeys - 1))
        }
    }

    func sendsReturn(in bundleID: String?) -> Bool {
        sendApps.contains("*") || bundleID.map(sendApps.contains) == true
    }

    /// A normal config is a few KB. One larger than this is never read.
    static let maxFileBytes = 4 * 1024 * 1024

    private enum SavedFile {
        case missing
        case object([String: Any])
        /// Read, and not a JSON object.
        case damaged
        /// Too large, not a file, or not ours to read: what it says is not known.
        case unreadable
    }

    private static func savedFile(at url: URL) -> SavedFile {
        switch BoundedFile.read(url, maxBytes: maxFileBytes) {
        case .missing: return .missing
        case .refused, .failed: return .unreadable
        case .data(let data):
            guard var object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return .damaged }
            // Of two values for one key only one is left here, and it may be the one that unlocks.
            if !StrictJSON.hasOneReading(data) { object[CodingKeys.ambientEncryptWithSecureEnclave.stringValue] = true }
            return .object(object)
        }
    }

    /// Keeps a settings file that cannot be used under another name as well, so that a new one can
    /// take its place. False: it must not be written over.
    private static func keepUnusable(_ url: URL) -> Bool {
        guard let kept = BoundedFile.keepBeside(url) else {
            Log.info("config: \(url.lastPathComponent) cannot be used, nor kept under another name; nothing was saved")
            return false
        }
        Log.info("config: kept the settings file that could not be used as \(kept.lastPathComponent)")
        return true
    }

    /// Updates one key in the config file, keeping everything else as the user wrote it. A file
    /// that cannot be read is left alone: one key in its place would say that nothing is locked.
    static func persist(_ key: String, _ value: Any, to url: URL = Paths.config) {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        var object: [String: Any] = [:]
        switch savedFile(at: url) {
        case .missing: break
        case .object(let saved): object = saved
        case .damaged:
            guard keepUnusable(url) else { return }
            // Whether it was locked is not known any more, so it is.
            object[CodingKeys.ambientEncryptWithSecureEnclave.stringValue] = true
        case .unreadable:
            Log.info("config: \(url.lastPathComponent) is unreadable or too large; \"\(key)\" was not saved")
            return
        }
        object[key] = value
        writeJSONDictionary(object, to: url)
    }

    static let defaultEnhancementsMigrationKey = "yap.migratedDefaultEnhancementsV1"
    static let defaultLocalPolishMigrationKey = "yap.migratedDefaultLocalPolishV1"
    static let pendingUpgradeNoticeKey = "yap.pendingDefaultUpgradeNotice"
    static let dataMigrationVersionKey = "yap.dataMigrationVersion"

    /// One-time migration for existing installs: turns on the new speculative MLX AI Polish flow
    /// and ensures non-experimental installs use the Most Accurate (`fluid-speech-pro`) default,
    /// returning a concise human-readable notice so the UI can inform the user that Yap switched.
    @discardableResult
    static func migrateDefaultLocalPolishIfNeeded(
        to url: URL = Paths.config,
        defaults: UserDefaults = .standard
    ) -> String? {
        guard !defaults.bool(forKey: defaultLocalPolishMigrationKey) else { return nil }
        defaults.set(true, forKey: defaultLocalPolishMigrationKey)
        guard case .object(var object) = savedFile(at: url) else { return nil }

        let oldPolish = (object["localPolish"] as? Bool) ?? false
        let oldModel = object["model"] as? String
        let isExperimental =
            oldModel == ModelID.canary.rawValue || oldModel == ModelID.lfm3.rawValue
            || oldModel == ModelID.tinyasr.rawValue

        var switchedPolish = false
        var switchedModel = false

        if !oldPolish {
            object["localPolish"] = true
            switchedPolish = true
        }
        if let oldModel, !oldModel.isEmpty, oldModel != ModelID.fluidPro.rawValue, !isExperimental {
            object["model"] = ModelID.fluidPro.rawValue
            switchedModel = true
        }
        guard switchedPolish || switchedModel else { return nil }
        writeJSONDictionary(object, to: url)

        let notice: String
        if switchedModel && switchedPolish {
            notice = "Switched to Most Accurate + on-device AI Polish — speculative MLX cleanup now pastes in ~0–16 ms at key-up."
        } else if switchedModel {
            notice = "Switched to Most Accurate (Fluid Speech Pro) with speculative on-device AI Polish."
        } else {
            notice = "Turned on on-device AI Polish by default — speculative MLX cleanup now runs in ~0–16 ms at key-up."
        }
        defaults.set(notice, forKey: pendingUpgradeNoticeKey)
        return notice
    }

    /// One-time migration for existing installs created when Mood tagging and LocalVQE noise cleanup
    /// defaulted to `false`: turns both on once and persists to `config.json`, while honoring any
    /// later opt-out by the user.
    @discardableResult
    static func migrateDefaultEnhancementsIfNeeded(
        to url: URL = Paths.config,
        defaults: UserDefaults = .standard
    ) -> Bool {
        guard !defaults.bool(forKey: defaultEnhancementsMigrationKey) else { return false }
        defaults.set(true, forKey: defaultEnhancementsMigrationKey)
        guard case .object(var object) = savedFile(at: url) else { return false }
        var changed = false
        if (object["meetingEmotionHeatmap"] as? Bool) != true {
            object["meetingEmotionHeatmap"] = true
            changed = true
        }
        if (object["meetingDenoiseBeforeTranscribe"] as? Bool) != true {
            object["meetingDenoiseBeforeTranscribe"] = true
            changed = true
        }
        if changed {
            writeJSONDictionary(object, to: url)
        }
        return changed
    }

    /// Writes the config atomically to `url`, preserving any unknown keys already present on disk.
    /// A file there that cannot be used is kept under another name first.
    func save(to url: URL = Paths.config) {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        var object: [String: Any] = [:]
        switch Self.savedFile(at: url) {
        case .missing: break
        case .object(let saved): object = saved
        case .damaged, .unreadable: guard Self.keepUnusable(url) else { return }
        }
        if let encoded = try? JSONEncoder().encode(self),
            let dict = try? JSONSerialization.jsonObject(with: encoded) as? [String: Any]
        {
            for (k, v) in dict { object[k] = v }
        }
        // Explicitly persist cleared optional hotkeys as `null` so absent-key defaults don't
        // resurrect a shortcut the user intentionally removed.
        if meetingHotkey == nil { object["meetingHotkey"] = NSNull() }
        if readClipboardHotkey == nil { object["readClipboardHotkey"] = NSNull() }
        if meetingBookmarkHotkey == nil { object["meetingBookmarkHotkey"] = NSNull() }
        if meetingNoteHotkey == nil { object["meetingNoteHotkey"] = NSNull() }
        if speakImageHotkey == nil { object["speakImageHotkey"] = NSNull() }
        if recapHotkey == nil { object["recapHotkey"] = NSNull() }
        if rewriteSelectionHotkey == nil { object["rewriteSelectionHotkey"] = NSNull() }
        if scanToCursorHotkey == nil { object["scanToCursorHotkey"] = NSNull() }
        Self.writeJSONDictionary(object, to: url)
    }

    private static func writeJSONDictionary(_ object: [String: Any], to url: URL) {
        guard var data = try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys])
        else { return }
        data.append(0x0A)
        try? data.write(to: url, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    /// The saved settings, or the defaults on a Mac that has none. A file that is there and cannot
    /// be used gives the defaults with Privacy Lock on, whatever it may have said, and stays as it is.
    /// So does the lock of one that can be read in two ways. (Privacy Mute is not kept in this file.)
    static func load(from url: URL = Paths.config) -> Config {
        let data: Data
        switch BoundedFile.read(url, maxBytes: maxFileBytes) {
        case .missing: return Config()
        case .data(let found): data = found
        case .refused, .failed:
            Log.info("config: \(url.path) is unreadable or over \(maxFileBytes / 1_048_576) MB; using defaults with Privacy Lock on")
            return lockedDefaults
        }
        do {
            var config = try JSONDecoder().decode(Config.self, from: data)
            if !config.ambientEncryptWithSecureEnclave, !StrictJSON.hasOneReading(data) {
                Log.info("config: \(url.path) can be read in more than one way; Privacy Lock is on")
                config.ambientEncryptWithSecureEnclave = true
            }
            return config
        } catch {
            Log.info("config: could not parse \(url.path) (\(error.localizedDescription)); using defaults with Privacy Lock on")
            return lockedDefaults
        }
    }

    private static var lockedDefaults: Config {
        var config = Config()
        config.ambientEncryptWithSecureEnclave = true
        return config
    }

    /// Why no dictation may be timed from its start to its send. `nil` when it may.
    ///
    /// `load` answers with the defaults for a file, or a switch, that is missing, and those have
    /// Ambient unlocked. That is not good enough here: the file has to say, in so many words, that Ambient is unlocked and that history is on. One that has the same key
    /// twice does not: which of the two counts depends on who reads it.
    ///
    /// Privacy Mute is kept by the running app, which is asked separately, and Yap writes none of
    /// it here. So it may be missing, but a file that does have it has to say that it is off.
    static func reasonNotToTimeSends(from url: URL = Paths.config) -> String? {
        struct Switches: Decodable {
            let history: Bool
            let ambientEncryptWithSecureEnclave: Bool
            let isMuted: Bool

            private enum CodingKeys: String, CodingKey {
                case history, ambientEncryptWithSecureEnclave
                case privacyMuted, privacyMuteUntil, ambientPrivacyMuteUntil
            }

            init(from decoder: Decoder) throws {
                let saved = try decoder.container(keyedBy: CodingKeys.self)
                history = try saved.decode(Bool.self, forKey: .history)
                ambientEncryptWithSecureEnclave = try saved.decode(
                    Bool.self, forKey: .ambientEncryptWithSecureEnclave)
                // Anything but `false` counts, `null` and damage too.
                let muted = saved.contains(.privacyMuted)
                    && (try? saved.decode(Bool.self, forKey: .privacyMuted)) != false
                // Any end at all counts, past or not: nothing here says what it is written in.
                let hasEnd = try [CodingKeys.privacyMuteUntil, .ambientPrivacyMuteUntil].contains {
                    try saved.contains($0) && !saved.decodeNil(forKey: $0)
                }
                isMuted = muted || hasEnd
            }
        }
        guard case .data(let data) = BoundedFile.read(url, maxBytes: maxFileBytes), StrictJSON.hasOneReading(data),
              let saved = try? JSONDecoder().decode(Switches.self, from: data)
        else {
            return "alo's settings file is missing, damaged or incomplete, so it does not say whether "
                + "Ambient is locked (changing any setting in the alo app writes it again)"
        }
        if !saved.history { return "dictation history is off" }
        if saved.isMuted { return "alo's settings file has a Privacy Mute in it that is not off" }
        return saved.ambientEncryptWithSecureEnclave ? "Ambient is locked with Touch ID" : nil
    }
}

/// Snapshot of the daemon that the `yap` CLI reads for `status` and `doctor`.
struct DaemonState: Codable, Equatable {
    var pid = ProcessInfo.processInfo.processIdentifier
    var phase = "starting"
    var model = ""
    var modelReady = false
    /// The main hotkey.
    var hotkey = ""
    /// Every hotkey Yap is listening for, the main one first.
    var hotkeys: [String] = []
    var hotkeyActive = false
    var paused = false
    var accessibility = false
    /// Allowed in every app. From macOS 27.3 the user can pick some only.
    var pasteEverywhere = false
    var microphone = "unknown"
    var error: String?
    var meetingRecording = false
    var meetingId: String?
    var meetingTitle: String?
    var meetingElapsedSeconds: Double?
    var meetingPhase: String?
    var ambientEnabled: Bool?
    var ambientPhase: String?
    var ambientRoute: String?

    func write() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(self) else { return }
        try? data.write(to: Paths.state, options: .atomic)
    }
}

struct HistoryTelemetry: Equatable, Sendable {
    var model: String?
    var path: String?
    var keyUpMs: Double?
    var tailMs: Double?
    var asrMs: Double?
    var formatMs: Double?
    var insertMs: Double?
    var speculateMs: Double?
    /// Speculative paths: the recognition share of `speculateMs`; the rest is formatting.
    var speculateAsrMs: Double?
    /// Speculative paths: captured audio after the end of the decode that was delivered. The
    /// recognizer never heard it; only the loudness gate judged it to be silence.
    var speculateUncoveredMs: Double?
    var silenceAtKeyUpMs: Double?
    /// Age of the recorder's newest buffer at key-up: audio that may still have been on its way.
    var captureLagMs: Double?
    var appBundleID: String?
    var handsFree: Bool?
    var lowLatencyAudio: Bool?
    var sent: Bool?
    /// "es>en" when the text was translated on its way out. What was said is in `raw`, unless
    /// the speech model translated it while listening.
    var translation: String?
}

struct HistoryEntry: Codable, Identifiable, Equatable {
    let at: String
    let text: String
    let raw: String?
    let audioSeconds: Double?
    let transcribeMs: Double?
    let delivery: String
    let model: String?
    let path: String?
    let keyUpMs: Double?
    let tailMs: Double?
    let asrMs: Double?
    let formatMs: Double?
    let insertMs: Double?
    let speculateMs: Double?
    let silenceAtKeyUpMs: Double?
    let appBundleID: String?
    let handsFree: Bool?
    let lowLatencyAudio: Bool?
    let sent: Bool?
    let emotion: String?
    let emotionScore: Double?
    /// Speaker label when Voice ID detects someone else spoke this dictation (nil for your own takes).
    let speaker: String?
    /// False when Voice ID matched another speaker (or clearly not your enrolled Voice ID).
    let isYou: Bool?
    /// Sync identifier of a dictation that arrived from a paired device (nil for this Mac's own).
    let syncId: String?
    /// Identifier of the paired device the dictation came from.
    let syncDevice: String?
    /// Where on that device it was dictated: `keyboard`, `app` or `actionButton`.
    let syncSource: String?
    /// The formatted text local AI polish was given, recorded only when polish ran and changed it. Absent
    /// otherwise, and in every entry written before this field existed. With `raw` (the model's output)
    /// and `text` (what was pasted) it shows which step changed a word.
    let rawBeforePolish: String?
    /// Speculative paths: the recognition share of `speculateMs`.
    let speculateAsrMs: Double?
    /// Speculative paths: captured audio after the end of the decode that was delivered.
    let speculateUncoveredMs: Double?
    /// Age of the recorder's newest buffer at key-up.
    let captureLagMs: Double?
    /// Name of this dictation's clip in `DictationAudioStore` (a file name, never a path). The
    /// clip is deleted after a day, so the name can outlive it. Absent when history was written
    /// by an older Yap or the dictation came from a paired device.
    let audioFile: String?

    init(
        at: String, text: String, raw: String?, audioSeconds: Double?, transcribeMs: Double?, delivery: String,
        model: String? = nil, path: String? = nil, keyUpMs: Double? = nil, tailMs: Double? = nil,
        asrMs: Double? = nil, formatMs: Double? = nil, insertMs: Double? = nil, speculateMs: Double? = nil,
        silenceAtKeyUpMs: Double? = nil, appBundleID: String? = nil, handsFree: Bool? = nil,
        lowLatencyAudio: Bool? = nil, sent: Bool? = nil,
        emotion: String? = nil, emotionScore: Double? = nil,
        speaker: String? = nil, isYou: Bool? = nil,
        syncId: String? = nil, syncDevice: String? = nil, syncSource: String? = nil,
        rawBeforePolish: String? = nil, speculateAsrMs: Double? = nil, speculateUncoveredMs: Double? = nil,
        captureLagMs: Double? = nil, audioFile: String? = nil
    ) {
        self.at = at
        self.text = text
        self.raw = raw
        self.audioSeconds = audioSeconds
        self.transcribeMs = transcribeMs
        self.delivery = delivery
        self.model = model
        self.path = path
        self.keyUpMs = keyUpMs
        self.tailMs = tailMs
        self.asrMs = asrMs
        self.formatMs = formatMs
        self.insertMs = insertMs
        self.speculateMs = speculateMs
        self.silenceAtKeyUpMs = silenceAtKeyUpMs
        self.appBundleID = appBundleID
        self.handsFree = handsFree
        self.lowLatencyAudio = lowLatencyAudio
        self.sent = sent
        self.emotion = emotion
        self.emotionScore = emotionScore
        self.speaker = speaker
        self.isYou = isYou
        self.syncId = syncId
        self.syncDevice = syncDevice
        self.syncSource = syncSource
        self.rawBeforePolish = rawBeforePolish
        self.speculateAsrMs = speculateAsrMs
        self.speculateUncoveredMs = speculateUncoveredMs
        self.captureLagMs = captureLagMs
        self.audioFile = audioFile
    }

    /// True unless Voice ID explicitly flagged this dictation as spoken by someone else.
    var isByMe: Bool { isYou != false }

    /// Typed mood when SenseVoice tagged this dictation clip.
    var parsedEmotion: MeetingEmotion? {
        emotion.flatMap(MeetingEmotion.init(rawValue:))
    }

    var id: String { "\(at)-\(text.prefix(24))" }

    var date: Date? {
        Self.dateParser.date(from: at)
    }

    /// Shared, since making a formatter costs far more than using one.
    private static let dateParser = ISO8601DateFormatter()
}

enum History {
    /// Serializes all `history.jsonl` reads and writes so concurrent `append` (at paste) and
    /// async `updateTags` (SenseVoice mood / Voice ID) can never race or lose a dictation.
    private static let ioQueue = DispatchQueue(label: "yap.history.io")
    private static let timestampLock = NSLock()
    private static let timestampFormatter = ISO8601DateFormatter()

    /// No change that rewrites the whole file is made to one larger than this: well over a hundred
    /// thousand dictations. Such a file is still added to, and its newest entries are still read.
    static let maxRewriteBytes = 64 * 1024 * 1024
    private static let newline = UInt8(ascii: "\n")

    /// The lines of the file, none when there is no file yet. Nil when it is there and cannot be
    /// read, is too large or is not text: then nothing may be written in its place.
    private static func lines(of url: URL, for change: StaticString) -> [Data]? {
        let reason: String
        switch BoundedFile.read(url, maxBytes: maxRewriteBytes) {
        case .missing: return []
        case .data(let data):
            // Parts of `data`, not copies.
            if String(data: data, encoding: .utf8) != nil { return data.split(separator: newline) }
            reason = "is damaged"
        case .refused: reason = "is over \(maxRewriteBytes / 1_048_576) MB or not a file"
        case .failed: reason = "cannot be read"
        }
        Log.info("history: \(url.lastPathComponent) \(reason); left as it is (\(change))")
        return nil
    }

    private static func rewrite(_ lines: [Data], to url: URL) -> Bool {
        var out = Data(capacity: lines.reduce(0) { $0 + $1.count + 1 })
        for line in lines {
            out.append(line)
            out.append(newline)
        }
        do {
            try out.write(to: url, options: .atomic)
        } catch {
            Log.info("history: could not save \(url.lastPathComponent) (code \((error as NSError).code))")
            return false
        }
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        return true
    }

    /// The most recent dictations, newest first.
    static func recent(_ limit: Int, from url: URL = Paths.history) -> [String] {
        entries(limit: limit, from: url).map(\.text)
    }

    /// Structured history entries, newest first. When `limit` is provided, reads only from the tail
    /// of the JSONL file so opening the menu or Settings stays fast even after thousands of takes.
    static func entries(limit: Int? = nil, from url: URL = Paths.history) -> [HistoryEntry] {
        ioQueue.sync {
            let rawLines: [Data]
            if let limit {
                guard limit > 0 else { return [] }
                rawLines = readTailLines(limit: limit, from: url).map { Data($0.utf8) }
            } else {
                rawLines = lines(of: url, for: "read") ?? []
            }
            let decoder = JSONDecoder()
            return rawLines.reversed().compactMap { try? decoder.decode(HistoryEntry.self, from: $0) }
        }
    }

    /// The dictations changed. A command that is about to end leaves it to the app, which looks at the
    /// file whenever it starts.
    private static func tellSearch(_ url: URL) {
        guard let index = YapGlobalSearchIndex.holding(history: url), index.writesInBackground else { return }
        index.historyChanged(at: url)
    }

    private static func readTailLines(limit: Int, from url: URL) -> [String] {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return [] }
        defer { try? handle.close() }
        guard let fileSize = try? handle.seekToEnd(), fileSize > 0 else { return [] }

        let chunkSize: UInt64 = 64 * 1024
        var offset = fileSize
        // Newest first, joined once at the end.
        var chunks: [Data] = []
        var newlineCount = 0

        while offset > 0 && newlineCount <= limit && fileSize - offset < UInt64(maxRewriteBytes) {
            let toRead = min(chunkSize, offset)
            offset -= toRead
            guard (try? handle.seek(toOffset: offset)) != nil,
                let chunk = try? handle.read(upToCount: Int(toRead)), !chunk.isEmpty
            else { break }
            newlineCount += chunk.reduce(0) { $0 + ($1 == 0x0A ? 1 : 0) }
            chunks.append(chunk)
        }
        var buffer = Data(chunks.reversed().joined())

        // If we started mid-file, drop the potentially truncated first partial line.
        if offset > 0, let firstNewline = buffer.firstIndex(of: 0x0A) {
            buffer = buffer.subdata(in: buffer.index(after: firstNewline)..<buffer.endIndex)
        }
        let text = String(decoding: buffer, as: UTF8.self)
        let lines = text.split(separator: "\n", omittingEmptySubsequences: true)
        return lines.suffix(limit).map(String.init)
    }

    /// Deletes the history and every dictation clip it linked to.
    static func clear(at url: URL = Paths.history) {
        ioQueue.sync {
            try? FileManager.default.removeItem(at: url)
        }
        // Outside `ioQueue`: a clip that is still being written may be waiting to update its line.
        DictationAudioStore.removeAll(historyURL: url)
        YapGlobalSearchIndex.holding(history: url)?.removeDictationsSync(nil)
    }

    /// Deletes a single matching dictation entry from `history.jsonl`, and its audio clip.
    static func delete(_ entry: HistoryEntry, at url: URL = Paths.history) {
        let clip: String? = ioQueue.sync {
            guard var lines = lines(of: url, for: "delete") else { return nil }
            let decoder = JSONDecoder()
            var removed: HistoryEntry?
            let index = lines.firstIndex { line in
                guard let decoded = try? decoder.decode(HistoryEntry.self, from: line),
                      decoded.at == entry.at && decoded.text == entry.text
                else { return false }
                removed = decoded
                return true
            }
            guard let index, let removed else { return nil }
            lines.remove(at: index)
            guard rewrite(lines, to: url) else { return nil }
            // The clip named on disk, not the one in the caller's copy of the entry.
            return removed.audioFile
        }
        DictationAudioStore.remove(file: clip, historyURL: url)
        YapGlobalSearchIndex.holding(history: url)?.removeDictationsSync(entry)
        tellSearch(url)
    }

    /// Points a dictation's history line at the clip that was actually saved: another name when
    /// AAC fell back to WAV, or none when the clip could not be written.
    static func setAudioFile(_ file: String?, at timestamp: String, text: String, in url: URL = Paths.history) {
        ioQueue.sync {
            guard var lines = lines(of: url, for: "audio file") else { return }
            for i in stride(from: lines.count - 1, through: 0, by: -1) {
                guard var obj = (try? JSONSerialization.jsonObject(with: lines[i])) as? [String: Any],
                      obj["at"] as? String == timestamp,
                      obj["text"] as? String == text
                else { continue }
                if let file, DictationAudioStore.isSafeFilename(file) {
                    obj["audioFile"] = file
                } else {
                    obj.removeValue(forKey: "audioFile")
                }
                guard let data = try? JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys]) else { return }
                lines[i] = data
                _ = rewrite(lines, to: url)
                return
            }
        }
    }

    /// Updates `emotion` and `emotionScore` on an existing history line (matching `at` and `text`)
    /// so async post-paste SenseVoice mood tagging never delays dictation delivery.
    static func updateEmotion(
        at timestamp: String,
        text: String,
        emotion: String,
        score: Double,
        in url: URL = Paths.history
    ) {
        updateTags(at: timestamp, text: text, emotion: emotion, score: score, speaker: nil, isYou: nil, in: url)
    }

    /// Updates mood and/or Voice ID speaker metadata on a recently appended dictation entry off the hot path.
    static func updateTags(
        at timestamp: String,
        text: String,
        emotion: String? = nil,
        score: Double? = nil,
        speaker: String? = nil,
        isYou: Bool? = nil,
        in url: URL = Paths.history
    ) {
        guard emotion != nil || speaker != nil || isYou != nil else { return }
        ioQueue.sync {
            guard var lines = lines(of: url, for: "tags") else { return }
            for i in stride(from: lines.count - 1, through: 0, by: -1) {
                guard var obj = (try? JSONSerialization.jsonObject(with: lines[i])) as? [String: Any],
                      obj["at"] as? String == timestamp,
                      obj["text"] as? String == text
                else { continue }
                if let emotion { obj["emotion"] = emotion }
                if let score { obj["emotionScore"] = (score * 1000).rounded() / 1000 }
                if let speaker { obj["speaker"] = speaker }
                if let isYou { obj["isYou"] = isYou }
                guard let data = try? JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys]) else { return }
                lines[i] = data
                _ = rewrite(lines, to: url)
                return
            }
        }
        tellSearch(url)
    }

    /// Adds dictations that arrived from a paired device, each at its place in time. Entries whose
    /// `syncId` is already in the file are skipped, so importing the same batch twice changes
    /// nothing. Returns how many were added: none when the file is there and cannot be read, which
    /// leaves it as it was.
    @discardableResult
    static func importSynced(_ incoming: [HistoryEntry], to url: URL = Paths.history) -> Int {
        let candidates = incoming.filter { $0.syncId?.isEmpty == false }
        guard !candidates.isEmpty else { return 0 }
        defer { tellSearch(url) }
        return ioQueue.sync {
            guard var lines = lines(of: url, for: "sync") else { return 0 }
            let decoder = JSONDecoder()
            var known = Set<String>()
            let syncKey = Data("\"syncId\"".utf8)
            for line in lines where line.range(of: syncKey) != nil {
                if let id = (try? decoder.decode(HistoryEntry.self, from: line))?.syncId {
                    known.insert(id.lowercased())
                }
            }
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            var fresh: [(at: String, line: Data)] = []
            for entry in candidates {
                guard let id = entry.syncId?.lowercased(), known.insert(id).inserted,
                      let line = try? encoder.encode(entry)
                else { continue }
                fresh.append((entry.at, line))
            }
            guard !fresh.isEmpty else { return 0 }
            fresh.sort { $0.at < $1.at }

            func timestamp(_ line: Data) -> String {
                (try? decoder.decode(HistoryEntry.self, from: line))?.at ?? ""
            }
            if let last = lines.last, fresh[0].at < timestamp(last) {
                // Something older than the newest line: merge by time, existing lines first on ties.
                let existing = lines.map { (at: timestamp($0), line: $0) }
                var merged: [Data] = []
                merged.reserveCapacity(existing.count + fresh.count)
                var next = 0
                for item in existing {
                    while next < fresh.count, fresh[next].at < item.at {
                        merged.append(fresh[next].line)
                        next += 1
                    }
                    merged.append(item.line)
                }
                merged.append(contentsOf: fresh[next...].map(\.line))
                lines = merged
            } else {
                lines.append(contentsOf: fresh.map(\.line))
            }
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            return rewrite(lines, to: url) ? fresh.count : 0
        }
    }

    /// Writes a dictation's history line and saves its audio beside it, linked by `audioFile`,
    /// then returns the line's timestamp. The clip is encoded in the background, after this
    /// returns. With `keepsHistory` off nothing is written: there is no line, `audio` is never
    /// asked for, and no audio is kept.
    @discardableResult
    static func record(
        keepsHistory: Bool,
        text: String, raw: String?, audioSeconds: Double, transcribeMs: Double, delivery: String,
        telemetry: HistoryTelemetry? = nil, rawBeforePolish: String? = nil,
        audio: (() -> DictationAudioStore.Audio?)? = nil, to url: URL = Paths.history,
        mayRecord: () -> Bool = { true }
    ) -> String? {
        guard keepsHistory, mayRecord() else { return nil }
        let clip = audio?().flatMap { $0.isEmpty ? nil : $0 }
        let clipName = clip == nil ? nil : DictationAudioStore.newFilename()
        let at = append(
            text: text, raw: raw, audioSeconds: audioSeconds, transcribeMs: transcribeMs, delivery: delivery,
            telemetry: telemetry, rawBeforePolish: rawBeforePolish, audioFile: clipName, to: url)
        if let clip, let clipName {
            DictationAudioStore.save(clip, named: clipName, historyURL: url) { saved in
                if saved != clipName { setAudioFile(saved, at: at, text: text, in: url) }
            }
        }
        return at
    }

    /// `raw` is the model's output, recorded only when formatting changed it. `rawBeforePolish` is the
    /// formatted text local AI polish rewrote, recorded only when it is given and differs from `text`.
    /// `audioFile` names the dictation's clip in `DictationAudioStore`; an unsafe name is dropped.
    /// `date` is when it was said, for one that was not said just now.
    @discardableResult
    static func append(
        text: String, raw: String?, audioSeconds: Double, transcribeMs: Double?, delivery: String,
        telemetry: HistoryTelemetry? = nil, rawBeforePolish: String? = nil, audioFile: String? = nil,
        at date: Date = Date(), to url: URL = Paths.history
    ) -> String {
        timestampLock.lock()
        let at = timestampFormatter.string(from: date)
        timestampLock.unlock()
        let round1: (Double) -> Double = { ($0 * 10).rounded() / 10 }
        var entry: [String: Any] = [
            "at": at,
            "text": text,
            "audioSeconds": (audioSeconds * 100).rounded() / 100,
            "delivery": delivery,
        ]
        if let transcribeMs { entry["transcribeMs"] = transcribeMs.rounded() }
        if let raw, raw != text { entry["raw"] = raw }
        if let rawBeforePolish, !rawBeforePolish.isEmpty, rawBeforePolish != text {
            entry["rawBeforePolish"] = rawBeforePolish
        }
        if let audioFile, DictationAudioStore.isSafeFilename(audioFile) { entry["audioFile"] = audioFile }
        if let t = telemetry {
            if let v = t.model { entry["model"] = v }
            if let v = t.path { entry["path"] = v }
            if let v = t.keyUpMs { entry["keyUpMs"] = round1(v) }
            if let v = t.tailMs { entry["tailMs"] = round1(v) }
            if let v = t.asrMs { entry["asrMs"] = round1(v) }
            if let v = t.formatMs { entry["formatMs"] = round1(v) }
            if let v = t.insertMs { entry["insertMs"] = round1(v) }
            if let v = t.speculateMs { entry["speculateMs"] = round1(v) }
            if let v = t.speculateAsrMs { entry["speculateAsrMs"] = round1(v) }
            if let v = t.speculateUncoveredMs { entry["speculateUncoveredMs"] = round1(v) }
            if let v = t.silenceAtKeyUpMs { entry["silenceAtKeyUpMs"] = round1(v) }
            if let v = t.captureLagMs { entry["captureLagMs"] = round1(v) }
            if let v = t.appBundleID { entry["appBundleID"] = v }
            if let v = t.handsFree { entry["handsFree"] = v }
            if let v = t.lowLatencyAudio { entry["lowLatencyAudio"] = v }
            if let v = t.sent { entry["sent"] = v }
            if let v = t.translation { entry["translation"] = v }
        }
        guard var data = try? JSONSerialization.data(withJSONObject: entry, options: [.sortedKeys]) else { return at }
        data.append(0x0A)
        ioQueue.sync {
            // Only ever added to: a file that cannot be opened just now is not one to start over.
            func openToAppend() -> Int32 { open(url.path, O_WRONLY | O_APPEND | O_CREAT | O_CLOEXEC, 0o600) }
            var file = openToAppend()
            if file < 0, errno == ENOENT {
                try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                file = openToAppend()
            }
            guard file >= 0 else {
                Log.info("history: a dictation could not be added to \(url.lastPathComponent) (errno \(errno))")
                return
            }
            let handle = FileHandle(fileDescriptor: file, closeOnDealloc: true)
            defer { try? handle.close() }
            do {
                try handle.write(contentsOf: data)
            } catch {
                Log.info("history: a dictation could not be added to \(url.lastPathComponent) (code \((error as NSError).code))")
            }
        }
        tellSearch(url)
        return at
    }
}

/// Versioned, idempotent background migration runner for local derived data (voiceprints,
/// speaker matching, Vibes personas, mood tags). Whenever a Yap update improves a local
/// algorithm and increments `currentVersion`, existing data is recalculated once automatically
/// in the background without blocking startup or overwriting user edits.
enum DataMigrationRunner {
    static let currentVersion = 1

    struct Report: Equatable, Sendable {
        let fromVersion: Int
        let toVersion: Int
        var repairedEmbeddingsSessions: Int = 0
        var backfilledVoiceprintSamples: Int = 0
        var retroactivelyUpdatedSessions: Int = 0
        var newlyLabeledSpeakers: Int = 0
        var newlySuggestedSpeakers: Int = 0
        var retiredAudiolessSessions: Int = 0
        var clearedStalePersonas: Bool = false
        var shouldTriggerMoodBackfill: Bool = false
    }

    @discardableResult
    static func runIfNeeded(
        sensitivity: SpeakerMatchSensitivity,
        defaults: UserDefaults = .standard,
        meetingsRoot: URL = MeetingStore.rootDirectory,
        personaCacheURL: URL = VibePersonaGenerator.defaultCacheURL,
        speakerPersonaCacheURL: URL = VibePersonaGenerator.speakerCacheURL
    ) -> Report? {
        let stored = defaults.integer(forKey: Config.dataMigrationVersionKey)
        guard stored < currentVersion else { return nil }
        var report = Report(fromVersion: stored, toVersion: currentVersion)

        if stored < 1 {
            // v1: Repair 512-d Metal-padded WeSpeaker embeddings, recover skipped voiceprint
            // samples, retroactively apply tuned speaker matching across saved meetings/Ambient
            // episodes, retire audio-less sessions from "hasn't been read yet", and invalidate
            // pre-v2 Vibes persona caches.
            report.repairedEmbeddingsSessions = MeetingStore.repairPaddedEmbeddings(root: meetingsRoot)
            report.backfilledVoiceprintSamples = MeetingStore.backfillVoiceprintsFromLabeledSessions(root: meetingsRoot)
            let matched = MeetingStore.retroactivelyMatchSavedSessions(
                sensitivity: sensitivity, root: meetingsRoot)
            report.retroactivelyUpdatedSessions = matched.updatedSessions
            report.newlyLabeledSpeakers = matched.newlyLabeledSpeakers
            report.newlySuggestedSpeakers = matched.newlySuggestedSpeakers
            report.retiredAudiolessSessions = MeetingStore.retireAudiolessSessionsFromMoodScan(root: meetingsRoot)

            let fm = FileManager.default
            var cleared = false
            for url in [personaCacheURL, speakerPersonaCacheURL] where fm.fileExists(atPath: url.path) {
                try? fm.removeItem(at: url)
                cleared = true
            }
            report.clearedStalePersonas = cleared
            report.shouldTriggerMoodBackfill = true
        }

        defaults.set(currentVersion, forKey: Config.dataMigrationVersionKey)
        return report
    }
}

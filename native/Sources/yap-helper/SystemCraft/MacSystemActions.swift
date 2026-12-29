import CoreGraphics
import Foundation

/// What is locked at this moment. Asked again every time, never kept: a lock that comes on between
/// two questions has to be seen by the second.
struct MacSystemPrivacy: Equatable, Sendable {
    /// Ambient's Privacy Mute (the Privacy Lock) is on, or was just asked for.
    var privacyLocked: Bool
    /// The Ambient Vault is on.
    var vaultLocked: Bool
    /// The screen is locked, or somebody else is at this Mac.
    var macLocked: Bool

    var isClosed: Bool { privacyLocked || vaultLocked || macLocked }

    /// Whether nothing may be dictated. The vault is no lock here, as for a meeting (`MeetingStartGate`):
    /// it seals Ambient, and a take is not Ambient.
    var isDictationLocked: Bool { privacyLocked || macLocked }

    static let open = MacSystemPrivacy(privacyLocked: false, vaultLocked: false, macLocked: false)
    /// Before anybody could be asked.
    static let closed = MacSystemPrivacy(privacyLocked: true, vaultLocked: true, macLocked: true)

    static var isMacLocked: Bool {
        !PhoneSyncPasteTarget.sessionUnlocked(CGSessionCopyCurrentDictionary() as? [String: Any])
    }

    /// What this app has on, and what is saved: another process may have written the settings, and ones
    /// that cannot be read are a lock. Read from the disk each time.
    static func now(
        isPrivacyMuted: Bool, isVaultOn: Bool, isMacLocked: Bool = Self.isMacLocked,
        saved: (privacy: Bool, vault: Bool) = JournalCLI.savedLocks()
    ) -> MacSystemPrivacy {
        MacSystemPrivacy(
            privacyLocked: isPrivacyMuted || saved.privacy, vaultLocked: isVaultOn || saved.vault,
            macLocked: isMacLocked)
    }

    /// Why nothing is dictated now, in words for the user. Nil when it is.
    var dictationRefusal: String? {
        if macLocked { return "This Mac is locked" }
        return privacyLocked ? "Privacy Mute is on, or alo can’t read its settings" : nil
    }
}

/// Whether a meeting may begin to be recorded now, for what offers it and for what then does it.
/// Asked anew by each, like `MacSystemPrivacy`. What cannot be told is a no.
struct MeetingStartGate: Equatable, Sendable {
    /// Privacy Mute is on or was just asked for, the Mac is locked, or the saved settings have a lock
    /// in them or cannot be read. The vault is no lock here: it seals Ambient.
    var isLocked: Bool
    /// alo is paused.
    var isPaused: Bool
    /// Ghost Mode is on, here or nearby. Nil when that cannot be told.
    var isGhost: Bool?
    /// In a meeting with contacts, or on the way into one.
    var isWithContacts: Bool

    var mayStart: Bool { refusal == nil }

    /// Why not, in words for the user. Nil when it may.
    var refusal: String? {
        if isLocked { return "Privacy Mute is on, or alo can’t read its settings" }
        if isPaused { return "alo is paused" }
        if isGhost != false { return "Ghost Mode is on, here or nearby" }
        return isWithContacts ? "End the meeting with contacts first" : nil
    }

    static let closed = MeetingStartGate(isLocked: true, isPaused: true, isGhost: nil, isWithContacts: true)

    init(isLocked: Bool, isPaused: Bool, isGhost: Bool?, isWithContacts: Bool) {
        self.isLocked = isLocked
        self.isPaused = isPaused
        self.isGhost = isGhost
        self.isWithContacts = isWithContacts
    }

    /// - Parameter isSavedLocked: read from the disk each time. Another process may have written it.
    init(
        privacy: MacSystemPrivacy, isPaused: Bool, isGhost: Bool?, isWithContacts: Bool,
        isSavedLocked: Bool = JournalCLI.isMeetingLocked()
    ) {
        self.init(
            isLocked: privacy.privacyLocked || privacy.macLocked || isSavedLocked,
            isPaused: isPaused, isGhost: isGhost, isWithContacts: isWithContacts)
    }
}

/// What macOS may ask of Yap, whichever way it asks: a Service, a hardware button, a widget or a
/// Shortcut. `AppDelegate` fills it in once, and each action keeps the checks of the hotkey, menu
/// item or button it stands in for.
///
/// Called on the main thread, except the ones marked `@Sendable`. Nothing that goes through here
/// is ever logged.
struct MacSystemActions {
    // Meetings
    var isRecordingMeeting: () -> Bool = { false }
    var meetingGate: () -> MeetingStartGate = { .closed }
    /// False when it could not be started. Asks `meetingGate` itself, last of all.
    var startMeeting: () -> Bool = { false }
    var stopMeeting: () -> Void = {}
    /// Bookmarks this second of the meeting being recorded. False when there is none.
    var markMoment: () -> Bool = { false }
    /// Pins `text` to this second of the meeting being recorded. False when there is none.
    var pinNote: (_ text: String) -> Bool = { _ in false }

    // Dictation
    var pushToTalkDown: () -> Void = {}
    var pushToTalkUp: () -> Void = {}

    // Ambient
    var setPrivacyMute: (_ on: Bool) -> Void = { _ in }
    var openQuickCatchUp: () -> Void = {}

    // Playback
    /// Moves the recording that was played last by this many seconds. False when none is open.
    var jogPlayback: (_ seconds: Double) -> Bool = { _ in false }

    // Text and files
    /// The text rewritten by the model on this Mac, past the rewrite guard. Nil when it gave no answer.
    var rewriteText: @Sendable (_ text: String, _ bundleID: String?) async -> String? = { _, _ in nil }
    var readAloud: (_ text: String) -> Void = { _ in }
    var transcribeFile: (_ url: URL) -> Void = { _ in }

    // The library
    var searchMeetings: (_ query: String) -> Void = { _ in }
    var openMeeting: (_ id: String) -> Void = { _ in }

    // The app around them
    /// What is locked now. Any thread.
    var privacy: @Sendable () -> MacSystemPrivacy = { .closed }
    /// How often anything was locked or forgotten so far (`MacPrivacyEpoch`). Any thread.
    var privacyEpoch: @Sendable () -> UInt64 = { 0 }
    /// A short message in Yap's floating indicator. Never anything the user said, selected or named.
    var notify: (_ symbol: String, _ title: String, _ detail: String?) -> Void = { _, _, _ in }
    /// Yap itself starts or stops being heard, other than through `Speaker`: what its microphones
    /// pick up meanwhile is left out of every recording and transcript.
    var setReadBackActive: (_ on: Bool) -> Void = { _ in }
}

/// One group of system features, with its place in the app's life. Main thread.
protocol MacSystemPack: AnyObject {
    /// Once, at the end of launch.
    func install(_ actions: MacSystemActions, config: Config)
    func configChanged(from old: Config, to new: Config)
    /// The dictation key went down. Must return at once.
    func dictationWillBegin(config: Config)
    /// Text the user asked by hand to hear. True when this pack takes it, instead of `Speaker`.
    func readAloud(_ text: String) -> Bool
    /// The user wants quiet (Esc, or the Read Aloud shortcut). True when this pack was speaking.
    func stopSpeaking() -> Bool
    /// Something was locked or forgotten just now: what is under way with anything private ends,
    /// and none of it is used.
    func privacyClosed()
    func shutdown()
}

extension MacSystemPack {
    func install(_ actions: MacSystemActions, config: Config) {}
    func configChanged(from old: Config, to new: Config) {}
    func dictationWillBegin(config: Config) {}
    func readAloud(_ text: String) -> Bool { false }
    func stopSpeaking() -> Bool { false }
    func privacyClosed() {}
    func shutdown() {}
}

/// Every pack, as the one thing `AppDelegate` holds. A new pack is one more line here.
final class MacSystemPacks {
    let craft = SystemCraftPack()
    let captureHardware = CaptureHardwarePack()
    let systemSurface = SystemSurfacePack()

    private(set) lazy var all: [any MacSystemPack] = [craft, captureHardware, systemSurface]
    private var isInstalled = false

    func install(_ actions: MacSystemActions, config: Config) {
        guard !isInstalled else { return }
        isInstalled = true
        all.forEach { $0.install(actions, config: config) }
    }

    /// Nothing before `install`, which is given the settings as they are then.
    func configChanged(from old: Config, to new: Config) {
        guard isInstalled else { return }
        all.forEach { $0.configChanged(from: old, to: new) }
    }

    func dictationWillBegin(config: Config) {
        guard isInstalled else { return }
        all.forEach { $0.dictationWillBegin(config: config) }
    }

    func readAloud(_ text: String) -> Bool {
        isInstalled && all.contains { $0.readAloud(text) }
    }

    @discardableResult
    func stopSpeaking() -> Bool {
        guard isInstalled else { return false }
        return all.reduce(false) { $1.stopSpeaking() || $0 }
    }

    func privacyClosed() {
        guard isInstalled else { return }
        all.forEach { $0.privacyClosed() }
    }

    func shutdown() {
        guard isInstalled else { return }
        isInstalled = false
        all.reversed().forEach { $0.shutdown() }
    }
}

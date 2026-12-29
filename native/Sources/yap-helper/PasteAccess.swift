import AppKit

/// The permission that lets alo paste for the user and notice keys like fn or Right ⌘. alo works
/// without it: a plain shortcut starts a take and the words wait on the clipboard (`PlainShortcuts`,
/// `ReadyToPasteCard`).
enum PasteAccess {
    /// Opens the page the permission is on, on every macOS.
    static let settingsPane = "Privacy_Accessibility"

    static var thisMac: OperatingSystemVersion { ProcessInfo.processInfo.operatingSystemVersion }

    /// What System Settings calls that page. macOS 27.3 renamed it, and left the name
    /// "Accessibility" to a page alo is never listed on.
    static func pageName(for version: OperatingSystemVersion = thisMac) -> String {
        hasChooseApps(version) ? "System & App Protection Override" : "Accessibility"
    }

    /// How to allow alo there. The renamed page does not list an app until it is added by hand, and
    /// can limit it to the apps the user picks.
    static func steps(for version: OperatingSystemVersion = thisMac) -> String {
        hasChooseApps(version)
            ? "Click + and add alo. Choose Apps limits it to the apps you pick."
            : "Turn on alo in the list."
    }

    /// From macOS 27.3 the user can allow some apps only.
    static func hasChooseApps(_ version: OperatingSystemVersion = thisMac) -> Bool {
        (version.majorVersion, version.minorVersion) >= (27, 3)
    }

    /// Whether alo may paste into this app, or into every app when there is none to name. A ⌘V posted
    /// to an app the user left out is dropped without a word. Never cached: it can change at any time.
    ///
    /// Before macOS 27.3 there is no Choose Apps, and the one switch is the whole answer. From then on
    /// an app alo cannot ask about counts as left out: the words are copied instead.
    static func allows(
        _ bundleID: String?, on version: OperatingSystemVersion = thisMac,
        isTrusted: () -> Bool = { AXIsProcessTrusted() }, question: TargetQuestion? = TargetQuestion.system
    ) -> Bool {
        guard isTrusted() else { return false }
        guard hasChooseApps(version) else { return true }
        guard let question else { return false }
        return question.ask(bundleID ?? question.allApplications)
    }

    /// How macOS is asked about one app.
    struct TargetQuestion {
        var allApplications: String
        var ask: (_ target: String) -> Bool

        /// Nil when this Mac has no such question.
        static let system: TargetQuestion? = {
            #if canImport(AppKit, _version: 2775.30)
                // The SDK of macOS 27.3, which has the names.
                guard #available(macOS 27.3, *) else { return nil }
                return TargetQuestion(
                    option: kAXTrustedCheckOptionTargetBundleIdentifier as String,
                    allApplications: kAXTrustedCheckTargetAllApplications as String)
            #else
                return looked(up: constant)
            #endif
        }()

        /// By name, so that a build made with an older Xcode can ask as well.
        static func looked(up constant: (String) -> String?) -> TargetQuestion? {
            guard let option = constant("kAXTrustedCheckOptionTargetBundleIdentifier"),
                let all = constant("kAXTrustedCheckTargetAllApplications")
            else { return nil }
            return TargetQuestion(option: option, allApplications: all)
        }

        init(allApplications: String, ask: @escaping (String) -> Bool) {
            self.allApplications = allApplications
            self.ask = ask
        }

        private init(option: String, allApplications: String) {
            self.init(allApplications: allApplications) { target in
                AXIsProcessTrustedWithOptions([option: target] as CFDictionary)
            }
        }

        static func constant(_ name: String) -> String? {
            let anywhere = UnsafeMutableRawPointer(bitPattern: -2)  // RTLD_DEFAULT
            guard let symbol = dlsym(anywhere, name) else { return nil }
            return symbol.assumingMemoryBound(to: CFString?.self).pointee as String?
        }
    }

    /// How much the user allows.
    enum Scope: Equatable {
        case none, chosenApps, allApps

        init(isTrusted: Bool, isEverywhere: Bool) {
            self = !isTrusted ? .none : isEverywhere ? .allApps : .chosenApps
        }

        static var now: Scope { Scope(isTrusted: AXIsProcessTrusted(), isEverywhere: PasteAccess.allows(nil)) }
    }

    /// What to do when the permission may not be what it was a moment ago.
    enum Step: Equatable {
        case nothing
        /// The shortcut that started a take has to be there to end it.
        case afterTheTake
        case apply
        /// The keys are not alo's to watch any more, also in the middle of a take.
        case giveUpKeys

        static func next(from old: Scope, to new: Scope, isTaking: Bool, lacksTap: Bool) -> Step {
            if new == .none, old != .none { return .giveUpKeys }
            guard new != old || (new != .none && lacksTap) else { return .nothing }
            return isTaking ? .afterTheTake : .apply
        }
    }
}

/// What alo needs the permission for. Nobody is asked for it before they use one of these.
enum AppControlFeature: CaseIterable {
    case paste, modifierKeys, meetingMoments, rewriteSelection, scanToCursor, screenContext

    var title: String {
        switch self {
        case .paste: return "Paste for you"
        case .modifierKeys: return "Keys like fn and Right ⌘"
        case .meetingMoments: return "Bookmarks from any app"
        case .rewriteSelection: return "Rewrite Selection"
        case .scanToCursor: return "Scan to Cursor"
        case .screenContext: return "Use what’s on screen"
        }
    }

    /// Why it cannot do without.
    var reason: String {
        switch self {
        case .paste: return "Pasting presses ⌘V in the app you are using. Until you allow it, alo copies your words and you press ⌘V."
        case .modifierKeys: return "To notice a key like this, alo has to see the keys you press. A shortcut with a regular key works without."
        case .meetingMoments: return "This shortcut is only alo’s during a meeting, so alo has to see the keys you press. The bookmark button works without."
        case .rewriteSelection: return "alo reads the text you selected in another app, and puts the new text in its place."
        case .scanToCursor: return "alo puts the line you pick where you are typing, in another app."
        case .screenContext: return "alo reads the names in the window in front of you. Until you allow it, words are spelled as they sound."
        }
    }

    static let allowTitle = "Allow alo"
    static let dismissTitle = "Keep using Microphone only"

    /// What works with nothing but the microphone.
    static let microphoneOnly = "With the microphone only, alo writes down what you say on this Mac and copies it. You paste with ⌘V."
    /// What the permission adds.
    static let unlocks = "It lets alo paste into your apps, use keys like fn and Right ⌘, Rewrite Selection, Scan to Cursor, and read names on screen."
}

extension PasteAccess.Scope {
    var label: String {
        switch self {
        case .none: return "Optional"
        case .chosenApps: return "Allowed in the apps you chose"
        case .allApps: return PasteAccess.hasChooseApps() ? "Allowed in all apps" : "Allowed"
        }
    }

    /// In the corner of the row that says what it covers.
    var shortLabel: String {
        switch self {
        case .none: return "Microphone only"
        case .chosenApps: return "Chosen apps"
        case .allApps: return PasteAccess.hasChooseApps() ? "All apps" : "Allowed"
        }
    }

    var explanation: String {
        switch self {
        case .none: return "\(AppControlFeature.microphoneOnly) Allowing more is optional. \(AppControlFeature.unlocks)"
        case .chosenApps: return "alo pastes in the apps you chose, and copies your words in any other. \(PasteAccess.pageName()) in System Settings has the list."
        case .allApps: return AppControlFeature.unlocks
        }
    }

    /// Under the shortcuts, where it decides which of them work. Nil when they all do.
    func shortcutNote(shortcut: String, plainShortcut: String) -> String? {
        switch self {
        case .none:
            return "\(shortcut) starts a dictation, and you paste it with ⌘V. Click a faded shortcut to see what it needs."
        case .chosenApps:
            return "In an app you did not choose, \(plainShortcut) starts a dictation and copies it."
        case .allApps:
            return nil
        }
    }
}

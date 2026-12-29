import AppKit
import SwiftUI
import XCTest

@testable import yap_helper

/// A clipboard in memory. A process without a pasteboard server, such as an agent's or a build
/// machine's, has an `NSPasteboard` that keeps nothing and never counts a change.
final class MemoryClipboard: DeliveryClipboard {
    private(set) var changeCount = 1
    private(set) var pasteboardItems: [NSPasteboardItem]? = []
    private(set) var isPromised = false

    init(_ text: String? = nil) { if let text { copy(text) } }

    var text: String? { string(forType: .string) }

    func copy(_ text: String) {
        let item = NSPasteboardItem()
        item.setString(text, forType: .string)
        clearContents()
        writeObjects([item])
    }

    func string(forType type: NSPasteboard.PasteboardType) -> String? {
        pasteboardItems?.lazy.compactMap { $0.string(forType: type) }.first
    }

    @discardableResult func clearContents() -> Int {
        changeCount += 1
        pasteboardItems = []
        isPromised = false
        return changeCount
    }

    @discardableResult func writeObjects(_ objects: [NSPasteboardWriting]) -> Bool {
        pasteboardItems = objects.compactMap { $0 as? NSPasteboardItem }
        return true
    }

    @discardableResult func declareTypes(_ types: [NSPasteboard.PasteboardType], owner: Any?) -> Int {
        clearContents()
        isPromised = true
        return changeCount
    }
}

/// An app in front that takes a paste, without a real one, a real clipboard or a real key.
final class FakeDesk {
    let board = MemoryClipboard("the user's own")
    var front: (pid: pid_t, bundleID: String?) = (41, "com.example.notes")
    var allows: (String?) -> Bool
    var focus = Inserter.Focus.text
    private(set) var presses = 0

    init(allows: Bool = true) { self.allows = { _ in allows } }

    var target: Inserter.FocusSnapshot { .init(pid: front.pid, bundleID: front.bundleID, element: nil) }

    var desk: Inserter.Desk {
        Inserter.Desk(
            pasteboard: board, target: { self.target }, frontApp: { self.front }, allows: { self.allows($0) },
            focus: { _ in self.focus }, pressPaste: { self.presses += 1 })
    }
}

/// One permission at a time, asked for when it is needed, and nothing let out while anything is locked.
final class GradualPermissionsTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("yap-gradual-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() {
        Inserter.privacyClosed()
        try? FileManager.default.removeItem(at: folder)
    }

    private func privacy(
        muted: Bool = false, vault: Bool = false, mac: Bool = false, saved: String? = nil
    ) throws -> MacSystemPrivacy {
        let url = folder.appendingPathComponent("config-\(UUID().uuidString).json")
        if let saved { try Data(saved.utf8).write(to: url) }
        return .now(
            isPrivacyMuted: muted, isVaultOn: vault, isMacLocked: mac,
            saved: JournalCLI.savedLocks(configURL: url, env: [:]))
    }

    /// Every lock there is for a dictation. The vault is none (`testAmbientVaultDoesNotBlockDictation`).
    private func everyLock() throws -> [(name: String, privacy: MacSystemPrivacy)] {
        [
            ("Privacy Mute", try privacy(muted: true)),
            ("the screen lock", try privacy(mac: true)),
            ("a saved Privacy Lock", try privacy(saved: #"{"privacyLocked": true}"#)),
            ("a saved Privacy Mute", try privacy(saved: #"{"privacyMuted": true}"#)),
            ("settings that cannot be read", try privacy(saved: "{ not json")),
            ("settings with two readings", try privacy(saved: #"{"privacyLocked": false, "privacyLocked": true}"#)),
            ("settings with the vault in them twice", try privacy(
                saved: #"{"ambientEncryptWithSecureEnclave": true, "ambientEncryptWithSecureEnclave": false}"#)),
            ("settings over 4 MB", try privacy(saved: "{}" + String(repeating: " ", count: 4 * 1024 * 1024))),
            ("a folder where the settings should be", .now(
                isPrivacyMuted: false, isVaultOn: false, isMacLocked: false,
                saved: JournalCLI.savedLocks(configURL: folder, env: [:]))),
        ]
    }

    /// As `AppDelegate.dictationPrivacyPass` makes it.
    private func dictationPass(
        _ privacy: @escaping @Sendable () -> MacSystemPrivacy, epoch: @escaping @Sendable () -> UInt64 = { 0 }
    ) -> MacPrivacyPass? {
        MacPrivacyPass(privacy: privacy, epoch: epoch, isOpen: { !$0.isDictationLocked })
    }

    // MARK: - Locks

    func testEveryLockClosesAndNoSettingsAreNotALock() throws {
        XCTAssertFalse(try privacy().isClosed)
        XCTAssertFalse(try privacy(saved: #"{"ambientEncryptWithSecureEnclave": false}"#).isClosed)
        XCTAssertNil(try privacy().dictationRefusal)
        XCTAssertFalse(try privacy(saved: "{}" + String(repeating: " ", count: 4 * 1024 * 1024 - 2)).isClosed, "4 MB is not over it")
        for lock in try everyLock() {
            XCTAssertTrue(lock.privacy.isClosed, lock.name)
            XCTAssertTrue(lock.privacy.isDictationLocked, lock.name)
            XCTAssertNotNil(lock.privacy.dictationRefusal, lock.name)
        }
    }

    func testAFolderThatCannotBeReadIsALock() throws {
        // A folder where the file should be: there, and not to be read.
        let locks = JournalCLI.savedLocks(configURL: folder, env: [:])
        XCTAssertTrue(locks.privacy)
        XCTAssertTrue(locks.vault)
    }

    /// Switched on here, or only saved: the vault seals Ambient, and a dictation goes where it always goes.
    func testAmbientVaultDoesNotBlockDictation() throws {
        let vaults = [
            ("on", try privacy(vault: true)),
            ("saved", try privacy(saved: #"{"ambientEncryptWithSecureEnclave": true}"#)),
        ]
        for (name, vault) in vaults {
            XCTAssertTrue(vault.vaultLocked, name)
            XCTAssertFalse(vault.isDictationLocked, name)
            XCTAssertNil(vault.dictationRefusal, name)
            // Closed as ever for Ambient, and for what macOS and Catch-Up ask.
            XCTAssertTrue(vault.isClosed, name)
            XCTAssertNil(MacPrivacyPass(privacy: { vault }, epoch: { 0 }), name)

            let epoch = MacPrivacyEpoch()
            nonisolated(unsafe) var now = vault
            let pass = try XCTUnwrap(dictationPass({ now }, epoch: { epoch.count }), name)
            XCTAssertTrue(pass.isValid, name)

            for isArmed in [true, false] {
                let desk = FakeDesk()
                let prepared = Inserter.prepare(config: Config(), desk: desk.desk)
                if isArmed {
                    XCTAssertTrue(Inserter.preArm(
                        "words", prepared: prepared, config: Config(), desk: desk.desk, mayDeliver: { pass.isValid }), name)
                }
                let pasted = Inserter.deliver(
                    "words", config: Config(), prepared: prepared, desk: desk.desk, mayDeliver: { pass.isValid })
                XCTAssertEqual(pasted.delivery, .pasted, name)
                XCTAssertEqual(desk.presses, 1, name)
                Inserter.privacyClosed()
            }

            let left = FakeDesk(allows: false)
            let copied = Inserter.deliver("words", config: Config(), desk: left.desk, mayDeliver: { pass.isValid })
            XCTAssertEqual(copied.delivery, .copied, name)
            XCTAssertEqual(left.board.text, "words", name)
            let card = ReadyToPasteCard(pasteboard: left.board)
            card.show("words", mayShow: { pass.isValid })
            XCTAssertTrue(card.isShowing, name)
            card.hide()

            let history = folder.appendingPathComponent("history-\(name).jsonl")
            XCTAssertNotNil(History.record(
                keepsHistory: true, text: "words", raw: nil, audioSeconds: 1, transcribeMs: 1,
                delivery: "copied", to: history, mayRecord: { pass.isValid }), name)

            // A real lock on top of the vault still ends the take, and so does one that is over again.
            now.privacyLocked = true
            XCTAssertFalse(pass.isValid, name)
            now.privacyLocked = false
            now.macLocked = true
            XCTAssertFalse(pass.isValid, name)
            now.macLocked = false
            XCTAssertTrue(pass.isValid, name)
            epoch.advance()
            XCTAssertFalse(pass.isValid, name)
        }
    }

    /// The vault seals Ambient. It has never kept anybody from recording a meeting, and still does not.
    func testASavedVaultDoesNotStopAMeeting() throws {
        let gate = MeetingStartGate(
            privacy: try privacy(saved: #"{"ambientEncryptWithSecureEnclave": true}"#), isPaused: false, isGhost: false,
            isWithContacts: false, isSavedLocked: false)
        XCTAssertTrue(gate.mayStart)
    }

    func testNothingIsDeliveredWhileAnythingIsLocked() throws {
        for lock in try everyLock() {
            XCTAssertNil(dictationPass({ lock.privacy }), lock.name)
            for allowed in [true, false] {
                for focus in [Inserter.Focus.text, .unknown, .none] {
                    // The take began before the lock.
                    nonisolated(unsafe) var now = MacSystemPrivacy.open
                    let pass = try XCTUnwrap(dictationPass({ now }))
                    let desk = FakeDesk(allows: allowed)
                    desk.focus = focus
                    let prepared = Inserter.prepare(config: Config(), desk: desk.desk)
                    now = lock.privacy
                    let count = desk.board.changeCount
                    let armed = Inserter.preArm(
                        "secret", prepared: prepared, config: Config(), desk: desk.desk, mayDeliver: { pass.isValid })
                    XCTAssertFalse(armed, lock.name)
                    let result = Inserter.deliver(
                        "secret", config: Config(), prepared: prepared, desk: desk.desk, mayDeliver: { pass.isValid })
                    XCTAssertEqual(result.delivery, .withheld, lock.name)
                    XCTAssertEqual(desk.board.changeCount, count, "the clipboard is not touched: \(lock.name)")
                    XCTAssertEqual(desk.presses, 0, lock.name)

                    let card = ReadyToPasteCard(pasteboard: desk.board)
                    card.show("secret", mayShow: { pass.isValid })
                    XCTAssertFalse(card.isShowing, lock.name)

                    let history = folder.appendingPathComponent("history.jsonl")
                    XCTAssertNil(History.record(
                        keepsHistory: true, text: "secret", raw: nil, audioSeconds: 1, transcribeMs: 1,
                        delivery: "copied", to: history, mayRecord: { pass.isValid }))
                    XCTAssertFalse(FileManager.default.fileExists(atPath: history.path), lock.name)
                }
            }
        }
    }

    /// A lock that comes on at any of the questions a delivery asks: either ⌘V was already sent, or the
    /// clipboard is what it was.
    func testALockAtAnyMomentOfADeliveryLeavesNoWords() {
        for focus in [Inserter.Focus.text, .unknown] {
            for allowed in [true, false] {
                for isArmed in [true, false] {
                    var lockAt = 0
                    var gotThrough = false
                    while !gotThrough {
                        let desk = FakeDesk(allows: allowed)
                        desk.focus = focus
                        let prepared = Inserter.prepare(config: Config(), desk: desk.desk)
                        if isArmed {
                            Inserter.preArm("secret", prepared: prepared, config: Config(), desk: desk.desk, mayDeliver: { true })
                        }
                        var asked = 0
                        let result = Inserter.deliver(
                            "secret", config: Config(), prepared: prepared, desk: desk.desk,
                            mayDeliver: { asked += 1; return asked <= lockAt })
                        if asked > lockAt {
                            XCTAssertEqual(result.delivery, .withheld, "\(focus) \(allowed) \(isArmed) \(lockAt)")
                            XCTAssertEqual(desk.presses, 0)
                            XCTAssertEqual(desk.board.text, "the user's own", "\(focus) \(allowed) \(isArmed) \(lockAt)")
                        } else {
                            XCTAssertNotEqual(result.delivery, .withheld)
                            gotThrough = true
                        }
                        Inserter.privacyClosed()
                        lockAt += 1
                    }
                    XCTAssertGreaterThan(lockAt, 2, "asked before the clipboard and again before ⌘V")
                }
            }
        }
    }

    func testALockPutsTheEarlierClipboardBackAtOnce() {
        for focus in [Inserter.Focus.text, .unknown] {
            let desk = FakeDesk()
            desk.focus = focus
            var isOpen = true
            var outcome: Inserter.Delivery?
            _ = Inserter.deliver(
                "secret", config: Config(), desk: desk.desk, mayDeliver: { isOpen }, onUnknownOutcome: { outcome = $0 })
            XCTAssertEqual(desk.presses, 1)
            XCTAssertNotEqual(desk.board.text, "the user's own")
            isOpen = false
            Inserter.privacyClosed()
            XCTAssertEqual(desk.board.text, "the user's own")
            XCTAssertEqual(outcome, focus == .unknown ? .withheld : nil)
        }
    }

    /// Without a pasteboard server `NSPasteboard` hands out nil, against its word.
    func testAMissingPasteboardServerIsNoCrash() {
        let clipboard = SystemClipboard { unsafeBitCast(0, to: NSPasteboard.self) }
        var desk = FakeDesk().desk
        desk.pasteboard = clipboard
        Inserter.disarm(Inserter.prepare(config: Config(), desk: desk))
        _ = Inserter.deliver("words", config: Config(), desk: desk, mayDeliver: { true })
        Inserter.privacyClosed()
        XCTAssertNil(clipboard.string(forType: .string))
        XCTAssertEqual(clipboard.changeCount, 0)
    }

    func testAnUnusedTakeDoesNotStayOnTheClipboard() {
        var config = Config()
        config.restoreClipboard = false
        let desk = FakeDesk()
        let prepared = Inserter.prepare(config: config, desk: desk.desk)
        XCTAssertTrue(Inserter.preArm("secret", prepared: prepared, config: config, desk: desk.desk, mayDeliver: { true }))
        Inserter.disarm(prepared)
        XCTAssertNil(desk.board.text)
    }

    @MainActor
    func testTypingAsYouSpeakEndsWithNothingWhileLocked() async {
        let typer = LiveDictationTyper()
        typer.mayDeliver = { false }
        let outcome = await typer.finalizeOnKeyUp(finalText: "secret", finalPasteText: "secret", autoCopyWhenNoField: true)
        XCTAssertEqual(outcome, .withheld)
        XCTAssertFalse(typer.isParked)
        typer.mayDeliver = { true }
        let open = await typer.finalizeOnKeyUp(finalText: "words", finalPasteText: "words", autoCopyWhenNoField: true)
        XCTAssertEqual(open, .fallthroughToInserter)
    }

    /// `AppDelegate` cannot be made in a test, so this reads what it does.
    func testTheAppAsksOnePassEverywhere() throws {
        let app = try source("App.swift")
        for call in [
            "self.discardTakeForPrivacy()", "guard let pass = dictationPrivacyPass else {", "isOpen: { !$0.isDictationLocked })", "mayRecord: mayDeliver)",
            "pasteCard.show(text, mayShow: mayDeliver)", "liveTyper.mayDeliver = { [weak self] in self?.mayDeliverTake() ?? false }",
            "guard delivery != .withheld, mayDeliver() else { return withholdTake() }", "hud.showCopyPrompt(text: text, pass: pass)",
        ] {
            XCTAssertTrue(app.contains(call), call)
        }
        XCTAssertTrue(app.contains(".now(isPrivacyMuted: ambientController.isPrivacyMutedOrAboutToBe, isVaultOn: ambientVaultSwitch.isOn)"))
    }

    // MARK: - The card

    func testALockWhileTheCardComesUpKeepsItHidden() {
        for lockAt in 0..<2 {
            var asked = 0
            let card = ReadyToPasteCard(pasteboard: MemoryClipboard("secret"))
            card.show("secret", mayShow: { asked += 1; return asked <= lockAt })
            XCTAssertFalse(card.isShowing, "\(lockAt)")
            XCTAssertEqual(asked, lockAt + 1)
        }
    }

    func testTheCardGoesWithTheFirstLock() {
        let epoch = MacPrivacyEpoch()
        let pass = MacPrivacyPass(privacy: { .open }, epoch: { epoch.count })
        let card = ReadyToPasteCard(pasteboard: MemoryClipboard("secret"))
        card.show("secret", mayShow: { pass?.isValid == true })
        XCTAssertTrue(card.isShowing)
        // On and off again: it was there.
        epoch.advance()
        card.tick(0)
        XCTAssertFalse(card.isShowing)
    }

    // MARK: - Choose Apps

    private func version(_ major: Int, _ minor: Int) -> OperatingSystemVersion {
        OperatingSystemVersion(majorVersion: major, minorVersion: minor, patchVersion: 0)
    }

    func testAnAppThatCannotBeAskedAboutIsLeftOut() {
        let notes = "com.example.notes"
        XCTAssertTrue(PasteAccess.allows(notes, on: version(27, 2), isTrusted: { true }, question: nil))
        for new in [version(27, 3), version(28, 0)] {
            XCTAssertFalse(PasteAccess.allows(notes, on: new, isTrusted: { true }, question: nil))
            XCTAssertFalse(PasteAccess.allows(nil, on: new, isTrusted: { true }, question: nil))
        }
        let chosen = PasteAccess.TargetQuestion(allApplications: "*", ask: { $0 == notes })
        XCTAssertTrue(PasteAccess.allows(notes, on: version(27, 3), isTrusted: { true }, question: chosen))
        XCTAssertFalse(PasteAccess.allows("com.example.mail", on: version(27, 3), isTrusted: { true }, question: chosen))
        XCTAssertFalse(PasteAccess.allows(nil, on: version(27, 3), isTrusted: { true }, question: chosen), "not every app")
        XCTAssertFalse(PasteAccess.allows(notes, on: version(27, 3), isTrusted: { false }, question: chosen))
    }

    func testWithoutItsNamesThereIsNoQuestion() {
        XCTAssertNil(PasteAccess.TargetQuestion.looked(up: { _ in nil }))
        XCTAssertNil(PasteAccess.TargetQuestion.looked(up: { $0.contains("Option") ? "option" : nil }))
        XCTAssertNotNil(PasteAccess.TargetQuestion.looked(up: { $0 }))
        XCTAssertNil(PasteAccess.TargetQuestion.constant("kAXNoSuchThing"))
    }

    /// Allowed when the take began, and not any more when its words are ready.
    func testAccessTakenBackDuringATakeMeansCopying() {
        for focus in [Inserter.Focus.text, .unknown] {
            for allowedQuestions in 0..<2 {
                let desk = FakeDesk()
                desk.focus = focus
                let prepared = Inserter.prepare(config: Config(), desk: desk.desk)
                Inserter.preArm("words", prepared: prepared, config: Config(), desk: desk.desk, mayDeliver: { true })
                var asked = 0
                desk.allows = { _ in asked += 1; return asked <= allowedQuestions }
                let result = Inserter.deliver(
                    "words", config: Config(), targetSnapshot: desk.target, prepared: prepared, desk: desk.desk,
                    mayDeliver: { true })
                XCTAssertEqual(result.delivery, .copied)
                XCTAssertTrue(result.awaitsPaste)
                XCTAssertEqual(desk.presses, 0)
                XCTAssertEqual(desk.board.text, "words")
            }
        }
    }

    func testAnotherAppInFrontMeansCopying() {
        let desk = FakeDesk()
        let target = desk.target
        desk.front = (42, "com.example.mail")
        let moved = Inserter.deliver("words", config: Config(), targetSnapshot: target, desk: desk.desk, mayDeliver: { true })
        XCTAssertEqual(moved.delivery, .copied)
        XCTAssertTrue(moved.awaitsPaste)

        // At the last moment, after the clipboard was written.
        let late = FakeDesk()
        var asked = 0
        let result = Inserter.deliver("words", config: Config(), targetSnapshot: late.target, desk: late.desk, mayDeliver: {
            asked += 1
            if asked == 3 { late.front = (42, "com.example.mail") }
            return true
        })
        XCTAssertEqual(result.delivery, .copied)
        XCTAssertTrue(result.awaitsPaste)
        XCTAssertEqual(desk.presses + late.presses, 0)
    }

    func testAccessGivenDuringATakeIsUsed() {
        let desk = FakeDesk(allows: false)
        let prepared = Inserter.prepare(config: Config(), desk: desk.desk)
        desk.allows = { _ in true }
        let result = Inserter.deliver(
            "words", config: Config(), targetSnapshot: desk.target, prepared: prepared, desk: desk.desk, mayDeliver: { true })
        XCTAssertEqual(result.delivery, .pasted)
        XCTAssertEqual(desk.presses, 1)
        Inserter.privacyClosed()
        XCTAssertEqual(desk.board.text, "the user's own", "what was there is known, although it was not looked at before")
    }

    /// An iPhone's words are pasted or not. They never land on this Mac's clipboard instead.
    func testWhatMayNotBeCopiedIsNot() {
        let desk = FakeDesk(allows: false)
        let result = Inserter.deliver("words", config: Config(), copiesInstead: false, desk: desk.desk, mayDeliver: { true })
        XCTAssertEqual(result.delivery, .notInserted)
        XCTAssertEqual(desk.board.text, "the user's own")
    }

    // MARK: - Allowed and taken back while alo runs

    func testStepsWhenThePermissionChanges() {
        typealias Step = PasteAccess.Step
        func next(_ old: PasteAccess.Scope, _ new: PasteAccess.Scope, taking: Bool = false, lacksTap: Bool = false) -> Step {
            Step.next(from: old, to: new, isTaking: taking, lacksTap: lacksTap)
        }
        XCTAssertEqual(next(.none, .none, lacksTap: true), .nothing)
        XCTAssertEqual(next(.allApps, .allApps), .nothing)
        XCTAssertEqual(next(.none, .allApps), .apply)
        XCTAssertEqual(next(.allApps, .chosenApps), .apply)
        XCTAssertEqual(next(.allApps, .allApps, lacksTap: true), .apply)
        XCTAssertEqual(next(.none, .chosenApps, taking: true), .afterTheTake)
        for taking in [true, false] {
            XCTAssertEqual(next(.allApps, .none, taking: taking), .giveUpKeys)
            XCTAssertEqual(next(.chosenApps, .none, taking: taking), .giveUpKeys)
        }
    }

    private final class Registry: PlainShortcutRegistry {
        var onEvent: ((UInt32, Bool) -> Void)?
        var ids: Set<UInt32> = []
        func register(id: UInt32, keyCode: UInt32, modifiers: UInt32) -> Bool { ids.insert(id).inserted }
        func unregister(id: UInt32) { ids.remove(id) }
    }

    func testTheKeysChangeWithThePermissionAndBack() throws {
        let registry = Registry()
        let monitor = HotkeyMonitor(specs: [try HotkeySpec.parse("right_command")])
        var ports: [CFMachPort] = []
        monitor.makePlainShortcuts = { PlainShortcuts(registry: registry) }
        monitor.makeTap = { _, _, _ in
            let port = CFMachPortCreate(nil, { _, _, _, _ in }, nil, nil)
            if let port { ports.append(port) }
            return port
        }
        var ended = 0
        monitor.onUp = { _ in ended += 1 }

        XCTAssertTrue(monitor.start(trusted: false))
        XCTAssertFalse(monitor.hasTap)
        XCTAssertNotEqual(monitor.primary.description, "right_command")

        XCTAssertTrue(monitor.start(trusted: true))
        XCTAssertTrue(monitor.hasTap)
        XCTAssertTrue(registry.ids.isEmpty, "the stand-in goes back to other apps")
        XCTAssertEqual(monitor.primary.description, "right_command")

        // Held when the permission goes: it will never be seen let go.
        let down = try XCTUnwrap(CGEvent(keyboardEventSource: nil, virtualKey: 54, keyDown: true))
        down.flags = CGEventFlags(rawValue: CGEventFlags.maskCommand.rawValue | 0x10)
        down.type = .flagsChanged
        _ = monitor.handle(type: .flagsChanged, event: down)
        XCTAssertTrue(monitor.isHolding)
        XCTAssertTrue(monitor.start(trusted: false))
        XCTAssertEqual(ended, 1)
        XCTAssertFalse(monitor.isHolding)
        XCTAssertFalse(monitor.hasTap)
        XCTAssertFalse(CFMachPortIsValid(try XCTUnwrap(ports.first)), "no key passes through alo any more")
        XCTAssertFalse(registry.ids.isEmpty)

        XCTAssertTrue(monitor.start(trusted: true))
        XCTAssertTrue(monitor.hasTap)
        XCTAssertEqual(ports.count, 2)
        monitor.stop()
    }

    func testATapThatIsTakenAwayIsLookedInto() throws {
        let monitor = HotkeyMonitor(specs: [try HotkeySpec.parse("fn")])
        var told = 0
        monitor.onTapDisabled = { told += 1 }
        let event = try XCTUnwrap(CGEvent(source: nil))
        _ = monitor.handle(type: .tapDisabledByUserInput, event: event)
        XCTAssertEqual(told, 1)
    }

    // MARK: - What it says

    func testScopeIsNamed() {
        XCTAssertEqual(PasteAccess.Scope(isTrusted: false, isEverywhere: true), .none)
        XCTAssertEqual(PasteAccess.Scope(isTrusted: true, isEverywhere: false), .chosenApps)
        XCTAssertEqual(PasteAccess.Scope(isTrusted: true, isEverywhere: true), .allApps)
        XCTAssertEqual(PasteAccess.Scope.chosenApps.label, "Allowed in the apps you chose")
        let none = PasteAccess.Scope.none.shortcutNote(shortcut: "⌥D", plainShortcut: "⌃⌥Space")
        XCTAssertTrue(none?.contains("⌥D") == true && none?.contains("⌘V") == true)
        XCTAssertTrue(PasteAccess.Scope.chosenApps.shortcutNote(shortcut: "fn", plainShortcut: "⌃⌥Space")?.contains("⌃⌥Space") == true)
        XCTAssertEqual(PasteAccess.Scope.none.shortLabel, "Microphone only")
        for word in ["fn", "Rewrite Selection", "Scan to Cursor", "on screen", "copies"] {
            XCTAssertTrue(PasteAccess.Scope.none.explanation.contains(word), word)
        }
        XCTAssertTrue(PasteAccess.Scope.chosenApps.explanation.contains("apps you chose"))
        XCTAssertNil(PasteAccess.Scope.allApps.shortcutNote(shortcut: "fn", plainShortcut: "⌃⌥Space"))
    }

    func testNotesAreThereOnlyWhereSomethingDoesNotWork() {
        typealias Feature = AppControlFeature
        for paste in [Config.Paste.auto, .always] {
            XCTAssertTrue(Feature.deliveryNote(paste, typesLive: false, scope: .none)?.contains("⌘V") == true)
            XCTAssertNil(Feature.deliveryNote(paste, typesLive: true, scope: .chosenApps))
            XCTAssertNil(Feature.deliveryNote(paste, typesLive: true, scope: .allApps))
        }
        XCTAssertNil(Feature.deliveryNote(.clipboard, typesLive: true, scope: .none))
        XCTAssertNotNil(Feature.screenNote(isOn: true, scope: .none))
        XCTAssertNil(Feature.screenNote(isOn: false, scope: .none))
        XCTAssertNil(Feature.screenNote(isOn: true, scope: .chosenApps))
    }

    func testWhereToAllowNamesThePageOrTheApp() {
        XCTAssertTrue(AppControlExplainer.whereToAllow(leftOutApp: nil, on: version(27, 3)).contains("Choose Apps"))
        XCTAssertFalse(AppControlExplainer.whereToAllow(leftOutApp: nil, on: version(26, 0)).contains("Choose Apps"))
        XCTAssertTrue(AppControlExplainer.whereToAllow(leftOutApp: "Mail").contains("Mail"))
    }

    func testTheNameIsLowercaseAndTheMicrophoneComesFirst() {
        let texts = AppControlFeature.allCases.flatMap { [$0.title, $0.reason] } + [
            AppControlFeature.microphoneOnly, AppControlFeature.unlocks, AppControlFeature.allowTitle,
            AppControlFeature.dismissTitle, MeetingCaptureMode.systemAudioNote, CollabCopy.localNetwork,
        ]
        for text in texts { XCTAssertFalse(text.contains("Alo") || text.contains("ALO") || text.contains("Yap"), text) }
        XCTAssertTrue(CollabCopy.localNetwork.contains("never for internet traffic"))
        XCTAssertTrue(MeetingCaptureMode.systemAudioNote.contains("Your mic works without it"))
    }

    func testFeaturesThatNeedItAskOnlyWhenUsed() throws {
        let app = try source("App.swift")
        XCTAssertTrue(app.contains("guard mayControlApps(for: .rewriteSelection) else { return }"))
        XCTAssertTrue(app.contains("guard !config.paused, mayControlApps(for: .scanToCursor) else { return }"))
        XCTAssertFalse(try source("SettingsWindow.swift").contains(".disabled(selected ? hotkeys.count <= 1 : !store.canAddHotkey || !works)"))
    }

    @MainActor
    func testTheExplanationsFit() throws {
        let previews = FileManager.default.temporaryDirectory.appendingPathComponent("yap-app-control-previews")
        try FileManager.default.createDirectory(at: previews, withIntermediateDirectories: true)
        for feature in AppControlFeature.allCases {
            for leftOut in [nil, "Microsoft Outlook"] {
                let explainer = AppControlExplainer(feature: feature, leftOutApp: leftOut, onAllow: {}, onDismiss: {}, version: version(27, 3))
                let wanted = NSHostingView(rootView: explainer.frame(width: AppControlNotice.size.width - 24)).fittingSize
                XCTAssertLessThanOrEqual(wanted.height, AppControlNotice.size.height - 24, "\(feature)")
                for scheme in [ColorScheme.light, .dark] {
                    let renderer = ImageRenderer(
                        content: explainer.modifier(CornerCardSurface(size: AppControlNotice.size)).environment(\.colorScheme, scheme))
                    renderer.scale = 2
                    let png = try XCTUnwrap(renderer.nsImage?.tiffRepresentation.flatMap { NSBitmapImageRep(data: $0) }?
                        .representation(using: .png, properties: [:]))
                    let name = "\(feature)-\(leftOut == nil ? "none" : "chosen")-\(scheme == .dark ? "dark" : "light").png"
                    try png.write(to: previews.appendingPathComponent(name))
                }
            }
        }
    }

    private func source(_ name: String) throws -> String {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent("Sources/yap-helper/\(name)"), encoding: .utf8)
    }
}

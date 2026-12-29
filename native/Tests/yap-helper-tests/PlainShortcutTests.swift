import AppKit
import SwiftUI
import XCTest

@testable import yap_helper

/// alo without the permission to paste: a plain shortcut starts a take, and the words are copied.
final class PlainShortcutTests: XCTestCase {
    private final class FakeRegistry: PlainShortcutRegistry {
        struct Key: Hashable { var code: UInt32; var modifiers: UInt32 }
        var onEvent: ((UInt32, Bool) -> Void)?
        var keys: [UInt32: Key] = [:]
        var refused: Set<Key> = []

        func register(id: UInt32, keyCode: UInt32, modifiers: UInt32) -> Bool {
            let key = Key(code: keyCode, modifiers: modifiers)
            guard !refused.contains(key) else { return false }
            keys[id] = key
            return true
        }
        func unregister(id: UInt32) { keys[id] = nil }

        func send(_ spec: HotkeySpec, down: Bool) {
            send(Key(code: UInt32(spec.keyCode!), modifiers: spec.carbonModifiers), down: down)
        }
        func send(_ key: Key, down: Bool) {
            for id in keys.filter({ $0.value == key }).keys { onEvent?(id, down) }
        }
        static func key(_ spec: HotkeySpec) -> Key { Key(code: UInt32(spec.keyCode!), modifiers: spec.carbonModifiers) }
    }

    private let registry = FakeRegistry()

    private func spec(_ text: String) -> HotkeySpec { try! HotkeySpec.parse(text) }

    private func monitor(_ specs: [String], meeting: String? = nil, bookmark: String? = nil) -> HotkeyMonitor {
        let monitor = HotkeyMonitor(
            specs: specs.map(spec), meetingSpec: meeting.map(spec), meetingBookmarkSpec: bookmark.map(spec))
        monitor.makePlainShortcuts = { [registry] in PlainShortcuts(registry: registry) }
        return monitor
    }

    // MARK: - Which shortcuts

    func testOnlyAKeyWithOrdinaryModifiersIsPlain() {
        for text in ["ctrl+opt+space", "cmd+shift+d", "f5"] { XCTAssertTrue(spec(text).isPlain, text) }
        for text in ["fn", "right_command", "fn+space", "double:ctrl+d", "right_command+d", "mouse_back"] {
            XCTAssertFalse(spec(text).isPlain, text)
        }
    }

    func testTheUsersOwnPlainShortcutsAreUsedAndNoOtherIsAdded() {
        let specs = HotkeySpec.plainDictation(from: ["fn", "cmd+shift+d"].map(spec))
        XCTAssertEqual(specs.map(\.description), ["cmd+shift+d"])
    }

    func testTheDefaultStepsAsideForOtherUsesOfItsKeys() {
        let own = [spec("right_command")]
        XCTAssertEqual(HotkeySpec.plainDictation(from: own).map(\.displayName), ["⌃⌥Space"])
        XCTAssertEqual(HotkeySpec.plainDictation(from: own, switchesInputSource: true).map(\.displayName), ["⌃⌥D"])
        XCTAssertEqual(
            HotkeySpec.plainDictation(from: own, besides: [spec("ctrl+opt+space")]).map(\.displayName), ["⌃⌥D"])
    }

    func testMenusNameOnlyShortcutsThatWork() {
        XCTAssertEqual(HotkeySpec.activeDisplayName("opt+d", hasAccess: false), "⌥D")
        XCTAssertNil(HotkeySpec.activeDisplayName("double:right_option", hasAccess: false))
        XCTAssertNil(HotkeySpec.activeDisplayName("opt+d", hasAccess: false, needsAccess: true))
        XCTAssertEqual(HotkeySpec.activeDisplayName("double:right_option", hasAccess: true), "2× Right ⌥")
        XCTAssertNil(HotkeySpec.activeDisplayName(nil, hasAccess: true))
    }

    // MARK: - Holding one

    func testHoldingAndLettingGoStartsAndEndsATake() {
        let monitor = monitor(["cmd+shift+d"])
        var events: [String] = []
        monitor.onDown = { events.append("down \($0.description)") }
        monitor.onUp = { events.append("up \($0.description)") }
        XCTAssertTrue(monitor.start(trusted: false))
        XCTAssertTrue(monitor.isRunning)
        XCTAssertFalse(monitor.hasTap)
        registry.send(spec("cmd+shift+d"), down: true)
        registry.send(spec("cmd+shift+d"), down: true)
        registry.send(spec("cmd+shift+d"), down: false)
        XCTAssertEqual(events, ["down cmd+shift+d", "up cmd+shift+d"])
    }

    func testWithoutAccessMenusNameTheShortcutThatWorks() {
        let monitor = monitor(["ctrl+opt+f5", "right_command"])
        XCTAssertEqual(monitor.activeSpecs.count, 2)
        _ = monitor.start(trusted: false)
        XCTAssertEqual(monitor.primary.description, "ctrl+opt+f5")
        XCTAssertEqual(monitor.activeSpecs.count, 1)
    }

    func testStoppingGivesEveryKeyBack() {
        let monitor = monitor(["cmd+shift+d"], meeting: "cmd+shift+m")
        _ = monitor.start(trusted: false)
        monitor.setTakeActive(true)
        XCTAssertGreaterThan(registry.keys.count, 2)
        monitor.stop()
        XCTAssertTrue(registry.keys.isEmpty)
        XCTAssertFalse(monitor.isRunning)
        XCTAssertTrue(monitor.start(trusted: false), "it can start again")
    }

    func testAKeyMacOSRefusesIsNotReportedAsWorking() {
        registry.refused = [FakeRegistry.key(spec("cmd+shift+d"))]
        let monitor = monitor(["cmd+shift+d"], meeting: "cmd+shift+m")
        XCTAssertFalse(monitor.start(trusted: false))
        XCTAssertFalse(monitor.isRunning)
        XCTAssertTrue(registry.keys.isEmpty, "nothing stays behind")
    }

    func testMeetingShortcutWorksAndTheBookmarkKeyIsLeftToOtherApps() {
        let monitor = monitor(["cmd+shift+d"], meeting: "cmd+shift+m", bookmark: "cmd+shift+b")
        var toggles = 0
        monitor.onMeetingToggle = { toggles += 1 }
        _ = monitor.start(trusted: false)
        registry.send(spec("cmd+shift+m"), down: true)
        registry.send(spec("cmd+shift+m"), down: false)
        XCTAssertEqual(toggles, 1)
        XCTAssertFalse(registry.keys.values.contains(FakeRegistry.key(spec("cmd+shift+b"))))
    }

    func testEscapeIsTakenOnlyDuringATake() {
        let monitor = monitor(["cmd+shift+d"])
        let cancelled = expectation(description: "cancelled")
        monitor.onEscape = { cancelled.fulfill(); return true }
        _ = monitor.start(trusted: false)
        let plain = FakeRegistry.Key(code: 53, modifiers: 0)
        let held = FakeRegistry.Key(code: 53, modifiers: spec("cmd+shift+d").carbonModifiers)
        XCTAssertFalse(registry.keys.values.contains(plain))
        monitor.setTakeActive(true)
        XCTAssertTrue(Set(registry.keys.values).isSuperset(of: [plain, held]))
        registry.send(held, down: true)
        wait(for: [cancelled], timeout: 2)
        monitor.setTakeActive(false)
        XCTAssertEqual(registry.keys.count, 1)
    }

    /// The real thing: macOS takes a shortcut from a process that has no permission.
    func testMacOSRegistersAShortcut() {
        let shortcuts = PlainShortcuts()
        XCTAssertTrue(shortcuts.add(spec("ctrl+opt+shift+f19")) { _ in })
        shortcuts.removeAll()
    }

    // MARK: - Copying

    func testWithoutAccessTheWordsAreCopiedWhateverTheSettings() {
        let desk = FakeDesk(allows: false)
        var config = Config()
        config.autoCopyWhenNoField = false
        for paste in Config.Paste.allCases {
            config.paste = paste
            let result = Inserter.deliver("for \(paste.rawValue)", config: config, desk: desk.desk, mayDeliver: { true })
            XCTAssertEqual(result.delivery, .copied)
            XCTAssertTrue(result.awaitsPaste)
            XCTAssertEqual(desk.board.text, "for \(paste.rawValue)")
        }
        XCTAssertEqual(desk.presses, 0)
    }

    func testThePermissionIsNamedAsThisMacNamesIt() {
        func version(_ major: Int, _ minor: Int) -> OperatingSystemVersion {
            OperatingSystemVersion(majorVersion: major, minorVersion: minor, patchVersion: 0)
        }
        XCTAssertEqual(PasteAccess.pageName(for: version(14, 6)), "Accessibility")
        XCTAssertEqual(PasteAccess.pageName(for: version(27, 2)), "Accessibility")
        XCTAssertEqual(PasteAccess.pageName(for: version(27, 3)), "System & App Protection Override")
        XCTAssertEqual(PasteAccess.pageName(for: version(28, 0)), "System & App Protection Override")
    }

    func testAnAppIsNotAllowedWithoutThePermission() throws {
        try XCTSkipIf(AXIsProcessTrusted(), "this process has it")
        XCTAssertFalse(PasteAccess.allows("com.apple.TextEdit"))
        XCTAssertFalse(PasteAccess.allows(nil))
    }

    // MARK: - The card

    func testTheCardGoesAfterAWhile() {
        let card = ReadyToPasteCard(pasteboard: MemoryClipboard("hello"))
        card.show("hello", mayShow: { true })
        card.tick(ReadyToPasteCard.patience - 1)
        XCTAssertTrue(card.isShowing)
        card.tick(1)
        XCTAssertFalse(card.isShowing)
    }

    func testTheCardGoesWhenSomethingElseIsCopied() {
        let board = MemoryClipboard("hello")
        let card = ReadyToPasteCard(pasteboard: board)
        card.show("hello", mayShow: { true })
        XCTAssertTrue(card.isShowing)
        board.copy("other")
        card.tick(0)
        XCTAssertFalse(card.isShowing)
    }

    func testTheCardSitsInTheBottomRightCorner() {
        let screen = NSRect(x: 100, y: 50, width: 1000, height: 700)
        let origin = CornerCard.origin(of: ReadyToPasteView.size, in: screen)
        XCTAssertEqual(origin.x + ReadyToPasteView.size.width, screen.maxX - 14)
        XCTAssertEqual(origin.y, screen.minY + 14)
    }

    @MainActor
    func testTheCardRenders() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("yap-paste-card-previews")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let previews: [(String, String)] = [
            ("short", "See you at ten."),
            ("long", "Let's move the review to Thursday afternoon, and could you bring the numbers from last month?"),
        ]
        for scheme in [ColorScheme.light, .dark] {
            for (name, preview) in previews {
                let renderer = ImageRenderer(content: ReadyToPasteView(preview: preview).environment(\.colorScheme, scheme))
                renderer.scale = 2
                let image = try XCTUnwrap(renderer.nsImage)
                XCTAssertEqual(image.size, ReadyToPasteView.size)
                let png = try XCTUnwrap(image.tiffRepresentation.flatMap { NSBitmapImageRep(data: $0) }?
                    .representation(using: .png, properties: [:]))
                try png.write(to: directory.appendingPathComponent("\(name)-\(scheme == .dark ? "dark" : "light").png"))
            }
        }
    }
}

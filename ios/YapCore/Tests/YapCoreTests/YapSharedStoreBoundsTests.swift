import Foundation
import XCTest
@testable import YapCore

/// No file in Yap's folder is read whatever its size, and what is written stays within what is read.
/// Settings that are too large have Privacy Lock on, and meetings that are do not take the rest along.
final class YapSharedStoreBoundsTests: XCTestCase {
    private static let settings = "yap.shared.settings.v1"
    private static let meetings = "yap.shared.meetings.v1"
    /// More than there is memory for: a test that read it would not come to an end.
    private static let enormous: UInt64 = 64 * 1_024 * 1_024 * 1_024
    private let start = Date(timeIntervalSince1970: 1_780_000_000)
    private var folder: URL!
    private var suite = ""
    private var defaults: UserDefaults!
    private var store: YapSharedStore!

    override func setUpWithError() throws {
        suite = "yap-store-bounds-\(UUID().uuidString)"
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(suite, isDirectory: true)
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        store = reopened()
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: folder)
        defaults.removePersistentDomain(forName: suite)
    }

    private func reopened() -> YapSharedStore {
        YapSharedStore(customContainerURL: folder, customDefaults: defaults, enableDarwinNotifications: false)
    }

    private func file(_ name: String) -> URL { folder.appendingPathComponent(name) }

    /// Puts a file of this size there that takes no room on the disk.
    private func putFile(_ name: String, bytes: UInt64) throws {
        try? FileManager.default.removeItem(at: file(name))
        XCTAssertTrue(FileManager.default.createFile(atPath: file(name).path, contents: nil))
        let handle = try FileHandle(forWritingTo: file(name))
        try handle.truncate(atOffset: bytes)
        try handle.close()
    }

    private func size(_ name: String) throws -> Int {
        try XCTUnwrap(FileManager.default.attributesOfItem(atPath: file(name).path)[.size] as? Int)
    }

    private func meeting(_ number: Int, isActive: Bool = false, notes: String = "") -> YapMeetingSession {
        let begun = start.addingTimeInterval(Double(number) * 3_600)
        return YapMeetingSession(
            title: "Meeting \(number)", startedAt: begun, endedAt: isActive ? nil : begun.addingTimeInterval(600),
            isActive: isActive, notes: notes)
    }

    // MARK: - How Many Meetings

    func testTheNewestMeetingsAreKeptInTheirOrder() {
        let all = (0..<YapSharedStore.meetingLimit + 120).map { meeting($0) }
        let newest = Set(all.suffix(YapSharedStore.meetingLimit).map(\.id))
        for given in [all, all.reversed(), all.shuffled()] {
            store.saveMeetings(given)
            XCTAssertEqual(reopened().loadMeetings().map(\.id), given.map(\.id).filter(newest.contains))
        }
    }

    func testAMeetingBeingRecordedIsNeverTheOneToGo() {
        let recording = meeting(-1_000, isActive: true)
        store.saveMeetings((0..<YapSharedStore.meetingLimit + 1).map { meeting($0) } + [recording])
        let kept = store.loadMeetings()
        XCTAssertEqual(kept.count, YapSharedStore.meetingLimit)
        XCTAssertEqual(kept.last, recording)
    }

    func testAListWithinTheLimitIsSavedAsItIs() {
        let all = (0..<YapSharedStore.meetingLimit).map { meeting($0) }.shuffled()
        store.saveMeetings(all)
        XCTAssertEqual(store.loadMeetings(), all)
        XCTAssertTrue(store.readMeetings().isComplete)
    }

    /// Written by an earlier version, which had no limit.
    func testALongerFileIsCutAsItIsRead() throws {
        let all = (0..<YapSharedStore.meetingLimit * 3).map { meeting($0) }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(all).write(to: file("\(Self.meetings).json"))
        XCTAssertEqual(store.loadMeetings().map(\.id), all.suffix(YapSharedStore.meetingLimit).map(\.id))
    }

    // MARK: - How Large

    func testNotesThatDoNotFitCostTheOldestMeetingsAndNotTheNewOnes() throws {
        let notes = String(repeating: "n", count: 1_024 * 1_024)
        let all = (0..<20).map { meeting($0, notes: notes) }
        store.saveMeetings(all)
        XCTAssertLessThanOrEqual(try size("\(Self.meetings).json"), YapSharedStore.maximumBytes(ofFile: "\(Self.meetings).json"))
        let read = reopened().readMeetings()
        XCTAssertTrue(read.isComplete)
        XCTAssertEqual(read.meetings, Array(all.suffix(15)))
        XCTAssertNil(defaults.data(forKey: Self.meetings), "too large for the defaults, and no older copy is left")
    }

    func testTurnsThatDoNotFitCostTheOldestOnes() {
        let text = String(repeating: "t", count: 1_024 * 1_024)
        let all = (0..<12).map {
            YapTranscriptTurn(speaker: "You", text: text, timestamp: start.addingTimeInterval(Double($0)), source: .ambient)
        }
        store.saveTurns(all)
        XCTAssertEqual(reopened().loadTurns().map(\.id), all.suffix(7).map(\.id))
    }

    func testMeetingsThatAreTooLargeAreNotReadAndAreSetAside() throws {
        let name = "\(Self.meetings).json"
        let earlier = [meeting(1), meeting(2)]
        store.saveMeetings(earlier)
        try putFile(name, bytes: Self.enormous)

        let read = store.readMeetings()
        XCTAssertFalse(read.isComplete, "or the audio of every meeting in it would be cleared away")
        XCTAssertEqual(read.meetings, earlier, "the copy in the defaults")
        defaults.removeObject(forKey: Self.meetings)
        XCTAssertEqual(store.loadMeetings(), [])

        // The rest of the store goes on.
        store.saveTurns([YapTranscriptTurn(speaker: "You", text: "Hello", source: .ambient)])
        XCTAssertEqual(store.loadTurns().map(\.text), ["Hello"])
        XCTAssertTrue(store.saveSettings(YapSettings(privacyLockEnabled: false), explicitUnlock: true))
        XCTAssertFalse(store.loadPrivacyLockEnabled())

        store.saveMeetings([meeting(3)])
        XCTAssertEqual(reopened().loadMeetings().map(\.title), ["Meeting 3"])
        XCTAssertEqual(try size(YapSharedStore.meetingsAsideFilename), Int(Self.enormous), "moved, not deleted")
        XCTAssertFalse(reopened().readMeetings().isComplete, "for as long as there may be others in there")
    }

    func testDamagedMeetingsAreSetAsideAndNotWrittenOver() throws {
        let damaged = Data("[{ not json".utf8)
        try damaged.write(to: file("\(Self.meetings).json"))
        XCTAssertFalse(store.readMeetings().isComplete)
        store.saveMeetings([meeting(1)])
        XCTAssertEqual(store.loadMeetings().count, 1)
        XCTAssertEqual(try Data(contentsOf: file(YapSharedStore.meetingsAsideFilename)), damaged)
        // Read by another process while it was damaged, and sound again by now.
        store.saveMeetings([meeting(1)])
        let sound = try Data(contentsOf: file("\(Self.meetings).json"))
        try damaged.write(to: file("\(Self.meetings).json"))
        _ = store.loadMeetings()
        try sound.write(to: file("\(Self.meetings).json"))
        // What is there now is sound.
        store.saveMeetings([meeting(1), meeting(2)])
        XCTAssertEqual(try Data(contentsOf: file(YapSharedStore.meetingsAsideFilename)), damaged)
    }

    /// The app hands on what `readMeetings` says: `nil` for meetings that are not all there.
    func testNoAudioIsTakenForThatOfADeletedMeetingWhenThereIsNoTelling() throws {
        let audio = YapMeetingAudioStore(directory: folder.appendingPathComponent("audio", isDirectory: true))
        try audio.prepareDirectory()
        let id = UUID()
        try Data(count: 10).write(to: audio.audioURL(for: id))
        XCTAssertEqual(audio.prune(meetings: nil, recording: nil), 0)
        XCTAssertTrue(FileManager.default.fileExists(atPath: audio.audioURL(for: id).path))
        XCTAssertEqual(audio.prune(meetings: nil, recording: nil, budget: 0), 1, "there is still only so much room")
    }

    // MARK: - Every File

    func testNoFileIsReadWhateverItsSize() throws {
        let names = [
            "history", "turns", "meetings", "settings", "keyboardSession", "syncState", "vibes", "visualMoments", "ghostMode",
            "keyboardPreferences", "blankCanvas", "settingsTuning", "widgetInteraction", "keyboardProfileOverride",
            "mediaUploads", "captureHold", "photosLeftovers", "cameraSessions", "somethingNew",
        ].map { "yap.shared.\($0).v1.json" }
        for name in names {
            let limit = YapSharedStore.maximumBytes(ofFile: name)
            XCTAssertLessThanOrEqual(limit, 16 * 1_024 * 1_024, name)
            try putFile(name, bytes: UInt64(limit))
            XCTAssertEqual(try store.readFile(named: name)?.count, limit, name)
            for bytes in [UInt64(limit) + 1, Self.enormous] {
                try putFile(name, bytes: bytes)
                XCTAssertThrowsError(try store.readFile(named: name), name) {
                    XCTAssertEqual($0 as? YapDrawerStorageError, .oversized, name)
                }
            }
            // And nothing is written that would not be read.
            XCTAssertThrowsError(try store.writeFile(Data(count: limit + 1), named: name), name)
            XCTAssertEqual(try size(name), Int(Self.enormous), name)
        }
        // What Yap Keyboard reads before it draws a key.
        for name in ["settings", "keyboardPreferences", "blankCanvas", "settingsTuning", "keyboardProfileOverride"] {
            XCTAssertEqual(YapSharedStore.maximumBytes(ofFile: "yap.shared.\(name).v1.json"), 2 * 1_024 * 1_024, name)
        }
    }

    /// A damaged one is begun anew. One that is too large is not in the way for good either.
    func testAFileThatIsTooLargeIsBegunAnewAsADamagedOneIs() throws {
        let mac = UUID()
        for broken in ["damaged", "too large"] {
            for name in ["mediaUploads", "photosLeftovers", "captureHold", "visualMoments"] {
                let name = "yap.shared.\(name).v1.json"
                if broken == "damaged" { try Data("{ no".utf8).write(to: file(name)) } else { try putFile(name, bytes: Self.enormous) }
            }
            XCTAssertNil(store.storedVisualMomentIDs(), broken)
            XCTAssertTrue(store.canReadVisualMomentRecords(), broken)
            XCTAssertNotNil(try store.loadCaptureHold(), "\(broken): there was one, and it holds what it may have held")
            let photo = YapVisualMoment(kind: .ambientPhoto, imageFilename: "\(UUID().uuidString).jpg")
            XCTAssertNoThrow(try store.rememberMediaUpload(of: photo, to: mac), broken)
            XCTAssertEqual(store.mediaUploads(of: photo.id).macs, [mac], broken)
            XCTAssertNoThrow(try store.updateFile(named: "yap.shared.photosLeftovers.v1.json") { data in
                XCTAssertNil(data.flatMap { try? JSONDecoder().decode([Int].self, from: $0) }, broken)
                return Data("[]".utf8)
            }, broken)
            XCTAssertEqual(try size("yap.shared.photosLeftovers.v1.json"), 2, broken)
        }
    }

    func testGhostModeThatIsTooLargeIsNotTakenForOff() throws {
        try putFile("yap.shared.ghostMode.v1.json", bytes: Self.enormous)
        XCTAssertNil(store.ghostModeIfKnown())
    }

    // MARK: - Settings

    private func assertLocked(_ why: String, line: UInt = #line) {
        for store in [store!, reopened()] {
            XCTAssertTrue(store.loadPrivacyLockEnabled(), why, line: line)
            XCTAssertTrue(store.loadSettings().privacyLockEnabled, why, line: line)
            XCTAssertFalse(store.isPrivacyLockConfirmedOff(), why, line: line)
            XCTAssertNil(store.confirmedUnlockedGeneration, why, line: line)
            XCTAssertEqual(store.loadComputeLockGate(), .closed, why, line: line)
            XCTAssertTrue(YapDrawerSharedFiles(store: store).isPrivacyLocked, why, line: line)
        }
    }

    func testSettingsThatAreTooLargeAreLocked() throws {
        let name = "\(Self.settings).json"
        XCTAssertTrue(store.saveSettings(YapSettings(privacyLockEnabled: false, autoCopyDictations: true), explicitUnlock: true))
        XCTAssertFalse(store.loadPrivacyLockEnabled())
        let good = try Data(contentsOf: file(name))

        try putFile(name, bytes: Self.enormous)
        assertLocked("with a copy in the defaults that says it is off")
        XCTAssertTrue(store.loadSettings().autoCopyDictations, "the other settings are not lost")
        XCTAssertEqual(store.loadSettingsWithSource().source, .unreadable)

        // Sound in every way but its size.
        let limit = YapSharedStore.maximumBytes(ofFile: name)
        try (good + Data(repeating: 0x20, count: limit + 1 - good.count)).write(to: file(name))
        assertLocked("one byte too many")
        try (good + Data(repeating: 0x20, count: limit - good.count)).write(to: file(name))
        XCTAssertFalse(reopened().loadPrivacyLockEnabled(), "as large as it may be")

        try putFile(name, bytes: Self.enormous)
        defaults.removeObject(forKey: Self.settings)
        assertLocked("with no copy")

        // Any other setting that is saved leaves it on, and the user can turn it off.
        XCTAssertTrue(store.saveSettings(YapSettings(privacyLockEnabled: false)))
        assertLocked("saved without having been unlocked")
        XCTAssertTrue(store.saveSettings(YapSettings(privacyLockEnabled: false), explicitUnlock: true))
        XCTAssertFalse(reopened().loadPrivacyLockEnabled())
    }

    func testACopyOfTheSettingsThatIsTooLargeIsLocked() throws {
        XCTAssertTrue(store.saveSettings(YapSettings(privacyLockEnabled: false), explicitUnlock: true))
        let good = try XCTUnwrap(defaults.data(forKey: Self.settings))
        let limit = YapSharedStore.maximumBytes(ofFile: "\(Self.settings).json")
        defaults.set(good + Data(repeating: 0x20, count: limit), forKey: Self.settings)
        XCTAssertFalse(store.isPrivacyLockConfirmedOff())
        try FileManager.default.removeItem(at: file("\(Self.settings).json"))
        assertLocked("and no file")
    }

    /// Thousands of words and snippets are somebody's own, and no reason to lock them out.
    func testSettingsWithALotOfWordsAreStillRead() {
        var settings = YapSettings(privacyLockEnabled: false)
        settings.vocabulary = (0..<5_000).map { YapVocabularyEntry(spokenForm: "spoken form \($0)", replacement: "Replacement \($0)") }
        XCTAssertTrue(store.saveSettings(settings, explicitUnlock: true))
        XCTAssertEqual(reopened().loadSettings().vocabulary.count, 5_000)
        XCTAssertFalse(reopened().loadPrivacyLockEnabled())
    }

    func testTheLockHoldsWhenTheSettingsItCameWithAreTooLargeToBeSaved() {
        var settings = YapSettings(privacyLockEnabled: false, autoCopyDictations: true)
        XCTAssertTrue(store.saveSettings(settings, explicitUnlock: true))
        settings.privacyLockEnabled = true
        settings.snippets = [YapSnippet(label: "Long", trigger: "long", expansion: String(repeating: "x", count: 3 * 1_024 * 1_024))]
        XCTAssertFalse(store.saveSettings(settings), "they were not saved")
        assertLocked("but the lock was")
        XCTAssertTrue(reopened().loadSettings().autoCopyDictations)
        XCTAssertFalse(reopened().loadSettings().snippets.contains { $0.label == "Long" })
    }

    // MARK: - The App

    private func source(_ path: String) throws -> String {
        let ios = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: ios.appendingPathComponent(path), encoding: .utf8)
    }

    private func body(of start: String, until end: String, in text: String) throws -> String {
        let from = try XCTUnwrap(text.range(of: start), start)
        let to = try XCTUnwrap(text.range(of: end, range: from.upperBound..<text.endIndex), end)
        return String(text[from.lowerBound..<to.lowerBound])
    }

    /// The app is not part of this package: what it does at launch is looked up in its source.
    func testTheAppReadsItsMeetingsOffTheMainThreadAndNeverSavesAListItHasNotRead() throws {
        let app = try source("Yap/Services/YapDictationBridge.swift")
        let launch = try body(of: "    init(store: YapSharedStore = .shared) {", until: "\n    deinit {", in: app)
        XCTAssertTrue(launch.contains("startLoadingMeetings()"))
        for early in ["loadMeetings()", "readMeetings()", "finishLoadingMeetings()", ".prune(meetings:"] {
            XCTAssertFalse(launch.contains(early), early)
        }
        let loading = try body(of: "    private func startLoadingMeetings() {", until: "\n    }\n", in: app)
        XCTAssertTrue(loading.contains("Task.detached(priority: .utility) { store.readMeetings() }"))
        XCTAssertTrue(loading.contains("guard let self, !self.areMeetingsLoaded else { return }"), "it would undo what changed since")

        // Each of these changes the list, or takes a meeting that is not in it for one that is gone.
        for (function, use) in [
            ("    private func beginMeetingRecording(", "meetings.insert("),
            ("    func saveMeetingNotes(_ notes: String, forSessionID", "var all = meetings"),
            ("    func deleteMeeting(id: String) {", "meetings.removeAll"),
            ("    func seedSampleConversation() {", "meetings.filter"),
            ("    func deleteTurns(_ removing:", "!meetings.contains"),
            ("    func strike(from start: Date", "meetings.filter"),
        ] {
            let text = try body(of: function, until: "\n    }\n", in: app)
            let read = try XCTUnwrap(text.range(of: "finishLoadingMeetings()"), function)
            let used = try XCTUnwrap(text.range(of: use), function)
            XCTAssertLessThan(read.lowerBound, used.lowerBound, function)
        }
        let keep = try body(of: "    func keep(shared", until: "\n    }\n", in: try source("Yap/Services/YapChatKeeper.swift"))
        XCTAssertTrue(keep.contains("finishLoadingMeetings()"))
        let search = try body(of: "    func prepare() {", until: "\n    }\n", in: try source("Yap/Services/YapGlobalSearchModel.swift"))
        XCTAssertTrue(search.contains("app.finishLoadingMeetings()\n        startFeeding()"))
        XCTAssertFalse(try source("Yap/Services/YapEditorialLibraryModel.swift").contains(".sweep("), "there is no list yet")
    }
}

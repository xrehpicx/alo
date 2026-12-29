import Darwin
import Foundation
import XCTest

@testable import yap_helper

/// Files that are too large, damaged or not readable: never loaded whole, never written over, and
/// never taken for a Mac on which nothing is locked.
final class SupportAndCollabBoundsTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("alo-bounds-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    // MARK: - Helpers

    /// A file of `bytes` zeros after `start` that takes up next to nothing on disk.
    private func writeSparse(_ url: URL, bytes: Int, start: Data = Data()) throws {
        try start.write(to: url)
        XCTAssertEqual(truncate(url.path, off_t(bytes)), 0)
    }

    private func setMode(_ mode: Int, _ url: URL) throws {
        try FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: url.path)
    }

    private func size(_ url: URL) throws -> Int {
        try XCTUnwrap(FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int)
    }

    private func inode(_ url: URL) throws -> Int {
        try XCTUnwrap(FileManager.default.attributesOfItem(atPath: url.path)[.systemFileNumber] as? Int)
    }

    private func names(in directory: URL) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: directory.path).sorted()
    }

    /// The most memory this process has ever used.
    private func peakFootprint() throws -> Int64 {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        XCTAssertEqual(result, KERN_SUCCESS)
        return info.ledger_phys_footprint_peak
    }

    private func entry(_ text: String, at: String = "2026-12-01T10:00:00Z", syncId: String? = nil) -> HistoryEntry {
        HistoryEntry(at: at, text: text, raw: nil, audioSeconds: 1, transcribeMs: nil, delivery: "pasted", syncId: syncId)
    }

    // MARK: - B8: a history that cannot be read is not an empty one

    func testSyncDoesNotReplaceAHistoryThatCannotBeRead() throws {
        let url = root.appendingPathComponent("history.jsonl")
        for text in ["one", "two"] {
            History.append(text: text, raw: nil, audioSeconds: 1, transcribeMs: 1, delivery: "pasted", to: url)
        }
        let before = try Data(contentsOf: url), file = try inode(url)
        try setMode(0, url)

        XCTAssertEqual(History.importSynced([entry("from the iPhone", syncId: "A-1")], to: url), 0)

        XCTAssertEqual(try inode(url), file)
        try setMode(0o600, url)
        XCTAssertEqual(try Data(contentsOf: url), before)
        // Once it can be read again the same batch goes in, beside what was there.
        XCTAssertEqual(History.importSynced([entry("from the iPhone", syncId: "A-1")], to: url), 1)
        XCTAssertEqual(Set(History.entries(from: url).map(\.text)), ["one", "two", "from the iPhone"])
    }

    func testSyncDoesNotReplaceAHistoryThatIsNotTextOrNotAFile() throws {
        let damaged = root.appendingPathComponent("damaged.jsonl")
        let bytes = Data("{\"at\":\"x\"}\n".utf8) + Data([0xFF, 0xFE, 0x0A])
        try bytes.write(to: damaged)
        XCTAssertEqual(History.importSynced([entry("new", syncId: "A-1")], to: damaged), 0)
        XCTAssertEqual(try Data(contentsOf: damaged), bytes)

        let folder = root.appendingPathComponent("folder.jsonl", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        XCTAssertEqual(History.importSynced([entry("new", syncId: "A-1")], to: folder), 0)
        XCTAssertEqual(try names(in: root), ["damaged.jsonl", "folder.jsonl"])
    }

    func testSyncStartsAHistoryThatIsNotThereYet() throws {
        let url = root.appendingPathComponent("new/history.jsonl")
        XCTAssertEqual(History.importSynced([entry("first", syncId: "A-1")], to: url), 1)
        XCTAssertEqual(History.entries(from: url).map(\.text), ["first"])
    }

    // MARK: - B9: nothing rewrites a history that is too large or unreadable

    private func changeInEveryWay(_ url: URL, _ existing: HistoryEntry) {
        History.delete(existing, at: url)
        History.setAudioFile("clip.wav", at: existing.at, text: existing.text, in: url)
        History.updateTags(at: existing.at, text: existing.text, emotion: "happy", score: 0.5, in: url)
        XCTAssertEqual(History.importSynced([entry("new", syncId: "A-1")], to: url), 0)
    }

    func testAnOversizedHistoryIsNeitherLoadedNorRewritten() throws {
        let url = root.appendingPathComponent("history.jsonl")
        let existing = entry("first")
        let line = try JSONEncoder().encode(existing) + Data([0x0A])
        let bytes = 600 * 1024 * 1024
        try writeSparse(url, bytes: bytes, start: line)
        let file = try inode(url), peak = try peakFootprint()

        changeInEveryWay(url, existing)
        XCTAssertEqual(History.entries(from: url), [])

        XCTAssertEqual(try inode(url), file)
        XCTAssertEqual(try size(url), bytes)
        XCTAssertLessThan(try peakFootprint() - peak, 64 * 1024 * 1024)

        // A dictation is still added to it, and the newest are still read, from its end.
        History.append(text: "\n", raw: nil, audioSeconds: 1, transcribeMs: 1, delivery: "pasted", to: url)
        History.append(text: "newest", raw: nil, audioSeconds: 1, transcribeMs: 1, delivery: "pasted", to: url)
        XCTAssertEqual(try inode(url), file)
        XCTAssertGreaterThan(try size(url), bytes)
        XCTAssertEqual(History.recent(1, from: url), ["newest"])
    }

    func testNoChangeWipesAHistoryThatCannotBeRead() throws {
        let url = root.appendingPathComponent("history.jsonl")
        let existing = entry("first")
        try (JSONEncoder().encode(existing) + Data([0x0A])).write(to: url)
        let before = try Data(contentsOf: url), file = try inode(url)
        try setMode(0, url)

        changeInEveryWay(url, existing)
        History.append(text: "lost", raw: nil, audioSeconds: 1, transcribeMs: 1, delivery: "pasted", to: url)

        XCTAssertEqual(try inode(url), file)
        try setMode(0o600, url)
        XCTAssertEqual(try Data(contentsOf: url), before)
    }

    func testChangesKeepEveryOtherLineAsItWas() throws {
        let url = root.appendingPathComponent("history.jsonl")
        let odd = "{\"at\":\"2026-12-01T09:00:00Z\",\"text\":\"héllo 👋🏽\",\"delivery\":\"pasted\",\"later\":[1,2]}"
        let junk = "not json at all"
        let target = entry("target")
        let line = String(decoding: try JSONEncoder().encode(target), as: UTF8.self)
        try Data([odd, junk, line].joined(separator: "\n").utf8).write(to: url)

        History.updateTags(at: target.at, text: "target", emotion: "happy", score: 0.5, in: url)
        History.setAudioFile("clip.wav", at: target.at, text: "target", in: url)
        XCTAssertEqual(History.entries(from: url).first?.emotion, "happy")
        XCTAssertEqual(History.entries(from: url).first?.audioFile, "clip.wav")
        XCTAssertEqual(History.importSynced([entry("early", at: "2026-12-01T08:00:00Z", syncId: "A-1")], to: url), 1)
        History.delete(target, at: url)

        let lines = try String(contentsOf: url, encoding: .utf8).split(separator: "\n").map(String.init)
        XCTAssertEqual(lines.count, 3)
        XCTAssertTrue(lines.contains(odd))
        XCTAssertTrue(lines.contains(junk))
        XCTAssertEqual(History.entries(from: url).map(\.text), ["héllo 👋🏽", "early"])
    }

    // MARK: - B10: settings that cannot be used are locked, and kept

    func testNoSettingsFileMeansTheDefaults() {
        let config = Config.load(from: root.appendingPathComponent("config.json"))
        XCTAssertEqual(config, Config())
        XCTAssertFalse(config.ambientEncryptWithSecureEnclave)
    }

    func testOversizedSettingsAreNotLoadedAndCountAsLocked() throws {
        let url = root.appendingPathComponent("config.json")
        let bytes = 600 * 1024 * 1024
        try writeSparse(url, bytes: bytes, start: Data(#"{"ambientEncryptWithSecureEnclave":false}"#.utf8))
        let peak = try peakFootprint()

        let config = Config.load(from: url)

        XCTAssertTrue(config.ambientEncryptWithSecureEnclave)
        XCTAssertFalse(config.computeServersWhileLocked)
        XCTAssertNotNil(Config.reasonNotToTimeSends(from: url))
        XCTAssertLessThan(try peakFootprint() - peak, 64 * 1024 * 1024)
        XCTAssertEqual(try size(url), bytes, "looking at it changes nothing")
        XCTAssertEqual(try names(in: root), ["config.json"])
    }

    func testSettingsThatCannotBeReadCountAsLocked() throws {
        let url = root.appendingPathComponent("config.json")
        let off = #""ambientEncryptWithSecureEnclave":false"#
        for (what, text) in [
            ("cut short", "{\(off)"), ("empty", ""), ("a list", "[]"), ("not JSON", "hello"),
            ("the lock twice", "{\"ambientEncryptWithSecureEnclave\":true,\(off)}"),
            ("a number", #"{"ambientEncryptWithSecureEnclave":0}"#),
            ("null", #"{"ambientEncryptWithSecureEnclave":null}"#),
        ] {
            try Data(text.utf8).write(to: url)
            XCTAssertTrue(Config.load(from: url).ambientEncryptWithSecureEnclave, what)
            XCTAssertTrue(JournalCLI.isPrivacyLocked(configURL: url, env: [:]), "\(what): the command agrees")
            XCTAssertEqual(try Data(contentsOf: url), Data(text.utf8), what)
        }
        try Data("{\(off)}".utf8).write(to: url)
        XCTAssertFalse(Config.load(from: url).ambientEncryptWithSecureEnclave)
        try setMode(0, url)
        XCTAssertTrue(Config.load(from: url).ambientEncryptWithSecureEnclave)
        XCTAssertTrue(JournalCLI.isPrivacyLocked(configURL: url, env: [:]))
    }

    func testSavingKeepsTheSettingsThatCouldNotBeUsed() throws {
        let url = root.appendingPathComponent("config.json")
        let damaged = Data(#"{"vocabulary":["Supabase"],"ambientEncryptWithSecureEnclave":true"#.utf8)
        try damaged.write(to: url)

        var config = Config.load(from: url)
        config.hotkey = "right_option"
        config.save(to: url)

        XCTAssertEqual(Config.load(from: url), config)
        XCTAssertTrue(Config.load(from: url).ambientEncryptWithSecureEnclave)
        let kept = try names(in: root).filter { $0 != "config.json" }
        XCTAssertEqual(kept.count, 1)
        XCTAssertEqual(try Data(contentsOf: root.appendingPathComponent(XCTUnwrap(kept.first))), damaged)
        // Settings that are in order are not kept twice.
        config.save(to: url)
        XCTAssertEqual(try names(in: root).count, 2)
    }

    func testSavingKeepsOversizedSettingsWithoutReadingThem() throws {
        let url = root.appendingPathComponent("config.json")
        let bytes = 600 * 1024 * 1024
        try writeSparse(url, bytes: bytes)
        let peak = try peakFootprint()
        Config.load(from: url).save(to: url)
        XCTAssertLessThan(try peakFootprint() - peak, 64 * 1024 * 1024)
        XCTAssertTrue(Config.load(from: url).ambientEncryptWithSecureEnclave)
        let kept = try XCTUnwrap(names(in: root).first { $0 != "config.json" })
        XCTAssertEqual(try size(root.appendingPathComponent(kept)), bytes)
    }

    func testOneSwitchDoesNotUnlockSettingsThatCannotBeUsed() throws {
        let url = root.appendingPathComponent("config.json")
        let damaged = Data(#"{"ambientEncryptWithSecureEnclave":true,"#.utf8)
        try damaged.write(to: url)
        Config.persist("paused", true, to: url)
        XCTAssertTrue(Config.load(from: url).paused)
        XCTAssertTrue(Config.load(from: url).ambientEncryptWithSecureEnclave)
        XCTAssertEqual(try names(in: root).count, 2)

        for (first, second) in [("true", "false"), ("false", "true")] {
            let twice = "{\"ambientEncryptWithSecureEnclave\":\(first),\"ambientEncryptWithSecureEnclave\":\(second)}"
            try Data(twice.utf8).write(to: url)
            Config.persist("paused", true, to: url)
            XCTAssertTrue(Config.load(from: url).ambientEncryptWithSecureEnclave, twice)
        }

        // What cannot even be looked at is left alone.
        try setMode(0, url)
        let file = try inode(url)
        Config.persist("paused", false, to: url)
        XCTAssertEqual(try inode(url), file)
        XCTAssertTrue(Config.load(from: url).ambientEncryptWithSecureEnclave)
    }

    // MARK: - C1: peer audio the manifest missed

    private let peer = "7d9f0c1e-5a53-4f0b-9b7e-2f1f0a6f3c11"
    private let host = "0b6e3f52-1c1d-4a55-8a0e-6f1b7a2d9e44"

    private func makeSession() throws -> URL {
        let dir = root.appendingPathComponent("session", isDirectory: true)
        try MeetingStore.appendManifestEvent(.collabStarted(MeetingCollabInfo(
            roomId: "room", hostDeviceId: host, hostEpoch: 1,
            participants: [
                CollabParticipantInfo(deviceId: host, displayName: "Raj", role: .host, joinedAtSessionSeconds: 0),
                CollabParticipantInfo(deviceId: peer, displayName: "Mia", role: .peer, joinedAtSessionSeconds: 0),
            ],
            localDeviceId: host, role: .host)), in: dir)
        return dir
    }

    private func makeWriter(_ dir: URL) throws -> CollabPeerTrackWriter {
        try XCTUnwrap(CollabPeerTrackWriter(
            sessionDirectory: dir, deviceId: peer, channel: .mic, sessionSecondsForPeerNanos: { Double($0) / 1e9 }))
    }

    private func frame(start: Int, value: Int16, epoch: UInt32 = 1) -> CollabPCMFrame {
        CollabPCMFrame(
            deviceId: peer, channel: .mic, trackEpoch: epoch, startSampleIndex: Int64(start),
            monotonicNanos: UInt64(start) * CollabRoomConstants.nanosPerSample, samples: [Int16](repeating: value, count: 1_600))
    }

    private func recorded(_ dir: URL) -> [MeetingChunkRecord] {
        MeetingStore.readManifest(in: dir).compactMap { if case .peerChunk(let record) = $0 { return record } else { return nil } }
    }

    private func firstSample(_ url: URL) throws -> Int16 {
        let data = try Data(contentsOf: url)
        return data.withUnsafeBytes { Int16(littleEndian: $0.loadUnaligned(fromByteOffset: PCM16WAVFile.headerSize, as: Int16.self)) }
    }

    func testAChunkIsNeitherLostNorReusedWhenTheManifestCannotBeWritten() throws {
        let dir = try makeSession(), manifest = dir.appendingPathComponent("manifest.jsonl")
        let peerDir = dir.appendingPathComponent("peers/\(peer)", isDirectory: true)
        let writer = try makeWriter(dir)
        try writer.write(frame(start: 0, value: 11))
        try setMode(0o400, manifest)

        XCTAssertThrowsError(try writer.rotate())
        XCTAssertEqual(recorded(dir), [])
        XCTAssertEqual(try names(in: peerDir), ["000000.unrecorded.json", "000000.wav"])

        // The next audio gets a file of its own, and a chunk that ends by itself does not stop it.
        XCTAssertEqual(try writer.write(frame(start: 1_600, value: 22)), 1_600)
        XCTAssertEqual(try writer.write(frame(start: 9_600, value: 33)), 1_600)
        XCTAssertEqual(try firstSample(peerDir.appendingPathComponent("000000.wav")), 11)
        XCTAssertEqual(try firstSample(peerDir.appendingPathComponent("000001.wav")), 22)

        // Once the manifest can be written again it gets all of them, in order and once.
        try setMode(0o600, manifest)
        try writer.rotate()
        XCTAssertEqual(recorded(dir).map(\.filename), ["000000.wav", "000001.wav", "000002.wav"])
        XCTAssertEqual(recorded(dir), writer.closedRecords)
        XCTAssertEqual(recorded(dir).map(\.startSampleIndex), [0, 1_600, 9_600])
        XCTAssertEqual(try names(in: peerDir), ["000000.wav", "000001.wav", "000002.wav"])
        try writer.rotate()
        XCTAssertEqual(recorded(dir).count, 3)
    }

    func testAChunkThatWasNotRecordedIsFoundBeforeTheSessionIsFinalized() throws {
        let dir = try makeSession(), manifest = dir.appendingPathComponent("manifest.jsonl")
        do {
            let writer = try makeWriter(dir)
            try writer.write(frame(start: 0, value: 11))
            try writer.rotate()
            try writer.write(frame(start: 160_000, value: 22))
            try setMode(0o400, manifest)
            writer.close()
        }
        // alo quits here. Without the record, the second chunk would be left out of the room.
        try setMode(0o600, manifest)
        XCTAssertEqual(recorded(dir).count, 1)

        XCTAssertFalse(CollabSessionState.blocksLocalFinalize(dir))

        XCTAssertEqual(recorded(dir).map(\.startSampleIndex), [0, 160_000])
        XCTAssertEqual(try names(in: dir.appendingPathComponent("peers/\(peer)")), ["000000.wav", "000001.wav"])
        CollabPeerTrackWriter.recoverUnrecordedChunks(in: dir)
        XCTAssertEqual(recorded(dir).count, 2, "recovering twice adds nothing")
    }

    func testAnotherWriterRecoversWhatAnEarlierOneLeftOnlyOnce() throws {
        let dir = try makeSession(), manifest = dir.appendingPathComponent("manifest.jsonl")
        let first = try makeWriter(dir)
        try first.write(frame(start: 0, value: 11))
        try setMode(0o400, manifest)
        XCTAssertThrowsError(try first.rotate())
        try setMode(0o600, manifest)

        let second = try makeWriter(dir)
        XCTAssertEqual(recorded(dir).count, 1)
        try first.rotate()
        XCTAssertEqual(recorded(dir).count, 1, "the first writer sees that it was recorded")
        try second.write(frame(start: 1_600, value: 22, epoch: 2))
        try second.rotate()
        XCTAssertEqual(recorded(dir).map(\.filename), ["000000.wav", "000001.wav"])
    }

    func testARecordDoesNotJoinALineThatWasCutShort() throws {
        let dir = try makeSession(), manifest = dir.appendingPathComponent("manifest.jsonl")
        let handle = try FileHandle(forWritingTo: manifest)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data("{\"peerChunk\":{".utf8))
        try handle.close()
        let writer = try makeWriter(dir)
        try writer.write(frame(start: 0, value: 11))
        try writer.rotate()
        XCTAssertEqual(recorded(dir).count, 1)
    }

    func testAFileThatIsAlreadyThereIsNeverEmptied() throws {
        let dir = try makeSession()
        let writer = try makeWriter(dir)
        let peerDir = dir.appendingPathComponent("peers/\(peer)", isDirectory: true)
        try FileManager.default.createDirectory(at: peerDir, withIntermediateDirectories: true)
        let other = Data("somebody else's audio".utf8)
        try other.write(to: peerDir.appendingPathComponent("000000.wav"))
        try writer.write(frame(start: 0, value: 11))
        try writer.rotate()
        XCTAssertEqual(try Data(contentsOf: peerDir.appendingPathComponent("000000.wav")), other)
        XCTAssertEqual(recorded(dir).map(\.filename), ["000001.wav"])
    }

    func testARecordForAnotherFileOrPeerIsNotBelieved() throws {
        let dir = try makeSession()
        let peerDir = dir.appendingPathComponent("peers/\(peer)", isDirectory: true)
        try FileManager.default.createDirectory(at: peerDir, withIntermediateDirectories: true)
        try Data(count: 100).write(to: peerDir.appendingPathComponent("000000.wav"))
        func plant(_ filename: String, peerId: String) throws {
            let record = MeetingChunkRecord(
                channel: .mic, index: 0, filename: filename, startSampleIndex: 0, frameCount: 28, sampleRate: 16_000,
                anchors: [], peerId: peerId, trackEpoch: 1)
            try JSONEncoder().encode(record).write(to: peerDir.appendingPathComponent("000000.unrecorded.json"))
        }
        try plant("../000000.wav", peerId: peer)
        CollabPeerTrackWriter.recoverUnrecordedChunks(in: dir)
        try plant("000000.wav", peerId: host)
        CollabPeerTrackWriter.recoverUnrecordedChunks(in: dir)
        XCTAssertEqual(recorded(dir), [])
        try plant("000000.wav", peerId: peer)
        CollabPeerTrackWriter.recoverUnrecordedChunks(in: dir)
        XCTAssertEqual(recorded(dir).count, 1)
    }

    // MARK: - C2: packages are hashed in pieces and have limits

    private func saveTranscript(in dir: URL) throws {
        try MeetingStore.saveTranscript(MeetingTranscriptDocument(
            id: "room", title: "Room", createdAt: "2026-12-10T09:00:00Z", status: .completed, captureMode: .singleMic,
            speakers: [], segments: []), in: dir)
    }

    private func offer(_ sizes: [String: Int], hashes: [String: String] = [:]) -> FinalPackageOffer {
        FinalPackageOffer(
            packageId: String(repeating: "a", count: 64), roomId: "room", hostDeviceId: host, hostEpoch: 1,
            files: CollabFinalPackage.fileNames.map {
                FinalPackageFile(name: $0, size: sizes[$0] ?? 2, sha256: hashes[$0] ?? String(repeating: "0", count: 64))
            })
    }

    func testHashingInPiecesGivesTheSameHash() throws {
        let url = root.appendingPathComponent("file")
        let piece = CollabFileDigest.pieceBytes
        for count in [0, 1, piece - 1, piece, piece + 1, piece * 3 + 7] {
            let data = Data((0..<count).map { UInt8(truncatingIfNeeded: $0 &* 31) })
            try data.write(to: url)
            let digest = try CollabFileDigest(of: url, maxBytes: count)
            XCTAssertEqual(digest.size, count)
            XCTAssertEqual(digest.sha256, data.sha256Hex)
        }
        XCTAssertThrowsError(try CollabFileDigest(of: url, maxBytes: piece))
    }

    func testAHugePackageIsOfferedAndVerifiedWithoutLoadingIt() throws {
        let session = root.appendingPathComponent("host", isDirectory: true)
        let outgoing = root.appendingPathComponent("outgoing", isDirectory: true)
        try FileManager.default.createDirectory(at: session, withIntermediateDirectories: true)
        try saveTranscript(in: session)
        let bytes = 600 * 1024 * 1024
        try writeSparse(session.appendingPathComponent("audio.m4a"), bytes: bytes, start: Data("audio".utf8))
        let peak = try peakFootprint()

        let offer = try CollabFinalPackage.prepare(
            sessionDir: session, outgoingDir: outgoing, roomId: "room", hostDeviceId: host, hostEpoch: 1)
        XCTAssertTrue(CollabFinalPackage.isValid(offer))
        XCTAssertEqual(offer.files.first { $0.name == "audio.m4a" }?.size, bytes)

        for name in CollabFinalPackage.fileNames {
            try FileManager.default.moveItem(
                at: outgoing.appendingPathComponent(name), to: outgoing.appendingPathComponent(name + ".part"))
        }
        XCTAssertTrue(CollabFinalPackage.verify(stagingDir: outgoing, offer: offer))
        XCTAssertLessThan(try peakFootprint() - peak, 100 * 1024 * 1024)

        // One byte in the middle.
        let handle = try FileHandle(forWritingTo: outgoing.appendingPathComponent("audio.m4a.part"))
        try handle.seek(toOffset: UInt64(bytes / 2))
        try handle.write(contentsOf: Data([1]))
        try handle.close()
        XCTAssertFalse(CollabFinalPackage.verify(stagingDir: outgoing, offer: offer))
    }

    func testAnOfferOverAnyLimitIsRefused() {
        let json = CollabRoomConstants.packageJSONMaxBytes, audio = CollabRoomConstants.packageAudioMaxBytes
        XCTAssertTrue(CollabFinalPackage.isValid(offer(["transcript.json": json])))
        XCTAssertTrue(CollabFinalPackage.isValid(offer(["audio.m4a": audio])))
        XCTAssertFalse(CollabFinalPackage.isValid(offer(["transcript.json": json + 1])))
        XCTAssertFalse(CollabFinalPackage.isValid(offer(["embeddings.json": json + 1])))
        XCTAssertFalse(CollabFinalPackage.isValid(offer(["audio.m4a": audio + 1])))
        XCTAssertFalse(CollabFinalPackage.isValid(offer(["audio.m4a": audio, "transcript.json": json, "embeddings.json": json])))
        XCTAssertFalse(CollabFinalPackage.isValid(offer(["audio.m4a": -1])))
        var twice = offer([:])
        twice.files.append(twice.files[0])
        XCTAssertFalse(CollabFinalPackage.isValid(twice))
    }

    func testAnOversizedTranscriptIsNeitherSharedNorImported() throws {
        let session = root.appendingPathComponent("host", isDirectory: true)
        let staging = root.appendingPathComponent("staging", isDirectory: true)
        for dir in [session, staging] { try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true) }
        let bytes = 600 * 1024 * 1024
        try writeSparse(session.appendingPathComponent("transcript.json"), bytes: bytes)
        try Data("audio".utf8).write(to: session.appendingPathComponent("audio.m4a"))
        try writeSparse(staging.appendingPathComponent("transcript.json.part"), bytes: bytes)
        let peak = try peakFootprint()

        XCTAssertFalse(CollabFinalPackage.isSafeToPublish(sessionDir: session))
        XCTAssertThrowsError(try CollabFinalPackage.prepare(
            sessionDir: session, outgoingDir: root.appendingPathComponent("outgoing"), roomId: "room", hostDeviceId: host, hostEpoch: 1))
        let forged = offer(["transcript.json": bytes])
        XCTAssertFalse(CollabFinalPackage.verify(stagingDir: staging, offer: forged))
        XCTAssertThrowsError(try CollabFinalPackage.importPackage(
            offer: forged, stagingDir: staging, into: session, localDeviceId: peer))
        XCTAssertLessThan(try peakFootprint() - peak, 64 * 1024 * 1024)
    }

    func testOversizedEmbeddingsAreLeftOutOfThePackage() throws {
        let session = root.appendingPathComponent("host", isDirectory: true)
        let outgoing = root.appendingPathComponent("outgoing", isDirectory: true)
        try FileManager.default.createDirectory(at: session, withIntermediateDirectories: true)
        try saveTranscript(in: session)
        try Data("audio".utf8).write(to: session.appendingPathComponent("audio.m4a"))
        try writeSparse(session.appendingPathComponent("embeddings.json"), bytes: CollabRoomConstants.packageJSONMaxBytes + 1)
        _ = try CollabFinalPackage.prepare(
            sessionDir: session, outgoingDir: outgoing, roomId: "room", hostDeviceId: host, hostEpoch: 1)
        XCTAssertEqual(try Data(contentsOf: outgoing.appendingPathComponent("embeddings.json")), Data("{}".utf8))
    }

    // MARK: - C4: cues

    private func knock(_ title: String, at: Date = Date()) -> AmbientAlertEvent {
        AmbientAlertEvent(kind: .roomSound, symbol: "bell", title: title, detail: "", at: at)
    }

    func testOversizedCuesAreSetAsideUnread() throws {
        let url = root.appendingPathComponent("cues.json"), aside = AmbientTimelineStore.unreadableCuesURL(for: url)
        let bytes = 600 * 1024 * 1024
        try writeSparse(url, bytes: bytes)
        let peak = try peakFootprint()

        XCTAssertEqual(AmbientTimelineStore.loadCues(from: url), [])

        XCTAssertLessThan(try peakFootprint() - peak, 64 * 1024 * 1024)
        XCTAssertEqual(try size(aside), bytes)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        AmbientTimelineStore.recordCue(knock("Knock"), sessionId: nil, in: url)
        XCTAssertEqual(AmbientTimelineStore.loadCues(from: url).map(\.title), ["Knock"])
        XCTAssertEqual(try size(aside), bytes)
    }

    func testDamagedCuesAreKeptUntilSomethingIsForgottenOrTheyAreTooOld() throws {
        let url = root.appendingPathComponent("cues.json"), aside = AmbientTimelineStore.unreadableCuesURL(for: url)
        let damaged = Data("[{\"title\":\"Someone called".utf8)
        try damaged.write(to: url)
        AmbientTimelineStore.recordCue(knock("Knock"), sessionId: nil, in: url)
        XCTAssertEqual(try Data(contentsOf: aside), damaged)

        // Nobody can tell what is in it, so a Forget takes it along.
        AmbientTimelineStore.pruneCues(sessionIds: ["amb-1"], in: url)
        XCTAssertFalse(FileManager.default.fileExists(atPath: aside.path))
        XCTAssertEqual(AmbientTimelineStore.loadCues(from: url).map(\.title), ["Knock"])

        try damaged.write(to: aside)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -31 * 86_400)], ofItemAtPath: aside.path)
        AmbientTimelineStore.recordCue(knock("Bell"), sessionId: nil, in: url)
        XCTAssertFalse(FileManager.default.fileExists(atPath: aside.path))
    }

    func testAFullCueFileIsFarBelowTheLimit() throws {
        let url = root.appendingPathComponent("cues.json")
        let long = String(repeating: "word ", count: 100)
        let cues = (0..<AmbientTimelineStore.maxCues).map {
            AmbientTimelineCue(
                id: "\($0)", kind: "nameCall", symbol: "bell", title: long, detail: long, at: Date(timeIntervalSince1970: 1_790_000_000),
                sessionId: UUID().uuidString, confidence: 0.5)
        }
        AmbientTimelineStore.saveCues(cues, to: url)
        XCTAssertLessThan(try size(url), AmbientTimelineStore.maxCueFileBytes / 4)
        XCTAssertEqual(AmbientTimelineStore.loadCues(from: url), cues)
    }
}

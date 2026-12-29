import XCTest
@testable import yap_helper

/// What a damaged or enormous session folder must not do to the recording being made, to the others
/// and to alo itself.
final class MeetingStorageHardeningTests: XCTestCase {
    private var root: URL!
    private let fm = FileManager.default
    private let minute = Int(MeetingRecorder.chunkTargetFrames)
    private let plenty: (URL) -> Int64? = { _ in .max }

    override func setUpWithError() throws {
        root = fm.temporaryDirectory.appendingPathComponent("yap-hardening-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDown() { try? fm.removeItem(at: root) }

    // MARK: Helpers

    private func session(_ mode: MeetingCaptureMode = .singleMic) throws -> URL {
        try MeetingStore.createSession(title: "Sync", captureMode: mode, languageMode: .auto, root: root).directory
    }

    private func writer(
        _ dir: URL, _ channel: MeetingChannel = .mic, disk: ((URL) -> Int64?)? = nil
    ) -> MeetingRecorder.ChannelWriter {
        MeetingRecorder.ChannelWriter(
            channel: channel, directory: dir.appendingPathComponent(channel == .mic ? "mic" : "sys", isDirectory: true),
            availableDiskBytes: disk ?? plenty)
    }

    private func wavs(_ dir: URL, _ sub: String = "mic") -> [String] {
        ((try? fm.contentsOfDirectory(atPath: dir.appendingPathComponent(sub).path)) ?? []).filter { $0.hasSuffix(".wav") }.sorted()
    }

    private func frames(_ dir: URL, _ sub: String = "mic") throws -> Int {
        try MeetingAudioTrack(wavFilesIn: dir.appendingPathComponent(sub, isDirectory: true))?.count ?? 0
    }

    private func tone(_ count: Int, hz: Double = 440) -> [Float] {
        (0..<count).map { Float(sin(2 * .pi * hz * Double($0) / 16_000)) * 0.4 }
    }

    private func write(_ samples: [Float], to url: URL) throws {
        let wav = try PCM16WAVFile(creating: url)
        try wav.append(floats: samples)
        wav.close()
    }

    /// A header that says there is nothing, as in a chunk that was never closed.
    private func breakHeader(_ url: URL) throws {
        let file = try FileHandle(forUpdating: url)
        try file.write(contentsOf: PCM16WAVFile.makeHeader(dataBytes: 0, sampleRate: 16_000))
        try file.close()
    }

    private func isHeaderBroken(_ url: URL) throws -> Bool {
        try Data(contentsOf: url).prefix(PCM16WAVFile.headerSize) == PCM16WAVFile.makeHeader(dataBytes: 0, sampleRate: 16_000)
    }

    private func addEmptyChunks(_ count: Int, from first: Int, in dir: URL, _ sub: String = "mic") throws {
        let header = PCM16WAVFile.makeHeader(dataBytes: 0, sampleRate: 16_000)
        for i in first..<(first + count) {
            try header.write(to: dir.appendingPathComponent(sub).appendingPathComponent(String(format: "%06d.wav", i)))
        }
    }

    private func emptyChunkLine(_ index: Int) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(MeetingManifestEvent.chunkClosed(MeetingChunkRecord(
            channel: .mic, index: index, filename: String(format: "%06d.wav", index), startSampleIndex: Int64(index),
            frameCount: 0, sampleRate: 16_000, anchors: []))) + [0x0A]
    }

    /// More lines of empty chunks than are ever read.
    private func floodManifest(of dir: URL) throws {
        var block = Data()
        for i in 0..<5_000 { block.append(try emptyChunkLine(i)) }
        let file = try FileHandle(forWritingTo: dir.appendingPathComponent("manifest.jsonl"))
        try file.seekToEnd()
        for _ in 0...(MeetingStore.ReadLimit.manifest / block.count) { try file.write(contentsOf: block) }
        try file.close()
    }

    /// A file of that length without anything in it, which takes no room on disk.
    private func makeHuge(_ name: String, in dir: URL, bytes: Int) throws {
        let url = dir.appendingPathComponent(name)
        fm.createFile(atPath: url.path, contents: nil)
        XCTAssertEqual(truncate(url.path, off_t(bytes)), 0)
    }

    private func document(
        _ dir: URL, mode: MeetingCaptureMode = .singleMic, seconds: Double = 3, isAmbient: Bool = false
    ) -> MeetingTranscriptDocument {
        var doc = MeetingTranscriptDocument(
            id: dir.lastPathComponent, title: "Sync", createdAt: "2026-12-07T01:30:00Z", status: .completed,
            captureMode: mode, languageMode: .auto, speakers: [MeetingSpeaker(id: "S", displayName: "Speaker 1")],
            segments: [MeetingSegment(speakerId: "S", speakerLabel: "Speaker 1", start: 0, end: 1, text: "Hello there")],
            isAmbient: isAmbient)
        doc.metrics.durationSeconds = seconds
        return doc
    }

    /// A finished meeting with one microphone, of which only the playback file is left.
    private func archivedSingleMic(_ samples: [Float]) throws -> URL {
        let dir = try session()
        try MeetingStore.saveTranscript(document(dir, seconds: Double(samples.count) / 16_000), in: dir)
        XCTAssertTrue(MeetingStorageTier.writeCompactAAC(samples16k: samples, to: dir.appendingPathComponent("audio.m4a")))
        return dir
    }

    private func recorder(disk: ((URL) -> Int64?)? = nil) -> MeetingRecorder {
        let recorder = MeetingRecorder()
        recorder.openMicForTesting = { $0 ?? 7 }
        recorder.availableDiskBytes = disk ?? plenty
        return recorder
    }

    // MARK: A1

    func testAGapOverSeveralChunksMakesOneFileForEachMinute() throws {
        let dir = try session()
        let mic = writer(dir)
        try mic.append(samples16k: tone(minute - 16_000), firstHostTime: 1, anchorSessionSeconds: 0, sessionDir: dir)
        try mic.appendSilenceGap(frames: 2 * minute, sessionSeconds: 59, sessionDir: dir)
        try mic.append(samples16k: tone(16_000), firstHostTime: 2, anchorSessionSeconds: 179, sessionDir: dir)
        try mic.rotateChunk(sessionDir: dir)

        XCTAssertEqual(wavs(dir), ["000000.wav", "000001.wav", "000002.wav"])
        XCTAssertEqual(try frames(dir), 3 * minute)
        XCTAssertEqual(mic.totalSamplesWritten, Int64(3 * minute))
        let track = try XCTUnwrap(MeetingAudioTrack(wavFilesIn: dir.appendingPathComponent("mic")))
        XCTAssertEqual(try track.read((minute - 16_000)..<(3 * minute - 16_000)).max(), 0)
        XCTAssertGreaterThan(try XCTUnwrap(track.read((3 * minute - 16_000)..<(3 * minute)).max()), 0.3)
    }

    func testAGapThatFillsAChunkExactlyLeavesNoEmptyFile() throws {
        let dir = try session()
        let mic = writer(dir)
        try mic.appendSilenceGap(frames: minute, sessionSeconds: 0, sessionDir: dir)
        XCTAssertNil(mic.currentFile)
        XCTAssertEqual(wavs(dir), ["000000.wav"])
        XCTAssertEqual(mic.chunkIndex, 1)
    }

    func testAChunkThatIsAlreadyFullIsClosedFirst() throws {
        let dir = try session()
        let mic = writer(dir)
        try mic.openChunkIfNeeded()
        try mic.currentFile?.appendSilence(frames: minute)
        try mic.appendSilenceGap(frames: 10, sessionSeconds: 60, sessionDir: dir)
        XCTAssertEqual(mic.currentFile?.framesWritten, 10)
        try mic.appendPreRoll(samples16k: tone(minute), sessionDir: dir)
        XCTAssertEqual(mic.currentFile?.framesWritten, 10)
        XCTAssertEqual(wavs(dir).count, 3)
    }

    // MARK: A2

    func testNothingCanBeWrittenToAClosedFile() throws {
        let wav = try PCM16WAVFile(creating: root.appendingPathComponent("a.wav"))
        try wav.append(floats: [0.1, 0.2])
        wav.close()
        for write in [{ try wav.append(floats: [0.1]) }, { try wav.append(int16: [1]) }, { try wav.appendSilence(frames: 1) }] {
            XCTAssertThrowsError(try write()) { XCTAssertEqual($0 as? PCM16WAVFile.Failure, .closed) }
        }
        XCTAssertEqual(wav.framesWritten, 2)
        XCTAssertEqual(try PCM16WAVFile.readFloats(from: wav.url).count, 2)
    }

    // MARK: A3

    func testAChunkKeepsItsFileWhenTheManifestCannotBeWritten() throws {
        let dir = try session()
        let manifest = dir.appendingPathComponent("manifest.jsonl"), aside = dir.appendingPathComponent("aside")
        let mic = writer(dir)
        try mic.append(samples16k: tone(16_000), firstHostTime: 1, anchorSessionSeconds: 0, sessionDir: dir)
        try fm.moveItem(at: manifest, to: aside)
        try fm.createDirectory(at: manifest, withIntermediateDirectories: false)
        XCTAssertThrowsError(try mic.rotateChunk(sessionDir: dir))
        try fm.removeItem(at: manifest)
        try fm.moveItem(at: aside, to: manifest)

        let first = try Data(contentsOf: dir.appendingPathComponent("mic/000000.wav"))
        try mic.append(samples16k: tone(8_000), firstHostTime: 2, anchorSessionSeconds: 1, sessionDir: dir)
        try mic.rotateChunk(sessionDir: dir)
        XCTAssertEqual(try Data(contentsOf: dir.appendingPathComponent("mic/000000.wav")), first)
        XCTAssertEqual(wavs(dir), ["000000.wav", "000001.wav"])
        XCTAssertEqual(try frames(dir), 24_000)
    }

    func testAChunkNeverTakesTheNameOfAFileThatIsThere() throws {
        let dir = try session()
        let url = dir.appendingPathComponent("mic/000000.wav")
        try write(tone(1_600), to: url)
        let before = try Data(contentsOf: url)
        let mic = writer(dir)
        try mic.append(samples16k: tone(1_600), firstHostTime: 1, anchorSessionSeconds: 0, sessionDir: dir)
        XCTAssertEqual(mic.currentFile?.url.lastPathComponent, "000001.wav")
        XCTAssertEqual(try Data(contentsOf: url), before)
    }

    // MARK: A4

    func testTheLengthOfAGapIsBounded() {
        for seconds in [Double.nan, .infinity, -.infinity, -1, 0] {
            XCTAssertEqual(MeetingRecorder.boundedGapFrames(seconds: seconds), 0)
        }
        XCTAssertEqual(MeetingRecorder.boundedGapFrames(seconds: 1.5), 24_000)
        XCTAssertEqual(MeetingRecorder.boundedGapFrames(seconds: 1e300), MeetingRecorder.maxGapFrames)

        XCTAssertEqual(MeetingRecorder.boundedDroppedFrames(dropped: 48_000, sampleRate: 48_000), 16_000)
        XCTAssertEqual(MeetingRecorder.boundedDroppedFrames(dropped: .max, sampleRate: 48_000), MeetingRecorder.maxGapFrames)
        for (dropped, rate) in [(-5, 48_000), (0, 48_000), (100, 0), (100, -1), (100, Double.nan), (100, .infinity)] {
            XCTAssertEqual(MeetingRecorder.boundedDroppedFrames(dropped: dropped, sampleRate: rate), 0)
        }
    }

    func testTheManifestSaysHowLongAGapReallyWas() throws {
        let dir = try session()
        let mic = writer(dir)
        mic.maxSessionGapFrames = MeetingRecorder.maxGapFrames + 100
        let day = 86_400.0
        for _ in 0..<3 {
            try mic.appendSilenceGap(frames: Int(day) * 16_000, gapSeconds: day, sessionSeconds: 5, sessionDir: dir)
        }
        let gaps = MeetingStore.readManifest(in: dir).compactMap { event -> (Double, Int64)? in
            if case .gap(_, _, let seconds, let padded) = event { (seconds, padded) } else { nil }
        }
        XCTAssertEqual(gaps.map(\.0), [day, day, day])
        XCTAssertEqual(gaps.map(\.1), [Int64(MeetingRecorder.maxGapFrames), 100, 0])
        XCTAssertEqual(mic.totalSamplesWritten, Int64(MeetingRecorder.maxGapFrames + 100))
    }

    // MARK: A5

    func testSilenceStopsWhereTheDiskHasNoRoomLeft() throws {
        let dir = try session()
        var checks = 0
        let mic = writer(dir) { _ in
            checks += 1
            return checks == 1 ? .max : MeetingRecorder.minFreeDiskBytes - 1
        }
        XCTAssertThrowsError(try mic.appendSilenceGap(frames: 2 * minute, sessionSeconds: 0, sessionDir: dir)) {
            XCTAssertEqual($0 as? MeetingRecorder.LowDiskSpace, .init(freeBytes: MeetingRecorder.minFreeDiskBytes - 1))
        }
        XCTAssertEqual(mic.totalSamplesWritten, Int64(minute))
        XCTAssertEqual(wavs(dir), ["000000.wav"])
    }

    func testAGapOnAFullDiskPausesTheRecording() throws {
        let isFull = Flag()
        let recorder = recorder { _ in isFull.isSet ? 1 : .max }
        let told = expectation(description: "told")
        recorder.onDiskError = {
            XCTAssertTrue($0.hasPrefix("Low disk space"), $0)
            told.fulfill()
        }
        let started = try recorder.start(captureMode: .singleMic, root: root)
        // The recorder's own check comes first, and then not for five seconds.
        Thread.sleep(forTimeInterval: 0.2)
        recorder.waitUntilWrittenForTesting()
        isFull.set()
        for seconds in [Double.nan, .infinity, -3] { recorder.padChannelGap(channel: .mic, gapSeconds: seconds) }
        recorder.waitUntilWrittenForTesting()
        XCTAssertFalse(recorder.isPaused)

        recorder.padChannelGap(channel: .mic, gapSeconds: 90)
        wait(for: [told], timeout: 5)
        XCTAssertTrue(recorder.isPaused)
        _ = recorder.stop()
        XCTAssertEqual(try frames(started.directory), 0)
    }

    private final class Flag: @unchecked Sendable {
        private let lock = NSLock()
        private var value = false
        var isSet: Bool { lock.withLock { value } }
        func set() { lock.withLock { value = true } }
    }

    // MARK: B1

    /// 2,100 empty files in between two with something in them, as a gap used to leave.
    private func runawaySession() throws -> URL {
        let dir = try session()
        try write(tone(1_600), to: dir.appendingPathComponent("mic/000000.wav"))
        try addEmptyChunks(MeetingStore.runawayEmptyFiles + 100, from: 1, in: dir)
        try write(tone(3_200), to: dir.appendingPathComponent("mic/005000.wav"))
        return dir
    }

    func testRecoveryRepairsTheHealthyAndLeavesARunawayFolder() throws {
        let runaway = try runawaySession(), healthy = try session()
        let broken = runaway.appendingPathComponent("mic/005000.wav"), open = healthy.appendingPathComponent("mic/000000.wav")
        try write(tone(1_600), to: open)
        try breakHeader(open)
        try breakHeader(broken)

        XCTAssertEqual(
            Set(MeetingStore.recoverInterruptedSessions(root: root).map(\.lastPathComponent)),
            [runaway.lastPathComponent, healthy.lastPathComponent])
        XCTAssertFalse(try isHeaderBroken(open))
        XCTAssertTrue(try isHeaderBroken(broken), "not gone through file by file")
        XCTAssertFalse(MeetingStore.isSessionLocked(healthy))
    }

    func testHealingRemovesOnlyFilesWithNothingInThem() throws {
        let dir = try runawaySession()
        try Data("x".utf8).write(to: dir.appendingPathComponent("mic/note.txt"))
        try floodManifest(of: dir)
        let span = MeetingManifestEvent.dictationSpan(.init(startSessionSeconds: 1, endSessionSeconds: 2))
        try MeetingStore.appendManifestEvent(span, in: dir)

        let lock = try XCTUnwrap(MeetingStore.acquireSessionLock(in: dir))
        XCTAssertEqual(MeetingStore.healRunawayChunks(in: dir), 0, "it may be recording")
        lock.release()

        XCTAssertTrue(MeetingStore.hasRunawayChunks(in: dir))
        XCTAssertEqual(MeetingStore.healRunawayChunks(in: dir), MeetingStore.runawayEmptyFiles + 100)
        XCTAssertEqual(wavs(dir), ["000000.wav", "005000.wav"])
        XCTAssertEqual(try frames(dir), 4_800)
        XCTAssertTrue(fm.fileExists(atPath: dir.appendingPathComponent("mic/note.txt").path))
        XCTAssertFalse(MeetingStore.hasRunawayChunks(in: dir))
        XCTAssertFalse(MeetingStore.isSessionLocked(dir))
        XCTAssertFalse(MeetingStore.isOversized(dir.appendingPathComponent("manifest.jsonl"), maxBytes: 10_000))
        XCTAssertEqual(MeetingStore.readManifest(in: dir).last, span)
        XCTAssertEqual(MeetingStore.readManifest(in: dir).count, 2)

        // A few empty files are nothing out of the ordinary.
        try addEmptyChunks(3, from: 6_000, in: dir)
        XCTAssertEqual(MeetingStore.healRunawayChunks(in: dir), 0)
        XCTAssertEqual(wavs(dir).count, 5)
    }

    func testTheScanAtLaunchDoesNotKeepTheMainThread() throws {
        let runaway = try runawaySession(), healthy = try session()
        let controller = MeetingController()
        let done = expectation(description: "scanned")
        var found: [URL]?
        controller.scanRecoverableSessions(root: root) {
            XCTAssertTrue(Thread.isMainThread)
            found = $0
            done.fulfill()
        }
        XCTAssertNil(found)
        wait(for: [done], timeout: 30)
        XCTAssertEqual(
            Set(found?.map(\.lastPathComponent) ?? []), [runaway.lastPathComponent, healthy.lastPathComponent])
        XCTAssertEqual(wavs(runaway), ["000000.wav", "005000.wav"], "healed on the way")
    }

    // MARK: B2

    func testAnEndlessManifestIsListedByItsStartAndEnd() throws {
        let huge = try session(), healthy = try session()
        let span = MeetingManifestEvent.dictationSpan(.init(startSessionSeconds: 1, endSessionSeconds: 2))
        try MeetingStore.appendManifestEvent(span, in: huge)
        try floodManifest(of: huge)
        let end = MeetingManifestEvent.sessionEnd(endedAt: "2026-12-07T02:00:00Z", durationSeconds: 1_800)
        try MeetingStore.appendManifestEvent(end, in: huge)
        try MeetingStore.appendManifestEvent(.sessionEnd(endedAt: "2026-12-07T02:00:00Z", durationSeconds: 60), in: healthy)

        let records = MeetingStore.listSessions(root: root, activeSessionId: "none")
        XCTAssertEqual(records.count, 2)
        XCTAssertEqual(records.first { $0.id == huge.lastPathComponent }?.durationSeconds, 1_800)
        XCTAssertEqual(records.first { $0.id == healthy.lastPathComponent }?.durationSeconds, 60)

        let outline = MeetingStore.readManifestOutline(in: huge)
        XCTAssertLessThan(outline.count, 5_000)
        XCTAssertEqual(outline.last, end)
        // Whoever makes the transcript still learns what must be kept out of it.
        let all = MeetingStore.readManifest(in: huge)
        XCTAssertEqual(all.count, 3)
        XCTAssertEqual(Array(all.dropFirst()), [span, end])
    }

    func testADamagedLineCostsOnlyItself() throws {
        let dir = try session()
        let url = dir.appendingPathComponent("manifest.jsonl")
        let end = MeetingManifestEvent.sessionEnd(endedAt: "x", durationSeconds: 5)
        let file = try FileHandle(forWritingTo: url)
        try file.seekToEnd()
        try file.write(contentsOf: Data([0xFF, 0xFE, 0x0A]) + Data(count: 3 << 20) + Data([0x0A]))
        try file.close()
        try MeetingStore.appendManifestEvent(end, in: dir)
        XCTAssertEqual(MeetingStore.readManifest(in: dir).count, 2)
        XCTAssertEqual(MeetingStore.readManifest(in: dir).last, end)
    }

    // MARK: B3

    func testContinuingAMeetingLooksOnlyAtChunksThatMayBeOpen() throws {
        let dir = try session()
        let mic = dir.appendingPathComponent("mic", isDirectory: true)
        for i in 0..<20 {
            let name = String(format: "%06d.wav", i), url = mic.appendingPathComponent(name)
            try write(tone(160), to: url)
            // One the manifest never heard of, though it is far from the end.
            guard i != 3 else { continue }
            try MeetingStore.appendManifestEvent(.chunkClosed(MeetingChunkRecord(
                channel: .mic, index: i, filename: name, startSampleIndex: Int64(i * 160), frameCount: 160,
                sampleRate: 16_000, anchors: [])), in: dir)
        }
        let broken = [1, 3, 19].map { mic.appendingPathComponent(String(format: "%06d.wav", $0)) }
        for url in broken { try breakHeader(url) }

        let info = try MeetingStore.inspectSessionForResume(in: dir)
        XCTAssertEqual(info.micExistingFrames, 3_200)
        XCTAssertEqual(info.micNextChunkIndex, 20)
        XCTAssertEqual(try broken.map(isHeaderBroken), [true, false, false])
    }

    func testARunawayFolderIsNotContinuedUntilItIsHealed() throws {
        let dir = try runawaySession()
        XCTAssertThrowsError(try MeetingStore.inspectSessionForResume(in: dir)) {
            XCTAssertEqual($0 as? MeetingStore.ResumeFailure, .runawayChunks)
        }
        XCTAssertThrowsError(try recorder().resume(sessionDirectory: dir))
        XCTAssertFalse(MeetingStore.isSessionLocked(dir))
        XCTAssertEqual(MeetingStore.prepareForResume(in: dir), [])
        XCTAssertEqual(try MeetingStore.inspectSessionForResume(in: dir).micNextChunkIndex, 5_001)
    }

    func testFilesAreCountedNoFurtherThanTheLimit() throws {
        let dir = try session()
        try addEmptyChunks(30, from: 0, in: dir)
        let some = try XCTUnwrap(MeetingStore.channelFiles(in: dir.appendingPathComponent("mic"), limit: 10))
        XCTAssertFalse(some.isComplete)
        XCTAssertLessThanOrEqual(some.names.count, 10)
        let all = try XCTUnwrap(MeetingStore.channelFiles(in: dir.appendingPathComponent("mic"), limit: 100))
        XCTAssertTrue(all.isComplete)
        XCTAssertEqual(all.names, all.names.sorted())
        XCTAssertEqual(MeetingStore.channelFiles(in: dir.appendingPathComponent("none"))?.names, [])
    }

    func testAMeetingOfImpossibleLengthIsNotFilledWithSilence() throws {
        let dir = try session()
        try MeetingStore.saveTranscript(document(dir, seconds: 1e12), in: dir)
        XCTAssertThrowsError(try MeetingStore.inspectSessionForResume(in: dir)) {
            XCTAssertEqual($0 as? MeetingStore.ResumeFailure, .tooLong)
        }
    }

    // MARK: B4

    func testAFolderIsMeasuredNoFurtherThanTheLimit() throws {
        let dir = root.appendingPathComponent("s", isDirectory: true)
        try fm.createDirectory(at: dir.appendingPathComponent("mic"), withIntermediateDirectories: true)
        for i in 0..<20 { try Data(count: 100).write(to: dir.appendingPathComponent("mic/\(i).wav")) }
        try Data(count: 7).write(to: dir.appendingPathComponent("notes.md"))
        XCTAssertEqual(MeetingRetentionManager.measureSessionBytes(in: dir).audioBytes, 2_000)
        XCTAssertEqual(MeetingRetentionManager.measureSessionBytes(in: dir).textBytes, 7)
        let some = MeetingRetentionManager.measureSessionBytes(in: dir, maxFilesPerFolder: 5)
        XCTAssertEqual(some.audioBytes, 500)
        XCTAssertEqual(some.textBytes, 7, "one folder that is too full does not hide the others")
    }

    func testRetentionRunsOnceForManySlices() {
        typealias Schedule = MeetingRetentionManager.Schedule
        let runs = Runs()
        let first = expectation(description: "first"), last = expectation(description: "last")
        let schedule = Schedule(interval: 0.6) { request in
            XCTAssertFalse(Thread.isMainThread)
            if runs.add(request) == 1 { first.fulfill() } else { last.fulfill() }
        }
        func ask(_ id: Int) { schedule.request(.init(budgetBytes: 1, maxAudioAgeDays: nil, root: root, activeSessionId: "\(id)")) }
        ask(0)
        wait(for: [first], timeout: 5)
        for id in 1...50 { ask(id) }
        XCTAssertEqual(runs.all.count, 1)
        wait(for: [last], timeout: 5)
        Thread.sleep(forTimeInterval: 0.8)
        XCTAssertEqual(runs.all.map(\.activeSessionId), ["0", "50"])
    }

    private final class Runs: @unchecked Sendable {
        private let lock = NSLock()
        private var requests: [MeetingRetentionManager.Schedule.Request] = []
        var all: [MeetingRetentionManager.Schedule.Request] { lock.withLock { requests } }
        func add(_ request: MeetingRetentionManager.Schedule.Request) -> Int {
            lock.withLock {
                requests.append(request)
                return requests.count
            }
        }
    }

    // MARK: B5

    func testContinuingAnArchivedMeetingKeepsItsAudio() throws {
        let dir = try archivedSingleMic(tone(48_000))
        let earlier = try MeetingStorageTier.decodeAudioFileTo16kMono(at: dir.appendingPathComponent("audio.m4a"))
        XCTAssertGreaterThanOrEqual(earlier.count, 48_000)

        let recorder = recorder()
        let resumed = try recorder.resume(sessionDirectory: dir, captureModeOverride: .singleMic)
        XCTAssertEqual(resumed.baseSeconds, Double(earlier.count) / 16_000, accuracy: 0.001)
        recorder.padChannelGap(channel: .mic, gapSeconds: 1)
        recorder.waitUntilWrittenForTesting()
        _ = recorder.stop()

        XCTAssertFalse(fm.fileExists(atPath: dir.appendingPathComponent("audio.m4a").path), "it is without the new part")
        let all = try XCTUnwrap(MeetingAudioTrack(wavFilesIn: dir.appendingPathComponent("mic"))).readAll()
        XCTAssertEqual(all.count, earlier.count + 16_000)
        for i in earlier.indices { XCTAssertEqual(all[i], earlier[i], accuracy: 0.0001) }
        XCTAssertEqual(all[earlier.count...].max(), 0)
    }

    func testAnArchiveThatCannotBeReadIsKeptAndTheMeetingNotContinued() throws {
        let dir = try archivedSingleMic(tone(16_000 * 20))
        let archive = dir.appendingPathComponent("audio.m4a")
        for damaged in [Data(repeating: 7, count: 5_000), try Data(contentsOf: archive).prefix(20_000)] {
            try damaged.write(to: archive)
            XCTAssertThrowsError(try recorder().resume(sessionDirectory: dir)) {
                XCTAssertEqual($0 as? MeetingStore.ResumeFailure, .earlierAudioUnreadable)
            }
            XCTAssertEqual(try Data(contentsOf: archive), damaged)
            XCTAssertEqual(try fm.contentsOfDirectory(atPath: dir.appendingPathComponent("mic").path), [])
            XCTAssertFalse(MeetingStore.isSessionLocked(dir))
        }
    }

    func testAnArchiveStaysWhenTheMicrophoneDoesNotOpenOrTheDiskIsFull() throws {
        let dir = try archivedSingleMic(tone(48_000))
        let archive = dir.appendingPathComponent("audio.m4a"), before = try Data(contentsOf: archive)
        let deaf = recorder()
        deaf.openMicForTesting = { _ in throw Recorder.RecorderError.noInputDevice }
        XCTAssertThrowsError(try deaf.resume(sessionDirectory: dir))
        XCTAssertThrowsError(try recorder { _ in MeetingRecorder.minFreeDiskBytes }.resume(sessionDirectory: dir)) {
            XCTAssertEqual($0 as? MeetingStore.ResumeFailure, .noRoom)
        }
        XCTAssertEqual(try Data(contentsOf: archive), before)
        XCTAssertEqual(wavs(dir), [])
        XCTAssertFalse(MeetingStore.isSessionLocked(dir))
    }

    func testBothChannelsOfACallAreUnpacked() throws {
        let dir = try session(.dualChannel)
        for (name, hz) in [("mic.m4a", 300.0), ("sys.m4a", 900), ("audio.m4a", 600)] {
            XCTAssertTrue(MeetingStorageTier.writeCompactAAC(samples16k: tone(32_000, hz: hz), to: dir.appendingPathComponent(name)))
        }
        // Names the manifest has given out are not used again.
        try MeetingStore.appendManifestEvent(.chunkClosed(MeetingChunkRecord(
            channel: .mic, index: 4, filename: "000004.wav", startSampleIndex: 0, frameCount: 32_000,
            sampleRate: 16_000, anchors: [])), in: dir)
        XCTAssertEqual(try MeetingStore.unpackArchivedAudio(in: dir, availableDiskBytes: plenty).count, 2)
        XCTAssertEqual(wavs(dir), ["000005.wav"])
        XCTAssertEqual(wavs(dir, "sys"), ["000000.wav"])
        for (sub, name) in [("mic", "mic.m4a"), ("sys", "sys.m4a")] {
            let archived = try MeetingStorageTier.decodeAudioFileTo16kMono(at: dir.appendingPathComponent(name))
            let unpacked = try XCTUnwrap(MeetingAudioTrack(wavFilesIn: dir.appendingPathComponent(sub))).readAll()
            XCTAssertEqual(unpacked.count, archived.count)
            for i in stride(from: 0, to: archived.count, by: 97) { XCTAssertEqual(unpacked[i], archived[i], accuracy: 0.0001) }
        }
        XCTAssertEqual(try MeetingStore.unpackArchivedAudio(in: dir, availableDiskBytes: plenty), [], "it has its chunks now")
    }

    func testAMixIsNotTakenForTheMicrophone() throws {
        let dir = try session(.dualChannel)
        try write(tone(32_000), to: dir.appendingPathComponent("sys/000000.wav"))
        XCTAssertTrue(MeetingStorageTier.writeCompactAAC(samples16k: tone(32_000), to: dir.appendingPathComponent("audio.m4a")))
        XCTAssertEqual(try MeetingStore.unpackArchivedAudio(in: dir, availableDiskBytes: plenty), [])
        XCTAssertEqual(wavs(dir), [])
    }

    func testPreparationIsTakenBackOnlyWhenTheMeetingWasNotContinued() throws {
        let dir = try archivedSingleMic(tone(48_000))
        let prepared = try MeetingStore.unpackArchivedAudio(in: dir, availableDiskBytes: plenty)
        XCTAssertEqual(prepared.count, 1)
        let recorder = recorder()
        _ = try recorder.resume(sessionDirectory: dir, captureModeOverride: .singleMic)
        MeetingStore.discardUnusedPreparation(prepared, in: dir)
        XCTAssertEqual(wavs(dir), ["000000.wav"], "in use")
        _ = recorder.stop()
        MeetingStore.discardUnusedPreparation(prepared, in: dir)
        XCTAssertEqual(wavs(dir), ["000000.wav"], "the only copy")

        let other = try archivedSingleMic(tone(48_000))
        MeetingStore.discardUnusedPreparation(try MeetingStore.unpackArchivedAudio(in: other, availableDiskBytes: plenty), in: other)
        XCTAssertEqual(wavs(other), [])
        XCTAssertTrue(fm.fileExists(atPath: other.appendingPathComponent("audio.m4a").path))
    }

    // MARK: B6

    func testFilesThatAreTooLongAreNotRead() throws {
        let url = root.appendingPathComponent("f")
        try Data("héllo".utf8).write(to: url)
        XCTAssertEqual(MeetingStore.readBoundedString(at: url, maxBytes: 6), "héllo")
        XCTAssertNil(MeetingStore.readBoundedData(at: url, maxBytes: 5))
        XCTAssertNil(MeetingStore.readBoundedData(at: root, maxBytes: 100))
        XCTAssertNil(MeetingStore.readBoundedData(at: root.appendingPathComponent("none"), maxBytes: 100))
        XCTAssertEqual(mkfifo(root.appendingPathComponent("pipe").path, 0o600), 0)
        XCTAssertNil(MeetingStore.readBoundedData(at: root.appendingPathComponent("pipe"), maxBytes: 100))

        let dir = try session()
        typealias Limit = MeetingStore.ReadLimit
        for (name, limit) in [
            ("summary.json", Limit.summary), ("transcript.json", Limit.transcript), ("embeddings.json", Limit.embeddings),
            ("notes.md", Limit.notes), ("live.jsonl", Limit.live), ("title.txt", Limit.title),
        ] {
            try makeHuge(name, in: dir, bytes: limit + 1)
            XCTAssertTrue(MeetingStore.isOversized(dir.appendingPathComponent(name), maxBytes: limit), name)
        }
        XCTAssertNil(MeetingStore.loadSummary(in: dir))
        XCTAssertNil(MeetingStore.loadTranscript(in: dir))
        XCTAssertEqual(MeetingStore.loadSpeakerEmbeddings(in: dir), [:])
        XCTAssertEqual(MeetingStore.loadNotes(in: dir), "")
        XCTAssertEqual(MeetingStore.readLiveSegments(in: dir), [])
        XCTAssertNil(MeetingStore.loadTitleOverride(in: dir))
        XCTAssertEqual(MeetingStore.listSessions(root: root, activeSessionId: "none").map(\.id), [dir.lastPathComponent])
    }

    func testAFileTooLongToBeReadIsNotTakenForMissing() throws {
        let dir = try session()
        try makeHuge("transcript.json", in: dir, bytes: MeetingStore.ReadLimit.transcript + 1)
        XCTAssertEqual(MeetingStore.recoverInterruptedSessions(root: root), [], "a new transcript would replace it")
        var silent = document(dir)
        silent.segments = []
        XCTAssertTrue(MeetingStore.isEmptySession(silent, in: dir))
        try makeHuge("notes.md", in: dir, bytes: MeetingStore.ReadLimit.notes + 1)
        XCTAssertFalse(MeetingStore.isEmptySession(silent, in: dir), "an empty one is deleted")
    }

    // MARK: B7

    func testTheAmbientSweepLooksForAudioOnlyInAmbientSessions() throws {
        let raw = try session(), meeting = try session(), old = try session(), ambient = try session()
        for dir in [raw, meeting, old, ambient] {
            try write(tone(32_000), to: dir.appendingPathComponent("mic/000000.wav"))
            fm.createFile(atPath: dir.appendingPathComponent("recording.lock").path, contents: nil, attributes: [.posixPermissions: 0o600])
        }
        try MeetingStore.saveTranscript(document(meeting), in: meeting)
        try MeetingStore.saveTranscript(document(old), in: old)
        try fm.removeItem(at: old.appendingPathComponent("summary.json"))
        try MeetingStore.saveTranscript(document(ambient, isAmbient: true), in: ambient)

        var looked: [String] = []
        let swept = AmbientEpisodeArchiver.sweep(root: root, wavFiles: {
            looked.append($0.deletingLastPathComponent().lastPathComponent)
            return AmbientEpisodeArchiver.wavFiles(in: $0)
        }, onRecovered: nil)
        XCTAssertEqual(swept, 1)
        XCTAssertEqual(looked, [ambient.lastPathComponent])
        XCTAssertTrue(fm.fileExists(atPath: ambient.appendingPathComponent("audio.m4a").path))
        for dir in [raw, meeting, old] { XCTAssertEqual(wavs(dir), ["000000.wav"]) }
    }
}

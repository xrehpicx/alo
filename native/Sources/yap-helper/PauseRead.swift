import FluidAudio
import Foundation

/// How a model reads a take while its speaker pauses, so that key-up finds the words there.
enum PauseReading: Equatable {
    /// Again and again while it is quiet, so that key-up finds a read at most 100 ms old. For
    /// models that take a few milliseconds, or that have always been run this way.
    case whileQuiet
    /// Once, when it has been quiet for as long as the tail after key-up waits for. A read by
    /// Parakeet v2, v3 or Ultra takes about as long as the time between two of the above, so
    /// those would keep the Neural Engine busy for the whole of a pause. What comes after the
    /// read is not heard by the model, and has to be silent (`PauseRead.isSilent`).
    case oncePerPause
}

extension ModelID {
    /// `nil` for a model that reads a take only when it is over.
    var pauseReading: PauseReading? {
        switch self {
        case .unifiedStreaming, .fluidPro, .fluidMini: return .whileQuiet
        case .v2, .v3, .ultra: return .oncePerPause
        case .unified, .canary, .lfm3, .tinyasr: return nil
        }
    }
}

extension AsrModels {
    /// These models without the encoder windows that Core ML runs on the CPU.
    ///
    /// FluidAudio finds the windows of an encoder by itself (its functions named `enc_<milliseconds>ms`)
    /// and runs each take on the shortest that holds it, 15 s being the longest. One of 64 encoder
    /// frames, which is 5.04 s, took 264 ms on an M1 Max instead of 31.
    func withoutSlowWindows() -> AsrModels {
        let usable = encoderLadder.filter { Self.isFastWindow(melFrames: $0.melFrames) }
        guard usable.count < encoderLadder.count else { return self }
        return AsrModels(
            encoder: encoder, preprocessor: preprocessor, decoder: decoder, joint: joint, ctcHead: ctcHead,
            encoderLadder: usable, configuration: configuration, vocabulary: vocabulary, version: version)
    }

    static func isFastWindow(melFrames: Int) -> Bool {
        // Three convolutions, each of which halves the length.
        (0..<3).reduce(melFrames) { frames, _ in (frames - 1) / 2 + 1 } != 64
    }
}

/// `YapSpeculativePauseRead` in `ios/YapCore` has the same rules for the iPhone.
enum PauseRead {
    /// Nothing is read before this much has been said.
    static let minimumSpeech: TimeInterval = 0.35
    /// After a read, sound is anything this many times louder than the pause that was read…
    static let soundMargin: Float = 2
    /// …and louder than this (about -56 dBFS), which is well below `Recorder.acceptanceThreshold`.
    static let minimumSoundLevel: Float = 0.0015
    /// How long key-up waits for a read that is under way. The other way is to read all of the
    /// take from the beginning, which takes longer than what is left of this one.
    static let joinTimeout: TimeInterval = 0.6

    private static let frameSeconds = 0.02

    /// Whether nothing was said after `readThrough`, in a take that has been quiet since `quietFrom`.
    /// Goes by the pause itself: its part up to `readThrough` was heard by the model, and the rest may
    /// not be louder. Anything there is no telling about is not silent.
    static func isSilent(
        _ segments: [(samples: [Float], sampleRate: Double)], endSeconds: Double,
        quietFrom: Double, readThrough: Double
    ) -> Bool {
        guard let rate = segments.last?.sampleRate, SafeSampleIndex.isUsable(sampleRate: rate),
              quietFrom >= 0, quietFrom < readThrough, readThrough <= endSeconds else { return false }
        let frame = AudioNumber.frames(rate * frameSeconds)
        guard frame > 0 else { return false }
        var missing = AudioNumber.frames((endSeconds - quietFrom) * rate)
        var pieces: [ArraySlice<Float>] = []
        for segment in segments.reversed() where missing > 0 {
            // The microphone changed in the middle of the pause: its levels cannot be compared.
            guard segment.sampleRate == rate else { return false }
            pieces.append(segment.samples.suffix(missing))
            missing -= min(missing, segment.samples.count)
        }
        guard missing == 0 else { return false }
        let pause = pieces.reversed().flatMap { $0 }

        // The last few milliseconds say nothing about how loud they are.
        let levels = stride(from: 0, to: pause.count - frame / 4, by: frame).map { start -> Float in
            let end = min(pause.count, start + frame)
            let energy = pause[start..<end].reduce(Float(0)) { $0 + $1 * $1 }
            return (energy / Float(end - start)).squareRoot()
        }
        let heard = Int((readThrough - quietFrom) / frameSeconds)
        guard heard >= 3, heard < levels.count else { return false }
        // Near its quietest: the end of the word before may still be ringing in the rest.
        let room = levels[..<heard].sorted()[1]
        let limit = max(minimumSoundLevel, room * soundMargin)
        return levels[heard...].allSatisfy { $0 <= limit }
    }

    /// Runs `read` for as long as `isQuiet` holds, and calls it off when it does not: its words
    /// would miss what is being said. `nil` then, and when it failed.
    static func whileQuiet<Value: Sendable>(
        _ isQuiet: @escaping @Sendable () -> Bool, read: @escaping @Sendable () async throws -> Value
    ) async -> Value? {
        let reading = Task(priority: .userInitiated) { try await read() }
        let watch = Task(priority: .userInitiated) {
            while !Task.isCancelled {
                guard isQuiet() else { return reading.cancel() }
                try? await Task.sleep(nanoseconds: 5_000_000)
            }
        }
        let value = await withTaskCancellationHandler {
            try? await reading.value
        } onCancel: {
            reading.cancel()
        }
        watch.cancel()
        return isQuiet() ? value : nil
    }
}

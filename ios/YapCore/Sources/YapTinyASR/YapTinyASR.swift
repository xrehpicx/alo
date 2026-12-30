import CTinyASR
import Foundation
import YapCore
import zlib

// MARK: - Catalog (37 packs, 75 languages & script variants)

/// One quantized INT4 TinyASR language pack hosted on `TelegramMessenger/TinyASR` (Apache 2.0).
public struct YapTinyASRPack: Equatable, Hashable, Sendable {
    /// Uncompressed `.tzf` filename (remote download is `<file>.gz`).
    public let file: String
    /// Human-readable pack description.
    public let name: String
    /// Language codes accepted by `tinyasr_file_new` for this pack (in pack order).
    public let languages: [String]
    /// Approximate gzipped download size in MB.
    public let downloadMB: Double

    public init(file: String, name: String, languages: [String], downloadMB: Double) {
        self.file = file
        self.name = name
        self.languages = languages
        self.downloadMB = downloadMB
    }
}

public struct YapTinyASRLanguageOption: Equatable, Hashable, Identifiable, Sendable {
    public let code: String
    public let displayName: String
    public let packFile: String
    public var id: String { code }

    public init(code: String, displayName: String, packFile: String) {
        self.code = code
        self.displayName = displayName
        self.packFile = packFile
    }
}

public enum YapTinyASRCatalog {
    public static let baseURL = URL(string: "https://huggingface.co/TelegramMessenger/TinyASR/resolve/main/models/")!
    public static let vadFile = "silero_vad.onnx"
    public static let lidFile = "tinylid.bin"
    public static let automatic = "auto"

    public static let packs: [YapTinyASRPack] = [
        YapTinyASRPack(file: "en-ru-uk.tzf", name: "English, Russian, Ukrainian", languages: ["en", "ru", "uk"], downloadMB: 33.4),
        YapTinyASRPack(file: "hi-mr-ur.tzf", name: "Hindi, Marathi, Urdu", languages: ["hi", "hi-Deva", "mr", "mr-Deva", "ur"], downloadMB: 31.8),
        YapTinyASRPack(file: "en-es-it-pt.tzf", name: "Spanish, Italian, Portuguese", languages: ["es", "it", "pt"], downloadMB: 32.2),
        YapTinyASRPack(file: "fr-de.tzf", name: "French, German", languages: ["fr", "de"], downloadMB: 32.3),
        YapTinyASRPack(file: "zh.tzf", name: "Chinese (Simplified, Traditional)", languages: ["zh-Hans", "zh-Hant"], downloadMB: 37.2),
        YapTinyASRPack(file: "ja.tzf", name: "Japanese (Standard, Hiragana, Katakana)", languages: ["ja", "ja-Hira", "ja-Kana"], downloadMB: 37.0),
        YapTinyASRPack(file: "ko.tzf", name: "Korean", languages: ["ko"], downloadMB: 36.0),
        YapTinyASRPack(file: "ar.tzf", name: "Arabic (standard + 11 dialects)", languages: ["ar", "ar-EG", "ar-Levantine", "ar-Gulf", "ar-IQ", "ar-MA", "ar-DZ", "ar-TN", "ar-LY", "ar-SD", "ar-YE", "ar-MR"], downloadMB: 31.3),
        YapTinyASRPack(file: "bn.tzf", name: "Bengali", languages: ["bn"], downloadMB: 34.2),
        YapTinyASRPack(file: "ta-te-kn-ml.tzf", name: "Tamil, Telugu, Kannada, Malayalam", languages: ["ta", "te", "kn", "ml"], downloadMB: 37.0),
        YapTinyASRPack(file: "gu-bn-pa-si-or-as.tzf", name: "Gujarati, Punjabi, Sinhala, Odia, Assamese", languages: ["gu", "pa", "si", "or", "as"], downloadMB: 36.5),
        YapTinyASRPack(file: "yue.tzf", name: "Cantonese", languages: ["yue"], downloadMB: 37.9),
        YapTinyASRPack(file: "vi.tzf", name: "Vietnamese", languages: ["vi"], downloadMB: 35.1),
        YapTinyASRPack(file: "th-lo.tzf", name: "Thai, Lao", languages: ["th", "lo"], downloadMB: 35.1),
        YapTinyASRPack(file: "id-ms.tzf", name: "Indonesian, Malay", languages: ["id", "ms"], downloadMB: 31.3),
        YapTinyASRPack(file: "tr-az.tzf", name: "Turkish, Azerbaijani", languages: ["tr", "az"], downloadMB: 31.3),
        YapTinyASRPack(file: "fa.tzf", name: "Persian", languages: ["fa"], downloadMB: 35.8),
        YapTinyASRPack(file: "he.tzf", name: "Hebrew", languages: ["he"], downloadMB: 36.1),
        YapTinyASRPack(file: "pl-cs-sk.tzf", name: "Polish, Czech, Slovak", languages: ["pl", "cs", "sk"], downloadMB: 31.8),
        YapTinyASRPack(file: "nl-sv-no-da-is-af.tzf", name: "Dutch, Swedish, Norwegian, Danish, Icelandic, Afrikaans", languages: ["nl", "sv", "no-Bokmål", "no-Nynorsk", "da", "is", "af"], downloadMB: 36.5),
        YapTinyASRPack(file: "bg-sr-hr-bs-sl-mk.tzf", name: "Bulgarian, Serbian, Croatian, Bosnian, Slovenian, Macedonian", languages: ["bg", "sr", "sr_latn", "hr", "bs", "sl", "mk"], downloadMB: 35.8),
        YapTinyASRPack(file: "hu-fi-et.tzf", name: "Hungarian, Finnish, Estonian", languages: ["hu", "fi", "et"], downloadMB: 36.2),
        YapTinyASRPack(file: "ro-sq.tzf", name: "Romanian, Albanian", languages: ["ro", "sq"], downloadMB: 35.1),
        YapTinyASRPack(file: "el.tzf", name: "Greek", languages: ["el"], downloadMB: 34.2),
        YapTinyASRPack(file: "lt-lv.tzf", name: "Lithuanian, Latvian", languages: ["lt", "lv"], downloadMB: 35.1),
        YapTinyASRPack(file: "be.tzf", name: "Belarusian", languages: ["be"], downloadMB: 35.1),
        YapTinyASRPack(file: "ka-hy.tzf", name: "Georgian, Armenian", languages: ["ka", "hy"], downloadMB: 35.1),
        YapTinyASRPack(file: "kk-ky.tzf", name: "Kazakh, Kyrgyz", languages: ["kk", "ky"], downloadMB: 36.0),
        YapTinyASRPack(file: "uz.tzf", name: "Uzbek", languages: ["uz-Latn", "uz-Latin-Russian", "uz-Cyrl"], downloadMB: 34.2),
        YapTinyASRPack(file: "ku.tzf", name: "Kurdish (Kurmanji, Sorani)", languages: ["ku-Kurmanji", "ku-Sorani"], downloadMB: 35.1),
        YapTinyASRPack(file: "tt-ba.tzf", name: "Tatar, Bashkir", languages: ["tt", "ba"], downloadMB: 36.0),
        YapTinyASRPack(file: "mn.tzf", name: "Mongolian", languages: ["mn"], downloadMB: 35.0),
        YapTinyASRPack(file: "tg.tzf", name: "Tajik", languages: ["tg"], downloadMB: 35.0),
        YapTinyASRPack(file: "tk.tzf", name: "Turkmen", languages: ["tk"], downloadMB: 35.0),
        YapTinyASRPack(file: "my.tzf", name: "Burmese", languages: ["my"], downloadMB: 34.2),
        YapTinyASRPack(file: "en-km.tzf", name: "Khmer", languages: ["km"], downloadMB: 30.1),
        YapTinyASRPack(file: "am.tzf", name: "Amharic", languages: ["am"], downloadMB: 35.0),
    ]

    private static let aliases: [String: String] = [
        "zh": "zh-Hans",
        "zh-cn": "zh-Hans",
        "zh-sg": "zh-Hans",
        "zh-tw": "zh-Hant",
        "zh-hk": "zh-Hant",
        "no": "no-Bokmål",
        "nb": "no-Bokmål",
        "nn": "no-Nynorsk",
        "uz": "uz-Latn",
        "ku": "ku-Kurmanji",
        "sr-latn": "sr_latn",
        "sr-cyrl": "sr",
    ]

    /// Resolves any user-supplied language code (case-insensitive) to its pack and canonical TinyASR code.
    public static func resolve(_ rawCode: String) -> (pack: YapTinyASRPack, code: String)? {
        let trimmed = rawCode.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let lowered = trimmed.lowercased()
        let target = (aliases[lowered] ?? trimmed).lowercased()

        for pack in packs {
            if let exact = pack.languages.first(where: { $0.lowercased() == target }) {
                return (pack, exact)
            }
        }
        if let base = target.split(whereSeparator: { $0 == "-" || $0 == "_" }).first.map(String.init), base != target {
            let mapped = (aliases[base] ?? base).lowercased()
            for pack in packs {
                if let exact = pack.languages.first(where: { $0.lowercased() == mapped }) {
                    return (pack, exact)
                }
            }
        }
        return nil
    }

    public static func pack(forFile file: String) -> YapTinyASRPack? {
        packs.first { $0.file == file }
    }

    public static func isSupported(_ rawCode: String) -> Bool {
        let lowered = rawCode.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return lowered == automatic || resolve(lowered) != nil
    }

    /// Human-friendly language list for Settings → Speech Models → TinyASR.
    public static let pickerOptions: [YapTinyASRLanguageOption] = {
        let featured: [(String, String)] = [
            ("en", "English"),
            ("hi", "Hindi (Hinglish-friendly)"),
            ("hi-Deva", "Hindi (Pure Devanagari)"),
            ("mr", "Marathi"),
            ("ur", "Urdu"),
            ("bn", "Bengali"),
            ("ta", "Tamil"),
            ("te", "Telugu"),
            ("kn", "Kannada"),
            ("ml", "Malayalam"),
            ("gu", "Gujarati"),
            ("pa", "Punjabi"),
            ("ja", "Japanese"),
            ("ko", "Korean"),
            ("zh-Hans", "Chinese (Simplified)"),
            ("zh-Hant", "Chinese (Traditional)"),
            ("yue", "Cantonese"),
            ("ar", "Arabic"),
            ("fa", "Persian"),
            ("he", "Hebrew"),
            ("ru", "Russian"),
            ("uk", "Ukrainian"),
            ("es", "Spanish"),
            ("fr", "French"),
            ("de", "German"),
            ("it", "Italian"),
            ("pt", "Portuguese"),
            ("tr", "Turkish"),
            ("vi", "Vietnamese"),
            ("id", "Indonesian"),
            ("ms", "Malay"),
            ("th", "Thai"),
            ("nl", "Dutch"),
            ("sv", "Swedish"),
            ("pl", "Polish"),
            ("cs", "Czech"),
            ("el", "Greek"),
            ("ro", "Romanian"),
            ("hu", "Hungarian"),
            ("fi", "Finnish"),
            ("da", "Danish"),
            ("no-Bokmål", "Norwegian (Bokmål)"),
        ]
        var seen = Set<String>()
        var result: [YapTinyASRLanguageOption] = []
        let locale = Locale(identifier: "en_US")
        for (code, label) in featured {
            guard seen.insert(code).inserted, let resolved = resolve(code) else { continue }
            result.append(YapTinyASRLanguageOption(code: resolved.code, displayName: label, packFile: resolved.pack.file))
        }
        for pack in packs {
            for code in pack.languages {
                guard seen.insert(code).inserted else { continue }
                if code.hasPrefix("ar-") || code.hasPrefix("ja-") || code == "mr-Deva" || code == "uz-Latin-Russian" {
                    continue
                }
                let base = code.split(whereSeparator: { $0 == "-" || $0 == "_" }).first.map(String.init) ?? code
                let pretty = locale.localizedString(forLanguageCode: base) ?? code
                let label = code == base ? pretty : "\(pretty) (\(code))"
                result.append(YapTinyASRLanguageOption(code: code, displayName: label, packFile: pack.file))
            }
        }
        return result
    }()

    public static func displayName(for rawCode: String) -> String {
        let trimmed = rawCode.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed.lowercased() == automatic {
            return "Auto-detect (downloaded packs)"
        }
        if let option = pickerOptions.first(where: { $0.code.lowercased() == trimmed.lowercased() }) {
            return option.displayName
        }
        if let resolved = resolve(trimmed) {
            let locale = Locale(identifier: "en_US")
            let base = resolved.code.split(whereSeparator: { $0 == "-" || $0 == "_" }).first.map(String.init) ?? resolved.code
            return locale.localizedString(forLanguageCode: base) ?? resolved.code
        }
        return trimmed
    }

    public static func shortDisplayName(for rawCode: String) -> String {
        let trimmed = rawCode.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed.lowercased() == automatic {
            return "Auto"
        }
        if let option = pickerOptions.first(where: { $0.code.lowercased() == trimmed.lowercased() }) {
            return option.displayName.components(separatedBy: " (").first ?? option.displayName
        }
        return displayName(for: trimmed)
    }
}

// MARK: - Errors

public enum YapTinyASRError: LocalizedError, Equatable, Sendable {
    case incompatibleVersion(UInt32)
    case unsupportedLanguage(String)
    case privacyLocked
    case packNotDownloaded(String)
    case downloadFailed(String)
    case decompressionFailed(String)
    case loadFailed(String)
    case recognitionFailed(String)

    public var errorDescription: String? {
        switch self {
        case .incompatibleVersion(let version):
            return "TinyASR ABI version \(version) is unsupported (expected 10)"
        case .unsupportedLanguage(let code):
            return "TinyASR does not support language \"\(code)\""
        case .privacyLocked:
            return "Turn off Privacy Lock to download a TinyASR language pack."
        case .packNotDownloaded(let name):
            return "TinyASR pack \(name) is not downloaded yet."
        case .downloadFailed(let detail):
            return "TinyASR download failed: \(detail)"
        case .decompressionFailed(let detail):
            return "TinyASR unpack failed: \(detail)"
        case .loadFailed(let detail):
            return "TinyASR failed to load model: \(detail)"
        case .recognitionFailed(let detail):
            return "TinyASR recognition failed: \(detail)"
        }
    }
}

// MARK: - Word JSON Formatting & Padding

public enum YapTinyASRWordFormatter {
    private struct Word: Decodable {
        let text: String
        let start: Double?
        let end: Double?
        let join: Bool?
    }

    /// Joins TinyASR word chunks while honoring `join: true` (CJK characters, Khmer syllables,
    /// and punctuation/paragraph breaks that attach without a preceding space).
    public static func assemble(chunks: [String]) -> String {
        var out = ""
        let decoder = JSONDecoder()
        for chunk in chunks {
            guard let data = chunk.data(using: .utf8),
                  let words = try? decoder.decode([Word].self, from: data)
            else { continue }
            for word in words {
                if word.text.isEmpty { continue }
                let shouldJoin = word.join ?? false
                if !out.isEmpty && !shouldJoin && !out.hasSuffix("\n") {
                    out.append(" ")
                }
                out.append(word.text)
            }
        }
        return out.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Pads mono 16 kHz audio with 0.5 s of leading and trailing silence so Silero VAD
    /// never silently drops unpadded short takes or clipped speech onsets.
    public static func paddedSamples(_ samples: [Float], padCount: Int = 8_000) -> [Float] {
        guard !samples.isEmpty else { return [] }
        var padded = [Float](repeating: 0, count: padCount + samples.count + padCount)
        padded.replaceSubrange(padCount..<(padCount + samples.count), with: samples)
        return padded
    }
}

// MARK: - Streaming Gzip Decompression (zlib)

public enum YapTinyASRGzip {
    /// Streams a `.gz` file into `destination` using Apple SDK's built-in `zlib`, keeping peak RAM under 128 KB.
    public static func decompress(from source: URL, to destination: URL) throws {
        guard let gz = source.path.withCString({ gzopen($0, "rb") }) else {
            throw YapTinyASRError.decompressionFailed("could not open gzip stream")
        }
        defer { gzclose(gz) }

        let fm = FileManager.default
        if fm.fileExists(atPath: destination.path) {
            try fm.removeItem(at: destination)
        }
        guard fm.createFile(atPath: destination.path, contents: nil) else {
            throw YapTinyASRError.decompressionFailed("could not create output file")
        }
        let outHandle = try FileHandle(forWritingTo: destination)
        defer { try? outHandle.close() }

        let chunkSize = 65_536
        var buffer = [UInt8](repeating: 0, count: chunkSize)
        var totalWritten = 0
        while true {
            let readCount: Int32 = buffer.withUnsafeMutableBytes { raw in
                guard let base = raw.baseAddress else { return -1 }
                return gzread(gz, base, UInt32(chunkSize))
            }
            if readCount > 0 {
                try outHandle.write(contentsOf: buffer[0..<Int(readCount)])
                totalWritten += Int(readCount)
            } else if readCount == 0 {
                var errNum: Int32 = 0
                let errPtr = gzerror(gz, &errNum)
                if errNum != Z_OK && errNum != Z_STREAM_END {
                    let message = errPtr.map { String(cString: $0) } ?? "zlib error \(errNum)"
                    throw YapTinyASRError.decompressionFailed(message)
                }
                break
            } else {
                var errNum: Int32 = 0
                let errPtr = gzerror(gz, &errNum)
                let message = errPtr.map { String(cString: $0) } ?? "zlib read error \(errNum)"
                throw YapTinyASRError.decompressionFailed(message)
            }
        }
        guard totalWritten > 0 else {
            throw YapTinyASRError.decompressionFailed("unpacked file was empty")
        }
    }
}

// MARK: - On-Device Engine Actor

/// App-only TinyASR engine backed by statically linked `CTinyASR.xcframework` (ABI v10).
/// Packs are stored exclusively in the app's private Application Support directory, never in App Group storage.
public actor YapTinyASREngine {
    public static let expectedABIVersion: UInt32 = 10

    public nonisolated static func libraryVersion() -> UInt32 {
        tinyasr_version()
    }

    /// 2 threads on iPhone (performance cores only); up to 4 on Apple Silicon Macs.
    public nonisolated static var optimalThreads: UInt32 {
        #if os(iOS)
        return 2
        #else
        return UInt32(min(4, max(1, ProcessInfo.processInfo.activeProcessorCount / 2)))
        #endif
    }

    public nonisolated static var defaultDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        return base
            .appendingPathComponent("yap", isDirectory: true)
            .appendingPathComponent("models", isDirectory: true)
            .appendingPathComponent("tinyasr", isDirectory: true)
    }

    public let directory: URL
    private var loadedPackFile: String?
    private var modelsHandle: OpaquePointer?
    private var lidHandle: OpaquePointer?

    public init(directory: URL = YapTinyASREngine.defaultDirectory) {
        self.directory = directory
    }

    deinit {
        if let modelsHandle { tinyasr_free(modelsHandle) }
        if let lidHandle { tinylid_free(lidHandle) }
    }

    // MARK: - Cache Inspection

    public nonisolated static func cachedPacks(in directory: URL = defaultDirectory) -> [YapTinyASRPack] {
        let fm = FileManager.default
        return YapTinyASRCatalog.packs.filter {
            fileIsNonEmpty(directory.appendingPathComponent($0.file).path, fm: fm)
        }
    }

    public nonisolated static func hasAnyCachedPack(in directory: URL = defaultDirectory) -> Bool {
        let fm = FileManager.default
        let vadPath = directory.appendingPathComponent(YapTinyASRCatalog.vadFile).path
        return fileIsNonEmpty(vadPath, fm: fm) && !cachedPacks(in: directory).isEmpty
    }

    public nonisolated static func isCached(language: String?, in directory: URL = defaultDirectory) -> Bool {
        let fm = FileManager.default
        let vadPath = directory.appendingPathComponent(YapTinyASRCatalog.vadFile).path
        guard fileIsNonEmpty(vadPath, fm: fm) else { return false }
        let code = (language ?? "en").trimmingCharacters(in: .whitespacesAndNewlines)
        if code.lowercased() == YapTinyASRCatalog.automatic {
            let lidPath = directory.appendingPathComponent(YapTinyASRCatalog.lidFile).path
            return fileIsNonEmpty(lidPath, fm: fm) && !cachedPacks(in: directory).isEmpty
        }
        guard let resolved = YapTinyASRCatalog.resolve(code) else { return false }
        return fileIsNonEmpty(directory.appendingPathComponent(resolved.pack.file).path, fm: fm)
    }

    public nonisolated static func installedBytes(in directory: URL = defaultDirectory) -> Int64 {
        let keys: [URLResourceKey] = [.isRegularFileKey, .totalFileAllocatedSizeKey, .fileAllocatedSizeKey]
        guard let enumerator = FileManager.default.enumerator(
            at: directory,
            includingPropertiesForKeys: keys,
            options: [],
            errorHandler: nil
        ) else { return 0 }
        var total: Int64 = 0
        for case let url as URL in enumerator {
            guard let values = try? url.resourceValues(forKeys: Set(keys)), values.isRegularFile == true else {
                continue
            }
            total += Int64(values.totalFileAllocatedSize ?? values.fileAllocatedSize ?? 0)
        }
        return total
    }

    private nonisolated static func fileIsNonEmpty(_ path: String, fm: FileManager) -> Bool {
        guard let attrs = try? fm.attributesOfItem(atPath: path),
              let size = attrs[.size] as? NSNumber
        else { return false }
        return size.int64Value > 0
    }

    // MARK: - Lifecycle

    public func unload() {
        if let modelsHandle {
            tinyasr_free(modelsHandle)
            self.modelsHandle = nil
            self.loadedPackFile = nil
        }
        if let lidHandle {
            tinylid_free(lidHandle)
            self.lidHandle = nil
        }
    }

    public func removeAllPacks() throws {
        unload()
        if FileManager.default.fileExists(atPath: directory.path) {
            try FileManager.default.removeItem(at: directory)
        }
    }

    // MARK: - Prepare & Transcribe

    public func prepare(
        language: String?,
        allowDownload: Bool = true,
        isPrivacyLocked: @Sendable () -> Bool = { true },
        progress: (@Sendable (Double, String) -> Void)? = nil
    ) async throws {
        let abi = tinyasr_version()
        guard abi == Self.expectedABIVersion else {
            throw YapTinyASRError.incompatibleVersion(abi)
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        let vadURL = directory.appendingPathComponent(YapTinyASRCatalog.vadFile)
        if !Self.fileIsNonEmpty(vadURL.path, fm: .default) {
            try ensureDownloadAllowed(allowDownload: allowDownload, isPrivacyLocked: isPrivacyLocked, packName: "Silero VAD")
            progress?(0.08, "Downloading voice activity model")
            try await Self.downloadAndUnpack(remoteFile: YapTinyASRCatalog.vadFile, to: vadURL)
        }

        let requested = (language ?? "en").trimmingCharacters(in: .whitespacesAndNewlines)
        if requested.lowercased() == YapTinyASRCatalog.automatic {
            let lidURL = directory.appendingPathComponent(YapTinyASRCatalog.lidFile)
            if !Self.fileIsNonEmpty(lidURL.path, fm: .default) {
                try ensureDownloadAllowed(allowDownload: allowDownload, isPrivacyLocked: isPrivacyLocked, packName: "Language ID")
                progress?(0.2, "Downloading language detector")
                try await Self.downloadAndUnpack(remoteFile: YapTinyASRCatalog.lidFile, to: lidURL)
            }
            try ensureLidLoaded(lidURL: lidURL, vadURL: vadURL)
            let initialPack = Self.cachedPacks(in: directory).first ?? YapTinyASRCatalog.packs[0]
            try await ensurePackLoaded(
                initialPack,
                vadURL: vadURL,
                allowDownload: allowDownload,
                isPrivacyLocked: isPrivacyLocked,
                progress: progress
            )
        } else {
            guard let resolved = YapTinyASRCatalog.resolve(requested) else {
                throw YapTinyASRError.unsupportedLanguage(requested)
            }
            try await ensurePackLoaded(
                resolved.pack,
                vadURL: vadURL,
                allowDownload: allowDownload,
                isPrivacyLocked: isPrivacyLocked,
                progress: progress
            )
        }
        progress?(1.0, "Ready")
    }

    public func transcribe(
        samples: [Float],
        language: String?,
        contextTerms: [String] = [],
        allowDownload: Bool = false,
        isPrivacyLocked: @Sendable () -> Bool = { true },
        progress: (@Sendable (Double, String) -> Void)? = nil
    ) async throws -> String {
        guard !samples.isEmpty else { return "" }
        let abi = tinyasr_version()
        guard abi == Self.expectedABIVersion else {
            throw YapTinyASRError.incompatibleVersion(abi)
        }
        let padded = YapTinyASRWordFormatter.paddedSamples(samples)
        let requested = (language ?? "en").trimmingCharacters(in: .whitespacesAndNewlines)
        let vadURL = directory.appendingPathComponent(YapTinyASRCatalog.vadFile)
        if !Self.fileIsNonEmpty(vadURL.path, fm: .default) {
            try ensureDownloadAllowed(allowDownload: allowDownload, isPrivacyLocked: isPrivacyLocked, packName: "Silero VAD")
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try await Self.downloadAndUnpack(remoteFile: YapTinyASRCatalog.vadFile, to: vadURL)
        }

        let targetPack: YapTinyASRPack
        let targetCode: String
        if requested.lowercased() == YapTinyASRCatalog.automatic {
            let lidURL = directory.appendingPathComponent(YapTinyASRCatalog.lidFile)
            if lidHandle == nil {
                if !Self.fileIsNonEmpty(lidURL.path, fm: .default) {
                    try ensureDownloadAllowed(allowDownload: allowDownload, isPrivacyLocked: isPrivacyLocked, packName: "Language ID")
                    try await Self.downloadAndUnpack(remoteFile: YapTinyASRCatalog.lidFile, to: lidURL)
                }
                try ensureLidLoaded(lidURL: lidURL, vadURL: vadURL)
            }
            let availablePacks = Self.cachedPacks(in: directory)
            let packsToSearch = availablePacks.isEmpty ? [YapTinyASRCatalog.packs[0]] : availablePacks
            let candidates = packsToSearch.flatMap(\.languages).joined(separator: ",")
            if let detected = detectLanguage(samples: padded, candidates: candidates),
               let resolved = YapTinyASRCatalog.resolve(detected)
            {
                targetPack = resolved.pack
                targetCode = resolved.code
            } else {
                targetPack = packsToSearch[0]
                targetCode = packsToSearch[0].languages[0]
            }
        } else {
            guard let resolved = YapTinyASRCatalog.resolve(requested) else {
                throw YapTinyASRError.unsupportedLanguage(requested)
            }
            targetPack = resolved.pack
            targetCode = resolved.code
        }

        try await ensurePackLoaded(
            targetPack,
            vadURL: vadURL,
            allowDownload: allowDownload,
            isPrivacyLocked: isPrivacyLocked,
            progress: progress
        )
        guard let modelsHandle else {
            throw YapTinyASRError.loadFailed("model handle is nil")
        }

        var errBuf = [CChar](repeating: 0, count: 512)
        guard let fileHandle = targetCode.withCString({ langPtr in
            tinyasr_file_new(modelsHandle, langPtr, 0, &errBuf, errBuf.count)
        }) else {
            let message = String(cString: errBuf)
            throw YapTinyASRError.recognitionFailed(message.isEmpty ? "tinyasr_file_new returned nil" : message)
        }
        defer { tinyasr_file_free(fileHandle) }

        let cleanedTerms = contextTerms
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        if !cleanedTerms.isEmpty {
            let joined = cleanedTerms.prefix(64).joined(separator: ", ")
            joined.withCString { ctxPtr in
                tinyasr_file_set_context(fileHandle, ctxPtr, nil, nil, 0)
            }
        }

        var chunks: [String] = []
        padded.withUnsafeBufferPointer { buf in
            guard let base = buf.baseAddress else { return }
            tinyasr_file_push(fileHandle, base, buf.count)
        }
        while let next = tinyasr_file_next(fileHandle) {
            chunks.append(String(cString: next))
        }
        tinyasr_file_finish(fileHandle)
        while let next = tinyasr_file_next(fileHandle) {
            chunks.append(String(cString: next))
        }

        return YapTinyASRWordFormatter.assemble(chunks: chunks)
    }

    // MARK: - Private Helpers

    private func ensureDownloadAllowed(
        allowDownload: Bool,
        isPrivacyLocked: @Sendable () -> Bool,
        packName: String
    ) throws {
        guard allowDownload else {
            throw YapTinyASRError.packNotDownloaded(packName)
        }
        if isPrivacyLocked() {
            throw YapTinyASRError.privacyLocked
        }
    }

    private func detectLanguage(samples: [Float], candidates: String) -> String? {
        guard let lidHandle, !candidates.isEmpty else { return nil }
        var langBuf = [CChar](repeating: 0, count: 64)
        var probability: Float = 0
        let status = samples.withUnsafeBufferPointer { buf -> Int32 in
            guard let base = buf.baseAddress else { return -1 }
            return candidates.withCString { candPtr in
                tinylid_detect(lidHandle, base, buf.count, candPtr, &langBuf, langBuf.count, &probability)
            }
        }
        guard status == 1 else { return nil }
        let code = String(cString: langBuf)
        return code.isEmpty ? nil : code
    }

    private func ensureLidLoaded(lidURL: URL, vadURL: URL) throws {
        guard lidHandle == nil else { return }
        let lidData = try Data(contentsOf: lidURL)
        let vadData = try Data(contentsOf: vadURL)
        let handle = lidData.withUnsafeBytes { raw -> OpaquePointer? in
            guard let base = raw.bindMemory(to: UInt8.self).baseAddress else { return nil }
            return tinylid_load(base, lidData.count)
        }
        guard let handle else {
            throw YapTinyASRError.loadFailed("invalid tinylid.bin")
        }
        _ = vadData.withUnsafeBytes { raw -> Int32 in
            guard let base = raw.bindMemory(to: UInt8.self).baseAddress else { return -1 }
            return tinylid_set_vad(handle, base, vadData.count)
        }
        tinylid_set_threads(handle, Self.optimalThreads)
        lidHandle = handle
    }

    private func ensurePackLoaded(
        _ pack: YapTinyASRPack,
        vadURL: URL,
        allowDownload: Bool,
        isPrivacyLocked: @Sendable () -> Bool,
        progress: (@Sendable (Double, String) -> Void)?
    ) async throws {
        if loadedPackFile == pack.file, modelsHandle != nil { return }
        let packURL = directory.appendingPathComponent(pack.file)
        if !Self.fileIsNonEmpty(packURL.path, fm: .default) {
            try ensureDownloadAllowed(allowDownload: allowDownload, isPrivacyLocked: isPrivacyLocked, packName: pack.name)
            progress?(0.3, "Downloading \(pack.name) (~\(Int(pack.downloadMB.rounded())) MB)")
            try await Self.downloadAndUnpack(remoteFile: pack.file, to: packURL)
        }
        progress?(0.88, "Loading TinyASR")
        if let existing = modelsHandle {
            tinyasr_free(existing)
            modelsHandle = nil
            loadedPackFile = nil
        }
        var errBuf = [CChar](repeating: 0, count: 512)
        let loaded = packURL.path.withCString { packPtr in
            vadURL.path.withCString { vadPtr in
                tinyasr_load_file(packPtr, vadPtr, &errBuf, errBuf.count)
            }
        }
        guard let loaded else {
            let reason = String(cString: errBuf)
            throw YapTinyASRError.loadFailed(reason.isEmpty ? "tinyasr_load_file returned nil" : reason)
        }
        tinyasr_set_threads(loaded, Self.optimalThreads)
        modelsHandle = loaded
        loadedPackFile = pack.file
    }

    private static func downloadAndUnpack(remoteFile: String, to destination: URL) async throws {
        let remoteURL = YapTinyASRCatalog.baseURL.appendingPathComponent("\(remoteFile).gz")
        let fm = FileManager.default
        let gzTemp = destination.appendingPathExtension("gz.tmp")
        let outTemp = destination.appendingPathExtension("tmp")
        try? fm.removeItem(at: gzTemp)
        try? fm.removeItem(at: outTemp)
        defer {
            try? fm.removeItem(at: gzTemp)
            try? fm.removeItem(at: outTemp)
        }

        let (tempDownloaded, response) = try await URLSession.shared.download(from: remoteURL)
        defer { try? fm.removeItem(at: tempDownloaded) }
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            let status = (response as? HTTPURLResponse)?.statusCode ?? -1
            throw YapTinyASRError.downloadFailed("HTTP \(status) for \(remoteFile).gz")
        }
        try fm.moveItem(at: tempDownloaded, to: gzTemp)

        try YapTinyASRGzip.decompress(from: gzTemp, to: outTemp)
        guard fileIsNonEmpty(outTemp.path, fm: fm) else {
            throw YapTinyASRError.decompressionFailed("unpacked \(remoteFile) was empty")
        }
        if fm.fileExists(atPath: destination.path) {
            _ = try fm.replaceItemAt(destination, withItemAt: outTemp)
        } else {
            try fm.moveItem(at: outTemp, to: destination)
        }
    }
}

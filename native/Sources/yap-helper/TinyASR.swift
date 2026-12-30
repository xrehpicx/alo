import Darwin
import Foundation

// MARK: - Catalog (37 packs, 75 languages & script variants)

/// One quantized INT4 TinyASR language pack hosted on `TelegramMessenger/TinyASR` (Apache 2.0).
struct TinyASRPack: Equatable, Hashable, Sendable {
    /// Uncompressed `.tzf` filename (remote download is `<file>.gz`).
    let file: String
    /// Human-readable pack description.
    let name: String
    /// Language codes accepted by `tinyasr_file_new` for this pack (in pack order).
    let languages: [String]
    /// Approximate gzipped download size in MB.
    let downloadMB: Double
}

struct TinyASRLanguageOption: Equatable, Hashable, Identifiable, Sendable {
    let code: String
    let displayName: String
    let packFile: String
    var id: String { code }
}

enum TinyASRCatalog {
    static let baseURL = URL(string: "https://huggingface.co/TelegramMessenger/TinyASR/resolve/main/models/")!
    static let vadFile = "silero_vad.onnx"
    static let lidFile = "tinylid.bin"
    static let automatic = "auto"

    static let packs: [TinyASRPack] = [
        TinyASRPack(file: "en-ru-uk.tzf", name: "English, Russian, Ukrainian", languages: ["en", "ru", "uk"], downloadMB: 33.4),
        TinyASRPack(file: "hi-mr-ur.tzf", name: "Hindi, Marathi, Urdu", languages: ["hi", "hi-Deva", "mr", "mr-Deva", "ur"], downloadMB: 31.8),
        TinyASRPack(file: "en-es-it-pt.tzf", name: "Spanish, Italian, Portuguese", languages: ["es", "it", "pt"], downloadMB: 32.2),
        TinyASRPack(file: "fr-de.tzf", name: "French, German", languages: ["fr", "de"], downloadMB: 32.3),
        TinyASRPack(file: "zh.tzf", name: "Chinese (Simplified, Traditional)", languages: ["zh-Hans", "zh-Hant"], downloadMB: 37.2),
        TinyASRPack(file: "ja.tzf", name: "Japanese (Standard, Hiragana, Katakana)", languages: ["ja", "ja-Hira", "ja-Kana"], downloadMB: 37.0),
        TinyASRPack(file: "ko.tzf", name: "Korean", languages: ["ko"], downloadMB: 36.0),
        TinyASRPack(file: "ar.tzf", name: "Arabic (standard + 11 dialects)", languages: ["ar", "ar-EG", "ar-Levantine", "ar-Gulf", "ar-IQ", "ar-MA", "ar-DZ", "ar-TN", "ar-LY", "ar-SD", "ar-YE", "ar-MR"], downloadMB: 31.3),
        TinyASRPack(file: "bn.tzf", name: "Bengali", languages: ["bn"], downloadMB: 34.2),
        TinyASRPack(file: "ta-te-kn-ml.tzf", name: "Tamil, Telugu, Kannada, Malayalam", languages: ["ta", "te", "kn", "ml"], downloadMB: 37.0),
        TinyASRPack(file: "gu-bn-pa-si-or-as.tzf", name: "Gujarati, Punjabi, Sinhala, Odia, Assamese", languages: ["gu", "pa", "si", "or", "as"], downloadMB: 36.5),
        TinyASRPack(file: "yue.tzf", name: "Cantonese", languages: ["yue"], downloadMB: 37.9),
        TinyASRPack(file: "vi.tzf", name: "Vietnamese", languages: ["vi"], downloadMB: 35.1),
        TinyASRPack(file: "th-lo.tzf", name: "Thai, Lao", languages: ["th", "lo"], downloadMB: 35.1),
        TinyASRPack(file: "id-ms.tzf", name: "Indonesian, Malay", languages: ["id", "ms"], downloadMB: 31.3),
        TinyASRPack(file: "tr-az.tzf", name: "Turkish, Azerbaijani", languages: ["tr", "az"], downloadMB: 31.3),
        TinyASRPack(file: "fa.tzf", name: "Persian", languages: ["fa"], downloadMB: 35.8),
        TinyASRPack(file: "he.tzf", name: "Hebrew", languages: ["he"], downloadMB: 36.1),
        TinyASRPack(file: "pl-cs-sk.tzf", name: "Polish, Czech, Slovak", languages: ["pl", "cs", "sk"], downloadMB: 31.8),
        TinyASRPack(file: "nl-sv-no-da-is-af.tzf", name: "Dutch, Swedish, Norwegian, Danish, Icelandic, Afrikaans", languages: ["nl", "sv", "no-Bokmål", "no-Nynorsk", "da", "is", "af"], downloadMB: 36.5),
        TinyASRPack(file: "bg-sr-hr-bs-sl-mk.tzf", name: "Bulgarian, Serbian, Croatian, Bosnian, Slovenian, Macedonian", languages: ["bg", "sr", "sr_latn", "hr", "bs", "sl", "mk"], downloadMB: 35.8),
        TinyASRPack(file: "hu-fi-et.tzf", name: "Hungarian, Finnish, Estonian", languages: ["hu", "fi", "et"], downloadMB: 36.2),
        TinyASRPack(file: "ro-sq.tzf", name: "Romanian, Albanian", languages: ["ro", "sq"], downloadMB: 35.1),
        TinyASRPack(file: "el.tzf", name: "Greek", languages: ["el"], downloadMB: 34.2),
        TinyASRPack(file: "lt-lv.tzf", name: "Lithuanian, Latvian", languages: ["lt", "lv"], downloadMB: 35.1),
        TinyASRPack(file: "be.tzf", name: "Belarusian", languages: ["be"], downloadMB: 35.1),
        TinyASRPack(file: "ka-hy.tzf", name: "Georgian, Armenian", languages: ["ka", "hy"], downloadMB: 35.1),
        TinyASRPack(file: "kk-ky.tzf", name: "Kazakh, Kyrgyz", languages: ["kk", "ky"], downloadMB: 36.0),
        TinyASRPack(file: "uz.tzf", name: "Uzbek", languages: ["uz-Latn", "uz-Latin-Russian", "uz-Cyrl"], downloadMB: 34.2),
        TinyASRPack(file: "ku.tzf", name: "Kurdish (Kurmanji, Sorani)", languages: ["ku-Kurmanji", "ku-Sorani"], downloadMB: 35.1),
        TinyASRPack(file: "tt-ba.tzf", name: "Tatar, Bashkir", languages: ["tt", "ba"], downloadMB: 36.0),
        TinyASRPack(file: "mn.tzf", name: "Mongolian", languages: ["mn"], downloadMB: 35.0),
        TinyASRPack(file: "tg.tzf", name: "Tajik", languages: ["tg"], downloadMB: 35.0),
        TinyASRPack(file: "tk.tzf", name: "Turkmen", languages: ["tk"], downloadMB: 35.0),
        TinyASRPack(file: "my.tzf", name: "Burmese", languages: ["my"], downloadMB: 34.2),
        TinyASRPack(file: "en-km.tzf", name: "Khmer", languages: ["km"], downloadMB: 30.1),
        TinyASRPack(file: "am.tzf", name: "Amharic", languages: ["am"], downloadMB: 35.0),
    ]

    /// Convenience aliases for common ISO 639-1 / BCP-47 inputs.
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
    static func resolve(_ rawCode: String) -> (pack: TinyASRPack, code: String)? {
        let trimmed = rawCode.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let lowered = trimmed.lowercased()
        let target = (aliases[lowered] ?? trimmed).lowercased()

        for pack in packs {
            if let exact = pack.languages.first(where: { $0.lowercased() == target }) {
                return (pack, exact)
            }
        }
        // Fallback: allow region subtags like "en-US" or "hi-IN" to match their base code ("en", "hi").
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

    static func pack(forFile file: String) -> TinyASRPack? {
        packs.first { $0.file == file }
    }

    static func isSupported(_ rawCode: String) -> Bool {
        let lowered = rawCode.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return lowered == automatic || resolve(lowered) != nil
    }

    /// Clean, human-friendly list for Settings → Speed & Accuracy → TinyASR language picker.
    static let pickerOptions: [TinyASRLanguageOption] = {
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
            ("uk", "Ukrainian"),
        ]
        var seen = Set<String>()
        var result: [TinyASRLanguageOption] = []
        let locale = Locale(identifier: "en_US")
        for (code, label) in featured {
            guard seen.insert(code).inserted, let resolved = resolve(code) else { continue }
            result.append(TinyASRLanguageOption(code: resolved.code, displayName: label, packFile: resolved.pack.file))
        }
        // Include remaining primary languages from all packs so all 75 languages are selectable.
        for pack in packs {
            for code in pack.languages {
                guard seen.insert(code).inserted else { continue }
                // Keep the picker scannable: skip regional Arabic/Japanese/Marathi sub-dialects (still accepted via CLI --lang).
                if code.hasPrefix("ar-") || code.hasPrefix("ja-") || code == "mr-Deva" || code == "uz-Latin-Russian" {
                    continue
                }
                let base = code.split(whereSeparator: { $0 == "-" || $0 == "_" }).first.map(String.init) ?? code
                let pretty = locale.localizedString(forLanguageCode: base) ?? code
                let label = code == base ? pretty : "\(pretty) (\(code))"
                result.append(TinyASRLanguageOption(code: code, displayName: label, packFile: pack.file))
            }
        }
        return result
    }()

    static func displayName(for rawCode: String) -> String {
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
}

// MARK: - Errors

enum TinyASRError: LocalizedError, Equatable {
    case libraryNotFound
    case symbolMissing(String)
    case incompatibleVersion(UInt32)
    case unsupportedLanguage(String)
    case downloadFailed(String)
    case decompressionFailed(String)
    case loadFailed(String)
    case recognitionFailed(String)

    var errorDescription: String? {
        switch self {
        case .libraryNotFound:
            return "TinyASR native library (libtinyasr.dylib) is not bundled in this build. Rebuild alo with cargo installed."
        case .symbolMissing(let name):
            return "TinyASR library is missing symbol \(name)"
        case .incompatibleVersion(let version):
            return "TinyASR library ABI version \(version) is unsupported (expected 10)"
        case .unsupportedLanguage(let code):
            return "TinyASR does not support language \"\(code)\""
        case .downloadFailed(let detail):
            return "TinyASR download failed: \(detail)"
        case .decompressionFailed(let detail):
            return "TinyASR model unpack failed: \(detail)"
        case .loadFailed(let detail):
            return "TinyASR failed to load model: \(detail)"
        case .recognitionFailed(let detail):
            return "TinyASR recognition failed: \(detail)"
        }
    }
}

// MARK: - Dynamic C ABI Loader (`libtinyasr.dylib`)

/// Dynamically loads `libtinyasr.dylib` via `dlopen` so Swift builds and unit tests never require Rust/cargo
/// and users who stay on Parakeet pay zero RAM or launch cost.
final class TinyASRLibrary: @unchecked Sendable {
    typealias VersionFn = @convention(c) () -> UInt32
    typealias LoadFileFn = @convention(c) (UnsafePointer<CChar>?, UnsafePointer<CChar>?, UnsafeMutablePointer<CChar>?, Int) -> OpaquePointer?
    typealias FreeFn = @convention(c) (OpaquePointer?) -> Void
    typealias SetThreadsFn = @convention(c) (OpaquePointer?, UInt32) -> Void
    typealias LangCountFn = @convention(c) (OpaquePointer?) -> UInt32
    typealias LangAtFn = @convention(c) (OpaquePointer?, UInt32) -> UnsafePointer<CChar>?

    typealias FileNewFn = @convention(c) (OpaquePointer?, UnsafePointer<CChar>?, UInt32, UnsafeMutablePointer<CChar>?, Int) -> OpaquePointer?
    typealias FileSetContextFn = @convention(c) (OpaquePointer?, UnsafePointer<CChar>?, UnsafePointer<CChar>?, UnsafePointer<CChar>?, Float) -> Void
    typealias FilePushFn = @convention(c) (OpaquePointer?, UnsafePointer<Float>?, Int) -> Void
    typealias FileFinishFn = @convention(c) (OpaquePointer?) -> Void
    typealias FileNextFn = @convention(c) (OpaquePointer?) -> UnsafePointer<CChar>?
    typealias FileFreeFn = @convention(c) (OpaquePointer?) -> Void

    typealias LidLoadFn = @convention(c) (UnsafePointer<UInt8>?, Int) -> OpaquePointer?
    typealias LidFreeFn = @convention(c) (OpaquePointer?) -> Void
    typealias LidSetVadFn = @convention(c) (OpaquePointer?, UnsafePointer<UInt8>?, Int) -> Int32
    typealias LidSetThreadsFn = @convention(c) (OpaquePointer?, UInt32) -> Void
    typealias LidDetectFn = @convention(c) (OpaquePointer?, UnsafePointer<Float>?, Int, UnsafePointer<CChar>?, UnsafeMutablePointer<CChar>?, Int, UnsafeMutablePointer<Float>?) -> Int32

    private static let lock = NSLock()
    private static var cached: TinyASRLibrary?

    private let handle: UnsafeMutableRawPointer
    let version: VersionFn
    let loadFile: LoadFileFn
    let freeModels: FreeFn
    let setThreads: SetThreadsFn
    let langCount: LangCountFn
    let langAt: LangAtFn

    let fileNew: FileNewFn
    let fileSetContext: FileSetContextFn
    let filePush: FilePushFn
    let fileFinish: FileFinishFn
    let fileNext: FileNextFn
    let fileFree: FileFreeFn

    let lidLoad: LidLoadFn
    let lidFree: LidFreeFn
    let lidSetVad: LidSetVadFn
    let lidSetThreads: LidSetThreadsFn
    let lidDetect: LidDetectFn

    static func candidatePaths() -> [String] {
        var paths: [String] = []
        if let override = ProcessInfo.processInfo.environment["YAP_TINYASR_DYLIB"], !override.isEmpty {
            paths.append(override)
        }
        if let frameworks = Bundle.main.privateFrameworksPath {
            paths.append(URL(fileURLWithPath: frameworks).appendingPathComponent("libtinyasr.dylib").path)
        }
        if let execURL = Bundle.main.executableURL {
            let frameworksBeside = execURL
                .deletingLastPathComponent()
                .deletingLastPathComponent()
                .appendingPathComponent("Frameworks/libtinyasr.dylib")
            paths.append(frameworksBeside.path)
            let sibling = execURL
                .deletingLastPathComponent()
                .appendingPathComponent("libtinyasr.dylib")
            paths.append(sibling.path)
        }
        let devCache = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Caches/yap/tinyasr-build/libtinyasr.dylib")
        paths.append(devCache.path)
        return paths
    }

    static var isAvailable: Bool {
        candidatePaths().contains { FileManager.default.fileExists(atPath: $0) }
    }

    static func shared() throws -> TinyASRLibrary {
        lock.lock()
        defer { lock.unlock() }
        if let cached { return cached }

        var opened: UnsafeMutableRawPointer?
        for path in candidatePaths() where FileManager.default.fileExists(atPath: path) {
            if let handle = dlopen(path, RTLD_NOW | RTLD_LOCAL) {
                opened = handle
                break
            }
        }
        guard let handle = opened else {
            throw TinyASRError.libraryNotFound
        }
        let lib = try TinyASRLibrary(handle: handle)
        let abi = lib.version()
        guard abi == 10 else {
            dlclose(handle)
            throw TinyASRError.incompatibleVersion(abi)
        }
        cached = lib
        return lib
    }

    private static func sym<T>(_ handle: UnsafeMutableRawPointer, _ name: String, as type: T.Type) throws -> T {
        guard let raw = dlsym(handle, name) else {
            throw TinyASRError.symbolMissing(name)
        }
        return unsafeBitCast(raw, to: T.self)
    }

    private init(handle: UnsafeMutableRawPointer) throws {
        self.handle = handle
        self.version = try Self.sym(handle, "tinyasr_version", as: VersionFn.self)
        self.loadFile = try Self.sym(handle, "tinyasr_load_file", as: LoadFileFn.self)
        self.freeModels = try Self.sym(handle, "tinyasr_free", as: FreeFn.self)
        self.setThreads = try Self.sym(handle, "tinyasr_set_threads", as: SetThreadsFn.self)
        self.langCount = try Self.sym(handle, "tinyasr_lang_count", as: LangCountFn.self)
        self.langAt = try Self.sym(handle, "tinyasr_lang", as: LangAtFn.self)
        self.fileNew = try Self.sym(handle, "tinyasr_file_new", as: FileNewFn.self)
        self.fileSetContext = try Self.sym(handle, "tinyasr_file_set_context", as: FileSetContextFn.self)
        self.filePush = try Self.sym(handle, "tinyasr_file_push", as: FilePushFn.self)
        self.fileFinish = try Self.sym(handle, "tinyasr_file_finish", as: FileFinishFn.self)
        self.fileNext = try Self.sym(handle, "tinyasr_file_next", as: FileNextFn.self)
        self.fileFree = try Self.sym(handle, "tinyasr_file_free", as: FileFreeFn.self)
        self.lidLoad = try Self.sym(handle, "tinylid_load", as: LidLoadFn.self)
        self.lidFree = try Self.sym(handle, "tinylid_free", as: LidFreeFn.self)
        self.lidSetVad = try Self.sym(handle, "tinylid_set_vad", as: LidSetVadFn.self)
        self.lidSetThreads = try Self.sym(handle, "tinylid_set_threads", as: LidSetThreadsFn.self)
        self.lidDetect = try Self.sym(handle, "tinylid_detect", as: LidDetectFn.self)
    }
}

// MARK: - Word JSON Formatting

enum TinyASRWordFormatter {
    struct Word: Decodable {
        let text: String
        let start: Double?
        let end: Double?
        let join: Bool?
    }

    /// Joins TinyASR word chunks while honoring `join: true` (used for CJK characters, Khmer syllables,
    /// and punctuation/paragraph breaks that attach without a preceding space).
    static func assemble(chunks: [String]) -> String {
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
    static func paddedSamples(_ samples: [Float], padCount: Int = 8_000) -> [Float] {
        guard !samples.isEmpty else { return [] }
        var padded = [Float](repeating: 0, count: padCount + samples.count + padCount)
        padded.replaceSubrange(padCount..<(padCount + samples.count), with: samples)
        return padded
    }
}

// MARK: - Engine (Download, Cache, LID Routing & Full-Context Recognition)

final class TinyASREngine {
    /// 4 threads is the empirically optimal point on Apple Silicon P-cores (faster than 1t or 10t).
    static var optimalThreads: UInt32 {
        UInt32(min(4, max(1, ProcessInfo.processInfo.activeProcessorCount / 2)))
    }

    let directory: URL
    private let lib: TinyASRLibrary
    private var loadedPackFile: String?
    private var modelsHandle: OpaquePointer?
    private var lidHandle: OpaquePointer?

    init(directory: URL = ModelID.tinyAsrDirectory) throws {
        self.directory = directory
        self.lib = try TinyASRLibrary.shared()
    }

    deinit {
        if let modelsHandle { lib.freeModels(modelsHandle) }
        if let lidHandle { lib.lidFree(lidHandle) }
    }

    /// Returns true if VAD and at least one language pack are cached on disk.
    static func hasAnyCachedPack(in directory: URL = ModelID.tinyAsrDirectory) -> Bool {
        let fm = FileManager.default
        let vadPath = directory.appendingPathComponent(TinyASRCatalog.vadFile).path
        return fileIsNonEmpty(vadPath, fm: fm) && !cachedPacks(in: directory).isEmpty
    }

    /// Returns true if VAD and at least the target language pack (or any pack for `"auto"`) are on disk.
    static func isCached(language: String?, in directory: URL = ModelID.tinyAsrDirectory) -> Bool {
        let fm = FileManager.default
        let vadPath = directory.appendingPathComponent(TinyASRCatalog.vadFile).path
        guard fileIsNonEmpty(vadPath, fm: fm) else { return false }
        let code = (language ?? "en").trimmingCharacters(in: .whitespacesAndNewlines)
        if code.lowercased() == TinyASRCatalog.automatic {
            let lidPath = directory.appendingPathComponent(TinyASRCatalog.lidFile).path
            return fileIsNonEmpty(lidPath, fm: fm) && !cachedPacks(in: directory).isEmpty
        }
        guard let resolved = TinyASRCatalog.resolve(code) else { return false }
        return fileIsNonEmpty(directory.appendingPathComponent(resolved.pack.file).path, fm: fm)
    }

    static func cachedPacks(in directory: URL = ModelID.tinyAsrDirectory) -> [TinyASRPack] {
        let fm = FileManager.default
        return TinyASRCatalog.packs.filter {
            fileIsNonEmpty(directory.appendingPathComponent($0.file).path, fm: fm)
        }
    }

    private static func fileIsNonEmpty(_ path: String, fm: FileManager) -> Bool {
        guard let attrs = try? fm.attributesOfItem(atPath: path),
              let size = attrs[.size] as? NSNumber
        else { return false }
        return size.int64Value > 0
    }

    func prepare(language: String?, progress: (@Sendable (String) -> Void)? = nil) async throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let vadURL = directory.appendingPathComponent(TinyASRCatalog.vadFile)
        if !Self.fileIsNonEmpty(vadURL.path, fm: .default) {
            progress?("downloading TinyASR VAD")
            try await Self.downloadAndUnpack(remoteFile: TinyASRCatalog.vadFile, to: vadURL, progress: progress)
        }

        let requested = (language ?? "en").trimmingCharacters(in: .whitespacesAndNewlines)
        if requested.lowercased() == TinyASRCatalog.automatic {
            let lidURL = directory.appendingPathComponent(TinyASRCatalog.lidFile)
            if !Self.fileIsNonEmpty(lidURL.path, fm: .default) {
                progress?("downloading TinyASR language ID")
                try await Self.downloadAndUnpack(remoteFile: TinyASRCatalog.lidFile, to: lidURL, progress: progress)
            }
            try ensureLidLoaded(lidURL: lidURL, vadURL: vadURL)
            // Ensure at least one pack is cached so auto-detect has a recognizer ready immediately.
            let initialPack = Self.cachedPacks(in: directory).first ?? TinyASRCatalog.packs[0]
            try await ensurePackLoaded(initialPack, vadURL: vadURL, progress: progress)
        } else {
            guard let resolved = TinyASRCatalog.resolve(requested) else {
                throw TinyASRError.unsupportedLanguage(requested)
            }
            try await ensurePackLoaded(resolved.pack, vadURL: vadURL, progress: progress)
        }
    }

    func transcribe(
        samples: [Float],
        language: String?,
        contextTerms: [String] = [],
        progress: (@Sendable (String) -> Void)? = nil
    ) async throws -> String {
        guard !samples.isEmpty else { return "" }
        let padded = TinyASRWordFormatter.paddedSamples(samples)
        let requested = (language ?? "en").trimmingCharacters(in: .whitespacesAndNewlines)
        let vadURL = directory.appendingPathComponent(TinyASRCatalog.vadFile)

        let targetPack: TinyASRPack
        let targetCode: String
        if requested.lowercased() == TinyASRCatalog.automatic {
            let lidURL = directory.appendingPathComponent(TinyASRCatalog.lidFile)
            if lidHandle == nil {
                if !Self.fileIsNonEmpty(lidURL.path, fm: .default) {
                    try await Self.downloadAndUnpack(remoteFile: TinyASRCatalog.lidFile, to: lidURL, progress: progress)
                }
                try ensureLidLoaded(lidURL: lidURL, vadURL: vadURL)
            }
            let availablePacks = Self.cachedPacks(in: directory)
            let packsToSearch = availablePacks.isEmpty ? [TinyASRCatalog.packs[0]] : availablePacks
            let candidates = packsToSearch.flatMap(\.languages).joined(separator: ",")
            if let detected = detectLanguage(samples: padded, candidates: candidates),
               let resolved = TinyASRCatalog.resolve(detected)
            {
                targetPack = resolved.pack
                targetCode = resolved.code
            } else {
                targetPack = packsToSearch[0]
                targetCode = packsToSearch[0].languages[0]
            }
        } else {
            guard let resolved = TinyASRCatalog.resolve(requested) else {
                throw TinyASRError.unsupportedLanguage(requested)
            }
            targetPack = resolved.pack
            targetCode = resolved.code
        }

        try await ensurePackLoaded(targetPack, vadURL: vadURL, progress: progress)
        guard let modelsHandle else {
            throw TinyASRError.loadFailed("model handle is nil")
        }

        var errBuf = [CChar](repeating: 0, count: 512)
        guard let fileHandle = targetCode.withCString({ langPtr in
            lib.fileNew(modelsHandle, langPtr, 0, &errBuf, errBuf.count)
        }) else {
            let message = String(cString: errBuf)
            throw TinyASRError.recognitionFailed(message.isEmpty ? "tinyasr_file_new returned nil" : message)
        }
        defer { lib.fileFree(fileHandle) }

        let cleanedTerms = contextTerms
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        if !cleanedTerms.isEmpty {
            let joined = cleanedTerms.prefix(64).joined(separator: ", ")
            joined.withCString { ctxPtr in
                lib.fileSetContext(fileHandle, ctxPtr, nil, nil, 0)
            }
        }

        var chunks: [String] = []
        padded.withUnsafeBufferPointer { buf in
            guard let base = buf.baseAddress else { return }
            lib.filePush(fileHandle, base, buf.count)
        }
        while let next = lib.fileNext(fileHandle) {
            chunks.append(String(cString: next))
        }
        lib.fileFinish(fileHandle)
        while let next = lib.fileNext(fileHandle) {
            chunks.append(String(cString: next))
        }

        return TinyASRWordFormatter.assemble(chunks: chunks)
    }

    private func detectLanguage(samples: [Float], candidates: String) -> String? {
        guard let lidHandle, !candidates.isEmpty else { return nil }
        var langBuf = [CChar](repeating: 0, count: 64)
        var probability: Float = 0
        let status = samples.withUnsafeBufferPointer { buf -> Int32 in
            guard let base = buf.baseAddress else { return -1 }
            return candidates.withCString { candPtr in
                lib.lidDetect(lidHandle, base, buf.count, candPtr, &langBuf, langBuf.count, &probability)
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
            return lib.lidLoad(base, lidData.count)
        }
        guard let handle else {
            throw TinyASRError.loadFailed("invalid tinylid.bin")
        }
        _ = vadData.withUnsafeBytes { raw -> Int32 in
            guard let base = raw.bindMemory(to: UInt8.self).baseAddress else { return -1 }
            return lib.lidSetVad(handle, base, vadData.count)
        }
        lib.lidSetThreads(handle, Self.optimalThreads)
        lidHandle = handle
    }

    private func ensurePackLoaded(
        _ pack: TinyASRPack,
        vadURL: URL,
        progress: (@Sendable (String) -> Void)?
    ) async throws {
        if loadedPackFile == pack.file, modelsHandle != nil { return }
        let packURL = directory.appendingPathComponent(pack.file)
        if !Self.fileIsNonEmpty(packURL.path, fm: .default) {
            progress?("downloading \(pack.name) (~\(Int(pack.downloadMB.rounded())) MB)")
            try await Self.downloadAndUnpack(remoteFile: pack.file, to: packURL, progress: progress)
        }
        progress?("loading TinyASR")
        if let existing = modelsHandle {
            lib.freeModels(existing)
            modelsHandle = nil
            loadedPackFile = nil
        }
        var errBuf = [CChar](repeating: 0, count: 512)
        let loaded = packURL.path.withCString { packPtr in
            vadURL.path.withCString { vadPtr in
                lib.loadFile(packPtr, vadPtr, &errBuf, errBuf.count)
            }
        }
        guard let loaded else {
            let reason = String(cString: errBuf)
            throw TinyASRError.loadFailed(reason.isEmpty ? "tinyasr_load_file returned nil" : reason)
        }
        lib.setThreads(loaded, Self.optimalThreads)
        modelsHandle = loaded
        loadedPackFile = pack.file
    }

    private static func downloadAndUnpack(
        remoteFile: String,
        to destination: URL,
        progress: (@Sendable (String) -> Void)?
    ) async throws {
        let remoteURL = TinyASRCatalog.baseURL.appendingPathComponent("\(remoteFile).gz")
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
            throw TinyASRError.downloadFailed("HTTP \(status) for \(remoteFile).gz")
        }
        try fm.moveItem(at: tempDownloaded, to: gzTemp)

        progress?("unpacking \(remoteFile)")
        try decompressGzip(from: gzTemp, to: outTemp)
        guard fileIsNonEmpty(outTemp.path, fm: fm) else {
            throw TinyASRError.decompressionFailed("unpacked \(remoteFile) was empty")
        }
        if fm.fileExists(atPath: destination.path) {
            _ = try fm.replaceItemAt(destination, withItemAt: outTemp)
        } else {
            try fm.moveItem(at: outTemp, to: destination)
        }
    }

    private static func decompressGzip(from source: URL, to destination: URL) throws {
        let fm = FileManager.default
        fm.createFile(atPath: destination.path, contents: nil)
        let outHandle = try FileHandle(forWritingTo: destination)
        defer { try? outHandle.close() }

        let errPipe = Pipe()
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/gzip")
        process.arguments = ["-dc", source.path]
        process.standardOutput = outHandle
        process.standardError = errPipe
        try process.run()
        process.waitUntilExit()
        if process.terminationStatus != 0 {
            let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
            let errText = String(data: errData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            throw TinyASRError.decompressionFailed(errText.isEmpty ? "gzip exit \(process.terminationStatus)" : errText)
        }
    }
}

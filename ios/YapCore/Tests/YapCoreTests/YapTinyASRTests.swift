import Foundation
import XCTest
import YapCore
import YapTinyASR
import zlib

final class YapTinyASRTests: XCTestCase {
    private let extensions = ["YapKeyboard", "YapLiveActivity", "YapShareExtension", "YapLockedCameraCapture"]

    private var root: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
    }

    func testNativeLibraryReportsExpectedABIVersion() {
        XCTAssertEqual(YapTinyASREngine.libraryVersion(), YapTinyASREngine.expectedABIVersion)
    }

    func testCatalogResolvesLanguagesAndAliases() {
        XCTAssertEqual(YapTinyASRCatalog.packs.count, 37)
        XCTAssertEqual(YapTinyASRCatalog.resolve("en")?.pack.file, "en-ru-uk.tzf")
        XCTAssertEqual(YapTinyASRCatalog.resolve("hi-IN")?.pack.file, "hi-mr-ur.tzf")
        XCTAssertEqual(YapTinyASRCatalog.resolve("hi-Deva")?.code, "hi-Deva")
        XCTAssertEqual(YapTinyASRCatalog.resolve("zh-CN")?.code, "zh-Hans")
        XCTAssertEqual(YapTinyASRCatalog.resolve("zh-TW")?.code, "zh-Hant")
        XCTAssertEqual(YapTinyASRCatalog.resolve("ja")?.pack.file, "ja.tzf")
        XCTAssertEqual(YapTinyASRCatalog.resolve("ta")?.pack.file, "ta-te-kn-ml.tzf")
        XCTAssertEqual(YapTinyASRCatalog.resolve("no")?.code, "no-Bokmål")
        XCTAssertTrue(YapTinyASRCatalog.isSupported("auto"))
        XCTAssertFalse(YapTinyASRCatalog.isSupported("xx-unknown"))
    }

    func testWordFormatterHonorsJoinAndPadding() {
        let chunks = [
            #"[{"text":"Hello","start":0.1,"end":0.4},{"text":",","start":0.4,"end":0.45,"join":true},{"text":"world","start":0.5,"end":0.9}]"#,
            #"[{"text":"\n\n","join":true},{"text":"Next","start":1.2,"end":1.5}]"#
        ]
        XCTAssertEqual(YapTinyASRWordFormatter.assemble(chunks: chunks), "Hello, world\n\nNext")

        let cjk = [#"[{"text":"你"},{"text":"好","join":true},{"text":"。","join":true}]"#]
        XCTAssertEqual(YapTinyASRWordFormatter.assemble(chunks: cjk), "你好。")

        let samples: [Float] = [0.25, -0.5, 0.75]
        let padded = YapTinyASRWordFormatter.paddedSamples(samples, padCount: 4)
        XCTAssertEqual(padded.count, 11)
        XCTAssertEqual(Array(padded[0..<4]), [0, 0, 0, 0])
        XCTAssertEqual(Array(padded[4..<7]), samples)
        XCTAssertEqual(Array(padded[7..<11]), [0, 0, 0, 0])
        XCTAssertTrue(YapTinyASRWordFormatter.paddedSamples([]).isEmpty)
    }

    func testStreamingGzipRoundTrip() throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("tinyasr-gzip-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let payload = Data(repeating: 0x5A, count: 150_000) + Data("alo-tinyasr-payload".utf8)
        let gzURL = tmp.appendingPathComponent("sample.bin.gz")
        let outURL = tmp.appendingPathComponent("sample.bin")

        guard let gz = gzURL.path.withCString({ gzopen($0, "wb") }) else {
            XCTFail("gzopen wb failed")
            return
        }
        let written = payload.withUnsafeBytes { raw -> Int32 in
            guard let base = raw.baseAddress else { return -1 }
            return gzwrite(gz, base, UInt32(payload.count))
        }
        XCTAssertEqual(Int(written), payload.count)
        XCTAssertEqual(gzclose(gz), Z_OK)

        try YapTinyASRGzip.decompress(from: gzURL, to: outURL)
        let restored = try Data(contentsOf: outURL)
        XCTAssertEqual(restored, payload)
    }

    func testSettingsCodableBackwardsCompatibility() throws {
        let legacyJSON = Data("{}".utf8)
        let decodedLegacy = try JSONDecoder().decode(YapSettings.self, from: legacyJSON)
        XCTAssertFalse(decodedLegacy.tinyAsrEnabled)
        XCTAssertEqual(decodedLegacy.tinyAsrLanguage, "en")

        var custom = YapSettings()
        custom.tinyAsrEnabled = true
        custom.tinyAsrLanguage = "hi"
        let encoded = try JSONEncoder().encode(custom)
        let roundTrip = try JSONDecoder().decode(YapSettings.self, from: encoded)
        XCTAssertTrue(roundTrip.tinyAsrEnabled)
        XCTAssertEqual(roundTrip.tinyAsrLanguage, "hi")
    }

    func testCacheDetectionAndPrivacyLockFailClosed() async throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("tinyasr-cache-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        XCTAssertFalse(YapTinyASREngine.isCached(language: "hi", in: tmp))
        XCTAssertEqual(YapTinyASREngine.installedBytes(in: tmp), 0)

        let engine = YapTinyASREngine(directory: tmp)
        do {
            try await engine.prepare(language: "hi", allowDownload: true, isPrivacyLocked: { true })
            XCTFail("Expected prepare to fail closed when Privacy Lock is on")
        } catch let error as YapTinyASRError {
            XCTAssertEqual(error, .privacyLocked)
        }

        try Data([1, 2, 3]).write(to: tmp.appendingPathComponent(YapTinyASRCatalog.vadFile))
        try Data([4, 5, 6, 7]).write(to: tmp.appendingPathComponent("hi-mr-ur.tzf"))
        XCTAssertTrue(YapTinyASREngine.isCached(language: "hi", in: tmp))
        XCTAssertFalse(YapTinyASREngine.isCached(language: "ja", in: tmp))
        XCTAssertGreaterThan(YapTinyASREngine.installedBytes(in: tmp), 0)

        try await engine.removeAllPacks()
        XCTAssertFalse(YapTinyASREngine.isCached(language: "hi", in: tmp))
        XCTAssertEqual(YapTinyASREngine.installedBytes(in: tmp), 0)
    }

    /// TinyASR static library is app-only: never linked into any iOS extension.
    func testOnlyAppAndTestsLinkYapTinyASR() throws {
        let project = try String(contentsOf: root.appendingPathComponent("ios/Yap.xcodeproj/project.pbxproj"), encoding: .utf8)
        var targets: [String: String] = [:]
        for part in project.components(separatedBy: "isa = PBXNativeTarget;").dropFirst() {
            let body = part.components(separatedBy: "productType").first ?? part
            let name = try XCTUnwrap(body.components(separatedBy: "name = ").dropFirst().first?.components(separatedBy: ";").first)
            targets[name] = body
        }
        for name in extensions {
            let target = try XCTUnwrap(targets[name], name)
            XCTAssertFalse(target.contains("YapTinyASR"), "\(name) must never link YapTinyASR")
            XCTAssertFalse(target.contains("CTinyASR"), "\(name) must never link CTinyASR")
        }
        XCTAssertEqual(targets.filter { $0.value.contains("/* YapTinyASR */") }.keys.sorted(), ["Yap", "YapCoreTests"])
        XCTAssertEqual(project.components(separatedBy: "/* YapTinyASR in Frameworks */,").count - 1, 2)
    }
}

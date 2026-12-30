import XCTest
@testable import yap_helper

final class TinyASRTests: XCTestCase {
    func testCatalogResolvesAllMajorLanguagesAndAliases() {
        XCTAssertEqual(TinyASRCatalog.resolve("en")?.pack.file, "en-ru-uk.tzf")
        XCTAssertEqual(TinyASRCatalog.resolve("en")?.code, "en")
        XCTAssertEqual(TinyASRCatalog.resolve("en-US")?.code, "en")

        XCTAssertEqual(TinyASRCatalog.resolve("hi")?.pack.file, "hi-mr-ur.tzf")
        XCTAssertEqual(TinyASRCatalog.resolve("hi-IN")?.code, "hi")
        XCTAssertEqual(TinyASRCatalog.resolve("hi-deva")?.code, "hi-Deva")
        XCTAssertEqual(TinyASRCatalog.resolve("mr")?.pack.file, "hi-mr-ur.tzf")
        XCTAssertEqual(TinyASRCatalog.resolve("ur")?.pack.file, "hi-mr-ur.tzf")

        // Bengali resolves to the dedicated bn.tzf pack rather than a multi-pack.
        XCTAssertEqual(TinyASRCatalog.resolve("bn")?.pack.file, "bn.tzf")
        XCTAssertEqual(TinyASRCatalog.resolve("ta")?.pack.file, "ta-te-kn-ml.tzf")
        XCTAssertEqual(TinyASRCatalog.resolve("te")?.pack.file, "ta-te-kn-ml.tzf")
        XCTAssertEqual(TinyASRCatalog.resolve("kn")?.pack.file, "ta-te-kn-ml.tzf")
        XCTAssertEqual(TinyASRCatalog.resolve("ml")?.pack.file, "ta-te-kn-ml.tzf")

        // Aliases & script variants
        XCTAssertEqual(TinyASRCatalog.resolve("zh")?.code, "zh-Hans")
        XCTAssertEqual(TinyASRCatalog.resolve("zh-tw")?.code, "zh-Hant")
        XCTAssertEqual(TinyASRCatalog.resolve("no")?.code, "no-Bokmål")
        XCTAssertEqual(TinyASRCatalog.resolve("nn")?.code, "no-Nynorsk")
        XCTAssertEqual(TinyASRCatalog.resolve("uz")?.code, "uz-Latn")
        XCTAssertEqual(TinyASRCatalog.resolve("ku")?.code, "ku-Kurmanji")
        XCTAssertEqual(TinyASRCatalog.resolve("ar-eg")?.code, "ar-EG")
        XCTAssertEqual(TinyASRCatalog.resolve("sr-latn")?.code, "sr_latn")

        XCTAssertNil(TinyASRCatalog.resolve(""))
        XCTAssertNil(TinyASRCatalog.resolve("xx"))
        XCTAssertTrue(TinyASRCatalog.isSupported("auto"))
        XCTAssertFalse(TinyASRCatalog.isSupported("klingon"))
    }

    func testPickerOptionsHaveUniqueCodesAndValidPacks() {
        let codes = TinyASRCatalog.pickerOptions.map(\.code)
        XCTAssertEqual(codes.count, Set(codes).count, "picker options must not contain duplicate codes")
        XCTAssertGreaterThanOrEqual(codes.count, 50)
        for option in TinyASRCatalog.pickerOptions {
            XCTAssertNotNil(TinyASRCatalog.pack(forFile: option.packFile), "missing pack for \(option.code)")
        }
    }

    func testWordFormatterHonorsJoinFlagAndNewlines() {
        let chunks = [
            #"[{"text":"Hello","start":0.1,"end":0.4},{"text":",","start":0.4,"end":0.45,"join":true},{"text":"world.","start":0.5,"end":0.9}]"#,
            #"[{"text":"\n\n","join":true},{"text":"你","start":1.0,"end":1.1},{"text":"好","start":1.1,"end":1.2,"join":true},{"text":"！","start":1.2,"end":1.3,"join":true}]"#,
        ]
        XCTAssertEqual(TinyASRWordFormatter.assemble(chunks: chunks), "Hello, world.\n\n你好！")
        XCTAssertEqual(TinyASRWordFormatter.assemble(chunks: ["", "not json"]), "")
    }

    func testPaddedSamplesAddsLeadingAndTrailingSilence() {
        XCTAssertEqual(TinyASRWordFormatter.paddedSamples([]), [])
        let input: [Float] = [0.25, -0.5, 0.75]
        let padded = TinyASRWordFormatter.paddedSamples(input, padCount: 4)
        XCTAssertEqual(padded.count, 11)
        XCTAssertEqual(Array(padded.prefix(4)), [0, 0, 0, 0])
        XCTAssertEqual(Array(padded[4..<7]), input)
        XCTAssertEqual(Array(padded.suffix(4)), [0, 0, 0, 0])
    }

    func testModelIDPropertiesAndASROptionsValidation() throws {
        XCTAssertEqual(ModelID.tinyasr.rawValue, "tinyasr")
        XCTAssertTrue(ModelID.tinyasr.isExperimental)
        XCTAssertFalse(ModelID.tinyasr.isStreaming)
        XCTAssertFalse(ModelID.tinyasr.usesCtcVocabulary)
        XCTAssertNil(ModelID.tinyasr.pauseReading)
        XCTAssertFalse(ModelID.speedPresets.contains(.tinyasr))
        XCTAssertTrue(ModelID.otherModels.contains(.tinyasr))

        let hi = try ASROptions.parse(["--lang", "hi"], model: .tinyasr)
        XCTAssertEqual(hi.language, "hi")
        let auto = try ASROptions.parse(["--lang", "auto"], model: .tinyasr)
        XCTAssertEqual(auto.language, "auto")
        let zh = try ASROptions.parse(["--lang", "zh-tw"], model: .tinyasr)
        XCTAssertEqual(zh.language, "zh-tw")

        XCTAssertThrowsError(try ASROptions.parse(["--lang", "zzz"], model: .tinyasr)) { err in
            XCTAssertEqual(err as? ASROptionsError, .unknownLanguage("zzz", .tinyasr))
        }
        XCTAssertThrowsError(try ASROptions.parse(["--translate-to", "en"], model: .tinyasr)) { err in
            XCTAssertEqual(err as? ASROptionsError, .translationNeedsCanary(.tinyasr))
        }
    }

    func testConfigRoundTripsTinyASRLanguage() throws {
        var config = Config()
        XCTAssertEqual(config.tinyAsrLanguage, "en")
        config.model = ModelID.tinyasr.rawValue
        config.tinyAsrLanguage = "hi"
        let data = try JSONEncoder().encode(config)
        let decoded = try JSONDecoder().decode(Config.self, from: data)
        XCTAssertEqual(decoded.model, "tinyasr")
        XCTAssertEqual(decoded.tinyAsrLanguage, "hi")
    }

    func testCacheDetectionInTemporaryDirectory() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("tinyasr-cache-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        XCTAssertFalse(TinyASREngine.hasAnyCachedPack(in: dir))
        XCTAssertFalse(TinyASREngine.isCached(language: "hi", in: dir))

        try Data([1, 2, 3]).write(to: dir.appendingPathComponent(TinyASRCatalog.vadFile))
        XCTAssertFalse(TinyASREngine.hasAnyCachedPack(in: dir))

        try Data([4, 5, 6]).write(to: dir.appendingPathComponent("hi-mr-ur.tzf"))
        XCTAssertTrue(TinyASREngine.hasAnyCachedPack(in: dir))
        XCTAssertTrue(TinyASREngine.isCached(language: "hi", in: dir))
        XCTAssertFalse(TinyASREngine.isCached(language: "en", in: dir))
        XCTAssertFalse(TinyASREngine.isCached(language: "auto", in: dir))

        try Data([7, 8, 9]).write(to: dir.appendingPathComponent(TinyASRCatalog.lidFile))
        XCTAssertTrue(TinyASREngine.isCached(language: "auto", in: dir))
    }

    func testDictationTranslationPlanPassesHintForTinyASR() {
        let plan = DictationTranslationPlan.make(enabled: true, source: "hi", target: "en", model: .tinyasr)
        XCTAssertNotNil(plan)
        XCTAssertEqual(plan?.recognition, ASROptions(language: "hi"))
        XCTAssertEqual(plan?.translatesInModel, false)
    }
}

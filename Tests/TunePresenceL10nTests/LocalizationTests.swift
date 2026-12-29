import XCTest
@testable import TunePresenceL10n

final class LocalizationTests: XCTestCase {
    private var english: [String: String] { TranslationProviders.tablesByCode["en"] ?? [:] }

    func testLanguageCount() {
        XCTAssertEqual(AppLanguage.allCases.count, 22, "system + 21 languages")
    }

    func testEveryLanguageHasATable() {
        for language in AppLanguage.allCases where language != .system {
            XCTAssertNotNil(TranslationProviders.tablesByCode[language.rawValue], "Missing table for \(language.rawValue)")
            XCTAssertFalse(language.nativeName.isEmpty, "Missing native name for \(language.rawValue)")
        }
        XCTAssertEqual(TranslationProviders.all.count, AppLanguage.allCases.count - 1)
    }

    func testEveryLanguageHasExactlyTheEnglishKeys() {
        let englishKeys = Set(english.keys)
        XCTAssertGreaterThan(englishKeys.count, 100)
        for table in TranslationProviders.all {
            let keys = Set(table.strings.keys)
            let missing = englishKeys.subtracting(keys).sorted()
            let extra = keys.subtracting(englishKeys).sorted()
            XCTAssertTrue(missing.isEmpty, "\(table.code) is missing keys: \(missing)")
            XCTAssertTrue(extra.isEmpty, "\(table.code) has unknown keys: \(extra)")
        }
    }

    func testNoEmptyTranslations() {
        for table in TranslationProviders.all {
            for (key, value) in table.strings {
                XCTAssertFalse(
                    value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                    "Empty translation \(table.code).\(key)"
                )
            }
        }
    }

    func testFormatPlaceholdersArePreserved() {
        for table in TranslationProviders.all {
            for (key, englishValue) in english {
                let expected = englishValue.components(separatedBy: "%@").count - 1
                let actual = (table.strings[key] ?? "").components(separatedBy: "%@").count - 1
                XCTAssertEqual(actual, expected, "%@ count mismatch in \(table.code).\(key)")
            }
        }
    }

    func testTemplatePlaceholdersArePreserved() {
        let tokens = ["{title}", "{artist}", "{album}", "{albumArtist}", "{year}", "{device}"]
        for table in TranslationProviders.all {
            let footnote = table.strings["settings.customTemplate.footnote"] ?? ""
            for token in tokens {
                XCTAssertTrue(footnote.contains(token), "\(table.code).settings.customTemplate.footnote is missing \(token)")
            }
        }
    }

    func testLanguageIdentifierMapping() {
        XCTAssertEqual(L10n.language(forIdentifier: "ko-KR"), .korean)
        XCTAssertEqual(L10n.language(forIdentifier: "en-US"), .english)
        XCTAssertEqual(L10n.language(forIdentifier: "ja-JP"), .japanese)
        XCTAssertEqual(L10n.language(forIdentifier: "zh-Hans-CN"), .chineseSimplified)
        XCTAssertEqual(L10n.language(forIdentifier: "zh-CN"), .chineseSimplified)
        XCTAssertEqual(L10n.language(forIdentifier: "zh-Hant-TW"), .chineseTraditional)
        XCTAssertEqual(L10n.language(forIdentifier: "zh-HK"), .chineseTraditional)
        XCTAssertEqual(L10n.language(forIdentifier: "pt-BR"), .portugueseBrazil)
        XCTAssertEqual(L10n.language(forIdentifier: "pt-PT"), .portugueseBrazil)
        XCTAssertEqual(L10n.language(forIdentifier: "de-AT"), .german)
        XCTAssertEqual(L10n.language(forIdentifier: "es-419"), .spanish)
        XCTAssertEqual(L10n.language(forIdentifier: "ar-SA"), .arabic)
        XCTAssertNil(L10n.language(forIdentifier: "xx-YY"))
        XCTAssertEqual(L10n.language(forIdentifier: "ko_KR"), .korean)
        XCTAssertEqual(L10n.language(forIdentifier: "zh_Hans_HK"), .chineseSimplified)
        XCTAssertEqual(L10n.language(forIdentifier: "zh-Hant-CN"), .chineseTraditional)
        XCTAssertNil(L10n.language(forIdentifier: "ptx"))
        XCTAssertNil(L10n.language(forIdentifier: "zho"))
    }

    func testSharingAndPlayerActionsDescribeMultipleSources() {
        for table in TranslationProviders.all {
            for key in ["app.tagline", "popover.notPlayingHint", "sharing.enabled", "sharing.private",
                        "sharing.ready", "popover.openPlayer", "popover.chooseSources", "popover.copyTrack",
                        "popover.copyLink", "popover.progress", "settings.preview"] {
                let value = table.strings[key] ?? ""
                XCTAssertFalse(value.isEmpty, "\(table.code).\(key)")
                XCTAssertFalse(value.contains("Apple Music"), "\(table.code).\(key) is specific to one player")
            }
            XCTAssertNotEqual(table.strings["sharing.enabled"], table.strings["sharing.private"])
        }
    }

    func testLookupAndFallback() {
        let korean = L10n(language: .korean)
        XCTAssertEqual(korean.t("header.connected"), "연결됨")
        XCTAssertEqual(korean.t("does.not.exist"), "does.not.exist")
        XCTAssertEqual(L10n(language: .english).t("header.connected"), "Connected")
        // Right-to-left flag.
        XCTAssertTrue(AppLanguage.arabic.isRightToLeft)
        XCTAssertFalse(AppLanguage.korean.isRightToLeft)
    }

    func testCoreStringsAreActuallyTranslated() {
        let coreKeys = ["header.connected", "popover.notPlaying", "popover.openMusic", "welcome.start", "settings.copyDiagnostics"]
        for table in TranslationProviders.all where table.code != "en" {
            for key in coreKeys {
                XCTAssertNotEqual(table.strings[key], english[key], "\(table.code).\(key) is still English")
            }
        }
    }

    func testEveryLanguageHasDistinctTranslationsFromEnglish() {
        // A language should not be a copy of English: most values must differ.
        for table in TranslationProviders.all where table.code != "en" {
            let shared = table.strings.filter { key, value in english[key] == value }.count
            XCTAssertLessThan(shared, 25, "\(table.code) shares \(shared) strings with English")
        }
    }
}

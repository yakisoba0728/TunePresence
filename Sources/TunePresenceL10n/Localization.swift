import Foundation

/// Languages supported by the app. Raw values are stable codes persisted in `UserDefaults`.
public enum AppLanguage: String, CaseIterable, Codable, Identifiable, Sendable {
    case system
    case english = "en"
    case korean = "ko"
    case japanese = "ja"
    case chineseSimplified = "zh-Hans"
    case chineseTraditional = "zh-Hant"
    case spanish = "es"
    case french = "fr"
    case german = "de"
    case portugueseBrazil = "pt-BR"
    case italian = "it"
    case russian = "ru"
    case ukrainian = "uk"
    case polish = "pl"
    case dutch = "nl"
    case swedish = "sv"
    case turkish = "tr"
    case arabic = "ar"
    case hindi = "hi"
    case indonesian = "id"
    case vietnamese = "vi"
    case thai = "th"

    public var id: String { rawValue }

    /// Name shown in the language picker, written in the language itself.
    public var nativeName: String {
        switch self {
        case .system: return ""
        case .english: return "English"
        case .korean: return "한국어"
        case .japanese: return "日本語"
        case .chineseSimplified: return "简体中文"
        case .chineseTraditional: return "繁體中文"
        case .spanish: return "Español"
        case .french: return "Français"
        case .german: return "Deutsch"
        case .portugueseBrazil: return "Português (Brasil)"
        case .italian: return "Italiano"
        case .russian: return "Русский"
        case .ukrainian: return "Українська"
        case .polish: return "Polski"
        case .dutch: return "Nederlands"
        case .swedish: return "Svenska"
        case .turkish: return "Türkçe"
        case .arabic: return "العربية"
        case .hindi: return "हिन्दी"
        case .indonesian: return "Bahasa Indonesia"
        case .vietnamese: return "Tiếng Việt"
        case .thai: return "ไทย"
        }
    }

    /// Whether the language is written right-to-left.
    public var isRightToLeft: Bool { self == .arabic }
}

/// A language's string table.
struct TranslationTable: Sendable {
    let code: String
    let strings: [String: String]
}

/// All translation tables. New languages only need to be added here and in `AppLanguage`.
enum TranslationProviders {
    /// Runtime lookups initialize only the chosen language, plus English for a missing key.
    static func strings(for language: AppLanguage) -> [String: String] {
        switch language {
        case .system: return strings(for: L10n.systemLanguage())
        case .english: return EnglishStrings.strings
        case .korean: return KoreanStrings.strings
        case .japanese: return JapaneseStrings.strings
        case .chineseSimplified: return ChineseSimplifiedStrings.strings
        case .chineseTraditional: return ChineseTraditionalStrings.strings
        case .spanish: return SpanishStrings.strings
        case .french: return FrenchStrings.strings
        case .german: return GermanStrings.strings
        case .portugueseBrazil: return PortugueseBrazilStrings.strings
        case .italian: return ItalianStrings.strings
        case .russian: return RussianStrings.strings
        case .ukrainian: return UkrainianStrings.strings
        case .polish: return PolishStrings.strings
        case .dutch: return DutchStrings.strings
        case .swedish: return SwedishStrings.strings
        case .turkish: return TurkishStrings.strings
        case .arabic: return ArabicStrings.strings
        case .hindi: return HindiStrings.strings
        case .indonesian: return IndonesianStrings.strings
        case .vietnamese: return VietnameseStrings.strings
        case .thai: return ThaiStrings.strings
        }
    }

    static let all: [TranslationTable] = AppLanguage.allCases.filter { $0 != .system }.map {
        TranslationTable(code: $0.rawValue, strings: strings(for: $0))
    }

    static let tablesByCode: [String: [String: String]] = {
        var result: [String: [String: String]] = [:]
        for table in all { result[table.code] = table.strings }
        return result
    }()
}

/// Localization helper: resolves the active language and looks up strings with English fallback.
public struct L10n {
    public let language: AppLanguage

    /// Resolve once for a view render instead of querying the OS for each label.
    public let resolved: AppLanguage

    public init(language: AppLanguage) {
        self.language = language
        self.resolved = language == .system ? Self.systemLanguage() : language
    }

    /// Returns the localized string for `key`, falling back to English and then the key itself.
    public func t(_ key: String) -> String {
        if let value = TranslationProviders.strings(for: resolved)[key], !value.isEmpty { return value }
        if let value = EnglishStrings.strings[key] { return value }
        return key
    }

    /// Picks the best supported language for the user's preferred languages.
    public static func systemLanguage() -> AppLanguage {
        for identifier in Locale.preferredLanguages {
            if let match = language(forIdentifier: identifier) { return match }
        }
        return .english
    }

    /// Maps a BCP-47 identifier such as `zh-Hant-TW` or `pt-BR` to a supported language.
    public static func language(forIdentifier identifier: String) -> AppLanguage? {
        let tags = identifier.lowercased().split(whereSeparator: { $0 == "-" || $0 == "_" })
        guard let base = tags.first else { return nil }
        if base == "zh" {
            if tags.contains("hans") { return .chineseSimplified }
            if tags.contains("hant") || tags.contains("tw") || tags.contains("hk") || tags.contains("mo") {
                return .chineseTraditional
            }
            return .chineseSimplified
        }
        if base == "pt" { return .portugueseBrazil }
        return AppLanguage.allCases.first { $0 != .system && $0.rawValue.lowercased() == base }
    }
}

import Foundation

enum AppLanguage: String {
    case english = "en"
    case korean = "ko"

    static func detect(from preferredLanguages: [String] = Locale.preferredLanguages) -> AppLanguage {
        guard let preferredLanguage = preferredLanguages.first else {
            return .english
        }

        let normalized = preferredLanguage
            .replacingOccurrences(of: "_", with: "-")
            .lowercased()
        return normalized == "ko" || normalized.hasPrefix("ko-") ? .korean : .english
    }

    var locale: Locale {
        Locale(identifier: rawValue)
    }
}

enum AppLocalization {
    static var languageOverrideForTesting: AppLanguage?

    static var language: AppLanguage {
        languageOverrideForTesting ?? AppLanguage.detect()
    }

    static func localized(_ key: String) -> String {
        bundle(for: language).localizedString(forKey: key, value: key, table: nil)
    }

    static func localized(_ key: String, _ arguments: CVarArg...) -> String {
        String(format: localized(key), locale: language.locale, arguments: arguments)
    }

    static func duration(_ value: TimeInterval, allowedUnits: [DurationUnit], zeroUnit: DurationUnit) -> String {
        let totalSeconds = max(0, Int(value.rounded()))
        let values: [DurationUnit: Int] = [
            .day: totalSeconds / 86_400,
            .hour: (totalSeconds % 86_400) / 3_600,
            .minute: (totalSeconds % 3_600) / 60,
            .second: totalSeconds % 60,
        ]

        let parts = allowedUnits.compactMap { unit -> String? in
            guard let value = values[unit], value > 0 else { return nil }
            return durationComponent(value, unit: unit)
        }

        guard !parts.isEmpty else {
            return durationComponent(0, unit: zeroUnit)
        }

        return parts.joined(separator: " ")
    }

    private static func durationComponent(_ value: Int, unit: DurationUnit) -> String {
        switch language {
        case .english:
            return "\(value)\(unit.englishSuffix)"
        case .korean:
            return "\(value)\(unit.koreanSuffix)"
        }
    }

    private static func bundle(for language: AppLanguage) -> Bundle {
        for candidate in [baseBundle, Bundle.main] {
            if let path = candidate.path(forResource: language.rawValue, ofType: "lproj"),
               let bundle = Bundle(path: path) {
                return bundle
            }
        }

        return baseBundle
    }

    private static let baseBundle = Bundle(for: AppLocalizationBundleToken.self)
}

enum DurationUnit: Hashable {
    case day
    case hour
    case minute
    case second

    var englishSuffix: String {
        switch self {
        case .day:
            return "d"
        case .hour:
            return "h"
        case .minute:
            return "m"
        case .second:
            return "s"
        }
    }

    var koreanSuffix: String {
        switch self {
        case .day:
            return "일"
        case .hour:
            return "시간"
        case .minute:
            return "분"
        case .second:
            return "초"
        }
    }
}

private final class AppLocalizationBundleToken {}

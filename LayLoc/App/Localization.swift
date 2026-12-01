// SPDX-License-Identifier: AGPL-3.0-only
// Copyright (C) 2026 LayLoc Contributors

import Foundation
import SwiftUI

public enum AppLanguage: String, CaseIterable, Codable, Identifiable, Sendable {
    case system
    case zhHans = "zh-Hans"
    case en

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .system: return L10n.tr("lang.system")
        case .zhHans: return "简体中文"
        case .en: return "English"
        }
    }
}

public enum AppAppearance: String, CaseIterable, Codable, Identifiable, Sendable {
    case system
    case light
    case dark

    public var id: String { rawValue }

    public var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }

    public var localizationKey: String {
        switch self {
        case .system: return "appearance.system"
        case .light: return "appearance.light"
        case .dark: return "appearance.dark"
        }
    }
}

public enum L10n {
    public static let languageDefaultsKey = "layloc.language"

    public static func currentBundle() -> Bundle {
        let pref = UserDefaults.standard.string(forKey: languageDefaultsKey)
        let code: String
        if pref == "zh-Hans" || pref == "en" {
            code = pref!
        } else {
            let sys = Bundle.main.preferredLocalizations.first ?? Locale.preferredLanguages.first ?? "en"
            code = sys.lowercased().hasPrefix("zh") ? "zh-Hans" : "en"
        }
        if let path = Bundle.main.path(forResource: code, ofType: "lproj"),
           let bundle = Bundle(path: path) {
            return bundle
        }
        return Bundle.main
    }

    public static func tr(_ key: String) -> String {
        currentBundle().localizedString(forKey: key, value: key, table: nil)
    }

    public static func tr(_ key: String, _ args: CVarArg...) -> String {
        String(format: tr(key), arguments: args)
    }
}

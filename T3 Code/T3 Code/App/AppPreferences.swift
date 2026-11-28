import Foundation
import SwiftUI
import UIKit

enum AppAppearance: String, CaseIterable, Identifiable {
    case system, light, dark

    var id: String { rawValue }

    var label: String {
        switch self {
        case .system: "跟随系统"
        case .light: "浅色"
        case .dark: "深色"
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}

/// Official T3 Mobile 2.4.0 theme palettes (T3 Code, T3 Chat, Grove, Ocean, Ember, Iris).
enum MobileThemeID: String, CaseIterable, Identifiable {
    case t3Code = "t3-code"
    case t3Chat = "t3-chat"
    case grove = "grove"
    case ocean = "ocean"
    case ember = "ember"
    case iris = "iris"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .t3Code: "T3 Code"
        case .t3Chat: "T3 Chat"
        case .grove: "Grove 森绿"
        case .ocean: "Ocean 海蓝"
        case .ember: "Ember 暖焰"
        case .iris: "Iris 鸢尾"
        }
    }

    var previewSwatches: (canvas: Color, accent: Color, surface: Color) {
        let p = T3ThemePalette.palette(for: self)
        return (
            Color(light: Color(hex: p.light.canvas), dark: Color(hex: p.dark.canvas)),
            Color(light: Color(hex: p.light.accent), dark: Color(hex: p.dark.accent)),
            Color(light: Color(hex: p.light.messageSurface), dark: Color(hex: p.dark.messageSurface))
        )
    }
}

enum AppAccent: String, CaseIterable, Identifiable {
    case blue, violet, green, orange, pink, teal

    var id: String { rawValue }

    var label: String {
        switch self {
        case .blue: "深空蓝"
        case .violet: "鸢尾紫"
        case .green: "森系绿"
        case .orange: "暖阳橙"
        case .pink: "品红粉"
        case .teal: "海湾青"
        }
    }

    var color: Color {
        switch self {
        case .blue:
            Color(light: Color(hex: "#1b4ed8"), dark: Color(hex: "#346bf1"))
        case .violet:
            Color(light: Color(hex: "#7253b9"), dark: Color(hex: "#9d7df2"))
        case .green:
            Color(light: Color(hex: "#1b7d50"), dark: Color(hex: "#69d69a"))
        case .orange:
            Color(light: Color(hex: "#ae552a"), dark: Color(hex: "#f09a64"))
        case .pink:
            Color(light: Color(hex: "#db2777"), dark: Color(hex: "#f099d8"))
        case .teal:
            Color(light: Color(hex: "#0f766e"), dark: Color(hex: "#5bd0d6"))
        }
    }

    static func color(for rawValue: String) -> Color {
        if let themeId = UserDefaults.standard.string(forKey: "mobileThemeId"),
           let theme = MobileThemeID(rawValue: themeId),
           theme != .t3Code {
            let p = T3ThemePalette.palette(for: theme)
            return Color(light: Color(hex: p.light.accent), dark: Color(hex: p.dark.accent))
        }
        return (AppAccent(rawValue: rawValue) ?? .blue).color
    }
}

enum MobileTabBarStyle: String, CaseIterable, Identifiable {
    case floating
    case docked

    var id: String { rawValue }

    var label: String {
        switch self {
        case .floating: "悬浮胶囊栏 (Android 2.4)"
        case .docked: "贴底标准栏"
        }
    }
}

enum WorkspaceTabItem: String, CaseIterable, Codable, Identifiable {
    case threads
    case pullRequests
    case issues
    case usage
    case settings

    var id: String { rawValue }

    var label: String {
        switch self {
        case .threads: "聊天"
        case .pullRequests: "拉取"
        case .issues: "议题"
        case .usage: "用量"
        case .settings: "设置"
        }
    }

    var systemImage: String {
        switch self {
        case .threads: "bubble.left.and.bubble.right"
        case .pullRequests: "arrow.triangle.pull"
        case .issues: "circle.dotted.circle"
        case .usage: "chart.bar.xaxis"
        case .settings: "gearshape"
        }
    }

    var activeSystemImage: String {
        switch self {
        case .threads: "bubble.left.and.bubble.right.fill"
        case .pullRequests: "arrow.triangle.pull"
        case .issues: "smallcircle.filled.circle"
        case .usage: "chart.bar.fill"
        case .settings: "gearshape.fill"
        }
    }

    static func enabledTabs(from storedCSV: String) -> [WorkspaceTabItem] {
        let parts = storedCSV.split(separator: ",").compactMap { WorkspaceTabItem(rawValue: String($0)) }
        var unique: [WorkspaceTabItem] = []
        for p in parts where !unique.contains(p) {
            unique.append(p)
        }
        if !unique.contains(.threads) { unique.insert(.threads, at: 0) }
        if !unique.contains(.settings) { unique.append(.settings) }
        return unique
    }

    static let defaultCSV = "threads,pullRequests,issues,usage,settings"
}

enum TranscriptDensity: String, CaseIterable, Identifiable {
    case compact, comfortable

    var id: String { rawValue }

    var label: String {
        switch self {
        case .compact: "紧凑"
        case .comfortable: "舒适"
        }
    }
}

enum ComposerSize: String, CaseIterable, Identifiable {
    case compact, comfortable, expanded

    var id: String { rawValue }

    var label: String {
        switch self {
        case .compact: "紧凑"
        case .comfortable: "舒适"
        case .expanded: "加高"
        }
    }

    var maxLines: Int {
        switch self {
        case .compact: 3
        case .comfortable: 5
        case .expanded: 8
        }
    }
}

enum FavoriteModelsStore {
    private static let key = "favoriteModelIdentifiers"

    static func load() -> Set<String> {
        let list = UserDefaults.standard.stringArray(forKey: key) ?? []
        return Set(list)
    }

    static func toggle(_ id: String) -> Set<String> {
        var set = load()
        if set.contains(id) {
            set.remove(id)
        } else {
            set.insert(id)
        }
        UserDefaults.standard.set(Array(set).sorted(), forKey: key)
        return set
    }
}

extension UIApplication {
    static func dismissKeyboard() {
        shared.sendAction(#selector(UIResponder.resignFirstResponder),
                          to: nil,
                          from: nil,
                          for: nil)
    }
}

import SwiftUI
import UIKit

/// 应用外观皮肤。两套：白天（米白柔和）与夜晚（深灰绿）。
enum AppTheme: String, CaseIterable, Identifiable {
    case day
    case night

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .day: return "白天模式"
        case .night: return "夜晚模式"
        }
    }

    var isDark: Bool { self == .night }
}

/// 全局皮肤管理。颜色通过 Color+Theme 的 dynamic provider 实时读取这里，
/// 因此切换皮肤后只需让 SwiftUI 重建一次视图树即可全局生效。
final class ThemeManager: ObservableObject {
    static let shared = ThemeManager()

    private let storageKey = "app.appearance.theme.v1"

    @Published var current: AppTheme {
        didSet {
            guard oldValue != current else { return }
            UserDefaults.standard.set(current.rawValue, forKey: storageKey)
        }
    }

    private init() {
        let raw = UserDefaults.standard.string(forKey: storageKey)
        if let raw, let saved = AppTheme(rawValue: raw) {
            current = saved
        } else {
            // 首次启动：跟随系统深浅色
            current = UIScreen.main.traitCollection.userInterfaceStyle == .dark ? .night : .day
        }
    }

    var isNight: Bool { current == .night }

    /// 按系统深浅色自动选择皮肤（用于「跟随系统」）。
    func applySystemAppearance() {
        current = UIScreen.main.traitCollection.userInterfaceStyle == .dark ? .night : .day
    }
}

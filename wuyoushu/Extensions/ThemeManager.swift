import SwiftUI
import UIKit

/// 应用外观皮肤。当前提供两套：白天（米白柔和）与夜晚（深灰绿）。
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

    var summary: String {
        switch self {
        case .day: return "米白底 + 柔和绿，白天清爽"
        case .night: return "深灰绿底 + 低亮度绿，晚上不刺眼"
        }
    }

    var isDark: Bool { self == .night }
}

/// 全局皮肤管理。颜色本身通过 Color+Theme 的 dynamic provider 实时读取这里，
/// 所以切换皮肤后只需要让 SwiftUI 重建一次视图树即可全局生效。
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
        let raw = UserDefaults.standard.string(forKey: storageKey) ?? AppTheme.day.rawValue
        current = AppTheme(rawValue: raw) ?? .day
    }

    var isNight: Bool { current == .night }

    func select(_ theme: AppTheme) {
        guard theme != current else { return }
        current = theme
    }
}

// MARK: - 外观设置页

struct AppearanceSettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var theme = ThemeManager.shared

    var body: some View {
        NavigationView {
            ScrollView {
                VStack(spacing: 12) {
                    ForEach(AppTheme.allCases) { item in
                        optionRow(item)
                    }

                    Text("切换后立即生效，选择会自动保存。")
                        .font(.system(size: 12))
                        .foregroundStyle(Color.textTertiary)
                        .padding(.top, 6)
                }
                .padding(16)
            }
            .background(Color.appPageBackground.ignoresSafeArea())
            .navigationTitle("外观")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("完成") { dismiss() }
                        .foregroundStyle(Color.brandPrimary600)
                }
            }
        }
    }

    private func optionRow(_ item: AppTheme) -> some View {
        let selected = theme.current == item
        return Button {
            Haptics.selection()
            theme.select(item)
        } label: {
            HStack(spacing: 12) {
                swatch(for: item)

                VStack(alignment: .leading, spacing: 3) {
                    Text(item.displayName)
                        .font(.system(size: 15, weight: .semibold, design: .rounded))
                        .foregroundStyle(Color.textPrimary)
                    Text(item.summary)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Color.textSecondary)
                }

                Spacer()

                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(selected ? Color.brandPrimary500 : Color.textTertiary.opacity(0.5))
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(Color.appCardBackground)
                    .overlay(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .stroke(selected ? Color.brandPrimary500 : Color.borderSoft,
                                    lineWidth: selected ? 1.5 : 0.8)
                    )
            )
        }
        .buttonStyle(PressableButtonStyle(scale: 0.98))
    }

    private func swatch(for item: AppTheme) -> some View {
        let bg: Color = item == .day ? Color(hex: "F6F8F5") : Color(hex: "121715")
        let card: Color = item == .day ? Color(hex: "EAF3EA") : Color(hex: "1F2A24")
        let dot: Color = item == .day ? Color(hex: "5FB8A2") : Color(hex: "58C0A6")
        let line: Color = item == .day ? Color(hex: "232E29") : Color(hex: "ECF1ED")

        return RoundedRectangle(cornerRadius: 10, style: .continuous)
            .fill(bg)
            .frame(width: 46, height: 46)
            .overlay(
                VStack(alignment: .leading, spacing: 4) {
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(card)
                        .frame(width: 30, height: 14)
                    HStack(spacing: 3) {
                        Circle().fill(dot).frame(width: 6, height: 6)
                        RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                            .fill(line.opacity(0.55))
                            .frame(width: 20, height: 3)
                    }
                }
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(Color.borderSoft, lineWidth: 0.8)
            )
    }
}

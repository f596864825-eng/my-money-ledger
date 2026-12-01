import SwiftUI
import UIKit

enum AppAppearanceMode: String, CaseIterable {
    case system = "跟随系统"
    case light = "白天模式"
    case dark = "夜晚模式"

    var icon: String {
        switch self {
        case .system: return "circle.lefthalf.filled"
        case .light: return "sun.max.fill"
        case .dark: return "moon.fill"
        }
    }

    var subtitle: String {
        switch self {
        case .system: return "跟随 iPhone 的深色 / 浅色自动切换"
        case .light: return "米白底 + 柔和绿，白天清爽"
        case .dark: return "深灰绿底 + 低亮度绿，晚上不刺眼"
        }
    }

    var theme: AppTheme? {
        switch self {
        case .system: return nil
        case .light: return .day
        case .dark: return .night
        }
    }
}

@MainActor
final class AppearanceSettings: ObservableObject {
    @Published var appearanceMode: AppAppearanceMode {
        didSet {
            UserDefaults.standard.set(appearanceMode.rawValue, forKey: "appearanceMode")
            applyAppearance()
        }
    }

    init() {
        let saved = UserDefaults.standard.string(forKey: "appearanceMode") ?? AppAppearanceMode.system.rawValue
        self.appearanceMode = AppAppearanceMode(rawValue: saved) ?? .system
    }

    /// 同时驱动系统深浅色与本 App 的配色皮肤。
    func applyAppearance() {
        let desiredDark: Bool
        switch appearanceMode {
        case .system:
            desiredDark = UIScreen.main.traitCollection.userInterfaceStyle == .dark
        case .light:
            desiredDark = false
        case .dark:
            desiredDark = true
        }

        if let windowScene = UIApplication.shared.connectedScenes.first as? UIWindowScene,
           let window = windowScene.windows.first {
            switch appearanceMode {
            case .system:
                window.overrideUserInterfaceStyle = .unspecified
            case .light:
                window.overrideUserInterfaceStyle = .light
            case .dark:
                window.overrideUserInterfaceStyle = .dark
            }
        }

        ThemeManager.shared.followsSystem = (appearanceMode == .system)
        ThemeManager.shared.current = desiredDark ? .night : .day
    }
}

struct AppearanceSettingsView: View {
    @StateObject private var appearanceSettings = AppearanceSettings()

    var body: some View {
        ScrollView {
            VStack(spacing: 10) {
                ForEach(AppAppearanceMode.allCases, id: \.self) { mode in
                    modeRow(mode)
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
        .onAppear {
            appearanceSettings.applyAppearance()
        }
    }

    private func modeRow(_ mode: AppAppearanceMode) -> some View {
        let selected = appearanceSettings.appearanceMode == mode
        return Button {
            Haptics.selection()
            appearanceSettings.appearanceMode = mode
        } label: {
            HStack(spacing: 12) {
                Image(systemName: mode.icon)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(selected ? Color.white : Color.brandPrimary600)
                    .frame(width: 34, height: 34)
                    .background(
                        Circle().fill(selected ? Color.brandPrimary500 : Color.brandPrimary500.opacity(0.12))
                    )

                VStack(alignment: .leading, spacing: 3) {
                    Text(mode.rawValue)
                        .font(.system(size: 15, weight: .semibold, design: .rounded))
                        .foregroundStyle(Color.textPrimary)
                    Text(mode.subtitle)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Color.textSecondary)
                }

                Spacer()

                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(selected ? Color.brandPrimary500 : Color.textTertiary.opacity(0.5))
            }
            .padding(13)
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
}

#Preview {
    NavigationView {
        AppearanceSettingsView()
    }
}

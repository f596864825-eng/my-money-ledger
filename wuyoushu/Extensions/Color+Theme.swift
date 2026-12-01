import SwiftUI

extension Color {
    // MARK: - Adaptive Color Helper
    /// 根据当前界面深浅色返回颜色。
    /// 皮肤（白天/夜晚）由 ThemeManager 通过系统 colorScheme 驱动，
    /// 因此这里跟随 traits 解析，换肤时会自动重绘且不打断当前页面。
    static func adaptive(light: String, dark: String) -> Color {
        Color(UIColor { traits in
            traits.userInterfaceStyle == .dark
                ? UIColor(Color(hex: dark))
                : UIColor(Color(hex: light))
        })
    }

    // MARK: - Primary Colors
    static let primaryBlue = Color(hex: "007AFF")
    static let secondaryPurple = Color(hex: "5856D6")

    // MARK: - Semantic Colors
    static let profitGreen = adaptive(light: "56A98F", dark: "5CC0A2")
    static let warningOrange = adaptive(light: "D9A85C", dark: "E0B267")
    static let lossRed = adaptive(light: "DC7565", dark: "F08C7C")

    // MARK: - Text Colors
    static let textPrimary = adaptive(light: "232E29", dark: "ECF1ED")
    static let textSecondary = adaptive(light: "7A8883", dark: "9AA8A1")
    static let textTertiary = adaptive(light: "A7B2AC", dark: "6D7A74")
    static let textOnPrimary = Color.white

    // MARK: - Background Colors
    static let cardBackground = Color.appCardBackground
    static let secondaryCardBackground = Color.appCardMutedBackground

    // MARK: - Brand / Theme Tokens（白天：柔和绿；夜晚：低亮度绿）
    static let brandPrimary400 = adaptive(light: "8ACBB8", dark: "7FD3BC")
    static let brandPrimary500 = adaptive(light: "5FB8A2", dark: "58C0A6")
    static let brandPrimary600 = adaptive(light: "3F8F7B", dark: "7FD3BC")

    static let backgroundBase = adaptive(light: "F6F8F5", dark: "121715")
    static let backgroundSecondary = adaptive(light: "EEF3EE", dark: "191F1C")
    static let backgroundTinted = adaptive(light: "E6F0E8", dark: "1D2621")

    static let cardBase = adaptive(light: "FFFFFF", dark: "1B211E")
    static let cardElevated = adaptive(light: "FFFFFF", dark: "222925")

    static let borderSoft = adaptive(light: "ECF0EC", dark: "2A332E")
    static let borderMedium = adaptive(light: "DEE7E0", dark: "35403A")

    static let semanticSuccess = adaptive(light: "56A98F", dark: "5CC0A2")
    static let semanticWarning = adaptive(light: "D9A85C", dark: "E0B267")
    static let semanticDanger = adaptive(light: "DC7565", dark: "F08C7C")
    static let semanticInfo = adaptive(light: "6E9BC9", dark: "82AAD6")

    // MARK: - Bookkeeping Warm Theme (兼容旧命名)
    static let warmTeal = brandPrimary500
    static let warmTealDark = brandPrimary600
    static let warmTealLight = backgroundTinted
    static let warmYellow = semanticWarning
    static let warmYellowDark = adaptive(light: "C79A55", dark: "C89E4B")
    static let warmMint = adaptive(light: "EFF5F0", dark: "18211C")
    static let warmMintDark = adaptive(light: "CDE5DA", dark: "2E5B4E")
    static let warmCoral = semanticDanger

    // MARK: - Pastel Category Backgrounds
    static let pastelYellow = adaptive(light: "FBF6EC", dark: "2A261D")
    static let pastelPink = adaptive(light: "FBF2F2", dark: "2A2122")
    static let pastelGreen = adaptive(light: "EFF7F3", dark: "1A2623")
    static let pastelBlue = adaptive(light: "F1F6FB", dark: "1B232B")
    static let pastelPurple = adaptive(light: "F4EFFA", dark: "241F2B")
    static let pastelOrange = adaptive(light: "FBF4E8", dark: "2A241B")
    static let pastelTeal = adaptive(light: "EDF5F3", dark: "17201E")
    static let pastelRed = adaptive(light: "FBF1F2", dark: "2A2122")
    static let pastelCyan = adaptive(light: "EDF5FA", dark: "1B2229")
    static let pastelGray = adaptive(light: "F0F2F0", dark: "1A1F1D")

    static let categoryPastelColors: [Color] = [
        .pastelYellow, .pastelBlue, .pastelPink, .pastelGreen,
        .pastelPurple, .pastelOrange, .pastelTeal, .pastelRed,
        .pastelCyan, .pastelGray
    ]

    static func categoryPastelColor(at index: Int) -> Color {
        categoryPastelColors[index % categoryPastelColors.count]
    }

    // MARK: - Hero Gradient Colors（承载白色文字的深绿块）
    static let heroGradientTop = adaptive(light: "5FB8A2", dark: "2E7A66")
    static let heroGradientBottom = adaptive(light: "3F8F7B", dark: "235C4D")
    static let heroSurface = brandPrimary500
    static let homeHeroGradientTop = adaptive(light: "5FB8A2", dark: "2E7A66")
    static let homeHeroGradientBottom = adaptive(light: "3F8F7B", dark: "235C4D")

    // MARK: - Mint Card（浅绿卡片，承载深色文字）
    // MARK: - 主操作按钮（稳定、不刺眼，配白字）
    static let actionPrimary = adaptive(light: "3E8C79", dark: "3A8C76")
    static let actionPrimaryPressed = adaptive(light: "347864", dark: "317A66")

    static let mintCardTop = adaptive(light: "EAF3EA", dark: "1F2A24")
    static let mintCardBottom = adaptive(light: "DEEDE2", dark: "18211C")
    static let mintAccent = adaptive(light: "4E9C87", dark: "6FCDB2")
    static let mintAccentSoft = adaptive(light: "A8D6C7", dark: "2E5B4E")

    // MARK: - App Surface Colors
    static let appPageBackground = backgroundBase
    static let appCardBackground = cardBase
    static let appCardMutedBackground = backgroundSecondary
    static let statisticsCardBackground = cardBase
    static let surfaceElevated = cardElevated
    static let surfacePrimary = appPageBackground
    static let appTabBarBackground = adaptive(light: "FFFFFF", dark: "161C19")
    static let appTabBarBorder = adaptive(light: "EDF1ED", dark: "262F2A")
    static let appPillBackground = adaptive(light: "F0F5F1", dark: "232B27")

    // MARK: - Income / Expense Semantic
    static let expenseRed = semanticDanger
    static let incomeGreen = semanticSuccess
    static let neutralBlue = semanticInfo

    // MARK: - Receipt Paper
    static let receiptPaper = Color(hex: "FBFAF4")
    static let receiptText = Color(hex: "161616")

    // MARK: - Chart Colors (low saturation)
    static let chartColors: [Color] = [
        Color.adaptive(light: "5FB8A2", dark: "58C0A6"),
        Color.adaptive(light: "8ACBB8", dark: "7FD3BC"),
        Color.adaptive(light: "D9A85C", dark: "E0B267"),
        Color.adaptive(light: "DC7565", dark: "F08C7C"),
        Color.adaptive(light: "6E9BC9", dark: "82AAD6"),
        Color.adaptive(light: "8E86C0", dark: "A79EDC"),
        Color.adaptive(light: "8DBB94", dark: "9BCBA2"),
        Color.adaptive(light: "B0B4AC", dark: "8D938B")
    ]

    static func chartColor(at index: Int) -> Color {
        chartColors[index % chartColors.count]
    }

    // MARK: - Hex Initializer
    init(hex: String) {
        let hex = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: hex).scanHexInt64(&int)
        let a, r, g, b: UInt64
        switch hex.count {
        case 3: // RGB (12-bit)
            (a, r, g, b) = (255, (int >> 8) * 17, (int >> 4 & 0xF) * 17, (int & 0xF) * 17)
        case 6: // RGB (24-bit)
            (a, r, g, b) = (255, int >> 16, int >> 8 & 0xFF, int & 0xFF)
        case 8: // ARGB (32-bit)
            (a, r, g, b) = (int >> 24, int >> 16 & 0xFF, int >> 8 & 0xFF, int & 0xFF)
        default:
            (a, r, g, b) = (255, 0, 0, 0)
        }
        self.init(
            .sRGB,
            red: Double(r) / 255,
            green: Double(g) / 255,
            blue: Double(b) / 255,
            opacity: Double(a) / 255
        )
    }
}

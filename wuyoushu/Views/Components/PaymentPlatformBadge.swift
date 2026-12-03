import SwiftUI

/// 付款平台的「App 图标」徽标。
///
/// 原来微信和支付宝用的是 💚 / 💙 两颗心，一眼看不出是哪个 App。
/// 这里按各家图标的观感用矢量重画了一枚圆角方块：
///
///     微信   → 绿底 + 两只白色对话气泡
///     支付宝 → 蓝底 + 白色「支」
///     银行卡 → 灰蓝底 + 白色立柱
///     现金   → 琥珀底 + 白色「¥」
///
/// 为什么重画而不是打包官方图标：那几枚是各家的商标素材，直接塞进包里不合适。
/// 矢量重绘跟着系统走，任意尺寸都不糊，也不用担心缺 2x/3x 图。
struct PaymentPlatformBadge: View {
    let platform: PaymentPlatform
    var size: CGFloat = 18
    /// 放在彩色底上（比如选中的绿色胶囊）时打开，加一圈白边把徽标托出来。
    var showsRing: Bool = false

    private var cornerRadius: CGFloat { size * 0.26 }

    var body: some View {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .fill(
                LinearGradient(
                    colors: platform.badgeGradient,
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
            .frame(width: size, height: size)
            .overlay(glyph)
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .stroke(
                        Color.white.opacity(showsRing ? 0.8 : 0.16),
                        lineWidth: max(0.7, size * 0.045)
                    )
            )
            .accessibilityHidden(true)
    }

    @ViewBuilder
    private var glyph: some View {
        switch platform {
        case .wechat:
            Image(systemName: "bubble.left.and.bubble.right.fill")
                // 两只气泡本身很密，比例给小了会糊成一团白斑
                .font(.system(size: size * 0.62, weight: .semibold))
                .foregroundStyle(Color.white)
        case .alipay:
            Text("支")
                .font(.system(size: size * 0.60, weight: .bold, design: .rounded))
                .foregroundStyle(Color.white)
        case .bank:
            Image(systemName: "building.columns.fill")
                .font(.system(size: size * 0.48, weight: .semibold))
                .foregroundStyle(Color.white)
        case .cash:
            Text("¥")
                .font(.system(size: size * 0.60, weight: .bold, design: .rounded))
                .foregroundStyle(Color.white)
        }
    }
}

/// 付款来源列表里的一枚小图标：余额/零钱用平台徽标，其余仍用原来那枚 emoji。
///
/// 为什么要合并成一个组件：选择器、账单详情、统计三处都要「同一种图标」，
/// 各写各的迟早会走形，以后加一个平台又得改三遍。
struct PaymentMethodGlyph: View {
    let method: PaymentMethod
    var slot: CGFloat = 30

    var body: some View {
        Group {
            if method.tool == .balance {
                PaymentPlatformBadge(platform: method.platform, size: slot * 0.66)
            } else {
                Text(method.emoji)
                    .font(.system(size: slot * 0.53))
            }
        }
        .frame(width: slot, height: slot)
    }
}

extension PaymentPlatform {
    /// 徽标底色。刻意不跟白天/夜间皮肤走 —— 它模仿的是 App 图标的固定配色。
    var badgeGradient: [Color] {
        switch self {
        case .wechat:
            return [Color(hex: "37D06A"), Color(hex: "07A64A")]
        case .alipay:
            return [Color(hex: "4A9BFF"), Color(hex: "1677FF")]
        case .bank:
            return [Color(hex: "8C99AE"), Color(hex: "5A6880")]
        case .cash:
            return [Color(hex: "F5C044"), Color(hex: "D99B14")]
        }
    }
}

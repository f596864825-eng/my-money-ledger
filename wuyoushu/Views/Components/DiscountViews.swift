import SwiftUI

/// 金额文案小工具。统一两位小数，不想要 `¥15.0` 这种难看的东西。
enum DiscountFormat {
    static func money(_ value: Double) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.minimumFractionDigits = 2
        formatter.maximumFractionDigits = 2
        let text = formatter.string(from: NSNumber(value: value)) ?? String(format: "%.2f", value)
        return "¥" + text
    }

    /// 只到小数点后两位的纯数字，给输入框回填用
    static func plain(_ value: Double) -> String {
        if abs(value.rounded() - value) < 0.005 {
            return String(format: "%.0f", value)
        }
        return String(format: "%.2f", value)
    }

    static func parse(_ text: String) -> Double? {
        let cleaned = text
            .replacingOccurrences(of: ",", with: "")
            .replacingOccurrences(of: "¥", with: "")
            .trimmingCharacters(in: .whitespaces)
        guard !cleaned.isEmpty, let value = Double(cleaned), value > 0 else { return nil }
        return value.rounded(to: 2)
    }
}

/// 账单列表里那一行灰字：「原价 ¥15.00 省 ¥0.30」。
///
/// 没优惠的记录什么都不渲染，列表的密度和现在完全一样——
/// 不想要那种满屏都多一行空白的观感。
struct DiscountSubline: View {
    let transactionID: UUID
    /// 金额字号跟随宿主列表，首页和账单页的行高不一样
    var fontSize: CGFloat = 10

    @ObservedObject private var store = DiscountStore.shared

    var body: some View {
        if let record = store.record(for: transactionID), !record.isRefunded {
            HStack(spacing: 5) {
                Text("原价 " + DiscountFormat.money(record.originalAmount))
                    .foregroundStyle(Color.textTertiary)
                Text("省 " + DiscountFormat.money(record.discountAmount))
                    .foregroundStyle(Color.brandPrimary600)
            }
            .font(.system(size: fontSize, weight: .medium))
            .lineLimit(1)
        }
    }
}

/// 记账 / 账单详情里展开后的那一行：填优惠，旁边实时算出原价。
///
/// 只让用户填「优惠」一个数，不让他同时填原价和优惠——
/// 三个数字填两个就够了，填三个必然出现「15 − 0.3 ≠ 14.8」这种自相矛盾。
struct DiscountEditorRow: View {
    @Binding var discountText: String
    /// 当前实付金额（记账页是计算器算出来的，详情页是金额框里的）
    let paidAmount: Double?

    private var discount: Double? {
        DiscountFormat.parse(discountText)
    }

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "tag.fill")
                .font(.system(size: 11))
                .foregroundStyle(Color.brandPrimary500)

            Text("优惠")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Color.textSecondary)

            HStack(spacing: 1) {
                Text("¥")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.textSecondary)
                TextField("0.00", text: $discountText)
                    .keyboardType(.decimalPad)
                    .font(.system(size: 16, weight: .semibold, design: .rounded))
                    .foregroundStyle(Color.textPrimary)
                    .frame(width: 74, alignment: .leading)
                    .monospacedDigit()
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.appCardMutedBackground)
            )

            Spacer(minLength: 4)

            if let discount, let paid = paidAmount, paid > 0 {
                VStack(alignment: .trailing, spacing: 1) {
                    Text("原价 " + DiscountFormat.money(paid + discount))
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Color.textPrimary)
                    Text("省 \(Int((discount / max(paid + discount, 0.01) * 100).rounded()))%")
                        .font(.system(size: 10))
                        .foregroundStyle(Color.textTertiary)
                }
                .lineLimit(1)
            } else {
                Text("实付 + 优惠 = 原价")
                    .font(.system(size: 11))
                    .foregroundStyle(Color.textTertiary)
            }
        }
    }
}

/// 优惠页 / 账单详情里展示三条数字的紧凑排版：「原价 15.00 · 省 0.30 · 实付 14.70」
struct DiscountTriplet: View {
    let record: PurchaseDiscount
    var fontSize: CGFloat = 12

    var body: some View {
        HStack(spacing: 6) {
            part("原价", DiscountFormat.money(record.originalAmount), Color.textSecondary)
            dot
            part("省", DiscountFormat.money(record.discountAmount), Color.brandPrimary600)
            dot
            part("实付", DiscountFormat.money(record.paidAmount), Color.textPrimary)
        }
        .font(.system(size: fontSize, weight: .medium))
        .lineLimit(1)
    }

    private var dot: some View {
        Text("·")
            .font(.system(size: fontSize))
            .foregroundStyle(Color.textTertiary)
    }

    private func part(_ label: String, _ value: String, _ color: Color) -> some View {
        HStack(spacing: 2) {
            Text(label)
                .foregroundStyle(Color.textTertiary)
            Text(value)
                .foregroundStyle(color)
        }
    }
}

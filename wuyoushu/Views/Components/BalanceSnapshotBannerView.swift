import SwiftUI

/// 识别结果显示的一行。
struct BalanceSnapshotRow: Identifiable {
    let id = UUID()
    let label: String
    let newValueText: String
    let oldValueText: String?
    let deltaText: String?
}

/// 顶部「识别到余额」卡片的数据。
struct BalanceSnapshotData: Identifiable {
    let id = UUID()
    let rows: [BalanceSnapshotRow]
    let suggestions: [BalanceSnapshotSuggestion]

    /// 把解析结果转成可显示的行。旧值取自当前账户，用来让用户一眼看出差额。
    static func make(
        suggestions: [BalanceSnapshotSuggestion],
        store: MoneyAccountStore
    ) -> BalanceSnapshotData {
        let accounts = store.accounts
        // 最多列 4 条：卡片只是一张提示，不是列表页。
        // 这里截断，是为了让「看到的」和「采纳的」是同一批，不会出现
        // 界面上只显示 4 张卡、实际却改了 5 张的情况。
        let visible = Array(suggestions.prefix(4))
        let rows: [BalanceSnapshotRow] = visible.map { suggestion in
            switch suggestion.target {
            case .asset(let kind):
                let old = store.balance(for: kind)
                let new = suggestion.balance ?? old
                return BalanceSnapshotRow(
                    label: suggestion.label,
                    newValueText: money(new),
                    oldValueText: "当前 " + money(old),
                    deltaText: delta(new - old)
                )

            case .card(let id):
                let card = accounts.creditCards.first(where: { $0.id == id })
                let name = card?.name ?? suggestion.label
                if let owed = suggestion.owed {
                    let old = card?.owed ?? 0
                    return BalanceSnapshotRow(
                        label: "\(name) 本期应还",
                        newValueText: money(owed),
                        oldValueText: "当前 " + money(old),
                        deltaText: delta(owed - old)
                    )
                }
                // 只有账单日 / 额度时，用一行文字描述，不涉及金额
                var parts: [String] = []
                if let limit = suggestion.creditLimit {
                    parts.append("额度 " + money(limit))
                }
                if let billDay = suggestion.billDay {
                    parts.append("账单日 \(billDay) 号")
                }
                if let dueDay = suggestion.dueDay {
                    parts.append("还款日 \(dueDay) 号")
                }
                return BalanceSnapshotRow(
                    label: name,
                    newValueText: parts.isEmpty ? "无变化" : parts.joined(separator: " · "),
                    oldValueText: nil,
                    deltaText: nil
                )
            }
        }
        return BalanceSnapshotData(rows: rows, suggestions: visible)
    }

    private static func money(_ value: Double) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.minimumFractionDigits = 2
        formatter.maximumFractionDigits = 2
        let text = formatter.string(from: NSNumber(value: value)) ?? String(format: "%.2f", value)
        return "¥" + text
    }

    private static func delta(_ value: Double) -> String? {
        guard abs(value) >= 0.005 else { return "一致" }
        let sign = value > 0 ? "+" : "-"
        return "\(sign)\(money(abs(value)))"
    }
}

/// 识别到余额 / 信用卡信息时，从顶部滑出的确认卡片。
///
/// 这里刻意做成「先问再改」而不是直接写入：
/// 识别错了会把基准写歪，之后每一笔余额都跟着错，代价比多问一句大得多。
struct BalanceSnapshotBannerView: View {
    let data: BalanceSnapshotData
    let onApply: () -> Void
    let onDismiss: () -> Void

    @State private var appeared = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "wallet.pass.fill")
                    .font(.subheadline)
                    .foregroundColor(.brandPrimary500)
                Text("识别到余额")
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(.textPrimary)
                Spacer()
                Button(action: onDismiss) {
                    Image(systemName: "xmark")
                        .font(.caption.weight(.semibold))
                        .foregroundColor(.textSecondary)
                        .padding(6)
                }
                .buttonStyle(.plain)
            }

            ForEach(data.rows.prefix(4)) { row in
                VStack(alignment: .leading, spacing: 2) {
                    Text(row.label)
                        .font(.caption)
                        .foregroundColor(.textSecondary)
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(row.newValueText)
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundColor(.textPrimary)
                        if let old = row.oldValueText {
                            Text(old)
                                .font(.caption2)
                                .foregroundColor(.textSecondary)
                        }
                        if let delta = row.deltaText {
                            Text(delta)
                                .font(.caption2.weight(.medium))
                                .foregroundColor(.textSecondary)
                        }
                    }
                }
            }

            HStack(spacing: 10) {
                Button(action: onApply) {
                    Text(data.rows.count > 1 ? "全部采用" : "采用")
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                        .background(Color.brandPrimary500)
                        .cornerRadius(10)
                }
                .buttonStyle(.plain)

                Button(action: onDismiss) {
                    Text("忽略")
                        .font(.subheadline)
                        .foregroundColor(.textSecondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                        .background(Color.appCardMutedBackground)
                        .cornerRadius(10)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(Color.appCardBackground)
        .cornerRadius(14)
        .shadow(color: .black.opacity(0.12), radius: 10, y: 4)
        .padding(.horizontal, 12)
        .offset(y: appeared ? 0 : -20)
        .opacity(appeared ? 1 : 0)
        .onAppear {
            withAnimation(.easeOut(duration: 0.2)) { appeared = true }
        }
    }
}

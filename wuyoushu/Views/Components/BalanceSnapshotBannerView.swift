import SwiftUI
import UIKit

/// 识别结果显示的一行。
///
/// 金额行是**可编辑**的：OCR 偶尔会把 8 认成 3、把 .00 读成 .60，
/// 与其让用户「先忽略再手填」，不如让他就地把数字改对再采用。
/// 账单日 / 额度这类信息行只读。
struct BalanceSnapshotRow: Identifiable {
    let id = UUID()
    /// 对应 `BalanceSnapshotData.suggestions` 的下标，采用时按它写回
    let index: Int
    let label: String
    /// 识别出来的金额；nil 表示这行没有金额（只有账单日、额度之类的信息）
    let value: Double?
    /// 当前 App 里的旧值，用来算差额
    let oldValue: Double?
    /// 信息行展示的文字
    let infoText: String?

    var isEditable: Bool { value != nil }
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
        let rows: [BalanceSnapshotRow] = visible.enumerated().map { index, suggestion in
            switch suggestion.target {
            case .asset(let kind):
                let old = store.balance(for: kind)
                return BalanceSnapshotRow(
                    index: index,
                    label: suggestion.label,
                    value: suggestion.balance ?? old,
                    oldValue: old,
                    infoText: nil
                )

            case .card(let id):
                let card = accounts.creditCards.first(where: { $0.id == id })
                let name = card?.name ?? suggestion.label
                if let owed = suggestion.owed {
                    // 借呗的欠款不叫「本期应还」，叫「待还」更贴切
                    let suffix = card?.kind == .jiebei ? "待还" : "本期应还"
                    return BalanceSnapshotRow(
                        index: index,
                        label: "\(name) \(suffix)",
                        value: owed,
                        oldValue: card?.owed ?? 0,
                        infoText: nil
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
                    index: index,
                    label: name,
                    value: nil,
                    oldValue: nil,
                    infoText: parts.isEmpty ? "没有可更新的信息" : parts.joined(separator: " · ")
                )
            }
        }
        return BalanceSnapshotData(rows: rows, suggestions: visible)
    }

    static func money(_ value: Double) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.minimumFractionDigits = 2
        formatter.maximumFractionDigits = 2
        let text = formatter.string(from: NSNumber(value: value)) ?? String(format: "%.2f", value)
        return "¥" + text
    }

    static func delta(_ value: Double) -> String? {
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
    /// 采用。回传用户最终确认的金额，key 是行对应的 suggestion 下标。
    let onApply: ([Int: Double]) -> Void
    let onDismiss: () -> Void

    @State private var appeared = false
    /// 每行的输入草稿，key 是行 id。初始化时填入识别值。
    @State private var drafts: [UUID: String] = [:]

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

            ForEach(data.rows) { row in
                rowView(row)
            }

            HStack(spacing: 10) {
                Button(action: apply) {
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
            for row in data.rows where row.value != nil {
                drafts[row.id] = plainNumber(row.value ?? 0)
            }
        }
    }

    @ViewBuilder
    private func rowView(_ row: BalanceSnapshotRow) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Text(row.label)
                    .font(.caption)
                    .foregroundColor(.textSecondary)
                Spacer(minLength: 4)
                if let old = row.oldValue {
                    Text("原 " + BalanceSnapshotData.money(old))
                        .font(.caption2)
                        .foregroundColor(.textSecondary)
                }
            }

            if row.value != nil, row.isEditable {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    HStack(alignment: .firstTextBaseline, spacing: 2) {
                        Text("¥")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundColor(.textSecondary)
                        // 直接就在卡片里改：识别错一两个数字，不用重来
                        TextField("0.00", text: binding(for: row))
                            .keyboardType(.decimalPad)
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundColor(.textPrimary)
                            .frame(width: 110, alignment: .leading)
                    }
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(Color.appCardMutedBackground)
                    .cornerRadius(7)

                    if let old = row.oldValue, let current = currentValue(for: row) {
                        Text(BalanceSnapshotData.delta(current - old) ?? "")
                            .font(.caption2.weight(.semibold))
                            .foregroundColor(deltaColor(current - old))
                    }
                    Spacer(minLength: 0)
                }
            } else {
                Text(row.infoText ?? "")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func binding(for row: BalanceSnapshotRow) -> Binding<String> {
        Binding(
            get: { drafts[row.id] ?? plainNumber(row.value ?? 0) },
            set: { drafts[row.id] = $0 }
        )
    }

    private func currentValue(for row: BalanceSnapshotRow) -> Double? {
        guard let raw = drafts[row.id] else { return row.value }
        let cleaned = raw
            .replacingOccurrences(of: ",", with: "")
            .replacingOccurrences(of: "¥", with: "")
            .trimmingCharacters(in: .whitespaces)
        guard !cleaned.isEmpty else { return nil }
        return Double(cleaned)
    }

    private func deltaColor(_ value: Double) -> Color {
        abs(value) < 0.005 ? Color.textSecondary : Color.brandPrimary500
    }

    private func apply() {
        UIApplication.shared.sendAction(
            #selector(UIResponder.resignFirstResponder),
            to: nil, from: nil, for: nil
        )
        var edited: [Int: Double] = [:]
        for row in data.rows where row.isEditable {
            guard let value = currentValue(for: row), value >= 0 else { continue }
            edited[row.index] = value
        }
        onApply(edited)
    }

    private func plainNumber(_ value: Double) -> String {
        if abs(value.rounded() - value) < 0.005 {
            return String(format: "%.0f", value)
        }
        return String(format: "%.2f", value)
    }
}

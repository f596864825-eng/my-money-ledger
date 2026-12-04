import SwiftUI

/// 账户编辑页里的「最近校准」列表。
///
/// 截图识别把余额写成新基准时会留一条记录。识别错了（比如把零钱通当成零钱），
/// 在这里一键撤回就能把基准放回原样，不用去翻历史账单。
struct BalanceCalibrationSection: View {
    let target: BalanceCalibration.Target

    @State private var records: [BalanceCalibration] = []

    var body: some View {
        Section(
            header: Text("最近校准"),
            footer: Text("截图识别更新余额时会留下记录。识别错了可以在这里撤回，基准会恢复成原来的数字。")
        ) {
            if records.isEmpty {
                Text("暂无")
                    .font(.caption)
                    .foregroundStyle(Color.textSecondary)
            } else {
                ForEach(records) { record in
                    HStack(alignment: .center, spacing: 8) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(title(for: record))
                                .font(.footnote)
                                .foregroundStyle(Color.textPrimary)
                            Text(detail(for: record))
                                .font(.caption2)
                                .foregroundStyle(Color.textSecondary)
                        }
                        Spacer()
                        Button("撤销") {
                            MoneyAccountStore.shared.undo(record)
                            reload()
                        }
                        .font(.caption)
                        .foregroundStyle(Color.brandPrimary500)
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .onAppear { reload() }
    }

    private func reload() {
        records = Array(BalanceCalibrationStore.shared.records(for: target).prefix(3))
    }

    private func title(for record: BalanceCalibration) -> String {
        let field = record.field == .balance ? "余额" : "欠款"
        return "\(record.label) \(field)"
    }

    private func detail(for record: BalanceCalibration) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "M月d日"
        let day = formatter.string(from: record.date)
        return "\(day)  \(money(record.oldValue)) → \(money(record.newValue))"
    }

    private func money(_ value: Double) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.minimumFractionDigits = 2
        formatter.maximumFractionDigits = 2
        let text = formatter.string(from: NSNumber(value: value)) ?? String(format: "%.2f", value)
        return "¥" + text
    }
}

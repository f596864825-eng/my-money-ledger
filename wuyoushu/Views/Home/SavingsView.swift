import SwiftUI
import CoreData

/// 「这个月一共优惠了多少」的明细页。
///
/// 只做一件事：把每笔省下来的几毛钱攒成一个能看见的数字。
/// 首页那条细条点进来就是这里，所以页面自己带月份切换，
/// 不用回首页再点一次。
struct SavingsView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.managedObjectContext) private var viewContext

    @ObservedObject private var store = DiscountStore.shared

    @State private var month: Date = Date().startOfMonth
    @State private var lines: [SavingsLine] = []

    /// 一个月的一行。标题、图标这些来自账单，三个数字来自优惠表。
    private struct SavingsLine: Identifiable {
        let id: UUID
        let objectID: NSManagedObjectID
        let title: String
        let subtitle: String
        let emoji: String
        let categoryKey: String
        let record: PurchaseDiscount
    }

    private var monthTotal: Double {
        lines.reduce(0) { $0 + $1.record.discountAmount }.rounded(to: 2)
    }

    private var monthCount: Int { lines.count }

    private var averagePerLine: Double? {
        guard monthCount > 0 else { return nil }
        return (monthTotal / Double(monthCount)).rounded(to: 2)
    }

    private var isCurrentMonth: Bool {
        Calendar.current.isDate(month, equalTo: Date(), toGranularity: .month)
    }

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 14) {
                summaryCard
                monthSwitcher
                content
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 32)
        }
        .background(Color.appPageBackground.ignoresSafeArea())
        .navigationTitle("优惠记录")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button("完成") { dismiss() }
                    .font(.system(size: 15, weight: .semibold))
            }
        }
        .onAppear { reload() }
        .onChange(of: month) { _ in reload() }
        // 比对整个数组而不是 count：在详情页把某笔优惠金额改大，
        // 条数没变但数字变了，只看 count 会漏掉。
        .onChange(of: store.records) { _ in reload() }
    }

    // MARK: - 顶部汇总

    private var summaryCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "tag.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.brandPrimary600)
                Text(isCurrentMonth ? "本月已省" : "\(month.formatted(as: "M"))月已省")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Color.textSecondary)
                Spacer()
            }

            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text("¥")
                    .font(.system(size: 18, weight: .semibold, design: .rounded))
                    .foregroundStyle(Color.brandPrimary600)
                Text(DiscountFormat.plain(monthTotal))
                    .font(.system(size: 34, weight: .bold, design: .rounded))
                    .foregroundStyle(Color.textPrimary)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            }

            HStack(spacing: 6) {
                if monthCount > 0 {
                    Text("\(monthCount) 笔有优惠")
                    if let average = averagePerLine {
                        Text("·")
                        Text("平均每笔省 " + DiscountFormat.money(average))
                    }
                } else {
                    Text("这个月还没有记录到优惠")
                }
                Spacer()
            }
            .font(.system(size: 11))
            .foregroundStyle(Color.textTertiary)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color.appCardBackground)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Color.borderSoft, lineWidth: 0.8)
        )
    }

    // MARK: - 月份切换

    private var monthSwitcher: some View {
        HStack(spacing: 12) {
            Button {
                shiftMonth(-1)
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(Color.textSecondary)
                    .frame(width: 30, height: 30)
                    .background(Circle().fill(Color.appCardBackground))
            }
            .buttonStyle(.plain)

            Spacer()

            VStack(spacing: 1) {
                Text(month.formatted(as: "yyyy年M月"))
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Color.textPrimary)
                if !isCurrentMonth {
                    Button("回到本月") {
                        Haptics.selection()
                        month = Date().startOfMonth
                    }
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(Color.brandPrimary600)
                }
            }

            Spacer()

            Button {
                shiftMonth(1)
            } label: {
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(canGoForward ? Color.textSecondary : Color.textTertiary.opacity(0.4))
                    .frame(width: 30, height: 30)
                    .background(Circle().fill(Color.appCardBackground))
            }
            .buttonStyle(.plain)
            .disabled(!canGoForward)
        }
    }

    /// 不允许翻到未来：未来的月份不可能有已发生的优惠，翻过去只有空页
    private var canGoForward: Bool {
        month.startOfMonth < Date().startOfMonth
    }

    // MARK: - 明细

    @ViewBuilder
    private var content: some View {
        if lines.isEmpty {
            VStack(spacing: 8) {
                Image(systemName: "tag.slash")
                    .font(.system(size: 26, weight: .semibold))
                    .foregroundStyle(Color.textTertiary)
                Text("还没有优惠记录")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Color.textPrimary)
                Text("记账时点一下「有优惠」，或者截图识别账单，省下的钱会自动记在这里")
                    .font(.system(size: 12))
                    .foregroundStyle(Color.textSecondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 36)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(Color.appCardBackground)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(Color.borderSoft, lineWidth: 0.8)
            )
        } else {
            VStack(spacing: 0) {
                ForEach(Array(lines.enumerated()), id: \.element.id) { index, line in
                    NavigationLink(destination: BillDetailView(transactionID: line.objectID)) {
                        row(line)
                    }
                    .buttonStyle(.plain)

                    if index != lines.count - 1 {
                        Divider()
                            .background(Color.borderSoft)
                            .padding(.leading, 52)
                    }
                }
            }
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(Color.appCardBackground)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(Color.borderSoft, lineWidth: 0.8)
            )
        }
    }

    private func row(_ line: SavingsLine) -> some View {
        HStack(spacing: 10) {
            CategoryIconView(key: line.categoryKey, emoji: line.emoji, size: 15)
                .frame(width: 30, height: 30)
                .background(Circle().fill(Color.brandPrimary500.opacity(0.10)))

            VStack(alignment: .leading, spacing: 2) {
                Text(line.title)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(Color.textPrimary)
                    .lineLimit(1)
                Text(line.subtitle)
                    .font(.system(size: 10))
                    .foregroundStyle(Color.textTertiary)
                    .lineLimit(1)
            }

            Spacer(minLength: 6)

            VStack(alignment: .trailing, spacing: 2) {
                Text("省 " + DiscountFormat.money(line.record.discountAmount))
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Color.profitGreen)
                Text("原价 " + DiscountFormat.money(line.record.originalAmount))
                    .font(.system(size: 10))
                    .foregroundStyle(Color.textTertiary)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .contentShape(Rectangle())
    }

    // MARK: - 数据

    private func shiftMonth(_ delta: Int) {
        guard let next = Calendar.current.date(byAdding: .month, value: delta, to: month) else { return }
        if delta > 0 && !canGoForward { return }
        Haptics.selection()
        month = next.startOfMonth
    }

    private func reload() {
        let records = store.records(inMonthOf: month)
        guard !records.isEmpty else {
            lines = []
            return
        }

        let request: NSFetchRequest<BookkeepingTransaction> = BookkeepingTransaction.fetchRequest()
        request.predicate = NSPredicate(
            format: "date >= %@ AND date <= %@",
            month.startOfMonth as NSDate,
            month.endOfMonth as NSDate
        )
        let found = (try? viewContext.fetch(request)) ?? []
        var byID: [UUID: BookkeepingTransaction] = [:]
        for transaction in found {
            byID[transaction.id] = transaction
        }

        lines = records.compactMap { record in
            guard let transaction = byID[record.id] else { return nil }
            let merchant = transaction.merchantName?.trimmingCharacters(in: .whitespacesAndNewlines)
            let noteText = transaction.note?.trimmingCharacters(in: .whitespacesAndNewlines)
            let title = (merchant?.isEmpty == false ? merchant : nil)
                ?? (noteText?.isEmpty == false ? noteText : nil)
                ?? transaction.categoryName
            var parts = [transaction.date.formatted(as: "M月d日")]
            if !transaction.categoryName.isEmpty {
                parts.append(transaction.categoryName)
            }
            parts.append(record.source.displayName)
            if let label = record.label, !label.isEmpty {
                parts.append(label)
            }
            return SavingsLine(
                id: record.id,
                objectID: transaction.objectID,
                title: title,
                subtitle: parts.joined(separator: " · "),
                emoji: transaction.categoryEmoji,
                categoryKey: transaction.categoryKey,
                record: record
            )
        }
    }
}

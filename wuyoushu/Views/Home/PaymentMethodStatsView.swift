import SwiftUI
import CoreData

/// 「本月付款方式」：按月看每张卡、花呗、微信零钱各花了多少。
/// 信用卡按「哪张卡」合并——同一张卡有时微信付、有时支付宝付，但你要看的是这张卡一共刷了多少。
struct PaymentMethodStatsView: View {
    @Environment(\.dismiss) private var dismiss

    @FetchRequest(
        sortDescriptors: [NSSortDescriptor(keyPath: \BookkeepingTransaction.date, ascending: false)],
        animation: .default
    )
    private var allTransactions: FetchedResults<BookkeepingTransaction>

    @ObservedObject private var accountStore = MoneyAccountStore.shared

    @State private var selectedMonth: Date
    @State private var activeDetail: PaymentMethodAggregate?

    init(initialMonth: Date = Date()) {
        _selectedMonth = State(initialValue: initialMonth.startOfMonth)
    }

    private var screenWidth: CGFloat { UIScreen.main.bounds.width }
    private var pagePadding: CGFloat { Constants.Layout.pageHorizontalPadding(for: screenWidth) }
    private var isCurrentMonth: Bool { selectedMonth.startOfMonth == Date().startOfMonth }

    private static let monthFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "yyyy年M月"
        return formatter
    }()

    // MARK: - 数据

    private var monthTransactions: [BookkeepingTransaction] {
        let start = selectedMonth.startOfMonth
        let end = selectedMonth.endOfMonth
        return allTransactions.filter { $0.date >= start && $0.date <= end }
    }

    private var cardNamesByLast4: [String: String] {
        var map: [String: String] = [:]
        for card in accountStore.accounts.creditCards {
            if let last4 = card.last4, !card.name.isEmpty {
                map[last4] = card.name
            }
        }
        return map
    }

    private var aggregates: [PaymentMethodAggregate] {
        let entries = monthTransactions
            .filter { $0.contributesToExpense }
            .map { PaymentMethodAggregator.Entry(amount: $0.normalizedAmount, fundAccountKey: $0.fundAccountKey) }
        return PaymentMethodAggregator.aggregate(entries, cardNames: cardNamesByLast4)
    }

    private var totalExpense: Double {
        aggregates.reduce(0) { $0 + $1.amount }
    }

    // MARK: - Body

    var body: some View {
        VStack(spacing: 0) {
            navigationBar
            monthSwitcher

            let list = aggregates
            if list.isEmpty {
                EmptyStateView(
                    icon: "creditcard",
                    title: "这个月还没有支出",
                    message: isCurrentMonth
                        ? "记几笔再回来，就能看到每张卡各刷了多少。"
                        : "这个月没有支出记录，可以用上方箭头换个看。"
                )
                .padding(.top, 40)
                Spacer(minLength: 0)
            } else {
                content(list)
            }
        }
        .background(Color.appPageBackground.ignoresSafeArea())
        .navigationBarHidden(true)
        .sheet(item: $activeDetail) { detail in
            NavigationView {
                PaymentMethodDetailView(
                    title: detail.title,
                    month: selectedMonth,
                    groupKey: detail.key
                )
            }
            .navigationViewStyle(.stack)
        }
    }

    // MARK: - 顶部

    private var navigationBar: some View {
        HStack(spacing: 12) {
            Button {
                Haptics.selection()
                dismiss()
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(Color.textPrimary)
                    .frame(width: 36, height: 36)
                    .background(Circle().fill(Color.appCardBackground))
            }
            .buttonStyle(PressableButtonStyle(scale: 0.92))

            VStack(alignment: .leading, spacing: 1) {
                Text("本月付款方式")
                    .font(.system(size: 20, weight: .bold, design: .rounded))
                    .foregroundStyle(Color.textPrimary)
                Text(subtitleText)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Color.textTertiary)
            }

            Spacer()

            if !isCurrentMonth {
                Button {
                    Haptics.selection()
                    withAnimation(.easeInOut(duration: 0.18)) {
                        selectedMonth = Date().startOfMonth
                    }
                } label: {
                    Text("回到本月")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Color.brandPrimary600)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(Capsule().fill(Color.brandPrimary500.opacity(0.12)))
                }
                .buttonStyle(PressableButtonStyle(scale: 0.94))
            }
        }
        .padding(.horizontal, pagePadding)
        .padding(.top, 6)
        .padding(.bottom, 4)
    }

    private var subtitleText: String {
        let list = aggregates
        guard !list.isEmpty else { return "还没有支出" }
        let count = list.reduce(0) { $0 + $1.count }
        return "\(count) 笔支出 · \(list.count) 种付款方式"
    }

    private var monthSwitcher: some View {
        HStack(spacing: 0) {
            monthArrow(icon: "chevron.left", enabled: true) { shiftMonth(-1) }

            Text(Self.monthFormatter.string(from: selectedMonth))
                .font(.system(size: 17, weight: .bold, design: .rounded))
                .foregroundStyle(Color.textPrimary)
                .frame(maxWidth: .infinity)

            monthArrow(icon: "chevron.right", enabled: !isCurrentMonth) { shiftMonth(1) }
        }
        .padding(.horizontal, pagePadding)
        .padding(.vertical, 6)
    }

    private func monthArrow(icon: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button {
            guard enabled else { return }
            Haptics.selection()
            action()
        } label: {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(enabled ? Color.brandPrimary600 : Color.textTertiary.opacity(0.4))
                .frame(width: 40, height: 36)
                .background(Circle().fill(Color.appCardBackground))
                .opacity(enabled ? 1 : 0.5)
        }
        .buttonStyle(PressableButtonStyle(scale: 0.92))
        .disabled(!enabled)
    }

    // MARK: - 主体

    private func content(_ list: [PaymentMethodAggregate]) -> some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 12) {
                summaryCard(list)

                VStack(spacing: 0) {
                    ForEach(Array(list.enumerated()), id: \.element.id) { index, item in
                        Button {
                            Haptics.selection()
                            activeDetail = item
                        } label: {
                            row(item, maxAmount: list.first?.amount ?? 0)
                        }
                        .buttonStyle(PressableButtonStyle(scale: 0.99))

                        if index != list.count - 1 {
                            Divider()
                                .background(Color.borderSoft)
                                .padding(.leading, 54)
                        }
                    }
                }
                .padding(.vertical, 4)
                .dsCard(radius: DS.Radius.group)

                totalsLine(list)

                if missingLast4Count > 0, ungroupedCreditAmount(list) > 0 {
                    last4HintCard(list)
                }

                Text("只统计支出，转账和退款不算。付款方式来自账单截图里的「支付方式」那一行；没认出来就是「未记录付款方式」，可以点进账单单笔补上。")
                    .font(.system(size: 10.5))
                    .foregroundStyle(Color.textTertiary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 12)
            }
            .padding(.horizontal, pagePadding)
            .padding(.top, 6)
            .padding(.bottom, DS.Space.xxl)
        }
    }

    private func summaryCard(_ list: [PaymentMethodAggregate]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("这个月一共花了")
                .font(.system(size: 12))
                .foregroundStyle(Color.textSecondary)

            Text("¥" + money(totalExpense))
                .font(.system(size: 30, weight: .bold, design: .rounded))
                .foregroundStyle(Color.textPrimary)

            if let top = list.first {
                Text("花钱最多的是 \(top.title)，\(money(top.amount)) 元")
                    .font(.system(size: 12))
                    .foregroundStyle(Color.brandPrimary600)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: DS.Radius.group, style: .continuous)
                .fill(Color.appCardBackground)
        )
        .overlay(
            RoundedRectangle(cornerRadius: DS.Radius.group, style: .continuous)
                .stroke(Color.borderSoft, lineWidth: 0.8)
        )
    }

    private func row(_ item: PaymentMethodAggregate, maxAmount: Double) -> some View {
        let ratio = maxAmount > 0 ? max(min(item.amount / maxAmount, 1), 0) : 0

        return HStack(spacing: 12) {
            Group {
                if let platform = item.platform {
                    PaymentPlatformBadge(platform: platform, size: 22)
                } else {
                    Text(item.emoji)
                        .font(.system(size: 18))
                }
            }
            .frame(width: 34, height: 34)
            .background(Circle().fill(Color.appPillBackground))

            VStack(alignment: .leading, spacing: 4) {
                Text(item.title)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(Color.textPrimary)
                    .lineLimit(1)

                Text("\(item.count) 笔 · \(percentText(item.amount))")
                    .font(.system(size: 11))
                    .foregroundStyle(Color.textTertiary)

                if let breakdown = item.platformBreakdownText {
                    Text(breakdown)
                        .font(.system(size: 10.5))
                        .foregroundStyle(Color.textTertiary.opacity(0.9))
                        .lineLimit(1)
                }

                GeometryReader { proxy in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.borderSoft.opacity(0.5))
                        Capsule()
                            .fill(item.tool?.isLiability == true ? Color.expenseRed.opacity(0.75) : Color.brandPrimary500)
                            .frame(width: max(proxy.size.width * ratio, 2))
                    }
                }
                .frame(height: 3)
            }

            Spacer(minLength: 8)

            VStack(alignment: .trailing, spacing: 2) {
                Text("¥" + money(item.amount))
                    .font(.system(size: 14, weight: .semibold, design: .rounded))
                    .foregroundStyle(Color.textPrimary)
                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(Color.textTertiary)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .contentShape(Rectangle())
    }

    private func totalsLine(_ list: [PaymentMethodAggregate]) -> some View {
        let credit = list.filter { $0.tool == .credit }.reduce(0) { $0 + $1.amount }
        let huabei = list.filter { $0.tool == .huabei }.reduce(0) { $0 + $1.amount }
        let balance = list.filter { $0.tool == .balance }.reduce(0) { $0 + $1.amount }
        let debit = list.filter { $0.tool == .debit }.reduce(0) { $0 + $1.amount }
        let cash = list.filter { $0.tool == .cash }.reduce(0) { $0 + $1.amount }
        let unset = list.filter { $0.key == "unset" }.reduce(0) { $0 + $1.amount }

        return VStack(spacing: 8) {
            if credit > 0 {
                HStack {
                    Text("信用卡合计")
                    Spacer()
                    Text("¥" + money(credit))
                        .foregroundStyle(Color.expenseRed)
                }
            }
            if huabei > 0 {
                HStack {
                    Text("花呗")
                    Spacer()
                    Text("¥" + money(huabei))
                        .foregroundStyle(Color.expenseRed)
                }
            }
            if balance > 0 {
                HStack {
                    Text("零钱 / 余额")
                    Spacer()
                    Text("¥" + money(balance))
                        .foregroundStyle(Color.textSecondary)
                }
            }
            if debit > 0 {
                HStack {
                    Text("储蓄卡")
                    Spacer()
                    Text("¥" + money(debit))
                        .foregroundStyle(Color.textSecondary)
                }
            }
            if cash > 0 {
                HStack {
                    Text("现金")
                    Spacer()
                    Text("¥" + money(cash))
                        .foregroundStyle(Color.textSecondary)
                }
            }
            if unset > 0 {
                HStack {
                    Text("未记录付款方式")
                    Spacer()
                    Text("¥" + money(unset))
                        .foregroundStyle(Color.textSecondary)
                }
            }
        }
        .font(.system(size: 12))
        .foregroundStyle(Color.textSecondary)
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .dsCard(radius: DS.Radius.group)
    }

    private var missingLast4Count: Int {
        PaymentMethod.cardsMissingLast4(accountStore.accounts.creditCards).count
    }

    /// 落在「信用卡（没尾号）」这一组的金额
    private func ungroupedCreditAmount(_ list: [PaymentMethodAggregate]) -> Double {
        list.filter { $0.key == "credit|unknown" }.reduce(0) { $0 + $1.amount }
    }

    private func last4HintCard(_ list: [PaymentMethodAggregate]) -> some View {
        let amountText = String(format: "%.2f", ungroupedCreditAmount(list))
        return HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.circle")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Color.semanticWarning)
            Text("有 \(missingLast4Count) 张卡还没填尾号，本月 ¥\(amountText) 的信用卡消费没法归到具体哪张。到首页点开那张卡，把「卡号后四位」补上就行。")
                .font(.system(size: 11))
                .foregroundStyle(Color.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.semanticWarning.opacity(0.1))
        )
    }

    // MARK: - 工具

    private func shiftMonth(_ delta: Int) {
        guard let next = Calendar.current.date(byAdding: .month, value: delta, to: selectedMonth) else { return }
        let start = next.startOfMonth
        guard start <= Date().startOfMonth else { return }
        withAnimation(.easeInOut(duration: 0.18)) {
            selectedMonth = start
        }
    }

    private func money(_ value: Double) -> String {
        String(format: "%.2f", value)
    }

    private func percentText(_ amount: Double) -> String {
        guard totalExpense > 0 else { return "0%" }
        return String(format: "%.0f%%", amount / totalExpense * 100)
    }
}

// MARK: - 单个付款方式的明细

private struct PaymentMethodDetailView: View {
    let title: String
    let month: Date
    let groupKey: String

    @Environment(\.dismiss) private var dismiss

    @FetchRequest(
        sortDescriptors: [NSSortDescriptor(keyPath: \BookkeepingTransaction.date, ascending: false)],
        animation: .default
    )
    private var allTransactions: FetchedResults<BookkeepingTransaction>

    private var rows: [BookkeepingTransaction] {
        let start = month.startOfMonth
        let end = month.endOfMonth
        return allTransactions.filter { tx in
            guard tx.date >= start, tx.date <= end, tx.contributesToExpense else { return false }
            let key = PaymentMethod.fromStorage(tx.fundAccountKey)?.groupKey ?? "unset"
            return key == groupKey
        }
    }

    private var total: Double {
        rows.reduce(0) { $0 + $1.normalizedAmount }
    }

    private static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "M月d日"
        return formatter
    }()

    var body: some View {
        List {
            Section {
                HStack {
                    Text("共 \(rows.count) 笔")
                    Spacer()
                    Text("¥" + String(format: "%.2f", total))
                        .font(.system(size: 15, weight: .semibold, design: .rounded))
                        .foregroundStyle(Color.expenseRed)
                }
                .font(.system(size: 13))
            }

            Section {
                ForEach(rows, id: \.id) { tx in
                    HStack(spacing: 10) {
                        Text(tx.categoryEmoji)
                            .font(.system(size: 16))
                            .frame(width: 26)

                        VStack(alignment: .leading, spacing: 2) {
                            Text(tx.categoryName)
                                .font(.system(size: 14))
                            HStack(spacing: 4) {
                                Text(Self.dayFormatter.string(from: tx.date))
                                if let note = tx.note, !note.isEmpty {
                                    Text("· \(note)")
                                        .lineLimit(1)
                                }
                            }
                            .font(.system(size: 11))
                            .foregroundStyle(Color.textTertiary)
                        }

                        Spacer()

                        Text("¥" + String(format: "%.2f", tx.normalizedAmount))
                            .font(.system(size: 14, weight: .medium, design: .rounded))
                    }
                    .padding(.vertical, 2)
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarLeading) {
                Button("关闭") { dismiss() }
            }
        }
    }
}

import SwiftUI
import CoreData

/// 「往日明细」：按月份回看历史记账。
/// 首页只显示最近 6 条，这个页面可以一直往前翻，按月 → 按日分组，点某一条可进详情修改/删除。
struct MoneyHistoryView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.managedObjectContext) private var viewContext

    @FetchRequest(
        sortDescriptors: [NSSortDescriptor(keyPath: \BookkeepingTransaction.date, ascending: false)],
        animation: .default
    )
    private var allTransactions: FetchedResults<BookkeepingTransaction>

    @State private var selectedMonth: Date
    @State private var activeSheet: HistorySheet? = nil
    @State private var deletedBill: DeletedBill?
    @State private var saveErrorMessage: String?
    /// 列表里同一时间只允许滑开一行
    @State private var openSwipeRowID: UUID?

    /// 从统计页进来时，直接定位到统计页正在看的那个月。
    init(initialMonth: Date = Date()) {
        _selectedMonth = State(initialValue: initialMonth.startOfMonth)
    }

    /// 刚被滑掉的账单，用来弹「撤销」。
    private struct DeletedBill: Identifiable {
        let id = UUID()
        let title: String
        let snapshot: BillSnapshot
    }

    /// iOS 15 上同一视图多个 .sheet 会互相抢占，收成一个路由。
    private enum HistorySheet: Identifiable {
        case monthPicker
        case detail(NSManagedObjectID)

        var id: String {
            switch self {
            case .monthPicker:
                return "monthPicker"
            case .detail(let objectID):
                return "detail-" + objectID.uriRepresentation().absoluteString
            }
        }
    }

    private var screenWidth: CGFloat { UIScreen.main.bounds.width }
    private var pagePadding: CGFloat { Constants.Layout.pageHorizontalPadding(for: screenWidth) }

    // MARK: - 数据

    private var monthTransactions: [BookkeepingTransaction] {
        let start = selectedMonth.startOfMonth
        let end = selectedMonth.endOfMonth
        return allTransactions.filter { $0.date >= start && $0.date <= end }
    }

    private var monthIncome: Double {
        monthTransactions.filter(\.contributesToIncome).reduce(0) { $0 + $1.normalizedAmount }
    }

    private var monthExpense: Double {
        monthTransactions.filter(\.contributesToExpense).reduce(0) { $0 + $1.normalizedAmount }
    }

    private var monthNet: Double { monthIncome - monthExpense }

    private struct DayGroup: Identifiable {
        let date: Date
        let transactions: [BookkeepingTransaction]
        var id: Date { date }

        var income: Double {
            transactions.filter(\.contributesToIncome).reduce(0) { $0 + $1.normalizedAmount }
        }

        var expense: Double {
            transactions.filter(\.contributesToExpense).reduce(0) { $0 + $1.normalizedAmount }
        }
    }

    private var dayGroups: [DayGroup] {
        var map: [Date: [BookkeepingTransaction]] = [:]
        for tx in monthTransactions {
            map[tx.date.startOfDay, default: []].append(tx)
        }
        return map
            .map { key, value in
                DayGroup(
                    date: key,
                    transactions: value.sorted { $0.createdAt > $1.createdAt }
                )
            }
            .sorted { $0.date > $1.date }
    }

    /// 有记账记录的月份（用于月份选择面板）
    private var monthsWithRecords: [Date] {
        var set = Set<Date>()
        for tx in allTransactions {
            set.insert(tx.date.startOfMonth)
        }
        return set.sorted(by: >)
    }

    private var isCurrentMonth: Bool {
        selectedMonth.startOfMonth == Date().startOfMonth
    }

    // MARK: - Body

    var body: some View {
        VStack(spacing: 0) {
            navigationBar
            monthSwitcher
            summaryCard

            if dayGroups.isEmpty {
                EmptyStateView(
                    icon: "calendar.badge.clock",
                    title: "这个月还没有记账",
                    message: isCurrentMonth
                        ? "回到首页点「添加一条新记账」，记下第一笔。"
                        : "这个月没有记录，可以用上方箭头继续往前翻。"
                )
                .padding(.top, 40)
                Spacer(minLength: 0)
            } else {
                ScrollView(showsIndicators: false) {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        ForEach(dayGroups) { group in
                            dayCard(group)
                        }

                        Text("左滑删除 · 右滑编辑；往月的记录可以一直往前翻。")
                            .font(.system(size: 11))
                            .foregroundStyle(Color.textTertiary)
                            .frame(maxWidth: .infinity, alignment: .center)
                            .padding(.top, 4)
                    }
                    .padding(.horizontal, pagePadding)
                    .padding(.top, 12)
                    .padding(.bottom, DS.Space.xxl)
                }
            }
        }
        .background(Color.appPageBackground.ignoresSafeArea())
        .navigationBarHidden(true)
        .overlay(alignment: .bottom) {
            if let deletedBill {
                UndoToast(
                    message: "已删除「\(deletedBill.title)」",
                    action: { undoDelete(deletedBill) },
                    onExpire: {
                        if self.deletedBill?.id == deletedBill.id {
                            self.deletedBill = nil
                        }
                    }
                )
                .padding(.horizontal, pagePadding)
                .padding(.bottom, 22)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeInOut(duration: 0.2), value: deletedBill?.id)
        .persistenceSaveErrorAlert($saveErrorMessage)
        .sheet(item: $activeSheet) { sheet in
            switch sheet {
            case .monthPicker:
                MonthPickerSheet(
                    months: monthsWithRecords,
                    selected: selectedMonth,
                    onSelect: { month in
                        activeSheet = nil
                        selectedMonth = month.startOfMonth
                    },
                    onClose: { activeSheet = nil }
                )
            case .detail(let objectID):
                NavigationView {
                    BillDetailView(transactionID: objectID)
                }
            }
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
                Text("往日明细")
                    .font(.system(size: 20, weight: .bold, design: .rounded))
                    .foregroundStyle(Color.textPrimary)
                Text("共 \(allTransactions.count) 条记录")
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
                        .background(
                            Capsule().fill(Color.brandPrimary500.opacity(0.12))
                        )
                }
                .buttonStyle(PressableButtonStyle(scale: 0.94))
            }
        }
        .padding(.horizontal, pagePadding)
        .padding(.top, 6)
        .padding(.bottom, 4)
    }

    private var monthSwitcher: some View {
        HStack(spacing: 0) {
            monthArrow(icon: "chevron.left", enabled: true) { shiftMonth(-1) }

            Button {
                Haptics.selection()
                activeSheet = .monthPicker
            } label: {
                HStack(spacing: 6) {
                    Text(Self.monthFormatter.string(from: selectedMonth))
                        .font(.system(size: 17, weight: .bold, design: .rounded))
                        .foregroundStyle(Color.textPrimary)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(Color.textTertiary)
                }
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
            }
            .buttonStyle(PressableButtonStyle(scale: 0.96))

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
                .background(
                    Circle().fill(Color.appCardBackground)
                )
                .opacity(enabled ? 1 : 0.5)
        }
        .buttonStyle(PressableButtonStyle(scale: 0.92))
        .disabled(!enabled)
    }

    private var summaryCard: some View {
        HStack(spacing: 0) {
            summaryItem(title: "支出", value: monthExpense, color: Color.expenseRed)
            summaryDivider
            summaryItem(title: "收入", value: monthIncome, color: Color.incomeGreen)
            summaryDivider
            summaryItem(title: "结余", value: monthNet,
                        color: monthNet >= 0 ? Color.incomeGreen : Color.expenseRed,
                        signed: true)
        }
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity)
        .dsCard(radius: DS.Radius.group)
        .padding(.horizontal, pagePadding)
        .padding(.top, 2)
    }

    private var summaryDivider: some View {
        Rectangle()
            .fill(Color.borderSoft)
            .frame(width: 0.8, height: 26)
    }

    private func summaryItem(title: String, value: Double, color: Color, signed: Bool = false) -> some View {
        VStack(spacing: 3) {
            Text(title)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Color.textSecondary)
            Text(money(value, signed: signed))
                .font(.dsAmount(16, weight: .bold))
                .foregroundStyle(color)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: - 某一天

    private func dayCard(_ group: DayGroup) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Text(dayTitle(group.date))
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.textPrimary)
                Text("\(group.transactions.count) 笔")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(Color.textTertiary)

                Spacer()

                if group.expense > 0 {
                    Text("-\(money(group.expense))")
                        .font(.dsAmount(12, weight: .semibold))
                        .foregroundStyle(Color.expenseRed)
                }
                if group.income > 0 {
                    Text("+\(money(group.income))")
                        .font(.dsAmount(12, weight: .semibold))
                        .foregroundStyle(Color.incomeGreen)
                }
            }
            .padding(.horizontal, 14)
            .padding(.top, 12)
            .padding(.bottom, 8)

            ForEach(Array(group.transactions.enumerated()), id: \.element.id) { index, tx in
                SwipeActionRow(
                    rowID: tx.id,
                    openRowID: openSwipeRowID,
                    setOpenRowID: { openSwipeRowID = $0 },
                    leading: SwipeActionItem(
                        title: "编辑",
                        systemImage: "square.and.pencil",
                        tint: Color.brandPrimary600,
                        action: { openDetail(tx) }
                    ),
                    trailing: SwipeActionItem(
                        title: "删除",
                        systemImage: "trash",
                        tint: Color.expenseRed,
                        action: { delete(tx) }
                    ),
                    cornerRadius: 10
                ) {
                    VStack(spacing: 0) {
                        transactionRow(tx)
                            .contentShape(Rectangle())
                            .onTapGesture { openDetail(tx) }

                        if index != group.transactions.count - 1 {
                            Divider()
                                .background(Color.borderSoft)
                                .padding(.leading, 54)
                        }
                    }
                }
            }
            .padding(.bottom, 4)
        }
        .dsGroupCard()
    }

    private func transactionRow(_ tx: BookkeepingTransaction) -> some View {
        HStack(spacing: 12) {
            Text(tx.categoryEmoji)
                .font(.system(size: 15))
                .frame(width: 32, height: 32)
                .background(Circle().fill(Color.brandPrimary500.opacity(0.10)))

            VStack(alignment: .leading, spacing: 2) {
                Text(title(for: tx))
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(Color.textPrimary)
                    .lineLimit(1)

                HStack(spacing: 5) {
                    Text(tx.categoryName)
                        .font(.system(size: 11))
                        .foregroundStyle(Color.textTertiary)
                    if let fund = fundName(for: tx) {
                        Text("·")
                            .font(.system(size: 11))
                            .foregroundStyle(Color.textTertiary)
                        Text(fund)
                            .font(.system(size: 11))
                            .foregroundStyle(Color.textTertiary)
                    }
                }
                .lineLimit(1)

                // 有优惠的单子多一行「原价 ¥15.00 省 ¥0.30」，没有的不占高度
                DiscountSubline(transactionID: tx.id)
            }

            Spacer(minLength: 8)

            Text(tx.amountDisplayText)
                .font(.dsAmount(15, weight: .semibold))
                .foregroundStyle(
                    tx.kind == .income
                        ? Color.incomeGreen
                        : (tx.kind == .transfer ? Color.textSecondary : Color.expenseRed)
                )
                .lineLimit(1)

            Image(systemName: "chevron.right")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(Color.textTertiary.opacity(0.7))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .contentShape(Rectangle())
    }

    // MARK: - 工具

    private func openDetail(_ transaction: BookkeepingTransaction) {
        Haptics.selection()
        openSwipeRowID = nil
        activeSheet = .detail(transaction.objectID)
    }

    /// 列表里直接删除（右滑到底或点删除按钮），删完给 5 秒撤销机会。
    private func delete(_ transaction: BookkeepingTransaction) {
        guard !transaction.isDeleted else { return }
        openSwipeRowID = nil
        let titleText = title(for: transaction)
        guard let snapshot = BillDeleter.delete(transaction, in: viewContext) else {
            saveErrorMessage = "删除失败，请重试。"
            return
        }
        Haptics.warning()
        deletedBill = DeletedBill(title: titleText, snapshot: snapshot)
    }

    private func undoDelete(_ bill: DeletedBill) {
        guard deletedBill?.id == bill.id else { return }
        deletedBill = nil

        if !BillDeleter.restore(bill.snapshot, in: viewContext) {
            saveErrorMessage = "撤销失败，请重新记一笔。"
            return
        }
        Haptics.success()
    }

    private func shiftMonth(_ delta: Int) {
        guard let newMonth = Calendar.current.date(byAdding: .month, value: delta, to: selectedMonth) else {
            return
        }
        let start = newMonth.startOfMonth
        guard start <= Date().startOfMonth else { return }
        withAnimation(.easeInOut(duration: 0.18)) {
            selectedMonth = start
        }
    }

    private func title(for tx: BookkeepingTransaction) -> String {
        let note = (tx.note ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !note.isEmpty { return note }
        let merchant = (tx.merchantName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !merchant.isEmpty { return merchant }
        return tx.categoryName
    }

    private func fundName(for tx: BookkeepingTransaction) -> String? {
        guard let key = tx.fundAccountKey, let fund = FundAccount.find(key: key) else { return nil }
        return fund.name
    }

    private func dayTitle(_ date: Date) -> String {
        if date.isToday { return "今天" }
        if let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: Date().startOfDay),
           date.startOfDay == yesterday {
            return "昨天"
        }
        return Self.dayFormatter.string(from: date)
    }

    private func money(_ value: Double, signed: Bool = false) -> String {
        if signed {
            return String(format: "%@¥%.2f", value < 0 ? "-" : "", abs(value))
        }
        return String(format: "¥%.2f", abs(value))
    }

    private static let monthFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "yyyy年M月"
        return f
    }()

    private static let dayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "M月d日 EEEE"
        return f
    }()
}

// MARK: - 月份选择

private struct MonthPickerSheet: View {
    let months: [Date]
    let selected: Date
    let onSelect: (Date) -> Void
    let onClose: () -> Void

    /// 有记录的月份 + 最近 24 个月，去重后倒序
    private var options: [Date] {
        var set = Set<Date>(months)
        let now = Date().startOfMonth
        for offset in 0..<24 {
            if let month = Calendar.current.date(byAdding: .month, value: -offset, to: now) {
                set.insert(month.startOfMonth)
            }
        }
        return set.sorted(by: >)
    }

    var body: some View {
        NavigationView {
            List {
                ForEach(options, id: \.self) { month in
                    Button {
                        onSelect(month)
                    } label: {
                        HStack {
                            Text(Self.formatter.string(from: month))
                                .font(.system(size: 15, weight: .medium))
                                .foregroundStyle(Color.textPrimary)
                            Spacer()
                            if month.startOfMonth == selected.startOfMonth {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 13, weight: .bold))
                                    .foregroundStyle(Color.brandPrimary600)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                }
            }
            .listStyle(.plain)
            .navigationTitle("选择月份")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("关闭") { onClose() }
                        .foregroundStyle(Color.brandPrimary600)
                }
            }
        }
    }

    private static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "yyyy年M月"
        return f
    }()
}

#Preview {
    NavigationView {
        MoneyHistoryView()
    }
    .environment(\.managedObjectContext, PersistenceController.preview.container.viewContext)
}

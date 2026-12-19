import Foundation
import CoreData
import Combine

/// 首页「最近记账」用的轻量快照，避免视图直接持有 NSManagedObject。
struct RecentTransactionItem: Identifiable {
    let id: UUID
    /// 用来点进详情 / 滑动删除时定位这条记录
    let objectID: NSManagedObjectID
    let title: String
    let emoji: String
    /// 用来渲染线条图标；老的 emoji 仍作为兜底
    let categoryKey: String
    let dateText: String
    /// 付款方式，例如「微信·招行信用卡(1234)」；没记就是 nil
    let paymentText: String?
    let amountText: String
    let isIncome: Bool
    let isTransfer: Bool
}

/// 首页财务总览的数据源：把「账户余额/信用卡欠款」与「收支流水」合并，
/// 一屏给出净资产、可用现金、账户清单、本月/累计结余。
@MainActor
final class FinanceOverviewViewModel: ObservableObject {
    @Published var netWorth: Double = 0
    @Published var spendableCash: Double = 0
    @Published var totalDebt: Double = 0
    @Published var monthIncome: Double = 0
    @Published var monthExpense: Double = 0
    @Published var monthNet: Double = 0
    @Published var cumulativeNet: Double = 0
    @Published var accounts: MoneyAccounts = .default
    @Published var recentTransactions: [RecentTransactionItem] = []
    /// 全部流水的轻量快照，供「今天还能花多少」这类诊断算法使用
    @Published var snapshots: [EntrySnapshot] = []
    /// 本月预算合计（没设就是 0）
    @Published var monthlyBudgetTotal: Double = 0

    private var cancellables = Set<AnyCancellable>()

    init() {
        MoneyAccountStore.shared.changed
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.refreshAccounts() }
            .store(in: &cancellables)

        // 记账、删除、导入后 CoreData 会保存；保存后立刻重算本月/累计收支与最近流水，
        // 不依赖 onAppear，避免从「记一笔」返回首页时数字还是旧的。
        NotificationCenter.default
            .publisher(for: .NSManagedObjectContextDidSave)
            .receive(on: DispatchQueue.main)
            .debounce(for: .milliseconds(150), scheduler: DispatchQueue.main)
            .sink { [weak self] _ in self?.reloadFromStore() }
            .store(in: &cancellables)

        refreshAccounts()
    }

    /// 用主上下文的当前数据重算收支。
    private func reloadFromStore() {
        loadTransactions(from: PersistenceController.shared.container.viewContext)
    }

    private func refreshAccounts() {
        let a = MoneyAccountStore.shared.accounts
        accounts = a
        netWorth = a.netWorth
        spendableCash = a.spendableCash
        totalDebt = a.totalDebt
    }

    /// 从 CoreData 读取本月与累计收支。账户余额由用户手动维护（填当前实际余额），
    /// 这里的收支统计与账户余额相互独立，避免重复计算。
    func loadTransactions(from context: NSManagedObjectContext) {
        let now = Date()
        let startOfMonth = now.startOfMonth
        let endOfMonth = now.endOfMonth

        let allRequest: NSFetchRequest<BookkeepingTransaction> = BookkeepingTransaction.fetchRequest()
        do {
            let all = try context.fetch(allRequest)
            cumulativeNet = all.reduce(0) { $0 + $1.signedAmount }

            let monthTx = all.filter { $0.date >= startOfMonth && $0.date <= endOfMonth }
            monthIncome = monthTx.filter(\.contributesToIncome).reduce(0) { $0 + $1.normalizedAmount }
            monthExpense = monthTx.filter(\.contributesToExpense).reduce(0) { $0 + $1.normalizedAmount }
            monthNet = monthIncome - monthExpense

            // 诊断算法需要一份脱离 CoreData 的快照，顺带把本月预算一起取出来，
            // 首页那张「今天还能花」才能和记账页看到的是同一个口径。
            snapshots = all.map { EntrySnapshot(transaction: $0) }
            monthlyBudgetTotal = Self.budgetTotal(context: context, month: startOfMonth)

            // 最近记账：按发生日期倒序，同一天按创建时间倒序
            let recent = all
                .sorted { lhs, rhs in
                    if lhs.date == rhs.date { return lhs.createdAt > rhs.createdAt }
                    return lhs.date > rhs.date
                }
                .prefix(6)
            recentTransactions = recent.map { tx in
                let title = Self.displayTitle(for: tx)
                return RecentTransactionItem(
                    id: tx.id,
                    objectID: tx.objectID,
                    title: title,
                    emoji: tx.categoryEmoji,
                    categoryKey: tx.categoryKey,
                    dateText: Self.dateText(for: tx.date),
                    paymentText: FundAccount.displayName(forKey: tx.fundAccountKey),
                    amountText: tx.amountDisplayText,
                    isIncome: tx.kind == .income,
                    isTransfer: tx.kind == .transfer
                )
            }
        } catch {
            cumulativeNet = 0
            monthIncome = 0
            monthExpense = 0
            monthNet = 0
            recentTransactions = []
            snapshots = []
            monthlyBudgetTotal = 0
        }
    }

    private static func budgetTotal(context: NSManagedObjectContext, month: Date) -> Double {
        let request: NSFetchRequest<BudgetEntry> = BudgetEntry.fetchRequest()
        request.predicate = NSPredicate(format: "month == %@", month as NSDate)
        guard let entries = try? context.fetch(request) else { return 0 }
        return entries.reduce(0.0) { $0 + $1.monthlyAmount }
    }

    private static func displayTitle(for tx: BookkeepingTransaction) -> String {
        let note = (tx.note ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !note.isEmpty { return note }
        let merchant = (tx.merchantName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !merchant.isEmpty { return merchant }
        return tx.categoryName
    }

    private static func dateText(for date: Date) -> String {
        if date.isToday { return "今天 " + date.formatted(as: "HH:mm") }
        return date.formatted(as: "MM-dd HH:mm")
    }
}

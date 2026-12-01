import Foundation
import CoreData
import Combine

/// 首页财务总览的数据源：把「账户余额/信用卡欠款」与「收支流水」合并，
/// 一屏给出净资产、可用现金、账户清单、本月/累计结余。
final class FinanceOverviewViewModel: ObservableObject {
    @Published var netWorth: Double = 0
    @Published var spendableCash: Double = 0
    @Published var totalDebt: Double = 0
    @Published var monthIncome: Double = 0
    @Published var monthExpense: Double = 0
    @Published var monthNet: Double = 0
    @Published var cumulativeNet: Double = 0
    @Published var accounts: MoneyAccounts = .default

    private var cancellables = Set<AnyCancellable>()

    init() {
        MoneyAccountStore.shared.changed
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.refreshAccounts() }
            .store(in: &cancellables)

        // 记账、删除、导入后 CoreData 会保存；保存后立刻重算本月/累计收支，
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
        allRequest.sortDescriptors = nil
        do {
            let all = try context.fetch(allRequest)
            cumulativeNet = all.reduce(0) { $0 + $1.signedAmount }

            let monthTx = all.filter { $0.date >= startOfMonth && $0.date <= endOfMonth }
            monthIncome = monthTx.filter(\.contributesToIncome).reduce(0) { $0 + $1.normalizedAmount }
            monthExpense = monthTx.filter(\.contributesToExpense).reduce(0) { $0 + $1.normalizedAmount }
            monthNet = monthIncome - monthExpense
        } catch {
            cumulativeNet = 0
            monthIncome = 0
            monthExpense = 0
            monthNet = 0
        }
    }
}

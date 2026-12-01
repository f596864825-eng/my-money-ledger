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

    private var cancellable: AnyCancellable?

    init() {
        cancellable = MoneyAccountStore.shared.changed
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.refreshAccounts() }
        refreshAccounts()
    }

    private func refreshAccounts() {
        let a = MoneyAccountStore.shared.accounts
        accounts = a
        netWorth = a.netWorth
        spendableCash = a.spendableCash
        totalDebt = a.totalDebt
    }

    /// 从 CoreData 读取本月与累计收支。账户余额由用户手动维护（期初余额 + 自行调整），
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
        } catch {
            cumulativeNet = 0
            monthIncome = 0
            monthExpense = 0
            monthNet = 0
        }
    }
}

import Foundation
import Combine
import CoreData

/// 账户余额与信用卡欠款的本地存储。数据只存本机 UserDefaults，不上传任何服务器。
///
/// 余额的维护方式是「基准 + 重算」而不是「逐笔加减」：
/// 用户填一次余额就是设了一个基准点，之后每次 CoreData 保存都触发一次
/// `AccountLedger.recalculate`，把基准之后的流水重新折算一遍。
/// 因此删账、改金额、改付款方式都会自动纠正，不需要写回滚逻辑。
final class MoneyAccountStore: ObservableObject {
    static let shared = MoneyAccountStore()

    private let storageKey = "moneyAccounts.v1"
    @Published private(set) var accounts: MoneyAccounts

    /// 账户数据变化通知（供首页刷新）。用独立 subject 保证 in-place 修改结构体后也能收到通知。
    let changed = PassthroughSubject<Void, Never>()

    private var cancellables = Set<AnyCancellable>()
    /// 正在重算时忽略自己触发的通知，避免反复刷新
    private var isReconciling = false

    private init() {
        if let data = UserDefaults.standard.data(forKey: storageKey),
           let decoded = try? JSONDecoder().decode(MoneyAccounts.self, from: data) {
            accounts = decoded
        } else {
            accounts = .default
        }

        migrateIfNeeded()
        observeStoreChanges()
    }

    private func persist() {
        guard let data = try? JSONEncoder().encode(accounts) else { return }
        UserDefaults.standard.set(data, forKey: storageKey)
        // 结构体成员修改（accounts.assetBalances[k] = v）会先 get 再 set，
        // @Published 的 willSet 已经通知过 @ObservedObject 订阅者。
        // 这里只需要补一次 changed，让 FinanceOverviewViewModel 这类订阅者刷新。
        changed.send()
    }

    // MARK: - 老数据迁移

    /// 1.4.0 之前余额只有一个手填的数字。升级时把它当成「此刻的基准」，
    /// 之后记的账才在上面加减 —— 老账不追溯，否则升级瞬间余额会被历史流水冲掉。
    private func migrateIfNeeded() {
        guard accounts.schemaVersion < 2 else { return }

        let now = Date()
        for kind in MoneyAccountKind.allCases where !kind.isLiability {
            if accounts.assetAnchors[kind] == nil {
                accounts.assetAnchors[kind] = BalanceAnchor(
                    amount: accounts.assetBalances[kind] ?? 0,
                    date: now
                )
            }
        }
        for index in accounts.creditCards.indices {
            let card = accounts.creditCards[index]
            if card.kind == .debit {
                if card.balanceAnchor == nil {
                    accounts.creditCards[index].balanceAnchor = BalanceAnchor(amount: card.balance, date: now)
                }
            } else if card.owedAnchor == nil {
                accounts.creditCards[index].owedAnchor = BalanceAnchor(amount: card.owed, date: now)
            }
        }
        accounts.schemaVersion = 2
        persist()
    }

    // MARK: - 自动重算

    /// 任何一次 CoreData 保存（记账 / 改账 / 删账 / 导入）之后都重算一次余额。
    /// 这是「所有金额都得跟着变」的唯一入口，不依赖某个页面是否出现在屏幕上。
    private func observeStoreChanges() {
        NotificationCenter.default
            .publisher(for: .NSManagedObjectContextDidSave)
            .receive(on: DispatchQueue.main)
            .debounce(for: .milliseconds(120), scheduler: DispatchQueue.main)
            .sink { [weak self] _ in self?.reconcileFromMainContext() }
            .store(in: &cancellables)
    }

    func reconcileFromMainContext() {
        guard !isReconciling else { return }
        let context = PersistenceController.shared.container.viewContext
        reconcile(using: context)
    }

    /// 用给定上下文里的全部流水重算余额。没有实际变化就不写盘。
    func reconcile(using context: NSManagedObjectContext) {
        guard !isReconciling else { return }
        isReconciling = true
        defer { isReconciling = false }

        let request: NSFetchRequest<BookkeepingTransaction> = BookkeepingTransaction.fetchRequest()
        guard let transactions = try? context.fetch(request) else { return }

        var working = accounts
        let didChange = AccountLedger.recalculate(accounts: &working, transactions: transactions)
        guard didChange else { return }
        accounts = working
        persist()
    }

    // MARK: - 资产账户余额

    func balance(for kind: MoneyAccountKind) -> Double {
        // 储蓄卡没有单一余额，它等于各张卡的合计
        if kind == .debit { return accounts.debitTotal }
        return accounts.assetBalances[kind] ?? 0
    }

    /// 用户手填余额：把此刻的数字设成新基准，之后的流水在这个基准上加减。
    func setBalance(_ value: Double, for kind: MoneyAccountKind) {
        accounts.assetAnchors[kind] = BalanceAnchor(amount: value)
        accounts.assetBalances[kind] = value
        persist()
    }

    /// 按收支调整账户余额（收入加、支出减）。保留给旧调用点，实际以重算为准。
    func adjustBalance(for kind: MoneyAccountKind, by signedAmount: Double) {
        let current = accounts.assetBalances[kind] ?? 0
        accounts.assetBalances[kind] = current + signedAmount
        persist()
    }

    // MARK: - 信用卡

    func addCreditCard(_ card: CreditCard) {
        var newCard = card
        let now = Date()
        if card.kind == .debit {
            if newCard.balanceAnchor == nil {
                newCard.balanceAnchor = BalanceAnchor(amount: card.balance, date: now)
            }
        } else if newCard.owedAnchor == nil {
            newCard.owedAnchor = BalanceAnchor(amount: card.owed, date: now)
        }
        accounts.creditCards.append(newCard)
        persist()
    }

    /// 更新卡片信息。
    ///
    /// 只改名字、额度、还款日时不能动基准，否则已经积累的流水会白算；
    /// 用户在编辑页改了「当前欠款 / 当前余额」，才把那个值当成新基准。
    func updateCreditCard(_ card: CreditCard) {
        guard let idx = accounts.creditCards.firstIndex(where: { $0.id == card.id }) else { return }
        var updated = card
        let old = accounts.creditCards[idx]

        if updated.kind == .debit {
            let anchorAmount = updated.balanceAnchor?.amount ?? old.balanceAnchor?.amount ?? old.balance
            if abs(anchorAmount - updated.balance) > 0.005 {
                updated.balanceAnchor = BalanceAnchor(amount: updated.balance)
            } else {
                updated.balanceAnchor = old.balanceAnchor
                updated.balance = old.balance
            }
            updated.owed = 0
        } else {
            let anchorAmount = updated.owedAnchor?.amount ?? old.owedAnchor?.amount ?? old.owed
            if abs(anchorAmount - updated.owed) > 0.005 {
                updated.owedAnchor = BalanceAnchor(amount: updated.owed)
            } else {
                updated.owedAnchor = old.owedAnchor
                updated.owed = old.owed
            }
            updated.balance = 0
        }

        accounts.creditCards[idx] = updated
        persist()
    }

    func removeCreditCard(id: UUID) {
        accounts.creditCards.removeAll { $0.id == id }
        accounts.repayments.removeAll { $0.cardID == id }
        persist()
    }

    /// 还款：欠款减少，同时从指定账户扣钱。
    ///
    /// 只改两个数字是留不下痕迹的 —— 用户既查不到这笔还款，也没法撤销。
    /// 所以记一条 `CreditCardRepayment`，重算时两边一起扣，
    /// 删掉这条记录两边自动还原。
    func recordRepayment(cardID: UUID, amount: Double, sourceKey: String?) {
        guard amount > 0 else { return }
        accounts.repayments.append(
            CreditCardRepayment(cardID: cardID, amount: amount, sourceKey: sourceKey)
        )
        persist()
        reconcileFromMainContext()
    }

    func removeRepayment(id: UUID) {
        accounts.repayments.removeAll { $0.id == id }
        persist()
        reconcileFromMainContext()
    }

    /// 这张卡这个月的还款合计，卡片上用来提示。
    func repaymentTotal(cardID: UUID, in month: Date) -> Double {
        accounts.repayments
            .filter { $0.cardID == cardID && $0.date >= month.startOfMonth && $0.date <= month.endOfMonth }
            .reduce(0) { $0 + $1.amount }
    }

    /// 兼容旧入口：只减欠款、不给来源账户。
    /// 新界面走 `recordRepayment`，这个保留给历史调用点。
    func repay(cardID: UUID, amount: Double) {
        recordRepayment(cardID: cardID, amount: amount, sourceKey: nil)
    }

    /// 兼容旧入口：往欠款上加一笔。真正的记账会产生流水，
    /// 这个只在卡片编辑页的「手动加欠款」里用，会同时抬高基准。
    func charge(cardID: UUID, amount: Double) {
        guard let idx = accounts.creditCards.firstIndex(where: { $0.id == cardID }) else { return }
        let newOwed = accounts.creditCards[idx].owed + amount
        accounts.creditCards[idx].owed = newOwed
        accounts.creditCards[idx].owedAnchor = BalanceAnchor(amount: newOwed)
        persist()
    }

    // MARK: - 导入后对齐

    /// 把基准重置成「现在屏幕上显示的数字」。
    /// 批量导入历史账单后调用：导入进来的流水都落在新基准之前，所以余额不会被扣一遍。
    func resetAnchorsToCurrentDisplay() {
        let now = Date()
        for kind in MoneyAccountKind.allCases where !kind.isLiability {
            accounts.assetAnchors[kind] = BalanceAnchor(amount: accounts.assetBalances[kind] ?? 0, date: now)
        }
        for index in accounts.creditCards.indices {
            let card = accounts.creditCards[index]
            if card.kind == .debit {
                accounts.creditCards[index].balanceAnchor = BalanceAnchor(amount: card.balance, date: now)
            } else {
                accounts.creditCards[index].owedAnchor = BalanceAnchor(amount: card.owed, date: now)
            }
        }
        persist()
    }

    /// 导入结束：把余额还原成导入前的显示值，并把基准挪到此刻。
    ///
    /// 不能只调 `resetAnchorsToCurrentDisplay` —— 导入过程中 CoreData 会保存，
    /// 那次保存已经触发了重算，余额可能已经被导入的历史流水改过了。
    /// 所以先按导入前的快照还原数字，再把基准定在这个数字上。
    func freezeBalances(from snapshot: MoneyAccounts) {
        let now = Date()
        for kind in MoneyAccountKind.allCases where !kind.isLiability {
            let value = snapshot.assetBalances[kind] ?? 0
            accounts.assetBalances[kind] = value
            accounts.assetAnchors[kind] = BalanceAnchor(amount: value, date: now)
        }
        for index in accounts.creditCards.indices {
            let id = accounts.creditCards[index].id
            guard let old = snapshot.creditCards.first(where: { $0.id == id }) else { continue }
            if accounts.creditCards[index].kind == .debit {
                accounts.creditCards[index].balance = old.balance
                accounts.creditCards[index].balanceAnchor = BalanceAnchor(amount: old.balance, date: now)
            } else {
                accounts.creditCards[index].owed = old.owed
                accounts.creditCards[index].owedAnchor = BalanceAnchor(amount: old.owed, date: now)
            }
        }
        persist()
    }

    // MARK: - 重置

    func resetAll() {
        accounts = .default
        persist()
    }

    // MARK: - 备份 / 恢复

    /// 把账户余额和信用卡欠款打包成一个可导出的文件。
    static let backupFormatVersion = 1

    func exportBackupData() -> Data? {
        let envelope = MoneyBackupEnvelope(
            formatVersion: Self.backupFormatVersion,
            exportedAt: Date(),
            accounts: accounts
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .millisecondsSince1970
        return try? encoder.encode(envelope)
    }

    /// 从备份文件恢复账户数据。成功返回 true。
    @discardableResult
    func importBackupData(_ data: Data) -> Bool {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        guard let envelope = try? decoder.decode(MoneyBackupEnvelope.self, from: data),
              envelope.formatVersion == Self.backupFormatVersion else {
            return false
        }
        restoreAccounts(envelope.accounts)
        return true
    }

    /// 用快照整体替换账户数据（供备份恢复使用）。
    func restoreAccounts(_ snapshot: MoneyAccounts) {
        accounts = snapshot
        migrateIfNeeded()
        persist()
        reconcileFromMainContext()
    }
}

/// 账户数据备份文件格式。仅存本机，导出后由用户自己保管。
struct MoneyBackupEnvelope: Codable {
    let formatVersion: Int
    let exportedAt: Date
    let accounts: MoneyAccounts
}

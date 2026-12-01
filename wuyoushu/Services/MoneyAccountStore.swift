import Foundation
import Combine

/// 账户余额与信用卡欠款的本地存储。数据只存本机 UserDefaults，不上传任何服务器。
final class MoneyAccountStore: ObservableObject {
    static let shared = MoneyAccountStore()

    private let storageKey = "moneyAccounts.v1"
    @Published private(set) var accounts: MoneyAccounts

    /// 账户数据变化通知（供首页刷新）。用独立 subject 保证 in-place 修改结构体后也能收到通知。
    let changed = PassthroughSubject<Void, Never>()

    private init() {
        if let data = UserDefaults.standard.data(forKey: storageKey),
           let decoded = try? JSONDecoder().decode(MoneyAccounts.self, from: data) {
            accounts = decoded
        } else {
            accounts = .default
        }
    }

    private func persist() {
        guard let data = try? JSONEncoder().encode(accounts) else { return }
        UserDefaults.standard.set(data, forKey: storageKey)
        // 结构体成员修改（accounts.assetBalances[k] = v）会先 get 再 set，
        // @Published 的 willSet 已经通知过 @ObservedObject 订阅者。
        // 这里只需要补一次 changed，让 FinanceOverviewViewModel 这类订阅者刷新。
        changed.send()
    }

    // MARK: - 资产账户余额

    func balance(for kind: MoneyAccountKind) -> Double {
        accounts.assetBalances[kind] ?? 0
    }

    func setBalance(_ value: Double, for kind: MoneyAccountKind) {
        accounts.assetBalances[kind] = value
        persist()
    }

    /// 按收支调整账户余额（收入加、支出减）。amount 为带符号，正=收入，负=支出。
    func adjustBalance(for kind: MoneyAccountKind, by signedAmount: Double) {
        let current = accounts.assetBalances[kind] ?? 0
        accounts.assetBalances[kind] = current + signedAmount
        persist()
    }

    // MARK: - 信用卡

    func addCreditCard(_ card: CreditCard) {
        accounts.creditCards.append(card)
        persist()
    }

    func updateCreditCard(_ card: CreditCard) {
        guard let idx = accounts.creditCards.firstIndex(where: { $0.id == card.id }) else { return }
        accounts.creditCards[idx] = card
        persist()
    }

    func removeCreditCard(id: UUID) {
        accounts.creditCards.removeAll { $0.id == id }
        persist()
    }

    /// 还款：减少指定信用卡的欠款。还款金额记为正数。
    func repay(cardID: UUID, amount: Double) {
        guard let idx = accounts.creditCards.firstIndex(where: { $0.id == cardID }) else { return }
        accounts.creditCards[idx].owed = max(accounts.creditCards[idx].owed - amount, 0)
        persist()
    }

    /// 信用卡消费：增加欠款
    func charge(cardID: UUID, amount: Double) {
        guard let idx = accounts.creditCards.firstIndex(where: { $0.id == cardID }) else { return }
        accounts.creditCards[idx].owed += amount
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
        persist()
    }
}

/// 账户数据备份文件格式。仅存本机，导出后由用户自己保管。
struct MoneyBackupEnvelope: Codable {
    let formatVersion: Int
    let exportedAt: Date
    let accounts: MoneyAccounts
}

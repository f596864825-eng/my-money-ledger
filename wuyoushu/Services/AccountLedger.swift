import Foundation
import CoreData

/// 一笔钱实际落在哪个账户上。
enum LedgerAccount: Hashable {
    /// 现金 / 微信 / 支付宝
    case asset(MoneyAccountKind)
    /// 某一张卡（储蓄卡看余额，信用卡看欠款）
    case card(UUID)
}

/// 账户余额的计算中心。
///
/// 原则：余额不是「记一笔加一次」累加出来的，而是每次都用
/// **基准 + 基准之后属于这个账户的净流水** 重算一遍。
///
/// 这样做的好处是删账、改金额、改付款方式都不需要写回滚代码：
/// 账单变了，下一次重算自然就对。早期版本靠 `owed += amount` 这种写法，
/// 删一笔就永久多扣一次，账本会越用越偏。
enum AccountLedger {

    // MARK: - 账户归属

    /// 从流水里存的 `fundAccountKey` 解析出这笔钱从哪个账户出入。
    ///
    /// 关键约定：`wechat|debit|1234` 表示「用微信付款，但钱是那张招行储蓄卡出的」，
    /// 所以要扣那张卡，微信零钱不动。只有 `wechat|balance` 才扣微信余额。
    static func resolveAccount(
        fundAccountKey: String?,
        cards: [CreditCard]
    ) -> LedgerAccount? {
        guard let key = fundAccountKey?.trimmingCharacters(in: .whitespacesAndNewlines),
              !key.isEmpty else {
            return nil
        }

        // 老写法：只有一个账户名
        switch key {
        case "cash": return .asset(.cash)
        case "wechat": return .asset(.wechat)
        case "alipay": return .asset(.alipay)
        case "huabei": return huabeiCard(in: cards).map { .card($0.id) }
        case "credit": return onlyCard(of: .credit, in: cards).map { .card($0.id) }
        case "debit": return onlyCard(of: .debit, in: cards).map { .card($0.id) }
        default: break
        }

        guard let method = PaymentMethod.fromStorage(key) else { return nil }
        switch method.tool {
        case .cash:
            return .asset(.cash)
        case .balance:
            return .asset(method.platform == .wechat ? .wechat : .alipay)
        case .huabei:
            return huabeiCard(in: cards).map { .card($0.id) }
        case .credit, .debit:
            let expected: BankCardKind = method.tool == .debit ? .debit : .credit
            // 注意：这里必须用传进来的 cards 匹配，不能用 matchedCard() ——
            // 那个方法读的是全局单例，测试里和传入的卡表会不一致。
            if let cardID = method.cardID,
               let found = cards.first(where: { $0.id == cardID }) {
                return .card(found.id)
            }
            if let last4 = method.last4 {
                if let found = cards.first(where: { $0.last4 == last4 && $0.kind == expected }) {
                    return .card(found.id)
                }
                if let found = cards.first(where: { $0.last4 == last4 }) {
                    return .card(found.id)
                }
            }
            // 没填尾号又有多张同类卡时说不清是哪张。
            // 只有一张就必然是它，否则宁可不算，也不要随便扣到某张卡上。
            return onlyCard(of: expected, in: cards).map { .card($0.id) }
        }
    }

    private static func huabeiCard(in cards: [CreditCard]) -> CreditCard? {
        cards.first { $0.kind == .huabei }
    }

    private static func onlyCard(of kind: BankCardKind, in cards: [CreditCard]) -> CreditCard? {
        let matched = cards.filter { $0.kind == kind }
        return matched.count == 1 ? matched[0] : nil
    }

    // MARK: - 重算

    /// 重算时需要的流水字段。抽出来是为了能脱离 CoreData 做纯计算测试 ——
    /// 这类「一分钱对不上」的 bug，靠手工点很难发现。
    struct Entry {
        var amount: Double
        var kind: TransactionKind
        var date: Date
        var fundAccountKey: String?

        init(amount: Double, kind: TransactionKind, date: Date = Date(), fundAccountKey: String? = nil) {
            self.amount = amount
            self.kind = kind
            self.date = date
            self.fundAccountKey = fundAccountKey
        }

        init(_ transaction: BookkeepingTransaction) {
            self.init(
                amount: transaction.normalizedAmount,
                kind: transaction.kind,
                date: transaction.date,
                fundAccountKey: transaction.fundAccountKey
            )
        }

        var signedAmount: Double {
            switch kind {
            case .income: return abs(amount)
            case .expense: return -abs(amount)
            case .transfer: return 0
            }
        }
    }

    @discardableResult
    static func recalculate(
        accounts: inout MoneyAccounts,
        transactions: [BookkeepingTransaction]
    ) -> Bool {
        recalculate(accounts: &accounts, entries: transactions.map { Entry($0) })
    }

    /// 就地重算 `accounts` 里的所有余额与欠款。
    ///
    /// - Parameters:
    ///   - accounts: 会被就地修改（调用方负责持久化）
    ///   - entries: 全部流水
    /// - Returns: 是否产生了实际变化，没变就不用写盘
    @discardableResult
    static func recalculate(
        accounts: inout MoneyAccounts,
        entries: [Entry]
    ) -> Bool {
        let before = snapshotFingerprint(accounts)

        // 1) 基准时间：早于这个时间的流水已经反映在基准里了，不再重复计算
        var anchorDates: [LedgerAccount: Date] = [:]
        for kind in MoneyAccountKind.allCases {
            if let anchor = accounts.assetAnchors[kind] {
                anchorDates[.asset(kind)] = anchor.date
            }
        }
        for card in accounts.creditCards {
            let date = card.kind == .debit
                ? (card.balanceAnchor?.date ?? card.owedAnchor?.date)
                : (card.owedAnchor?.date ?? card.balanceAnchor?.date)
            anchorDates[.card(card.id)] = date ?? Date()
        }

        // 2) 累加净流水。资产账户：正数=钱变多；信用卡：正数=欠款变多。
        var assetFlows: [MoneyAccountKind: Double] = [:]
        var cardFlows: [UUID: Double] = [:]

        for tx in entries {
            // 转账不计收支，也不改任何账户余额（信用卡还款单独记在 repayments 里）
            guard tx.kind != .transfer else { continue }
            guard let account = resolveAccount(fundAccountKey: tx.fundAccountKey, cards: accounts.creditCards) else {
                continue
            }
            let anchor = anchorDates[account] ?? .distantPast
            guard tx.date > anchor else { continue }

            switch account {
            case .asset(let kind):
                assetFlows[kind, default: 0] += tx.signedAmount
            case .card(let id):
                // 统一按「资产方向」累加：正数=钱变多。
                // 储蓄卡是资产，支出直接减；信用卡是负债，写回时再取反成欠款。
                // （早期这里对所有卡都用减法，导致储蓄卡越花钱余额越多。）
                cardFlows[id, default: 0] += tx.signedAmount
            }
        }

        // 3) 还款：目标卡欠款减少，出款账户余额减少
        // 目标卡锚点与来源账户锚点必须独立判断，避免校准信用卡欠款或删卡后把来源账户的扣款回滚。
        var repaymentOut: [LedgerAccount: Double] = [:]
        for repayment in accounts.repayments {
            if accounts.creditCards.contains(where: { $0.id == repayment.cardID }) {
                let cardAnchor = anchorDates[.card(repayment.cardID)] ?? .distantPast
                if repayment.date > cardAnchor {
                    // 还款让目标卡欠款减少；按「资产方向」累加时就是欠款的反向，
                    // 写回信用卡时 owed = base - flow，所以这里加。
                    cardFlows[repayment.cardID, default: 0] += repayment.amount
                }
            }

            if let source = resolveAccount(fundAccountKey: repayment.sourceKey, cards: accounts.creditCards) {
                let sourceAnchor = anchorDates[source] ?? .distantPast
                if repayment.date > sourceAnchor {
                    switch source {
                    case .asset:
                        repaymentOut[source, default: 0] -= repayment.amount
                    case .card(let sourceID):
                        // 从储蓄卡还款：钱是从那张卡里出去的，必须扣那张卡。
                        // 拿信用卡还信用卡讲不通，忽略。
                        if accounts.creditCards.first(where: { $0.id == sourceID })?.kind == .debit {
                            cardFlows[sourceID, default: 0] -= repayment.amount
                        }
                    }
                }
            }
        }

        // 4) 先写卡片，再写账户 —— 储蓄卡的聚合值要用各卡算完的结果
        for index in accounts.creditCards.indices {
            let card = accounts.creditCards[index]
            let flow = cardFlows[card.id] ?? 0
            if card.kind == .debit {
                let base = card.balanceAnchor?.amount ?? card.balance
                accounts.creditCards[index].balance = rounded(base + flow)
                accounts.creditCards[index].owed = 0
            } else {
                let base = card.owedAnchor?.amount ?? card.owed
                // 负债方向相反：flow 为正说明钱变多，欠款就要减少。
                accounts.creditCards[index].owed = rounded(max(base - flow, 0))
                accounts.creditCards[index].balance = 0
            }
        }

        for kind in MoneyAccountKind.allCases where !kind.isLiability {
            if kind == .debit {
                // 储蓄卡没有独立余额：它必须等于各卡合计。
                // 这里同步一份到 assetBalances，是为了让「可用现金」「诊断页」这些
                // 直接读这个字段的地方也能拿到正确数字。
                accounts.assetBalances[.debit] = rounded(accounts.debitTotal)
                continue
            }
            let base = accounts.assetAnchors[kind]?.amount ?? accounts.assetBalances[kind] ?? 0
            let value = rounded(base + (assetFlows[kind] ?? 0) + (repaymentOut[.asset(kind)] ?? 0))
            accounts.assetBalances[kind] = value
        }

        return before != snapshotFingerprint(accounts)
    }

    /// 用来判断「重算前后有没有变化」，避免每次保存都写一遍 UserDefaults。
    private static func snapshotFingerprint(_ accounts: MoneyAccounts) -> String {
        var parts: [String] = []
        for kind in MoneyAccountKind.allCases.sorted(by: { $0.rawValue < $1.rawValue }) {
            parts.append("\(kind.rawValue)=\(accounts.assetBalances[kind] ?? 0)")
        }
        for card in accounts.creditCards.sorted(by: { $0.id.uuidString < $1.id.uuidString }) {
            parts.append("\(card.id.uuidString):\(card.balance):\(card.owed)")
        }
        return parts.joined(separator: "|")
    }

    private static func rounded(_ value: Double) -> Double {
        // 浮点累加会出现 4974.999999999 这种尾巴，统一收到分，同时消除 -0.0
        let r = (value * 100).rounded() / 100
        return r == 0 ? 0 : r
    }
}

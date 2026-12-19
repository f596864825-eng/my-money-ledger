import Foundation

/// 资金账户类型。资产类账户为正余额（你有多少钱），
/// 负债类账户（信用卡/花呗）为正欠款（你欠多少钱）。
enum MoneyAccountKind: String, Codable, CaseIterable, Identifiable {
    var id: String { rawValue }

    case cash
    case wechat
    case alipay
    case debit
    case creditCard
    case huabei

    var displayName: String {
        switch self {
        case .cash: return "现金"
        case .wechat: return "微信"
        case .alipay: return "支付宝"
        case .debit: return "储蓄卡"
        case .creditCard: return "信用卡"
        case .huabei: return "花呗"
        }
    }

    var icon: String {
        switch self {
        case .cash: return "banknote"
        case .wechat: return "message.circle.fill"
        case .alipay: return "a.circle.fill"
        case .debit: return "building.columns"
        case .creditCard: return "creditcard"
        case .huabei: return "flower.circle.fill"
        }
    }

    /// 是否为负债类账户（欠款）
    var isLiability: Bool {
        switch self {
        case .creditCard, .huabei: return true
        default: return false
        }
    }

    /// 是否计入"手头可用现金"
    var isSpendableCash: Bool {
        switch self {
        case .cash, .wechat, .alipay, .debit: return true
        default: return false
        }
    }
}

/// 一张卡是信用卡、储蓄卡、花呗还是借呗。
/// 付款来源要精确到「微信里哪张卡」，储蓄卡也得能录入、能带银行名和尾号，
/// 但它不是负债，不参与欠款和净资产扣减。
/// 花呗和借呗是负债（和信用卡一样有额度、欠款、还款日），但没有卡号，
/// 所以它们只出现在「信用卡 / 花呗 / 借呗」这一块，不进付款来源的卡列表。
enum BankCardKind: String, Codable, CaseIterable, Identifiable {
    case credit
    case debit
    case huabei
    /// 借呗：支付宝的现金借贷。欠的是钱，但既不是支付方式，也没有卡号。
    case jiebei

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .credit: return "信用卡"
        case .debit: return "储蓄卡"
        case .huabei: return "花呗"
        case .jiebei: return "借呗"
        }
    }

    var icon: String {
        switch self {
        case .credit: return "creditcard.fill"
        case .debit: return "building.columns.fill"
        case .huabei: return "yensign.circle.fill"
        case .jiebei: return "yensign.circle"
        }
    }

    /// 算不算负债：信用卡、花呗、借呗都算，储蓄卡不算。
    var isLiability: Bool { self != .debit }

    /// 有没有卡号：花呗和借呗没有实体卡，录尾号没有意义。
    var hasCardNumber: Bool { self == .credit || self == .debit }
}

/// 账户余额的「基准点」：用户在某一刻填的「这个账户现在有多少钱」。
///
/// 显示出来的余额不是靠每一笔记账去加减累加出来的，而是
/// 「基准 + 基准之后这个账户的净流水」算出来的。这样删一笔、改一笔、
/// 改付款方式，只要重算一次就回到正确数字，不需要写一套回滚逻辑。
struct BalanceAnchor: Codable, Hashable {
    var amount: Double
    var date: Date

    init(amount: Double, date: Date = Date()) {
        self.amount = amount
        self.date = date
    }
}

/// 信用卡还款记录。
///
/// CoreData 表结构是冻结的（加字段要迁移，有丢数据的风险），
/// 所以还款不写进账单表，单独存在本机账户数据里；
/// 重算余额时和流水一起参与，删掉这条还款两个账户都会自动还原。
struct CreditCardRepayment: Codable, Identifiable, Hashable {
    var id: UUID
    /// 还的是哪张卡
    var cardID: UUID
    /// 还款金额，正数
    var amount: Double
    var date: Date
    /// 钱从哪个账户出：cash / wechat / alipay / 具体某张储蓄卡
    var sourceKey: String?

    init(
        id: UUID = UUID(),
        cardID: UUID,
        amount: Double,
        date: Date = Date(),
        sourceKey: String? = nil
    ) {
        self.id = id
        self.cardID = cardID
        self.amount = max(amount, 0)
        self.date = date
        self.sourceKey = sourceKey
    }
}

/// 一张信用卡 / 储蓄卡 / 花呗的记录
struct CreditCard: Codable, Identifiable, Hashable {
    var id: UUID
    var name: String
    var limit: Double          // 额度（储蓄卡不用）
    var owed: Double           // 当前欠款（储蓄卡恒为 0，信用卡是算出来的显示值）
    /// 储蓄卡余额（信用卡恒为 0）。同样是由基准算出来的显示值。
    var balance: Double
    /// 储蓄卡余额基准：用户上次在卡片里填的那一刻有多少钱
    var balanceAnchor: BalanceAnchor?
    /// 信用卡 / 花呗欠款基准：用户上次填的欠款，之后的刷卡和还款在这里加减
    var owedAnchor: BalanceAnchor?
    var repaymentDay: Int      // 每月还款日 1-31（储蓄卡不用）
    /// 每月账单日 1-31。截图识别能读到就填上，读不到留空。
    /// 可选字段，老数据解出来是 nil，不需要做数据迁移。
    var billDay: Int?
    var note: String?
    /// 卡号后四位。截图识别靠它认出「这笔是哪张卡刷的」，没有也不影响其他功能。
    var last4: String?
    /// 信用卡 / 储蓄卡。老数据没有这个字段，一律按信用卡读。
    var kind: BankCardKind

    init(
        id: UUID = UUID(),
        name: String,
        limit: Double = 0,
        owed: Double = 0,
        balance: Double = 0,
        balanceAnchor: BalanceAnchor? = nil,
        owedAnchor: BalanceAnchor? = nil,
        repaymentDay: Int = 1,
        billDay: Int? = nil,
        note: String? = nil,
        last4: String? = nil,
        kind: BankCardKind = .credit
    ) {
        self.id = id
        self.name = name
        self.limit = limit
        self.owed = owed
        self.balance = balance
        self.balanceAnchor = balanceAnchor
        self.owedAnchor = owedAnchor
        self.repaymentDay = min(max(repaymentDay, 1), 31)
        self.billDay = billDay.map { min(max($0, 1), 31) }
        self.note = note
        self.last4 = PaymentMethod.normalizedLast4(last4)
        self.kind = kind
    }

    var isDebit: Bool { kind == .debit }
    var isHuabei: Bool { kind == .huabei }
    /// 信用卡和花呗都要算进欠款
    var isLiability: Bool { kind.isLiability }

    var availableLimit: Double {
        max(limit - owed, 0)
    }

    var usagePercent: Double {
        guard limit > 0 else { return 0 }
        return min(max(owed / limit, 0), 1)
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, limit, owed, balance, balanceAnchor, owedAnchor,
             repaymentDay, billDay, note, last4, kind
    }

    /// 合成的解码不会走 init，这里补一次还款日的范围修正，
    /// 避免备份文件里的 0 / 99 直接显示成「每月 0 日还款」。
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        limit = try c.decodeIfPresent(Double.self, forKey: .limit) ?? 0
        owed = try c.decodeIfPresent(Double.self, forKey: .owed) ?? 0
        balance = try c.decodeIfPresent(Double.self, forKey: .balance) ?? 0
        balanceAnchor = try c.decodeIfPresent(BalanceAnchor.self, forKey: .balanceAnchor)
        owedAnchor = try c.decodeIfPresent(BalanceAnchor.self, forKey: .owedAnchor)
        let rawDay = try c.decodeIfPresent(Int.self, forKey: .repaymentDay) ?? 1
        repaymentDay = min(max(rawDay, 1), 31)
        billDay = (try c.decodeIfPresent(Int.self, forKey: .billDay)).map { min(max($0, 1), 31) }
        note = try c.decodeIfPresent(String.self, forKey: .note)
        // 老备份里没有 last4，缺了就当没填，不要因此让整张卡解不出来
        last4 = PaymentMethod.normalizedLast4(try c.decodeIfPresent(String.self, forKey: .last4))
        // 老备份里也没有 kind，那时候只有信用卡；字段缺失或值不认识都退回信用卡
        kind = (try? c.decode(BankCardKind.self, forKey: .kind)) ?? .credit
    }
}

/// 资产类账户的余额
struct AssetBalance: Codable, Hashable {
    var kind: MoneyAccountKind
    var balance: Double
}

/// 全部账户数据的快照，持久化到 UserDefaults
struct MoneyAccounts: Codable {
    /// 数据结构版本。1 = 只有手填余额；2 = 余额由「基准 + 流水」算出来。
    /// 老数据解出来是 1，启动时补一次基准，之后就固定了。
    var schemaVersion: Int = 2
    /// 各资产账户的当前余额（显示值，由 AccountLedger 重算后写回）
    var assetBalances: [MoneyAccountKind: Double] = [:]
    /// 各资产账户的余额基准：用户上次填的那一刻有多少钱
    var assetAnchors: [MoneyAccountKind: BalanceAnchor] = [:]
    var creditCards: [CreditCard] = []
    /// 信用卡还款记录（不进 CoreData，重算时一起参与）
    var repayments: [CreditCardRepayment] = []

    private enum CodingKeys: String, CodingKey {
        case schemaVersion
        case assetBalances
        case assetAnchors
        case creditCards
        case repayments
    }

    init() {}

    /// 容错解码：早先版本把字典直接编码成扁平数组，这里两种形式都接受。
    /// 单条数据坏掉时只丢那一条，不再导致整份账户数据回退成 0。
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)

        var balances: [MoneyAccountKind: Double] = [:]
        if let decoded = try? c.decode([MoneyAccountKind: Double].self, forKey: .assetBalances) {
            balances = decoded
        } else if let raw = try? c.decode([String: Double].self, forKey: .assetBalances) {
            for (key, value) in raw {
                if let kind = MoneyAccountKind(rawValue: key) {
                    balances[kind] = value
                }
            }
        }
        assetBalances = balances

        var anchors: [MoneyAccountKind: BalanceAnchor] = [:]
        if let decoded = try? c.decode([MoneyAccountKind: BalanceAnchor].self, forKey: .assetAnchors) {
            anchors = decoded
        } else if let raw = try? c.decode([String: BalanceAnchor].self, forKey: .assetAnchors) {
            for (key, value) in raw {
                if let kind = MoneyAccountKind(rawValue: key) {
                    anchors[kind] = value
                }
            }
        }
        assetAnchors = anchors

        creditCards = (try? c.decode([CreditCard].self, forKey: .creditCards)) ?? []
        repayments = (try? c.decode([CreditCardRepayment].self, forKey: .repayments)) ?? []
        // 没有这个字段就是 1.4.0 之前的数据，迁移交给 MoneyAccountStore
        schemaVersion = (try? c.decode(Int.self, forKey: .schemaVersion)) ?? 1
    }

    // MARK: - 默认数据
    static var `default`: MoneyAccounts {
        var m = MoneyAccounts()
        for kind in MoneyAccountKind.allCases where !kind.isLiability {
            m.assetBalances[kind] = 0
            m.assetAnchors[kind] = BalanceAnchor(amount: 0)
        }
        m.creditCards = []
        m.repayments = []
        return m
    }

    // MARK: - 计算属性

    /// 手头可用现金 = 现金 + 微信 + 支付宝 + 储蓄卡
    var spendableCash: Double {
        MoneyAccountKind.allCases
            .filter { $0.isSpendableCash }
            .reduce(0) { $0 + (assetBalances[$1] ?? 0) }
    }

    /// 信用卡 + 花呗总欠款（储蓄卡不是负债，不能算进来）
    var totalDebt: Double {
        creditCards
            .filter { $0.isLiability }
            .reduce(0) { $0 + $1.owed }
    }

    /// 卡片清单里的信用卡和花呗
    var liabilityCards: [CreditCard] {
        creditCards.filter { $0.isLiability }
    }

    /// 卡片清单里的储蓄卡（只用来识别付款来源，不算欠款）
    var debitCards: [CreditCard] {
        creditCards.filter { $0.kind == .debit }
    }

    /// 储蓄卡总余额 = 各张卡余额相加。
    /// 这是「储蓄卡」那一行显示的数字，它由卡明细算出来，不能单独手填。
    var debitTotal: Double {
        debitCards.reduce(0) { $0 + $1.balance }
    }

    /// 资产账户合计（不含负债）。
    /// 「储蓄卡」那一格由 debitTotal 覆盖，保证总额和各卡明细对得上。
    var totalAssets: Double {
        var sum = 0.0
        for (kind, value) in assetBalances where kind != .debit {
            sum += value
        }
        return sum + debitTotal
    }

    /// 净资产 = 资产 - 负债
    var netWorth: Double {
        totalAssets - totalDebt
    }
}

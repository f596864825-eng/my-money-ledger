import Foundation
import Combine

/// 一笔支出里的「优惠」。
///
/// 为什么不加在 `BookkeepingTransaction` 上：CoreData 的 schema 是冻结的，
/// 动一次就得写迁移，历史数据有风险。而优惠本质上只是「这一单省了多少」的
/// 附加说明，不影响任何算法——余额、预算、月支出全部只看实付
/// （`BookkeepingTransaction.amount`），所以单独挂一张表最安全。
///
/// `id` 直接用交易自己的 UUID：一笔账最多一条优惠记录，查表 O(1)，
/// 也不用担心「原单删了、旁挂记录还留着」这种孤儿数据对不上号。
struct PurchaseDiscount: Codable, Identifiable, Hashable {
    /// 优惠从哪来。只用于页面上的小图标，不参与计算。
    enum Source: String, Codable, CaseIterable {
        case wechat
        case alipay
        case bank
        case manual
        case unknown

        var displayName: String {
            switch self {
            case .wechat: return "微信"
            case .alipay: return "支付宝"
            case .bank: return "银行卡"
            case .manual: return "手填"
            case .unknown: return "优惠"
            }
        }

        var symbolName: String {
            switch self {
            case .wechat, .alipay, .bank: return "tag.fill"
            case .manual, .unknown: return "pencil.and.outline"
            }
        }
    }

    /// 交易 id。一笔账只允许一条优惠记录。
    var id: UUID
    /// 原价（没优惠时应该付多少）
    var originalAmount: Double
    /// 优惠掉的钱
    var discountAmount: Double
    var source: Source
    /// 优惠名目原文，例如「摇优惠·银行卡多笔立减」。只在详情里展示，识别不出就是 nil。
    var label: String?
    /// 交易日期。月度归属按这个算，不按录入时间——
    /// 否则补录一笔上个月的单，会把这个月的「已省」撑起来。
    var occurredOn: Date
    var recordedAt: Date
    /// 退款冲销的时间。有值就说明这单退了，优惠不算了。
    var refundedAt: Date?

    var isRefunded: Bool { refundedAt != nil }

    /// 实付 = 原价 − 优惠。展示用，不写回交易（交易自己的 amount 才是唯一事实）。
    var paidAmount: Double {
        max(0, (originalAmount - discountAmount).rounded(to: 2))
    }

    /// 省了百分之几，用于「省 2%」这种文案；原价为 0 时没有意义。
    var savingRate: Double? {
        guard originalAmount > 0.005 else { return nil }
        return (discountAmount / originalAmount * 100).rounded(to: 1)
    }

    init(
        id: UUID,
        originalAmount: Double,
        discountAmount: Double,
        source: Source = .manual,
        label: String? = nil,
        occurredOn: Date,
        recordedAt: Date = Date(),
        refundedAt: Date? = nil
    ) {
        self.id = id
        self.originalAmount = originalAmount.rounded(to: 2)
        self.discountAmount = discountAmount.rounded(to: 2)
        self.source = source
        self.label = label
        self.occurredOn = occurredOn
        self.recordedAt = recordedAt
        self.refundedAt = refundedAt
    }

    /// 一条记录是不是「说得通」：优惠得是正数，且不能把原价省成负数。
    /// 识别出错时最常出现的两种脏数据（优惠 0、优惠比原价还大）在这里挡掉。
    var isSane: Bool {
        discountAmount > 0.004 && originalAmount >= discountAmount - 0.004
    }
}

/// 优惠记录的本地存储。和余额校准一样只写本机 UserDefaults，不走 iCloud。
///
/// `ObservableObject` 是为了让首页细条、账单列表、优惠页在补填之后
/// 立刻跟着变——不然改完还得手动退出重进才看得到数字。
final class DiscountStore: ObservableObject {
    static let shared = DiscountStore()

    /// 上限只防脏数据无限膨胀。一单一条，5000 条够记好几年。
    private let limit = 5000
    private let storageKey: String
    private let defaults: UserDefaults

    @Published private(set) var records: [PurchaseDiscount] = []

    /// 查询用的索引，跟着 `records` 一起重建
    private var index: [UUID: PurchaseDiscount] = [:]

    init(defaults: UserDefaults = .standard, storageKey: String = "purchaseDiscounts.v1") {
        self.defaults = defaults
        self.storageKey = storageKey
        load()
    }

    // MARK: - 查询

    func record(for transactionID: UUID) -> PurchaseDiscount? {
        index[transactionID]
    }

    /// 某个交易是不是有一条有效（没退款）的优惠
    func savedAmount(for transactionID: UUID) -> Double? {
        guard let record = index[transactionID], !record.isRefunded else { return nil }
        return record.discountAmount
    }

    // MARK: - 写入

    /// 记账时调用。参数不合理就返回 nil，不写脏数据。
    @discardableResult
    func attach(
        transactionID: UUID,
        originalAmount: Double,
        discountAmount: Double,
        source: PurchaseDiscount.Source = .manual,
        label: String? = nil,
        occurredOn: Date
    ) -> PurchaseDiscount? {
        let record = PurchaseDiscount(
            id: transactionID,
            originalAmount: originalAmount,
            discountAmount: discountAmount,
            source: source,
            label: label,
            occurredOn: occurredOn
        )
        guard record.isSane else { return nil }
        upsert(record)
        return record
    }

    /// 同一个 id 已存在就替换，否则插到最前面。
    ///
    /// 默认**保留**已有的退款标记：用户编辑一下账单，不该把「已经退过款」这件事顺手抹掉。
    /// 真要撤销退款走 `clearRefunded`，那条路必须显式关掉保留，
    /// 否则刚清空的标记会被这里又补回来（第一版就是这么写的，测试直接抓到）。
    func upsert(_ record: PurchaseDiscount) {
        write(record, preservingRefund: true)
    }

    private func write(_ record: PurchaseDiscount, preservingRefund: Bool) {
        var updated = record
        if preservingRefund, let existing = index[record.id] {
            updated.refundedAt = record.refundedAt ?? existing.refundedAt
        }
        if let position = records.firstIndex(where: { $0.id == updated.id }) {
            records[position] = updated
        } else {
            records.insert(updated, at: 0)
            if records.count > limit {
                records = Array(records.prefix(limit))
            }
        }
        rebuildIndex()
        persist()
    }

    func remove(for transactionID: UUID) {
        guard index[transactionID] != nil else { return }
        records.removeAll { $0.id == transactionID }
        rebuildIndex()
        persist()
    }

    /// 退款冲销时调用：这单的优惠不再计入「已省」，但记录留着，方便撤销。
    func markRefunded(for transactionID: UUID, at date: Date = Date()) {
        guard var record = index[transactionID], record.refundedAt == nil else { return }
        record.refundedAt = date
        upsert(record)
    }

    func clearRefunded(for transactionID: UUID) {
        guard var record = index[transactionID], record.refundedAt != nil else { return }
        record.refundedAt = nil
        write(record, preservingRefund: false)
    }

    /// 账单日期被改了之后，把优惠的归属月份跟着挪过去。
    func updateOccurredOn(for transactionID: UUID, date: Date) {
        guard var record = index[transactionID] else { return }
        guard abs(record.occurredOn.timeIntervalSince(date)) > 0.5 else { return }
        record.occurredOn = date
        upsert(record)
    }

    // MARK: - 汇总

    func records(inMonthOf date: Date, calendar: Calendar = .current) -> [PurchaseDiscount] {
        DiscountSummary.records(self.records, inMonthOf: date, calendar: calendar)
    }

    func totalSaved(inMonthOf date: Date, calendar: Calendar = .current) -> Double {
        DiscountSummary.total(self.records, inMonthOf: date, calendar: calendar)
    }

    func count(inMonthOf date: Date, calendar: Calendar = .current) -> Int {
        records(inMonthOf: date, calendar: calendar).count
    }

    /// 有优惠记录的月份（新的在前），给优惠页的月份切换用
    func months(calendar: Calendar = .current) -> [Date] {
        DiscountSummary.months(in: self.records, calendar: calendar)
    }

    // MARK: - 持久化

    private func rebuildIndex() {
        index = Dictionary(records.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    private func load() {
        guard let data = defaults.data(forKey: storageKey),
              let decoded = try? JSONDecoder().decode([PurchaseDiscount].self, from: data) else {
            records = []
            index = [:]
            return
        }
        records = decoded
        rebuildIndex()
    }

    private func persist() {
        guard let data = try? JSONEncoder().encode(records) else { return }
        defaults.set(data, forKey: storageKey)
    }

    /// 测试用：清空内存与磁盘
    func removeAll() {
        records = []
        index = [:]
        defaults.removeObject(forKey: storageKey)
    }
}

/// 优惠汇总的纯计算。单独拆出来是为了能脱离 CoreData 直接单测：
/// 月度归属、退款排除、跨月边界这些最容易算错的地方，都在这里。
enum DiscountSummary {
    /// 某月有效的优惠记录，按交易日期归属，退款的不算
    static func records(
        _ records: [PurchaseDiscount],
        inMonthOf date: Date,
        calendar: Calendar = .current
    ) -> [PurchaseDiscount] {
        records
            .filter { !$0.isRefunded && calendar.isDate($0.occurredOn, equalTo: date, toGranularity: .month) }
            .sorted { $0.occurredOn > $1.occurredOn }
    }

    static func total(
        _ records: [PurchaseDiscount],
        inMonthOf date: Date,
        calendar: Calendar = .current
    ) -> Double {
        records.reduce(0.0) { partial, record in
            guard !record.isRefunded,
                  calendar.isDate(record.occurredOn, equalTo: date, toGranularity: .month) else {
                return partial
            }
            return partial + record.discountAmount
        }.rounded(to: 2)
    }

    static func count(
        _ records: [PurchaseDiscount],
        inMonthOf date: Date,
        calendar: Calendar = .current
    ) -> Int {
        records.reduce(0) { partial, record in
            guard !record.isRefunded,
                  calendar.isDate(record.occurredOn, equalTo: date, toGranularity: .month) else {
                return partial
            }
            return partial + 1
        }
    }

    /// 有记录的月份，去重后按月倒序
    static func months(in records: [PurchaseDiscount], calendar: Calendar = .current) -> [Date] {
        var seen = Set<String>()
        var result: [Date] = []
        for record in records.sorted(by: { $0.occurredOn > $1.occurredOn }) {
            let components = calendar.dateComponents([.year, .month], from: record.occurredOn)
            let key = "\(components.year ?? 0)-\(components.month ?? 0)"
            guard !seen.contains(key) else { continue }
            seen.insert(key)
            result.append(record.occurredOn.startOfMonth)
        }
        return result
    }
}

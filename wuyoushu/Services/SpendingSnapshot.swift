import Foundation

/// 诊断模块统一使用的账单快照。
///
/// 刻意不依赖 CoreData：所有结论算法都吃这个结构，
/// 这样单元测试可以直接构造数据，不用起一个内存数据库。
struct EntrySnapshot {
    let amount: Double
    let date: Date
    let isIncome: Bool
    let categoryKey: String
    let subcategoryKey: String?
    let note: String?
    let merchantName: String?
    let fundAccountKey: String?
    let notInBudget: Bool

    init(
        amount: Double,
        date: Date,
        isIncome: Bool = false,
        categoryKey: String = "other",
        subcategoryKey: String? = nil,
        note: String? = nil,
        merchantName: String? = nil,
        fundAccountKey: String? = nil,
        notInBudget: Bool = false
    ) {
        self.amount = amount
        self.date = date
        self.isIncome = isIncome
        self.categoryKey = categoryKey
        self.subcategoryKey = subcategoryKey
        self.note = note
        self.merchantName = merchantName
        self.fundAccountKey = fundAccountKey
        self.notInBudget = notInBudget
    }

    init(transaction: BookkeepingTransaction) {
        self.init(
            amount: transaction.normalizedAmount,
            date: transaction.date,
            isIncome: transaction.isIncome,
            categoryKey: transaction.categoryKey,
            subcategoryKey: transaction.subcategoryKey,
            note: transaction.note,
            merchantName: transaction.merchantName,
            fundAccountKey: transaction.fundAccountKey,
            notInBudget: transaction.notInBudget
        )
    }

    /// 转账既不是收入也不是支出，两边都不该进统计。
    var isExpense: Bool {
        !isIncome && categoryKey != "transfer"
    }

    /// 预算视角的支出：排除「不计入预算」的那些。
    var countsTowardBudget: Bool {
        isExpense && !notInBudget
    }

    /// 展示用的名字：商户 > 备注 > 分类名。
    var title: String {
        if let merchant = trimmed(merchantName) { return merchant }
        if let note = trimmed(note) { return note }
        return BookkeepingCategory.find(key: categoryKey)?.localizedName ?? "支出"
    }

    /// 跨月比对用的身份键：商户 > 备注。
    /// 订阅识别用它，宁可宽松一点也要把账认出来。
    var identityKey: String? {
        if let key = merchantKey { return key }
        if let note = trimmed(note) {
            let key = Self.normalize(note)
            if key.count >= 2 { return key }
        }
        return nil
    }

    /// 只认商户名的身份键。
    /// 涨价分析必须用它：备注「午饭」会把所有店的午饭并成一家，
    /// 算出来的「涨价 40%」只是换了一家更贵的店，不是真的涨。
    var merchantKey: String? {
        guard let merchant = trimmed(merchantName) else { return nil }
        let key = Self.normalize(merchant)
        return key.count >= 2 ? key : nil
    }

    private func trimmed(_ raw: String?) -> String? {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty else { return nil }
        return raw
    }

    static func normalize(_ text: String) -> String {
        text.lowercased().filter { $0.isLetter || $0.isNumber }
    }
}

// MARK: - 公共计算

enum SpendingMath {

    static func median(_ values: [Double]) -> Double {
        guard !values.isEmpty else { return 0 }
        let sorted = values.sorted()
        let middle = sorted.count / 2
        if sorted.count % 2 == 0 {
            return (sorted[middle - 1] + sorted[middle]) / 2
        }
        return sorted[middle]
    }

    /// 最近 `months` 个**完整**自然月的支出合计，按时间升序（不含本月）。
    /// 不含本月是有意的：月中就把半个月当整月，会让所有对比都偏低。
    static func monthlyTotals(
        _ entries: [EntrySnapshot],
        months: Int,
        now: Date,
        calendar: Calendar,
        budgetOnly: Bool = false
    ) -> [Double] {
        guard months > 0 else { return [] }
        let currentStart = calendar.dateInterval(of: .month, for: now)?.start ?? now

        var totals: [Double] = []
        for offset in stride(from: months, through: 1, by: -1) {
            guard let start = calendar.date(byAdding: .month, value: -offset, to: currentStart),
                  let end = calendar.date(byAdding: .month, value: 1, to: start) else { continue }
            let total = entries
                .filter { $0.date >= start && $0.date < end }
                .filter { budgetOnly ? $0.countsTowardBudget : $0.isExpense }
                .reduce(0.0) { $0 + $1.amount }
            totals.append(total)
        }
        return totals
    }

    static func monthKey(_ date: Date, calendar: Calendar) -> String {
        let parts = calendar.dateComponents([.year, .month], from: date)
        return "\(parts.year ?? 0)-\(parts.month ?? 0)"
    }
}

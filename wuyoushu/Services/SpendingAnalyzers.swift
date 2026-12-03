import Foundation

// MARK: - 今天还能花多少

/// 「到月底之前每天还能花多少」。
///
/// 刻意不用账户余额当分子：账户余额是用户自己维护的快照，和流水不一定同步，
/// 一旦没及时更新，"每天能花多少"就会变成瞎报。
/// 所以基数取「月预算」，没有预算就取近三个月支出中位数——两者都直接用流水算。
struct CashFlowForecast {

    enum Basis: String {
        case budget
        case history
        case none
    }

    let basis: Basis
    /// 本月可花总额（预算或历史中位数）
    let base: Double
    /// 本月已花（不含「不计入预算」的）
    let spent: Double
    /// 本月尚未到期、但一定会扣的钱（订阅、信用卡还款）
    let reserved: Double
    /// 剩下的可支配额度
    let remaining: Double
    let daysLeft: Int
    let perDay: Double
    let todaySpent: Double
    let todayLeft: Double

    var hasData: Bool { basis != .none && base > 0 }
    var isOver: Bool { remaining < 0 }

    /// 进度条用的比例（0…1）
    var usedRatio: Double {
        guard base > 0 else { return 0 }
        let used = spent + max(reserved, 0)
        return min(max(used / base, 0), 1)
    }
}

enum CashFlowForecaster {

    static func make(
        entries: [EntrySnapshot],
        monthlyBudget: Double?,
        reserved: Double = 0,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> CashFlowForecast {

        let monthStart = calendar.dateInterval(of: .month, for: now)?.start ?? now
        let daysInMonth = calendar.range(of: .day, in: .month, for: now)?.count ?? 30
        let day = calendar.component(.day, from: now)
        let daysLeft = max(min(daysInMonth - day + 1, daysInMonth), 1)

        let monthEntries = entries.filter { $0.date >= monthStart && $0.countsTowardBudget }
        let spent = monthEntries.reduce(0.0) { $0 + $1.amount }

        let todaySpent = entries
            .filter { $0.countsTowardBudget && calendar.isDate($0.date, inSameDayAs: now) }
            .reduce(0.0) { $0 + $1.amount }

        // 只用有消费的历史月份算中位数，空月份会把中位数拉成 0
        let history = SpendingMath
            .monthlyTotals(entries, months: 3, now: now, calendar: calendar, budgetOnly: true)
            .filter { $0 > 0 }
        let historyMedian = SpendingMath.median(history)

        let basis: CashFlowForecast.Basis
        let base: Double
        if let budget = monthlyBudget, budget > 0 {
            basis = .budget
            base = budget
        } else if historyMedian > 0 {
            basis = .history
            base = historyMedian
        } else {
            basis = .none
            base = 0
        }

        let remaining = base - spent - max(reserved, 0)

        // 「今天还能花」必须用**今天之前**的支出去算今日额度，
        // 否则剩下那点钱会被今天已花的那笔再扣一次（月末最后一天会算成负数）。
        let spentBeforeToday = spent - todaySpent
        let perDay = max(base - spentBeforeToday - max(reserved, 0), 0) / Double(daysLeft)
        let todayLeft = max(perDay - todaySpent, 0)

        return CashFlowForecast(
            basis: basis,
            base: base,
            spent: spent,
            reserved: max(reserved, 0),
            remaining: remaining,
            daysLeft: daysLeft,
            perDay: perDay,
            todaySpent: todaySpent,
            todayLeft: todayLeft
        )
    }
}

// MARK: - 订阅体检

/// 一笔被识别成「周期性扣款」的支出。
struct DetectedSubscription: Identifiable {

    enum Cycle: String {
        case monthly
        case yearly

        var label: String {
            self == .monthly ? "每月" : "每年"
        }
    }

    let id: String
    let title: String
    let cycle: Cycle
    /// 每个周期扣多少
    let amount: Double
    /// 一年下来多少钱
    let annualCost: Double
    /// 一共扣过几个月
    let monthsCharged: Int
    let lastCharged: Date
    let nextDue: Date?
    let sampleCount: Int

    /// 连续扣了半年以上：多数人这时候已经不再想它了
    var isLongRunning: Bool { monthsCharged >= 6 }
}

enum SubscriptionDetector {

    /// 从流水里找「每月同一笔钱」。
    ///
    /// 判据是三条同时成立：
    /// 1. 同一家商户出现至少两次，间隔中位数在 24~38 天（年付放宽到 330~400 天）
    /// 2. 每次金额几乎一样（最高/最低 ≤ 1.25），否则是常去的店而不是订阅
    /// 3. 月付至少要跨两个月，避免把同一周的两笔当成订阅
    /// 回看 400 天：190 天根本看不到年付订阅（两次扣款隔 365 天），
    /// 那类恰好是最容易被忘掉、也最贵的。
    static func detect(
        from entries: [EntrySnapshot],
        now: Date = Date(),
        calendar: Calendar = .current,
        lookbackDays: Int = 400
    ) -> [DetectedSubscription] {

        guard let cutoff = calendar.date(byAdding: .day, value: -lookbackDays, to: now) else { return [] }

        var groups: [String: [EntrySnapshot]] = [:]
        for entry in entries where entry.isExpense && entry.date >= cutoff {
            if isExcluded(entry) { continue }
            guard let key = entry.identityKey else { continue }
            groups[key, default: []].append(entry)
        }

        var result: [DetectedSubscription] = []

        for (key, group) in groups {
            guard group.count >= 2 else { continue }

            let sorted = group.sorted { $0.date < $1.date }
            let amounts = sorted.map { $0.amount }
            guard let minAmount = amounts.min(),
                  let maxAmount = amounts.max(),
                  minAmount >= 3,
                  maxAmount / minAmount <= 1.25 else { continue }

            var intervals: [Double] = []
            for index in 1..<sorted.count {
                let days = sorted[index].date.timeIntervalSince(sorted[index - 1].date) / 86_400
                if days >= 1 { intervals.append(days) }
            }
            guard !intervals.isEmpty else { continue }

            let medianInterval = SpendingMath.median(intervals)

            let cycle: DetectedSubscription.Cycle
            if medianInterval >= 24 && medianInterval <= 38 {
                cycle = .monthly
            } else if medianInterval >= 330 && medianInterval <= 400 {
                cycle = .yearly
            } else {
                continue
            }

            let months = Set(sorted.map { SpendingMath.monthKey($0.date, calendar: calendar) })
            if cycle == .monthly && months.count < 2 { continue }

            let amount = SpendingMath.median(amounts)
            let annual = cycle == .monthly ? amount * 12 : amount
            let last = sorted.last?.date ?? now
            let nextDue = calendar.date(
                byAdding: .day,
                value: Int(medianInterval.rounded()),
                to: last
            )

            result.append(
                DetectedSubscription(
                    id: key,
                    title: sorted.last?.title ?? "订阅",
                    cycle: cycle,
                    amount: amount,
                    annualCost: annual,
                    monthsCharged: months.count,
                    lastCharged: last,
                    nextDue: nextDue,
                    sampleCount: sorted.count
                )
            )
        }

        return result.sorted { lhs, rhs in
            if abs(lhs.annualCost - rhs.annualCost) < 0.01 {
                return lhs.monthsCharged > rhs.monthsCharged
            }
            return lhs.annualCost > rhs.annualCost
        }
    }

    private static let excludedKeywords = ["房租", "房贷", "物业", "车位", "押金"]

    /// 房租当然是"每月固定扣一笔"，但它不是订阅。
    /// 把它算进来，年化总额会瞬间变成几万块，那张卡就没法看了。
    private static func isExcluded(_ entry: EntrySnapshot) -> Bool {
        if entry.categoryKey == "housing" { return true }
        let text = (entry.merchantName ?? "") + " " + (entry.note ?? "")
        let lowered = text.lowercased()
        return excludedKeywords.contains { lowered.contains($0) }
    }

    /// 本月还没到期、但会扣的钱，用来从"还能花"里先扣掉。
    static func reservedThisMonth(
        _ subscriptions: [DetectedSubscription],
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> Double {
        guard let monthEnd = calendar.dateInterval(of: .month, for: now)?.end else { return 0 }
        let today = calendar.startOfDay(for: now)

        return subscriptions.reduce(0.0) { total, item in
            guard let due = item.nextDue else { return total }
            let dueDay = calendar.startOfDay(for: due)
            guard dueDay >= today, dueDay < monthEnd else { return total }
            // 年付摊到当月只算一个月费
            return total + (item.cycle == .monthly ? item.amount : item.amount / 12)
        }
    }
}

// MARK: - 应急金 / 财务自由度

struct FreedomMetrics {
    let monthlySpend: Double
    let spendableCash: Double
    let netWorth: Double
    /// 能撑几个月
    let emergencyMonths: Double
    /// 4% 法则进度 0…1
    let freedomPercent: Double
    let monthsUsed: Int

    var hasData: Bool { monthlySpend > 0 }

    enum Level {
        case noData
        case thin
        case okay
        case solid
    }

    var level: Level {
        guard hasData else { return .noData }
        if emergencyMonths < 3 { return .thin }
        if emergencyMonths < 6 { return .okay }
        return .solid
    }
}

enum FreedomCalculator {

    /// 4% 法则：净资产达到「年支出 ÷ 4%」（也就是 25 倍年支出）时，
    /// 理论上可以靠这笔钱的收益覆盖开支。
    static let safeWithdrawalMultiple: Double = 25

    static func make(
        entries: [EntrySnapshot],
        spendableCash: Double,
        netWorth: Double,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> FreedomMetrics {

        let totals = SpendingMath
            .monthlyTotals(entries, months: 3, now: now, calendar: calendar, budgetOnly: true)
            .filter { $0 > 0 }

        let monthly = SpendingMath.median(totals)

        guard monthly > 0 else {
            return FreedomMetrics(
                monthlySpend: 0,
                spendableCash: spendableCash,
                netWorth: netWorth,
                emergencyMonths: 0,
                freedomPercent: 0,
                monthsUsed: totals.count
            )
        }

        let target = monthly * 12 * safeWithdrawalMultiple
        let percent = target > 0 ? min(max(netWorth / target, 0), 1) : 0
        let months = min(max(spendableCash / monthly, 0), 60)

        return FreedomMetrics(
            monthlySpend: monthly,
            spendableCash: spendableCash,
            netWorth: netWorth,
            emergencyMonths: months,
            freedomPercent: percent,
            monthsUsed: totals.count
        )
    }
}

// MARK: - 常去的地方涨价了

struct MerchantPriceShift: Identifiable {
    let id: String
    let title: String
    /// 最近 90 天的单笔均价
    let recentAverage: Double
    /// 再往前 90 天的单笔均价
    let previousAverage: Double
    /// 变化比例，0.29 = 涨了 29%
    let change: Double
    let recentCount: Int
    let previousCount: Int

    var isRise: Bool { change > 0 }
}

struct InflationReport {
    let shifts: [MerchantPriceShift]
    /// 按你的消费结构加权后的整体变化；样本不够时为 nil
    let overallChange: Double?
    let comparedCount: Int

    var hasData: Bool { overallChange != nil }
}

enum InflationAnalyzer {

    /// 用单笔均价的前后对比来估「你自己的物价」。
    ///
    /// 这不是严格意义上的 CPI（CPI 要固定一篮子商品），
    /// 但对同一个人在同一家店来说，单笔均价抬升基本就是涨价或消费升级。
    /// 所以界面上必须写清「按单笔均价估算」，不能假装是官方通胀率。
    static func make(
        entries: [EntrySnapshot],
        now: Date = Date(),
        calendar: Calendar = .current,
        windowDays: Int = 90
    ) -> InflationReport {

        guard let recentStart = calendar.date(byAdding: .day, value: -windowDays, to: now),
              let previousStart = calendar.date(byAdding: .day, value: -windowDays * 2, to: now) else {
            return InflationReport(shifts: [], overallChange: nil, comparedCount: 0)
        }

        let recent = entries.filter { $0.isExpense && $0.date >= recentStart && $0.date <= now }
        let previous = entries.filter { $0.isExpense && $0.date >= previousStart && $0.date < recentStart }

        // 1) 商户层面：谁贵了
        var recentByMerchant: [String: [EntrySnapshot]] = [:]
        var previousByMerchant: [String: [EntrySnapshot]] = [:]
        for entry in recent {
            if let key = entry.merchantKey { recentByMerchant[key, default: []].append(entry) }
        }
        for entry in previous {
            if let key = entry.merchantKey { previousByMerchant[key, default: []].append(entry) }
        }

        var shifts: [MerchantPriceShift] = []
        for (key, recentGroup) in recentByMerchant {
            guard let previousGroup = previousByMerchant[key],
                  recentGroup.count >= 2,
                  previousGroup.count >= 2 else { continue }

            let recentAverage = recentGroup.reduce(0.0) { $0 + $1.amount } / Double(recentGroup.count)
            let previousAverage = previousGroup.reduce(0.0) { $0 + $1.amount } / Double(previousGroup.count)
            guard previousAverage > 0 else { continue }

            let change = recentAverage / previousAverage - 1
            guard abs(change) >= 0.05 else { continue }

            shifts.append(
                MerchantPriceShift(
                    id: key,
                    title: recentGroup.last?.title ?? "常去的店",
                    recentAverage: recentAverage,
                    previousAverage: previousAverage,
                    change: change,
                    recentCount: recentGroup.count,
                    previousCount: previousGroup.count
                )
            )
        }

        shifts.sort { lhs, rhs in
            let lhsWeight = abs(lhs.change) * Double(lhs.recentCount)
            let rhsWeight = abs(rhs.change) * Double(rhs.recentCount)
            if abs(lhsWeight - rhsWeight) < 0.001 { return lhs.title < rhs.title }
            return lhsWeight > rhsWeight
        }

        // 2) 分类层面加权：你自己的"生活成本"涨了多少
        var recentByCategory: [String: [EntrySnapshot]] = [:]
        var previousByCategory: [String: [EntrySnapshot]] = [:]
        for entry in recent {
            recentByCategory[entry.categoryKey, default: []].append(entry)
        }
        for entry in previous {
            previousByCategory[entry.categoryKey, default: []].append(entry)
        }

        var weightedChange = 0.0
        var weightTotal = 0.0
        var compared = 0

        for (category, recentGroup) in recentByCategory {
            guard let previousGroup = previousByCategory[category],
                  recentGroup.count >= 3,
                  previousGroup.count >= 3 else { continue }

            let recentAverage = recentGroup.reduce(0.0) { $0 + $1.amount } / Double(recentGroup.count)
            let previousAverage = previousGroup.reduce(0.0) { $0 + $1.amount } / Double(previousGroup.count)
            guard previousAverage > 0 else { continue }

            let weight = recentGroup.reduce(0.0) { $0 + $1.amount }
            weightedChange += (recentAverage / previousAverage - 1) * weight
            weightTotal += weight
            compared += 1
        }

        let overall: Double? = weightTotal > 0 ? weightedChange / weightTotal : nil

        return InflationReport(
            shifts: Array(shifts.prefix(6)),
            overallChange: overall,
            comparedCount: compared
        )
    }
}

// MARK: - 几点最花钱

struct SpendTimeProfile {

    /// 24 个小时各自的支出合计，下标即小时
    let hourTotals: [Double]
    /// 0 = 周日（Calendar 的 weekday 从 1 开始）
    let weekdayTotals: [Double]
    let total: Double
    let lateNightAmount: Double
    /// 最贵的三小时窗口的起始小时
    let peakStartHour: Int
    let peakAmount: Double
    let peakWeekday: Int
    let peakWeekdayAmount: Double

    var hasData: Bool { total > 0 }

    var lateNightShare: Double {
        total > 0 ? lateNightAmount / total : 0
    }

    /// 「22 点以后」「0-2 点」都算深夜
    static let lateNightHours: Set<Int> = [22, 23, 0, 1, 2]
}

enum SpendTimeAnalyzer {

    static func make(
        entries: [EntrySnapshot],
        now: Date = Date(),
        calendar: Calendar = .current,
        windowDays: Int = 30
    ) -> SpendTimeProfile {

        guard let start = calendar.date(byAdding: .day, value: -windowDays, to: now) else {
            return empty()
        }

        let window = entries.filter { $0.isExpense && $0.date >= start && $0.date <= now }

        var hours = Array(repeating: 0.0, count: 24)
        var weekdays = Array(repeating: 0.0, count: 7)
        var lateNight = 0.0
        var total = 0.0

        for entry in window {
            let hour = calendar.component(.hour, from: entry.date)
            let weekday = max(calendar.component(.weekday, from: entry.date) - 1, 0)

            if hour >= 0 && hour < 24 { hours[hour] += entry.amount }
            if weekday >= 0 && weekday < 7 { weekdays[weekday] += entry.amount }

            if SpendTimeProfile.lateNightHours.contains(hour) { lateNight += entry.amount }
            total += entry.amount
        }

        // 三小时窗口（允许跨零点）
        var bestStart = 0
        var bestAmount = -1.0
        if total > 0 {
            for start in 0..<24 {
                var sum = 0.0
                for offset in 0..<3 {
                    sum += hours[(start + offset) % 24]
                }
                if sum > bestAmount {
                    bestAmount = sum
                    bestStart = start
                }
            }
        }

        var peakWeekday = 0
        var peakWeekdayAmount = 0.0
        for index in 0..<7 where weekdays[index] > peakWeekdayAmount {
            peakWeekday = index
            peakWeekdayAmount = weekdays[index]
        }

        return SpendTimeProfile(
            hourTotals: hours,
            weekdayTotals: weekdays,
            total: total,
            lateNightAmount: lateNight,
            peakStartHour: bestStart,
            peakAmount: max(bestAmount, 0),
            peakWeekday: peakWeekday,
            peakWeekdayAmount: peakWeekdayAmount
        )
    }

    private static func empty() -> SpendTimeProfile {
        SpendTimeProfile(
            hourTotals: Array(repeating: 0.0, count: 24),
            weekdayTotals: Array(repeating: 0.0, count: 7),
            total: 0,
            lateNightAmount: 0,
            peakStartHour: 0,
            peakAmount: 0,
            peakWeekday: 0,
            peakWeekdayAmount: 0
        )
    }
}

// MARK: - 自动预算

struct BudgetSuggestion: Identifiable {
    let id: String
    let categoryKey: String
    let title: String
    let emoji: String
    /// 建议的月度额度（10 元向上取整）
    let suggested: Double
    /// 现在设的额度，没设就是 nil
    let current: Double?
    /// 三个月的月均实际支出
    let average: Double
}

enum AutoBudgetSuggester {

    /// 按最近三个完整月每个分类的**月均实际支出**给建议。
    /// 中位数在这里不合适：某个分类可能两个月是 0、一个月 600，
    /// 中位数会给出 0，但真实负担是每月 200。
    static func suggest(
        from entries: [EntrySnapshot],
        monthlyBudgets: [String: Double] = [:],
        months: Int = 3,
        now: Date = Date(),
        calendar: Calendar = .current,
        minimumAverage: Double = 20,
        limit: Int = 8
    ) -> [BudgetSuggestion] {

        guard months > 0 else { return [] }

        let currentStart = calendar.dateInterval(of: .month, for: now)?.start ?? now
        guard let windowStart = calendar.date(byAdding: .month, value: -months, to: currentStart) else {
            return []
        }

        let window = entries.filter { $0.countsTowardBudget && $0.date >= windowStart && $0.date < currentStart }

        var totals: [String: Double] = [:]
        for entry in window {
            totals[entry.categoryKey, default: 0] += entry.amount
        }

        var suggestions: [BudgetSuggestion] = []
        for (category, total) in totals {
            let average = total / Double(months)
            guard average >= minimumAverage else { continue }

            let rounded = (average / 10).rounded(.up) * 10
            let info = BookkeepingCategory.find(key: category)

            suggestions.append(
                BudgetSuggestion(
                    id: category,
                    categoryKey: category,
                    title: info?.localizedName ?? category,
                    emoji: info?.emoji ?? "📦",
                    suggested: rounded,
                    current: monthlyBudgets[category],
                    average: average
                )
            )
        }

        return suggestions
            .sorted { lhs, rhs in
                if abs(lhs.suggested - rhs.suggested) < 0.01 { return lhs.title < rhs.title }
                return lhs.suggested > rhs.suggested
            }
            .prefix(limit)
            .map { $0 }
    }
}

// MARK: - 机会成本

enum OpportunityCost {

    /// 这笔钱如果拿去投，若干年后是多少（默认年化 6%）
    static func futureValue(amount: Double, years: Double = 10, annualRate: Double = 0.06) -> Double {
        guard amount > 0, years > 0 else { return amount }
        return amount * pow(1 + annualRate, years)
    }

    /// 这笔钱等于几天的生活费
    static func daysOfLiving(amount: Double, dailySpend: Double) -> Double {
        guard dailySpend > 0, amount > 0 else { return 0 }
        return amount / dailySpend
    }
}

// MARK: - 大额冷静

enum ImpulseGuard {

    /// 最近 30 天的日均支出（按有消费的天算，不是按自然日，否则天天被摊薄）
    static func dailyAverage(
        from entries: [EntrySnapshot],
        now: Date = Date(),
        calendar: Calendar = .current,
        windowDays: Int = 30
    ) -> Double {
        guard let start = calendar.date(byAdding: .day, value: -windowDays, to: now) else { return 0 }
        let window = entries.filter { $0.isExpense && $0.date >= start && $0.date <= now }
        guard !window.isEmpty else { return 0 }

        let days = Set(window.map { calendar.startOfDay(for: $0.date) }).count
        guard days > 0 else { return 0 }
        let total = window.reduce(0.0) { $0 + $1.amount }
        return total / Double(days)
    }

    static func threshold(dailyAverage: Double) -> Double {
        max(dailyAverage * 5, 200)
    }

    static func shouldWarn(amount: Double, dailyAverage: Double) -> Bool {
        guard dailyAverage > 0 else { return false }
        return amount >= threshold(dailyAverage: dailyAverage)
    }
}

/// 记完账后把「这笔有点大」这件事留给首页去提示。
///
/// 不在记账页弹，是因为保存成功后马上就会跳回首页，
/// 记账页上的任何提示用户都看不到。
struct ImpulseRecord: Codable {
    let transactionID: UUID
    let amount: Double
    let title: String
    let createdAt: Date
}

enum ImpulseStore {

    private static let key = "pendingImpulseRecord"

    static func remember(transactionID: UUID, amount: Double, title: String) {
        let record = ImpulseRecord(
            transactionID: transactionID,
            amount: amount,
            title: title,
            createdAt: Date()
        )
        if let data = try? JSONEncoder().encode(record) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    /// 只取一分钟以内的，超时说明用户已经在别处看过了，再弹就是骚扰。
    static func takeRecent(maxAge: TimeInterval = 60) -> ImpulseRecord? {
        guard let data = UserDefaults.standard.data(forKey: key),
              let record = try? JSONDecoder().decode(ImpulseRecord.self, from: data) else {
            return nil
        }
        guard Date().timeIntervalSince(record.createdAt) <= maxAge else {
            clear()
            return nil
        }
        return record
    }

    static func clear() {
        UserDefaults.standard.removeObject(forKey: key)
    }
}

// MARK: - 设置项

enum DiagnosticsDefaults {
    /// 月收入，用来把一笔钱换算成「几天工资」。0 / 未设置为空。
    static let monthlyIncomeKey = "diagnosticsMonthlyIncome"
}

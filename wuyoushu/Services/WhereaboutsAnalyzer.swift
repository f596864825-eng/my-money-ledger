import Foundation
import CoreData

// MARK: - 分析用的轻量快照

/// 脱离 NSManagedObject 的交易快照，让核心算法可以脱离 CoreData 单测。
struct WhereaboutsTx {
    let amount: Double
    let date: Date
    let categoryKey: String
    let subcategoryKey: String?
    let note: String?
    let merchantName: String?

    var emoji: String {
        BookkeepingCategory.find(key: categoryKey)?.emoji ?? "📦"
    }

    var categoryName: String {
        BookkeepingCategory.find(key: categoryKey)?.localizedName ?? categoryKey
    }

    var subcategoryName: String? {
        guard let subcategoryKey = subcategoryKey else { return nil }
        return BookkeepingCategory.findSubcategory(key: subcategoryKey)?.localizedName
    }
}

extension WhereaboutsTx {
    init(transaction: BookkeepingTransaction) {
        self.init(
            amount: transaction.normalizedAmount,
            date: transaction.date,
            categoryKey: transaction.categoryKey,
            subcategoryKey: transaction.subcategoryKey,
            note: transaction.note,
            merchantName: transaction.merchantName
        )
    }
}

// MARK: - 报告

/// 「钱去哪了」的分析结果。
///
/// 支出拆成两层：
/// 1. **底盘**：不管愿不愿意，每个月都会没的钱（房租、房贷、订阅、话费……）
/// 2. **可变支出**：吃饭 / 过日子 / 想要的 / 意外，这部分才是"自己在花"的钱
///
/// 再加上「重复的小事」（小额高频的年化）和「和上月比」的一句话归因。
struct WhereaboutsReport {
    struct FixedItem: Identifiable {
        let id: String
        let title: String
        let emoji: String
        let amount: Double
        let detail: String
    }

    struct Bucket: Identifiable {
        let id: String
        let title: String
        let emoji: String
        let amount: Double
        let count: Int
        let sentence: String
    }

    struct RepeatItem: Identifiable {
        let id: String
        let title: String
        let emoji: String
        let count: Int
        let total: Double
        let annual: Double
    }

    struct Comparison {
        let delta: Double
        let headline: String
        let reason: String?
        let detail: String?
    }

    let monthStart: Date
    let dayCount: Int
    let totalExpense: Double
    let fixedItems: [FixedItem]
    let fixedTotal: Double
    let buckets: [Bucket]
    let repeats: [RepeatItem]
    let comparison: Comparison?
    let transactionCount: Int
    let activeDays: Int

    var flexibleTotal: Double { max(totalExpense - fixedTotal, 0) }

    var fixedShare: Double {
        guard totalExpense > 0 else { return 0 }
        return min(max(fixedTotal / totalExpense, 0), 1)
    }

    var isEmpty: Bool { transactionCount == 0 }
    var hasEnoughData: Bool { activeDays >= 5 }
}

// MARK: - 分析器

enum WhereaboutsAnalyzer {

    /// 命中这些词的支出，基本可以认定是"每月都得给"的。
    /// 注意别放太宽的字（比如「云」会命中「云吞」、「套餐」会命中「套餐饭」）。
    private static let subscriptionKeywords = [
        "会员", "vip", "订阅", "月卡", "续费", "网盘", "云盘", "icloud",
        "话费", "宽带", "保险", "流量", "房贷", "房租", "物业", "水电", "学费", "车位"
    ]

    private static let bucketOrder: [(id: String, title: String, emoji: String)] = [
        ("eat", "吃饭", "🍚"),
        ("living", "过日子", "🧺"),
        ("want", "想要的", "🛍️"),
        ("unexpected", "突发开销", "⚠️")
    ]

    // MARK: 入口（视图用）

    static func makeReport(
        month: Date,
        transactions: [BookkeepingTransaction],
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> WhereaboutsReport {
        let expenses = transactions.filter { $0.contributesToExpense }
        return makeReport(
            month: month,
            snapshots: expenses.map { WhereaboutsTx(transaction: $0) },
            now: now,
            calendar: calendar
        )
    }

    // MARK: 入口（单测用）

    static func makeReport(
        month: Date,
        snapshots: [WhereaboutsTx],
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> WhereaboutsReport {
        let start = monthStart(for: month, calendar: calendar)
        let end = calendar.date(byAdding: DateComponents(month: 1, second: -1), to: start) ?? start

        let monthTx = snapshots.filter { $0.date >= start && $0.date <= end }

        let prevStart = calendar.date(byAdding: .month, value: -1, to: start) ?? start
        let prevTx = snapshots.filter { $0.date >= prevStart && $0.date < start }

        let total = monthTx.reduce(0.0) { $0 + $1.amount }

        let isCurrentMonth = calendar.isDate(start, equalTo: now, toGranularity: .month)
        let daysInMonth = calendar.range(of: .day, in: .month, for: start)?.count ?? 30
        let passedDays = calendar.component(.day, from: now)
        let dayCount = isCurrentMonth ? max(min(passedDays, daysInMonth), 1) : daysInMonth

        let activeDays = Set(monthTx.map { calendar.startOfDay(for: $0.date) }).count

        // 本月每个"认得出来的对象"出现了几次，用来排除高频消费（超市、外卖）被误判成固定支出
        var monthKeyCounts: [String: Int] = [:]
        for tx in monthTx {
            if let key = groupingKey(tx) {
                monthKeyCounts[key, default: 0] += 1
            }
        }

        var fixedTx: [WhereaboutsTx] = []
        var variableTx: [WhereaboutsTx] = []
        for tx in monthTx {
            if isFixed(tx, previousMonth: prevTx, monthKeyCounts: monthKeyCounts) {
                fixedTx.append(tx)
            } else {
                variableTx.append(tx)
            }
        }

        let fixedItems = buildFixedItems(fixedTx)
        let fixedTotal = fixedTx.reduce(0.0) { $0 + $1.amount }

        let buckets = buildBuckets(variableTx, dayCount: dayCount)
        let repeats = buildRepeats(monthTx, dayCount: dayCount, calendar: calendar)

        let prevActiveDays = Set(prevTx.map { calendar.startOfDay(for: $0.date) }).count
        let comparison = buildComparison(
            monthTx: monthTx,
            prevTx: prevTx,
            prevActiveDays: prevActiveDays,
            monthKeyCounts: monthKeyCounts,
            calendar: calendar
        )

        return WhereaboutsReport(
            monthStart: start,
            dayCount: dayCount,
            totalExpense: total,
            fixedItems: fixedItems,
            fixedTotal: fixedTotal,
            buckets: buckets,
            repeats: repeats,
            comparison: comparison,
            transactionCount: monthTx.count,
            activeDays: activeDays
        )
    }

    // MARK: - 底盘识别

    private static func isFixed(
        _ tx: WhereaboutsTx,
        previousMonth: [WhereaboutsTx],
        monthKeyCounts: [String: Int]
    ) -> Bool {
        // 居住类除了「维修」都是按月固定的大头
        if tx.categoryKey == "housing" {
            return tx.subcategoryKey != "repair"
        }

        let text = searchableText(tx)
        if !text.isEmpty, subscriptionKeywords.contains(where: { text.contains($0) }) {
            return true
        }

        return isMonthlyRecurring(tx, previousMonth: previousMonth, monthKeyCounts: monthKeyCounts)
    }

    /// 上个月也有、金额几乎一样、而且每月只出现一两次——那多半是固定扣款。
    /// 本月出现三次以上的一律不算，否则超市、外卖会被错认成"房租"。
    private static func isMonthlyRecurring(
        _ tx: WhereaboutsTx,
        previousMonth: [WhereaboutsTx],
        monthKeyCounts: [String: Int]
    ) -> Bool {
        guard let key = groupingKey(tx) else { return false }
        guard tx.amount >= 50 else { return false }
        guard (monthKeyCounts[key] ?? 0) <= 2 else { return false }

        let sameKeyLastMonth = previousMonth.filter { groupingKey($0) == key }
        guard sameKeyLastMonth.count == 1 || sameKeyLastMonth.count == 2 else { return false }

        let lastAverage = sameKeyLastMonth.reduce(0.0) { $0 + $1.amount }
            / Double(sameKeyLastMonth.count)
        guard lastAverage > 0 else { return false }

        let ratio = max(tx.amount, lastAverage) / min(tx.amount, lastAverage)
        return ratio <= 1.3
    }

    /// 同一笔钱在两个月之间"认得出来"的依据：商户 > 备注 > 子分类 > 分类。
    private static func groupingKey(_ tx: WhereaboutsTx) -> String? {
        if let merchant = tx.merchantName?.trimmingCharacters(in: .whitespacesAndNewlines),
           merchant.count >= 2 {
            return merchant.lowercased()
        }

        if let note = tx.note?.trimmingCharacters(in: .whitespacesAndNewlines), note.count >= 2 {
            // 备注里的数字多半是金额或日期，去掉才好跨月比对
            let cleaned = note.filter { !$0.isNumber && !$0.isWhitespace }
            if cleaned.count >= 2 {
                return cleaned.lowercased()
            }
        }

        if let sub = tx.subcategoryKey, !sub.isEmpty { return sub }
        return tx.categoryKey.isEmpty ? nil : tx.categoryKey
    }

    private static func searchableText(_ tx: WhereaboutsTx) -> String {
        let parts = [tx.merchantName ?? "", tx.note ?? ""]
        return parts.joined(separator: " ").lowercased()
    }

    private static func buildFixedItems(
        _ transactions: [WhereaboutsTx]
    ) -> [WhereaboutsReport.FixedItem] {
        var groups: [String: (title: String, emoji: String, amount: Double, count: Int)] = [:]

        for tx in transactions {
            let display = displayTitle(tx)
            var entry = groups[display.title]
                ?? (title: display.title, emoji: display.emoji, amount: 0, count: 0)
            entry.amount += tx.amount
            entry.count += 1
            groups[display.title] = entry
        }

        return groups.map { entry -> WhereaboutsReport.FixedItem in
            WhereaboutsReport.FixedItem(
                id: entry.key,
                title: entry.value.title,
                emoji: entry.value.emoji,
                amount: entry.value.amount,
                detail: entry.value.count > 1 ? "本月 \(entry.value.count) 笔" : "每月固定"
            )
        }
        .sorted { $0.amount > $1.amount }
    }

    // MARK: - 三类去向

    private static func bucketID(for tx: WhereaboutsTx) -> String {
        switch tx.categoryKey {
        case "dining":
            return "eat"
        case "shopping":
            // 超市日用品是"过日子"，衣服数码才算"想要的"
            if tx.subcategoryKey == "daily" { return "living" }
            return "want"
        case "entertainment", "social":
            return "want"
        case "medical", "other":
            return "unexpected"
        default:
            return "living"
        }
    }

    private static func buildBuckets(
        _ transactions: [WhereaboutsTx],
        dayCount: Int
    ) -> [WhereaboutsReport.Bucket] {
        var totals: [String: Double] = [:]
        var counts: [String: Int] = [:]
        var maximums: [String: Double] = [:]

        for tx in transactions {
            let id = bucketID(for: tx)
            totals[id, default: 0] += tx.amount
            counts[id, default: 0] += 1
            maximums[id] = max(maximums[id] ?? 0, tx.amount)
        }

        return bucketOrder.compactMap { meta -> WhereaboutsReport.Bucket? in
            let amount = totals[meta.id] ?? 0
            guard amount > 0 else { return nil }
            let count = counts[meta.id] ?? 0
            return WhereaboutsReport.Bucket(
                id: meta.id,
                title: meta.title,
                emoji: meta.emoji,
                amount: amount,
                count: count,
                sentence: bucketSentence(
                    id: meta.id,
                    amount: amount,
                    count: count,
                    dayCount: dayCount,
                    maximum: maximums[meta.id] ?? 0
                )
            )
        }
    }

    private static func bucketSentence(
        id: String,
        amount: Double,
        count: Int,
        dayCount: Int,
        maximum: Double
    ) -> String {
        switch id {
        case "eat":
            let daily = amount / Double(max(dayCount, 1))
            return "\(count) 笔，平均一天 ¥\(shortMoney(daily))"
        case "living":
            return "交通、日用这些，\(count) 笔"
        case "want":
            return "\(count) 笔，最大一笔 ¥\(shortMoney(maximum))"
        case "unexpected":
            return "\(count) 笔，谁也不想有"
        default:
            return "\(count) 笔"
        }
    }

    // MARK: - 重复的小事

    private static func buildRepeats(
        _ transactions: [WhereaboutsTx],
        dayCount: Int,
        calendar: Calendar
    ) -> [WhereaboutsReport.RepeatItem] {
        var groups: [String: (title: String, emoji: String, items: [WhereaboutsTx])] = [:]

        for tx in transactions {
            let display = displayTitle(tx)
            let key = groupingKey(tx) ?? display.title
            var entry = groups[key]
                ?? (title: display.title, emoji: display.emoji, items: [WhereaboutsTx]())
            entry.items.append(tx)
            groups[key] = entry
        }

        var results: [WhereaboutsReport.RepeatItem] = []

        for (key, value) in groups {
            let count = value.items.count
            guard count >= 6 else { continue }

            let total = value.items.reduce(0.0) { $0 + $1.amount }
            let average = total / Double(count)
            // 大额消费不是"重复的小事"，排除掉
            guard average <= 150 else { continue }

            let weeks = Set(value.items.map { calendar.component(.weekOfYear, from: $0.date) })
            guard weeks.count >= 3 else { continue }

            let annual = total / Double(max(dayCount, 1)) * 365
            guard annual >= 300 else { continue }

            results.append(
                WhereaboutsReport.RepeatItem(
                    id: key,
                    title: value.title,
                    emoji: value.emoji,
                    count: count,
                    total: total,
                    annual: annual
                )
            )
        }

        return Array(results.sorted { $0.annual > $1.annual }.prefix(3))
    }

    // MARK: - 和上月比

    private static func buildComparison(
        monthTx: [WhereaboutsTx],
        prevTx: [WhereaboutsTx],
        prevActiveDays: Int,
        monthKeyCounts: [String: Int],
        calendar: Calendar
    ) -> WhereaboutsReport.Comparison? {
        // 上月只记了几天的话，比出来全是假的，宁可不给
        guard prevActiveDays >= 8, !prevTx.isEmpty else { return nil }

        let total = monthTx.reduce(0.0) { $0 + $1.amount }
        let prevTotal = prevTx.reduce(0.0) { $0 + $1.amount }
        let delta = total - prevTotal

        if abs(delta) < 30 {
            return WhereaboutsReport.Comparison(
                delta: delta,
                headline: "和上月基本持平",
                reason: "只差 ¥\(shortMoney(abs(delta)))，没什么可分析的。",
                detail: nil
            )
        }

        let now = bucketTotals(monthTx)
        let before = bucketTotals(prevTx)

        var changes: [(title: String, delta: Double)] = []
        for meta in bucketOrder {
            let change = (now[meta.id] ?? 0) - (before[meta.id] ?? 0)
            if abs(change) >= 30 {
                changes.append((meta.title, change))
            }
        }
        changes.sort { abs($0.delta) > abs($1.delta) }

        let verb = delta > 0 ? "多花" : "少花"
        let headline = "比上月\(verb) ¥\(shortMoney(abs(delta)))"

        var reason: String? = nil
        if !changes.isEmpty {
            let pieces = changes.prefix(2).map { item -> String in
                let sign = item.delta > 0 ? "+" : "−"
                return "\(item.title) \(sign)¥\(shortMoney(abs(item.delta)))"
            }
            reason = pieces.joined(separator: "、")
        }

        // 把可变支出的日期拎出来看看是不是集中在某几天
        let variableTx = monthTx.filter {
            !isFixed($0, previousMonth: prevTx, monthKeyCounts: monthKeyCounts)
        }
        let variableTotal = variableTx.reduce(0.0) { $0 + $1.amount }
        let detail = densestWindowText(variableTx, total: variableTotal, calendar: calendar)

        return WhereaboutsReport.Comparison(
            delta: delta,
            headline: headline,
            reason: reason,
            detail: detail
        )
    }

    private static func bucketTotals(_ transactions: [WhereaboutsTx]) -> [String: Double] {
        var totals: [String: Double] = [:]
        for tx in transactions {
            totals[bucketID(for: tx), default: 0] += tx.amount
        }
        return totals
    }

    /// 找出最"密集"的 5 天：如果这段时间占掉了相当比例，就值得单独说一句。
    private static func densestWindowText(
        _ transactions: [WhereaboutsTx],
        total: Double,
        calendar: Calendar
    ) -> String? {
        guard total >= 300 else { return nil }

        var byDay: [Date: Double] = [:]
        for tx in transactions {
            byDay[calendar.startOfDay(for: tx.date), default: 0] += tx.amount
        }

        let days = byDay.keys.sorted()
        guard days.count >= 3 else { return nil }

        var best: (amount: Double, start: Date, end: Date)?
        for start in days {
            let windowEnd = calendar.date(byAdding: .day, value: 4, to: start) ?? start
            let amount = days
                .filter { $0 >= start && $0 <= windowEnd }
                .reduce(0.0) { $0 + (byDay[$1] ?? 0) }
            if best == nil || amount > best!.amount {
                best = (amount, start, windowEnd)
            }
        }

        guard let best = best, best.amount >= total * 0.45 else { return nil }

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "M月d日"

        return "其中 \(formatter.string(from: best.start))–\(formatter.string(from: best.end)) 这五天就花了 ¥\(shortMoney(best.amount))。"
    }

    // MARK: - 小工具

    private static func displayTitle(_ tx: WhereaboutsTx) -> (title: String, emoji: String) {
        if let merchant = tx.merchantName?.trimmingCharacters(in: .whitespacesAndNewlines),
           !merchant.isEmpty {
            return (String(merchant.prefix(14)), tx.emoji)
        }

        if let note = tx.note?.trimmingCharacters(in: .whitespacesAndNewlines), !note.isEmpty {
            return (String(note.prefix(14)), tx.emoji)
        }

        if let sub = tx.subcategoryName {
            return (sub, tx.emoji)
        }

        return (tx.categoryName, tx.emoji)
    }

    private static func monthStart(for date: Date, calendar: Calendar) -> Date {
        let components = calendar.dateComponents([.year, .month], from: date)
        return calendar.date(from: components) ?? date
    }

    private static func shortMoney(_ value: Double) -> String {
        if value >= 1000 {
            return String(format: "%.0f", value)
        }
        if abs(value - value.rounded()) < 0.01 {
            return String(format: "%.0f", value)
        }
        return String(format: "%.1f", value)
    }
}

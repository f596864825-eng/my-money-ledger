import XCTest
@testable import AssetLife

/// 体检模块：今天还能花多少 / 订阅体检 / 应急金与自由度 / 涨价 / 时间 / 自动预算 / 机会成本。
///
/// 断言只看数字和 id，不比对中文字符串——测试包里没有 lproj，
/// 拿本地化名字做断言必然挂（之前栽过一次）。
final class SpendingDiagnosticsTests: XCTestCase {

    private var calendar: Calendar { Calendar.current }

    private func day(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 12) -> Date {
        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = day
        components.hour = hour
        return calendar.date(from: components) ?? Date()
    }

    private func expense(
        _ amount: Double,
        _ date: Date,
        category: String = "eat",
        merchant: String? = nil,
        note: String? = nil,
        notInBudget: Bool = false
    ) -> EntrySnapshot {
        EntrySnapshot(
            amount: amount,
            date: date,
            categoryKey: category,
            note: note,
            merchantName: merchant,
            notInBudget: notInBudget
        )
    }

    /// 稳定的三个月历史：9/10/11 月各 3000
    private func stableHistory(category: String = "eat") -> [EntrySnapshot] {
        [
            expense(3000, day(2026, 9, 15), category: category),
            expense(3000, day(2026, 10, 15), category: category),
            expense(3000, day(2026, 11, 15), category: category)
        ]
    }

    // MARK: - 基础

    func test_median_handles_even_and_odd() {
        XCTAssertEqual(SpendingMath.median([]), 0, accuracy: 0.001)
        XCTAssertEqual(SpendingMath.median([30]), 30, accuracy: 0.001)
        XCTAssertEqual(SpendingMath.median([10, 20, 90]), 20, accuracy: 0.001)
        XCTAssertEqual(SpendingMath.median([10, 20, 30, 40]), 25, accuracy: 0.001)
    }

    // MARK: - 今天还能花

    func test_cashflow_uses_budget_first() {
        let now = day(2026, 12, 3, 15)
        var entries = stableHistory()
        entries.append(expense(200, day(2026, 12, 1)))

        let forecast = CashFlowForecaster.make(
            entries: entries,
            monthlyBudget: 5000,
            now: now,
            calendar: calendar
        )

        XCTAssertEqual(forecast.basis, .budget)
        XCTAssertEqual(forecast.spent, 200, accuracy: 0.001)
        XCTAssertEqual(forecast.daysLeft, 29)
        XCTAssertEqual(forecast.remaining, 4800, accuracy: 0.001)
        XCTAssertEqual(forecast.perDay, 4800.0 / 29.0, accuracy: 0.001)
    }

    func test_cashflow_falls_back_to_history_median() {
        let now = day(2026, 12, 3, 15)
        var entries = stableHistory()
        entries.append(expense(200, day(2026, 12, 1)))

        let forecast = CashFlowForecaster.make(
            entries: entries,
            monthlyBudget: nil,
            now: now,
            calendar: calendar
        )

        XCTAssertEqual(forecast.basis, .history)
        XCTAssertEqual(forecast.base, 3000, accuracy: 0.001)
        XCTAssertEqual(forecast.remaining, 2800, accuracy: 0.001)
        XCTAssertEqual(forecast.perDay, 2800.0 / 29.0, accuracy: 0.001)
    }

    func test_cashflow_reserves_unpaid_subscriptions() {
        let now = day(2026, 12, 3, 15)
        var entries = stableHistory()
        entries.append(expense(200, day(2026, 12, 1)))

        let forecast = CashFlowForecaster.make(
            entries: entries,
            monthlyBudget: 3000,
            reserved: 300,
            now: now,
            calendar: calendar
        )

        XCTAssertEqual(forecast.reserved, 300, accuracy: 0.001)
        XCTAssertEqual(forecast.remaining, 2500, accuracy: 0.001)
    }

    func test_cashflow_ignores_not_in_budget() {
        let now = day(2026, 12, 3, 15)
        var entries = stableHistory()
        entries.append(expense(200, day(2026, 12, 1)))
        entries.append(expense(999, day(2026, 12, 2), notInBudget: true))

        let forecast = CashFlowForecaster.make(
            entries: entries,
            monthlyBudget: 3000,
            now: now,
            calendar: calendar
        )

        XCTAssertEqual(forecast.spent, 200, accuracy: 0.001)
    }

    func test_cashflow_reports_overspend() {
        let now = day(2026, 12, 3, 15)
        let entries = [expense(500, day(2026, 12, 1))]

        let forecast = CashFlowForecaster.make(
            entries: entries,
            monthlyBudget: 100,
            now: now,
            calendar: calendar
        )

        XCTAssertTrue(forecast.isOver)
        XCTAssertEqual(forecast.remaining, -400, accuracy: 0.001)
        XCTAssertEqual(forecast.perDay, 0, accuracy: 0.001)
        XCTAssertEqual(forecast.todayLeft, 0, accuracy: 0.001)
    }

    func test_cashflow_without_data_is_empty() {
        let now = day(2026, 12, 3, 15)
        let forecast = CashFlowForecaster.make(
            entries: [],
            monthlyBudget: nil,
            now: now,
            calendar: calendar
        )

        XCTAssertEqual(forecast.basis, .none)
        XCTAssertFalse(forecast.hasData)
        XCTAssertEqual(forecast.perDay, 0, accuracy: 0.001)
    }

    func test_cashflow_counts_today_spending() {
        let now = day(2026, 12, 3, 15)
        var entries = stableHistory()
        entries.append(expense(200, day(2026, 12, 1)))
        entries.append(expense(50, day(2026, 12, 3, 9)))

        let forecast = CashFlowForecaster.make(
            entries: entries,
            monthlyBudget: 3000,
            now: now,
            calendar: calendar
        )

        XCTAssertEqual(forecast.todaySpent, 50, accuracy: 0.001)
        XCTAssertEqual(forecast.todayLeft, 2800.0 / 29.0 - 50, accuracy: 0.001)
    }

    // MARK: - 订阅体检

    func test_detects_monthly_subscription() {
        let now = day(2026, 12, 3, 15)
        let entries = [
            expense(15, day(2026, 9, 10), merchant: "网易云音乐"),
            expense(15, day(2026, 10, 10), merchant: "网易云音乐"),
            expense(15, day(2026, 11, 10), merchant: "网易云音乐")
        ]

        let detected = SubscriptionDetector.detect(from: entries, now: now, calendar: calendar)

        XCTAssertEqual(detected.count, 1)
        XCTAssertEqual(detected.first?.cycle, DetectedSubscription.Cycle.monthly)
        XCTAssertEqual(detected.first?.amount ?? 0, 15, accuracy: 0.001)
        XCTAssertEqual(detected.first?.annualCost ?? 0, 180, accuracy: 0.001)
        XCTAssertEqual(detected.first?.monthsCharged, 3)
    }

    /// 每周一次的外卖不是订阅
    func test_rejects_weekly_cadence() {
        let now = day(2026, 12, 3, 15)
        let entries = [
            expense(25, day(2026, 11, 3), merchant: "楼下小炒"),
            expense(25, day(2026, 11, 10), merchant: "楼下小炒"),
            expense(25, day(2026, 11, 17), merchant: "楼下小炒"),
            expense(25, day(2026, 11, 24), merchant: "楼下小炒")
        ]

        let detected = SubscriptionDetector.detect(from: entries, now: now, calendar: calendar)
        XCTAssertTrue(detected.isEmpty)
    }

    /// 金额忽高忽低的常去店铺，不算订阅
    func test_rejects_unstable_amounts() {
        let now = day(2026, 12, 3, 15)
        let entries = [
            expense(15, day(2026, 9, 10), merchant: "京东"),
            expense(260, day(2026, 10, 10), merchant: "京东"),
            expense(15, day(2026, 11, 10), merchant: "京东")
        ]

        let detected = SubscriptionDetector.detect(from: entries, now: now, calendar: calendar)
        XCTAssertTrue(detected.isEmpty)
    }

    func test_detects_yearly_subscription() {
        let now = day(2026, 12, 3, 15)
        let entries = [
            expense(488, day(2025, 12, 1), merchant: "某网盘年费"),
            expense(488, day(2026, 12, 1), merchant: "某网盘年费")
        ]

        let detected = SubscriptionDetector.detect(from: entries, now: now, calendar: calendar)

        XCTAssertEqual(detected.count, 1)
        XCTAssertEqual(detected.first?.cycle, DetectedSubscription.Cycle.yearly)
        XCTAssertEqual(detected.first?.annualCost ?? 0, 488, accuracy: 0.001)
    }

    /// 房租每月固定一次、金额一样，但它是居住成本不是订阅；
    /// 算进「订阅年化」会把那一栏变成几万块。
    func test_subscription_excludes_rent() {
        let now = day(2026, 12, 3, 15)
        let entries = [
            expense(3500, day(2026, 9, 1), category: "housing", note: "房租"),
            expense(3500, day(2026, 10, 1), category: "housing", note: "房租"),
            expense(3500, day(2026, 11, 1), category: "housing", note: "房租")
        ]

        let detected = SubscriptionDetector.detect(from: entries, now: now, calendar: calendar)
        XCTAssertTrue(detected.isEmpty)
    }

    func test_reserved_only_counts_due_this_month() {
        let now = day(2026, 12, 3, 15)
        let due = DetectedSubscription(
            id: "a",
            title: "A",
            cycle: .monthly,
            amount: 20,
            annualCost: 240,
            monthsCharged: 3,
            lastCharged: day(2026, 11, 10),
            nextDue: day(2026, 12, 10),
            sampleCount: 3
        )
        let alreadyCharged = DetectedSubscription(
            id: "b",
            title: "B",
            cycle: .monthly,
            amount: 30,
            annualCost: 360,
            monthsCharged: 3,
            lastCharged: day(2026, 11, 1),
            nextDue: day(2026, 12, 1),
            sampleCount: 3
        )

        let reserved = SubscriptionDetector.reservedThisMonth([due, alreadyCharged], now: now, calendar: calendar)
        XCTAssertEqual(reserved, 20, accuracy: 0.001)
    }

    // MARK: - 应急金 / 自由度

    func test_freedom_metrics() {
        let now = day(2026, 12, 3, 15)
        let metrics = FreedomCalculator.make(
            entries: stableHistory(),
            spendableCash: 9000,
            netWorth: 90_000,
            now: now,
            calendar: calendar
        )

        XCTAssertEqual(metrics.monthlySpend, 3000, accuracy: 0.001)
        XCTAssertEqual(metrics.emergencyMonths, 3, accuracy: 0.001)
        // 目标 = 3000 × 12 × 25 = 900000
        XCTAssertEqual(metrics.freedomPercent, 0.1, accuracy: 0.001)
        XCTAssertEqual(metrics.level, .okay)
    }

    func test_freedom_without_history_is_empty() {
        let now = day(2026, 12, 3, 15)
        let metrics = FreedomCalculator.make(
            entries: [],
            spendableCash: 1000,
            netWorth: 5000,
            now: now,
            calendar: calendar
        )

        XCTAssertFalse(metrics.hasData)
        XCTAssertEqual(metrics.emergencyMonths, 0, accuracy: 0.001)
        XCTAssertEqual(metrics.level, .noData)
    }

    // MARK: - 涨价

    func test_detects_merchant_price_rise() {
        let now = day(2026, 12, 3, 15)
        let entries = [
            expense(30, day(2026, 7, 10), merchant: "星巴克"),
            expense(30, day(2026, 8, 10), merchant: "星巴克"),
            expense(30, day(2026, 9, 1), merchant: "星巴克"),
            expense(40, day(2026, 10, 10), merchant: "星巴克"),
            expense(40, day(2026, 11, 10), merchant: "星巴克"),
            expense(40, day(2026, 12, 1), merchant: "星巴克")
        ]

        let report = InflationAnalyzer.make(entries: entries, now: now, calendar: calendar)

        XCTAssertEqual(report.shifts.count, 1)
        XCTAssertEqual(report.shifts.first?.change ?? 0, 1.0 / 3.0, accuracy: 0.01)
        XCTAssertEqual(report.overallChange ?? 0, 1.0 / 3.0, accuracy: 0.01)
    }

    func test_inflation_needs_samples_on_both_sides() {
        let now = day(2026, 12, 3, 15)
        let entries = [
            expense(30, day(2026, 11, 10), merchant: "星巴克"),
            expense(40, day(2026, 12, 1), merchant: "星巴克")
        ]

        let report = InflationAnalyzer.make(entries: entries, now: now, calendar: calendar)
        XCTAssertTrue(report.shifts.isEmpty)
        XCTAssertNil(report.overallChange)
        XCTAssertFalse(report.hasData)
    }

    /// 同一家店写法带空格、标点，必须归并成一家
    func test_merchant_identity_ignores_spaces() {
        let now = day(2026, 12, 3, 15)
        let entries = [
            expense(30, day(2026, 7, 10), merchant: "星巴克 咖啡"),
            expense(30, day(2026, 8, 10), merchant: "星巴克咖啡"),
            expense(40, day(2026, 10, 10), merchant: "星巴克·咖啡"),
            expense(40, day(2026, 11, 10), merchant: "星巴克，咖啡")
        ]

        let report = InflationAnalyzer.make(entries: entries, now: now, calendar: calendar)
        XCTAssertEqual(report.shifts.count, 1)
        XCTAssertEqual(report.shifts.first?.recentCount, 2)
    }

    // MARK: - 时间

    func test_time_profile_late_night_share() {
        let now = day(2026, 12, 3, 15)
        let entries = [
            expense(100, day(2026, 11, 20, 23)),
            expense(100, day(2026, 11, 21, 12))
        ]

        let profile = SpendTimeAnalyzer.make(entries: entries, now: now, calendar: calendar)

        XCTAssertEqual(profile.total, 200, accuracy: 0.001)
        XCTAssertEqual(profile.lateNightAmount, 100, accuracy: 0.001)
        XCTAssertEqual(profile.lateNightShare, 0.5, accuracy: 0.001)
        XCTAssertEqual(profile.peakAmount, 100, accuracy: 0.001)
    }

    func test_time_profile_is_empty_without_data() {
        let now = day(2026, 12, 3, 15)
        let profile = SpendTimeAnalyzer.make(entries: [], now: now, calendar: calendar)
        XCTAssertFalse(profile.hasData)
        XCTAssertEqual(profile.hourTotals.count, 24)
        XCTAssertEqual(profile.weekdayTotals.count, 7)
    }

    // MARK: - 自动预算

    /// 三个月里有一个月没花，也要摊到每个月，不能被中位数抹成 0
    func test_auto_budget_uses_monthly_average() {
        let now = day(2026, 12, 3, 15)
        let entries = [
            expense(300, day(2026, 9, 15), category: "eat"),
            expense(600, day(2026, 10, 15), category: "eat")
        ]

        let suggestions = AutoBudgetSuggester.suggest(from: entries, now: now, calendar: calendar)

        XCTAssertEqual(suggestions.count, 1)
        XCTAssertEqual(suggestions.first?.average ?? 0, 300, accuracy: 0.001)
        XCTAssertEqual(suggestions.first?.suggested ?? 0, 300, accuracy: 0.001)
    }

    func test_auto_budget_rounds_up_to_ten() {
        let now = day(2026, 12, 3, 15)
        let entries = [
            expense(333, day(2026, 9, 15), category: "eat"),
            expense(333, day(2026, 10, 15), category: "eat"),
            expense(334, day(2026, 11, 15), category: "eat")
        ]

        let suggestions = AutoBudgetSuggester.suggest(from: entries, now: now, calendar: calendar)
        XCTAssertEqual(suggestions.first?.average ?? 0, 333.333, accuracy: 0.01)
        XCTAssertEqual(suggestions.first?.suggested ?? 0, 340, accuracy: 0.001)
    }

    // MARK: - 机会成本 / 大额提醒

    func test_opportunity_cost_compounds() {
        XCTAssertEqual(OpportunityCost.futureValue(amount: 1000), 1790.85, accuracy: 0.05)
        XCTAssertEqual(OpportunityCost.futureValue(amount: 0), 0, accuracy: 0.001)
        XCTAssertEqual(OpportunityCost.daysOfLiving(amount: 200, dailySpend: 100), 2, accuracy: 0.001)
        XCTAssertEqual(OpportunityCost.daysOfLiving(amount: 200, dailySpend: 0), 0, accuracy: 0.001)
    }

    func test_impulse_threshold_uses_daily_average() {
        XCTAssertEqual(ImpulseGuard.threshold(dailyAverage: 100), 500, accuracy: 0.001)
        // 日均为 0 时不能变成"任何金额都提醒"
        XCTAssertEqual(ImpulseGuard.threshold(dailyAverage: 10), 200, accuracy: 0.001)
        XCTAssertTrue(ImpulseGuard.shouldWarn(amount: 600, dailyAverage: 100))
        XCTAssertFalse(ImpulseGuard.shouldWarn(amount: 400, dailyAverage: 100))
        XCTAssertFalse(ImpulseGuard.shouldWarn(amount: 600, dailyAverage: 0))
    }

    func test_daily_average_uses_spending_days() {
        let now = day(2026, 12, 3, 15)
        let entries = [
            expense(100, day(2026, 12, 1)),
            expense(100, day(2026, 12, 2))
        ]

        let average = ImpulseGuard.dailyAverage(from: entries, now: now, calendar: calendar)
        XCTAssertEqual(average, 100, accuracy: 0.001)
    }
}

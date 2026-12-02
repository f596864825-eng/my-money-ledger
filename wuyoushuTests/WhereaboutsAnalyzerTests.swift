import XCTest
@testable import AssetLife

/// 「钱去哪了」分析逻辑：不依赖 CoreData 和 UI，纯数据用例。
final class WhereaboutsAnalyzerTests: XCTestCase {

    private var calendar: Calendar!
    private var now: Date!

    override func setUp() {
        super.setUp()
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        cal.locale = Locale(identifier: "zh_CN")
        calendar = cal

        var components = DateComponents()
        components.year = 2026
        components.month = 12
        components.day = 2
        components.hour = 12
        now = cal.date(from: components)!
    }

    // MARK: - 构造

    private func day(_ month: Int, _ dayOfMonth: Int, year: Int = 2026) -> Date {
        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = dayOfMonth
        components.hour = 12
        return calendar.date(from: components)!
    }

    private func tx(
        _ amount: Double,
        _ month: Int,
        _ dayOfMonth: Int,
        category: String,
        sub: String? = nil,
        note: String? = nil,
        merchant: String? = nil
    ) -> WhereaboutsTx {
        WhereaboutsTx(
            amount: amount,
            date: day(month, dayOfMonth),
            categoryKey: category,
            subcategoryKey: sub,
            note: note,
            merchantName: merchant
        )
    }

    /// 11 月：房租 3500、话费 59、会员 25，加上一堆零散消费，合计 6427。
    private var november: [WhereaboutsTx] {
        var items: [WhereaboutsTx] = []

        items.append(tx(3500, 11, 1, category: "housing", sub: "rent"))
        items.append(tx(59, 11, 5, category: "other", note: "话费"))
        items.append(tx(25, 11, 8, category: "entertainment", note: "会员续费"))

        // 超市 3 次（高频，不能被当成固定支出）
        items.append(tx(210, 11, 6, category: "shopping", sub: "daily"))
        items.append(tx(188, 11, 14, category: "shopping", sub: "daily"))
        items.append(tx(220, 11, 22, category: "shopping", sub: "daily"))

        // 外卖 8 次，合计 256
        let takeout: [Double] = [25, 32, 28, 45, 38, 29, 33, 26]
        for (index, amount) in takeout.enumerated() {
            items.append(tx(amount, 11, 3 + index * 3, category: "dining", sub: "takeout"))
        }

        // 地铁 10 次，合计 40
        for index in 0..<10 {
            items.append(tx(4, 11, 2 + index * 2, category: "transport", sub: "metro"))
        }

        // 咖啡 15 次，合计 270
        for index in 0..<15 {
            items.append(tx(18, 11, 1 + index * 2, category: "dining", sub: "drink"))
        }

        items.append(tx(699, 11, 12, category: "shopping", sub: "clothes"))
        items.append(tx(260, 11, 9, category: "dining", sub: "gathering"))
        items.append(tx(180, 11, 20, category: "dining", sub: "gathering"))
        items.append(tx(320, 11, 18, category: "medical", sub: "clinic"))
        items.append(tx(200, 11, 27, category: "other", sub: "fine"))

        return items
    }

    /// 10 月：合计 4982，用来验证「和上月比」。
    private var october: [WhereaboutsTx] {
        var items: [WhereaboutsTx] = []

        items.append(tx(3500, 10, 1, category: "housing", sub: "rent"))
        items.append(tx(59, 10, 5, category: "other", note: "话费"))
        items.append(tx(25, 10, 8, category: "entertainment", note: "会员续费"))
        items.append(tx(200, 10, 7, category: "shopping", sub: "daily"))
        items.append(tx(190, 10, 21, category: "shopping", sub: "daily"))

        for index in 0..<12 {
            items.append(tx(30, 10, 2 + index * 2, category: "dining", sub: "takeout"))
        }
        for index in 0..<8 {
            items.append(tx(4, 10, 3 + index * 3, category: "transport", sub: "metro"))
        }
        for index in 0..<12 {
            items.append(tx(18, 10, 1 + index * 2, category: "dining", sub: "drink"))
        }

        items.append(tx(400, 10, 15, category: "shopping", sub: "clothes"))

        return items
    }

    private func novemberReport() -> WhereaboutsReport {
        WhereaboutsAnalyzer.makeReport(
            month: day(11, 1),
            snapshots: november + october,
            now: now,
            calendar: calendar
        )
    }

    // MARK: - 总数与底盘

    func test_month_total_matches_input() {
        let report = novemberReport()
        XCTAssertEqual(report.totalExpense, 6427, accuracy: 0.01)
        XCTAssertEqual(report.transactionCount, november.count)
    }

    func test_fixed_total_only_contains_real_recurring_bills() {
        let report = novemberReport()

        // 房租 3500 + 话费 59 + 会员 25
        XCTAssertEqual(report.fixedTotal, 3584, accuracy: 0.01)
        // 分类名走本地化，测试进程里可能是英文，所以这里只比数量和金额
        XCTAssertEqual(report.fixedItems.count, 3)
        XCTAssertEqual(report.fixedItems.first?.amount ?? 0, 3500, accuracy: 0.01)
    }

    /// 超市一个月 3 次、上月 2 次且金额接近，最容易被误判成"固定支出"。
    func test_frequent_shopping_is_not_treated_as_fixed() {
        let report = novemberReport()

        // 底盘里只有 3500 / 59 / 25 三项，618 不该出现
        XCTAssertEqual(report.fixedItems.count, 3)
        XCTAssertFalse(
            report.fixedItems.contains { abs($0.amount - 618) < 0.01 },
            "超市 618 元不应该被算进底盘"
        )

        let living = report.buckets.first { $0.id == "living" }
        XCTAssertEqual(living?.amount ?? 0, 658, accuracy: 0.01)
    }

    // MARK: - 分桶闭合

    func test_buckets_sum_equals_flexible_total() {
        let report = novemberReport()
        let sum = report.buckets.reduce(0.0) { $0 + $1.amount }

        XCTAssertEqual(sum, report.flexibleTotal, accuracy: 0.01)
        XCTAssertEqual(report.fixedTotal + sum, report.totalExpense, accuracy: 0.01)
        XCTAssertEqual(report.buckets.count, 4)
    }

    func test_bucket_amounts() {
        let report = novemberReport()
        let byID = Dictionary(uniqueKeysWithValues: report.buckets.map { ($0.id, $0.amount) })

        XCTAssertEqual(byID["eat"] ?? 0, 966, accuracy: 0.01)       // 外卖 256 + 咖啡 270 + 聚餐 440
        XCTAssertEqual(byID["living"] ?? 0, 658, accuracy: 0.01)    // 地铁 40 + 超市 618
        XCTAssertEqual(byID["want"] ?? 0, 699, accuracy: 0.01)      // 衣服
        XCTAssertEqual(byID["unexpected"] ?? 0, 520, accuracy: 0.01) // 看病 320 + 罚款 200
    }

    func test_fixed_share_is_sane() {
        let report = novemberReport()
        XCTAssertEqual(report.fixedShare, 3584.0 / 6427.0, accuracy: 0.001)
        XCTAssertTrue(report.fixedShare > 0 && report.fixedShare < 1)
    }

    // MARK: - 重复的小事

    func test_repeats_top_three_annualized() {
        let report = novemberReport()

        XCTAssertEqual(report.repeats.count, 3)
        // 咖啡的 groupingKey 是子分类 drink（标题会本地化，这里比 key）
        XCTAssertEqual(report.repeats.first?.id, "drink")
        XCTAssertEqual(report.repeats.first?.count, 15)
        // 270 / 30 天 × 365
        XCTAssertEqual(report.repeats.first?.annual ?? 0, 3285, accuracy: 1)
    }

    func test_repeats_excludes_big_tickets_and_low_frequency() {
        let report = novemberReport()
        let ids = Set(report.repeats.map { $0.id })

        XCTAssertFalse(ids.contains("daily"), "超市只出现 3 次，不该进重复清单")
        XCTAssertFalse(ids.contains("clothes"), "单笔 699 不算重复的小事")
        XCTAssertFalse(ids.contains("rent"), "房租在底盘里，不该重复出现")
    }

    // MARK: - 和上月比

    func test_comparison_delta_and_reason() {
        let report = novemberReport()
        guard let comparison = report.comparison else {
            return XCTFail("上月有完整数据，应该能给出对比")
        }

        XCTAssertEqual(comparison.delta, 1445, accuracy: 0.01)
        XCTAssertEqual(comparison.headline, "比上月多花 ¥1445")
        XCTAssertNotNil(comparison.reason)
    }

    func test_comparison_skipped_when_previous_month_is_sparse() {
        let sparse: [WhereaboutsTx] = [
            tx(3500, 10, 1, category: "housing", sub: "rent"),
            tx(50, 10, 2, category: "dining", sub: "lunch"),
            tx(30, 10, 3, category: "dining", sub: "lunch")
        ]

        let report = WhereaboutsAnalyzer.makeReport(
            month: day(11, 1),
            snapshots: november + sparse,
            now: now,
            calendar: calendar
        )

        XCTAssertNil(report.comparison, "上月只记了 3 天，不该硬给对比")
    }

    // MARK: - 跨月重复识别（非居住类）

    func test_monthly_recurring_non_housing_is_fixed() {
        let items: [WhereaboutsTx] = [
            tx(200, 10, 5, category: "entertainment", sub: "sport", note: "健身"),
            tx(200, 11, 5, category: "entertainment", sub: "sport", note: "健身"),
            tx(30, 11, 6, category: "dining", sub: "lunch")
        ]

        let report = WhereaboutsAnalyzer.makeReport(
            month: day(11, 1),
            snapshots: items,
            now: now,
            calendar: calendar
        )

        XCTAssertEqual(report.fixedTotal, 200, accuracy: 0.01)
        XCTAssertEqual(report.fixedItems.first?.title, "健身")
    }

    func test_amount_changed_too_much_is_not_fixed() {
        let items: [WhereaboutsTx] = [
            tx(200, 10, 5, category: "entertainment", sub: "sport", note: "健身"),
            tx(500, 11, 5, category: "entertainment", sub: "sport", note: "健身"),
            tx(30, 11, 6, category: "dining", sub: "lunch")
        ]

        let report = WhereaboutsAnalyzer.makeReport(
            month: day(11, 1),
            snapshots: items,
            now: now,
            calendar: calendar
        )

        XCTAssertEqual(report.fixedTotal, 0, accuracy: 0.01)
    }

    // MARK: - 边界

    func test_empty_month_does_not_crash() {
        let report = WhereaboutsAnalyzer.makeReport(
            month: day(9, 1),
            snapshots: november,
            now: now,
            calendar: calendar
        )

        XCTAssertTrue(report.isEmpty)
        XCTAssertEqual(report.totalExpense, 0, accuracy: 0.01)
        XCTAssertEqual(report.fixedShare, 0, accuracy: 0.001)
        XCTAssertTrue(report.buckets.isEmpty)
    }

    func test_zero_amount_transactions_do_not_break_ratio() {
        let items: [WhereaboutsTx] = [
            tx(0, 11, 3, category: "dining", sub: "lunch"),
            tx(0, 11, 9, category: "dining", sub: "lunch"),
            tx(120, 11, 12, category: "shopping", sub: "clothes")
        ]

        let report = WhereaboutsAnalyzer.makeReport(
            month: day(11, 1),
            snapshots: items,
            now: now,
            calendar: calendar
        )

        XCTAssertEqual(report.totalExpense, 120, accuracy: 0.01)
        XCTAssertEqual(report.fixedTotal, 0, accuracy: 0.01)
        XCTAssertEqual(report.flexibleTotal, 120, accuracy: 0.01)
    }
}

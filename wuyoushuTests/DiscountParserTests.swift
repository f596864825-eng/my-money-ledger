import XCTest
@testable import AssetLife

/// 优惠识别 + 优惠账本（旁挂表）的测试。
///
/// 每一条 `test_..._layout` 都对应一种真实截图版式。写这么细的理由和余额解析一样：
/// 认错一个数字，账里就多一笔不存在的「省下来的钱」，
/// 而用户很难发现是哪一次截图把它写歪的。
final class DiscountParserTests: XCTestCase {

    private func parse(_ text: String, paidHint: Double? = nil) -> DiscountSuggestion? {
        DiscountParser.parse(lines: text.components(separatedBy: "\n"), paidHint: paidHint)
    }

    // MARK: - 微信

    /// 用户真实那张：微信支付详情页，标签和金额被 OCR 拆成两行。
    /// 「摇优惠·银行卡多笔立减已优惠¥0.30」这一行里只有一个金额。
    func test_wechat_layout_split_lines() {
        let text = """
        10:14
        林记九鲤千里香馄饨
        -14.70
        原价
        ¥15.00
        优惠
        摇优惠·银行卡多笔立减已优惠¥0.30
        当前状态 支付成功
        收单机构 财付通支付科技有限公司
        支付时间 2026年12月6日 09:02:21
        支付方式 招商银行信用卡(4824)
        交易单号 4500000619202612061359901260
        经营单号 10117355332317965189340143639500
        """

        let result = parse(text)
        XCTAssertNotNil(result)
        XCTAssertEqual(result?.originalAmount ?? 0, 15.00, accuracy: 0.001)
        XCTAssertEqual(result?.discountAmount ?? 0, 0.30, accuracy: 0.001)
        XCTAssertEqual(result?.paidAmount ?? 0, 14.70, accuracy: 0.001)
        XCTAssertEqual(result?.source, .wechat)
    }

    /// 同一页，但 OCR 把「原价 ¥15.00」合成一行。
    func test_wechat_layout_merged_lines() {
        let text = """
        林记九鲤千里香馄饨
        -14.70
        原价 ¥15.00
        优惠 摇优惠·银行卡多笔立减已优惠¥0.30
        支付方式 招商银行信用卡(4824)
        """

        let result = parse(text)
        XCTAssertEqual(result?.originalAmount ?? 0, 15.00, accuracy: 0.001)
        XCTAssertEqual(result?.discountAmount ?? 0, 0.30, accuracy: 0.001)
        XCTAssertEqual(result?.paidAmount ?? 0, 14.70, accuracy: 0.001)
    }

    /// 优惠名目里那个「摇优惠·银行卡多笔立减」要能提出来当标签。
    func test_wechat_label_is_extracted() {
        let result = parse("""
        -14.70
        原价 ¥15.00
        优惠 摇优惠·银行卡多笔立减已优惠¥0.30
        """)
        XCTAssertEqual(result?.label, "摇优惠·银行卡多笔立减")
    }

    // MARK: - 支付宝

    func test_alipay_layout_three_rows() {
        let result = parse("""
        付款详情
        -23.80
        原价 ¥25.00
        优惠 -1.20
        实付 ¥23.80
        支付方式 花呗
        """)
        XCTAssertEqual(result?.originalAmount ?? 0, 25.00, accuracy: 0.001)
        XCTAssertEqual(result?.discountAmount ?? 0, 1.20, accuracy: 0.001)
        XCTAssertEqual(result?.paidAmount ?? 0, 23.80, accuracy: 0.001)
    }

    /// 只有原价和合计，优惠靠「原价 − 实付」反推。
    func test_alipay_layout_derives_discount() {
        let result = parse("""
        麦当劳(万象城店)
        -23.80
        原价 ¥25.00
        合计 ¥23.80
        """)
        XCTAssertEqual(result?.discountAmount ?? 0, 1.20, accuracy: 0.001)
    }

    // MARK: - 银行

    func test_bank_layout() {
        let result = parse("""
        招商银行
        交易详情
        消费金额 ¥128.00
        优惠金额 ¥8.00
        实付金额 ¥120.00
        交易时间 2026-12-06 12:31
        卡号 6225********4824
        """)
        XCTAssertEqual(result?.originalAmount ?? 0, 128.00, accuracy: 0.001)
        XCTAssertEqual(result?.discountAmount ?? 0, 8.00, accuracy: 0.001)
        XCTAssertEqual(result?.paidAmount ?? 0, 120.00, accuracy: 0.001)
        XCTAssertEqual(result?.source, .bank)
    }

    // MARK: - 边界

    /// 认不出是哪家的时候给 .unknown，别乱猜——猜错只影响一个小图标，但没必要
    func test_source_unknown_without_brand_words() {
        let result = parse("""
        某小店
        -15.00
        原价 ¥16.00
        优惠 ¥1.00
        """)
        XCTAssertEqual(result?.source, .unknown)
    }

    /// 只有优惠行 + 顶部那个大数字
    func test_discount_only_with_hero_amount() {
        let result = parse("""
        瑞幸咖啡
        -9.90
        优惠 已优惠¥0.10
        """)
        XCTAssertEqual(result?.originalAmount ?? 0, 10.00, accuracy: 0.001)
        XCTAssertEqual(result?.discountAmount ?? 0, 0.10, accuracy: 0.001)
    }

    /// 完全没优惠的普通账单 → 不能瞎编一个优惠出来
    func test_plain_bill_returns_nil() {
        XCTAssertNil(parse("""
        便利店
        -5.00
        当前状态 支付成功
        支付方式 零钱
        """))
    }

    /// 「8.8折」是折扣率，不是 8 块 8 的优惠。
    func test_discount_ratio_is_not_amount() {
        let result = parse("""
        某咖啡店
        -18.00
        原价 ¥20.00
        折扣 8.8折
        """)
        XCTAssertEqual(result?.discountAmount ?? 0, 2.00, accuracy: 0.001)
    }

    /// 带 ¥ 的折扣行（「8折 已省¥5」）还是要把 5 认成钱
    func test_discount_ratio_with_amount() {
        let result = parse("""
        -15.00
        原价 ¥20.00
        8折 已省¥5.00
        """)
        XCTAssertEqual(result?.discountAmount ?? 0, 5.00, accuracy: 0.001)
    }

    /// 0 元购：优惠等于原价
    func test_free_order_discount_equals_original() {
        let result = parse("""
        某小店
        -0.00
        原价 ¥0.10
        优惠 ¥0.10
        """)
        XCTAssertEqual(result?.originalAmount ?? 0, 0.10, accuracy: 0.001)
        XCTAssertEqual(result?.paidAmount ?? 0, 0.00, accuracy: 0.001)
    }

    /// 交易单号里那串数字不能被当成金额
    func test_order_number_is_ignored() {
        let result = parse("""
        交易单号 4200001856202612030
        -14.70
        原价 ¥15.00
        优惠 已优惠¥0.30
        """)
        XCTAssertEqual(result?.discountAmount ?? 0, 0.30, accuracy: 0.001)
    }

    /// 全角数字：OCR 从某些截图里就会吐全角
    func test_full_width_digits() {
        let result = parse("""
        －１４．７０
        原价 ￥１５．００
        优惠 已优惠￥０．３０
        """)
        XCTAssertEqual(result?.originalAmount ?? 0, 15.00, accuracy: 0.001)
        XCTAssertEqual(result?.paidAmount ?? 0, 14.70, accuracy: 0.001)
    }

    /// 优惠金额被折到下一行
    func test_discount_amount_on_next_line() {
        let result = parse("""
        -14.70
        原价 ¥15.00
        优惠
        ¥0.30
        支付方式 零钱
        """)
        XCTAssertEqual(result?.discountAmount ?? 0, 0.30, accuracy: 0.001)
    }

    /// 千分位
    func test_thousand_separator() {
        let result = parse("""
        -1234.56
        原价 ¥1,300.00
        优惠 ¥65.44
        """)
        XCTAssertEqual(result?.originalAmount ?? 0, 1300.00, accuracy: 0.001)
        XCTAssertEqual(result?.paidAmount ?? 0, 1234.56, accuracy: 0.001)
    }

    /// 日期时间里的数字不能当金额
    func test_time_is_not_amount() {
        XCTAssertNil(parse("""
        -15.00
        交易时间 2026年12月6日 09:02:21
        """))
    }

    /// 退款页：退款金额不是优惠
    func test_refund_page_returns_nil() {
        XCTAssertNil(parse("""
        退款详情
        +14.70
        退款金额 ¥14.70
        原订单金额 ¥15.00
        """))
    }

    /// 优惠比原价还大 —— 脏数据必须挡住，不然「已省」会算出一个负数原价
    func test_discount_larger_than_original_is_rejected() {
        XCTAssertNil(parse("""
        -1.00
        原价 ¥1.00
        优惠 ¥5.00
        """))
    }

    // MARK: - 金额纠正

    /// 交易解析器把原价挑成了实付时，resolvedPaid 要把它改回实付。
    func test_resolved_paid_fixes_original_picked_as_amount() {
        let suggestion = DiscountSuggestion(
            originalAmount: 15.00,
            discountAmount: 0.30,
            paidAmount: 14.70,
            source: .wechat,
            label: nil,
            confidence: 0.95
        )
        XCTAssertEqual(
            DiscountParser.resolvedPaid(parsedAmount: 15.00, suggestion: suggestion),
            14.70,
            accuracy: 0.001
        )
    }

    /// 交易解析器本来挑对了，就不要动它
    func test_resolved_paid_keeps_correct_amount() {
        let suggestion = DiscountSuggestion(
            originalAmount: 15.00,
            discountAmount: 0.30,
            paidAmount: 14.70,
            source: .wechat,
            label: nil,
            confidence: 0.95
        )
        XCTAssertEqual(
            DiscountParser.resolvedPaid(parsedAmount: 14.70, suggestion: suggestion),
            14.70,
            accuracy: 0.001
        )
    }

    // MARK: - 优惠账本

    private func makeStore() -> DiscountStore {
        let suite = "discount.tests." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        return DiscountStore(defaults: defaults, storageKey: "records")
    }

    func test_store_attach_and_lookup() {
        let store = makeStore()
        let id = UUID()
        store.attach(transactionID: id, originalAmount: 15.00, discountAmount: 0.30, occurredOn: Date())

        XCTAssertEqual(store.record(for: id)?.discountAmount ?? 0, 0.30, accuracy: 0.001)
        XCTAssertEqual(store.record(for: id)?.originalAmount ?? 0, 15.00, accuracy: 0.001)
        XCTAssertEqual(store.savedAmount(for: id) ?? 0, 0.30, accuracy: 0.001)
    }

    /// 优惠 0 或者优惠比原价大，attach 直接拒绝，不写脏数据
    func test_store_rejects_insane_records() {
        let store = makeStore()
        let zero = UUID()
        store.attach(transactionID: zero, originalAmount: 10, discountAmount: 0, occurredOn: Date())
        XCTAssertNil(store.record(for: zero))

        let tooBig = UUID()
        store.attach(transactionID: tooBig, originalAmount: 1, discountAmount: 5, occurredOn: Date())
        XCTAssertNil(store.record(for: tooBig))
    }

    /// 月份归属认交易日期，不认录入时间
    func test_store_month_attribution_uses_transaction_date() {
        let store = makeStore()
        let calendar = Calendar.current
        let lastMonth = calendar.date(byAdding: .month, value: -1, to: Date())!

        store.attach(transactionID: UUID(), originalAmount: 100, discountAmount: 5, occurredOn: lastMonth)
        store.attach(transactionID: UUID(), originalAmount: 50, discountAmount: 2, occurredOn: Date())

        XCTAssertEqual(store.totalSaved(inMonthOf: Date()), 2.00, accuracy: 0.001)
        XCTAssertEqual(store.totalSaved(inMonthOf: lastMonth), 5.00, accuracy: 0.001)
        XCTAssertEqual(store.count(inMonthOf: Date()), 1)
    }

    /// 退款之后那笔优惠不再计入「已省」
    func test_store_refund_excludes_saving() {
        let store = makeStore()
        let id = UUID()
        store.attach(transactionID: id, originalAmount: 15.00, discountAmount: 0.30, occurredOn: Date())
        XCTAssertEqual(store.totalSaved(inMonthOf: Date()), 0.30, accuracy: 0.001)

        store.markRefunded(for: id)
        XCTAssertEqual(store.totalSaved(inMonthOf: Date()), 0, accuracy: 0.001)
        XCTAssertNil(store.savedAmount(for: id))

        // 撤销退款之后回来
        store.clearRefunded(for: id)
        XCTAssertEqual(store.totalSaved(inMonthOf: Date()), 0.30, accuracy: 0.001)
    }

    /// 编辑账单时改了日期，优惠要跟着换月份
    func test_store_moves_month_when_date_changes() {
        let store = makeStore()
        let id = UUID()
        let lastMonth = Calendar.current.date(byAdding: .month, value: -1, to: Date())!
        store.attach(transactionID: id, originalAmount: 100, discountAmount: 7, occurredOn: Date())
        store.updateOccurredOn(for: id, date: lastMonth)

        XCTAssertEqual(store.totalSaved(inMonthOf: Date()), 0, accuracy: 0.001)
        XCTAssertEqual(store.totalSaved(inMonthOf: lastMonth), 7.00, accuracy: 0.001)
    }

    /// 同一条记录写两次不会变成两条
    func test_store_upsert_keeps_single_record() {
        let store = makeStore()
        let id = UUID()
        store.attach(transactionID: id, originalAmount: 15, discountAmount: 1, occurredOn: Date())
        store.attach(transactionID: id, originalAmount: 20, discountAmount: 2, occurredOn: Date())

        XCTAssertEqual(store.records.count, 1)
        XCTAssertEqual(store.record(for: id)?.discountAmount ?? 0, 2.00, accuracy: 0.001)
    }

    /// 删除后不再有记录
    func test_store_remove() {
        let store = makeStore()
        let id = UUID()
        store.attach(transactionID: id, originalAmount: 15, discountAmount: 1, occurredOn: Date())
        store.remove(for: id)
        XCTAssertNil(store.record(for: id))
        XCTAssertEqual(store.records.count, 0)
    }

    /// 月份列表：去重、倒序
    func test_summary_months_are_unique_and_sorted() {
        let calendar = Calendar.current
        let now = Date()
        let lastMonth = calendar.date(byAdding: .month, value: -1, to: now)!
        let records = [
            PurchaseDiscount(id: UUID(), originalAmount: 10, discountAmount: 1, occurredOn: now),
            PurchaseDiscount(id: UUID(), originalAmount: 10, discountAmount: 1, occurredOn: now),
            PurchaseDiscount(id: UUID(), originalAmount: 10, discountAmount: 1, occurredOn: lastMonth)
        ]
        let months = DiscountSummary.months(in: records, calendar: calendar)
        XCTAssertEqual(months.count, 2)
        XCTAssertTrue(months[0] > months[1])
    }
}

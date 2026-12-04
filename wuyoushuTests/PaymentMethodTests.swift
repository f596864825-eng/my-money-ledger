import XCTest
import CoreGraphics
@testable import AssetLife

/// 付款方式：平台（微信/支付宝）+ 工具（信用卡尾号/花呗/零钱）+ 月度统计分组。
final class PaymentMethodTests: XCTestCase {

    // MARK: - 老数据兼容

    /// 库里已经存着的 wechat / credit / huabei 必须还能读出来，
    /// 否则一升级历史账单的付款方式全变空白。
    func test_legacy_single_keys_still_decode() {
        XCTAssertEqual(PaymentMethod.fromStorage("wechat")?.storageKey, "wechat|balance")
        XCTAssertEqual(PaymentMethod.fromStorage("alipay")?.storageKey, "alipay|balance")
        XCTAssertEqual(PaymentMethod.fromStorage("huabei")?.storageKey, "alipay|huabei")
        XCTAssertEqual(PaymentMethod.fromStorage("credit")?.storageKey, "bank|credit")
        XCTAssertEqual(PaymentMethod.fromStorage("debit")?.storageKey, "bank|debit")
        XCTAssertEqual(PaymentMethod.fromStorage("cash")?.storageKey, "cash|cash")

        XCTAssertNil(PaymentMethod.fromStorage(nil))
        XCTAssertNil(PaymentMethod.fromStorage(""))
        XCTAssertNil(PaymentMethod.fromStorage("完全不认识的东西"))
    }

    func test_composite_key_roundtrip() {
        let method = PaymentMethod(platform: .wechat, tool: .credit, last4: "1234")
        XCTAssertEqual(method.storageKey, "wechat|credit|1234")
        XCTAssertEqual(PaymentMethod.fromStorage("wechat|credit|1234")?.storageKey, method.storageKey)
        XCTAssertEqual(PaymentMethod.fromStorage("wechat|credit|1234")?.last4, "1234")
    }

    // MARK: - 字段解析

    func test_parse_wechat_card_field() {
        let method = PaymentMethodParser.parseField("招商银行信用卡(1234)")
        XCTAssertEqual(method?.platform, .bank)
        XCTAssertEqual(method?.tool, .credit)
        XCTAssertEqual(method?.last4, "1234")
        XCTAssertEqual(method?.storageKey, "bank|credit|1234")
    }

    func test_parse_full_width_brackets() {
        let method = PaymentMethodParser.parseField("中国银行储蓄卡（6277）")
        XCTAssertEqual(method?.tool, .debit)
        XCTAssertEqual(method?.last4, "6277")
    }

    func test_parse_balance_huabei_cash() {
        XCTAssertEqual(PaymentMethodParser.parseField("零钱")?.storageKey, "wechat|balance")
        XCTAssertEqual(PaymentMethodParser.parseField("微信零钱")?.storageKey, "wechat|balance")
        XCTAssertEqual(PaymentMethodParser.parseField("花呗")?.storageKey, "alipay|huabei")
        XCTAssertEqual(PaymentMethodParser.parseField("余额宝")?.storageKey, "alipay|balance")
        XCTAssertEqual(PaymentMethodParser.parseField("支付宝余额")?.storageKey, "alipay|balance")
        XCTAssertEqual(PaymentMethodParser.parseField("现金")?.storageKey, "cash|cash")
        XCTAssertEqual(PaymentMethodParser.parseField("微信支付")?.storageKey, "wechat|balance")
    }

    /// 金额里也有 4 位数字，绝不能被当成卡号
    func test_amount_is_never_read_as_last4() {
        XCTAssertNil(PaymentMethodParser.extractLast4(from: "¥1234.00"))
        XCTAssertNil(PaymentMethodParser.extractLast4(from: "35.00"))
        XCTAssertNil(PaymentMethodParser.parseField("1234"))
        XCTAssertEqual(PaymentMethodParser.extractLast4(from: "卡号(4521)"), "4521")
        XCTAssertEqual(PaymentMethodParser.extractLast4(from: "尾号 8899"), "8899")
    }

    // MARK: - 整页截图

    /// 微信详情页：标题和值被 OCR 拆成两行
    func test_evidence_wechat_detail_split_lines() {
        let text = """
        转账-转给张三
        -35.00
        当前状态
        支付成功
        支付方式
        招商银行信用卡(1234)
        转账时间
        2026年12月1日 12:33:12
        转账单号
        1000050001202612011234567890
        """
        let method = PaymentMethodParser.parseEvidence(in: text)
        XCTAssertEqual(method?.storageKey, "bank|credit|1234")
    }

    /// 支付宝详情页：标题和值在同一行
    func test_evidence_alipay_detail_inline() {
        let text = """
        账单详情
        美团外卖
        -35.00
        交易成功
        创建时间 2026-12-01 12:33:12
        付款时间 2026-12-01 12:33:20
        付款方式 花呗
        商品说明 美团外卖订单
        商户订单号 20261201123320
        """
        let method = PaymentMethodParser.parseEvidence(in: text)
        XCTAssertEqual(method?.storageKey, "alipay|huabei")
    }

    func test_evidence_wechat_balance() {
        let text = """
        微信支付
        支付方式
        零钱
        转账时间 2026-12-01 09:00:00
        """
        XCTAssertEqual(PaymentMethodParser.parseEvidence(in: text)?.storageKey, "wechat|balance")
    }

    /// 页面里只有商户名和金额，没有付款方式 → 不许瞎猜
    func test_evidence_without_payment_returns_nil() {
        let text = """
        美团外卖
        -35.00
        2026年12月1日 12:33:12
        """
        XCTAssertNil(PaymentMethodParser.parseEvidence(in: text))
    }

    // MARK: - 展示名 → 再解析（导入/导出往返）

    func test_title_roundtrip() {
        let cases: [(PaymentMethod, String?, String)] = [
            (PaymentMethod(platform: .wechat, tool: .credit, last4: "1234"), "招行信用卡", "微信·招行信用卡(1234)"),
            (PaymentMethod(platform: .alipay, tool: .huabei), nil, "支付宝·花呗"),
            (PaymentMethod(platform: .wechat, tool: .balance), nil, "微信·零钱"),
            (PaymentMethod(platform: .alipay, tool: .balance), nil, "支付宝·余额"),
            (PaymentMethod(platform: .bank, tool: .credit, last4: "8899"), nil, "信用卡(8899)"),
            (PaymentMethod(platform: .cash, tool: .cash), nil, "现金")
        ]
        for (method, cardName, label) in cases {
            XCTAssertEqual(method.title(cardName: cardName), label)
            XCTAssertEqual(PaymentMethodParser.parseField(label)?.storageKey, method.storageKey, "解析失败：\(label)")
        }
    }

    // MARK: - 分组键

    func test_group_key_merges_same_card_across_platforms() {
        let viaWechat = PaymentMethod(platform: .wechat, tool: .credit, last4: "1234")
        let viaAlipay = PaymentMethod(platform: .alipay, tool: .credit, last4: "1234")
        XCTAssertEqual(viaWechat.groupKey, viaAlipay.groupKey, "同一张卡不该被拆成两行")

        let wechatBalance = PaymentMethod(platform: .wechat, tool: .balance)
        let alipayBalance = PaymentMethod(platform: .alipay, tool: .balance)
        XCTAssertNotEqual(wechatBalance.groupKey, alipayBalance.groupKey, "零钱和余额要分开看")

        let anotherCard = PaymentMethod(platform: .wechat, tool: .credit, last4: "5678")
        XCTAssertNotEqual(viaWechat.groupKey, anotherCard.groupKey, "两张不同的卡不能并成一行")
    }

    // MARK: - 账单解析端到端

    func test_bill_parser_fills_payment_from_detail_page() {
        let text = """
        转账-转给张三
        -35.00
        当前状态
        支付成功
        支付方式
        招商银行信用卡(1234)
        转账时间
        2026年12月1日 12:33:12
        """
        guard let table = BillTextParser.parse(text) else {
            return XCTFail("解析失败")
        }
        XCTAssertEqual(table.rows.count, 1)
        guard let row = table.rows.first else { return }
        XCTAssertEqual(row.count, 6)
        XCTAssertEqual(row[1], "支出")
        XCTAssertEqual(row[2], "35.00")
        XCTAssertEqual(row[5], "信用卡(1234)", "付款方式要落到「账户」列")
        XCTAssertTrue(row[0].hasPrefix("2026-12-01"))
    }

    /// 转账单号夹在金额和日期中间，不能被当成金额（曾经的 bug）
    func test_bill_parser_ignores_order_number_as_amount() {
        let text = """
        转账-转给张三
        -35.00
        转账单号
        1000050001202612011234567890
        转账时间
        2026年12月1日 12:33:12
        """
        guard let table = BillTextParser.parse(text) else {
            return XCTFail("解析失败")
        }
        XCTAssertEqual(table.rows.count, 1)
        XCTAssertEqual(table.rows.first?[2], "35.00")
    }

    /// 老的手写文本（没有支付方式）不能因为新逻辑变成一堆垃圾账户
    func test_freeform_without_payment_keeps_account_empty() {
        let text = """
        2026-11-03 12:00 星巴克 -35.00
        2026-11-04 19:30 地铁 -6.00
        """
        guard let table = BillTextParser.parse(text) else {
            return XCTFail("解析失败")
        }
        XCTAssertEqual(table.rows.count, 2)
        XCTAssertTrue(table.rows.allSatisfy { $0[5].isEmpty })
    }

    // MARK: - 老展示位

    func test_fund_account_find_understands_composite_key() {
        let found = FundAccount.find(key: "wechat|credit|1234")
        XCTAssertNotNil(found)
        XCTAssertEqual(found?.emoji, "💳")
        XCTAssertTrue(found?.name.contains("1234") ?? false)

        // 老 key 保持不变，避免历史账显示错
        XCTAssertEqual(FundAccount.find(key: "wechat")?.name, "微信")
        XCTAssertEqual(FundAccount.find(key: "huabei")?.name, "花呗")
        XCTAssertNil(FundAccount.find(key: "bank|unknown"))
    }

    // MARK: - 月度聚合

    func test_aggregate_merges_same_card_across_platforms() {
        let rows = PaymentMethodAggregator.aggregate([
            .init(amount: 100, fundAccountKey: "wechat|credit|1234"),
            .init(amount: 250, fundAccountKey: "alipay|credit|1234")
        ], cardNames: ["1234": "招行信用卡"])

        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows.first?.amount ?? 0, 350, accuracy: 0.001)
        XCTAssertEqual(rows.first?.count, 2)
        XCTAssertEqual(rows.first?.title, "招行信用卡(1234)")
    }

    func test_aggregate_keeps_different_cards_apart() {
        let rows = PaymentMethodAggregator.aggregate([
            .init(amount: 100, fundAccountKey: "wechat|credit|1234"),
            .init(amount: 200, fundAccountKey: "wechat|credit|5678")
        ], cardNames: ["1234": "招行信用卡", "5678": "交行信用卡"])

        XCTAssertEqual(rows.count, 2)
        XCTAssertEqual(rows.first?.title, "交行信用卡(5678)", "金额大的排前面")
        XCTAssertEqual(rows.first?.amount ?? 0, 200, accuracy: 0.001)
    }

    func test_aggregate_splits_wechat_balance_and_alipay_balance() {
        let rows = PaymentMethodAggregator.aggregate([
            .init(amount: 30, fundAccountKey: "wechat|balance"),
            .init(amount: 70, fundAccountKey: "alipay|balance")
        ])
        XCTAssertEqual(rows.count, 2)
        XCTAssertEqual(Set(rows.map { $0.title }), Set(["微信·零钱", "支付宝·余额"]))
    }

    func test_aggregate_keeps_unrecorded_payment_separate() {
        let rows = PaymentMethodAggregator.aggregate([
            .init(amount: 60, fundAccountKey: nil),
            .init(amount: 40, fundAccountKey: "完全不认识"),
            .init(amount: 20, fundAccountKey: "cash|cash")
        ])
        let unset = rows.first { $0.key == "unset" }
        XCTAssertEqual(unset?.amount ?? 0, 100, accuracy: 0.001)
        XCTAssertEqual(unset?.count, 2)
        XCTAssertEqual(unset?.title, "未记录付款方式")
    }

    func test_aggregate_ignores_zero_and_negative_amounts() {
        let rows = PaymentMethodAggregator.aggregate([
            .init(amount: 0, fundAccountKey: "wechat|balance"),
            .init(amount: -50, fundAccountKey: "wechat|balance")
        ])
        XCTAssertTrue(rows.isEmpty)
    }

    func test_aggregate_supports_legacy_keys() {
        // 老账单存的是 wechat / credit / huabei，不能因为升级就从统计里消失
        let rows = PaymentMethodAggregator.aggregate([
            .init(amount: 10, fundAccountKey: "wechat"),
            .init(amount: 20, fundAccountKey: "huabei"),
            .init(amount: 30, fundAccountKey: "credit")
        ])
        XCTAssertEqual(rows.count, 3)
        XCTAssertEqual(rows.first?.title, "信用卡")
        XCTAssertEqual(rows.first?.amount ?? 0, 30, accuracy: 0.001)
    }

    /// OCR 漏掉「支付方式」标题时，带尾号的卡名要能认出来，
    /// 但括号里的 1234 绝不能被当成金额。
    func test_card_line_without_label_is_detected_but_not_amount() {
        let text = """
        星巴克
        -35.00
        2026年12月1日 12:33:12
        招商银行信用卡(1234)
        """
        XCTAssertEqual(PaymentMethodParser.parseEvidence(in: text)?.storageKey, "bank|credit|1234")

        guard let table = BillTextParser.parse(text) else { return XCTFail("解析失败") }
        XCTAssertEqual(table.rows.count, 1)
        XCTAssertEqual(table.rows.first?[2], "35.00")
        XCTAssertEqual(table.rows.first?[5], "信用卡(1234)")
    }

    /// 商户名叫「信用卡还款」时，不能把整笔标成信用卡付的
    func test_merchant_named_credit_repayment_does_not_hijack() {
        let text = """
        信用卡还款
        -500.00
        2026年12月2日 10:00:00
        """
        XCTAssertNil(PaymentMethodParser.parseEvidence(in: text))
        XCTAssertEqual(BillTextParser.detectFundAccountName(in: "信用卡还款"), "")

        guard let table = BillTextParser.parse(text) else { return XCTFail("解析失败") }
        XCTAssertTrue(table.rows.first?[5].isEmpty ?? false)
    }

    /// 只写「信用卡」而没有尾号，也不该硬认成某张卡
    func test_credit_card_without_last4_is_not_guessed_per_line() {
        XCTAssertEqual(BillTextParser.detectFundAccountName(in: "招商银行信用卡"), "")
        XCTAssertEqual(BillTextParser.detectFundAccountName(in: "招行信用卡(1234)"), "信用卡(1234)")
    }

    /// 同一张卡既有微信付、又有支付宝付时，标题不能带平台前缀，
    /// 也不能因为记录顺序不同就变样（这是测试抓出来的真 bug）。
    func test_credit_group_title_is_stable_regardless_of_order() {
        let names = ["1234": "招行信用卡"]
        let first = PaymentMethodAggregator.aggregate([
            .init(amount: 10, fundAccountKey: "alipay|credit|1234"),
            .init(amount: 20, fundAccountKey: "wechat|credit|1234")
        ], cardNames: names)
        let second = PaymentMethodAggregator.aggregate([
            .init(amount: 20, fundAccountKey: "wechat|credit|1234"),
            .init(amount: 10, fundAccountKey: "alipay|credit|1234")
        ], cardNames: names)

        XCTAssertEqual(first.first?.title, "招行信用卡(1234)")
        XCTAssertEqual(second.first?.title, "招行信用卡(1234)")
        XCTAssertEqual(first.first?.amount ?? 0, 30, accuracy: 0.001)
    }

    // MARK: - 平台内选卡（「微信里的哪张卡」）

    /// 微信里必须能选到每一张卡，而不是只给一个抽象的「信用卡」。
    func test_wechat_sources_list_every_card() {
        let cards = [
            CreditCard(name: "招行信用卡", last4: "1234"),
            CreditCard(name: "中信信用卡", last4: "5678")
        ]
        let sources = PaymentMethod.sources(for: .wechat, cards: cards).map { $0.storageKey }

        XCTAssertTrue(sources.contains("wechat|balance"), "微信要有零钱")
        XCTAssertTrue(sources.contains("wechat|credit|1234"))
        XCTAssertTrue(sources.contains("wechat|credit|5678"))
        XCTAssertTrue(sources.contains("wechat|debit"), "储蓄卡也要有一个落点")
    }

    /// 支付宝里除了余额、花呗，也要能选到同一批卡。
    func test_alipay_sources_include_balance_huabei_and_cards() {
        let cards = [CreditCard(name: "招行信用卡", last4: "1234")]
        let sources = PaymentMethod.sources(for: .alipay, cards: cards).map { $0.storageKey }

        XCTAssertTrue(sources.contains("alipay|balance"))
        XCTAssertTrue(sources.contains("alipay|huabei"))
        XCTAssertTrue(sources.contains("alipay|credit|1234"))
        XCTAssertTrue(sources.contains("alipay|debit"))
    }

    /// 同一个尾号，微信和支付宝是两条不同的付款来源，不能合并。
    func test_same_card_in_wechat_and_alipay_are_different_sources() {
        let wechat = PaymentMethod(platform: .wechat, tool: .credit, last4: "1234")
        let alipay = PaymentMethod(platform: .alipay, tool: .credit, last4: "1234")

        XCTAssertNotEqual(wechat.storageKey, alipay.storageKey)
        XCTAssertEqual(wechat.storageKey, "wechat|credit|1234")
        XCTAssertEqual(alipay.storageKey, "alipay|credit|1234")
        // 但统计时是同一张卡，要并成一行
        XCTAssertEqual(wechat.groupKey, alipay.groupKey)
    }

    /// 笼统的「微信·储蓄卡」和「支付宝·储蓄卡」说不清是不是同一张，必须分开统计。
    func test_generic_debit_is_split_by_platform() {
        let wechat = PaymentMethod(platform: .wechat, tool: .debit)
        let alipay = PaymentMethod(platform: .alipay, tool: .debit)

        XCTAssertNotEqual(wechat.groupKey, alipay.groupKey)
        XCTAssertEqual(wechat.groupTitle(), "微信·储蓄卡")
        XCTAssertEqual(alipay.groupTitle(), "支付宝·储蓄卡")
    }

    /// 同一张卡跨平台统计时，要能看出各平台分别花了多少。
    func test_aggregate_keeps_platform_breakdown() {
        let rows = PaymentMethodAggregator.aggregate([
            .init(amount: 100, fundAccountKey: "wechat|credit|1234"),
            .init(amount: 50, fundAccountKey: "alipay|credit|1234")
        ], cardNames: ["1234": "招行信用卡"])

        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows.first?.amount ?? 0, 150, accuracy: 0.001)
        XCTAssertEqual(rows.first?.platformAmounts["微信"] ?? 0, 100, accuracy: 0.001)
        XCTAssertEqual(rows.first?.platformAmounts["支付宝"] ?? 0, 50, accuracy: 0.001)
        XCTAssertNotNil(rows.first?.platformBreakdownText)
    }

    /// 只有一个平台时不必显示拆分，免得每个卡片都挂一行废话。
    func test_aggregate_hides_breakdown_for_single_platform() {
        let rows = PaymentMethodAggregator.aggregate([
            .init(amount: 100, fundAccountKey: "wechat|credit|1234")
        ], cardNames: ["1234": "招行信用卡"])

        XCTAssertNil(rows.first?.platformBreakdownText)
    }

    // MARK: - 截图识别出来的付款信息

    /// 微信详情页「支付方式」下面写的是哪张卡，识别后必须能落到具体那张卡上，
    /// 不能只留下一个「银行卡」。
    func test_wechat_ocr_reads_the_actual_card() {
        let text = """
        微信支付
        转账
        -35.00
        当前状态 支付成功
        支付方式
        招商银行储蓄卡(1234)
        转账时间 2026-12-03 10:00:00
        转账单号 1000050001202612031234
        """

        let transactions = WechatTransactionParser.parse(text: text)
        XCTAssertEqual(transactions.first?.fundName, "wechat|debit|1234")
    }

    /// 支付宝「付款方式」写信用卡时，要认出是哪张、并且归到支付宝。
    func test_alipay_ocr_reads_the_actual_card() {
        let text = """
        账单详情
        -66.00
        商户名称 星巴克
        付款方式 招商银行信用卡(5678)
        交易成功
        """

        let transactions = AlipayTransactionParser.parse(text: text)
        XCTAssertEqual(transactions.first?.fundName, "alipay|credit|5678")
    }

    /// 只写了「零钱」时，落在微信零钱上。
    func test_wechat_ocr_reads_balance() {
        let text = """
        微信支付
        -12.00
        支付方式 零钱
        收款方 便利店
        """

        let transactions = WechatTransactionParser.parse(text: text)
        XCTAssertEqual(transactions.first?.fundName, "wechat|balance")
    }

    /// 支付宝余额宝/花呗也要落到正确来源。
    func test_alipay_ocr_reads_huabei_and_balance() {
        let huabei = AlipayTransactionParser.parse(text: "支付宝\n-20.00\n付款方式 花呗\n交易成功")
        XCTAssertEqual(huabei.first?.fundName, "alipay|huabei")

        let balance = AlipayTransactionParser.parse(text: "支付宝\n-20.00\n付款方式 余额宝\n交易成功")
        XCTAssertEqual(balance.first?.fundName, "alipay|balance")
    }

    // MARK: - 储蓄卡（要能录银行名 + 卡号）

    /// 老备份里没有 kind 字段，必须还能读成信用卡，不能整张卡解不出来。
    func test_legacy_card_decodes_as_credit() throws {
        let json = """
        {"id":"11111111-2222-3333-4444-555555555555","name":"招行信用卡","limit":10000,"owed":3800,"repaymentDay":8,"last4":"1234"}
        """
        let card = try JSONDecoder().decode(CreditCard.self, from: Data(json.utf8))
        XCTAssertEqual(card.kind, .credit)
        XCTAssertEqual(card.last4, "1234")
        XCTAssertEqual(card.owed, 3800, accuracy: 0.001)
    }

    /// 储蓄卡不是负债，不能混进欠款里。
    func test_saving_card_is_not_counted_as_debt() {
        var accounts = MoneyAccounts()
        accounts.creditCards = [
            CreditCard(name: "招行信用卡", owed: 1200, last4: "1111", kind: .credit),
            CreditCard(name: "招商银行", owed: 0, last4: "2222", kind: .debit)
        ]

        XCTAssertEqual(accounts.totalDebt, 1200, accuracy: 0.001)
        XCTAssertEqual(accounts.liabilityCards.count, 1)
        XCTAssertEqual(accounts.debitCards.count, 1)
    }

    /// 录了储蓄卡以后，微信里要能选到「招商银行(1234)」这一条。
    func test_wechat_sources_include_saving_card_with_last4() {
        let cards = [CreditCard(name: "招商银行", last4: "6222", kind: .debit)]
        let keys = PaymentMethod.sources(for: .wechat, cards: cards).map { $0.storageKey }

        XCTAssertTrue(keys.contains("wechat|debit|6222"))
        // 已经有具体储蓄卡了，就不该再挂一条笼统的「储蓄卡」
        XCTAssertFalse(keys.contains("wechat|debit"))
    }

    /// 一张储蓄卡都没录时，仍留一条笼统项兜底。
    func test_wechat_sources_keep_generic_debit_when_no_card() {
        let keys = PaymentMethod.sources(for: .wechat, cards: []).map { $0.storageKey }
        XCTAssertTrue(keys.contains("wechat|debit"))
    }

    // MARK: - 花呗（负债，没有卡号）

    /// 花呗和信用卡一样算欠款，必须从净资产里扣掉。
    func test_huabei_counts_as_debt() {
        var accounts = MoneyAccounts()
        accounts.creditCards = [
            CreditCard(name: "招行信用卡", owed: 1200, last4: "1111", kind: .credit),
            CreditCard(name: "花呗", owed: 800, kind: .huabei),
            CreditCard(name: "招商银行", owed: 0, last4: "2222", kind: .debit)
        ]

        XCTAssertEqual(accounts.totalDebt, 2000, accuracy: 0.001)
        XCTAssertEqual(accounts.liabilityCards.count, 2)
        XCTAssertEqual(accounts.debitCards.count, 1)
    }

    /// 花呗没有实体卡，付款时选「支付宝·花呗」就够了，
    /// 不能再按卡列一遍，否则支付宝里会出现两个花呗。
    func test_huabei_not_listed_as_separate_card_source() {
        let cards = [CreditCard(name: "花呗", kind: .huabei)]

        let alipay = PaymentMethod.sources(for: .alipay, cards: cards).map { $0.storageKey }
        XCTAssertTrue(alipay.contains("alipay|huabei"))
        XCTAssertFalse(alipay.contains { $0.hasPrefix("alipay|credit") })

        let wechat = PaymentMethod.sources(for: .wechat, cards: cards).map { $0.storageKey }
        XCTAssertFalse(wechat.contains("wechat|huabei"))
        XCTAssertFalse(wechat.contains { $0.hasPrefix("wechat|credit") })
    }

    /// 花呗没有卡号，不该被「补尾号」提示一直催。
    func test_huabei_not_in_missing_last4_list() {
        let cards = [
            CreditCard(name: "花呗", kind: .huabei),
            CreditCard(name: "招行信用卡", kind: .credit)
        ]
        XCTAssertEqual(PaymentMethod.cardsMissingLast4(cards).count, 1)
        XCTAssertEqual(PaymentMethod.cardsMissingLast4(cards).first?.kind, .credit)
    }

    /// 花呗类型要能存能读，老版本的备份里没有这个值，读不到就退回信用卡。
    func test_huabei_kind_roundtrip() {
        XCTAssertEqual(BankCardKind(rawValue: "huabei"), .huabei)
        XCTAssertEqual(BankCardKind(rawValue: "乱七八糟"), nil)

        let card = CreditCard(name: "花呗", owed: 300, kind: .huabei)
        let data = try! JSONEncoder().encode(card)
        let back = try! JSONDecoder().decode(CreditCard.self, from: data)
        XCTAssertEqual(back.kind, .huabei)
        XCTAssertEqual(back.owed, 300, accuracy: 0.001)
        XCTAssertTrue(back.isLiability)
        XCTAssertFalse(back.isDebit)
    }

    /// 有银行名时显示「招商银行(6222)」，不能只剩一个「储蓄卡」。
    func test_saving_card_shows_bank_name() {
        let method = PaymentMethod(platform: .wechat, tool: .debit, last4: "6222")
        XCTAssertEqual(method.toolTitle(cardName: "招商银行"), "招商银行(6222)")
        XCTAssertEqual(method.title(cardName: "招商银行"), "微信·招商银行(6222)")
        // 没录这张卡时也不能空着
        XCTAssertEqual(method.toolTitle(cardName: nil), "储蓄卡(6222)")
    }

    /// 同一张储蓄卡在微信、支付宝里是两条来源，但统计时是同一张卡。
    func test_saving_card_merges_across_platforms_in_stats() {
        let wechat = PaymentMethod(platform: .wechat, tool: .debit, last4: "6222")
        let alipay = PaymentMethod(platform: .alipay, tool: .debit, last4: "6222")

        XCTAssertNotEqual(wechat.storageKey, alipay.storageKey)
        XCTAssertEqual(wechat.groupKey, alipay.groupKey)

        let rows = PaymentMethodAggregator.aggregate([
            .init(amount: 30, fundAccountKey: wechat.storageKey),
            .init(amount: 20, fundAccountKey: alipay.storageKey)
        ], cardNames: ["6222": "招商银行"])

        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows.first?.title, "招商银行(6222)")
        XCTAssertEqual(rows.first?.amount ?? 0, 50, accuracy: 0.001)
    }

    // MARK: - 平台判定（微信不能被认成支付宝）

    /// 微信账单详情页很多版本**不印「微信支付」四个字**，只有「支付时间 / 交易单号」。
    /// 这种页面以前判成未知，付款方式留空，界面继续显示上次的默认值——
    /// 看起来就是「微信付的钱被记成了支付宝」。
    func test_detect_wechat_detail_without_headline() {
        let text = """
        账单详情
        -35.00
        商户全称 全家便利店
        支付方式 招商银行储蓄卡(1234)
        支付时间 2026-12-03 10:00:00
        交易单号 4200001856202612030
        """
        XCTAssertEqual(BillSource.detect(from: text), .wechatPay)
        XCTAssertEqual(BillSource.detect(from: text).paymentPlatform, .wechat)
    }

    /// 微信转账页靠「对方已收钱 / 转账说明 / 转账单号」认出来。
    func test_detect_wechat_transfer_by_payment_words() {
        let text = """
        转账
        -200.00
        对方已收钱
        转账说明 还你的饭钱
        转账时间 2026-12-03 12:00
        转账单号 1000050001202612031234
        支付方式 零钱
        """
        XCTAssertEqual(BillSource.detect(from: text), .wechatPay)
    }

    func test_detect_alipay_detail() {
        let text = """
        账单详情
        -66.00
        商户名称 星巴克
        付款方式 花呗
        付款时间 2026-12-03 09:12:33
        商家订单号 2026120312345678901234567890
        商品说明 咖啡
        """
        XCTAssertEqual(BillSource.detect(from: text), .alipay)
    }

    /// 转账说明里写「还你花呗」也不能把平台翻成支付宝。
    func test_detect_wechat_wins_even_if_note_mentions_huabei() {
        let text = """
        转账
        -500.00
        对方已收钱
        转账说明 还你花呗的钱
        支付时间 2026-12-03 12:00
        交易单号 4200001856202612030
        """
        XCTAssertEqual(BillSource.detect(from: text), .wechatPay)
    }

    /// 微信里付给美团，钱还是从微信出去的，不能归成美团。
    func test_detect_wechat_beats_merchant_platform() {
        XCTAssertEqual(BillSource.detect(from: "微信支付\n美团外卖\n-28.50\n支付成功"), .wechatPay)
    }

    /// 只剩单号时也能分：20 位是微信，28 位是支付宝。
    func test_detect_uses_order_number_shape() {
        XCTAssertEqual(
            BillSource.detect(from: "账单详情\n-10.00\n4200001856202612030"),
            .wechatPay
        )
        XCTAssertEqual(
            BillSource.detect(from: "账单详情\n-10.00\n2026120312345678901234567890"),
            .alipay
        )
    }

    /// 完全没有支付平台证据的纯电商订单页，仍归原来源。
    func test_detect_merchant_page_when_no_payment_evidence() {
        XCTAssertEqual(BillSource.detect(from: "美团外卖\n合计 28.50"), .meituan)
    }

    /// 走通用解析（没有专用解析器命中）时也必须带出付款方式，
    /// 否则界面会回落到上次的默认值。
    func test_pipeline_keeps_wechat_card_when_headline_missing() {
        let text = """
        账单详情
        -35.00
        商户全称 全家便利店
        支付方式 招商银行储蓄卡(1234)
        支付时间 2026-12-03 10:00:00
        交易单号 4200001856202612030
        """
        let results = MockTransactionParserService().parse(text)
        XCTAssertFalse(results.isEmpty)
        XCTAssertEqual(results.first?.billSource, .wechatPay)
        XCTAssertEqual(results.first?.fundName, "wechat|debit|1234")
    }

    func test_pipeline_keeps_alipay_card() {
        let text = """
        账单详情
        -66.00
        商户名称 星巴克
        付款方式 招商银行信用卡(5678)
        付款时间 2026-12-03 09:12:33
        商家订单号 2026120312345678901234567890
        """
        let results = MockTransactionParserService().parse(text)
        XCTAssertEqual(results.first?.billSource, .alipay)
        XCTAssertEqual(results.first?.fundName, "alipay|credit|5678")
    }

    /// 转账备注里写「还你花呗」，不能把这笔归到支付宝花呗。
    func test_wechat_note_mentioning_huabei_stays_wechat() {
        let text = """
        转账
        -500.00
        对方已收钱
        转账说明 还你花呗的钱
        支付方式 零钱
        支付时间 2026-12-03 12:00
        交易单号 4200001856202612030001
        """
        let results = MockTransactionParserService().parse(text)
        XCTAssertEqual(results.first?.billSource, .wechatPay)
        XCTAssertEqual(results.first?.fundName, "wechat|balance")
    }

    /// 来源已经确定是微信时，兜底推断也必须落在微信，不能因为备注里出现「花呗」就变支付宝。
    func test_infer_fund_account_respects_detected_platform() {
        XCTAssertEqual(
            BillSource.inferFundAccount(from: .wechatPay, rawText: "转账说明 还你花呗"),
            "wechat|balance"
        )
        XCTAssertEqual(
            BillSource.inferFundAccount(from: .alipay, rawText: "付款方式 花呗"),
            "alipay|huabei"
        )
        XCTAssertEqual(
            BillSource.inferFundAccount(from: .wechatPay, rawText: "支付方式 招商银行信用卡"),
            "wechat|credit"
        )
    }

    /// 统计页的「零钱 / 余额」行要能拿到平台，才能画微信/支付宝的徽标。
    func test_balance_group_carries_platform_for_badge() {
        let rows = PaymentMethodAggregator.aggregate([
            .init(amount: 30, fundAccountKey: "wechat|balance"),
            .init(amount: 20, fundAccountKey: "alipay|balance")
        ])
        XCTAssertEqual(rows.count, 2)
        XCTAssertEqual(Set(rows.compactMap { $0.platform }), [.wechat, .alipay])
    }

    /// 信用卡的 key 是 credit|1234，微信和支付宝共用一张卡，给不出唯一平台，
    /// 这时候不能瞎画一个徽标。
    func test_credit_group_has_no_platform_badge() {
        let rows = PaymentMethodAggregator.aggregate([
            .init(amount: 30, fundAccountKey: "wechat|credit|1234"),
            .init(amount: 20, fundAccountKey: "alipay|credit|1234")
        ])
        XCTAssertEqual(rows.count, 1)
        XCTAssertNil(rows.first?.platform)
        XCTAssertEqual(rows.first?.platformAmounts.count, 2)
    }

    /// 四个平台都要有徽标配色，缺一个界面上就会是空白方块。
    func test_every_platform_has_badge_gradient() {
        for platform in PaymentPlatform.allCases {
            XCTAssertEqual(platform.badgeGradient.count, 2, "\(platform.rawValue) 缺少徽标配色")
        }
    }

    /// 微信 + 花呗是非法组合，历史脏数据也要在读取时纠正成零钱。
    func test_wechat_huabei_is_reconciled_to_balance() {
        XCTAssertEqual(PaymentMethod(platform: .wechat, tool: .huabei).storageKey, "wechat|balance")
        XCTAssertEqual(PaymentMethod.fromStorage("wechat|huabei")?.storageKey, "wechat|balance")
        // 支付宝的花呗必须原样保留
        XCTAssertEqual(PaymentMethod(platform: .alipay, tool: .huabei).storageKey, "alipay|huabei")
    }

    // MARK: - 真实截图样本

    /// 支付宝「淘宝闪购」账单详情：顶部圆形 logo 里单独印着「闪购」两个字，
    /// 商户名必须取完整的「淘宝闪购」；页面上还有一行「农业银行立减金 -5.00」，
    /// 那是优惠金，不能当成这笔支出的金额。
    func test_alipay_screenshot_logo_text_is_not_taken_as_merchant() {
        let text = """
        00:38
        账单详情
        闪购
        淘宝闪购
        -18.48
        交易成功
        管理极速付款 极速付款
        农业银行立减金 -5.00
        支付时间 2026-12-03 23:27:30
        付款方式 农业银行储蓄卡(3162)
        商品说明 泡面达人馆花样研究小锅煮(绿地新都会店)外卖订单
        账单分类 餐饮美食
        """

        let transactions = AlipayTransactionParser.parse(text: text)
        guard let first = transactions.first else {
            XCTFail("没解析出交易")
            return
        }
        XCTAssertEqual(first.merchantName, "淘宝闪购")
        XCTAssertEqual(first.amount ?? 0, 18.48, accuracy: 0.0001)
        XCTAssertEqual(first.categoryKey, "dining")
        XCTAssertEqual(first.fundName, "alipay|debit|3162")
        XCTAssertFalse(first.isIncome)
        XCTAssertEqual(first.note, "泡面达人馆花样研究小锅煮(绿地新都会店)外卖订单")
    }

    /// 微信「WalmartHK」账单：状态栏的「00:38」和金额下面的「交易成功」都不能当商户名；
    /// 英文商户名要能对上「购物」，否则账单全挤在「其他」里。
    func test_wechat_screenshot_english_merchant_goes_to_shopping() {
        let text = """
        00:38
        账单详情
        WalmartHK
        -234.90
        交易成功
        支付时间 2026-12-03 21:40:22
        付款方式 中信银行信用卡(2503)
        商品说明 商品
        账单分类 其他
        """

        let transactions = WechatTransactionParser.parse(text: text)
        guard let first = transactions.first else {
            XCTFail("没解析出交易")
            return
        }
        XCTAssertEqual(first.merchantName, "WalmartHK")
        XCTAssertEqual(first.amount ?? 0, 234.90, accuracy: 0.0001)
        XCTAssertEqual(first.categoryKey, "shopping")
        XCTAssertEqual(first.fundName, "wechat|credit|2503")
        XCTAssertFalse(first.isIncome)
    }

    /// 商户名里带「商户」两个字的店名（长兴县商户_吴尧姣）不能被截成「_吴尧姣」。
    func test_merchant_name_containing_label_words_survives() {
        let text = """
        搜索
        支付宝
        支付成功
        ¥6.72
        长兴县商户_吴尧姣
        回首页
        交易单号 123456789
        """

        let transactions = AlipayTransactionParser.parse(text: text)
        XCTAssertEqual(transactions.first?.merchantName, "长兴县商户_吴尧姣")
    }

    // MARK: - 扫二维码付款（付出去的钱）

    /// 微信「扫二维码付款-给老顽童 -25.00」。
    ///
    /// 这张页面上有「收款方备注 二维码收款」「发起群收款」，老实现只要看到
    /// 「收款」两个字就判收入，于是付出去的 25 块被记成收入。
    /// 收款人应该从标题里读出来，商户名不能是整行「扫二维码付款-给老顽童」。
    func test_wechat_qr_payment_to_person_is_expense() {
        let text = """
        10:01
        账单详情
        老顽童
        主页 交易详情
        -25.00
        扫二维码付款-给老顽童
        当前状态 支付成功
        收款方备注 二维码收款
        支付方式 零钱通
        转账时间 2026年12月04日 10:00:41
        转账单号 10001073012026120400471992775115
        交易服务
        对订单有疑惑 发起群收款
        本服务由财付通提供
        """

        let transactions = WechatTransactionParser.parse(text: text)
        XCTAssertFalse(transactions.isEmpty, "没解析出交易")
        XCTAssertFalse(
            transactions.contains { $0.isIncome },
            "扫码付款被记成收入：\(transactions.map { ($0.amount ?? 0, $0.isIncome) })"
        )

        guard let payment = transactions.first(where: { abs(($0.amount ?? 0) - 25) < 0.001 }) else {
            XCTFail("没解析出 25.00 这笔：\(transactions.compactMap(\.amount))")
            return
        }
        XCTAssertEqual(payment.merchantName, "老顽童")
        XCTAssertEqual(payment.billSource, .wechatPay)
        // 「转账单号」不能把这笔付款判成转账（转账不计收支，钱会从支出里消失）
        XCTAssertNotEqual(payment.categoryKey, "transfer")
    }

    /// 同一个页面，OCR 把金额前那个细长的负号漏掉时，也不能变成收入。
    func test_wechat_qr_payment_without_minus_stays_expense() {
        let text = """
        老顽童
        25.00
        扫二维码付款-给老顽童
        当前状态 支付成功
        收款方备注 二维码收款
        支付方式 零钱通
        转账单号 10001073012026120400471992775115
        """

        let transactions = WechatTransactionParser.parse(text: text)
        XCTAssertFalse(transactions.isEmpty, "没解析出交易")
        XCTAssertFalse(transactions.contains { $0.isIncome })
    }

    /// 真·收款页面必须还是收入：「转账给你 +200.00 已收款」。
    func test_wechat_incoming_transfer_is_still_income() {
        let text = """
        微信支付
        转账给你
        +200.00
        已收款
        零钱
        转账时间 2026年12月04日 18:20:11
        转账单号 10000500012026120400471992775115
        """

        let transactions = WechatTransactionParser.parse(text: text)
        guard let first = transactions.first else {
            XCTFail("没解析出交易")
            return
        }
        XCTAssertEqual(first.amount ?? 0, 200.00, accuracy: 0.0001)
        XCTAssertTrue(first.isIncome)
    }

    /// 「对方已收款」是**转账发起方**页面上的话（钱已经到对方账上），仍然是支出。
    func test_wechat_sent_transfer_with_counterparty_received_is_expense() {
        let text = """
        微信支付
        转账给张三
        -100.00
        对方已收款
        转账说明 还饭钱
        """

        let transactions = WechatTransactionParser.parse(text: text)
        XCTAssertFalse(transactions.isEmpty, "没解析出交易")
        XCTAssertFalse(transactions.contains { $0.isIncome })
    }

    /// 收入判定的公共规则：字段名不算证据，措辞才算。
    func test_direction_ignores_collection_labels() {
        XCTAssertFalse(TransactionDirection.isIncome(text: "收款方备注 二维码收款\n发起群收款\n支付成功"))
        XCTAssertFalse(TransactionDirection.isIncome(text: "收款方 中国联通\n支付时间 2026-12-03 10:00:00\n实付 18.48"))
        XCTAssertTrue(TransactionDirection.isIncome(text: "退款成功\n+18.48"))
        XCTAssertTrue(TransactionDirection.isIncome(text: "已存入零钱"))
        // 「对方已收款」出现在转账发起方页面：钱到了对方账上，对本账户是支出
        XCTAssertFalse(TransactionDirection.isIncome(text: "转账给张三\n对方已收款"))
    }

    // MARK: - 页面级方向仲裁

    /// 整页方向的第一证据是那笔大金额自带的正负号，并且要按金额匹配，
    /// 免得把账单列表里别的行的符号套到这一笔上。
    func test_page_direction_reads_signed_amount_line() {
        let page = """
        10:01
        老顽童
        -25.00
        扫二维码付款-给老顽童
        当前状态 支付成功
        """

        XCTAssertFalse(TransactionDirection.direction(forAmount: 25, in: page) ?? true)
        XCTAssertNil(TransactionDirection.direction(forAmount: 26, in: page))
        XCTAssertFalse(TransactionDirection.pageDirection(in: page) ?? true)

        let incomePage = """
        微信支付
        转账给你
        +200.00
        已收款
        """
        XCTAssertTrue(TransactionDirection.direction(forAmount: 200, in: incomePage) ?? false)
        XCTAssertTrue(TransactionDirection.pageDirection(in: incomePage) ?? false)

        // 全角减号 / 数学减号都要认
        XCTAssertFalse(TransactionDirection.direction(forAmount: 25, in: "－25.00\n支付成功") ?? true)
        XCTAssertFalse(TransactionDirection.direction(forAmount: 25, in: "−25.00\n支付成功") ?? true)
    }

    /// 整条链路（含内置关键词规则）跑这张「扫二维码付款-给老顽童」：
    /// 微信默认收入规则里有裸词「转账」，而这一页固定印着「转账时间 / 转账单号」，
    /// 规则命中后会把方向改成收入。页面上的 `-25.00` 必须能把它掰回支出。
    func test_qr_payment_stays_expense_through_rule_engine() {
        let text = """
        10:01
        账单详情
        老顽童
        主页 交易详情
        -25.00
        扫二维码付款-给老顽童
        当前状态 支付成功
        收款方备注 二维码收款
        支付方式 零钱通
        转账时间 2026年12月04日 10:00:41
        转账单号 10001073012026120400471992775115
        交易服务
        对订单有疑惑 发起群收款
        本服务由财付通提供
        """

        let parsed = MockTransactionParserService().parse(text)
        XCTAssertFalse(parsed.isEmpty, "没解析出交易")

        guard let payment = parsed.first(where: { abs(($0.amount ?? 0) - 25) < 0.001 }) else {
            XCTFail("没解析出 25.00 这笔：\(parsed.compactMap(\.amount))")
            return
        }
        XCTAssertFalse(payment.isIncome, "扫码付款又被判成收入了")
        XCTAssertNotEqual(payment.categoryKey, "transfer", "付款不能落转账（转账不计收支，钱会消失）")
        XCTAssertEqual(payment.merchantName, "老顽童")
    }

    /// 真的收钱页面不能被上面那道仲裁误伤。
    func test_incoming_transfer_page_stays_income_through_rule_engine() {
        let text = """
        微信支付
        转账给你
        +200.00
        已收款
        零钱
        转账时间 2026年12月04日 10:00:41
        转账单号 10000500012026120400471992775115
        """

        let parsed = MockTransactionParserService().parse(text)
        guard let transaction = parsed.first(where: { abs(($0.amount ?? 0) - 200) < 0.001 }) else {
            XCTFail("没解析出 200.00 这笔：\(parsed.compactMap(\.amount))")
            return
        }
        XCTAssertTrue(transaction.isIncome)
    }

    /// 真机上走的是带 bbox 的 OCR 链路（不是纯文本链路），这里按截图的行位置造一份，
    /// 保证「扫码付款 → 收入」不会只在纯文本分支里被修好。
    func test_qr_payment_stays_expense_through_ocr_pipeline() {
        let lines = [
            "10:01",
            "老顽童",
            "主页 交易详情",
            "-25.00",
            "扫二维码付款-给老顽童",
            "当前状态 支付成功",
            "收款方备注 二维码收款",
            "支付方式 零钱通",
            "转账时间 2026年12月04日 10:00:41",
            "转账单号 10001073012026120400471992775115",
            "本服务由财付通提供"
        ]

        // Vision 的 boundingBox 原点在左下角：越靠上的行 minY 越大
        let observations = lines.enumerated().map { index, line in
            OCRTextObservation(
                text: line,
                confidence: 0.95,
                boundingBox: CGRect(
                    x: 0.08,
                    y: 0.94 - CGFloat(index) * 0.06,
                    width: 0.7,
                    height: 0.02
                )
            )
        }
        let ocrLines = observations.map {
            OCRTextLine(text: $0.text, observations: [$0], yMidpoint: $0.boundingBox.midY)
        }
        let ocrResult = OCRResult(
            fullText: lines.joined(separator: "\n"),
            observations: observations,
            lines: ocrLines
        )

        let parsed = MockTransactionParserService().parse(ocrResult)
        XCTAssertFalse(parsed.isEmpty, "没解析出交易")
        XCTAssertFalse(
            parsed.contains { $0.isIncome },
            "扫码付款在 OCR 链路上被判成了收入：\(parsed.map { ($0.amount ?? 0, $0.isIncome) })"
        )
    }
}

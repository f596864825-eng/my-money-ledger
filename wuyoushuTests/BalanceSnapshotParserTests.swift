import XCTest
@testable import AssetLife

/// 余额截图解析的纯函数测试。
///
/// 这里每一条都对应一种真实截图版式。写这么细是因为：
/// 解析错一位数，基准就被写歪，之后每一笔余额都跟着错，
/// 而且用户很难发现是「哪一次截图」搞坏的。
final class BalanceSnapshotParserTests: XCTestCase {

    // MARK: - 夹具

    /// 每次调用 `makeCards()` 都会生成新的 UUID，所以整份测试只保留一份夹具，
    /// 解析和断言必须引用同一批卡，否则比对永远不相等。
    private lazy var cards: [CreditCard] = [
        CreditCard(name: "招商储蓄卡", balance: 5000, last4: "1234", kind: .debit),
        CreditCard(name: "中信储蓄卡", balance: 800, last4: "5678", kind: .debit),
        CreditCard(name: "招行信用卡", limit: 20000, owed: 100, last4: "9999", kind: .credit),
        CreditCard(name: "借呗", limit: 30000, owed: 1000, kind: .jiebei)
    ]

    private func parse(_ text: String) -> [BalanceSnapshotSuggestion] {
        BalanceSnapshotParser.parse(
            lines: text.components(separatedBy: "\n"),
            cards: cards
        )
    }

    // MARK: - 微信

    /// 微信零钱页：标题一行、金额一行。
    func test_wechat_balance_on_next_line() {
        let result = parse("""
        零钱
        ¥1,234.56
        充值
        提现
        """)

        XCTAssertEqual(result.count, 1)
        XCTAssertEqual(result.first?.target, .asset(.wechat))
        XCTAssertEqual(result.first?.balance ?? 0, 1234.56, accuracy: 0.001)
    }

    /// 钱包页同时有「零钱」和「零钱通」，必须取零钱。
    func test_wechat_wallet_prefers_change_over_change_bao() {
        let result = parse("""
        钱包
        零钱 ¥1,234.56
        零钱通 ¥5,000.00
        银行卡 2张
        """)

        XCTAssertEqual(result.count, 1)
        XCTAssertEqual(result.first?.target, .asset(.wechat))
        XCTAssertEqual(result.first?.balance ?? 0, 1234.56, accuracy: 0.001)
    }

    /// 只有零钱通时不能当成零钱余额 —— 那是理财账户，不是钱包里的钱。
    func test_change_bao_only_is_ignored() {
        let result = parse("""
        零钱通
        ¥5,000.00
        收益率 1.62%
        """)

        XCTAssertTrue(result.isEmpty)
    }

    /// Vision 会把钱包页上下相邻的「零钱 / 零钱通」并成一行。
    /// 以前含「零钱通」就整行跳过，导致正确的那一半也被丢掉 —— 这是识别不出来的主因。
    func test_wechat_merged_line_takes_change_only() {
        let result = parse("""
        钱包
        零钱 ¥1,234.56 零钱通 ¥5,000.00
        银行卡 2张
        """)

        XCTAssertEqual(result.count, 1)
        XCTAssertEqual(result.first?.target, .asset(.wechat))
        XCTAssertEqual(result.first?.balance ?? 0, 1234.56, accuracy: 0.001)
    }

    /// 微信页面里的「余额」不能被认成支付宝余额。
    func test_wechat_page_never_maps_to_alipay() {
        let result = parse("""
        微信支付
        银行卡
        余额 800.00
        """)

        XCTAssertTrue(result.isEmpty)
    }

    // MARK: - 支付宝

    /// 支付宝余额页通常只印「余额」两个字，不带 App 名。
    func test_alipay_bare_balance_page() {
        let result = parse("""
        余额
        1,234.56
        充值
        提现
        """)

        XCTAssertEqual(result.count, 1)
        XCTAssertEqual(result.first?.target, .asset(.alipay))
        XCTAssertEqual(result.first?.balance ?? 0, 1234.56, accuracy: 0.001)
    }

    // MARK: - 储蓄卡

    /// 单卡详情页：尾号单独一行，余额在下面。
    func test_debit_card_detail_by_last4() {
        let result = parse("""
        招商银行
        储蓄卡 尾号1234
        账户余额
        12,345.67
        可用余额 12,000.00
        """)

        XCTAssertEqual(result.count, 1)
        XCTAssertEqual(result.first?.target, .card(cards[0].id))
        XCTAssertEqual(result.first?.balance ?? 0, 12345.67, accuracy: 0.001)
    }

    /// 卡列表页：一行一张卡，两张都要认出来。
    func test_card_list_recognises_each_card() {
        // 直接用类级的 cards 夹具，保证 UUID 一致
        let result = parse("""
        我的银行卡
        招商银行储蓄卡 尾号1234 ¥5,000.00
        中信银行储蓄卡 尾号5678 ¥800.00
        """)

        XCTAssertEqual(result.count, 2)
        XCTAssertEqual(result[0].target, .card(cards[0].id))
        XCTAssertEqual(result[0].balance ?? 0, 5000, accuracy: 0.001)
        XCTAssertEqual(result[1].target, .card(cards[1].id))
        XCTAssertEqual(result[1].balance ?? 0, 800, accuracy: 0.001)
    }

    /// 尾号对不上任何一张卡时，宁可什么都不做。
    func test_unknown_last4_is_ignored() {
        let result = parse("""
        工商银行
        储蓄卡 尾号0000
        账户余额
        100.00
        """)

        XCTAssertTrue(result.isEmpty)
    }

    // MARK: - 信用卡

    /// 信用卡账单页：本期应还、在用额度、账单日、还款日一起认出来。
    func test_credit_bill_page() {
        let result = parse("""
        招商银行信用卡
        本期应还 ¥3,240.00
        最低还款 ¥324.00
        到期还款日 12月18日
        账单日 每月12日
        信用额度 ¥15,000.00
        可用额度 ¥11,760.00
        """)

        XCTAssertEqual(result.count, 1)
        XCTAssertEqual(result.first?.target, .card(cards[2].id))
        XCTAssertEqual(result.first?.owed ?? 0, 3240, accuracy: 0.001)
        XCTAssertEqual(result.first?.creditLimit ?? 0, 15000, accuracy: 0.001)
        XCTAssertEqual(result.first?.billDay, 12)
        XCTAssertEqual(result.first?.dueDay, 18)
    }

    /// 只给「可用额度」时，用 可用 + 已用 反推总额度。
    func test_credit_limit_inferred_from_available() {
        let result = parse("""
        中信信用卡
        本期应还 2,000.00
        可用额度 8,000.00
        还款日 每月5日
        """)

        XCTAssertEqual(result.count, 1)
        XCTAssertEqual(result.first?.owed ?? 0, 2000, accuracy: 0.001)
        XCTAssertEqual(result.first?.creditLimit ?? 0, 10000, accuracy: 0.001)
        XCTAssertEqual(result.first?.dueDay, 5)
    }

    // MARK: - 不该认的页面

    /// 账单详情页归交易解析器管，这里必须让路，否则一笔支出会被当成余额。
    func test_bill_detail_page_is_skipped() {
        let result = parse("""
        微信支付
        商户全称 全家便利店
        -35.00
        支付时间 2026-12-03 10:00:00
        交易单号 4200001856202612030
        """)

        XCTAssertTrue(result.isEmpty)
    }

    /// 普通聊天截图：什么都没有，不能硬凑一个数字出来。
    func test_unrelated_screenshot_returns_nothing() {
        let result = parse("""
        晚上吃什么
        随便
        """)

        XCTAssertTrue(result.isEmpty)
    }

    // MARK: - 全角字符

    /// 截图里全角 ￥、全角数字很常见，必须归一化后再算。
    func test_fullwidth_characters_are_normalised() {
        let result = parse("""
        零钱
        ￥１，２３４．５６
        """)

        XCTAssertEqual(result.count, 1)
        XCTAssertEqual(result.first?.balance ?? 0, 1234.56, accuracy: 0.001)
    }

    // MARK: - OCR 合并成一行

    /// 支付宝「我的」页里 余额 和 余额宝 常常挨在一起被并成一行。
    func test_alipay_merged_line_takes_balance_only() {
        let result = parse("""
        支付宝
        总资产 68,000.00
        余额 1,234.56 余额宝 5,000.00
        花呗 待还 200.00
        """)

        XCTAssertEqual(result.count, 1)
        XCTAssertEqual(result.first?.target, .asset(.alipay))
        XCTAssertEqual(result.first?.balance ?? 0, 1234.56, accuracy: 0.001)
    }

    /// 两张卡被并成一行时，各取各的金额，不能都拿最大的那个。
    func test_card_list_merged_line_splits_by_last4() {
        let result = parse("""
        我的银行卡
        招商银行 尾号1234 ¥5,000.00 中信银行 尾号5678 ¥800.00
        """)

        XCTAssertEqual(result.count, 2)
        XCTAssertEqual(result[0].target, .card(cards[0].id))
        XCTAssertEqual(result[0].balance ?? 0, 5000, accuracy: 0.001)
        XCTAssertEqual(result[1].target, .card(cards[1].id))
        XCTAssertEqual(result[1].balance ?? 0, 800, accuracy: 0.001)
    }

    // MARK: - 借呗

    /// 借呗页：待还 + 可借额度 + 还款日。
    func test_jiebei_page() {
        let result = parse("""
        借呗
        当前可借额度
        ¥29,000.00
        待还
        ¥1,234.56
        还款日 每月8日
        """)

        XCTAssertEqual(result.count, 1)
        XCTAssertEqual(result.first?.target, .card(cards[3].id))
        XCTAssertEqual(result.first?.owed ?? 0, 1234.56, accuracy: 0.001)
        // 截图给的是「当前可借额度 29,000」，总额度要加上已借的 1,234.56，
        // 否则首页算出来的可用额度会比真实值少一截
        XCTAssertEqual(result.first?.creditLimit ?? 0, 30234.56, accuracy: 0.001)
        XCTAssertEqual(result.first?.dueDay, 8)
    }

    /// 还没建借呗账户时不认 —— 认出来也没地方写。
    func test_jiebei_without_account_is_ignored() {
        let result = BalanceSnapshotParser.parse(
            lines: ["借呗", "待还", "¥1,234.56"],
            cards: [cards[2]]
        )
        XCTAssertTrue(result.isEmpty)
    }
}

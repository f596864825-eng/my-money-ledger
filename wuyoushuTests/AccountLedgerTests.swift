import XCTest
@testable import AssetLife

/// 账户余额的纯计算测试。
///
/// 这块逻辑决定「记一笔之后钱到底少了多少」，算错一分钱用户都会发现，
/// 而且这类错误靠手工点很难覆盖到删账、改付款方式这些路径，所以全部走纯函数测。
final class AccountLedgerTests: XCTestCase {

    private let base = Date(timeIntervalSince1970: 1_800_000_000)

    // MARK: - 夹具

    private func makeAccounts() -> MoneyAccounts {
        var a = MoneyAccounts()
        a.schemaVersion = 2
        a.assetAnchors[.cash] = BalanceAnchor(amount: 100, date: base)
        a.assetAnchors[.wechat] = BalanceAnchor(amount: 500, date: base)
        a.assetAnchors[.alipay] = BalanceAnchor(amount: 200, date: base)
        a.assetBalances[.cash] = 100
        a.assetBalances[.wechat] = 500
        a.assetBalances[.alipay] = 200
        a.creditCards = [
            CreditCard(
                name: "招商储蓄卡",
                balance: 5000,
                balanceAnchor: BalanceAnchor(amount: 5000, date: base),
                last4: "1234",
                kind: .debit
            ),
            CreditCard(
                name: "中信储蓄卡",
                balance: 800,
                balanceAnchor: BalanceAnchor(amount: 800, date: base),
                last4: "5678",
                kind: .debit
            ),
            CreditCard(
                name: "招行信用卡",
                limit: 20000,
                owed: 100,
                owedAnchor: BalanceAnchor(amount: 100, date: base),
                last4: "9999",
                kind: .credit
            )
        ]
        return a
    }

    private func key(_ platform: PaymentPlatform, _ tool: PaymentTool, _ last4: String? = nil) -> String {
        PaymentMethod(platform: platform, tool: tool, last4: last4).storageKey
    }

    private func entry(
        _ amount: Double,
        _ kind: TransactionKind,
        after seconds: TimeInterval = 10,
        key: String? = nil
    ) -> AccountLedger.Entry {
        AccountLedger.Entry(
            amount: amount,
            kind: kind,
            date: base.addingTimeInterval(seconds),
            fundAccountKey: key
        )
    }

    private func debit(_ accounts: MoneyAccounts, _ last4: String) -> CreditCard? {
        accounts.debitCards.first { $0.last4 == last4 }
    }

    // MARK: - 基本扣减

    func test_wechat_balance_expense_reduces_wechat_only() {
        var a = makeAccounts()
        AccountLedger.recalculate(accounts: &a, entries: [entry(25, .expense, key: "wechat")])

        XCTAssertEqual(a.assetBalances[.wechat] ?? 0, 475, accuracy: 0.001)
        XCTAssertEqual(a.assetBalances[.cash] ?? 0, 100, accuracy: 0.001)
        XCTAssertEqual(debit(a, "1234")?.balance ?? 0, 5000, accuracy: 0.001)
    }

    /// 关键约定：微信绑卡付款，钱是那张卡出的，微信零钱不该动。
    func test_wechat_with_debit_card_deducts_the_card_not_wechat() {
        var a = makeAccounts()
        AccountLedger.recalculate(
            accounts: &a,
            entries: [entry(200, .expense, key: key(.wechat, .debit, "1234"))]
        )

        XCTAssertEqual(debit(a, "1234")?.balance ?? 0, 4800, accuracy: 0.001)
        XCTAssertEqual(a.assetBalances[.wechat] ?? 0, 500, accuracy: 0.001)
    }

    func test_bank_debit_payment_deducts_the_card() {
        var a = makeAccounts()
        AccountLedger.recalculate(
            accounts: &a,
            entries: [entry(300, .expense, key: key(.bank, .debit, "5678"))]
        )

        XCTAssertEqual(debit(a, "5678")?.balance ?? 0, 500, accuracy: 0.001)
        XCTAssertEqual(debit(a, "1234")?.balance ?? 0, 5000, accuracy: 0.001)
    }

    func test_credit_card_expense_increases_owed() {
        var a = makeAccounts()
        AccountLedger.recalculate(
            accounts: &a,
            entries: [entry(88.8, .expense, key: key(.wechat, .credit, "9999"))]
        )

        XCTAssertEqual(a.liabilityCards.first?.owed ?? 0, 188.8, accuracy: 0.001)
        // 刷信用卡不减少任何存款
        XCTAssertEqual(a.assetBalances[.wechat] ?? 0, 500, accuracy: 0.001)
        XCTAssertEqual(debit(a, "1234")?.balance ?? 0, 5000, accuracy: 0.001)
    }

    func test_cash_expense_reduces_cash() {
        var a = makeAccounts()
        AccountLedger.recalculate(accounts: &a, entries: [entry(30, .expense, key: "cash")])
        XCTAssertEqual(a.assetBalances[.cash] ?? 0, 70, accuracy: 0.001)
    }

    func test_income_increases_balance() {
        var a = makeAccounts()
        AccountLedger.recalculate(accounts: &a, entries: [entry(1000, .income, key: "wechat")])
        XCTAssertEqual(a.assetBalances[.wechat] ?? 0, 1500, accuracy: 0.001)
    }

    // MARK: - 删账与改账

    func test_removing_entry_restores_every_balance() {
        var a = makeAccounts()
        let spend = entry(200, .expense, key: key(.wechat, .debit, "1234"))

        AccountLedger.recalculate(accounts: &a, entries: [spend])
        XCTAssertEqual(debit(a, "1234")?.balance ?? 0, 4800, accuracy: 0.001)

        // 记录被删掉：重算时流水列表里没有它了
        AccountLedger.recalculate(accounts: &a, entries: [])
        XCTAssertEqual(debit(a, "1234")?.balance ?? 0, 5000, accuracy: 0.001)
    }

    func test_changing_payment_method_moves_the_money() {
        var a = makeAccounts()
        AccountLedger.recalculate(
            accounts: &a,
            entries: [entry(100, .expense, key: key(.wechat, .debit, "1234"))]
        )
        XCTAssertEqual(debit(a, "1234")?.balance ?? 0, 4900, accuracy: 0.001)

        // 用户把付款方式从招商改成中信
        AccountLedger.recalculate(
            accounts: &a,
            entries: [entry(100, .expense, key: key(.bank, .debit, "5678"))]
        )
        XCTAssertEqual(debit(a, "1234")?.balance ?? 0, 5000, accuracy: 0.001)
        XCTAssertEqual(debit(a, "5678")?.balance ?? 0, 700, accuracy: 0.001)
    }

    func test_changing_amount_only_deducts_the_difference() {
        var a = makeAccounts()
        AccountLedger.recalculate(accounts: &a, entries: [entry(100, .expense, key: "wechat")])
        XCTAssertEqual(a.assetBalances[.wechat] ?? 0, 400, accuracy: 0.001)

        AccountLedger.recalculate(accounts: &a, entries: [entry(150, .expense, key: "wechat")])
        XCTAssertEqual(a.assetBalances[.wechat] ?? 0, 350, accuracy: 0.001)
    }

    // MARK: - 基准

    /// 升级前的旧账不该被追溯：基准之前的流水已经体现在基准数字里了。
    func test_entries_before_anchor_are_ignored() {
        var a = makeAccounts()
        let old = AccountLedger.Entry(
            amount: 300,
            kind: .expense,
            date: base.addingTimeInterval(-86400),
            fundAccountKey: "wechat"
        )
        AccountLedger.recalculate(accounts: &a, entries: [old])
        XCTAssertEqual(a.assetBalances[.wechat] ?? 0, 500, accuracy: 0.001)
    }

    /// 用户在设置里重新填了余额，等于把基准挪到那一刻，之前的流水不再重复算。
    func test_moving_the_anchor_resets_history() {
        var a = makeAccounts()
        AccountLedger.recalculate(accounts: &a, entries: [entry(200, .expense, key: "wechat")])
        XCTAssertEqual(a.assetBalances[.wechat] ?? 0, 300, accuracy: 0.001)

        a.assetAnchors[.wechat] = BalanceAnchor(amount: 1000, date: base.addingTimeInterval(20))
        AccountLedger.recalculate(
            accounts: &a,
            entries: [entry(200, .expense, key: "wechat")]
        )
        XCTAssertEqual(a.assetBalances[.wechat] ?? 0, 1000, accuracy: 0.001)
    }

    // MARK: - 未指定付款方式

    func test_missing_payment_method_does_not_touch_anything() {
        var a = makeAccounts()
        let before = (a.assetBalances, a.creditCards.map(\.balance), a.creditCards.map(\.owed))

        AccountLedger.recalculate(accounts: &a, entries: [entry(66, .expense, key: nil)])

        XCTAssertEqual(a.assetBalances[.wechat] ?? 0, before.0[.wechat] ?? 0, accuracy: 0.001)
        XCTAssertEqual(a.creditCards.map(\.balance), before.1)
        XCTAssertEqual(a.creditCards.map(\.owed), before.2)
    }

    /// 多张同类卡、又都没填尾号时说不清是哪张，宁可不动也不要乱扣。
    func test_ambiguous_cards_without_last4_are_skipped() {
        var a = MoneyAccounts()
        a.schemaVersion = 2
        a.creditCards = [
            CreditCard(name: "A", balance: 100, balanceAnchor: BalanceAnchor(amount: 100, date: base), kind: .debit),
            CreditCard(name: "B", balance: 200, balanceAnchor: BalanceAnchor(amount: 200, date: base), kind: .debit)
        ]

        AccountLedger.recalculate(accounts: &a, entries: [entry(50, .expense, key: "debit")])
        XCTAssertEqual(a.debitTotal, 300, accuracy: 0.001)

        // 只有一张时，笼统的「储蓄卡」必然是指它
        var single = MoneyAccounts()
        single.schemaVersion = 2
        single.creditCards = [
            CreditCard(name: "A", balance: 100, balanceAnchor: BalanceAnchor(amount: 100, date: base), kind: .debit)
        ]
        AccountLedger.recalculate(accounts: &single, entries: [entry(50, .expense, key: "debit")])
        XCTAssertEqual(single.debitTotal, 50, accuracy: 0.001)
    }

    // MARK: - 还款

    func test_repayment_reduces_owed_and_source_account() {
        var a = makeAccounts()
        guard let credit = a.liabilityCards.first else { return XCTFail("缺少信用卡") }

        a.repayments = [
            CreditCardRepayment(
                cardID: credit.id,
                amount: 40,
                date: base.addingTimeInterval(10),
                sourceKey: key(.bank, .debit, "1234")
            )
        ]
        AccountLedger.recalculate(accounts: &a, entries: [])

        XCTAssertEqual(a.liabilityCards.first?.owed ?? 0, 60, accuracy: 0.001)
        XCTAssertEqual(debit(a, "1234")?.balance ?? 0, 4960, accuracy: 0.001)
        XCTAssertEqual(debit(a, "5678")?.balance ?? 0, 800, accuracy: 0.001)
    }

    func test_repayment_does_not_push_owed_below_zero() {
        var a = makeAccounts()
        guard let credit = a.liabilityCards.first else { return XCTFail("缺少信用卡") }

        a.repayments = [
            CreditCardRepayment(cardID: credit.id, amount: 500, date: base.addingTimeInterval(10), sourceKey: "cash")
        ]
        AccountLedger.recalculate(accounts: &a, entries: [])
        XCTAssertEqual(a.liabilityCards.first?.owed ?? -1, 0, accuracy: 0.001)
    }

    func test_repayment_plus_spending_in_same_period() {
        var a = makeAccounts()
        guard let credit = a.liabilityCards.first else { return XCTFail("缺少信用卡") }

        a.repayments = [
            CreditCardRepayment(cardID: credit.id, amount: 100, date: base.addingTimeInterval(10), sourceKey: "cash")
        ]
        AccountLedger.recalculate(
            accounts: &a,
            entries: [entry(250, .expense, key: key(.bank, .credit, "9999"))]
        )

        // 100 + 250 - 100 = 250
        XCTAssertEqual(a.liabilityCards.first?.owed ?? 0, 250, accuracy: 0.001)
        XCTAssertEqual(a.assetBalances[.cash] ?? 0, 0, accuracy: 0.001)
    }

    // MARK: - 汇总与净资产

    func test_debit_total_is_sum_of_card_balances() {
        var a = makeAccounts()
        AccountLedger.recalculate(accounts: &a, entries: [])
        XCTAssertEqual(a.debitTotal, 5800, accuracy: 0.001)
        XCTAssertEqual(a.assetBalances[.debit] ?? 0, 5800, accuracy: 0.001)
    }

    func test_net_worth_uses_card_sum_not_stale_debit_balance() {
        var a = makeAccounts()
        // 故意塞一个和陈旧缓存对不上的数字，净值必须以各卡为准
        a.assetBalances[.debit] = 99999
        AccountLedger.recalculate(accounts: &a, entries: [])

        // 资产 = 100 + 500 + 200 + 5800 = 6600；负债 = 100
        XCTAssertEqual(a.totalAssets, 6600, accuracy: 0.001)
        XCTAssertEqual(a.netWorth, 6500, accuracy: 0.001)
    }

    func test_negative_balance_is_allowed() {
        var a = makeAccounts()
        AccountLedger.recalculate(accounts: &a, entries: [entry(6000, .expense, key: key(.bank, .debit, "1234"))])
        XCTAssertEqual(debit(a, "1234")?.balance ?? 0, -1000, accuracy: 0.001)
    }

    func test_float_noise_is_rounded_to_cents() {
        var a = makeAccounts()
        AccountLedger.recalculate(
            accounts: &a,
            entries: [
                entry(0.1, .expense, key: "wechat"),
                entry(0.2, .expense, key: "wechat")
            ]
        )
        XCTAssertEqual(a.assetBalances[.wechat] ?? 0, 499.7, accuracy: 0.0001)
    }

    func test_huabei_expense_increases_owed() {
        var a = makeAccounts()
        a.creditCards.append(
            CreditCard(
                name: "花呗",
                limit: 5000,
                owed: 0,
                owedAnchor: BalanceAnchor(amount: 0, date: base),
                kind: .huabei
            )
        )
        AccountLedger.recalculate(accounts: &a, entries: [entry(66, .expense, key: key(.alipay, .huabei))])

        let huabei = a.creditCards.first { $0.kind == .huabei }
        XCTAssertEqual(huabei?.owed ?? 0, 66, accuracy: 0.001)
    }

    func test_transfer_entries_do_not_change_balances() {
        var a = makeAccounts()
        AccountLedger.recalculate(accounts: &a, entries: [entry(500, .transfer, key: key(.bank, .debit, "1234"))])
        XCTAssertEqual(debit(a, "1234")?.balance ?? 0, 5000, accuracy: 0.001)
    }

    func test_updating_credit_card_anchor_does_not_rollback_repayment_source() {
        var a = makeAccounts()
        guard let creditIndex = a.creditCards.firstIndex(where: { $0.kind == .credit }) else {
            return XCTFail("缺少信用卡")
        }
        let creditID = a.creditCards[creditIndex].id
        a.repayments = [
            CreditCardRepayment(
                cardID: creditID,
                amount: 40,
                date: base.addingTimeInterval(10),
                sourceKey: "wechat"
            )
        ]
        // 还款后用户更新了信用卡欠款基准，但微信零钱基准仍停留在 base
        a.creditCards[creditIndex].owedAnchor = BalanceAnchor(amount: 60, date: base.addingTimeInterval(20))

        AccountLedger.recalculate(accounts: &a, entries: [])

        XCTAssertEqual(a.creditCards[creditIndex].owed, 60, accuracy: 0.001)
        XCTAssertEqual(a.assetBalances[.wechat] ?? 0, 460, accuracy: 0.001)
    }

    func test_credit_card_billDay_survives_codable_roundtrip() throws {
        let card = CreditCard(name: "招行", limit: 10000, owed: 100, repaymentDay: 25, billDay: 7, kind: .credit)
        let data = try JSONEncoder().encode(card)
        let decoded = try JSONDecoder().decode(CreditCard.self, from: data)
        XCTAssertEqual(decoded.billDay, 7)
    }
}

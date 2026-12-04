import XCTest
@testable import AssetLife

/// 分类识别：微信 / 支付宝 / 通用三处共用 CategoryGuesser。
///
/// 这里锁死的是老 bug：整页只要出现「转账」两个字就把整笔记成转账，
/// 而转账在预算、月支出、净资产里都不计收支 —— 等于把这些钱从账本里抹掉。
final class CategoryGuesserTests: XCTestCase {

    // MARK: - 消费绝不能被认成转账

    func test_coffee_shop_is_dining_not_transfer() {
        let text = """
        微信支付
        星巴克咖啡
        -35.00
        支付方式
        招商银行储蓄卡(3529)
        转账说明
        账单分类
        餐饮美食
        """
        XCTAssertEqual(CategoryGuesser.guess(text: text, merchant: "星巴克咖啡", isIncome: false), "dining")
    }

    /// 「转账说明」是微信账单详情页的字段名，普通消费页也可能带这个 label。
    /// 老实现 `contains("转账")` 就是在这里翻的车。
    func test_transfer_label_only_page_is_not_transfer() {
        let text = """
        微信支付
        瑞幸咖啡
        -19.90
        转账说明
        交易单号 4200001234567890
        支付方式 零钱
        """
        XCTAssertEqual(CategoryGuesser.guess(text: text, merchant: "瑞幸咖啡", isIncome: false), "dining")
    }

    func test_real_transfer_is_transfer() {
        let text = """
        微信支付
        转账给 张三
        -200.00
        转账单号 1000050001202601011234567890
        转账说明 还你上个月的钱
        """
        XCTAssertEqual(CategoryGuesser.guess(text: text, merchant: "张三", isIncome: false), "transfer")
    }

    func test_withdraw_to_bank_is_transfer() {
        let text = "零钱提现\n-500.00\n提现到 招商银行储蓄卡(3529)\n服务费 0.50"
        XCTAssertEqual(CategoryGuesser.guess(text: text, merchant: nil, isIncome: false), "transfer")
    }

    // MARK: - 官方「账单分类」字段优先

    func test_official_category_field_wins() {
        let text = """
        账单详情
        商户名称 某某便利店
        -12.00
        账单分类
        交通出行
        """
        XCTAssertEqual(CategoryGuesser.guess(text: text, merchant: "某某便利店", isIncome: false), "transport")
    }

    func test_official_transfer_label_maps_to_transfer() {
        let text = "账单分类 转账红包\n-88.00"
        XCTAssertEqual(CategoryGuesser.guess(text: text, merchant: nil, isIncome: false), "transfer")
    }

    func test_official_same_line_value() {
        XCTAssertEqual(CategoryGuesser.officialCategoryValue(in: "账单分类：餐饮美食\n-20.00"), "餐饮美食")
        XCTAssertEqual(CategoryGuesser.officialCategoryValue(in: "交易分类 日用百货\n-20.00"), "日用百货")
    }

    /// OCR 只抓到「转账红包」这个值、没抓到「账单分类」标签时，
    /// 不能被关键词表里的「红包」拽去人情。
    func test_transfer_label_without_field_is_transfer() {
        XCTAssertEqual(CategoryGuesser.guess(text: "转账红包\n-88.00", merchant: nil, isIncome: false), "transfer")
    }

    /// 官方值说「商户消费」等于没说，应该继续用商户名判断。
    func test_uninformative_official_value_falls_through_to_merchant() {
        let text = "星巴克咖啡\n-35.00\n账单分类\n商户消费"
        XCTAssertEqual(CategoryGuesser.guess(text: text, merchant: "星巴克咖啡", isIncome: false), "dining")
    }

    // MARK: - 支付宝花呗

    /// 用花呗付的外卖是餐饮，不是「信用卡还款」。
    /// 老实现还会返回 `credit_repayment` —— 这个 key 在分类表里根本不存在，落库是空白。
    func test_alipay_huabei_food_is_dining() {
        let text = """
        支付宝
        饿了么
        -28.50
        付款方式
        花呗
        账单分类
        餐饮美食
        """
        XCTAssertEqual(CategoryGuesser.guess(text: text, merchant: "饿了么", isIncome: false), "dining")
    }

    // MARK: - 长词优先

    /// 「美团」是餐饮，「美团单车」是交通。命中取最长关键词。
    func test_longest_keyword_wins() {
        XCTAssertEqual(CategoryGuesser.guess(text: "美团单车 1.5元", merchant: "美团单车", isIncome: false), "transport")
        XCTAssertEqual(CategoryGuesser.guess(text: "美团外卖 32元", merchant: "美团外卖", isIncome: false), "dining")
    }

    func test_common_merchants() {
        let cases: [(String, String)] = [
            ("滴滴出行", "transport"),
            ("中国石化加油站", "transport"),
            ("京东商城", "shopping"),
            ("盒马鲜生", "shopping"),
            ("万达影城", "entertainment"),
            ("国家电网", "housing"),
            ("同仁堂大药房", "medical"),
            ("当当书店", "education"),
            ("微信红包", "social")
        ]
        for (merchant, expected) in cases {
            XCTAssertEqual(
                CategoryGuesser.guess(text: merchant + " -10.00", merchant: merchant, isIncome: false),
                expected,
                "\(merchant) 应该识别成 \(expected)"
            )
        }
    }

    // MARK: - 兜底

    func test_unknown_merchant_falls_back_to_other() {
        let key = CategoryGuesser.guess(text: "某某科技有限公司 -99.00", merchant: "某某科技有限公司", isIncome: false)
        XCTAssertEqual(key, "other")
        XCTAssertNotEqual(key, "transfer")
    }

    func test_empty_text_falls_back_to_other() {
        XCTAssertEqual(CategoryGuesser.guess(text: "", merchant: nil, isIncome: false), "other")
    }

    // MARK: - 收入

    func test_income_categories() {
        XCTAssertEqual(CategoryGuesser.guess(text: "工资 已到账", merchant: nil, isIncome: true), "salary")
        XCTAssertEqual(CategoryGuesser.guess(text: "退款 已原路退回", merchant: nil, isIncome: true), "refund")
        XCTAssertEqual(CategoryGuesser.guess(text: "收到红包", merchant: nil, isIncome: true), "redpacket_income")
        XCTAssertEqual(CategoryGuesser.guess(text: "转给你 200", merchant: nil, isIncome: true), "other_income")
    }

    // MARK: - 扫码付款不是转账

    /// 微信个人收款详情页：「扫二维码付款-给老顽童」同样印着「转账单号」「转账时间」。
    /// 老实现靠「转账单号」判成转账，而转账不计收支 —— 这笔 25 元的支出会从账本里消失。
    func test_qr_payment_to_person_is_not_transfer() {
        let text = """
        老顽童
        -25.00
        扫二维码付款-给老顽童
        当前状态 支付成功
        收款方备注 二维码收款
        支付方式 零钱通
        转账时间 2026年12月04日 10:00:41
        转账单号 10001073012026120400471992775115
        """
        let key = CategoryGuesser.guess(text: text, merchant: "老顽童", isIncome: false)
        XCTAssertNotEqual(key, "transfer")
        XCTAssertEqual(key, "other")
    }

    // MARK: - 合法性

    /// 解析器返回的 key 必须都能在分类表里找到，否则界面上是空白格子。
    func test_every_returned_key_is_valid() {
        let samples: [(String, Bool)] = [
            ("工资", true), ("退款", true), ("随便什么", true),
            ("星巴克", false), ("转账给张三", false), ("随便什么", false)
        ]
        for (text, isIncome) in samples {
            let key = CategoryGuesser.guess(text: text, merchant: nil, isIncome: isIncome)
            XCTAssertTrue(
                CategoryGuesser.isValid(key, isIncome: isIncome),
                "\(text) 返回了非法 key: \(key)"
            )
            XCTAssertNotNil(BookkeepingCategory.find(key: key), "\(key) 在分类表里不存在")
        }
    }
}

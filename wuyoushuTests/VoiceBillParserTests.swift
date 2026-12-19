import XCTest
@testable import AssetLife

/// 语音记账解析（不依赖麦克风，纯字符串逻辑）
final class VoiceBillParserTests: XCTestCase {

    private var fixedNow: Date!

    override func setUp() {
        super.setUp()
        var components = DateComponents()
        components.year = 2026
        components.month = 12
        components.day = 2
        components.hour = 12
        fixedNow = Calendar.current.date(from: components)!
    }

    func test_lunch_yesterday_in_chinese_numeral() {
        let draft = VoiceBillParser.parse("昨天午饭花了三十五块", now: fixedNow)

        XCTAssertEqual(draft.amount ?? 0, 35, accuracy: 0.001)
        XCTAssertFalse(draft.isIncome)
        XCTAssertEqual(draft.categoryKey, "dining")
        XCTAssertEqual(draft.note, "午饭")

        let calendar = Calendar.current
        XCTAssertTrue(calendar.isDate(draft.date, inSameDayAs: fixedNow.addingTimeInterval(-86_400)))
    }

    func test_transport_arabic_amount() {
        let draft = VoiceBillParser.parse("打车26块", now: fixedNow)

        XCTAssertEqual(draft.amount ?? 0, 26, accuracy: 0.001)
        XCTAssertEqual(draft.categoryKey, "transport")
        XCTAssertFalse(draft.isIncome)
    }

    func test_income_salary() {
        let draft = VoiceBillParser.parse("收到工资8000", now: fixedNow)

        XCTAssertEqual(draft.amount ?? 0, 8000, accuracy: 0.001)
        XCTAssertTrue(draft.isIncome)
        XCTAssertEqual(draft.categoryKey, "salary")
    }

    func test_huabei_fund_account() {
        let draft = VoiceBillParser.parse("花呗付了58", now: fixedNow)

        XCTAssertEqual(draft.amount ?? 0, 58, accuracy: 0.001)
        XCTAssertEqual(draft.fundAccountKey, "huabei")
    }

    func test_chinese_numeral_shorthand_thousand() {
        // 一千二 = 1200
        let draft = VoiceBillParser.parse("交房租一千二", now: fixedNow)

        XCTAssertEqual(draft.amount ?? 0, 1200, accuracy: 0.001)
        XCTAssertEqual(draft.categoryKey, "housing")
    }

    func test_chinese_numeral_with_zero_inside() {
        // 一百零八 = 108（不能按 180 算）
        let draft = VoiceBillParser.parse("买药一百零八", now: fixedNow)

        XCTAssertEqual(draft.amount ?? 0, 108, accuracy: 0.001)
        XCTAssertEqual(draft.categoryKey, "medical")
    }

    func test_arabic_with_jiao_tail() {
        // 35块5 = 35.5
        let draft = VoiceBillParser.parse("午饭花了35块5", now: fixedNow)

        XCTAssertEqual(draft.amount ?? 0, 35.5, accuracy: 0.001)
        XCTAssertEqual(draft.categoryKey, "dining")
        XCTAssertEqual(draft.note, "午饭")
    }

    func test_note_only_without_amount() {
        let draft = VoiceBillParser.parse("记一笔买书", now: fixedNow)

        XCTAssertNil(draft.amount)
        XCTAssertEqual(draft.note, "买书")
        XCTAssertEqual(draft.categoryKey, "education")
    }

    func test_date_number_is_not_amount() {
        // 12月3日 里的数字不能被当成金额
        let draft = VoiceBillParser.parse("12月3日买菜花了20", now: fixedNow)

        XCTAssertEqual(draft.amount ?? 0, 20, accuracy: 0.001)
        XCTAssertEqual(draft.categoryKey, "shopping")
    }

    func test_wechat_refund_is_income() {
        let draft = VoiceBillParser.parse("收到退款6块", now: fixedNow)

        XCTAssertEqual(draft.amount ?? 0, 6, accuracy: 0.001)
        XCTAssertTrue(draft.isIncome)
        XCTAssertEqual(draft.categoryKey, "refund")
    }

    func test_wechat_fund_account() {
        let draft = VoiceBillParser.parse("微信付了12块", now: fixedNow)

        XCTAssertEqual(draft.amount ?? 0, 12, accuracy: 0.001)
        XCTAssertEqual(draft.fundAccountKey, "wechat")
    }

    func test_today_breakfast_with_yuan() {
        let draft = VoiceBillParser.parse("今天早餐8元", now: fixedNow)

        XCTAssertEqual(draft.amount ?? 0, 8, accuracy: 0.001)
        XCTAssertEqual(draft.note, "早餐")
        XCTAssertEqual(draft.categoryKey, "dining")
        XCTAssertTrue(Calendar.current.isDate(draft.date, inSameDayAs: fixedNow))
    }

    func test_chinese_numeral_thousand_and_fifty() {
        // 一千零五十 = 1050
        let draft = VoiceBillParser.parse("交电费一千零五十", now: fixedNow)

        XCTAssertEqual(draft.amount ?? 0, 1050, accuracy: 0.001)
        XCTAssertEqual(draft.categoryKey, "housing")
    }

    func test_chinese_numeral_three_hundred_fifty() {
        // 三百五 = 350（口语省略了「十」）
        let draft = VoiceBillParser.parse("买衣服花了三百五", now: fixedNow)

        XCTAssertEqual(draft.amount ?? 0, 350, accuracy: 0.001)
        XCTAssertEqual(draft.categoryKey, "shopping")
    }

    func test_arabic_decimal_amount_preserves_decimal_point() {
        let draft = VoiceBillParser.parse("午饭花了12.5元", now: fixedNow)
        XCTAssertEqual(draft.amount ?? 0, 12.5, accuracy: 0.001)

        let coffee = VoiceBillParser.parse("买咖啡19.90元。", now: fixedNow)
        XCTAssertEqual(coffee.amount ?? 0, 19.9, accuracy: 0.001)
    }

    func test_jiao_and_mao_units_divide_by_ten() {
        let mao = VoiceBillParser.parse("买塑料袋5毛", now: fixedNow)
        XCTAssertEqual(mao.amount ?? 0, 0.5, accuracy: 0.001)

        let chineseMao = VoiceBillParser.parse("买袋子五毛", now: fixedNow)
        XCTAssertEqual(chineseMao.amount ?? 0, 0.5, accuracy: 0.001)
    }
}

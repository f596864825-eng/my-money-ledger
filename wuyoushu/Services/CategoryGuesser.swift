import Foundation

/// 账单分类识别（微信 / 支付宝 / 通用三处共用一套）。
///
/// 老实现有三份互不一致的「关键词 → 分类」表，而且都是 `[String: String]` 字典遍历：
/// 哈希顺序每次启动都不一样，同一张截图两次识别可能给出不同答案。
/// 更严重的是表里挂着 `"转账": "transfer"`，只要整页文字出现「转账」两个字
/// （账单详情页的「转账说明」「转账单号」，甚至备注里的一句闲聊），
/// 这笔消费就被记成转账 —— 而转账在预算、支出统计、净资产里都是**不计收支**的，
/// 钱于是从账本里凭空消失。
///
/// 现在统一走这里，判定顺序：
/// 1. 页面上的官方「账单分类」字段（最权威，微信支付宝都写这个）
/// 2. 转账强证据（「转账给」「转账单号」「零钱提现」这类只有转账页才有的字样）
/// 3. 商户 / 关键词表（有序、长词优先，覆盖主流品牌）
/// 4. 兜底 `other`（永不返回 `transfer`）
enum CategoryGuesser {

    // MARK: - 合法分类

    static let expenseKeys: Set<String> = [
        "dining", "transport", "shopping", "entertainment",
        "housing", "medical", "education", "social",
        "transfer", "homelife", "other"
    ]

    static let incomeKeys: Set<String> = [
        "salary", "parttime", "investment",
        "redpacket_income", "refund", "other_income"
    ]

    /// 支出兜底分类。识别不出来就落「其他」，绝不落到「转账」。
    static let fallbackExpenseKey = "other"

    static func isValid(_ key: String, isIncome: Bool) -> Bool {
        isIncome ? incomeKeys.contains(key) : expenseKeys.contains(key)
    }

    // MARK: - 入口

    static func guess(text: String, merchant: String?, isIncome: Bool) -> String {
        isIncome
            ? guessIncome(text: text, merchant: merchant)
            : guessExpense(text: text, merchant: merchant)
    }

    // MARK: - 收入

    private static func guessIncome(text: String, merchant: String?) -> String {
        let combined = normalized(text + " " + (merchant ?? ""))
        for rule in incomeRules where combined.contains(rule.keyword) {
            return rule.category
        }
        return "other_income"
    }

    private static let incomeRules: [(keyword: String, category: String)] = [
        ("工资", "salary"), ("薪资", "salary"), ("薪水", "salary"),
        ("奖金", "salary"), ("年终奖", "salary"), ("绩效", "salary"),
        ("报销", "other_income"), ("退款", "refund"), ("退回", "refund"),
        ("退税", "refund"), ("返现", "refund"),
        ("红包", "redpacket_income"),
        ("兼职", "parttime"), ("稿费", "parttime"), ("劳务", "parttime"),
        ("理财", "investment"), ("收益", "investment"), ("利息", "investment"),
        ("分红", "investment"), ("余额宝", "investment")
    ]

    // MARK: - 支出

    private static func guessExpense(text: String, merchant: String?) -> String {
        // 1) 官方「账单分类」字段
        if let official = officialCategoryValue(in: text),
           let mapped = mapOfficialValue(official),
           !isUninformativeOfficialValue(official) {
            return mapped
        }

        // 2) 转账强证据。必须抢在关键词前面：
        //    「转账给张三 备注：晚饭」是转账，不是餐饮。
        //
        //    但「扫二维码付款-给老顽童」是**付钱**，不是转账：微信的个人收款详情页
        //    同样印着「转账时间」「转账单号」，不挡一下，一笔 25 元的扫码付款
        //    会被判成转账 —— 转账不计收支，这笔钱就从支出统计里消失了。
        let combined = normalized(text + " " + (merchant ?? ""))
        let isQRPayment = combined.contains("扫二维码付款")
            || combined.contains("扫码付款")
            || combined.contains("二维码付款")
        if !isQRPayment && containsTransferEvidence(combined) {
            return "transfer"
        }

        // 3) 商户名优先于整页文本：整页里「支付方式」等字段常常夹带无关商户词
        if let merchantKey = matchedCategory(in: normalized(merchant ?? "")) {
            return merchantKey
        }
        if let textKey = matchedCategory(in: combined) {
            return textKey
        }

        // 4) 兜底
        return fallbackExpenseKey
    }

    // MARK: - 官方分类字段

    private static let officialLabels = ["账单分类", "交易分类", "消费分类", "账单类型"]

    /// 读出「账单分类」后面那个值。
    ///
    /// 微信 / 支付宝的账单详情页都会写这一行，值本身就是平台判好的分类
    /// （餐饮美食、交通出行、转账红包……），比我们自己猜准得多。
    static func officialCategoryValue(in text: String) -> String? {
        let lines = text
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        for (index, line) in lines.enumerated() {
            for label in officialLabels where line.contains(label) {
                if let sameLine = valueAfter(label: label, in: line), isPlausibleValue(sameLine) {
                    return sameLine
                }
                if index + 1 < lines.count {
                    let next = lines[index + 1]
                    if isPlausibleValue(next), !officialLabels.contains(where: { next.contains($0) }) {
                        return next
                    }
                }
            }
        }
        return nil
    }

    private static func valueAfter(label: String, in line: String) -> String? {
        guard let range = line.range(of: label) else { return nil }
        var rest = String(line[range.upperBound...])
        rest = rest.trimmingCharacters(in: .whitespacesAndNewlines)
        rest = rest.trimmingCharacters(in: CharacterSet(charactersIn: "：: 　"))
        return rest.isEmpty ? nil : rest
    }

    private static func isPlausibleValue(_ value: String) -> Bool {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (2...12).contains(trimmed.count) else { return false }
        // 纯数字 / 纯符号不是分类值
        guard trimmed.rangeOfCharacter(from: .letters) != nil else { return false }
        return true
    }

    /// 平台官方分类值 → 我们的分类 key。
    /// 先整值精确命中，再退化为包含匹配（OCR 常把「餐饮美食」拆成「餐饮 美食」）。
    private static let officialValueMap: [(token: String, category: String)] = [
        ("餐饮美食", "dining"), ("餐饮", "dining"), ("美食", "dining"),
        ("食品酒水", "dining"), ("咖啡", "dining"), ("外卖", "dining"), ("茶饮", "dining"),

        ("交通出行", "transport"), ("交通", "transport"), ("出行", "transport"),
        ("打车", "transport"), ("加油", "transport"), ("公共交通", "transport"),

        ("日用百货", "shopping"), ("服饰装扮", "shopping"), ("数码电器", "shopping"),
        ("电商购物", "shopping"), ("购物", "shopping"), ("百货", "shopping"),

        ("文化休闲", "entertainment"), ("休闲", "entertainment"), ("娱乐", "entertainment"),
        ("影音", "entertainment"), ("游戏", "entertainment"),

        ("住房物业", "housing"), ("居住", "housing"), ("住房", "housing"),
        ("生活缴费", "housing"), ("充值缴费", "housing"), ("物业", "housing"), ("房租", "housing"),

        ("医疗健康", "medical"), ("医疗", "medical"), ("健康", "medical"),
        ("教育培训", "education"), ("教育", "education"), ("培训", "education"),

        ("转账红包", "transfer"), ("转账", "transfer"), ("提现", "transfer"),

        ("人情", "social"), ("红包", "social"), ("礼金", "social"),

        ("商户消费", "other"), ("其他", "other")
    ]

    private static func mapOfficialValue(_ value: String) -> String? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if let exact = officialValueMap.first(where: { $0.token == trimmed }) {
            return exact.category
        }
        // 包含匹配：长的 token 优先，避免「转账红包」先撞上「红包」
        let ordered = officialValueMap.sorted { $0.token.count > $1.token.count }
        return ordered.first(where: { trimmed.contains($0.token) })?.category
    }

    /// 「商户消费」「其他」这类官方值等于什么都没说 ——
    /// 这时候别急着收工，让后面的商户关键词再试一把（星巴克总比「商户消费」有用）。
    private static let uninformativeOfficialValues: Set<String> = [
        "商户消费", "消费", "其他", "其他消费", "未知", "未分类", "综合"
    ]

    private static func isUninformativeOfficialValue(_ value: String) -> Bool {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return uninformativeOfficialValues.contains(trimmed)
    }

    // MARK: - 转账强证据

    /// 只有这些字样出现，才认为整页是一笔转账。
    /// 注意这里刻意不放「转账说明」—— 那是账单页常见的字段名，
    /// 老代码就是靠 `contains("转账")` 把普通消费全判成转账的。
    private static let transferEvidence: [String] = [
        // 支付宝把转账归在「转账红包」，OCR 常常只抓到值、抓不到「账单分类」这个标签
        "转账红包",
        "转账给", "转给", "转账到", "向对方转账", "转账单号",
        "转账成功", "对方已收款", "等待对方收款",
        "零钱提现", "提现到", "转到银行卡", "已存入零钱"
    ]

    private static func containsTransferEvidence(_ normalizedText: String) -> Bool {
        transferEvidence.contains { normalizedText.contains($0) }
    }

    // MARK: - 关键词表

    /// 命中取**最长**关键词：这样「美团单车」走交通，而不会被「美团」拽去餐饮。
    private static let keywordRules: [(keyword: String, category: String)] = {
        let raw: [(String, String)] = [
            // 餐饮
            ("餐饮", "dining"), ("美食", "dining"), ("外卖", "dining"), ("餐厅", "dining"),
            ("饭店", "dining"), ("食堂", "dining"), ("小吃", "dining"), ("快餐", "dining"),
            ("火锅", "dining"), ("烧烤", "dining"), ("麻辣烫", "dining"), ("米线", "dining"),
            ("炸鸡", "dining"), ("披萨", "dining"), ("汉堡", "dining"), ("寿司", "dining"),
            ("面馆", "dining"), ("饺子", "dining"), ("包子", "dining"), ("生煎", "dining"),
            ("小笼包", "dining"), ("早餐", "dining"), ("午餐", "dining"), ("晚餐", "dining"),
            ("夜宵", "dining"), ("聚餐", "dining"), ("零食", "dining"), ("奶茶", "dining"),
            ("咖啡", "dining"), ("饮品", "dining"), ("饮料", "dining"), ("烘焙", "dining"),
            ("蛋糕", "dining"), ("面包", "dining"), ("便当", "dining"), ("盒饭", "dining"),
            ("美团外卖", "dining"), ("饿了么", "dining"), ("美团", "dining"),
            ("肯德基", "dining"), ("麦当劳", "dining"), ("汉堡王", "dining"), ("必胜客", "dining"),
            ("星巴克", "dining"), ("瑞幸", "dining"), ("库迪", "dining"), ("喜茶", "dining"),
            ("奈雪", "dining"), ("蜜雪", "dining"), ("茶百道", "dining"), ("古茗", "dining"),
            ("沪上阿姨", "dining"), ("霸王茶姬", "dining"), ("元气森林", "dining"),
            ("海底捞", "dining"), ("西贝", "dining"), ("老乡鸡", "dining"), ("真功夫", "dining"),
            ("杨国福", "dining"), ("张亮", "dining"), ("兰州拉面", "dining"), ("沙县", "dining"),
            ("萨莉亚", "dining"), ("呷哺", "dining"), ("太二", "dining"), ("茶餐厅", "dining"),
            // 英文商户名：微信 / 支付宝详情页写的是品牌原名（WalmartHK、Starbucks），
            // 只认中文会把它们全丢进「其他」
            ("starbucks", "dining"), ("mcdonald", "dining"), ("kfc", "dining"),
            ("burger king", "dining"), ("pizza hut", "dining"), ("domino", "dining"),
            ("coffee", "dining"), ("cafe", "dining"), ("bakery", "dining"),
            ("restaurant", "dining"), ("noodle", "dining"),

            // 交通
            ("滴滴", "transport"), ("高德打车", "transport"), ("曹操出行", "transport"),
            ("T3出行", "transport"), ("花小猪", "transport"), ("首汽", "transport"),
            ("出租车", "transport"), ("打车", "transport"), ("网约车", "transport"),
            ("地铁", "transport"), ("公交", "transport"), ("轨道交通", "transport"),
            ("一卡通", "transport"), ("亿通行", "transport"),
            ("共享单车", "transport"), ("哈啰", "transport"), ("青桔", "transport"),
            ("美团单车", "transport"), ("摩拜", "transport"),
            ("加油", "transport"), ("中石化", "transport"), ("中石油", "transport"),
            ("壳牌", "transport"), ("充电桩", "transport"), ("特来电", "transport"),
            ("停车", "transport"), ("ETC", "transport"), ("高速", "transport"),
            ("高铁", "transport"), ("铁路", "transport"), ("12306", "transport"),
            ("机票", "transport"), ("航空", "transport"), ("航班", "transport"),
            ("机场", "transport"), ("车票", "transport"), ("车费", "transport"),
            ("uber", "transport"), ("grab", "transport"), ("taxi", "transport"),
            ("lyft", "transport"),

            // 购物
            ("淘宝", "shopping"), ("天猫", "shopping"), ("京东", "shopping"),
            ("拼多多", "shopping"), ("唯品会", "shopping"), ("得物", "shopping"),
            ("闲鱼", "shopping"), ("苏宁", "shopping"), ("国美", "shopping"),
            ("小米", "shopping"), ("华为", "shopping"), ("优衣库", "shopping"),
            ("ZARA", "shopping"), ("耐克", "shopping"), ("阿迪", "shopping"),
            ("李宁", "shopping"), ("安踏", "shopping"), ("无印良品", "shopping"),
            ("名创优品", "shopping"), ("沃尔玛", "shopping"), ("永辉", "shopping"),
            ("家乐福", "shopping"), ("大润发", "shopping"), ("华润万家", "shopping"),
            ("盒马", "shopping"), ("山姆", "shopping"), ("Costco", "shopping"),
            ("7-11", "shopping"), ("全家", "shopping"), ("罗森", "shopping"),
            ("便利蜂", "shopping"), ("美宜佳", "shopping"),
            ("超市", "shopping"), ("便利店", "shopping"), ("商场", "shopping"),
            ("百货", "shopping"), ("日用品", "shopping"), ("生活用品", "shopping"),
            ("衣服", "shopping"), ("鞋子", "shopping"), ("包包", "shopping"),
            ("数码", "shopping"), ("家电", "shopping"), ("家具", "shopping"),
            ("宜家", "shopping"), ("鲜花", "shopping"), ("购物", "shopping"),
            // 英文 / 港澳商户名
            ("walmart", "shopping"), ("hktvmall", "shopping"), ("parknshop", "shopping"),
            ("wellcome", "shopping"), ("mannings", "shopping"), ("watsons", "shopping"),
            ("amazon", "shopping"), ("ebay", "shopping"), ("shein", "shopping"),
            ("taobao", "shopping"), ("tmall", "shopping"), ("apple store", "shopping"),
            ("ikea", "shopping"), ("uniqlo", "shopping"), ("decathlon", "shopping"),
            ("supermarket", "shopping"), ("grocery", "shopping"),

            // 娱乐
            ("电影", "entertainment"), ("影城", "entertainment"), ("万达", "entertainment"),
            ("猫眼", "entertainment"), ("淘票票", "entertainment"),
            ("游戏", "entertainment"), ("Steam", "entertainment"), ("米哈游", "entertainment"),
            ("KTV", "entertainment"), ("唱歌", "entertainment"), ("剧本杀", "entertainment"),
            ("密室", "entertainment"), ("桌游", "entertainment"), ("健身", "entertainment"),
            ("游泳", "entertainment"), ("球馆", "entertainment"), ("景区", "entertainment"),
            ("演出", "entertainment"), ("演唱会", "entertainment"),
            ("爱奇艺", "entertainment"), ("腾讯视频", "entertainment"), ("优酷", "entertainment"),
            ("芒果TV", "entertainment"), ("哔哩哔哩", "entertainment"),
            ("网易云音乐", "entertainment"), ("QQ音乐", "entertainment"),

            // 居住
            ("房租", "housing"), ("租金", "housing"), ("物业", "housing"),
            ("水费", "housing"), ("电费", "housing"), ("燃气", "housing"),
            ("煤气", "housing"), ("水电", "housing"),
            ("国家电网", "housing"), ("供电", "housing"), ("供水", "housing"),
            ("宽带", "housing"), ("网费", "housing"),
            ("维修", "housing"),

            // 医疗
            ("医院", "medical"), ("门诊", "medical"), ("挂号", "medical"),
            ("诊所", "medical"), ("药房", "medical"), ("药店", "medical"),
            ("药品", "medical"), ("大药房", "medical"), ("体检", "medical"),
            ("口腔", "medical"), ("牙科", "medical"), ("眼科", "medical"),
            ("中医", "medical"), ("保健", "medical"),

            // 教育
            ("学费", "education"), ("培训", "education"), ("课程", "education"),
            ("网课", "education"), ("书店", "education"), ("图书", "education"),
            ("书籍", "education"), ("文具", "education"), ("考试", "education"),
            ("报名", "education"), ("驾校", "education"), ("学校", "education"),
            ("幼儿园", "education"), ("教育", "education"),

            // 居家生活
            ("话费", "homelife"), ("中国移动", "homelife"), ("中国联通", "homelife"),
            ("中国电信", "homelife"), ("充值话费", "homelife"),
            ("家政", "homelife"), ("保洁", "homelife"), ("上门服务", "homelife"),
            ("快递", "homelife"), ("顺丰", "homelife"), ("菜鸟", "homelife"), ("京东物流", "homelife"),
            ("宠物", "homelife"), ("猫粮", "homelife"), ("狗粮", "homelife"), ("宠物医院", "homelife"),
            ("绿植", "homelife"), ("花卉", "homelife"),

            // 人情
            ("红包", "social"), ("礼物", "social"), ("礼品", "social"),
            ("请客", "social"), ("份子", "social"), ("婚礼", "social"),
            ("随礼", "social"), ("捐款", "social"), ("孝敬", "social")
        ]
        let mapped: [(keyword: String, category: String)] = raw.map { (keyword: $0.0, category: $0.1) }
        return mapped.sorted { $0.keyword.count > $1.keyword.count }
    }()

    private static func matchedCategory(in text: String) -> String? {
        guard !text.isEmpty else { return nil }
        let lower = text.lowercased()
        for rule in keywordRules where lower.contains(rule.keyword.lowercased()) {
            return rule.category
        }
        return nil
    }

    // MARK: - 工具

    private static func normalized(_ text: String) -> String {
        text
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

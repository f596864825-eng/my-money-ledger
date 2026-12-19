import Foundation

/// 一句话记账的解析结果。
struct VoiceBillDraft: Equatable {
    var amount: Double?
    var isIncome: Bool = false
    var categoryKey: String?
    var note: String = ""
    var date: Date = Date()
    var fundAccountKey: String?
}

/// 把中文口述转成一条账单草稿。
/// 例如：「昨天午饭花了三十五块」→ 日期=昨天、支出、餐饮、¥35、备注「午饭」。
enum VoiceBillParser {

    // MARK: - 入口

    static func parse(_ rawText: String, now: Date = Date()) -> VoiceBillDraft {
        let cleaned = clean(rawText)
        let body = stripFillers(cleaned)

        let isIncome = detectIncome(body)
        let amount = extractAmount(body)
        let note = makeNote(from: body, removing: amount?.range)
        let categoryKey = guessCategory(in: body, isIncome: isIncome)

        return VoiceBillDraft(
            amount: amount?.value,
            isIncome: isIncome,
            categoryKey: categoryKey,
            note: note,
            date: detectDate(in: body, now: now),
            fundAccountKey: detectFundAccount(in: body)
        )
    }

    // MARK: - 文本清洗

    private static let nonDecimalDotRegex = try? NSRegularExpression(pattern: "(?<!\\d)\\.|\\.(?!\\d)")

    private static func clean(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // 保留数字间的小数点（如 12.5 / 19.90），仅移除句末或孤立的英文句点
        let dotNormalized: String
        if let regex = nonDecimalDotRegex {
            let range = NSRange(location: 0, length: (trimmed as NSString).length)
            dotNormalized = regex.stringByReplacingMatches(in: trimmed, range: range, withTemplate: "")
        } else {
            dotNormalized = trimmed
        }
        let punctuation = CharacterSet(charactersIn: "。，、！？!?；;：:,·…~～\"'“”‘’()（）[]【】")
        return dotNormalized.components(separatedBy: punctuation).joined()
    }

    private static let fillerPrefixes = [
        "帮我记一下", "帮我记一笔", "帮我记", "帮我记个账", "帮我",
        "记一笔", "记个账", "记账", "我想记", "我想", "嗯", "那个", "就是", "然后"
    ]

    private static func stripFillers(_ text: String) -> String {
        var result = text
        var didStrip = true
        while didStrip {
            didStrip = false
            for prefix in fillerPrefixes where result.hasPrefix(prefix) && result.count > prefix.count {
                result.removeFirst(prefix.count)
                didStrip = true
            }
        }
        return result
    }

    // MARK: - 收支方向

    private static let incomeKeywords = [
        "工资", "薪水", "薪资", "发薪", "奖金", "报销", "退款", "退货", "返现",
        "收到", "收入", "进账", "赚了", "赚到", "利息", "分红", "中奖", "压岁钱",
        "收款", "卖了", "转账收"
    ]

    private static let expenseKeywords = [
        "花了", "花掉", "付了", "付款", "支付", "买了", "支出", "消费",
        "交了", "交费", "充值", "充了", "请客", "转给", "转账给", "打赏", "还款", "订了"
    ]

    private static func detectIncome(_ text: String) -> Bool {
        let incomeIndex = firstIndex(ofAny: incomeKeywords, in: text)
        let expenseIndex = firstIndex(ofAny: expenseKeywords, in: text)

        switch (incomeIndex, expenseIndex) {
        case let (income?, expense?):
            return income < expense
        case (_?, nil):
            return true
        default:
            return false
        }
    }

    private static func firstIndex(ofAny keywords: [String], in text: String) -> Int? {
        var best: Int?
        for keyword in keywords {
            guard let range = text.range(of: keyword) else { continue }
            let index = text.distance(from: text.startIndex, to: range.lowerBound)
            if best == nil || index < best! {
                best = index
            }
        }
        return best
    }

    // MARK: - 金额

    struct AmountMatch {
        let value: Double
        let range: NSRange
    }

    private struct ScoredAmount {
        let match: AmountMatch
        let score: Int
    }

    private static let currencyUnitChars = "元块圆毛角钱"

    private static func extractAmount(_ text: String) -> AmountMatch? {
        let candidates = arabicCandidates(text) + chineseCandidates(text)
        guard let best = candidates.max(by: { $0.score < $1.score }) else { return nil }
        guard best.score >= -1, best.match.value > 0, best.match.value < 100_000_000 else { return nil }
        return best.match
    }

    private static let arabicRegex = try? NSRegularExpression(pattern: "[0-9]+(?:\\.[0-9]{1,2})?")

    private static func arabicCandidates(_ text: String) -> [ScoredAmount] {
        guard let regex = arabicRegex else { return [] }
        let ns = text as NSString
        var results: [ScoredAmount] = []

        for match in regex.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            guard var value = Double(ns.substring(with: match.range)) else { continue }
            var range = match.range
            var score = 0

            let charBefore = character(in: ns, at: range.location - 1)
            let charAfter = character(in: ns, at: range.location + range.length)

            if let charAfter, currencyUnitChars.contains(charAfter) {
                score += 4
                if charAfter == "毛" || charAfter == "角" {
                    // 5毛 / 5角 → 0.5
                    value /= 10
                    range = NSRange(location: range.location, length: range.length + 1)
                } else if let decimalChar = character(in: ns, at: range.location + range.length + 1),
                          let decimal = decimalChar.wholeNumberValue, decimal >= 0, decimal <= 9 {
                    // 35块5 → 35.5
                    value += Double(decimal) / 10
                    range = NSRange(location: range.location, length: range.length + 2)
                }
            }
            if let charBefore, charBefore == "¥" || charBefore == "￥" {
                score += 3
            }
            if let charBefore, "花付收赚到给共计是了约".contains(charBefore) {
                score += 1
            }
            if let charAfter, "月日号年点分秒%".contains(charAfter) {
                score -= 6
            }
            if match.range.length >= 7 {
                score -= 8
            }

            results.append(ScoredAmount(match: AmountMatch(value: value, range: range), score: score))
        }
        return results
    }

    private static let chineseRegex = try? NSRegularExpression(
        pattern: "[零〇一二三四五六七八九十百千万亿两]+(?:点[零〇一二三四五六七八九]+)?"
    )

    private static func chineseCandidates(_ text: String) -> [ScoredAmount] {
        guard let regex = chineseRegex else { return [] }
        let ns = text as NSString
        var results: [ScoredAmount] = []

        for match in regex.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            let raw = ns.substring(with: match.range)
            guard var value = chineseNumber(raw) else { continue }
            var range = match.range
            var score = 0

            let charBefore = character(in: ns, at: range.location - 1)
            let charAfter = character(in: ns, at: range.location + range.length)

            let hasUnitAfter = charAfter.map { currencyUnitChars.contains($0) } ?? false
            let hasVerbBefore = charBefore.map { "花付收赚到给共计是了约".contains($0) } ?? false
            let isAtEnd = range.location + range.length >= ns.length

            // 没有单位、前面也没有动词的中文数字多半是「一起」「一点」这类词，跳过；
            // 但句尾的两位数（「午饭三十五」）仍然当作金额。
            guard hasUnitAfter || hasVerbBefore || (isAtEnd && raw.count >= 2) else { continue }

            if hasUnitAfter {
                score += 4
                if charAfter == "毛" || charAfter == "角" {
                    value /= 10
                    range = NSRange(location: range.location, length: range.length + 1)
                } else if let decimalChar = character(in: ns, at: range.location + range.length + 1),
                          let decimal = chineseDigitValue(decimalChar) {
                    // 三十五块五 → 35.5
                    value += Double(decimal) / 10
                    range = NSRange(location: range.location, length: range.length + 2)
                }
            }
            if hasVerbBefore { score += 1 }

            results.append(ScoredAmount(match: AmountMatch(value: value, range: range), score: score))
        }
        return results
    }

    private static func character(in ns: NSString, at index: Int) -> Character? {
        guard index >= 0, index < ns.length else { return nil }
        return ns.substring(with: NSRange(location: index, length: 1)).first
    }

    // MARK: - 中文数字

    private static let chineseDigits: [Character: Int] = [
        "零": 0, "〇": 0, "一": 1, "二": 2, "两": 2, "三": 3, "四": 4,
        "五": 5, "六": 6, "七": 7, "八": 8, "九": 9
    ]

    private static func chineseDigitValue(_ char: Character) -> Int? {
        chineseDigits[char]
    }

    private static func unitValue(_ char: Character) -> Int? {
        switch char {
        case "十": return 10
        case "百": return 100
        case "千": return 1000
        case "万": return 10_000
        case "亿": return 100_000_000
        default: return nil
        }
    }

    static func chineseNumber(_ raw: String) -> Double? {
        guard !raw.isEmpty else { return nil }

        var integerPart = raw
        var decimalPart: String?

        if let dotIndex = raw.firstIndex(of: "点") {
            decimalPart = String(raw[raw.index(after: dotIndex)...])
            integerPart = String(raw[..<dotIndex])
        }

        guard let integer = integerValue(of: integerPart) else { return nil }
        var value = Double(integer)

        if let decimalPart, !decimalPart.isEmpty {
            var digits = ""
            for char in decimalPart {
                guard let digit = chineseDigits[char] else { break }
                digits += String(digit)
            }
            if !digits.isEmpty, let fraction = Double("0." + digits) {
                value += fraction
            }
        }
        return value
    }

    private static func integerValue(of text: String) -> Int? {
        guard !text.isEmpty else { return nil }

        var total = 0
        var section = 0
        var number = 0
        var lastUnit = 0
        var sawUnit = false

        for char in text {
            if let digit = chineseDigits[char] {
                number = digit
                continue
            }
            guard let unit = unitValue(char) else { return nil }
            sawUnit = true

            if unit >= 10_000 {
                section = (section + number) * unit
                total += section
                section = 0
            } else {
                if number == 0 { number = 1 }   // 「十」= 10
                section += number * unit
            }
            number = 0
            lastUnit = unit
        }

        total += section + number

        // 口语缩写：一千二 = 1200，三百五 = 350，两千五 = 2500（「一百零八」有「零」不算）
        if sawUnit, lastUnit >= 100, let last = text.last, let digit = chineseDigits[last], digit > 0 {
            let chars = Array(text)
            let hasZeroBefore = chars.count >= 2 && (chars[chars.count - 2] == "零" || chars[chars.count - 2] == "〇")
            if !hasZeroBefore {
                total += digit * (lastUnit / 10) - digit
            }
        }

        return total
    }

    // MARK: - 备注

    private static let trailingNoise = [
        "块钱", "元钱", "钱", "元", "块", "毛", "角",
        "花了", "花掉", "花", "付了", "付款", "支付", "用了", "消费了", "消费",
        "支出", "收到", "收入", "赚了", "进账", "一共", "总共", "大概",
        "差不多", "总计", "合计", "转了", "转给", "给了", "给",
        "了", "的", "吧", "啊", "呢", "哦", "嗯"
    ]

    private static func makeNote(from text: String, removing amountRange: NSRange?) -> String {
        var note = text

        if let amountRange, let range = Range(amountRange, in: note) {
            note.removeSubrange(range)
        }

        // 「昨天午饭」→「午饭」：日期已经单独记了，备注里不用重复
        for word in ["大前天", "前天", "昨天", "今天", "刚才"] {
            if note.hasPrefix(word) && note.count > word.count {
                note.removeFirst(word.count)
                break
            }
        }

        var changed = true
        while changed {
            changed = false
            let trimmed = note.trimmingCharacters(in: .whitespaces)
            for noise in trailingNoise where trimmed.hasSuffix(noise) && trimmed.count > noise.count {
                note = String(trimmed.dropLast(noise.count))
                changed = true
                break
            }
        }

        note = note.trimmingCharacters(in: .whitespacesAndNewlines)
        if note.count > 30 {
            note = String(note.prefix(30))
        }
        return note
    }

    // MARK: - 分类

    private static let expenseRules: [(key: String, keywords: [String])] = [
        ("dining", ["吃饭", "早餐", "早饭", "午餐", "午饭", "晚餐", "晚饭", "外卖", "奶茶", "咖啡",
                    "火锅", "烧烤", "夜宵", "零食", "水果", "饮料", "食堂", "餐厅", "饭店",
                    "麦当劳", "肯德基", "星巴克", "瑞幸", "蜜雪", "面包", "蛋糕", "聚餐"]),
        ("transport", ["打车", "滴滴", "出租车", "地铁", "公交", "高铁", "火车", "机票", "飞机",
                       "加油", "停车", "共享单车", "骑车", "过路费", "网约车", "车费"]),
        ("shopping", ["淘宝", "京东", "拼多多", "超市", "商场", "衣服", "裤子", "鞋", "包包",
                      "日用品", "纸巾", "洗发水", "化妆品", "护肤", "快递", "网购", "买菜",
                      "菜市场", "买东西"]),
        ("entertainment", ["电影", "游戏", "唱歌", "KTV", "演出", "门票", "会员", "健身",
                           "旅游", "桌游", "密室", "剧本杀"]),
        ("housing", ["房租", "水费", "电费", "燃气", "物业", "宽带", "网费", "维修", "家电", "家具"]),
        ("medical", ["医院", "看病", "挂号", "买药", "药店", "体检", "牙医", "门诊", "疫苗"]),
        ("education", ["买书", "书籍", "课程", "学费", "培训", "考试", "报名", "网课", "文具"]),
        ("social", ["红包", "礼物", "份子钱", "随礼", "婚礼", "请客", "孝敬"]),
        ("other", ["日杂", "杂费", "罚款", "丢失"])
    ]

    private static let incomeRules: [(key: String, keywords: [String])] = [
        ("salary", ["工资", "薪资", "月薪", "发薪", "薪水"]),
        ("parttime", ["兼职", "外快", "私活", "副业"]),
        ("investment", ["利息", "分红", "基金", "股票", "理财", "收益"]),
        ("refund", ["退款", "退货", "返现"]),
        ("redpacket_income", ["红包", "压岁钱"]),
        ("other_income", ["收入", "进账", "收到", "报销", "奖金"])
    ]

    private static func guessCategory(in text: String, isIncome: Bool) -> String? {
        let rules = isIncome ? incomeRules : expenseRules
        for rule in rules {
            for keyword in rule.keywords where text.contains(keyword) {
                // 确认分类 key 在当前版本里真的存在，避免拿到空分类
                if BookkeepingCategory.find(key: rule.key) != nil {
                    return rule.key
                }
                break
            }
        }
        return nil
    }

    // MARK: - 日期

    private static func detectDate(in text: String, now: Date) -> Date {
        let calendar = Calendar.current
        let offset: Int?
        if text.contains("大前天") {
            offset = -3
        } else if text.contains("前天") {
            offset = -2
        } else if text.contains("昨天") {
            offset = -1
        } else if text.contains("今天") || text.contains("刚才") {
            offset = 0
        } else {
            offset = nil
        }
        guard let offset, offset != 0 else { return now }
        return calendar.date(byAdding: .day, value: offset, to: now) ?? now
    }

    // MARK: - 付款方式

    private static let fundRules: [(key: String, keywords: [String])] = [
        ("huabei", ["花呗"]),
        ("credit", ["信用卡", "刷卡"]),
        ("wechat", ["微信", "零钱"]),
        ("alipay", ["支付宝", "余额宝"]),
        ("debit", ["储蓄卡", "借记卡", "银行卡"]),
        ("cash", ["现金"])
    ]

    private static func detectFundAccount(in text: String) -> String? {
        for rule in fundRules {
            if rule.keywords.contains(where: { text.contains($0) }) {
                return FundAccount.find(key: rule.key)?.key ?? rule.key
            }
        }
        return nil
    }
}

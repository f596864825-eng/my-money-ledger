import Foundation
import CoreFoundation

/// 把任意来源的账单文本（CSV / TSV / 银行短信式自由文本）整理成「表头 + 数据行」
struct BillTable {
    enum Mode: String {
        case table = "表格"
        case freeform = "自由文本"
    }

    var mode: Mode
    var header: [String]
    var rows: [[String]]
    /// 给用户看的一句话识别说明，例如「逗号分隔、42 行」
    var summary: String
}

/// 账单文本解析器。
/// 设计目标：不管用户从哪里复制来的文字，都不要以「文件为空」「读取失败」收场。
/// 1. 先按分隔符（制表符/逗号/分号/竖线）尝试当表格解析；
/// 2. 表格里认不出「日期 + 金额」，再退回逐行自由文本解析（日期 + 金额 + 摘要）。
enum BillTextParser {

    // MARK: - 解码

    static func decode(_ data: Data) -> String? {
        guard !data.isEmpty else { return nil }

        if data.count >= 2 {
            let head = [UInt8](data.prefix(2))
            if head == [0xFF, 0xFE] {
                return String(data: data.dropFirst(2), encoding: .utf16LittleEndian)
            }
            if head == [0xFE, 0xFF] {
                return String(data: data.dropFirst(2), encoding: .utf16BigEndian)
            }
        }

        var body = data
        if body.starts(with: [0xEF, 0xBB, 0xBF]) {
            body = Data(body.dropFirst(3))
        }
        if let text = String(data: body, encoding: .utf8) {
            return text
        }

        let gbEncoding = CFStringConvertIANACharSetNameToEncoding("GB18030" as CFString)
        if gbEncoding != kCFStringEncodingInvalidId {
            let nsEncoding = CFStringConvertEncodingToNSStringEncoding(gbEncoding)
            if nsEncoding != kCFStringEncodingInvalidId,
               let ns = NSString(data: data, encoding: nsEncoding) {
                let text = ns as String
                if !text.contains("\u{FFFD}") { return text }
            }
        }

        return String(data: data, encoding: .isoLatin1)
    }

    // MARK: - 入口

    static func parse(_ raw: String) -> BillTable? {
        let text = normalize(raw)
        let lines = text
            .components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        guard !lines.isEmpty else { return nil }

        if let table = parseTable(lines) { return table }
        return parseFreeform(lines)
    }

    static func normalize(_ raw: String) -> String {
        var text = raw.replacingOccurrences(of: "\u{FEFF}", with: "")
        text = text.replacingOccurrences(of: "\r\n", with: "\n")
        text = text.replacingOccurrences(of: "\r", with: "\n")
        // 从网页/内嵌浏览器复制时，换行可能是 Unicode 的行分隔符，普通 \n 切不开
        for separator in ["\u{2028}", "\u{2029}", "\u{0085}", "\u{000B}"] {
            text = text.replacingOccurrences(of: separator, with: "\n")
        }
        let map: [Character: Character] = [
            "，": ",", "；": ";", "｜": "|", "\u{3000}": " ", "\u{00A0}": " "
        ]
        return String(text.map { map[$0] ?? $0 })
    }

    // MARK: - 表格模式

    private static func parseTable(_ lines: [String]) -> BillTable? {
        let candidates: [(Character, String)] = [
            ("\t", "制表符"), (",", "逗号"), (";", "分号"), ("|", "竖线")
        ]

        var bestDelimiter: Character?
        var bestName = ""
        var bestScore = 0
        var bestWidth = 0

        let sample = Array(lines.prefix(40))
        for (delimiter, name) in candidates {
            let widths = sample.map { csvRow($0, delimiter: delimiter).count }
            let multiColumnLines = widths.filter { $0 >= 2 }.count
            guard multiColumnLines > 0 else { continue }
            // 多列行要占多数，否则说明这个字符只是正文里的标点
            guard multiColumnLines * 2 >= sample.count else { continue }

            let sorted = widths.sorted()
            let median = sorted[sorted.count / 2]
            if multiColumnLines > bestScore || (multiColumnLines == bestScore && median > bestWidth) {
                bestScore = multiColumnLines
                bestWidth = median
                bestDelimiter = delimiter
                bestName = name
            }
        }

        guard let delimiter = bestDelimiter else { return nil }

        let rawRows = lines.map { csvRow($0, delimiter: delimiter) }
        let located = locateHeader(rawRows)

        let summary = "\(bestName)分隔 · 共 \(rawRows.count) 行"
        if located.rows.isEmpty {
            return BillTable(mode: .table, header: located.header, rows: [], summary: summary)
        }
        return BillTable(mode: .table, header: located.header, rows: located.rows, summary: summary)
    }

    static func csvRow(_ line: String, delimiter: Character) -> [String] {
        var fields: [String] = []
        var current = ""
        var inQuotes = false
        let chars = Array(line)
        var index = 0

        while index < chars.count {
            let char = chars[index]
            if char == "\"" {
                if inQuotes, index + 1 < chars.count, chars[index + 1] == "\"" {
                    current.append("\"")
                    index += 2
                    continue
                }
                inQuotes.toggle()
            } else if char == delimiter && !inQuotes {
                fields.append(current.trimmingCharacters(in: .whitespaces))
                current = ""
            } else {
                current.append(char)
            }
            index += 1
        }
        fields.append(current.trimmingCharacters(in: .whitespaces))
        return fields
    }

    private static func locateHeader(_ rows: [[String]]) -> (header: [String], rows: [[String]]) {
        let keywords = ["交易时间", "时间", "日期", "金额", "收/支", "收支", "分类", "类别",
                        "交易对方", "商品", "备注", "账户", "商户", "支付方式", "交易单号",
                        "名称", "说明", "摘要", "对方"]

        var bestIndex = -1
        var bestScore = 0

        for (index, row) in rows.prefix(40).enumerated() {
            let nonEmpty = row.filter { !$0.isEmpty }
            guard nonEmpty.count >= 3 else { continue }

            var score = 0
            for cell in row {
                let text = cell.trimmingCharacters(in: .whitespaces)
                guard !text.isEmpty, text.count <= 12 else { continue }
                if keywords.contains(where: { text.contains($0) }) { score += 1 }
            }
            if score > bestScore {
                bestScore = score
                bestIndex = index
            }
        }

        if bestScore >= 2, bestIndex >= 0 {
            let header = rows[bestIndex]
            let dataRows = bestIndex + 1 < rows.count ? Array(rows[(bestIndex + 1)...]) : []
            return (header, dataRows)
        }

        // 找不到表头：用「第 N 列」占位，并且把第一行也当数据，绝不丢数据
        let width = max(rows.map { $0.count }.max() ?? 1, 1)
        let header = (1...width).map { "第 \($0) 列" }
        return (header, rows)
    }

    // MARK: - 自由文本模式

    /// 自由文本（截图 OCR / 复制的账单列表）统一的列结构。
    /// 「商户」「账户」必须保留：少了这两列，导入后只剩一个分类，商户名和付款方式都会丢。
    static let freeformHeader = ["日期", "收支", "金额", "分类", "商户", "账户"]

    static func parseFreeform(_ lines: [String]) -> BillTable? {
        var rows: [[String]] = []
        var pendingTitle = ""
        var pendingDate: String?
        var pendingAmount: Double?
        var pendingIncome: Bool?
        var pendingAccount: String?
        /// 微信账单列表里「今天 / 昨天」是分组标题，不是每一笔都写日期
        var contextDate: String?
        var pendingAge = 0
        /// 整张截图里出现过的付款方式
        var seenAccounts = Set<String>()
        /// 详情页「支付方式」那一行读到的付款方式，最后补到没写账户的记录上
        let pagePaymentLabel = PaymentMethodParser.parseEvidence(in: lines.joined(separator: "\n"))?.title()
        var pendingPaymentValue = false

        func clearPending() {
            pendingDate = nil
            pendingAmount = nil
            pendingIncome = nil
            pendingAccount = nil
            pendingTitle = ""
            pendingAge = 0
        }

        func appendRow(line: String, dateText: String, amount: Double, income: Bool, merchant: String, account: String) {
            let name = merchant.isEmpty ? pendingTitle : merchant
            let category = Self.guessCategory(merchant: name, fallbackText: line)
            let accountName = account.isEmpty ? (pendingAccount ?? "") : account
            rows.append([
                dateText,
                income ? "收入" : "支出",
                String(format: "%.2f", amount),
                category,
                name,
                accountName
            ])
        }

        for rawLine in lines {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty { continue }
            if Self.isNoiseLine(line) { continue }
            if line.contains("不计收支") || line.contains("中性交易") { continue }
            if line.contains("交易时间") && line.contains("金额") { continue }
            if line.contains("起始时间") || line.contains("导出时间") || line.contains("账单明细") { continue }

            // 「支付方式 / 付款方式」标题行：值可能在下一行，绝不能当成商户名捡走
            if PaymentMethodParser.isFieldLabel(line) {
                pendingPaymentValue = true
                continue
            }
            if let inlineValue = PaymentMethodParser.valueFrom_labeledLine(line),
               let parsed = PaymentMethodParser.parseField(inlineValue) {
                seenAccounts.insert(parsed.title())
                pendingPaymentValue = false
                continue
            }
            if pendingPaymentValue {
                pendingPaymentValue = false
                if let parsed = PaymentMethodParser.parseField(line) {
                    seenAccounts.insert(parsed.title())
                    continue
                }
            }

            // 详情页里「当前状态」「转账时间」「转账单号」这类只有标题的行，
            // 既不是商户名也不是金额，跳过；值在下一行，会被正常解析。
            if Self.isBareDetailLabel(line) { continue }

            // 分组标题（今天 / 昨天 / 前天）：给后面不带日期的记录兜底
            if let groupDate = Self.groupHeaderDate(line) {
                contextDate = groupDate
                continue
            }

            let accountInLine = Self.detectFundAccountName(in: line)
            if !accountInLine.isEmpty { seenAccounts.insert(accountInLine) }

            // 「招商银行信用卡(1234)」这种只有卡名的行，不能让它括号里的 1234 变成金额
            if Self.isPaymentOnlyLine(line) { continue }

            let date = Self.extractDate(line)
            var rest = line
            if let date {
                rest = Self.replaceRange(date.range, in: line, with: " ")
            }
            if let time = Self.firstMatch("(\\d{1,2}):(\\d{2})(?::(\\d{2}))?", in: rest) {
                rest = Self.replaceRange(time.range, in: rest, with: " ")
            }

            let amount = Self.extractAmount(rest)
            let merchantInLine = Self.merchantName(from: rest, removing: amount?.range)

            // 1. 这一行有日期
            if let date {
                if let amount, amount.value > 0 {
                    appendRow(
                        line: line,
                        dateText: date.text,
                        amount: amount.value,
                        income: Self.detectIncome(line: line, amount: amount.value, signed: amount.signed),
                        merchant: merchantInLine,
                        account: accountInLine
                    )
                    clearPending()
                } else if let value = pendingAmount {
                    // 截图里金额常被识别在日期上一行
                    appendRow(
                        line: line,
                        dateText: date.text,
                        amount: value,
                        income: pendingIncome ?? Self.detectIncome(line: line, amount: value, signed: false),
                        merchant: merchantInLine,
                        account: accountInLine
                    )
                    clearPending()
                } else {
                    pendingDate = date.text
                    pendingAge = 0
                    if !merchantInLine.isEmpty, merchantInLine.count <= 18 {
                        pendingTitle = merchantInLine
                    }
                }
                continue
            }

            // 2. 没日期但有金额：先配上一行的日期，再配「今天 / 昨天」分组
            if let amount, amount.value > 0 {
                if let dateText = pendingDate ?? contextDate {
                    appendRow(
                        line: line,
                        dateText: dateText,
                        amount: amount.value,
                        income: Self.detectIncome(line: line, amount: amount.value, signed: amount.signed),
                        merchant: merchantInLine,
                        account: accountInLine
                    )
                    clearPending()
                } else {
                    pendingAmount = amount.value
                    pendingIncome = Self.detectIncome(line: line, amount: amount.value, signed: amount.signed)
                    if !merchantInLine.isEmpty { pendingTitle = merchantInLine }
                    if !accountInLine.isEmpty { pendingAccount = accountInLine }
                    pendingAge = 0
                }
                continue
            }

            // 3. 纯文字：可能是商户名，也可能是「零钱 / 花呗」这类付款方式，留给下一行用
            if !merchantInLine.isEmpty, merchantInLine.count <= 18 {
                pendingTitle = merchantInLine
            }
            if !accountInLine.isEmpty, !pendingTitle.isEmpty {
                pendingAccount = accountInLine
            }

            // 隔了两行还没等到另一半，就不再拿它去配对，避免错行
            if pendingDate != nil || pendingAmount != nil {
                pendingAge += 1
                if pendingAge > 2 {
                    pendingDate = nil
                    pendingAmount = nil
                    pendingIncome = nil
                    pendingAccount = nil
                    pendingAge = 0
                }
            }
        }

        guard !rows.isEmpty else { return nil }

        // 详情页读到的付款方式优先；否则整张账单只有一种时也补齐。
        // 一笔都没读到就留空，绝不去猜。
        let fillLabel = pagePaymentLabel ?? (seenAccounts.count == 1 ? seenAccounts.first : nil)
        if let fillLabel, !fillLabel.isEmpty {
            rows = rows.map { row in
                var fixed = row
                if fixed.count >= 6, fixed[5].isEmpty { fixed[5] = fillLabel }
                return fixed
            }
        }

        return BillTable(
            mode: .freeform,
            header: freeformHeader,
            rows: rows,
            summary: "自由文本 · 共 \(rows.count) 条"
        )
    }

    /// 微信 / 支付宝「单笔详情页」里只有标题、值在下一行的字段
    private static let bareDetailLabels: Set<String> = [
        "当前状态", "交易状态", "转账时间", "交易时间", "创建时间", "付款时间", "支付时间",
        "完成时间", "到账时间", "转账单号", "交易单号", "商户订单号", "订单号", "账单详情",
        "交易详情", "收款方", "付款方", "商品", "商品说明", "转账说明"
    ]

    /// 整行只写了一个付款方式（带尾号的卡），没有真实金额
    private static func isPaymentOnlyLine(_ line: String) -> Bool {
        guard let method = PaymentMethodParser.parseField(line), method.last4 != nil else { return false }
        let withoutCard = line.replacingOccurrences(of: "\\d{4}", with: "", options: .regularExpression)
        return extractAmount(withoutCard) == nil
    }

    private static func isBareDetailLabel(_ line: String) -> Bool {
        let trimmed = line
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "：", with: "")
            .replacingOccurrences(of: ":", with: "")
        return bareDetailLabels.contains(trimmed)
    }

    /// 汇总行（本月支出、共 5 笔）不能当成一笔账
    private static func isNoiseLine(_ line: String) -> Bool {
        let summaryWords = ["合计", "总计", "汇总", "本月支出", "本月收入", "本月结余",
                            "上月支出", "上月收入", "本年支出", "本年收入",
                            "笔记录", "笔账单", "统计时间", "导出时间", "收入：", "支出："]
        if summaryWords.contains(where: { line.contains($0) }) { return true }
        if line.hasPrefix("共") && line.contains("笔") { return true }
        return false
    }

    private static func groupHeaderDate(_ line: String) -> String? {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count <= 8 else { return nil }
        if trimmed.contains("今天") { return dayString(offset: 0) }
        if trimmed.contains("昨天") { return dayString(offset: -1) }
        if trimmed.contains("前天") { return dayString(offset: -2) }
        return nil
    }

    private static func dayString(offset: Int) -> String {
        let date = Calendar.current.date(byAdding: .day, value: offset, to: Date()) ?? Date()
        return dayStampFormatter.string(from: date)
    }

    private static let dayStampFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    // MARK: - 商户 / 付款方式

    /// 付款方式关键词。顺序有讲究：先信用卡再银行卡，先花呗再支付宝，避免被宽泛词抢走。
    static let fundAccountKeywords: [(name: String, words: [String])] = [
        ("微信", ["零钱通", "零钱", "微信支付", "微信"]),
        ("花呗", ["花呗"]),
        ("信用卡", ["信用卡", "贷记卡"]),
        ("支付宝", ["余额宝", "支付宝"]),
        ("储蓄卡", ["储蓄卡", "借记卡", "银行卡"]),
        ("现金", ["现金"])
    ]

    /// 明确的付款方式词。只认这些，避免「招行银行」这类商户名被误当成付款方式。
    private static let strongFundWords = [
        "零钱通", "零钱", "花呗", "信用卡", "贷记卡", "储蓄卡", "借记卡",
        "余额宝", "微信支付", "支付宝", "云闪付", "现金"
    ]

    /// 从一行文字里判断这笔是用什么付的，返回可直接显示的写法（如「微信·招行信用卡(1234)」）
    static func detectFundAccountName(in text: String) -> String {
        guard strongFundWords.contains(where: { text.contains($0) }) else { return "" }
        guard let method = PaymentMethodParser.parseField(text) else { return "" }
        // 「信用卡」「储蓄卡」必须带尾号才算在说付款方式，
        // 否则「信用卡还款」这种商户名 / 交易说明会被误当成付款方式。
        switch method.tool {
        case .credit, .debit:
            guard method.last4 != nil else { return "" }
        case .balance, .huabei, .cash:
            break
        }
        return method.title()
    }

    private static let merchantNoise: [String] = {
        var list = [
            "支出", "收入", "付款", "收款", "消费", "转账", "还款", "缴费", "退款",
            "交易成功", "支付成功", "交易关闭", "等待付款", "已存入零钱", "已存入", "已收钱",
            "对方已收钱", "退款成功", "支付失败", "交易失败", "已完成", "进行中",
            "人民币", "账单", "明细"
        ]
        for item in fundAccountKeywords {
            list.append(contentsOf: item.words)
        }
        return list
    }()

    /// 从一行文字里挑出商户名（去掉金额、时间、状态、付款方式后剩下的最长片段）
    private static func merchantName(from text: String, removing range: NSRange?) -> String {
        var working = text
        if let range { working = replaceRange(range, in: working, with: " ") }
        working = removeMatches("\\d{1,2}:\\d{2}(:\\d{2})?", in: working)
        working = removeMatches("\\d{4}\\s*[-/.年]\\s*\\d{1,2}\\s*[-/.月]\\s*\\d{1,2}\\s*日?", in: working)
        working = removeMatches("\\d+(\\.\\d+)?", in: working)

        for word in merchantNoise {
            working = working.replacingOccurrences(of: word, with: " ")
        }

        let separators = CharacterSet(charactersIn: "-—|/\\,;:：、。·*#（）()[]【】\"'~!?！？+＋")
        let pieces = working
            .components(separatedBy: separators)
            .flatMap { $0.components(separatedBy: .whitespaces) }
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { piece in
                guard !piece.isEmpty, piece.count <= 30 else { return false }
                return piece.rangeOfCharacter(from: CharacterSet.letters) != nil
            }

        // 支付宝/微信截图里「餐饮美食」「日用百货」这类分类词常和商户挤在同一行，
        // 别把它当商户名，优先挑真正的名字。
        let names = pieces.filter { !categoryAliases.contains($0) }
        return (names.max(by: { $0.count < $1.count }) ?? pieces.max(by: { $0.count < $1.count })) ?? ""
    }

    /// 只包含分类词、不含商户信息的片段
    private static let categoryAliases: Set<String> = [
        "餐饮", "餐饮美食", "美食", "交通", "交通出行", "购物", "日用百货",
        "居住", "生活缴费", "医疗", "健康", "教育", "娱乐", "人情", "转账"
    ]

    // MARK: - 分类推断

    /// 商户名 → 内置分类名。命中就能自动对上「餐饮/交通/购物…」，不会让用户去建一堆新分类。
    private static let categoryHints: [(name: String, words: [String])] = [
        ("餐饮", ["美团", "饿了么", "肯德基", "麦当劳", "必胜客", "星巴克", "瑞幸", "喜茶", "蜜雪",
                 "海底捞", "沙县", "拉面", "餐", "饭", "面馆", "火锅", "烧烤", "咖啡", "奶茶",
                 "茶饮", "小吃", "食堂", "外卖", "便当"]),
        ("交通", ["滴滴", "高德打车", "曹操", "地铁", "公交", "单车", "哈啰", "青桔", "加油",
                 "石化", "石油", "停车", "高速", "ETC", "铁路", "12306", "航空", "机票",
                 "出租车", "打车"]),
        ("居住", ["房租", "租金", "物业", "水费", "电费", "燃气", "煤气", "宽带", "电信",
                 "移动", "联通", "供暖"]),
        ("医疗", ["医院", "诊所", "药房", "药店", "体检", "挂号", "口腔", "牙科"]),
        ("教育", ["学费", "课程", "培训", "书店", "当当", "学校", "教育"]),
        ("娱乐", ["电影", "影院", "万达", "游戏", "Steam", "KTV", "腾讯视频", "爱奇艺",
                 "优酷", "哔哩", "会员", "演出", "门票"]),
        ("购物", ["淘宝", "天猫", "京东", "拼多多", "唯品会", "苏宁", "超市", "商场",
                 "百货", "优衣库", "耐克", "阿迪", "旗舰店", "购物"]),
        ("人情", ["红包", "礼金", "份子"])
    ]

    private static func guessCategory(merchant: String, fallbackText: String) -> String {
        let haystack = merchant + " " + fallbackText
        for hint in categoryHints where hint.words.contains(where: { haystack.contains($0) }) {
            return hint.name
        }
        return "其他"
    }

    // MARK: - 正则工具

    private static func regex(_ pattern: String) -> NSRegularExpression? {
        try? NSRegularExpression(pattern: pattern, options: [])
    }

    private static func firstMatch(_ pattern: String, in text: String) -> NSTextCheckingResult? {
        guard let re = regex(pattern) else { return nil }
        return re.firstMatch(in: text, options: [], range: NSRange(location: 0, length: (text as NSString).length))
    }

    private static func allMatches(_ pattern: String, in text: String) -> [NSTextCheckingResult] {
        guard let re = regex(pattern) else { return [] }
        return re.matches(in: text, options: [], range: NSRange(location: 0, length: (text as NSString).length))
    }

    private static func group(_ result: NSTextCheckingResult, _ index: Int, in text: String) -> String? {
        guard index < result.numberOfRanges else { return nil }
        let range = result.range(at: index)
        guard range.location != NSNotFound else { return nil }
        return (text as NSString).substring(with: range)
    }

    private static func replaceRange(_ range: NSRange, in text: String, with replacement: String) -> String {
        let ns = NSMutableString(string: text)
        guard range.location != NSNotFound, NSMaxRange(range) <= ns.length else { return text }
        ns.replaceCharacters(in: range, with: replacement)
        return ns as String
    }

    // MARK: - 日期

    private struct ExtractedDate {
        var text: String
        var range: NSRange
    }

    private static func extractDate(_ line: String) -> ExtractedDate? {
        let year = Calendar.current.component(.year, from: Date())

        // 2026-11-01 / 2026/11/01 / 2026年11月1日
        if let match = firstMatch("(\\d{4})\\s*[-/.年]\\s*(\\d{1,2})\\s*[-/.月]\\s*(\\d{1,2})\\s*日?", in: line),
           let y = group(match, 1, in: line), let m = group(match, 2, in: line), let d = group(match, 3, in: line),
           let yi = Int(y), let mi = Int(m), let di = Int(d),
           (2000...2100).contains(yi), (1...12).contains(mi), (1...31).contains(di) {
            return ExtractedDate(text: composed(yi, mi, di, from: match, in: line), range: match.range)
        }

        // 11月1日（没有年份，按今年）
        if let match = firstMatch("(\\d{1,2})\\s*月\\s*(\\d{1,2})\\s*日", in: line),
           let m = group(match, 1, in: line), let d = group(match, 2, in: line),
           let mi = Int(m), let di = Int(d), (1...12).contains(mi), (1...31).contains(di) {
            return ExtractedDate(text: composed(year, mi, di, from: match, in: line), range: match.range)
        }

        // 11/01（没有年份，按今年）
        if let match = firstMatch("(?<![\\d/])(\\d{1,2})/(\\d{1,2})(?![\\d/])", in: line),
           let m = group(match, 1, in: line), let d = group(match, 2, in: line),
           let mi = Int(m), let di = Int(d), (1...12).contains(mi), (1...31).contains(di) {
            return ExtractedDate(text: composed(year, mi, di, from: match, in: line), range: match.range)
        }

        // 今天 / 昨天 / 前天（微信账单列表常见，只有相对日期）
        for (word, offset) in [("今天", 0), ("昨天", -1), ("前天", -2)] {
            if let range = line.range(of: word) {
                let nsRange = NSRange(range, in: line)
                let tail = (line as NSString).substring(from: NSMaxRange(nsRange))
                var text = dayString(offset: offset)
                if let time = firstMatch("^\\s*(\\d{1,2}):(\\d{2})(?::(\\d{2}))?", in: tail),
                   let h = group(time, 1, in: tail), let mi = group(time, 2, in: tail) {
                    let sec = group(time, 3, in: tail) ?? "00"
                    if let hour = Int(h), (0...23).contains(hour) {
                        text += String(format: " %02d:%02d:%02d", hour, Int(mi) ?? 0, Int(sec) ?? 0)
                    }
                }
                return ExtractedDate(text: text, range: nsRange)
            }
        }

        return nil
    }

    private static func composed(_ year: Int, _ month: Int, _ day: Int, from match: NSTextCheckingResult, in line: String) -> String {
        let datePart = String(format: "%04d-%02d-%02d", year, month, day)
        let tailStart = NSMaxRange(match.range)
        let ns = line as NSString
        guard tailStart < ns.length else { return datePart }

        let tail = ns.substring(from: tailStart)
        if let time = firstMatch("^\\s*(\\d{1,2}):(\\d{2})(?::(\\d{2}))?", in: tail),
           let h = group(time, 1, in: tail), let mi = group(time, 2, in: tail) {
            let sec = group(time, 3, in: tail) ?? "00"
            let hour = Int(h) ?? 0
            if (0...23).contains(hour) {
                return String(format: "%@ %02d:%02d:%02d", datePart, hour, Int(mi) ?? 0, Int(sec) ?? 0)
            }
        }
        return datePart
    }

    // MARK: - 金额

    private struct ExtractedAmount {
        var value: Double
        var signed: Bool
        var range: NSRange
    }

    private static func extractAmount(_ text: String) -> ExtractedAmount? {
        let patterns = [
            "[¥￥]\\s*-?\\d{1,3}(?:,\\d{3})*(?:\\.\\d{1,2})?",
            "-?\\d{1,3}(?:,\\d{3})*(?:\\.\\d{1,2})?\\s*元",
            "-?\\d+\\.\\d{1,2}",
            "(?<![\\d.])-?\\d{1,7}(?![\\d.])"
        ]

        for (index, pattern) in patterns.enumerated() {
            let matches = allMatches(pattern, in: text)
            guard !matches.isEmpty else { continue }

            // 带货币符号时取第一个，其余情况金额通常在行尾，取最后一个
            let ordered: [NSTextCheckingResult] = index == 0 ? matches : Array(matches.reversed())
            for match in ordered {
                let raw = (text as NSString).substring(with: match.range)
                let negative = raw.contains("-") || raw.contains("−")
                var cleaned = raw
                    .replacingOccurrences(of: "¥", with: "")
                    .replacingOccurrences(of: "￥", with: "")
                    .replacingOccurrences(of: "元", with: "")
                    .replacingOccurrences(of: ",", with: "")
                    .replacingOccurrences(of: " ", with: "")
                    .replacingOccurrences(of: "−", with: "-")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if cleaned.hasPrefix("-") { cleaned.removeFirst() }
                guard let value = Double(cleaned), value.isFinite, value > 0 else { continue }
                return ExtractedAmount(value: value, signed: negative, range: match.range)
            }
        }
        return nil
    }

    // MARK: - 收支方向

    private static func detectIncome(line: String, amount: Double, signed: Bool) -> Bool {
        let incomeWords = ["收入", "入账", "收款", "退款", "退货", "红包", "利息", "收益", "转入"]
        let expenseWords = ["支出", "付款", "消费", "转出", "缴费", "还款", "购买", "扣款"]

        // 微信/支付宝列表里收入写作「+200.00」
        if line.range(of: "[+＋]\\s*[¥￥]?\\s*\\d", options: .regularExpression) != nil {
            return true
        }

        let hasIncome = incomeWords.contains { line.contains($0) }
        let hasExpense = expenseWords.contains { line.contains($0) }

        if hasIncome && !hasExpense { return true }
        if hasExpense && !hasIncome { return false }
        return false
    }

    // MARK: - 通用工具

    private static func removeMatches(_ pattern: String, in text: String) -> String {
        guard let re = regex(pattern) else { return text }
        return re.stringByReplacingMatches(
            in: text,
            options: [],
            range: NSRange(location: 0, length: (text as NSString).length),
            withTemplate: " "
        )
    }
}

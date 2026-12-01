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

    static func parseFreeform(_ lines: [String]) -> BillTable? {
        var rows: [[String]] = []
        var pendingTitle = ""
        var pendingDate: String?
        var pendingAmount: Double?
        var pendingIncome: Bool?
        var pendingAge = 0

        func clearPending() {
            pendingDate = nil
            pendingAmount = nil
            pendingIncome = nil
            pendingTitle = ""
            pendingAge = 0
        }

        for line in lines {
            if line.contains("不计收支") || line.contains("中性交易") { continue }
            if line.contains("交易时间") && line.contains("金额") { continue }
            if line.contains("起始时间") || line.contains("导出时间") || line.contains("账单明细") { continue }

            let date = extractDate(line)
            var rest = line
            if let date {
                rest = replaceRange(date.range, in: line, with: " ")
                if let time = firstMatch("(\\d{1,2}):(\\d{2})(?::(\\d{2}))?", in: rest) {
                    rest = replaceRange(time.range, in: rest, with: " ")
                }
            }
            let amount = extractAmount(rest)

            // 1. 有日期
            if let date {
                if let amount, amount.value > 0 {
                    rows.append([
                        date.text,
                        detectIncome(line: line, amount: amount.value, signed: amount.signed) ? "收入" : "支出",
                        String(format: "%.2f", amount.value),
                        categoryText(in: rest, removing: amount.range, fallback: pendingTitle)
                    ])
                    clearPending()
                } else if let value = pendingAmount {
                    // 截图里金额常被识别在日期上一行
                    rows.append([
                        date.text,
                        (pendingIncome ?? detectIncome(line: line, amount: value, signed: false)) ? "收入" : "支出",
                        String(format: "%.2f", value),
                        categoryText(in: rest, removing: nil, fallback: pendingTitle)
                    ])
                    clearPending()
                } else {
                    pendingDate = date.text
                    pendingAge = 0
                    let leftover = rest.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !leftover.isEmpty, leftover.count <= 12 {
                        pendingTitle = leftover
                    }
                }
                continue
            }

            // 2. 没日期但有金额
            if let amount, amount.value > 0 {
                if let dateText = pendingDate {
                    rows.append([
                        dateText,
                        detectIncome(line: line, amount: amount.value, signed: amount.signed) ? "收入" : "支出",
                        String(format: "%.2f", amount.value),
                        categoryText(in: rest, removing: amount.range, fallback: pendingTitle)
                    ])
                    clearPending()
                } else {
                    pendingAmount = amount.value
                    pendingIncome = detectIncome(line: line, amount: amount.value, signed: amount.signed)
                    pendingAge = 0
                }
                continue
            }

            // 3. 纯文字：大概率是商户名，留给下一行用
            let plain = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if !plain.isEmpty, plain.count <= 18,
               !plain.contains("账单"), !plain.contains("统计"),
               !plain.contains("共"), !plain.contains("笔") {
                pendingTitle = plain
            }

            // 隔了两行还没等到另一半，就不再拿它去配对，避免错行
            if pendingDate != nil || pendingAmount != nil {
                pendingAge += 1
                if pendingAge > 2 {
                    pendingDate = nil
                    pendingAmount = nil
                    pendingIncome = nil
                    pendingAge = 0
                }
            }
        }

        guard !rows.isEmpty else { return nil }
        return BillTable(
            mode: .freeform,
            header: ["日期", "收支", "金额", "分类"],
            rows: rows,
            summary: "自由文本 · 共 \(rows.count) 条"
        )
    }

    private static func categoryText(in text: String, removing range: NSRange?, fallback: String) -> String {
        let target = range ?? NSRange(location: NSNotFound, length: 0)
        var result = extractCategory(text, removing: target)
        if result == "其他", !fallback.isEmpty {
            result = fallback
        }
        return result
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
            "-?\\d{1,7}"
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

    // MARK: - 摘要/商户

    private static func extractCategory(_ text: String, removing amountRange: NSRange) -> String {
        var working = replaceRange(amountRange, in: text, with: " ")
        let noise = ["支出", "收入", "付款", "收款", "消费", "交易成功", "支付成功", "已存入零钱",
                     "不计收支", "元", "人民币", "余额", "零钱", "花呗", "银行卡"]
        for word in noise {
            working = working.replacingOccurrences(of: word, with: " ")
        }
        let separators = CharacterSet(charactersIn: "-—|/\\,;:：、。·*#（）()[]【】\"'")
        working = working.components(separatedBy: separators).joined(separator: " ")
        working = working
            .components(separatedBy: .whitespaces)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        if working.isEmpty { return "其他" }
        if working.count > 16 { return String(working.prefix(16)) }
        return working
    }
}

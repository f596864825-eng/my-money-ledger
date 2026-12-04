import Foundation

/// 从「余额页截图」里认出来的一条结果。
///
/// 只描述「识别到了什么」，不碰余额本身 —— 应用由 `MoneyAccountStore` 负责，
/// 这样解析逻辑可以脱离 CoreData 和界面做纯函数测试。
struct BalanceSnapshotSuggestion: Equatable {
    enum Target: Equatable {
        /// 现金 / 微信 / 支付宝
        case asset(MoneyAccountKind)
        /// 某一张卡
        case card(UUID)
    }

    var target: Target
    var label: String
    /// 资产账户或储蓄卡的余额
    var balance: Double?
    /// 信用卡本期应还 / 待还
    var owed: Double?
    /// 信用卡总额度。截图只给「可用额度」时，用 可用 + 已用 反推
    var creditLimit: Double?
    /// 账单日（每月几号出账）
    var billDay: Int?
    /// 还款日（每月几号要还）
    var dueDay: Int?
    /// 0~100，只用来排序和决定要不要提示，不用来做精确判断
    var confidence: Int

    init(
        target: Target,
        label: String,
        balance: Double? = nil,
        owed: Double? = nil,
        creditLimit: Double? = nil,
        billDay: Int? = nil,
        dueDay: Int? = nil,
        confidence: Int = 70
    ) {
        self.target = target
        self.label = label
        self.balance = balance
        self.owed = owed
        self.creditLimit = creditLimit
        self.billDay = billDay
        self.dueDay = dueDay
        self.confidence = confidence
    }

    var hasAnyValue: Bool {
        balance != nil || owed != nil || billDay != nil || dueDay != nil
    }
}

/// 余额截图的文字解析。
///
/// 设计原则：
/// 1. **宁可认不出，也不要认错**。认不出最多是用户手填一次，
///    认错会把一个错误的数字写成基准，之后所有余额都跟着错。
/// 2. 先判页面类型再取数。账单详情页也有「¥」和「余额」字样，
///    但那是交易截图，不能拿来当余额。
enum BalanceSnapshotParser {

    // MARK: - 入口

    static func parse(lines rawLines: [String], cards: [CreditCard]) -> [BalanceSnapshotSuggestion] {
        let lines = rawLines.map(normalize).filter { !$0.isEmpty }
        guard lines.count >= 2 else { return [] }
        guard !looksLikeBillPage(lines) else { return [] }

        let text = lines.joined(separator: "\n")

        // 借呗页也有「额度 / 待还」，先单独认，免得被信用卡分支吃掉
        if let jiebei = jiebeiSuggestion(lines: lines, text: text, cards: cards) {
            return [jiebei]
        }
        if looksLikeCreditBill(text) {
            return creditSuggestions(lines: lines, text: text, cards: cards)
        }
        if let suggestion = wechatSuggestion(lines: lines, text: text) {
            return [suggestion]
        }
        if let suggestion = alipaySuggestion(lines: lines, text: text) {
            return [suggestion]
        }
        return debitSuggestions(lines: lines, text: text, cards: cards)
    }

    // MARK: - 页面类型判断

    /// 交易 / 账单详情页的特征。这类截图归交易解析器管，这里一律不碰。
    private static func looksLikeBillPage(_ lines: [String]) -> Bool {
        let markers = ["交易单号", "商户单号", "订单号", "支付时间", "付款方式", "收款方", "转账单号"]
        return markers.contains { marker in lines.contains { $0.contains(marker) } }
    }

    private static func looksLikeCreditBill(_ text: String) -> Bool {
        let markers = ["本期应还", "应还金额", "最低还款", "可用额度", "信用额度", "账单日", "到期还款日"]
        return markers.contains { text.contains($0) }
    }

    // MARK: - 微信 / 支付宝

    private static func wechatSuggestion(lines: [String], text: String) -> BalanceSnapshotSuggestion? {
        guard text.contains("零钱") || text.contains("微信支付") else { return nil }
        // 「零钱通」是理财账户，和零钱余额不是一回事，别混
        guard let amount = labelledAmount(
            labels: ["零钱余额", "零钱"],
            excluding: ["零钱通"],
            lines: lines
        ) else { return nil }

        return BalanceSnapshotSuggestion(
            target: .asset(.wechat),
            label: "微信零钱",
            balance: amount,
            confidence: 85
        )
    }

    private static func alipaySuggestion(lines: [String], text: String) -> BalanceSnapshotSuggestion? {
        // 支付宝的余额页往往只印「余额 / 1,234.56」，不写"支付宝"三个字。
        // 所以：明确提到支付宝/余额宝，或者只有「余额」而没有卡号线索时，都算支付宝。
        let explicit = text.contains("支付宝") || text.contains("余额宝")
        // 微信页面上也可能出现「余额」（银行卡、支付分页面）。
        // 有零钱/微信字样时绝不能往支付宝身上认 —— 认错账户比认不出严重得多。
        let looksLikeWechat = text.contains("零钱") || text.contains("微信")
        let bareBalance = text.contains("余额")
            && !looksLikeWechat
            && !text.contains("尾号")
            && !text.contains("储蓄卡")
            && !text.contains("借记卡")
            && !text.contains("信用卡")
        guard explicit || bareBalance else { return nil }

        guard let amount = labelledAmount(
            labels: ["账户余额", "余额"],
            excluding: ["余额宝", "可用额度"],
            lines: lines
        ) else { return nil }

        return BalanceSnapshotSuggestion(
            target: .asset(.alipay),
            label: "支付宝余额",
            balance: amount,
            confidence: explicit ? 85 : 70
        )
    }

    // MARK: - 借呗

    /// 借呗是支付宝里的现金借贷，页面长得像信用卡账单，但没有卡号。
    /// 账户没建过就不认 —— 认出来也没地方写，反而让人以为已经加上了。
    private static func jiebeiSuggestion(
        lines: [String],
        text: String,
        cards: [CreditCard]
    ) -> BalanceSnapshotSuggestion? {
        guard text.contains("借呗") else { return nil }
        guard let card = cards.first(where: { $0.kind == .jiebei }) else { return nil }

        var suggestion = BalanceSnapshotSuggestion(
            target: .card(card.id),
            label: card.name,
            confidence: 80
        )
        // 「待还」「剩余待还」是还没有还的钱；「总欠款」是备用写法
        suggestion.owed = labelledAmount(
            labels: ["待还金额", "剩余待还", "待还", "总欠款", "应还金额", "应还"],
            lines: lines
        )
        // 可借额度 = 还能借多少，不是欠了多少，别和 owed 混
        let available = labelledAmount(labels: ["可借额度", "剩余额度"], lines: lines)
        let totalLimit = labelledAmount(labels: ["总额度", "借款额度"], lines: lines)
        if let totalLimit {
            suggestion.creditLimit = totalLimit
        } else if let available {
            // 只给「当前可借额度」时，加上已借的才是总额度，
            // 否则首页的「可用额度」会比真实值少一截（少了已经借走的那部分）
            suggestion.creditLimit = available + (suggestion.owed ?? 0)
        }
        suggestion.dueDay = labelledDay(labels: ["还款日", "到期还款日"], lines: lines)

        return suggestion.hasAnyValue ? suggestion : nil
    }

    // MARK: - 信用卡

    private static func creditSuggestions(
        lines: [String],
        text: String,
        cards: [CreditCard]
    ) -> [BalanceSnapshotSuggestion] {
        guard let card = creditCard(in: text, cards: cards) else { return [] }

        var suggestion = BalanceSnapshotSuggestion(
            target: .card(card.id),
            label: card.name,
            confidence: 80
        )
        suggestion.owed = labelledAmount(
            labels: ["本期应还金额", "本期应还", "应还金额", "待还金额", "待还", "应还"],
            lines: lines
        )
        suggestion.creditLimit = labelledAmount(labels: ["信用额度", "总额度"], lines: lines)

        // 只给了「可用额度」时，用 可用 + 已用 反推总额度
        if suggestion.creditLimit == nil,
           let available = labelledAmount(labels: ["可用额度"], lines: lines),
           let owed = suggestion.owed,
           available + owed > 0 {
            suggestion.creditLimit = available + owed
        }

        suggestion.billDay = labelledDay(labels: ["账单日"], lines: lines)
        suggestion.dueDay = labelledDay(labels: ["到期还款日", "还款日"], lines: lines)

        return suggestion.hasAnyValue ? [suggestion] : []
    }

    private static func creditCard(in text: String, cards: [CreditCard]) -> CreditCard? {
        if let last4 = firstLast4(in: text),
           let matched = cards.first(where: { $0.last4 == last4 && $0.kind != .debit }) {
            return matched
        }
        // 没尾号时，只有一张信用卡才敢认
        let credits = cards.filter { $0.kind == .credit }
        return credits.count == 1 ? credits[0] : nil
    }

    // MARK: - 储蓄卡

    private static func debitSuggestions(
        lines: [String],
        text: String,
        cards: [CreditCard]
    ) -> [BalanceSnapshotSuggestion] {
        // 单卡详情页：尾号一行、金额一行
        if let last4 = firstLast4(in: text),
           let card = cards.first(where: { $0.last4 == last4 && $0.kind == .debit }),
           let amount = labelledAmount(
               labels: ["账户余额", "可用余额", "当前余额", "余额"],
               excluding: ["可用额度"],
               lines: lines
           ) {
            return [BalanceSnapshotSuggestion(
                target: .card(card.id),
                label: cardLabel(card),
                balance: amount,
                confidence: 85
            )]
        }

        // 卡列表页：一行一张卡，行内有尾号也有金额。
        // 一行里可能塞了两张卡（Vision 会把并排的两行合成一条），
        // 所以按尾号逐个切段，各取各的金额。
        var results: [BalanceSnapshotSuggestion] = []
        for line in lines {
            let tokens = last4Tokens(in: line)
            guard !tokens.isEmpty else { continue }
            for token in tokens {
                guard let card = cards.first(where: { $0.last4 == token && $0.kind == .debit }) else { continue }
                guard !results.contains(where: { $0.target == .card(card.id) }) else { continue }
                let segment = segment(after: token, in: line)
                guard let amount = firstPositiveAmount(in: segment) ?? amounts(in: line).max() else { continue }
                results.append(BalanceSnapshotSuggestion(
                    target: .card(card.id),
                    label: cardLabel(card),
                    balance: amount,
                    confidence: tokens.count > 1 ? 60 : 70
                ))
            }
        }
        return results
    }

    /// 尾号之后、下一个尾号之前的那一段，避免把下一张卡的钱算到这张卡头上。
    private static func segment(after token: String, in line: String) -> String {
        guard let range = line.range(of: token) else { return line }
        let tail = String(line[range.upperBound...])
        if let next = tail.range(of: "尾号") {
            return String(tail[..<next.lowerBound])
        }
        return tail
    }

    private static func cardLabel(_ card: CreditCard) -> String {
        if let last4 = card.last4, !last4.isEmpty {
            return "\(card.name)(\(last4))"
        }
        return card.name
    }

    // MARK: - 取数

    /// 找「标签 + 金额」。标签同一行没有金额时，往下看几行 ——
    /// 微信零钱页就是标题一行、金额一行的排版。
    ///
    /// 排除词是**从行里删掉**，不是「整行跳过」。Vision 常把屏幕上挨得近的
    /// 两块文字并成一行，比如微信钱包页可能是
    /// 「零钱 ¥8,500.00 零钱通 ¥1,200.00」；以前遇到含「零钱通」的行
    /// 直接跳过整行，正确的那一半也一起丢了 —— 这是余额截图「没反应」的主因。
    private static func labelledAmount(
        labels: [String],
        excluding: [String] = [],
        lines: [String]
    ) -> Double? {
        let cleaned = lines.map { line in
            excluding.reduce(line) { result, word in
                result.replacingOccurrences(of: word, with: " ")
            }
        }

        for label in labels {
            for (index, line) in cleaned.enumerated() {
                guard let range = line.range(of: label) else { continue }

                // 只认标签**后面**的金额：标签左边可能是上一列残留的数字
                let tail = String(line[range.upperBound...])
                if let value = firstPositiveAmount(in: tail) { return value }

                for offset in 1...3 {
                    let next = index + offset
                    guard next < cleaned.count else { break }
                    if let value = firstPositiveAmount(in: cleaned[next]) { return value }
                }
            }
        }
        return nil
    }

    private static func firstPositiveAmount(in text: String) -> Double? {
        amounts(in: text).first(where: { $0 > 0 })
    }

    /// 找「账单日 / 还款日」后面的日期，统一折算成「每月几号」。
    private static func labelledDay(labels: [String], lines: [String]) -> Int? {
        for label in labels {
            for (index, line) in lines.enumerated() {
                guard let range = line.range(of: label) else { continue }
                if let day = dayNumber(in: String(line[range.upperBound...])) {
                    return day
                }
                let next = index + 1
                if next < lines.count, let day = dayNumber(in: lines[next]) {
                    return day
                }
            }
        }
        return nil
    }

    private static func dayNumber(in text: String) -> Int? {
        // 12月18日 / 每月12日 / 18日
        let patterns = [
            "[0-9]{1,2}\\s*月\\s*([0-9]{1,2})\\s*日",
            "每月\\s*([0-9]{1,2})\\s*日",
            "([0-9]{1,2})\\s*日",
            "([0-9]{1,2})/[0-9]{1,2}"
        ]
        for pattern in patterns {
            if let raw = firstMatch(pattern, in: text), let day = Int(raw), (1...31).contains(day) {
                return day
            }
        }
        return nil
    }

    /// 一行里的所有金额。带 ¥ 的、带千分位的、两位小数的都算数；
    /// 纯整数不认 —— 那是卡号尾数、期数、笔数，不是钱。
    private static func amounts(in line: String) -> [Double] {
        let patterns = [
            "¥\\s*([0-9][0-9,]*(?:\\.[0-9]{1,2})?)",
            "(?<![0-9])([0-9]{1,3}(?:,[0-9]{3})+(?:\\.[0-9]{1,2})?)(?![0-9])",
            "(?<![0-9,.])([0-9]+\\.[0-9]{2})(?![0-9])"
        ]
        var values: [Double] = []
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern) else { continue }
            let range = NSRange(line.startIndex..., in: line)
            for match in regex.matches(in: line, range: range) {
                guard match.numberOfRanges > 1,
                      let captured = Range(match.range(at: 1), in: line) else { continue }
                let raw = String(line[captured]).replacingOccurrences(of: ",", with: "")
                guard let value = Double(raw), value > 0, !values.contains(value) else { continue }
                values.append(value)
            }
        }
        return values
    }

    private static func last4Tokens(in line: String) -> [String] {
        let patterns = [
            "尾号\\s*([0-9]{4})",
            "[(（]\\s*([0-9]{4})\\s*[)）]",
            "[*＊]{2,}\\s*([0-9]{4})",
            "卡号[^0-9]{0,3}([0-9]{4})"
        ]
        var result: [String] = []
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern) else { continue }
            let range = NSRange(line.startIndex..., in: line)
            for match in regex.matches(in: line, range: range) {
                guard match.numberOfRanges > 1,
                      let captured = Range(match.range(at: 1), in: line) else { continue }
                let token = String(line[captured])
                if !result.contains(token) { result.append(token) }
            }
        }
        return result
    }

    private static func firstLast4(in text: String) -> String? {
        for line in text.components(separatedBy: "\n") {
            if let token = last4Tokens(in: line).first { return token }
        }
        return nil
    }

    private static func firstMatch(_ pattern: String, in text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let range = NSRange(text.startIndex..., in: text)
        guard let match = regex.firstMatch(in: text, range: range),
              match.numberOfRanges > 1,
              let captured = Range(match.range(at: 1), in: text) else { return nil }
        return String(text[captured])
    }

    /// 全角转半角：¥ / ￥、全角数字和括号在截图里都常见。
    private static func normalize(_ line: String) -> String {
        let halfWidth = line.applyingTransform(.fullwidthToHalfwidth, reverse: false) ?? line
        return halfWidth
            .replacingOccurrences(of: "￥", with: "¥")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

import Foundation

/// 一笔账单到底算收入还是支出。
///
/// 老实现有三套各自为政的判定，而且都把「收款」两个字当收入关键词：
/// 通用解析器里甚至有一行 `if text.contains("收款") { return true }`。
/// 可是微信、支付宝的**支出**详情页本身就印着「收款方备注 二维码收款」
/// 「收款方 张三」「发起群收款」「收款账户」——「收款」这两个字在支出页上到处都是。
/// 于是「扫二维码付款 -25.00」被记成收入：账本上多出一笔钱，净资产跟着虚高。
///
/// 现在统一在这里判：
/// 1. 退款 / 退回 / 返现 —— 钱确实回到本账户，算收入
/// 2. 金额带负号 —— 支出（比任何文案都可靠）
/// 3. 先把「收款方」这类字段名整体抹掉，再找措辞
/// 4. 只有「这笔钱进了我的账户」的措辞（收款成功 / 已到账 / 已存入零钱 …）才算收入
/// 5. 两边都有、或者什么都没有 —— 一律按支出（账单里支出是绝大多数）
enum TransactionDirection {

    /// 真正的收入措辞：主语是「我收到了」。
    private static let incomePhrases: [String] = [
        "收款成功", "成功收款", "收款到账", "收款金额",
        "已收款", "已收到", "收到转账", "收到一笔",
        "转账给你", "向你转账",
        "已到账", "到账金额", "到账通知",
        "已存入零钱", "已入账", "入账金额",
        "退款成功", "已退款", "退款到账", "原路退回", "已退回",
        "收入", "转入"
    ]

    /// 不需要和支出措辞比高低的收入措辞。
    ///
    /// 「转账给你」里含「转账给」（支出措辞），「已收款」和「收款方」也容易互相干扰，
    /// 这几句只可能出现在**收钱**的页面上，命中就直接算收入。
    private static let strongIncomePhrases: [String] = [
        "转账给你", "向你转账", "收到转账", "收到一笔",
        "收款成功", "成功收款", "收款到账",
        "已收款", "已到账", "到账金额", "到账通知",
        "已存入零钱", "已入账", "入账金额"
    ]

    /// 支出措辞：主语是「我付出去了」。
    private static let expensePhrases: [String] = [
        "支付成功", "付款成功", "已支付", "支付给", "付款给",
        "扫二维码付款", "扫码付款", "二维码付款", "扫码支付",
        "付款金额", "支付金额", "实付", "应付",
        "消费", "扣款", "扣费", "转出", "支出",
        "转账给", "已转账", "向对方转账",
        "对方已收", "等待对方收款", "待对方收款",
        "还款", "缴费", "提现", "购买"
    ]

    /// 支出页上的字段名 / 按钮文案。判定前整体抹掉，
    /// 否则「收款方备注 二维码收款」会让人以为这笔钱是收进来的。
    /// 长的写在前面，先抹「收款方备注」再抹「收款方」，避免残留「备注」两个字干扰匹配。
    ///
    /// 「对方已收款」「对方已收钱」也要抹掉：这两句只出现在**转账发起方**页面，
    /// 意思是钱已经到对方账上，对本账户是支出。抹掉后既不算收入也不算支出，
    /// 由下面的默认值（支出）兜底。
    private static let neutralLabels: [String] = [
        "对方已收款", "对方已收钱",
        "申请退款", "退款记录", "无理由退款", "退款保障", "售后退款",
        "收款方备注", "收款方全称", "收款方", "收款人", "收款账户",
        "收款方式", "收款码", "二维码收款", "群收款", "发起收款"
    ]

    // MARK: - 入口

    /// - Parameters:
    ///   - text: 整页文字（或金额所在行）
    ///   - amountSign: 金额自带的符号。只认 `-1`（明确的负号）；
    ///     `+1` 在解析器里既可能是真的「+」，也可能只是「没读到符号」，
    ///     拿来当收入证据会把扫码付款全变成收入，所以上层只在读到负号时才传 -1。
    static func isIncome(text: String, amountSign: Int? = nil) -> Bool {
        let masked = maskedLabels(in: text)

        // 退款类：不管符号，钱是退回来的
        if containsAny(masked, ["退款", "退回", "返现", "撤销"]) {
            return true
        }

        if amountSign == -1 { return false }

        // 只可能出现在收款页面的措辞，优先级高于支出措辞
        // （「转账给你」本身含「转账给」）
        if firstMatch(in: masked, phrases: strongIncomePhrases) != nil { return true }

        let incomeHit = firstMatch(in: masked, phrases: incomePhrases)
        let expenseHit = firstMatch(in: masked, phrases: expensePhrases)

        // 两边都有（比如退款页同时写着「退款成功」和「支付金额」）时按支出处理；
        // 退款在更上面已经判过了，走到这里的基本都是支出页。
        if expenseHit != nil { return false }
        return incomeHit != nil
    }

    // MARK: - 页面级方向（最终仲裁）

    /// 金额自带的正负号 —— 全页最硬的证据。
    ///
    /// 只认「整行只有一笔带符号金额」的行：微信/支付宝详情页顶部那笔大金额就是这样排的
    /// （`-25.00` / `+200.00`）。列表页每行也带各自的正负号，所以这里按**金额**匹配，
    /// 只影响金额对得上的那一笔，不会把整页刷成同一个方向。
    static func direction(forAmount amount: Double, in text: String) -> Bool? {
        for entry in signedStandaloneAmounts(in: text) {
            if abs(entry.value - amount) < 0.011 { return entry.isPositive }
        }
        return nil
    }

    /// 整页的方向证据，不看具体金额。没有把握时返回 nil。
    ///
    /// 顺序：退款 → 强收入措辞 → 明确支出措辞。
    static func pageDirection(in text: String) -> Bool? {
        // 页面里只有一笔带符号金额时，这笔的方向就是整页的方向。
        // 详情页必然是这个形状（顶部只有一笔大金额）；
        // 账单列表一页几十行、收支混排，这里会返回 nil，避免把整页刷成同一个方向。
        if let single = singleAmountPageDirection(in: text) { return single }

        let masked = maskedLabels(in: text)

        if containsAny(masked, ["退款", "退回", "返现", "撤销"]) { return true }
        if firstMatch(in: masked, phrases: strongIncomePhrases) != nil { return true }
        if firstMatch(in: masked, phrases: expensePhrases) != nil { return false }
        return nil
    }

    /// 整页只有一笔带符号金额时返回它的方向（详情页就是这个形状）。
    static func singleAmountPageDirection(in text: String) -> Bool? {
        let amounts = signedStandaloneAmounts(in: text)
        guard amounts.count == 1 else { return nil }
        return amounts[0].isPositive
    }

    /// 找出「整行只有一笔带符号金额」的行。
    private static func signedStandaloneAmounts(in text: String) -> [(value: Double, isPositive: Bool)] {
        guard let regex = try? NSRegularExpression(
            pattern: #"^([+\-−–—－])\s*[¥￥]?\s*(\d{1,7}(?:,\d{3})*(?:\.\d{1,2})?)$"#
        ) else { return [] }

        var result: [(value: Double, isPositive: Bool)] = []
        for rawLine in text.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty, line.count <= 14 else { continue }

            let range = NSRange(line.startIndex..., in: line)
            guard let match = regex.firstMatch(in: line, options: [], range: range),
                  let signRange = Range(match.range(at: 1), in: line),
                  let numberRange = Range(match.range(at: 2), in: line) else { continue }

            let digits = line[numberRange].replacingOccurrences(of: ",", with: "")
            guard let value = Double(digits) else { continue }

            let sign = String(line[signRange])
            result.append((value: value, isPositive: sign == "+"))
        }
        return result
    }

    // MARK: - 收款人

    /// 微信个人收款页没有「商户」字段，标题就是唯一可靠的对方名字：
    /// 「扫二维码付款-给老顽童」「转账给张三」「向李四付款」。
    /// 老实现会把标题整行当成商户名，账本上写着「扫二维码付款-给老顽童」。
    static func payee(in text: String) -> String? {
        let patterns = [
            #"扫二维码付款\s*[-—－]\s*给\s*([^\s，,。；;：:]{1,20})"#,
            #"(?:二维码付款|扫码付款|付款|转账)\s*[-—－]\s*给\s*([^\s，,。；;：:]{1,20})"#,
            #"(?:转账|付款|支付)给\s*([^\s，,。；;：:]{1,20})"#,
            #"向\s*([^\s，,。；;：:]{1,20})\s*(?:付款|转账|支付)"#
        ]

        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern) else { continue }
            let range = NSRange(text.startIndex..., in: text)
            guard let match = regex.firstMatch(in: text, options: [], range: range),
                  match.numberOfRanges > 1,
                  let valueRange = Range(match.range(at: 1), in: text) else { continue }

            var value = OCRSemanticFilter.normalize(String(text[valueRange]))
            value = value.trimmingCharacters(in: CharacterSet(charactersIn: "-—－·. ,，。"))
            guard OCRSemanticFilter.isLikelyMerchantText(value) else { continue }
            return value
        }

        return nil
    }

    // MARK: - 工具

    private static func maskedLabels(in text: String) -> String {
        var masked = text
        for label in neutralLabels {
            masked = masked.replacingOccurrences(of: label, with: " ")
        }
        return masked
    }

    private static func containsAny(_ text: String, _ phrases: [String]) -> Bool {
        phrases.contains { text.contains($0) }
    }

    private static func firstMatch(in text: String, phrases: [String]) -> String? {
        phrases.first { text.contains($0) }
    }
}

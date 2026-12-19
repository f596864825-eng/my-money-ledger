import Foundation

/// 从账单截图里认出「原价 / 优惠 / 实付」三件套。
///
/// 为什么单独写一个解析器而不是塞进 `WechatTransactionParser`：
/// 那边的职责是「这一笔花了多少钱」，它只需要一个数；优惠是另一个维度，
/// 而且三家的版式差异很大（微信写「摇优惠…已优惠¥0.30」，支付宝爱写
/// 「优惠 -0.30」，银行账单爱写「优惠金额 0.30」），混在一起会互相干扰。
///
/// 纯函数，不碰 UI 也不碰存储，方便直接单测。
struct DiscountSuggestion: Equatable {
    var originalAmount: Double
    var discountAmount: Double
    var paidAmount: Double
    var source: PurchaseDiscount.Source
    /// 优惠名目，例如「摇优惠·银行卡多笔立减」。识别不出就是 nil。
    var label: String?
    /// 有多确定。低于 0.5 的结果不建议自动采用，只在确认卡片里当草稿。
    var confidence: Double

    /// 优惠是不是「说得通」。授权写库前必须过这一关。
    var isSane: Bool {
        discountAmount > 0.004
            && originalAmount >= discountAmount - 0.004
            && paidAmount >= -0.004
            && abs(originalAmount - discountAmount - paidAmount) <= 0.02
    }
}

enum DiscountParser {
    // MARK: - 关键词

    /// 「原价」的几种写法
    private static let originalKeywords = ["原价", "原金額", "原金额", "商品金额", "订单金额", "消费金额"]
    /// 「优惠」的几种写法。宁多勿少：漏一个词，用户就看到「这单没优惠」。
    /// 注意别用光秃秃的「省」：商户名里「浙江省」「省钱超市」都会中招，
    /// 一行地名后面跟个金额就被当成优惠了。只认「已省 / 立省」这种明确说法。
    private static let discountKeywords = [
        "优惠", "立减", "满减", "减免", "折扣", "红包", "抵扣", "优惠券",
        "已省", "立省", "让利"
    ]
    /// 「实付」的几种写法
    private static let paidKeywords = ["实付", "付款金额", "支付金额", "实收", "合计", "总计", "应付", "交易金额"]

    /// 这些词出现在行里，说明这行的数字是编号，不是钱
    private static let idKeywords = [
        "单号", "订单号", "流水号", "商户号", "交易号", "序号", "卡号", "手机号", "编号", "凭证号"
    ]

    // MARK: - 入口

    /// - Parameters:
    ///   - lines: OCR 出来的文字行，从上到下
    ///   - source: 已知来源（App 层能判断就传，判断不了传 .unknown）
    ///   - paidHint: 交易解析器已经认出来的实付金额。有它就能在
    ///     「只认到优惠、没认到原价」时把原价反推出来，也能纠正
    ///     「交易解析器把原价当成了实付」这种常见错误。
    static func parse(
        lines: [String],
        source: PurchaseDiscount.Source = .unknown,
        paidHint: Double? = nil
    ) -> DiscountSuggestion? {
        let normalized = lines.map(normalize).filter { !$0.isEmpty }
        guard !normalized.isEmpty else { return nil }

        let resolvedSource = source == .unknown ? detectSource(lines: normalized) : source

        var original: Double?
        var discount: Double?
        var discountLabel: String?
        var paid: Double?

        for (index, line) in normalized.enumerated() {
            // 编号行整行跳过：单号里那串数字小数位全无，一旦被当成金额就是灾难
            if isIdentifierLine(line) { continue }

            if original == nil, containsAny(line, originalKeywords) {
                original = amountNear(line: line, lines: normalized, index: index, keywords: originalKeywords)
            }

            if discount == nil, containsAny(line, discountKeywords) {
                // 仅跳过纯比例折扣（如「8.8折」且不含减/省/¥/负号实际金额），不误杀「品牌折扣 -3.00」
                let hasRatioPattern = line.range(of: "[0-9]+(?:\\.[0-9]+)?\\s*折", options: .regularExpression) != nil
                let hasAbsoluteCue = line.contains("¥") || line.contains("减") || line.contains("省") || line.contains("-")
                let isRatioOnly = hasRatioPattern && !hasAbsoluteCue
                if !isRatioOnly,
                   let value = amountNear(line: line, lines: normalized, index: index, keywords: discountKeywords),
                   value > 0 {
                    discount = value
                    discountLabel = makeLabel(line)
                }
            }

            if paid == nil, containsAny(line, paidKeywords) {
                paid = amountNear(line: line, lines: normalized, index: index, keywords: paidKeywords)
            }
        }

        // 顶部那个孤零零的大数字（微信详情页的「-14.70」）就是实付
        if paid == nil {
            paid = standaloneHeroAmount(in: normalized)
        }
        if paid == nil {
            paid = paidHint
        }

        // 三条线缺一条就补一条
        switch (original, discount, paid) {
        case let (original?, discount?, _):
            let derivedPaid = (original - discount).rounded(to: 2)
            // 认到的实付和推导值对不上，信推导值——原价和优惠都在同一张单子上，
            // 加减关系比 OCR 认出来的那串数字可靠。
            let resolvedPaid = (paid.map { abs($0 - derivedPaid) <= 0.02 } == true) ? paid! : derivedPaid
            return finish(
                original: original,
                discount: discount,
                paid: resolvedPaid,
                label: discountLabel,
                source: resolvedSource,
                confidence: 0.95
            )

        case let (original?, nil, paid?):
            let derivedDiscount = (original - paid).rounded(to: 2)
            guard derivedDiscount > 0.004 else { return nil }
            return finish(
                original: original,
                discount: derivedDiscount,
                paid: paid,
                label: discountLabel,
                source: resolvedSource,
                confidence: 0.8
            )

        case let (nil, discount?, paid?):
            let derivedOriginal = (paid + discount).rounded(to: 2)
            return finish(
                original: derivedOriginal,
                discount: discount,
                paid: paid,
                label: discountLabel,
                source: resolvedSource,
                confidence: 0.75
            )

        default:
            return nil
        }
    }

    /// 交易解析器选错了金额时，用它纠正。
    ///
    /// 真实踩过的坑：微信详情页同时有「原价 15.00」和「-14.70」，
    /// 交易解析器偶尔会挑中 15.00。有优惠记录时把实付钉死，账才对。
    static func resolvedPaid(parsedAmount: Double, suggestion: DiscountSuggestion) -> Double {
        if abs(parsedAmount - suggestion.originalAmount) <= 0.02,
           suggestion.paidAmount < suggestion.originalAmount {
            return suggestion.paidAmount
        }
        return parsedAmount
    }

    // MARK: - 来源

    /// 判断来源。
    ///
    /// 顺序很关键：微信支付详情页底下会写「支付方式 招商银行信用卡(4824)」，
    /// 先查「银行」就会把微信的单认成银行卡。所以先认微信自己的特征词
    /// （尤其是「财付通」——那张馄饨账单的截图里根本没出现「微信」两个字）。
    static func detectSource(lines: [String]) -> PurchaseDiscount.Source {
        let joined = lines.joined(separator: " ")
        if joined.contains("微信") || joined.contains("财付通") || joined.contains("零钱") { return .wechat }
        if joined.contains("支付宝") || joined.contains("花呗") || joined.contains("余额宝") { return .alipay }
        if joined.contains("信用卡") || joined.contains("储蓄卡") || joined.contains("银行") { return .bank }
        return .unknown
    }

    // MARK: - 金额抽取

    /// 从命中的关键词位置开始往后切片，只取该字段自己的金额。
    /// 例如「原价 ¥15.00 优惠 ¥0.30」：取原价只看「¥15.00」，取优惠只看「¥0.30」。
    /// 对于「满30立减5元」这类门槛优惠，优先取「立减/满减/减/省」后面的数字。
    private static func slicedAfterKeyword(in line: String, keywords: [String]) -> String {
        var bestRange: Range<String.Index>?
        for kw in keywords {
            if let range = line.range(of: kw) {
                if bestRange == nil || range.lowerBound < bestRange!.lowerBound {
                    bestRange = range
                }
            }
        }
        guard let start = bestRange?.upperBound else { return line }
        var tail = String(line[start...])

        // 截断到下一个其它字段的关键词之前
        let allOtherKeywords = (originalKeywords + discountKeywords + paidKeywords)
            .filter { !keywords.contains($0) }
        var earliestCut: String.Index?
        for kw in allOtherKeywords {
            if let r = tail.range(of: kw) {
                if earliestCut == nil || r.lowerBound < earliestCut! {
                    earliestCut = r.lowerBound
                }
            }
        }
        if let cut = earliestCut {
            tail = String(tail[..<cut])
        }

        // 「满30立减5元」/「满100减20」优先取减/省后面的那段
        if let range = tail.range(of: "(?:立减|满减|减免|直降|立省|已省|减|省)\\s*¥?\\s*[0-9]", options: .regularExpression) {
            let prefix = tail[range.lowerBound..<range.upperBound]
            if let sub = prefix.range(of: "¥?\\s*[0-9]", options: .regularExpression) {
                tail = String(tail[sub.lowerBound...])
            }
        }
        return tail
    }

    /// 行内取金额；本行没有就往下找 1~3 行（OCR 常把标签和数字折成两行）。
    /// 往下找的时候一旦碰到另一个关键词行就停手，免得把「优惠」的数字
    /// 当成「原价」的。
    private static func amountNear(
        line: String,
        lines: [String],
        index: Int,
        keywords: [String]
    ) -> Double? {
        let segment = slicedAfterKeyword(in: line, keywords: keywords)
        // 带 ¥ 的那一串最可信：「8折 已省¥5」里 8 是折扣率，5 才是钱
        if let tagged = amountsFollowingCurrency(in: segment).first { return tagged }
        if let same = amounts(in: segment).first { return same }

        let lookahead = min(index + 3, lines.count - 1)
        guard lookahead > index else { return nil }
        for next in (index + 1)...lookahead {
            let candidate = lines[next]
            if isIdentifierLine(candidate) { continue }
            // 下一行是别的字段了，别越界取值
            if containsAny(candidate, originalKeywords)
                || containsAny(candidate, discountKeywords)
                || containsAny(candidate, paidKeywords) { return nil }
            if let value = amountsFollowingCurrency(in: candidate).first { return value }
            if let value = amounts(in: candidate).first { return value }
        }
        return nil
    }

    /// 紧跟 `¥` 的那些数字。「原价 ¥15.00」里只有 15.00 是钱，
    /// 前面的序号、日期都不是。比全行扫数字可靠得多。
    static func amountsFollowingCurrency(in line: String) -> [Double] {
        let nsLine = line as NSString
        let matches = currencyRegex.matches(in: line, options: [], range: NSRange(location: 0, length: nsLine.length))
        var result: [Double] = []
        for match in matches {
            guard match.numberOfRanges > 1 else { continue }
            let token = nsLine.substring(with: match.range(at: 1))
            let cleaned = token.replacingOccurrences(of: ",", with: "")
            guard let value = Double(cleaned), value > 0 else { continue }
            result.append(value)
        }
        return result
    }

    /// 抽出一行里所有像金额的数字。
    static func amounts(in line: String) -> [Double] {
        let nsLine = line as NSString
        let matches = amountRegex.matches(in: line, options: [], range: NSRange(location: 0, length: nsLine.length))
        var result: [Double] = []
        for match in matches {
            let range = match.range
            guard range.location != NSNotFound else { continue }
            let token = nsLine.substring(with: range)

            // 前一个字符
            var previous: Character?
            if range.location > 0 {
                previous = nsLine.substring(with: NSRange(location: range.location - 1, length: 1)).first
            }
            var next: Character?
            let nextLocation = range.location + range.length
            if nextLocation < nsLine.length {
                next = nsLine.substring(with: NSRange(location: nextLocation, length: 1)).first
            }

            // 日期的时间部分（如 12:30）、百分比、长编号、括号里的卡尾号，都不是钱。
            // 注意：「原价:15.00」「优惠：0.30」的冒号前不是数字，不能跳过。
            if let previous {
                if previous == "/" { continue }
                if ":：".contains(previous) {
                    let prevPrev: Character? = range.location >= 2
                        ? nsLine.substring(with: NSRange(location: range.location - 2, length: 1)).first
                        : nil
                    if let prevPrev, prevPrev.isNumber { continue }
                }
            }
            if let next, ":%／/".contains(next) { continue }
            if let previous, "年月日时分秒".contains(previous) { continue }
            if let next, "年月日时分秒".contains(next) { continue }
            if let previous, "（(".contains(previous) { continue }

            let cleaned = token.replacingOccurrences(of: ",", with: "")
            let hasDecimal = cleaned.contains(".")
            let integerPart = cleaned.split(separator: ".").first.map(String.init) ?? cleaned
            // 六位以上且没有小数点：单号、卡号、手机号。真有钱超过十万还写成整数的，也不会出现在这些行里。
            if !hasDecimal && integerPart.count >= 6 { continue }

            guard let value = Double(cleaned), value > 0 else { continue }
            result.append(value)
        }
        return result
    }

    /// 微信详情页顶部那笔「-14.70」：单独一行、带负号、带两位小数。
    private static func standaloneHeroAmount(in lines: [String]) -> Double? {
        for line in lines.prefix(6) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            let hasMinus = trimmed.hasPrefix("-") || trimmed.hasPrefix("−") || trimmed.hasPrefix("－")
            let body = hasMinus ? String(trimmed.dropFirst()) : trimmed
            let cleaned = body.replacingOccurrences(of: "¥", with: "")
                .replacingOccurrences(of: ",", with: "")
                .replacingOccurrences(of: " ", with: "")
            guard hasMinus else { continue }
            guard cleaned.contains("."), let value = Double(cleaned), value > 0 else { continue }
            return value
        }
        return nil
    }

    // MARK: - 文案

    private static func makeLabel(_ line: String) -> String? {
        var text = line
        text = text.replacingOccurrences(of: "¥", with: "")
        text = text.replacingOccurrences(of: "￥", with: "")
        // 去掉数字，只留名目
        text = text.replacingOccurrences(of: amountRegexPattern, with: "", options: .regularExpression)
        text = text.replacingOccurrences(of: "已优惠", with: "")
        text = text.replacingOccurrences(of: "优惠金额", with: "")
        text = text.replacingOccurrences(of: "  ", with: " ")
        // 行首那个字段名不要，留着会变成「优惠 摇优惠·银行卡多笔立减」
        for keyword in ["优惠券", "优惠", "立减", "满减", "减免", "折扣", "红包", "抵扣", "已省", "立省"] {
            if text.hasPrefix(keyword) {
                text = String(text.dropFirst(keyword.count))
                break
            }
        }
        text = text.trimmingCharacters(in: CharacterSet(charactersIn: " ·-—:：,¥"))
        if text.isEmpty || text == "优惠" { return nil }
        // 「8折 已省¥5」清理完只剩「折 已省」，这种碎片不如不显示
        let noise: Set<Character> = ["折", "省", "已", "优", "惠", "减", "红", "包", "券", " ", "·", ":", "：", "-", "—"]
        if text.count < 2 || text.allSatisfy({ noise.contains($0) }) { return nil }
        return text.count > 20 ? String(text.prefix(20)) : text
    }

    // MARK: - 收尾

    private static func finish(
        original: Double,
        discount: Double,
        paid: Double,
        label: String?,
        source: PurchaseDiscount.Source,
        confidence: Double
    ) -> DiscountSuggestion? {
        let suggestion = DiscountSuggestion(
            originalAmount: original.rounded(to: 2),
            discountAmount: discount.rounded(to: 2),
            paidAmount: paid.rounded(to: 2),
            source: source,
            label: label,
            confidence: confidence
        )
        return suggestion.isSane ? suggestion : nil
    }

    // MARK: - 工具

    private static let amountRegexPattern = "[0-9]{1,3}(?:,[0-9]{3})*(?:\\.[0-9]{1,2})?|[0-9]+(?:\\.[0-9]{1,2})?"

    private static let amountRegex = try! NSRegularExpression(
        pattern: amountRegexPattern,
        options: []
    )

    private static let currencyRegex = try! NSRegularExpression(
        pattern: "¥\\s*(" + amountRegexPattern + ")",
        options: []
    )

    private static func containsAny(_ line: String, _ keywords: [String]) -> Bool {
        keywords.contains { line.contains($0) }
    }

    private static func isIdentifierLine(_ line: String) -> Bool {
        idKeywords.contains { line.contains($0) }
    }

    /// 全角转半角、去掉各种装饰符。OCR 出来的「￥１５．００」不转就认不出。
    static func normalize(_ raw: String) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let map: [Character: Character] = [
            "￥": "¥", "．": ".", "，": ",", "０": "0", "１": "1", "２": "2", "３": "3", "４": "4",
            "５": "5", "６": "6", "７": "7", "８": "8", "９": "9", "−": "-", "－": "-", "—": "-",
            "：": ":", "（": "(", "）": ")"
        ]
        text = String(text.map { map[$0] ?? $0 })
        return text
    }
}

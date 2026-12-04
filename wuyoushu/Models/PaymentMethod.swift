import Foundation

/// 付款的「平台」：钱从哪个 App / 场景出去。
enum PaymentPlatform: String, Codable, CaseIterable {
    case wechat
    case alipay
    case bank
    case cash

    var displayName: String {
        switch self {
        case .wechat: return "微信"
        case .alipay: return "支付宝"
        case .bank: return "银行卡"
        case .cash: return "现金"
        }
    }

    var emoji: String {
        switch self {
        case .wechat: return "💚"
        case .alipay: return "💙"
        case .bank: return "🏦"
        case .cash: return "💵"
        }
    }
}

/// 付款的「工具」：这笔钱实际从哪个口袋出的。
enum PaymentTool: String, Codable, CaseIterable {
    case balance
    case huabei
    case credit
    case debit
    case cash

    var isLiability: Bool {
        switch self {
        case .credit, .huabei: return true
        default: return false
        }
    }
}

/// 一条账单的付款方式：平台 + 工具 +（信用卡时）卡号后四位。
///
/// 为什么要合成一层：账单里存的还是原来那个 `fundAccountKey` 字段（CoreData 表结构不能动，
/// 加字段要做迁移，有丢数据的风险），所以把「微信 · 招行信用卡(1234)」压成一个字符串存进去：
///
///     wechat|credit|1234
///     alipay|huabei
///     wechat|balance
///
/// 老记录里的 `wechat` / `credit` / `huabei` 也能读出来，历史数据一个字都不用改。
struct PaymentMethod: Hashable {
    var platform: PaymentPlatform
    var tool: PaymentTool
    /// 信用卡 / 储蓄卡的后四位，用来对上具体哪张卡
    var last4: String?
    /// 直接指向卡片本身。
    ///
    /// 只靠尾号有个硬伤：没填尾号的卡根本挑不中，多张卡时会合并成一条笼统的「储蓄卡」，
    /// 记账后就不知道该扣哪张。所以新记录优先带卡片 ID，尾号只作显示和兼容。
    var cardID: UUID?

    init(platform: PaymentPlatform, tool: PaymentTool, last4: String? = nil, cardID: UUID? = nil) {
        self.platform = platform
        // 微信里没有花呗，支付宝里也没有「零钱」这种叫法。
        // 遇到非法组合就在这儿纠正一次，免得误识别或历史脏数据显示成「微信·花呗」。
        if platform == .wechat, tool == .huabei {
            self.tool = .balance
        } else {
            self.tool = tool
        }
        self.last4 = PaymentMethod.normalizedLast4(last4)
        self.cardID = self.tool == .credit || self.tool == .debit ? cardID : nil
    }

    // MARK: - 存储写法

    var storageKey: String {
        // 尾号优先，和 1.3.x 的写法完全一致 —— 已有的账单、统计分组都靠这个格式，
        // 不能因为加了卡片 ID 就换一套。只有没填尾号的卡才退到 ID。
        if let last4, !last4.isEmpty {
            return "\(platform.rawValue)|\(tool.rawValue)|\(last4)"
        }
        if let cardID {
            return "\(platform.rawValue)|\(tool.rawValue)|id:\(cardID.uuidString)"
        }
        return "\(platform.rawValue)|\(tool.rawValue)"
    }

    /// 解析存储字段。既能读新写法，也能读老版本的 `wechat` / `credit` / `huabei`。
    static func fromStorage(_ raw: String?) -> PaymentMethod? {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return nil
        }

        // 新写法：platform|tool|last4 或 platform|tool|id:<uuid>
        if raw.contains("|") {
            let parts = raw.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
            guard parts.count >= 2,
                  let platform = PaymentPlatform(rawValue: parts[0]),
                  let tool = PaymentTool(rawValue: parts[1]) else {
                return nil
            }
            var last4: String?
            var cardID: UUID?
            if parts.count >= 3 {
                let tail = parts[2]
                if tail.hasPrefix("id:") {
                    cardID = UUID(uuidString: String(tail.dropFirst(3)))
                } else {
                    last4 = PaymentMethod.normalizedLast4(tail)
                }
            }
            return PaymentMethod(platform: platform, tool: tool, last4: last4, cardID: cardID)
        }

        // 老写法：单一账户 key
        switch raw {
        case "wechat": return PaymentMethod(platform: .wechat, tool: .balance)
        case "alipay": return PaymentMethod(platform: .alipay, tool: .balance)
        case "huabei": return PaymentMethod(platform: .alipay, tool: .huabei)
        case "credit": return PaymentMethod(platform: .bank, tool: .credit)
        case "debit": return PaymentMethod(platform: .bank, tool: .debit)
        case "cash": return PaymentMethod(platform: .cash, tool: .cash)
        default:
            // 有些老备份里存的是中文名，尽量认出来
            return PaymentMethodParser.parseField(raw)
        }
    }

    static func decode(_ raw: String?) -> PaymentMethod? {
        fromStorage(raw)
    }

    static func normalizedLast4(_ value: String?) -> String? {
        guard let value else { return nil }
        let digits = value.filter { $0.isNumber }
        guard digits.count >= 4 else { return nil }
        return String(digits.suffix(4))
    }

    // MARK: - 展示

    /// 工具名（不带平台）
    func toolTitle(cardName: String? = nil) -> String {
        switch tool {
        case .balance:
            return platform == .wechat ? "零钱" : "余额"
        case .huabei:
            return "花呗"
        case .credit, .debit:
            let base = cardName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !base.isEmpty {
                if let last4, !base.contains(last4) {
                    return "\(base)(\(last4))"
                }
                return base
            }
            let fallback = tool == .credit ? "信用卡" : "储蓄卡"
            if let last4 { return "\(fallback)(\(last4))" }
            return fallback
        case .cash:
            return "现金"
        }
    }

    /// 完整展示名：`微信 · 招行信用卡(1234)`。
    /// 银行卡本身已经说明了一切，不再重复「银行卡 · 」前缀。
    func title(cardName: String? = nil) -> String {
        let toolText = toolTitle(cardName: cardName)
        switch platform {
        case .bank, .cash:
            return toolText
        case .wechat, .alipay:
            return "\(platform.displayName)·\(toolText)"
        }
    }

    /// 平铺列表里的名字，必须带平台。
    /// 「微信·招行信用卡(1234)」和「银行卡·招行信用卡(1234)」是两笔不同的账，
    /// 只写卡名的话在同一份菜单里会变成两条一模一样的选项。
    func pickerTitle(cardName: String? = nil) -> String {
        let toolText = toolTitle(cardName: cardName)
        if platform == .cash { return toolText }
        return "\(platform.displayName)·\(toolText)"
    }

    /// 月度统计里分组行的标题。
    /// 同一张卡这个月微信付过、支付宝付过时，标题不能再带「微信·」——
    /// 否则会随记录先后变成「微信·招行信用卡(1234)」或「支付宝·招行信用卡(1234)」，看起来像算错了。
    /// 但笼统的「储蓄卡」没有尾号，微信的和支付宝的本来就是两回事，必须带平台区分。
    func groupTitle(cardName: String? = nil) -> String {
        switch tool {
        case .credit:
            return toolTitle(cardName: cardName)
        case .debit:
            return (last4 == nil && cardID == nil) ? title(cardName: cardName) : toolTitle(cardName: cardName)
        default:
            return title(cardName: cardName)
        }
    }

    /// 自动去卡片列表里找这张卡的名字（找不到就显示「信用卡(1234)」）
    func resolvedTitle() -> String {
        title(cardName: matchedCard()?.name)
    }

    var emoji: String {
        switch tool {
        case .huabei: return "🌸"
        case .credit: return "💳"
        case .debit: return "🏦"
        case .cash: return "💵"
        case .balance: return platform == .wechat ? "💚" : "💙"
        }
    }

    func matchedCard() -> CreditCard? {
        guard tool == .credit || tool == .debit else { return nil }
        let cards = MoneyAccountStore.shared.accounts.creditCards
        // 有卡片 ID 就直接认它，这是最准的一条路
        if let cardID, let found = cards.first(where: { $0.id == cardID }) {
            return found
        }
        guard let last4 else { return nil }
        // 优先按类型匹配：极端情况下储蓄卡和信用卡可能撞尾号
        let expected: BankCardKind = tool == .debit ? .debit : .credit
        return cards.first { $0.last4 == last4 && $0.kind == expected }
            ?? cards.first { $0.last4 == last4 }
    }

    // MARK: - 统计分组

    /// 月度统计用的分组键。
    /// 带尾号的卡按「哪张卡」合并——同一张卡可能有时用微信付、有时用支付宝付，
    /// 但用户想知道的是「这张卡这个月刷了多少」，不该拆成两行。
    /// 没尾号的「储蓄卡」说不清是哪张，只能按平台分开算。
    var groupKey: String {
        switch tool {
        case .credit:
            // 尾号优先：同一张卡的新老记录（一个带 id、一个只带尾号）必须归到同一行，
            // 否则月度统计里这张卡会裂成两条。
            if let last4 { return "credit|\(last4)" }
            if let cardID { return "credit|id:\(cardID.uuidString)" }
            return "credit|unknown"
        case .debit:
            if let last4 { return "debit|\(last4)" }
            if let cardID { return "debit|id:\(cardID.uuidString)" }
            return "\(platform.rawValue)|debit"
        case .balance:
            return "\(platform.rawValue)|balance"
        default:
            return tool.rawValue
        }
    }

    /// 分组行要不要显示平台（同组的平台可能不止一个）
    var isPlatformSpecificGroup: Bool {
        tool == .balance
    }

    // MARK: - 可选列表

    /// 记账时平铺展示的全部选项（账单详情里的下拉菜单用）。
    static func options(cards: [CreditCard]) -> [PaymentMethod] {
        var seen = Set<String>()
        var list: [PaymentMethod] = []
        let all = selectablePlatforms.flatMap { sources(for: $0, cards: cards) }
        for method in all where !seen.contains(method.storageKey) {
            seen.insert(method.storageKey)
            list.append(method)
        }
        return list
    }

    /// 付款方式选择器里可切换的平台。
    static let selectablePlatforms: [PaymentPlatform] = [.wechat, .alipay, .bank, .cash]

    /// 某个平台里的具体付款来源。
    ///
    /// 这才是「我到底从哪儿付的钱」的完整答案：
    /// 微信里可能就是零钱，也可能是绑的那张招行储蓄卡；
    /// 支付宝里可能是余额、花呗，也可能是同一张招行储蓄卡。
    /// 所以平台下面必须把每张卡都列出来，而不是只给一个抽象的「信用卡 / 储蓄卡」。
    static func sources(for platform: PaymentPlatform, cards: [CreditCard]) -> [PaymentMethod] {
        // 花呗没有实体卡，付款时选「支付宝 · 花呗」这一条就够了，
        // 不要再按卡列出一遍，否则同一件事会出现两个选项。
        let physicalCards = cards.filter { $0.kind.hasCardNumber }
        switch platform {
        case .wechat, .alipay:
            var list: [PaymentMethod] = [PaymentMethod(platform: platform, tool: .balance)]
            if platform == .alipay {
                list.append(PaymentMethod(platform: .alipay, tool: .huabei))
            }
            for card in physicalCards {
                let tool: PaymentTool = card.kind == .debit ? .debit : .credit
                list.append(
                    PaymentMethod(
                        platform: platform,
                        tool: tool,
                        last4: card.last4,
                        cardID: card.id
                    )
                )
            }
            // 一张储蓄卡都没录时，留一条笼统的「储蓄卡」，至少能记「是储蓄卡付的」
            if !physicalCards.contains(where: { $0.kind == .debit }) {
                list.append(PaymentMethod(platform: platform, tool: .debit))
            }
            return list

        case .bank:
            var list = physicalCards.map { card in
                PaymentMethod(
                    platform: .bank,
                    tool: card.kind == .debit ? .debit : .credit,
                    last4: card.last4,
                    cardID: card.id
                )
            }
            if !physicalCards.contains(where: { $0.kind == .debit }) {
                list.append(PaymentMethod(platform: .bank, tool: .debit))
            }
            return list

        case .cash:
            return [PaymentMethod(platform: .cash, tool: .cash)]
        }
    }

    /// 某个平台里默认该选中哪一项（还没选过时给个合理的落点）。
    static func defaultSource(for platform: PaymentPlatform, cards: [CreditCard]) -> PaymentMethod? {
        sources(for: platform, cards: cards).first
    }

    /// 没有尾号的卡不能参与「按卡统计」，用这个提示用户去补。
    /// 花呗没有卡号，本来就不该出现在这里，否则会一直提示用户去补一个补不了的东西。
    static func cardsMissingLast4(_ cards: [CreditCard]) -> [CreditCard] {
        cards.filter { $0.kind.hasCardNumber && $0.last4 == nil }
    }
}

// MARK: - 付款方式文本解析

/// 从截图文字 / CSV 单元格 / 我们自己生成的展示名里，认出付款方式。
enum PaymentMethodParser {

    /// 只有这些词、没有具体内容时，说明是「支付方式」这个标题，值在下一行。
    static func isFieldLabel(_ line: String) -> Bool {
        let trimmed = line
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "：", with: "")
            .replacingOccurrences(of: ":", with: "")
        return ["支付方式", "付款方式", "支付账户", "付款账户", "扣款方式", "交易方式"].contains(trimmed)
    }

    /// 一行里既带标题又带值，例如「付款方式 花呗」。
    static func valueFrom_labeledLine(_ line: String) -> String? {
        for label in ["支付方式", "付款方式", "支付账户", "付款账户", "扣款方式", "交易方式"] {
            guard let range = line.range(of: label) else { continue }
            var tail = String(line[range.upperBound...])
            tail = tail.trimmingCharacters(in: CharacterSet(charactersIn: " :：|"))
            if !tail.isEmpty { return tail }
        }
        return nil
    }

    /// 解析单个付款方式字段，例如 `零钱`、`招商银行信用卡(1234)`、`微信·花呗`。
    static func parseField(_ raw: String) -> PaymentMethod? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }

        // 已经是存储写法
        if text.contains("|") { return PaymentMethod.fromStorage(text) }

        let last4 = extractLast4(from: text)
        let platformHint = detectPlatform(in: text)
        // 只写了平台（「微信」「支付宝」）时，按该平台的余额理解：
        // 微信叫零钱、支付宝叫余额；银行卡不写卡类型就说不清是哪种，宁可返回 nil 让用户选。
        let tool = detectTool(in: text, hasLast4: last4 != nil, platformHint: platformHint)
            ?? defaultTool(for: platformHint)
        guard let tool else { return nil }

        let platform: PaymentPlatform
        if let platformHint {
            platform = platformHint
        } else {
            switch tool {
            case .credit, .debit: platform = .bank
            case .cash: platform = .cash
            case .huabei: platform = .alipay
            case .balance: platform = .alipay   // 只写「余额」时按支付宝理解（微信叫零钱）
            }
        }

        return PaymentMethod(platform: platform, tool: tool, last4: last4)
    }

    /// 整页截图 / 整段文字里找付款方式。
    /// 优先找「支付方式」那一行；找不到再全文兜底认关键词。
    static func parseEvidence(in text: String) -> PaymentMethod? {
        let lines = text
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        let platformHint = detectPlatform(in: text)

        for (index, line) in lines.enumerated() {
            if let value = valueFrom_labeledLine(line),
               let parsed = parseField(withPlatformHint(value, platformHint)) {
                return parsed
            }
            if isFieldLabel(line) {
                // 值在下一行（截图里标题和值经常被拆成两行）
                if index + 1 < lines.count {
                    let next = lines[index + 1]
                    if !isFieldLabel(next),
                       let parsed = parseField(withPlatformHint(next, platformHint)) {
                        return parsed
                    }
                }
                continue
            }
        }

        // 没有「支付方式」标题，就找「只写了付款方式」的那一行。
        // 这里必须收紧：商户名里也可能出现「信用卡」三个字（比如「信用卡还款」），
        // 不能因为这样就把整页都标成信用卡。
        for line in lines {
            let last4 = extractLast4(from: line)
            let isPaymentWord = line.contains("花呗") || line.contains("零钱") || line.contains("余额宝")
            let isCardLine = last4 != nil && (
                line.contains("信用卡") || line.contains("贷记卡")
                || line.contains("储蓄卡") || line.contains("借记卡") || line.contains("银行")
            )
            guard isPaymentWord || isCardLine else { continue }
            if let parsed = parseField(withPlatformHint(line, platformHint)) {
                return parsed
            }
        }

        return nil
    }

    /// 解析我们自己写进「账户」列 / CSV 的展示名，例如 `微信·招行信用卡(1234)`。
    static func parseLabel(_ raw: String) -> PaymentMethod? {
        parseField(raw)
    }

    // MARK: - 内部判定

    private static func withPlatformHint(_ value: String, _ hint: PaymentPlatform?) -> String {
        guard let hint else { return value }
        // 值本身没写平台时，把整页判断出的平台补进去，让 parseField 知道是谁付的
        if detectPlatform(in: value) != nil { return value }
        return "\(hint.displayName) \(value)"
    }

    private static func detectPlatform(in text: String) -> PaymentPlatform? {
        let lower = text.lowercased()
        if text.contains("微信") || lower.contains("wechat") || text.contains("零钱") {
            return .wechat
        }
        if text.contains("支付宝") || text.contains("余额宝") || text.contains("花呗") || lower.contains("alipay") {
            return .alipay
        }
        if text.contains("云闪付") || text.contains("银联") || text.contains("Apple Pay") {
            return .bank
        }
        return nil
    }

    private static func defaultTool(for platform: PaymentPlatform?) -> PaymentTool? {
        switch platform {
        case .wechat, .alipay: return .balance
        case .cash: return .cash
        case .bank, .none: return nil
        }
    }

    private static func detectTool(in text: String, hasLast4: Bool, platformHint: PaymentPlatform?) -> PaymentTool? {
        if text.contains("花呗") || text.contains("信用购") { return .huabei }
        if text.contains("信用卡") || text.contains("贷记卡") { return .credit }
        if text.contains("储蓄卡") || text.contains("借记卡") || text.contains("银行卡") { return .debit }
        if text.contains("零钱") || text.contains("余额宝") || text.contains("余额") || text.contains("钱包") { return .balance }
        if text.contains("现金") { return .cash }
        // 「招商银行(1234)」这种没写卡类型的，按信用卡理解（储蓄卡一定会写明「储蓄卡」）
        if text.contains("银行"), hasLast4 { return .credit }
        if text.contains("银行") { return .debit }
        return nil
    }

    /// 卡号后四位：(1234) / （1234） / 尾号1234 / 卡号 1234
    static func extractLast4(from text: String) -> String? {
        let patterns = [
            "[（(【\\[]\\s*(\\d{4})\\s*[）)】\\]]",
            "尾号\\s*(\\d{4})",
            "卡号[^0-9]{0,4}(\\d{4})\\b",
            "\\*{2,}\\s*(\\d{4})"
        ]
        let ns = text as NSString
        for pattern in patterns {
            guard let re = try? NSRegularExpression(pattern: pattern) else { continue }
            let range = NSRange(location: 0, length: ns.length)
            guard let match = re.firstMatch(in: text, options: [], range: range),
                  match.numberOfRanges >= 2 else { continue }
            let captured = ns.substring(with: match.range(at: 1))
            if captured.count == 4 { return captured }
        }
        // 「支付宝余额宝」这类没有卡号；单独 4 位数字也不要乱认（可能是金额），所以只认带括号的
        return nil
    }
}

// MARK: - 月度统计聚合

/// 一行月度统计：某张卡 / 花呗 / 零钱这个月花了多少。
struct PaymentMethodAggregate: Identifiable {
    let key: String
    let title: String
    let emoji: String
    let tool: PaymentTool?
    /// 只有「零钱 / 余额」这种按平台分组出来的行才带平台，用来画 App 徽标。
    /// 信用卡行的 key 是 `credit|1234`，微信和支付宝共用一张卡，这里给不出唯一平台。
    var platform: PaymentPlatform? = nil
    var amount: Double = 0
    var count: Int = 0
    /// 同一张卡可能微信付过、支付宝也付过，这里记下各平台分别花了多少
    var platformAmounts: [String: Double] = [:]
    var id: String { key }

    /// 副标题里的平台拆分，例如「微信 320.00 · 支付宝 180.00」。
    /// 只有一个平台时不显示——卡本身已经说明了。
    var platformBreakdownText: String? {
        guard platformAmounts.count > 1 else { return nil }
        return platformAmounts
            .sorted { $0.value > $1.value }
            .map { "\($0.key) \(String(format: "%.2f", $0.value))" }
            .joined(separator: " · ")
    }
}

/// 把一批支出按付款方式归组。
/// 抽成纯函数是为了能脱离 CoreData 测试——去年这地方就因为「同一张卡分两个平台」算重过一次。
enum PaymentMethodAggregator {
    struct Entry {
        let amount: Double
        let fundAccountKey: String?

        init(amount: Double, fundAccountKey: String?) {
            self.amount = amount
            self.fundAccountKey = fundAccountKey
        }
    }

    /// - Parameter cardNames: 尾号 → 卡名，用来把 `credit|1234` 显示成「招行信用卡(1234)」
    static func aggregate(_ entries: [Entry], cardNames: [String: String] = [:]) -> [PaymentMethodAggregate] {
        var map: [String: PaymentMethodAggregate] = [:]

        for entry in entries where entry.amount > 0 {
            let method = PaymentMethod.fromStorage(entry.fundAccountKey)
            let key = method?.groupKey ?? "unset"
            let title = method.map { $0.groupTitle(cardName: $0.last4.flatMap { cardNames[$0] }) } ?? "未记录付款方式"
            let emoji = method?.emoji ?? "❓"

            var row = map[key] ?? PaymentMethodAggregate(
                key: key,
                title: title,
                emoji: emoji,
                tool: method?.tool,
                platform: method.flatMap { $0.tool == .balance ? $0.platform : nil }
            )
            row.amount += entry.amount
            row.count += 1
            if let method {
                let platformName = method.platform.displayName
                row.platformAmounts[platformName, default: 0] += entry.amount
            }
            map[key] = row
        }

        return map.values.sorted { lhs, rhs in
            if abs(lhs.amount - rhs.amount) < 0.005 {
                return lhs.title < rhs.title
            }
            return lhs.amount > rhs.amount
        }
    }
}

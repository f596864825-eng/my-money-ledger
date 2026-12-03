import Foundation

enum BillSource: String, Codable, CaseIterable {
    case unknown
    case wechatPay
    case alipay
    case meituan
    case eleme
    case pdd
    case jd
    case taobao
    case douyin
    case didi

    var displayName: String {
        switch self {
        case .unknown: return "未知"
        case .wechatPay: return "微信支付"
        case .alipay: return "支付宝"
        case .meituan: return "美团"
        case .eleme: return "饿了么"
        case .pdd: return "拼多多"
        case .jd: return "京东"
        case .taobao: return "淘宝"
        case .douyin: return "抖音"
        case .didi: return "滴滴出行"
        }
    }

    var emoji: String {
        switch self {
        case .unknown: return "📄"
        case .wechatPay: return "💚"
        case .alipay: return "💙"
        case .meituan: return "🟡"
        case .eleme: return "🔵"
        case .pdd: return "🔴"
        case .jd: return "🐶"
        case .taobao: return "🧡"
        case .douyin: return "🎵"
        case .didi: return "🚗"
        }
    }

    /// 微信的付款证据。
    ///
    /// 为什么不用「命中一个词就返回」：微信的账单详情页很多版本**根本不印「微信支付」四个字**，
    /// 只有「账单详情」标题加「支付时间 / 交易单号 / 商户全称」，付款方式一栏可能只写
    /// 「招商银行储蓄卡(1234)」。老逻辑这时判不出来，走通用解析、付款方式留空，
    /// 界面继续显示上一次记住的默认值，看起来就像「微信的账被认成了支付宝」。
    /// 所以改成按证据打分，谁的证据强就是谁。
    private static let wechatEvidence: [(keyword: String, weight: Int)] = [
        ("微信支付凭证", 6),
        ("微信支付", 6),
        ("微信转账", 5),
        ("财付通", 5),
        ("微信红包", 4),
        ("零钱通", 4),
        ("对方已收钱", 3),
        ("转账单号", 3),
        ("零钱", 3),
        ("微信", 3),
        ("交易单号", 2),
        ("商户单号", 2),
        ("支付时间", 2),
        ("商户全称", 2),
        ("转账说明", 2)
    ]

    /// 支付宝的付款证据。注意「交易成功」不能算——微信也写「支付成功」，区分度太低。
    private static let alipayEvidence: [(keyword: String, weight: Int)] = [
        ("支付宝转账", 6),
        ("支付宝支付", 6),
        ("支付宝", 5),
        ("花呗", 4),
        ("余额宝", 4),
        ("借呗", 3),
        ("芝麻信用", 3),
        ("商家订单号", 3),
        ("商品说明", 2),
        ("付款时间", 2),
        ("蚂蚁", 2),
        ("创建时间", 1)
    ]

    /// 电商平台自己的订单页。优先级低于微信/支付宝——微信里付款给美团，
    /// 钱是从微信出去的，来源仍然是微信。
    private static let merchantKeywordMap: [(keywords: [String], source: BillSource)] = [
        (["美团外卖", "美团"], .meituan),
        (["饿了么"], .eleme),
        (["拼多多"], .pdd),
        (["京东"], .jd),
        (["淘宝"], .taobao),
        (["抖音支付", "抖音"], .douyin),
        (["滴滴出行", "滴滴打车", "滴滴"], .didi)
    ]

    /// 判定门槛：证据分达到这个数才定案，否则宁可不猜。
    private static let evidenceThreshold = 3

    static func detect(from text: String) -> BillSource {
        let normalized = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty else { return .unknown }

        var wechat = score(wechatEvidence, in: normalized)
        var alipay = score(alipayEvidence, in: normalized)

        // 单号结构是最硬的证据，比任何文案都可靠：
        // 微信的交易单号是 420000 开头、转账单号是 100005 开头（长度 18~24 位不等）；
        // 支付宝的订单号 / 交易号固定 28 位，且以年份开头。
        if hasPattern("(?<![0-9])(420000|100005)[0-9]{10,22}(?![0-9])", in: normalized) { wechat += 3 }
        if hasPattern("(?<![0-9])20[0-9]{26}(?![0-9])", in: normalized) { alipay += 3 }

        if max(wechat, alipay) >= evidenceThreshold {
            if wechat == alipay {
                // 真的打平就看谁先出现——页面标题永远在最上面
                let wechatIndex = firstMatchIndex(wechatEvidence, in: normalized)
                let alipayIndex = firstMatchIndex(alipayEvidence, in: normalized)
                return wechatIndex <= alipayIndex ? .wechatPay : .alipay
            }
            return wechat > alipay ? .wechatPay : .alipay
        }

        for entry in merchantKeywordMap {
            for keyword in entry.keywords where normalized.contains(keyword) {
                return entry.source
            }
        }
        return .unknown
    }

    private static func score(_ table: [(keyword: String, weight: Int)], in text: String) -> Int {
        table.reduce(0) { $0 + (text.contains($1.keyword) ? $1.weight : 0) }
    }

    private static func firstMatchIndex(_ table: [(keyword: String, weight: Int)], in text: String) -> Int {
        table.compactMap { item -> Int? in
            guard let range = text.range(of: item.keyword) else { return nil }
            return text.distance(from: text.startIndex, to: range.lowerBound)
        }
        .min() ?? Int.max
    }

    /// 是否含某段符合正则的文本（单号这类结构性证据）。
    private static func hasPattern(_ pattern: String, in text: String) -> Bool {
        text.range(of: pattern, options: .regularExpression) != nil
    }

    /// 这个账单来源对应哪个付款平台（电商平台返回 nil，钱从哪儿出还得另看）。
    var paymentPlatform: PaymentPlatform? {
        switch self {
        case .wechatPay: return .wechat
        case .alipay: return .alipay
        default: return nil
        }
    }

    /// Infer a fund account key from the detected bill source.
    ///
    /// 平台由来源先定死，再看文本里的口袋线索。老写法是「先看花呗」——
    /// 微信转账备注里写一句「还你花呗」，整笔就被归到支付宝了。
    static func inferFundAccount(from source: BillSource, rawText: String? = nil) -> String? {
        let text = rawText ?? ""

        switch source {
        case .wechatPay:
            // 微信里不存在花呗，「花呗」只可能是别人写的话，落回零钱
            if text.contains("信用卡") || text.contains("贷记卡") {
                return PaymentMethod(platform: .wechat, tool: .credit).storageKey
            }
            if text.contains("借记卡") || text.contains("储蓄卡") || text.contains("银行卡") {
                return PaymentMethod(platform: .wechat, tool: .debit).storageKey
            }
            return PaymentMethod(platform: .wechat, tool: .balance).storageKey

        case .alipay:
            if text.contains("花呗") || text.contains("信用购") {
                return PaymentMethod(platform: .alipay, tool: .huabei).storageKey
            }
            if text.contains("信用卡") || text.contains("贷记卡") {
                return PaymentMethod(platform: .alipay, tool: .credit).storageKey
            }
            if text.contains("借记卡") || text.contains("储蓄卡") || text.contains("银行卡") {
                return PaymentMethod(platform: .alipay, tool: .debit).storageKey
            }
            return PaymentMethod(platform: .alipay, tool: .balance).storageKey

        default:
            // 来源不确定时只能靠文本线索，这时「花呗」才可靠（只有支付宝有）
            if text.contains("花呗") { return "huabei" }
            if text.contains("信用卡") { return "credit" }
            if text.contains("借记卡") || text.contains("储蓄卡") || text.contains("银行卡") { return "debit" }
            if text.contains("零钱") || text.contains("零钱通") { return "wechat" }
            if text.contains("余额宝") { return "alipay" }
            return nil
        }
    }
}

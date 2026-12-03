import Foundation

struct FundAccount: Identifiable, Hashable {
    let key: String
    let name: String
    let emoji: String

    var id: String { key }

    static let all: [FundAccount] = [
        FundAccount(key: "cash", name: "现金", emoji: "💵"),
        FundAccount(key: "wechat", name: "微信", emoji: "💚"),
        FundAccount(key: "alipay", name: "支付宝", emoji: "💙"),
        FundAccount(key: "debit", name: "储蓄卡", emoji: "🏦"),
        FundAccount(key: "credit", name: "信用卡", emoji: "💳"),
        FundAccount(key: "huabei", name: "花呗", emoji: "🌸"),
    ]

    static func find(key: String) -> FundAccount? {
        if let legacy = all.first(where: { $0.key == key }) {
            return legacy
        }
        // 组合写法（wechat|credit|1234）：解析成「微信·招行信用卡(1234)」，
        // 这样所有老的展示位不用改代码就能显示新的付款方式。
        guard let method = PaymentMethod.fromStorage(key) else { return nil }
        return FundAccount(key: key, name: method.resolvedTitle(), emoji: method.emoji)
    }

    /// 展示用名字；解析不出来时原样返回，绝不显示成空白。
    static func displayName(forKey key: String?) -> String? {
        guard let key, !key.isEmpty else { return nil }
        if let found = find(key: key) { return found.name }
        return key
    }
}

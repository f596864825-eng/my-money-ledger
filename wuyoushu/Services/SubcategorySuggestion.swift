import Foundation

/// 按当前时间给二级分类一个默认值。
///
/// 记账最高频的场景是「刚吃完就记一笔」，这时候「餐饮 → 午餐」几乎不需要犹豫。
/// 所以选中餐饮时直接预选对应时段，用户确认就行；猜错了点一下「全部」或别的二级即可。
///
/// 只认各分类里**真实存在**的二级 key，别的分类（交通、居住…）根本不会命中，
/// 不会出现「住居住宅选成晚餐」这种乱猜。
enum SubcategorySuggestion {

    /// 时间段 → 候选二级（先按 key 精确匹配，再按名字包含匹配）
    private struct Slot {
        let hours: Range<Int>
        let keys: [String]
        let names: [String]
    }

    private static let slots: [Slot] = [
        Slot(hours: 5..<10, keys: ["breakfast"], names: ["早餐"]),
        Slot(hours: 10..<15, keys: ["lunch"], names: ["午餐", "午饭"]),
        Slot(hours: 15..<17, keys: ["coffee", "drink"], names: ["咖啡", "饮品", "下午茶"]),
        Slot(hours: 17..<21, keys: ["dinner"], names: ["晚餐", "晚饭"]),
        Slot(hours: 21..<24, keys: ["midnight"], names: ["夜宵", "宵夜"]),
        Slot(hours: 0..<5, keys: ["midnight"], names: ["夜宵", "宵夜"])
    ]

    /// 返回建议的二级 key；这个分类没有对应时段的二级时返回 nil。
    static func suggest(
        for category: BookkeepingCategory,
        at date: Date = Date(),
        calendar: Calendar = .current
    ) -> String? {
        guard !category.subcategories.isEmpty else { return nil }
        let hour = calendar.component(.hour, from: date)
        guard let slot = slots.first(where: { $0.hours.contains(hour) }) else { return nil }

        // 1) key 精确命中
        for key in slot.keys where category.subcategories.contains(where: { $0.key == key }) {
            return key
        }
        // 2) 用户改过名字的，按名字包含匹配
        for name in slot.names {
            if let sub = category.subcategories.first(where: { $0.localizedName.contains(name) }) {
                return sub.key
            }
        }
        return nil
    }

    static func suggest(forKey key: String, at date: Date = Date()) -> String? {
        guard let category = BookkeepingCategory.find(key: key) else { return nil }
        return suggest(for: category, at: date)
    }
}

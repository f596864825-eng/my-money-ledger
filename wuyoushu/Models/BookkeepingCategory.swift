import SwiftUI

struct BookkeepingSubcategory: Identifiable, Hashable {
    let key: String
    let name: String
    let emoji: String

    var id: String { key }

    var localizedName: String {
        // 二级分类同样只改显示层
        if let override = CategoryPreferencesStore.shared.displayName(for: key) {
            return override
        }
        return L10n.tr(name)
    }
}

struct BookkeepingCategory: Identifiable, Hashable {
    let key: String
    let name: String
    let emoji: String
    let colorHex: String
    let subcategories: [BookkeepingSubcategory]

    var id: String { key }

    var color: Color {
        Color(hex: colorHex)
    }

    var localizedName: String {
        L10n.tr(name)
    }

    // MARK: - Expense Categories

    static let expenseCategories: [BookkeepingCategory] = [
        BookkeepingCategory(
            key: "dining", name: "餐饮", emoji: "🍽️", colorHex: "FFF8E1",
            subcategories: [
                BookkeepingSubcategory(key: "breakfast", name: "早餐", emoji: "🥐"),
                BookkeepingSubcategory(key: "lunch", name: "午餐", emoji: "🍱"),
                BookkeepingSubcategory(key: "dinner", name: "晚餐", emoji: "🍲"),
                BookkeepingSubcategory(key: "midnight", name: "夜宵", emoji: "🍜"),
                BookkeepingSubcategory(key: "takeout", name: "外卖", emoji: "🛵"),
                BookkeepingSubcategory(key: "snack", name: "零食", emoji: "🍫"),
                BookkeepingSubcategory(key: "fruit", name: "水果", emoji: "🍎"),
                BookkeepingSubcategory(key: "drink", name: "饮品", emoji: "🧋"),
                BookkeepingSubcategory(key: "coffee", name: "咖啡", emoji: "☕️"),
                BookkeepingSubcategory(key: "grocery", name: "买菜", emoji: "🥬"),
                BookkeepingSubcategory(key: "gathering", name: "聚餐", emoji: "🎉"),
                BookkeepingSubcategory(key: "tobacco", name: "烟酒", emoji: "🚬")
            ]
        ),
        BookkeepingCategory(
            key: "transport", name: "交通", emoji: "🚗", colorHex: "E3F2FD",
            subcategories: [
                BookkeepingSubcategory(key: "bus", name: "公交", emoji: "🚌"),
                BookkeepingSubcategory(key: "metro", name: "地铁", emoji: "🚇"),
                BookkeepingSubcategory(key: "taxi", name: "打车", emoji: "🚕"),
                BookkeepingSubcategory(key: "bicycle", name: "单车", emoji: "🚲"),
                BookkeepingSubcategory(key: "gas", name: "加油", emoji: "⛽️"),
                BookkeepingSubcategory(key: "parking", name: "停车", emoji: "🅿️"),
                BookkeepingSubcategory(key: "toll", name: "过路费", emoji: "🛣️"),
                BookkeepingSubcategory(key: "wash", name: "洗车", emoji: "🧽"),
                BookkeepingSubcategory(key: "maintain", name: "保养", emoji: "🔧"),
                BookkeepingSubcategory(key: "train", name: "火车", emoji: "🚄"),
                BookkeepingSubcategory(key: "flight", name: "飞机", emoji: "✈️"),
                BookkeepingSubcategory(key: "ship", name: "轮船", emoji: "🚢")
            ]
        ),
        BookkeepingCategory(
            key: "shopping", name: "购物", emoji: "🛍️", colorHex: "FCE4EC",
            subcategories: [
                BookkeepingSubcategory(key: "clothes", name: "衣服", emoji: "👕"),
                BookkeepingSubcategory(key: "shoes", name: "鞋帽", emoji: "👟"),
                BookkeepingSubcategory(key: "bag", name: "包包", emoji: "👜"),
                BookkeepingSubcategory(key: "cosmetics", name: "美妆护肤", emoji: "💄"),
                BookkeepingSubcategory(key: "jewelry", name: "首饰", emoji: "💍"),
                BookkeepingSubcategory(key: "digital", name: "数码", emoji: "📱"),
                BookkeepingSubcategory(key: "appliance", name: "家电", emoji: "🔌"),
                BookkeepingSubcategory(key: "furniture", name: "家具", emoji: "🛋️"),
                BookkeepingSubcategory(key: "daily", name: "日用品", emoji: "🧴"),
                BookkeepingSubcategory(key: "baby", name: "母婴", emoji: "🍼"),
                BookkeepingSubcategory(key: "shop_books", name: "图书", emoji: "📖"),
                BookkeepingSubcategory(key: "home", name: "家居", emoji: "🏠")
            ]
        ),
        BookkeepingCategory(
            key: "entertainment", name: "娱乐", emoji: "🎮", colorHex: "F3E5F5",
            subcategories: [
                BookkeepingSubcategory(key: "movie", name: "电影", emoji: "🎬"),
                BookkeepingSubcategory(key: "game", name: "游戏", emoji: "🎮"),
                BookkeepingSubcategory(key: "ktv", name: "KTV", emoji: "🎤"),
                BookkeepingSubcategory(key: "music", name: "音乐", emoji: "🎵"),
                BookkeepingSubcategory(key: "sport", name: "运动", emoji: "⚽️"),
                BookkeepingSubcategory(key: "travel", name: "旅行", emoji: "🏖️"),
                BookkeepingSubcategory(key: "show", name: "演出", emoji: "🎭"),
                BookkeepingSubcategory(key: "bar", name: "酒吧", emoji: "🍻"),
                BookkeepingSubcategory(key: "membership", name: "会员订阅", emoji: "📺"),
                BookkeepingSubcategory(key: "toy", name: "玩具", emoji: "🧸")
            ]
        ),
        BookkeepingCategory(
            key: "housing", name: "居住", emoji: "🏠", colorHex: "E8F5E9",
            subcategories: [
                BookkeepingSubcategory(key: "rent", name: "房租", emoji: "🔑"),
                BookkeepingSubcategory(key: "mortgage", name: "房贷", emoji: "🏦"),
                BookkeepingSubcategory(key: "property", name: "物业", emoji: "🏢"),
                BookkeepingSubcategory(key: "utility", name: "水电", emoji: "💡"),
                BookkeepingSubcategory(key: "gasbill", name: "燃气费", emoji: "🔥"),
                BookkeepingSubcategory(key: "heating", name: "取暖费", emoji: "♨️"),
                BookkeepingSubcategory(key: "internet", name: "网费", emoji: "📶"),
                BookkeepingSubcategory(key: "repair", name: "维修", emoji: "🔧")
            ]
        ),
        BookkeepingCategory(
            key: "medical", name: "医疗", emoji: "🏥", colorHex: "FFEBEE",
            subcategories: [
                BookkeepingSubcategory(key: "clinic", name: "门诊", emoji: "🏥"),
                BookkeepingSubcategory(key: "medicine", name: "药品", emoji: "💊"),
                BookkeepingSubcategory(key: "hospital", name: "住院", emoji: "🛏️"),
                BookkeepingSubcategory(key: "checkup", name: "体检", emoji: "🩺"),
                BookkeepingSubcategory(key: "dental", name: "牙科", emoji: "🦷"),
                BookkeepingSubcategory(key: "eye", name: "眼科", emoji: "👁️"),
                BookkeepingSubcategory(key: "health", name: "保健品", emoji: "💪")
            ]
        ),
        BookkeepingCategory(
            key: "education", name: "教育", emoji: "📚", colorHex: "E0F2F1",
            subcategories: [
                BookkeepingSubcategory(key: "tuition", name: "学费", emoji: "🎓"),
                BookkeepingSubcategory(key: "course", name: "课程", emoji: "📘"),
                BookkeepingSubcategory(key: "training", name: "培训", emoji: "📝"),
                BookkeepingSubcategory(key: "books", name: "书籍", emoji: "📚"),
                BookkeepingSubcategory(key: "stationery", name: "文具", emoji: "✏️"),
                BookkeepingSubcategory(key: "exam", name: "考试", emoji: "📋"),
                BookkeepingSubcategory(key: "online", name: "网课", emoji: "💻")
            ]
        ),
        BookkeepingCategory(
            key: "social", name: "人情", emoji: "🎁", colorHex: "FFF3E0",
            subcategories: [
                BookkeepingSubcategory(key: "redpacket", name: "红包", emoji: "🧧"),
                BookkeepingSubcategory(key: "gift", name: "礼物", emoji: "🎁"),
                BookkeepingSubcategory(key: "treat", name: "请客", emoji: "🍽️"),
                BookkeepingSubcategory(key: "wedding", name: "婚礼", emoji: "💒"),
                BookkeepingSubcategory(key: "elders", name: "孝敬长辈", emoji: "👴"),
                BookkeepingSubcategory(key: "charity", name: "慈善", emoji: "❤️")
            ]
        ),
        BookkeepingCategory(
            key: "transfer", name: "转账", emoji: "💸", colorHex: "E0F7FA",
            subcategories: [
                BookkeepingSubcategory(key: "wechat", name: "微信", emoji: "💸"),
                BookkeepingSubcategory(key: "alipay", name: "支付宝", emoji: "💰"),
                BookkeepingSubcategory(key: "bank", name: "银行", emoji: "🏦"),
                BookkeepingSubcategory(key: "cash", name: "现金", emoji: "💵"),
                BookkeepingSubcategory(key: "repay", name: "还信用卡", emoji: "💳"),
                BookkeepingSubcategory(key: "fee", name: "手续费", emoji: "🧾")
            ]
        ),
        BookkeepingCategory(
            key: "other", name: "其他", emoji: "📦", colorHex: "F5F5F5",
            subcategories: [
                BookkeepingSubcategory(key: "misc", name: "杂费", emoji: "📦"),
                BookkeepingSubcategory(key: "lost", name: "丢失", emoji: "💸"),
                BookkeepingSubcategory(key: "fine", name: "罚款", emoji: "⚠️"),
                BookkeepingSubcategory(key: "accident", name: "意外", emoji: "🩹")
            ]
        ),
        BookkeepingCategory(
            key: "homelife", name: "居家生活", emoji: "🏡", colorHex: "F1F8E9",
            subcategories: [
                BookkeepingSubcategory(key: "housekeeping", name: "家政", emoji: "🧹"),
                BookkeepingSubcategory(key: "cleaning", name: "保洁", emoji: "🧼"),
                BookkeepingSubcategory(key: "express", name: "快递", emoji: "📦"),
                BookkeepingSubcategory(key: "phonebill", name: "话费", emoji: "📱"),
                BookkeepingSubcategory(key: "pet", name: "宠物", emoji: "🐾"),
                BookkeepingSubcategory(key: "consumable", name: "日用耗材", emoji: "🧻"),
                BookkeepingSubcategory(key: "flower", name: "绿植鲜花", emoji: "🌿")
            ]
        ),
    ]

    // MARK: - Income Categories

    static let incomeCategories: [BookkeepingCategory] = [
        BookkeepingCategory(key: "salary", name: "工资", emoji: "💰", colorHex: "FFF8E1", subcategories: []),
        BookkeepingCategory(key: "parttime", name: "兼职", emoji: "💼", colorHex: "E3F2FD", subcategories: []),
        BookkeepingCategory(key: "investment", name: "理财收益", emoji: "📈", colorHex: "E8F5E9", subcategories: []),
        BookkeepingCategory(key: "redpacket_income", name: "红包", emoji: "🧧", colorHex: "FCE4EC", subcategories: []),
        BookkeepingCategory(key: "refund", name: "退款", emoji: "🔄", colorHex: "E0F2F1", subcategories: []),
        BookkeepingCategory(key: "other_income", name: "其他收入", emoji: "💎", colorHex: "F3E5F5", subcategories: [])
    ]

    // MARK: - Lookup

    private static var allExpenseMap: [String: BookkeepingCategory] = {
        var map = [String: BookkeepingCategory]()
        for cat in expenseCategories {
            map[cat.key] = cat
            for sub in cat.subcategories {
                map[sub.key] = cat
            }
        }
        return map
    }()

    private static var allIncomeMap: [String: BookkeepingCategory] = {
        var map = [String: BookkeepingCategory]()
        for cat in incomeCategories {
            map[cat.key] = cat
        }
        return map
    }()

    static func find(key: String) -> BookkeepingCategory? {
        if let custom = CustomCategoryStore.shared.find(key: key) {
            return custom.toBookkeepingCategory()
        }
        if let parent = allExpenseMap[key] ?? allIncomeMap[key] {
            return parent
        }
        // 用户自己加的二级分类，归到它的一级分类下
        if let sub = CategoryPreferencesStore.shared.customSubcategories.first(where: { $0.key == key }) {
            return allExpenseMap[sub.parentKey] ?? allIncomeMap[sub.parentKey]
        }
        // 分类被删了，但它名下的历史记录还挂着旧 key：显示成「其他」，
        // 不能把 custom_<uuid> 这种内部编号甩到账单上。
        if key.hasPrefix("custom_") {
            return allExpenseMap["other"]
        }
        return nil
    }

    static func findSubcategory(key: String) -> BookkeepingSubcategory? {
        for cat in expenseCategories {
            if let sub = cat.subcategories.first(where: { $0.key == key }) {
                return sub
            }
        }
        if let extra = CategoryPreferencesStore.shared.customSubcategories.first(where: { $0.key == key }) {
            return BookkeepingSubcategory(key: extra.key, name: extra.name, emoji: extra.emoji)
        }
        return nil
    }
}

/// 分类树：把内置分类、自定义分类、用户加的二级分类、以及排序/隐藏规则合并成一份
/// 可以直接拿来渲染的列表。所有选择器和统计入口都应该走这里，而不是直接读
/// `BookkeepingCategory.expenseCategories` —— 后者是不带用户偏好的原始数据。
enum CategoryTree {

    private static var store: CategoryPreferencesStore { .shared }

    /// 选择器用：已隐藏的不要。
    static func categories(isIncome: Bool) -> [BookkeepingCategory] {
        allCategories(isIncome: isIncome).filter { !store.isHidden($0.key) }
    }

    /// 管理页用：含隐藏项，否则隐藏了就再也找不到开关了。
    static func allCategories(isIncome: Bool) -> [BookkeepingCategory] {
        var base = isIncome ? BookkeepingCategory.incomeCategories : BookkeepingCategory.expenseCategories

        for custom in CustomCategoryStore.shared.categories where custom.isIncome == isIncome {
            let key = custom.categoryKey
            if !base.contains(where: { $0.key == key }) {
                base.append(custom.toBookkeepingCategory())
            }
        }

        // 先按原始顺序记住位置，作为没设过顺序的兜底，保证排序稳定
        var indexed: [(Int, BookkeepingCategory)] = base.enumerated().map { ($0.offset, $0.element) }

        indexed = indexed.map { pair in
            let (index, category) = pair
            return (index, categoryWithResolvedSubcategories(category))
        }

        indexed.sort { lhs, rhs in
            let lo = store.order(of: lhs.1.key) ?? lhs.0
            let ro = store.order(of: rhs.1.key) ?? rhs.0
            if lo != ro { return lo < ro }
            return lhs.0 < rhs.0
        }

        return indexed.map { $0.1 }
    }

    /// 某个分类下可选的二级分类（已过滤隐藏、已排序）。
    static func subcategories(of category: BookkeepingCategory) -> [BookkeepingSubcategory] {
        categoryWithResolvedSubcategories(category).subcategories
    }

    static func subcategories(ofKey key: String) -> [BookkeepingSubcategory] {
        guard let category = BookkeepingCategory.find(key: key) else { return [] }
        return subcategories(of: category)
    }

    private static func categoryWithResolvedSubcategories(_ category: BookkeepingCategory) -> BookkeepingCategory {
        var subs = category.subcategories

        for extra in store.subcategories(parentKey: category.key) {
            if !subs.contains(where: { $0.key == extra.key }) {
                subs.append(BookkeepingSubcategory(key: extra.key, name: extra.name, emoji: extra.emoji))
            }
        }

        // 稳定排序：设过顺序的按顺序，没设过的排在后面并保持原顺序
        var indexed = subs.enumerated().map { ($0.offset, $0.element) }
        indexed.sort { lhs, rhs in
            let lo = store.order(of: lhs.1.key) ?? (1000 + lhs.0)
            let ro = store.order(of: rhs.1.key) ?? (1000 + rhs.0)
            return lo < ro
        }

        let visible = indexed
            .map { $0.1 }
            .filter { !store.isHidden($0.key) }

        return BookkeepingCategory(
            key: category.key,
            name: category.name,
            emoji: category.emoji,
            colorHex: category.colorHex,
            subcategories: visible
        )
    }
}

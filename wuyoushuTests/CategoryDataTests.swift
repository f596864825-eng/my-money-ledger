import XCTest
@testable import AssetLife

/// 分类字典本身的一致性检查。
///
/// 这些断言都是在防同一类事故：`allExpenseMap` 的 key 是「一级 key + 所有二级 key」拼起来的，
/// 一旦两个一级分类用了同一个二级 key，后写入的会把前面的覆盖掉 ——
/// 表现是「午餐」突然变成别的分类的子项，或者点进去二级是空的，而且很难查。
final class CategoryDataTests: XCTestCase {

    func test_expense_categories_match_expected_set() {
        let keys = BookkeepingCategory.expenseCategories.map { $0.key }
        XCTAssertEqual(
            keys,
            ["dining", "transport", "shopping", "entertainment", "housing",
             "medical", "education", "social", "transfer", "other", "homelife"]
        )
    }

    func test_homelife_category_exists_with_subcategories() {
        let homelife = BookkeepingCategory.find(key: "homelife")
        XCTAssertEqual(homelife?.name, "居家生活")
        XCTAssertFalse(homelife?.subcategories.isEmpty ?? true)

        let subKeys = homelife?.subcategories.map { $0.key } ?? []
        XCTAssertTrue(subKeys.contains("express"))
        XCTAssertTrue(subKeys.contains("phonebill"))
    }

    func test_top_level_keys_are_unique() {
        let keys = (BookkeepingCategory.expenseCategories + BookkeepingCategory.incomeCategories).map { $0.key }
        XCTAssertEqual(keys.count, Set(keys).count)
    }

    /// 二级 key 必须全局唯一，否则 `find(key:)` 会归错一级分类。
    func test_subcategory_keys_are_globally_unique() {
        var keys: [String] = []
        for category in BookkeepingCategory.expenseCategories {
            keys.append(contentsOf: category.subcategories.map { $0.key })
        }
        let duplicates = Dictionary(grouping: keys, by: { $0 }).filter { $0.value.count > 1 }.keys
        XCTAssertTrue(duplicates.isEmpty, "重复的二级 key：\(duplicates)")
    }

    /// 每个二级 key 都要能找到它的一级分类，否则账单显示会掉进「未分类」。
    func test_every_subcategory_resolves_to_its_parent() {
        for category in BookkeepingCategory.expenseCategories {
            for sub in category.subcategories {
                XCTAssertEqual(BookkeepingCategory.find(key: sub.key)?.key, category.key,
                               "\(sub.key) 应该归属 \(category.key)")
            }
        }
    }

    /// 一级和二级都要有能画出来的线条图标，否则界面上会出现空白。
    func test_core_categories_have_line_icons() {
        let sample = ["dining", "transport", "shopping", "homelife", "breakfast", "express", "phonebill"]
        for key in sample {
            XCTAssertNotNil(CategoryIconCatalog.defaultSymbol(for: key), "\(key) 缺少线条图标")
        }
    }

    /// 每个一级分类的二级数量要够用，只有一两个的话用户还得自己加。
    func test_each_expense_category_has_enough_subcategories() {
        for category in BookkeepingCategory.expenseCategories {
            XCTAssertGreaterThanOrEqual(category.subcategories.count, 4, "\(category.localizedName) 二级分类太少")
        }
    }

    // MARK: - 截图识别落到「居家生活」

    func test_guesser_maps_home_life_keywords() {
        XCTAssertEqual(CategoryGuesser.guess(text: "话费充值 50 元", merchant: nil, isIncome: false), "homelife")
        XCTAssertEqual(CategoryGuesser.guess(text: "顺丰速运 到付 22", merchant: nil, isIncome: false), "homelife")
        XCTAssertEqual(CategoryGuesser.guess(text: "家政保洁 4 小时", merchant: nil, isIncome: false), "homelife")
    }

    // MARK: - 二级按时间预选

    private func date(hour: Int, minute: Int = 0) -> Date {
        var components = DateComponents()
        components.year = 2026
        components.month = 6
        components.day = 1
        components.hour = hour
        components.minute = minute
        return Calendar.current.date(from: components)!
    }

    func test_subcategory_suggestion_follows_meal_time() {
        let dining = BookkeepingCategory.find(key: "dining")!
        XCTAssertEqual(SubcategorySuggestion.suggest(for: dining, at: date(hour: 8)), "breakfast")
        XCTAssertEqual(SubcategorySuggestion.suggest(for: dining, at: date(hour: 12)), "lunch")
        XCTAssertEqual(SubcategorySuggestion.suggest(for: dining, at: date(hour: 19)), "dinner")
        XCTAssertEqual(SubcategorySuggestion.suggest(for: dining, at: date(hour: 23)), "midnight")
    }

    /// 没有时段性二级的分类不能被乱猜。
    func test_subcategory_suggestion_skips_categories_without_matching_sub() {
        let transport = BookkeepingCategory.find(key: "transport")!
        XCTAssertNil(SubcategorySuggestion.suggest(for: transport, at: date(hour: 12)))

        let other = BookkeepingCategory.find(key: "other")!
        XCTAssertNil(SubcategorySuggestion.suggest(for: other, at: date(hour: 12)))
    }

    /// 房租仍然归居住，不能被「居家生活」抢走。
    func test_rent_still_maps_to_housing() {
        XCTAssertEqual(CategoryGuesser.guess(text: "房租 3500", merchant: nil, isIncome: false), "housing")
    }
}

import XCTest
import UIKit
@testable import AssetLife

final class CategoryPreferencesTests: XCTestCase {

    private var defaults: UserDefaults!
    private var suiteName: String!

    override func setUp() {
        super.setUp()
        suiteName = "CategoryPreferencesTests-" + UUID().uuidString
        defaults = UserDefaults(suiteName: suiteName)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        defaults = nil
        suiteName = nil
        super.tearDown()
    }

    private func makeStore() -> CategoryPreferencesStore {
        CategoryPreferencesStore(defaults: defaults)
    }

    // MARK: - 排序

    /// 只改过名字、没排过序的分类不能因为 order 默认是 0 就跳到最前面。
    func test_order_is_nil_until_explicitly_set() {
        let store = makeStore()
        store.setDisplayName("吃饭", for: "dining")
        XCTAssertNil(store.order(of: "dining"))
    }

    func test_apply_order_writes_sequential_values() {
        let store = makeStore()
        store.applyOrder(["transport", "dining", "shopping"])
        XCTAssertEqual(store.order(of: "transport"), 0)
        XCTAssertEqual(store.order(of: "dining"), 1)
        XCTAssertEqual(store.order(of: "shopping"), 2)
    }

    func test_apply_order_survives_reload() {
        let store = makeStore()
        store.applyOrder(["shopping", "dining"])
        let reloaded = CategoryPreferencesStore(defaults: defaults)
        XCTAssertEqual(reloaded.order(of: "shopping"), 0)
        XCTAssertEqual(reloaded.order(of: "dining"), 1)
    }

    // MARK: - 隐藏

    func test_hidden_defaults_to_false() {
        let store = makeStore()
        XCTAssertFalse(store.isHidden("dining"))
    }

    func test_set_hidden_roundtrips() {
        let store = makeStore()
        store.setHidden(true, for: "social")
        XCTAssertTrue(store.isHidden("social"))
        XCTAssertTrue(CategoryPreferencesStore(defaults: defaults).isHidden("social"))
    }

    // MARK: - 改名

    func test_display_name_trims_and_clears() {
        let store = makeStore()
        store.setDisplayName("  吃饭  ", for: "dining")
        XCTAssertEqual(store.displayName(for: "dining"), "吃饭")

        store.setDisplayName("   ", for: "dining")
        XCTAssertNil(store.displayName(for: "dining"))
    }

    /// 改名只动显示层，key 不能变 —— 变了历史记录就找不到分类了。
    func test_rename_does_not_change_key() {
        let store = makeStore()
        store.setDisplayName("吃饭", for: "dining")
        XCTAssertNotNil(store.displayName(for: "dining"))
        XCTAssertEqual(BookkeepingCategory.find(key: "dining")?.key, "dining")
    }

    // MARK: - 图标优先级

    func test_symbol_and_image_are_mutually_exclusive() {
        let store = makeStore()
        store.setImageName("a.jpg", for: "dining")
        store.setIconSymbol("fork.knife", for: "dining")
        XCTAssertNil(store.imageName(for: "dining"))
        XCTAssertEqual(store.iconSymbol(for: "dining"), "fork.knife")

        store.setImageName("b.jpg", for: "dining")
        XCTAssertNil(store.iconSymbol(for: "dining"))
        XCTAssertEqual(store.imageName(for: "dining"), "b.jpg")
    }

    /// 没设过图标的分类要能拿到内置默认符号，否则内置分类换了图标体系也白换。
    func test_builtin_categories_have_default_symbols() {
        for key in ["dining", "transport", "shopping", "housing", "medical", "education", "social"] {
            XCTAssertNotNil(CategoryIconCatalog.defaultSymbol(for: key), "缺少默认图标: \(key)")
        }
    }

    func test_unknown_category_has_no_default_symbol() {
        XCTAssertNil(CategoryIconCatalog.defaultSymbol(for: "custom_not_exist"))
    }

    // MARK: - 图标库

    func test_library_is_not_empty_and_grouped() {
        XCTAssertGreaterThan(CategoryIconCatalog.available.count, 80)
        XCTAssertFalse(CategoryIconCatalog.groups.isEmpty)
        XCTAssertTrue(CategoryIconCatalog.groups.contains("餐饮"))
    }

    /// 库里每一个符号都必须在当前系统上画得出来，否则界面会出现空白格。
    func test_every_library_symbol_exists() {
        for icon in CategoryIconCatalog.available {
            XCTAssertNotNil(UIImage(systemName: icon.symbol), "符号不存在: \(icon.symbol)")
        }
    }

    func test_library_has_no_duplicate_symbols() {
        let symbols = CategoryIconCatalog.available.map { $0.symbol }
        XCTAssertEqual(symbols.count, Set(symbols).count)
    }

    func test_search_matches_chinese_title() {
        let results = CategoryIconCatalog.search("咖啡")
        XCTAssertTrue(results.contains { $0.symbol == "cup.and.saucer" })
    }

    func test_search_with_empty_keyword_returns_all() {
        XCTAssertEqual(CategoryIconCatalog.search("   ").count, CategoryIconCatalog.available.count)
    }

    // MARK: - 二级分类

    func test_add_subcategory_appends_in_order() {
        let store = makeStore()
        let first = store.addSubcategory(parentKey: "dining", name: "夜宵摊")
        let second = store.addSubcategory(parentKey: "dining", name: "下午茶")

        let subs = store.subcategories(parentKey: "dining")
        XCTAssertEqual(subs.map { $0.key }, [first, second])
        XCTAssertEqual(subs.first?.order, 0)
        XCTAssertEqual(subs.last?.order, 1)
    }

    func test_custom_subcategory_key_is_unique_and_prefixed() {
        let store = makeStore()
        let key = store.addSubcategory(parentKey: "transport", name: "充电")
        XCTAssertTrue(key.hasPrefix("sub_"))
    }

    func test_delete_subcategory_removes_its_preference() {
        let store = makeStore()
        let key = store.addSubcategory(parentKey: "dining", name: "夜宵摊")
        let id = String(key.dropFirst("sub_".count))
        store.setDisplayName("夜宵", for: key)

        store.deleteSubcategory(id: id)

        XCTAssertTrue(store.subcategories(parentKey: "dining").isEmpty)
        XCTAssertNil(store.displayName(for: key))
    }

    func test_sub_order_applies() {
        let store = makeStore()
        let a = store.addSubcategory(parentKey: "dining", name: "A")
        let b = store.addSubcategory(parentKey: "dining", name: "B")
        store.applySubOrder([b, a])

        let subs = store.subcategories(parentKey: "dining")
        XCTAssertEqual(subs.map { $0.key }, [b, a])
    }

    // MARK: - CategoryTree

    func test_tree_includes_custom_categories() {
        let store = CustomCategoryStore.shared
        let custom = CustomCategory(name: "自动化测试分类", emoji: "🧪", isIncome: false)
        store.add(custom)
        defer { _ = store.delete(custom) }

        let keys = CategoryTree.allCategories(isIncome: false).map { $0.key }
        XCTAssertTrue(keys.contains(custom.categoryKey), "自定义分类没有拼进分类树")
    }

    func test_tree_expense_contains_builtin_keys() {
        let keys = CategoryTree.allCategories(isIncome: false).map { $0.key }
        XCTAssertTrue(keys.contains("dining"))
        XCTAssertTrue(keys.contains("transport"))
        XCTAssertTrue(keys.contains("other"))
    }

    func test_tree_income_contains_builtin_keys() {
        let keys = CategoryTree.allCategories(isIncome: true).map { $0.key }
        XCTAssertTrue(keys.contains("salary"))
        XCTAssertTrue(keys.contains("other_income"))
    }

    /// 二级分类的 key 必须全局唯一，否则改名/隐藏会串到别的分类上。
    func test_subcategory_keys_are_unique() {
        var keys: [String] = []
        for category in CategoryTree.allCategories(isIncome: false) + CategoryTree.allCategories(isIncome: true) {
            keys.append(contentsOf: category.subcategories.map { $0.key })
        }
        XCTAssertEqual(keys.count, Set(keys).count, "存在重复的二级分类 key")
    }
}

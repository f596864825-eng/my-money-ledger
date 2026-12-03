import SwiftUI
import Combine

/// 一个分类的显示层偏好。key 既可以是内置分类 key（dining），也可以是自定义分类 key（custom_xxx）。
///
/// 刻意不改动 `categoryKey` 本身：历史记录全靠这个 key 找类目，
/// 一旦跟着改名一起变，旧账就全成无主数据了。
struct CategoryPreference: Codable, Hashable {
    var displayName: String?
    var iconSymbol: String?
    var imageName: String?
    /// 内置分类原本的 emoji 是写死的常量，用户想改就只能在这里覆盖。
    var emoji: String?
    var isHidden: Bool = false
    /// 没设过顺序就是 nil —— 不能用 0 兜底，否则改个名就会跳到列表最前面。
    var order: Int? = nil
}

/// 用户自己加的二级分类。
struct CustomSubcategory: Codable, Hashable, Identifiable {
    var id: String
    var parentKey: String
    var name: String
    var emoji: String
    var order: Int

    var key: String { "sub_\(id)" }
}

/// 分类的排序 / 隐藏 / 改名 / 换图标 / 二级分类扩展，统一存在这里。
final class CategoryPreferencesStore: ObservableObject {
    static let shared = CategoryPreferencesStore()

    @Published private(set) var preferences: [String: CategoryPreference] = [:]
    @Published private(set) var customSubcategories: [CustomSubcategory] = []

    private let defaults: UserDefaults
    private let storageKey = "category_preferences_v1"

    private struct Payload: Codable {
        var preferences: [String: CategoryPreference]
        var customSubcategories: [CustomSubcategory]
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        load()
    }

    // MARK: - 读

    func preference(for key: String) -> CategoryPreference {
        preferences[key] ?? CategoryPreference()
    }

    func displayName(for key: String) -> String? {
        guard let name = preferences[key]?.displayName else { return nil }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    func iconSymbol(for key: String) -> String? {
        preferences[key]?.iconSymbol
    }

    func emoji(for key: String) -> String? {
        preferences[key]?.emoji
    }

    func imageName(for key: String) -> String? {
        preferences[key]?.imageName
    }

    func isHidden(_ key: String) -> Bool {
        preferences[key]?.isHidden ?? false
    }

    func order(of key: String) -> Int? {
        preferences[key]?.order
    }

    func subcategories(parentKey: String) -> [CustomSubcategory] {
        // 排序以偏好里的 order 为准（拖动排序写的是它），
        // 没排过的退回创建时的顺序 —— 两个来源都得认，否则拖完不生效。
        let items = customSubcategories.filter { $0.parentKey == parentKey }
        return items.enumerated()
            .sorted { lhs, rhs in
                let lo = order(of: lhs.element.key) ?? lhs.offset
                let ro = order(of: rhs.element.key) ?? rhs.offset
                if lo != ro { return lo < ro }
                return lhs.element.order < rhs.element.order
            }
            .map { $0.element }
    }

    // MARK: - 写

    func setDisplayName(_ name: String?, for key: String) {
        mutate(key) { pref in
            let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines)
            pref.displayName = (trimmed?.isEmpty ?? true) ? nil : trimmed
        }
    }

    /// 选线条图标时清掉自传图，两者只能有一个生效。
    func setIconSymbol(_ symbol: String?, for key: String) {
        mutate(key) { pref in
            pref.iconSymbol = symbol
            if symbol != nil { pref.imageName = nil }
        }
    }

    func setImageName(_ name: String?, for key: String) {
        mutate(key) { pref in
            pref.imageName = name
            if name != nil { pref.iconSymbol = nil }
        }
    }

    /// 选表情时把图标和自传图清掉，否则表情永远显示不出来。
    func setEmoji(_ emoji: String?, for key: String) {
        mutate(key) { pref in
            pref.emoji = emoji
            if emoji != nil {
                pref.iconSymbol = nil
                pref.imageName = nil
            }
        }
    }

    func setHidden(_ hidden: Bool, for key: String) {
        mutate(key) { $0.isHidden = hidden }
    }

    /// 「用默认」：三种覆盖一起清空。
    func resetIcon(for key: String) {
        mutate(key) { pref in
            pref.iconSymbol = nil
            pref.imageName = nil
            pref.emoji = nil
        }
    }

    /// 整体覆盖顺序：传入的 key 依次编号，没传到的保持原样。
    func applyOrder(_ keys: [String]) {
        for (index, key) in keys.enumerated() {
            mutate(key, persist: false) { $0.order = index }
        }
        persist()
    }

    // MARK: - 二级分类

    @discardableResult
    func addSubcategory(parentKey: String, name: String, emoji: String = "📝") -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let nextOrder = (subcategories(parentKey: parentKey).map { $0.order }.max() ?? -1) + 1
        let item = CustomSubcategory(
            id: UUID().uuidString,
            parentKey: parentKey,
            name: trimmed.isEmpty ? "新分类" : trimmed,
            emoji: emoji,
            order: nextOrder
        )
        customSubcategories.append(item)
        persist()
        return item.key
    }

    func updateSubcategory(id: String, name: String? = nil, emoji: String? = nil, hidden: Bool? = nil) {
        guard let index = customSubcategories.firstIndex(where: { $0.id == id }) else { return }
        if let name {
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { customSubcategories[index].name = trimmed }
        }
        if let emoji { customSubcategories[index].emoji = emoji }
        if let hidden { setHidden(hidden, for: customSubcategories[index].key) }
        persist()
    }

    func deleteSubcategory(id: String) {
        guard let item = customSubcategories.first(where: { $0.id == id }) else { return }
        customSubcategories.removeAll { $0.id == id }
        preferences.removeValue(forKey: item.key)
        persist()
    }

    func applySubOrder(_ keys: [String]) {
        for (index, key) in keys.enumerated() {
            mutate(key, persist: false) { $0.order = index }
        }
        persist()
    }

    // MARK: - 存储

    private func mutate(_ key: String, persist shouldPersist: Bool = true, _ body: (inout CategoryPreference) -> Void) {
        var pref = preferences[key] ?? CategoryPreference()
        body(&pref)
        if preferences[key] != pref {
            preferences[key] = pref
            if shouldPersist { persist() }
        }
    }

    private func persist() {
        let payload = Payload(preferences: preferences, customSubcategories: customSubcategories)
        guard let data = try? JSONEncoder().encode(payload) else { return }
        defaults.set(data, forKey: storageKey)
    }

    private func load() {
        guard let data = defaults.data(forKey: storageKey),
              let payload = try? JSONDecoder().decode(Payload.self, from: data) else { return }
        preferences = payload.preferences
        customSubcategories = payload.customSubcategories
    }

    /// 备份 / 恢复用。
    func snapshot() -> Data? {
        try? JSONEncoder().encode(Payload(preferences: preferences, customSubcategories: customSubcategories))
    }

    func restore(_ data: Data) {
        guard let payload = try? JSONDecoder().decode(Payload.self, from: data) else { return }
        preferences = payload.preferences
        customSubcategories = payload.customSubcategories
        objectWillChange.send()
        persist()
    }
}

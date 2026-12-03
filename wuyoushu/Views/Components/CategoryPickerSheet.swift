import SwiftUI

/// 类目选择页：一级图标网格 + 二级图标网格，带搜索。
///
/// 为什么要单开一页，而不是用 `Picker(.menu)`：
/// 系统菜单只会渲染 `Text`，`Text(Image(systemName:))` 这种图文混排会被整个丢掉 ——
/// 截图里「类目」弹出后一排纯文字、一个图标都看不到，就是这个原因。
/// 换成一页自己画的网格，图标、二级分类、搜索都能落到位。
struct CategoryPickerSheet: View {
    @Binding var categoryKey: String
    @Binding var subcategoryKey: String?
    let isIncome: Bool
    /// 预算这类只需要一级的地方关掉，点一级就直接定下来，不用再点一次二级。
    var allowsSubcategory: Bool = true

    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var previewKey: String

    init(
        categoryKey: Binding<String>,
        subcategoryKey: Binding<String?>,
        isIncome: Bool,
        allowsSubcategory: Bool = true
    ) {
        _categoryKey = categoryKey
        _subcategoryKey = subcategoryKey
        self.isIncome = isIncome
        self.allowsSubcategory = allowsSubcategory
        _previewKey = State(initialValue: categoryKey.wrappedValue)
    }

    private var categories: [BookkeepingCategory] {
        CategoryTree.categories(isIncome: isIncome)
    }

    private var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 搜索：同时匹配一级名、二级名。命中二级时把它的父分类也带出来。
    private var searchResults: [SearchHit] {
        guard !trimmedQuery.isEmpty else { return [] }
        var results: [SearchHit] = []
        for category in categories {
            if category.localizedName.localizedCaseInsensitiveContains(trimmedQuery) {
                results.append(SearchHit(id: "cat_" + category.key, category: category, sub: nil))
            }
            for sub in category.subcategories where sub.localizedName.localizedCaseInsensitiveContains(trimmedQuery) {
                results.append(SearchHit(id: "sub_" + sub.key, category: category, sub: sub))
            }
        }
        return results
    }

    private struct SearchHit: Identifiable {
        let id: String
        let category: BookkeepingCategory
        let sub: BookkeepingSubcategory?
    }

    private var previewCategory: BookkeepingCategory? {
        categories.first { $0.key == previewKey }
    }

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 10), count: 4)

    var body: some View {
        NavigationView {
            VStack(spacing: 0) {
                searchField
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)

                Divider().background(Color.borderSoft)

                ScrollView {
                    if trimmedQuery.isEmpty {
                        normalContent
                    } else {
                        searchContent
                    }
                }
            }
            .background(Color.appPageBackground.ignoresSafeArea())
            .navigationTitle("选择类目")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }

    // MARK: - 搜索框

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color.textTertiary)

            TextField("搜索类目，比如「外卖」「加油」", text: $query)
                .font(.system(size: 14))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()

            if !query.isEmpty {
                Button {
                    query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 14))
                        .foregroundStyle(Color.textTertiary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 38)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.appCardBackground)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(Color.borderSoft, lineWidth: 0.8)
        )
    }

    // MARK: - 普通浏览

    private var normalContent: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 10) {
                sectionTitle("一级类目")

                LazyVGrid(columns: columns, spacing: 14) {
                    ForEach(categories) { category in
                        categoryCell(category, isPreview: category.key == previewKey)
                            .onTapGesture { pick(category) }
                    }
                }
            }

            if allowsSubcategory,
               let category = previewCategory,
               !category.subcategories.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    sectionTitle("\(category.localizedName) · 二级类目")

                    LazyVGrid(columns: columns, spacing: 14) {
                        ForEach(category.subcategories) { sub in
                            subcategoryCell(sub, category: category, isSelected: subcategoryKey == sub.key)
                                .onTapGesture {
                                    Haptics.selection()
                                    categoryKey = category.key
                                    subcategoryKey = sub.key
                                    dismiss()
                                }
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
    }

    private func sectionTitle(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(Color.textSecondary)
    }

    private func categoryCell(_ category: BookkeepingCategory, isPreview: Bool) -> some View {
        VStack(spacing: 6) {
            ZStack {
                Circle()
                    .fill(Color(hex: category.colorHex))
                    .frame(width: 48, height: 48)

                CategoryIconView(key: category.key, emoji: category.emoji, size: 21, onLightBackground: true)
            }
            .overlay(
                Circle()
                    .stroke(isPreview ? Color.brandPrimary500 : Color.clear, lineWidth: 2)
                    .frame(width: 48, height: 48)
            )

            Text(category.localizedName)
                .font(.system(size: 11, weight: isPreview ? .semibold : .regular))
                .foregroundStyle(isPreview ? Color.brandPrimary600 : Color.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
        }
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
    }

    private func subcategoryCell(
        _ sub: BookkeepingSubcategory,
        category: BookkeepingCategory,
        isSelected: Bool
    ) -> some View {
        VStack(spacing: 6) {
            ZStack {
                Circle()
                    .fill(isSelected ? Color.brandPrimary500.opacity(0.18) : Color.appPillBackground)
                    .frame(width: 44, height: 44)

                // 这个圆的底色跟随皮肤（深色下是深底），所以图标颜色也跟着皮肤走
                CategoryIconView(key: sub.key, emoji: sub.emoji, size: 18)
            }
            .overlay(
                Circle()
                    .stroke(isSelected ? Color.brandPrimary500 : Color.clear, lineWidth: 2)
                    .frame(width: 44, height: 44)
            )

            Text(sub.localizedName)
                .font(.system(size: 11, weight: isSelected ? .semibold : .regular))
                .foregroundStyle(isSelected ? Color.brandPrimary600 : Color.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
        }
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
    }

    /// 点一级分类：有二级就展开让人继续选，没二级就直接定下来。
    private func pick(_ category: BookkeepingCategory) {
        Haptics.selection()
        previewKey = category.key
        // 先落一级并清掉旧的二级，避免出现「交通 · 午餐」这种跨分类组合
        categoryKey = category.key
        subcategoryKey = nil

        if !allowsSubcategory || category.subcategories.isEmpty {
            dismiss()
        }
    }

    // MARK: - 搜索结果

    private var searchContent: some View {
        VStack(alignment: .leading, spacing: 0) {
            if searchResults.isEmpty {
                Text("没找到「\(trimmedQuery)」相关的类目，可以到分类管理里自己加一个。")
                    .font(.system(size: 12.5))
                    .foregroundStyle(Color.textTertiary)
                    .padding(16)
            } else {
                ForEach(searchResults) { hit in
                    resultRow(hit.category, sub: hit.sub)
                }
            }
        }
    }

    private func resultRow(_ category: BookkeepingCategory, sub: BookkeepingSubcategory?) -> some View {
        let iconKey = sub?.key ?? category.key
        let emoji = sub?.emoji ?? category.emoji
        let title = sub?.localizedName ?? category.localizedName
        let subtitle = sub == nil ? "一级类目" : category.localizedName + " · 二级类目"

        return Button {
            Haptics.selection()
            categoryKey = category.key
            subcategoryKey = sub?.key
            dismiss()
        } label: {
            HStack(spacing: 12) {
                ZStack {
                    Circle()
                        .fill(Color(hex: category.colorHex))
                        .frame(width: 34, height: 34)
                    CategoryIconView(key: iconKey, emoji: emoji, size: 16, onLightBackground: true)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(Color.textPrimary)
                    Text(subtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(Color.textTertiary)
                }

                Spacer()
            }
            .padding(.horizontal, 16)
            .frame(height: 52)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .overlay(alignment: .bottom) {
            Divider().padding(.leading, 62)
        }
    }
}

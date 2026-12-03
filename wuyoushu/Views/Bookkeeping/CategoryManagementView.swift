import SwiftUI

/// 分类管理：排序、隐藏、改名、换图标、管二级分类。
///
/// 内置分类只能隐藏不能删 —— 历史记录全挂在它的 key 上，删掉就等于制造无主数据。
struct CategoryManagementView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var preferences = CategoryPreferencesStore.shared
    @ObservedObject private var customStore = CustomCategoryStore.shared

    @State private var isIncome = false
    @State private var showCreate = false
    @State private var editingKey: String?

    private var categories: [BookkeepingCategory] {
        CategoryTree.allCategories(isIncome: isIncome)
    }

    var body: some View {
        NavigationView {
            VStack(spacing: 0) {
                Picker("", selection: $isIncome) {
                    Text("支出").tag(false)
                    Text("收入").tag(true)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 6)

                List {
                    Section {
                        ForEach(categories, id: \.key) { category in
                            row(category)
                        }
                        .onMove(perform: move)
                    } footer: {
                        Text("点分类可以改名、换图标、管二级；点右上角「排序」拖动调整顺序。隐藏的分类不会出现在记账页，但历史记录照旧显示。")
                            .font(.system(size: 11))
                    }

                    Section {
                        Button {
                            showCreate = true
                        } label: {
                            Label("新建分类", systemImage: "plus.circle.fill")
                                .font(.system(size: 15, weight: .medium))
                        }
                    }
                }
                .listStyle(.insetGrouped)
            }
            .background(Color.appPageBackground)
            .navigationTitle("分类管理")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("完成") { dismiss() }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    EditButton()
                }
            }
            .sheet(isPresented: $showCreate) {
                CustomCategoryFormView(
                    store: customStore,
                    isIncome: isIncome,
                    existingCategory: nil
                )
            }
            .sheet(item: Binding(
                get: { editingKey.map(EditingKey.init) },
                set: { editingKey = $0?.value }
            )) { wrapper in
                CategoryDetailView(categoryKey: wrapper.value)
            }
        }
        .navigationViewStyle(.stack)
    }

    private struct EditingKey: Identifiable {
        let value: String
        var id: String { value }
    }

    private func row(_ category: BookkeepingCategory) -> some View {
        let hidden = preferences.isHidden(category.key)
        let subCount = CategoryTree.subcategories(of: category).count

        return Button {
            editingKey = category.key
        } label: {
            HStack(spacing: 12) {
                CategoryIconView(key: category.key, emoji: category.emoji, size: 20, onLightBackground: true)
                    .frame(width: 34, height: 34)
                    .background(Circle().fill(Color(hex: category.colorHex)))

                VStack(alignment: .leading, spacing: 2) {
                    Text(category.localizedName)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundColor(hidden ? Color.textTertiary : Color.textPrimary)
                    Text(subCount > 0 ? "\(subCount) 个二级分类" : "没有二级分类")
                        .font(.system(size: 11))
                        .foregroundColor(Color.textTertiary)
                }

                Spacer()

                if hidden {
                    Text("已隐藏")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(Color.textTertiary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(Color.appCardMutedBackground))
                }

                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(Color.textTertiary)
            }
            .padding(.vertical, 3)
        }
        .buttonStyle(.plain)
    }

    private func move(from source: IndexSet, to destination: Int) {
        var keys = categories.map { $0.key }
        keys.move(fromOffsets: source, toOffset: destination)
        preferences.applyOrder(keys)
    }
}

/// 单个分类的详情：改名、换图标、隐藏、管二级分类。
struct CategoryDetailView: View {
    let categoryKey: String

    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var preferences = CategoryPreferencesStore.shared
    @ObservedObject private var customStore = CustomCategoryStore.shared

    @State private var name = ""
    @State private var showIconPicker = false
    @State private var showAddSub = false
    @State private var editingSubKey: String?
    @State private var loaded = false

    private var category: BookkeepingCategory? {
        BookkeepingCategory.find(key: categoryKey)
    }

    private var isCustom: Bool { categoryKey.hasPrefix("custom_") }

    private var subcategories: [BookkeepingSubcategory] {
        category.map { CategoryTree.subcategories(of: $0) } ?? []
    }

    var body: some View {
        NavigationView {
            List {
                Section {
                    HStack(spacing: 12) {
                        CategoryIconView(
                            key: categoryKey,
                            emoji: category?.emoji ?? "📦",
                            size: 24,
                            onLightBackground: true
                        )
                        .frame(width: 44, height: 44)
                        .background(Circle().fill(Color(hex: category?.colorHex ?? "F5F5F5")))

                        TextField("分类名称", text: $name)
                            .font(.system(size: 16))
                            .onSubmit(commitName)
                    }

                    Button {
                        showIconPicker = true
                    } label: {
                        HStack {
                            Text("图标")
                                .foregroundColor(Color.textPrimary)
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundColor(Color.textTertiary)
                        }
                    }

                    Toggle("在记账页显示", isOn: Binding(
                        get: { !preferences.isHidden(categoryKey) },
                        set: { preferences.setHidden(!$0, for: categoryKey) }
                    ))
                } footer: {
                    Text(isCustom
                         ? "改名不会影响已记的账，那些记录还是挂在同一个分类上。"
                         : "这是内置分类，可以改名和隐藏，但不能删除。")
                        .font(.system(size: 11))
                }

                Section {
                    ForEach(subcategories, id: \.key) { sub in
                        Button {
                            editingSubKey = sub.key
                        } label: {
                            HStack(spacing: 10) {
                                CategoryIconView(key: sub.key, emoji: sub.emoji, size: 16)
                                    .frame(width: 28, height: 28)
                                    .background(Circle().fill(Color.appCardMutedBackground))

                                Text(sub.localizedName)
                                    .font(.system(size: 15))
                                    .foregroundColor(Color.textPrimary)

                                Spacer()

                                Image(systemName: "chevron.right")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundColor(Color.textTertiary)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                    .onMove(perform: moveSub)

                    Button {
                        showAddSub = true
                    } label: {
                        Label("新增二级分类", systemImage: "plus.circle")
                            .font(.system(size: 15))
                    }
                } header: {
                    HStack {
                        Text("二级分类")
                        Spacer()
                        if subcategories.count > 1 {
                            EditButton()
                                .font(.system(size: 12))
                        }
                    }
                } footer: {
                    Text("二级分类只影响记账时怎么细分，不改变收支统计口径。")
                        .font(.system(size: 11))
                }

                if isCustom {
                    Section {
                        Button(role: .destructive) {
                            deleteCategory()
                        } label: {
                            Text("删除这个分类")
                        }
                    } footer: {
                        Text("删除后，已经记在这个分类下的账会显示成「其他」，不会丢。")
                            .font(.system(size: 11))
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle(category?.localizedName ?? "分类")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("返回") {
                        commitName()
                        dismiss()
                    }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("保存") {
                        commitName()
                        ToastCenter.shared.saved()
                        dismiss()
                    }
                    .font(.body.weight(.semibold))
                }
            }
            .onAppear(perform: load)
            .onDisappear(perform: commitName)
            .sheet(isPresented: $showIconPicker) {
                IconPickerView(
                    targetKey: categoryKey,
                    currentEmoji: category?.emoji ?? "📦"
                ) { choice in
                    switch choice {
                    case .symbol(let symbol): preferences.setIconSymbol(symbol, for: categoryKey)
                    case .image(let name): preferences.setImageName(name, for: categoryKey)
                    case .emoji(let emoji): preferences.setEmoji(emoji, for: categoryKey)
                    case .reset: preferences.resetIcon(for: categoryKey)
                    }
                }
            }
            .sheet(isPresented: $showAddSub) {
                SubcategoryFormView(categoryKey: categoryKey, subKey: nil)
            }
            .sheet(item: Binding(
                get: { editingSubKey.map(EditingKey.init) },
                set: { editingSubKey = $0?.value }
            )) { wrapper in
                SubcategoryFormView(categoryKey: categoryKey, subKey: wrapper.value)
            }
        }
        .navigationViewStyle(.stack)
    }

    private struct EditingKey: Identifiable {
        let value: String
        var id: String { value }
    }

    private func load() {
        guard !loaded else { return }
        name = category?.localizedName ?? ""
        loaded = true
    }

    private func commitName() {
        guard loaded else { return }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let original = category?.localizedName ?? ""
        guard trimmed != original else { return }
        preferences.setDisplayName(trimmed, for: categoryKey)
    }

    private func moveSub(from source: IndexSet, to destination: Int) {
        var keys = subcategories.map { $0.key }
        keys.move(fromOffsets: source, toOffset: destination)
        preferences.applySubOrder(keys)
    }

    private func deleteCategory() {
        guard let custom = customStore.find(key: categoryKey) else { return }
        _ = customStore.delete(custom)
        ToastCenter.shared.show("分类已删除")
        dismiss()
    }
}

/// 二级分类的编辑 / 新增。
struct SubcategoryFormView: View {
    let categoryKey: String
    let subKey: String?

    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var preferences = CategoryPreferencesStore.shared

    @State private var name = ""
    @State private var showIconPicker = false
    @State private var loaded = false

    private var isNew: Bool { subKey == nil }

    private var existing: BookkeepingSubcategory? {
        guard let subKey else { return nil }
        return BookkeepingCategory.findSubcategory(key: subKey)
    }

    private var isBuiltIn: Bool {
        guard let subKey else { return false }
        return !subKey.hasPrefix("sub_")
    }

    private var displayEmoji: String {
        if isNew { return draftEmoji }
        return CategoryPreferencesStore.shared.emoji(for: subKey ?? "") ?? existing?.emoji ?? "📝"
    }

    var body: some View {
        NavigationView {
            List {
                Section {
                    HStack(spacing: 12) {
                        CategoryIconView(key: subKey ?? "draft", emoji: displayEmoji, size: 22)
                            .frame(width: 40, height: 40)
                            .background(Circle().fill(Color.appCardMutedBackground))

                        TextField("二级分类名称", text: $name)
                            .font(.system(size: 16))
                    }

                    Button {
                        showIconPicker = true
                    } label: {
                        HStack {
                            Text("图标")
                                .foregroundColor(Color.textPrimary)
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundColor(Color.textTertiary)
                        }
                    }

                    if let subKey {
                        Toggle("在记账页显示", isOn: Binding(
                            get: { !preferences.isHidden(subKey) },
                            set: { preferences.setHidden(!$0, for: subKey) }
                        ))
                    }
                } footer: {
                    if isBuiltIn {
                        Text("内置二级分类可以改名和隐藏，但不能删除。")
                            .font(.system(size: 11))
                    }
                }

                if let subKey, !isBuiltIn {
                    Section {
                        Button(role: .destructive) {
                            deleteSub()
                        } label: {
                            Text("删除这个二级分类")
                        }
                    } footer: {
                        Text("已经记在这个二级下的账会保留，只是不再显示二级名称。")
                            .font(.system(size: 11))
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle(isNew ? "新增二级分类" : "编辑二级分类")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("保存") { save() }
                        .font(.body.weight(.semibold))
                        .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .onAppear(perform: load)
            .sheet(isPresented: $showIconPicker) {
                IconPickerView(targetKey: subKey ?? "draft", currentEmoji: displayEmoji) { choice in
                    guard let subKey else {
                        // 新增时还没有 key，先记在 draft 上，保存时一起搬过去
                        draftIcon = choice
                        if case .emoji(let emoji) = choice { draftEmoji = emoji }
                        return
                    }
                    switch choice {
                    case .symbol(let symbol): preferences.setIconSymbol(symbol, for: subKey)
                    case .image(let image): preferences.setImageName(image, for: subKey)
                    case .emoji(let emoji): preferences.setEmoji(emoji, for: subKey)
                    case .reset: preferences.resetIcon(for: subKey)
                    }
                }
            }
        }
        .navigationViewStyle(.stack)
    }

    @State private var draftIcon: CategoryIconChoice?
    @State private var draftEmoji = "📝"

    private func load() {
        guard !loaded else { return }
        name = existing?.localizedName ?? ""
        loaded = true
    }

    private func save() {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        if let subKey, !isNew {
            preferences.setDisplayName(trimmed, for: subKey)
        } else {
            let key = preferences.addSubcategory(
                parentKey: categoryKey,
                name: trimmed,
                emoji: draftEmoji
            )
            // 新增时选的图标补写进去
            if let draftIcon {
                switch draftIcon {
                case .symbol(let symbol): preferences.setIconSymbol(symbol, for: key)
                case .image(let image): preferences.setImageName(image, for: key)
                case .emoji(let emoji): preferences.setEmoji(emoji, for: key)
                case .reset: break
                }
            }
        }
        ToastCenter.shared.saved()
        dismiss()
    }

    private func deleteSub() {
        guard let subKey else { return }
        let id = String(subKey.dropFirst("sub_".count))
        preferences.deleteSubcategory(id: id)
        ToastCenter.shared.show("已删除")
        dismiss()
    }
}

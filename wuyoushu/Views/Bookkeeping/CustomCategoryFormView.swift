import SwiftUI

/// 新建 / 编辑自定义分类。
///
/// 图标不再用满屏 emoji 网格 —— 点一行进到专门的图标页，那里有线条图标库、
/// 表情和自传图，还能搜索。这一步反而是把选择变简单了。
struct CustomCategoryFormView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var store: CustomCategoryStore
    let isIncome: Bool
    let existingCategory: CustomCategory?

    @State private var saveError: String?
    @State private var name = ""
    @State private var selectedEmoji = "📝"
    @State private var selectedColorIndex = 0
    @State private var iconSymbol: String?
    @State private var imageName: String?
    @State private var showIconPicker = false

    /// 新分类先分配 id，这样在保存之前就能用它去写图标偏好。
    @State private var draftID = UUID().uuidString

    private var categoryKey: String {
        if let existingCategory { return existingCategory.categoryKey }
        return "custom_\(draftID)"
    }

    private let colors = [
        "FFF8E1", "FCE4EC", "E8F5E9", "E3F2FD",
        "F3E5F5", "FFF3E0", "E0F2F1", "FFEBEE",
        "E0F7FA", "F5F5F5"
    ]

    var body: some View {
        NavigationView {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    previewSection
                    nameInputSection
                    iconSection
                    colorPickerSection
                }
                .padding(16)
            }
            .background(Color.appPageBackground)
            .navigationTitle(existingCategory == nil ? L10n.tr("添加分类") : L10n.tr("编辑分类"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("取消") { cancel() }
                        .foregroundColor(.secondary)
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("保存") { save() }
                        .foregroundColor(name.isEmpty ? .secondary : Color.warmTeal)
                        .disabled(name.isEmpty)
                }
            }
            .sheet(isPresented: $showIconPicker) {
                IconPickerView(
                    targetKey: categoryKey,
                    currentEmoji: selectedEmoji
                ) { choice in
                    switch choice {
                    case .symbol(let symbol):
                        iconSymbol = symbol
                        if let old = imageName { CategoryIconImageStore.delete(named: old) }
                        imageName = nil
                    case .image(let picked):
                        if let old = imageName, old != picked { CategoryIconImageStore.delete(named: old) }
                        imageName = picked
                        iconSymbol = nil
                    case .emoji(let emoji):
                        selectedEmoji = emoji
                        // 表情优先：清掉线条图标和自传图，避免「选了表情却不显示」
                        iconSymbol = nil
                        if let old = imageName { CategoryIconImageStore.delete(named: old) }
                        imageName = nil
                    case .reset:
                        if let old = imageName { CategoryIconImageStore.delete(named: old) }
                        imageName = nil
                        iconSymbol = nil
                    }
                }
            }
        }
        .navigationViewStyle(.stack)
        .onAppear(perform: loadExisting)
        .persistenceSaveErrorAlert($saveError)
    }

    // MARK: - 预览

    private var previewSection: some View {
        HStack(spacing: 12) {
            iconBubble(size: 52)

            VStack(alignment: .leading, spacing: 4) {
                Text(name.isEmpty ? "分类名称" : name)
                    .font(.system(size: 16, weight: .medium))
                    .foregroundColor(name.isEmpty ? .secondary : .primary)
                Text(isIncome ? L10n.tr("收入") : L10n.tr("支出"))
                    .font(.system(size: 12))
                    .foregroundColor(.secondary)
            }

            Spacer()
        }
        .padding(16)
        .background(Color.appCardMutedBackground)
        .cornerRadius(12)
    }

    private func iconBubble(size: CGFloat) -> some View {
        ZStack {
            Circle().fill(Color(hex: colors[selectedColorIndex]))

            if let imageName, let image = CategoryIconImageStore.image(named: imageName) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: size, height: size)
                    .clipShape(Circle())
            } else if let iconSymbol, CategoryIconCatalog.exists(iconSymbol) {
                Image(systemName: iconSymbol)
                    .font(.system(size: size * 0.46, weight: .regular))
                    .foregroundStyle(CategoryIconView.inkOnLight)
            } else {
                Text(selectedEmoji)
                    .font(.system(size: size * 0.52))
            }
        }
        .frame(width: size, height: size)
    }

    // MARK: - 名称

    private var nameInputSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("分类名称")
                .font(.system(size: 14, weight: .medium))
                .foregroundColor(.secondary)

            TextField("例如：宠物、健身、美甲", text: $name)
                .font(.system(size: 16))
                .padding(12)
                .background(Color.appCardMutedBackground)
                .cornerRadius(10)
        }
    }

    // MARK: - 图标

    private var iconSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("图标")
                .font(.system(size: 14, weight: .medium))
                .foregroundColor(.secondary)

            Button {
                showIconPicker = true
            } label: {
                HStack(spacing: 12) {
                    iconBubble(size: 38)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(iconSummaryTitle)
                            .font(.system(size: 15, weight: .medium))
                            .foregroundColor(Color.textPrimary)
                        Text("线条图标、表情、自己的图都能用")
                            .font(.system(size: 11))
                            .foregroundColor(Color.textTertiary)
                    }

                    Spacer()

                    Image(systemName: "chevron.right")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(Color.textTertiary)
                }
                .padding(12)
                .background(Color.appCardMutedBackground)
                .cornerRadius(10)
            }
            .buttonStyle(.plain)
        }
    }

    private var iconSummaryTitle: String {
        if imageName != nil { return "自己的图" }
        if let iconSymbol, let icon = CategoryIconCatalog.icon(for: iconSymbol) {
            return "线条 · \(icon.title)"
        }
        if iconSymbol != nil { return "线条图标" }
        return "表情 \(selectedEmoji)"
    }

    // MARK: - 背景色

    private var colorPickerSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("背景颜色")
                .font(.system(size: 14, weight: .medium))
                .foregroundColor(.secondary)

            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 6), spacing: 10) {
                ForEach(Array(colors.enumerated()), id: \.offset) { index, hex in
                    Button {
                        selectedColorIndex = index
                    } label: {
                        Circle()
                            .fill(Color(hex: hex))
                            .frame(width: 32, height: 32)
                            .overlay(
                                Circle()
                                    .stroke(selectedColorIndex == index ? Color.warmTeal : Color(.separator),
                                            lineWidth: selectedColorIndex == index ? 2.5 : 1)
                            )
                    }
                    .buttonStyle(.plain)
                    .frame(maxWidth: .infinity)
                }
            }
        }
    }

    // MARK: - 存取

    private func loadExisting() {
        guard let existingCategory else { return }
        name = existingCategory.name
        selectedEmoji = existingCategory.emoji
        selectedColorIndex = colors.firstIndex(of: existingCategory.colorHex) ?? 0

        let preferences = CategoryPreferencesStore.shared
        iconSymbol = preferences.iconSymbol(for: existingCategory.categoryKey)
        imageName = preferences.imageName(for: existingCategory.categoryKey)
    }

    private func cancel() {
        // 只是取消编辑：清掉本次为草稿 id 存过的图，别留垃圾文件
        if existingCategory == nil, let imageName {
            CategoryIconImageStore.delete(named: imageName)
        }
        dismiss()
    }

    private func save() {
        guard !name.isEmpty else { return }

        let id = existingCategory?.id ?? draftID
        let category = CustomCategory(
            id: id,
            name: name,
            emoji: selectedEmoji,
            colorHex: colors[selectedColorIndex],
            isIncome: isIncome
        )

        let saved = existingCategory != nil ? store.update(category) : store.add(category)
        guard saved else {
            saveError = PreferenceSyncCoordinator.shared.errorMessage ?? "分类保存失败，请重试。"
            return
        }

        let key = category.categoryKey
        let preferences = CategoryPreferencesStore.shared
        if let iconSymbol {
            preferences.setIconSymbol(iconSymbol, for: key)
        } else if let imageName {
            preferences.setImageName(imageName, for: key)
        } else {
            preferences.resetIcon(for: key)
        }

        ToastCenter.shared.saved(existingCategory == nil ? "分类已创建" : "已保存")
        dismiss()
    }
}

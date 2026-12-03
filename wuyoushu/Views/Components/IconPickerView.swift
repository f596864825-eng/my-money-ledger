import SwiftUI

enum CategoryIconChoice {
    case symbol(String?)
    case image(String?)
    case emoji(String)
    case reset
}

/// 选图标：线条图标库（主力）/ 表情 / 从相册传图。
///
/// 点一下就直接生效并关闭 —— 不做「选中再点完成」这种多余的一步。
struct IconPickerView: View {
    let targetKey: String
    var currentEmoji: String = "📝"
    let onChange: (CategoryIconChoice) -> Void

    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var preferences = CategoryPreferencesStore.shared

    private enum Tab: String, CaseIterable, Identifiable {
        case line = "线条图标"
        case emoji = "表情"
        case photo = "我的图"
        var id: String { rawValue }
    }

    @State private var tab: Tab = .line
    @State private var keyword = ""
    @State private var selectedGroup: String? = nil
    @State private var showPhotoPicker = false
    @State private var photoFailed = false

    private let columns = [GridItem(.adaptive(minimum: 54), spacing: 10)]

    var body: some View {
        NavigationView {
            VStack(spacing: 0) {
                Picker("", selection: $tab) {
                    ForEach(Tab.allCases) { item in
                        Text(item.rawValue).tag(item)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 10)

                switch tab {
                case .line: lineTab
                case .emoji: emojiTab
                case .photo: photoTab
                }
            }
            .background(Color.appPageBackground)
            .navigationTitle("选择图标")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("用默认") {
                        onChange(.reset)
                        dismiss()
                    }
                    .foregroundColor(.secondary)
                }
            }
        }
        .navigationViewStyle(.stack)
        .sheet(isPresented: $showPhotoPicker) {
            PhotoPicker(
                onPick: { image in
                    showPhotoPicker = false
                    guard let name = CategoryIconImageStore.save(image) else {
                        photoFailed = true
                        return
                    }
                    onChange(.image(name))
                    dismiss()
                },
                onCancel: { showPhotoPicker = false }
            )
        }
        .alert("这张图存不下来", isPresented: $photoFailed) {
            Button("知道了", role: .cancel) {}
        } message: {
            Text("可能是图片太大或存储空间不足，换一张小一点的试试。")
        }
    }

    // MARK: - 线条图标

    private var lineTab: some View {
        VStack(spacing: 0) {
            searchField
            groupChips
            ScrollView {
                LazyVGrid(columns: columns, spacing: 14) {
                    ForEach(filteredIcons) { icon in
                        iconCell(icon)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 28)

                if filteredIcons.isEmpty {
                    Text("没找到，换个词试试")
                        .font(.system(size: 13))
                        .foregroundStyle(Color.textTertiary)
                        .padding(.top, 40)
                }
            }
        }
    }

    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Color.textTertiary)
            TextField("搜索，如 咖啡 / 地铁 / 房租", text: $keyword)
                .font(.system(size: 14))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled(true)
            if !keyword.isEmpty {
                Button {
                    keyword = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(Color.textTertiary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.appCardMutedBackground)
        )
        .padding(.horizontal, 16)
    }

    private var groupChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                chip(title: "全部", active: selectedGroup == nil) {
                    selectedGroup = nil
                }
                ForEach(CategoryIconCatalog.groups, id: \.self) { group in
                    chip(title: group, active: selectedGroup == group) {
                        selectedGroup = group
                    }
                }
            }
            .padding(.horizontal, 16)
        }
        .padding(.vertical, 10)
    }

    private func chip(title: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 13, weight: active ? .semibold : .regular))
                .foregroundColor(active ? Color.warmTeal : Color.textSecondary)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(
                    Capsule().fill(active ? Color.warmTealLight : Color.appCardMutedBackground)
                )
        }
        .buttonStyle(.plain)
    }

    private var filteredIcons: [CategoryIcon] {
        var list = keyword.isEmpty ? CategoryIconCatalog.available : CategoryIconCatalog.search(keyword)
        if let group = selectedGroup {
            list = list.filter { $0.group == group }
        }
        return list
    }

    private func iconCell(_ icon: CategoryIcon) -> some View {
        let isCurrent = preferences.iconSymbol(for: targetKey) == icon.symbol
        return Button {
            onChange(.symbol(icon.symbol))
            dismiss()
        } label: {
            VStack(spacing: 5) {
                Image(systemName: icon.symbol)
                    .font(.system(size: 21, weight: .regular))
                    .foregroundStyle(Color.primary)
                    .frame(width: 46, height: 46)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(isCurrent ? Color.warmTealLight : Color.appCardMutedBackground)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .stroke(isCurrent ? Color.warmTeal : Color.clear, lineWidth: 1.6)
                    )

                Text(icon.title)
                    .font(.system(size: 10))
                    .foregroundColor(isCurrent ? Color.warmTeal : Color.textSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
        }
        .buttonStyle(.plain)
    }

    // MARK: - 表情

    private let emojiGroups: [(String, [String])] = [
        ("常用", ["📝", "💡", "🏷️", "📦", "🎯", "⭐", "🔥", "💎", "🎨", "🎁", "🧧", "💸"]),
        ("餐饮", ["🍽️", "🥐", "🍱", "🍲", "🍫", "🧋", "🛵", "🍜", "🍕", "🍔", "🥗", "🍣"]),
        ("出行", ["🚗", "🚌", "🚇", "🚕", "🚲", "⛽", "🅿️", "🚄", "✈️", "🚢", "🛴", "🎫"]),
        ("购物", ["🛍️", "👕", "👟", "👜", "🧴", "📱", "🏠", "💍", "💄", "🎒", "👓", "⌚"]),
        ("生活", ["💧", "🏢", "📶", "🔧", "🏥", "💊", "🩺", "💪", "🦷", "📚", "🎓", "🧹"]),
        ("其他", ["💰", "📈", "💼", "🔄", "🎮", "🎬", "⚽", "🎤", "🎲", "🧩", "🏆", "🐾"])
    ]

    private var emojiTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                ForEach(emojiGroups, id: \.0) { group in
                    VStack(alignment: .leading, spacing: 8) {
                        Text(group.0)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Color.textTertiary)

                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 46), spacing: 8)], spacing: 8) {
                            ForEach(group.1, id: \.self) { emoji in
                                Button {
                                    onChange(.emoji(emoji))
                                    dismiss()
                                } label: {
                                    Text(emoji)
                                        .font(.system(size: 22))
                                        .frame(width: 44, height: 44)
                                        .background(
                                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                                .fill(emoji == currentEmoji
                                                      ? Color.warmTealLight
                                                      : Color.appCardMutedBackground)
                                        )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
            .padding(16)
        }
    }

    // MARK: - 我的图

    private var photoTab: some View {
        ScrollView {
            VStack(spacing: 16) {
                if let name = preferences.imageName(for: targetKey),
                   let image = CategoryIconImageStore.image(named: name) {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 96, height: 96)
                        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                        .padding(.top, 24)

                    Text("当前用的就是这张")
                        .font(.system(size: 12))
                        .foregroundStyle(Color.textTertiary)
                } else {
                    Image(systemName: "photo.on.rectangle.angled")
                        .font(.system(size: 40, weight: .light))
                        .foregroundStyle(Color.textTertiary)
                        .frame(width: 96, height: 96)
                        .background(
                            RoundedRectangle(cornerRadius: 22, style: .continuous)
                                .fill(Color.appCardMutedBackground)
                        )
                        .padding(.top, 24)

                    Text("还没有自传图")
                        .font(.system(size: 12))
                        .foregroundStyle(Color.textTertiary)
                }

                Button {
                    showPhotoPicker = true
                } label: {
                    Label("从相册选一张", systemImage: "photo.on.rectangle")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 13)
                        .background(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(Color.warmTeal)
                        )
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 32)
                .padding(.top, 8)

                Text("会自动裁成方形存好，深色皮肤下也会垫一层浅底，不用你处理。")
                    .font(.system(size: 11))
                    .foregroundStyle(Color.textTertiary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 40)

                if preferences.imageName(for: targetKey) != nil {
                    Button(role: .destructive) {
                        onChange(.image(nil))
                        dismiss()
                    } label: {
                        Text("移除自传图")
                            .font(.system(size: 14, weight: .medium))
                    }
                    .padding(.top, 4)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.bottom, 40)
        }
    }
}

import SwiftUI

/// 分类图标的唯一渲染入口。
///
/// 取值优先级：自传图 → 用户选的线条图标 → 内置默认图标 → 原来的 emoji。
/// 任何一层取不到都会往下退，所以老数据、旧系统、没设过图标的分类都不会显示空白。
struct CategoryIconView: View {
    let key: String
    var emoji: String = "📦"
    var size: CGFloat = 18
    var weight: Font.Weight = .regular
    /// 不给就用系统前景色，白天黑、夜间白，跟着皮肤走。
    var tint: Color?
    /// 画在浅色圆形底上时要打开：底色是固定的浅色，深色皮肤下再用白线就看不见了。
    var onLightBackground: Bool = false

    /// 浅底上的墨色，固定不随皮肤变。
    static let inkOnLight = Color(hex: "2B2B2E")

    @ObservedObject private var preferences = CategoryPreferencesStore.shared
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Group {
            if let name = preferences.imageName(for: key),
               let image = CategoryIconImageStore.image(named: name) {
                uploadedImage(image)
            } else if let symbol = resolvedSymbol {
                Image(systemName: symbol)
                    .font(.system(size: size, weight: weight))
                    .foregroundStyle(resolvedTint)
                    .frame(width: size, height: size)
            } else {
                Text(preferences.emoji(for: key) ?? emoji)
                    .font(.system(size: size))
                    .frame(width: size, height: size)
            }
        }
        .accessibilityHidden(true)
    }

    private var resolvedTint: Color {
        if let tint { return tint }
        return onLightBackground ? CategoryIconView.inkOnLight : Color.primary
    }

    private var resolvedSymbol: String? {
        if let picked = preferences.iconSymbol(for: key) {
            return picked
        }
        return CategoryIconCatalog.defaultSymbol(for: key)
    }

    @ViewBuilder
    private func uploadedImage(_ image: UIImage) -> some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.26, style: .continuous)
        Image(uiImage: image)
            .resizable()
            .scaledToFill()
            .frame(width: size, height: size)
            .clipShape(shape)
            // 深色皮肤下白底图会糊成一片，垫一层浅色衬底保证看得清
            .background(
                shape.fill(colorScheme == .dark ? Color.white.opacity(0.92) : Color.clear)
            )
            .overlay(shape.stroke(Color.primary.opacity(0.08), lineWidth: 0.5))
    }
}

/// 文字里内联图标：`Text` 拼 Image 才能在 Picker、菜单这种只能放 Text 的地方显示线条图标。
enum CategoryLabel {
    static func text(key: String, emoji: String, name: String) -> Text {
        let preferences = CategoryPreferencesStore.shared
        if let symbol = preferences.iconSymbol(for: key)
            ?? CategoryIconCatalog.defaultSymbol(for: key),
           CategoryIconCatalog.exists(symbol) {
            return Text(Image(systemName: symbol)) + Text(" ") + Text(name)
        }
        return Text("\(preferences.emoji(for: key) ?? emoji) \(name)")
    }
}

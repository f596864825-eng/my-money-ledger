import SwiftUI

/// 付款方式选择器：一屏平铺，点一下就选完，不分两步。
/// 选项来自「微信零钱 / 支付宝余额 / 花呗 / 每张信用卡 / 储蓄卡 / 现金」。
struct PaymentMethodPickerSheet: View {
    @Binding var selectedKey: String?
    @ObservedObject private var store = MoneyAccountStore.shared
    @Environment(\.dismiss) private var dismiss

    /// 选中的付款方式，点哪个就立刻回写并关闭
    private var options: [PaymentMethod] {
        var seen = Set<String>()
        var list: [PaymentMethod] = []
        for method in PaymentMethod.options(cards: store.accounts.creditCards) where !seen.contains(method.storageKey) {
            seen.insert(method.storageKey)
            list.append(method)
        }
        return list
    }

    private var missingLast4Count: Int {
        PaymentMethod.cardsMissingLast4(store.accounts.creditCards).count
    }

    var body: some View {
        NavigationView {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("这笔钱从哪儿出的？")
                        .font(.system(size: 13))
                        .foregroundStyle(Color.textSecondary)
                        .padding(.horizontal, 2)

                    LazyVGrid(
                        columns: [GridItem(.adaptive(minimum: 150), spacing: 10)],
                        spacing: 10
                    ) {
                        ForEach(options, id: \.storageKey) { method in
                            cell(
                                emoji: method.emoji,
                                title: method.resolvedTitle(),
                                key: method.storageKey
                            )
                        }
                        cell(emoji: "➖", title: "不记付款方式", key: nil)
                    }

                    if missingLast4Count > 0 {
                        Text("有 \(missingLast4Count) 张卡还没填尾号，截图识别时对不上。到首页点那张卡，「卡号后四位」填一下就好了。")
                            .font(.system(size: 11))
                            .foregroundStyle(Color.textTertiary)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.top, 2)
                    }
                }
                .padding(16)
            }
            .background(Color.appPageBackground.ignoresSafeArea())
            .navigationTitle("付款方式")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("取消") { dismiss() }
                }
            }
        }
    }

    private func cell(emoji: String, title: String, key: String?) -> some View {
        let isSelected = (selectedKey ?? "") == (key ?? "")
        return Button {
            Haptics.selection()
            selectedKey = key
            dismiss()
        } label: {
            HStack(spacing: 8) {
                Text(emoji)
                    .font(.system(size: 16))
                Text(title)
                    .font(.system(size: 13, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? Color.white : Color.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Spacer(minLength: 0)
                if isSelected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(Color.white)
                }
            }
            .padding(.horizontal, 12)
            .frame(height: 44)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(isSelected ? Color.brandPrimary500 : Color.appCardBackground)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(isSelected ? Color.clear : Color.borderSoft, lineWidth: 0.8)
            )
        }
        .buttonStyle(PressableButtonStyle(scale: 0.97))
    }
}

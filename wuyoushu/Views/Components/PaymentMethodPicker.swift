import SwiftUI

/// 付款来源选择器：先选「钱从哪个 App 出去」，再选「这个 App 里的哪张卡」。
///
/// 之前的平铺版本只给一条「招行信用卡(1234)」，看不出是微信付的还是支付宝付的；
/// 而微信里能选的卡也只有信用卡，储蓄卡没有落点。这里按平台分开：
///
///     微信 → 零钱 / 招行储蓄卡(1234) / 中信信用卡(5678) / 储蓄卡
///     支付宝 → 余额 / 花呗 / 招行储蓄卡(1234) / 中信信用卡(5678) / 储蓄卡
///     银行卡 → 招行信用卡(1234) / 储蓄卡
///     现金 → 现金
struct PaymentMethodPickerSheet: View {
    @Binding var selectedKey: String?
    @ObservedObject private var store = MoneyAccountStore.shared
    @Environment(\.dismiss) private var dismiss

    @State private var platform: PaymentPlatform

    init(selectedKey: Binding<String?>) {
        _selectedKey = selectedKey
        let initial = PaymentMethod.fromStorage(selectedKey.wrappedValue)?.platform ?? .wechat
        _platform = State(initialValue: initial)
    }

    private var cards: [CreditCard] { store.accounts.creditCards }

    private var sources: [PaymentMethod] {
        var list = PaymentMethod.sources(for: platform, cards: cards)

        // 截图识别可能给出「微信·储蓄卡(1234)」这种带尾号的组合，
        // 而卡片清单里没录过这张储蓄卡——它不在平铺选项里，但必须显示出来并打上勾，
        // 否则用户会以为识别丢了。
        if let selected = PaymentMethod.fromStorage(selectedKey),
           selected.platform == platform,
           !list.contains(where: { $0.storageKey == selected.storageKey }) {
            list.insert(selected, at: 0)
        }

        var seen = Set<String>()
        var unique: [PaymentMethod] = []
        for method in list where !seen.contains(method.storageKey) {
            seen.insert(method.storageKey)
            unique.append(method)
        }
        return unique
    }

    private var missingLast4Count: Int {
        PaymentMethod.cardsMissingLast4(cards).count
    }

    var body: some View {
        NavigationView {
            VStack(spacing: 0) {
                platformBar
                Divider().background(Color.borderSoft)

                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        Text(questionText)
                            .font(.system(size: 12.5))
                            .foregroundStyle(Color.textSecondary)
                            .padding(.horizontal, 2)
                            .padding(.top, 4)

                        VStack(spacing: 0) {
                            ForEach(Array(sources.enumerated()), id: \.element.storageKey) { index, method in
                                sourceRow(method)
                                if index != sources.count - 1 {
                                    Divider()
                                        .background(Color.borderSoft)
                                        .padding(.leading, 52)
                                }
                            }
                        }
                        .background(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .fill(Color.appCardBackground)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .stroke(Color.borderSoft, lineWidth: 0.8)
                        )

                        clearRow

                        if missingLast4Count > 0 {
                            hint(
                                "有 \(missingLast4Count) 张卡还没填尾号，截图识别时分不出是哪张。到首页点开那张卡，把「卡号后四位」补上就行。"
                            )
                        }
                    }
                    .padding(16)
                }
            }
            .background(Color.appPageBackground.ignoresSafeArea())
            .navigationTitle("付款来源")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("取消") { dismiss() }
                }
            }
        }
    }

    // MARK: - 平台切换

    private var platformBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(PaymentMethod.selectablePlatforms, id: \.self) { item in
                    platformChip(item)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
    }

    private func platformChip(_ item: PaymentPlatform) -> some View {
        let isOn = item == platform
        return Button {
            guard !isOn else { return }
            Haptics.selection()
            withAnimation(.easeInOut(duration: 0.16)) {
                platform = item
            }
        } label: {
            HStack(spacing: 5) {
                Text(item.emoji)
                    .font(.system(size: 13))
                Text(item.displayName)
                    .font(.system(size: 13, weight: isOn ? .semibold : .regular))
            }
            .foregroundStyle(isOn ? Color.white : Color.textSecondary)
            .padding(.horizontal, 14)
            .frame(height: 34)
            .background(
                Capsule().fill(isOn ? Color.brandPrimary500 : Color.appCardBackground)
            )
            .overlay(
                Capsule().stroke(isOn ? Color.clear : Color.borderSoft, lineWidth: 0.8)
            )
        }
        .buttonStyle(PressableButtonStyle(scale: 0.95))
    }

    // MARK: - 来源行

    private func sourceRow(_ method: PaymentMethod) -> some View {
        let isSelected = selectedKey == method.storageKey
        let title = method.toolTitle(cardName: method.last4.flatMap { last4 in
            cards.first { $0.last4 == last4 }?.name
        })

        return Button {
            Haptics.selection()
            selectedKey = method.storageKey
            dismiss()
        } label: {
            HStack(spacing: 12) {
                Text(method.emoji)
                    .font(.system(size: 16))
                    .frame(width: 30, height: 30)
                    .background(Circle().fill(Color.appPillBackground))

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 14, weight: isSelected ? .semibold : .regular))
                        .foregroundStyle(Color.textPrimary)
                        .lineLimit(1)

                    if let subtitle = subtitleText(method) {
                        Text(subtitle)
                            .font(.system(size: 11))
                            .foregroundStyle(Color.textTertiary)
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 8)

                if isSelected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 17))
                        .foregroundStyle(Color.brandPrimary500)
                }
            }
            .padding(.horizontal, 14)
            .frame(height: 52)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableButtonStyle(scale: 0.99))
    }

    private func subtitleText(_ method: PaymentMethod) -> String? {
        switch method.tool {
        case .balance:
            return platform == .wechat ? "微信钱包里的钱" : "支付宝里的钱"
        case .huabei:
            return "这个月花、下个月还"
        case .credit:
            return method.last4 == nil ? "还没填尾号" : nil
        case .debit:
            return method.last4 == nil ? "不分具体哪张储蓄卡" : nil
        case .cash:
            return nil
        }
    }

    private var clearRow: some View {
        Button {
            Haptics.selection()
            selectedKey = nil
            dismiss()
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "minus.circle")
                    .font(.system(size: 14))
                Text("不记付款方式")
                    .font(.system(size: 13))
                Spacer()
            }
            .foregroundStyle(Color.textTertiary)
            .padding(.horizontal, 14)
            .frame(height: 44)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.appCardBackground)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(Color.borderSoft, lineWidth: 0.8)
            )
        }
        .buttonStyle(PressableButtonStyle(scale: 0.98))
    }

    private func hint(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11))
            .foregroundStyle(Color.textTertiary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 2)
    }

    private var questionText: String {
        switch platform {
        case .wechat: return "这笔钱是用微信里的哪张卡付的？"
        case .alipay: return "这笔钱是用支付宝里的哪个付的？"
        case .bank: return "这笔钱是直接刷的哪张卡？"
        case .cash: return "现金支付"
        }
    }
}

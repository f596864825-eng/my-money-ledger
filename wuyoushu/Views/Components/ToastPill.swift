import SwiftUI

/// 顶部轻提示气泡。1.6 秒自动消失，不拦截任何点击。
struct ToastPill: View {
    let message: String

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Color.brandPrimary600)

            Text(message)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color.textPrimary)
                .lineLimit(1)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(
            Capsule(style: .continuous)
                .fill(Color.appCardBackground)
                .shadow(color: Color.black.opacity(0.16), radius: 12, y: 4)
        )
        .overlay(
            Capsule(style: .continuous)
                .stroke(Color.borderSoft, lineWidth: 0.8)
        )
        .allowsHitTesting(false)
        .accessibilityAddTraits(.isStaticText)
    }
}

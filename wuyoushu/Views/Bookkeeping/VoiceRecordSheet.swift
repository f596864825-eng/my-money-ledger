import SwiftUI
import UIKit

/// 「说一句话就记账」的弹窗。
/// 说「昨天午饭花了三十五」→ 自动拆出 日期/金额/分类/备注，确认后填回记一笔页面。
struct VoiceRecordSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @StateObject private var service = VoiceDictationService()

    /// 用户点「填入账单」后把草稿交回记一笔页面
    let onApply: (VoiceBillDraft) -> Void

    @State private var draft: VoiceBillDraft?
    @State private var wasRecording = false
    @State private var permissionDenied = false
    @State private var isPulsing = false

    private let examples = ["昨天午饭花了 35", "打车 26 块", "收到工资 8000"]

    init(onApply: @escaping (VoiceBillDraft) -> Void) {
        self.onApply = onApply
    }

    var body: some View {
        VStack(spacing: 0) {
            topBar

            ScrollView(showsIndicators: false) {
                VStack(spacing: 18) {
                    transcriptCard
                    micArea
                    if draft == nil {
                        exampleRow
                    }

                    if permissionDenied {
                        permissionCard
                    } else if let message = service.errorMessage, draft == nil {
                        errorText(message)
                    }

                    if let draft {
                        previewCard(draft)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 6)
                .padding(.bottom, 24)
            }

            bottomBar
        }
        .background(Color.appPageBackground.ignoresSafeArea())
        .onChange(of: service.isRecording) { recording in
            if recording {
                wasRecording = true
                draft = nil
                startPulse()
            } else if wasRecording {
                wasRecording = false
                isPulsing = false
                if !service.transcript.isEmpty {
                    draft = VoiceBillParser.parse(service.transcript)
                    Haptics.success()
                }
            }
        }
        .onDisappear {
            service.stop()
        }
    }

    // MARK: - 顶部

    private var topBar: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("语音记账")
                    .font(.system(size: 19, weight: .bold, design: .rounded))
                    .foregroundStyle(Color.textPrimary)
                Text("说一句，自动填好金额和分类")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Color.textTertiary)
            }

            Spacer()

            Button {
                Haptics.selection()
                service.stop()
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(Color.textSecondary)
                    .frame(width: 30, height: 30)
                    .background(Circle().fill(Color.appCardMutedBackground))
            }
            .buttonStyle(PressableButtonStyle(scale: 0.92))
        }
        .padding(.horizontal, 20)
        .padding(.top, 18)
        .padding(.bottom, 10)
    }

    // MARK: - 识别文字

    private var transcriptCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: service.isRecording ? "waveform" : "text.quote")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(service.isRecording ? Color.brandPrimary600 : Color.textTertiary)
                Text(service.isRecording ? "正在听…" : "识别结果")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color.textTertiary)
            }

            Text(displayText)
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(service.transcript.isEmpty ? Color.textTertiary : Color.textPrimary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .lineSpacing(3)
                .animation(.easeInOut(duration: 0.15), value: service.transcript)
        }
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: 78, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color.appCardBackground)
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(Color.borderSoft, lineWidth: 0.8)
                )
        )
    }

    private var displayText: String {
        if !service.transcript.isEmpty { return service.transcript }
        return "点下面的麦克风，像说话一样记一笔。"
    }

    // MARK: - 麦克风

    private var micArea: some View {
        VStack(spacing: 10) {
            ZStack {
                if service.isRecording {
                    Circle()
                        .fill(Color.brandPrimary500.opacity(0.16))
                        .frame(width: 132, height: 132)
                        .scaleEffect(isPulsing ? 1.18 : 0.9)
                        .opacity(isPulsing ? 0.15 : 0.7)

                    Circle()
                        .fill(Color.brandPrimary500.opacity(0.22))
                        .frame(width: 108, height: 108)
                        .scaleEffect(isPulsing ? 1.1 : 0.95)
                }

                Button {
                    toggleRecording()
                } label: {
                    ZStack {
                        Circle()
                            .fill(
                                LinearGradient(
                                    colors: [Color.heroGradientTop, Color.heroGradientBottom],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                            .frame(width: 84, height: 84)
                            .shadow(color: Color.brandPrimary500.opacity(0.32), radius: 12, y: 5)

                        Image(systemName: service.isRecording ? "stop.fill" : "mic.fill")
                            .font(.system(size: 30, weight: .semibold))
                            .foregroundStyle(Color.white)
                    }
                }
                .buttonStyle(PressableButtonStyle(scale: 0.94))
            }
            .frame(height: 136)

            Text(service.isRecording ? "说完点一下停止" : "点一下开始说话")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Color.textTertiary)

            if service.isRecording {
                levelBars
            }
        }
    }

    /// 音量条：跟着麦克风声音起伏，让用户知道确实在收音
    private var levelBars: some View {
        HStack(spacing: 4) {
            ForEach(0..<9, id: \.self) { index in
                Capsule()
                    .fill(Color.brandPrimary500.opacity(0.7))
                    .frame(width: 4, height: barHeight(index))
            }
        }
        .frame(height: 22)
        .animation(.easeOut(duration: 0.12), value: service.level)
    }

    private func barHeight(_ index: Int) -> CGFloat {
        let position = CGFloat(index) / 8
        let weight = 1 - abs(position - 0.5) * 1.3
        let base: CGFloat = 4
        return base + CGFloat(service.level) * 18 * max(0.15, weight)
    }

    private var exampleRow: some View {
        HStack(spacing: 6) {
            ForEach(examples, id: \.self) { example in
                Text(example)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(Color.textSecondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(Capsule().fill(Color.appCardMutedBackground))
                    .lineLimit(1)
            }
        }
    }

    // MARK: - 结果预览

    private func previewCard(_ draft: VoiceBillDraft) -> some View {
        VStack(spacing: 0) {
            previewRow(title: "金额", value: amountText(draft), valueColor: draft.isIncome ? Color.incomeGreen : Color.expenseRed)
            divider
            previewRow(title: "类型", value: draft.isIncome ? "收入" : "支出", valueColor: Color.textPrimary)
            divider
            previewRow(
                title: "分类",
                value: categoryText(draft),
                valueColor: Color.textPrimary,
                iconKey: draft.categoryKey,
                iconEmoji: draft.categoryKey.flatMap { BookkeepingCategory.find(key: $0)?.emoji } ?? "📦"
            )
            divider
            previewRow(title: "备注", value: draft.note.isEmpty ? "未填" : draft.note, valueColor: Color.textPrimary)
            divider
            previewRow(title: "日期", value: dateText(draft.date), valueColor: Color.textPrimary)

            if let fundKey = draft.fundAccountKey, let fund = FundAccount.find(key: fundKey) {
                divider
                HStack(spacing: 12) {
                    Text("付款方式")
                        .font(.system(size: 13))
                        .foregroundStyle(Color.textSecondary)
                    Spacer(minLength: 8)
                    HStack(spacing: 5) {
                        if let method = PaymentMethod.fromStorage(fundKey) {
                            PaymentPlatformBadge(platform: method.platform, size: 14)
                        }
                        Text(fund.name)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Color.textPrimary)
                            .lineLimit(1)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 11)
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
    }

    private var divider: some View {
        Divider()
            .background(Color.borderSoft)
            .padding(.leading, 14)
    }

    private func previewRow(
        title: String,
        value: String,
        valueColor: Color,
        iconKey: String? = nil,
        iconEmoji: String = ""
    ) -> some View {
        HStack(spacing: 12) {
            Text(title)
                .font(.system(size: 13))
                .foregroundStyle(Color.textSecondary)
            Spacer(minLength: 8)
            HStack(spacing: 5) {
                if let iconKey {
                    CategoryIconView(key: iconKey, emoji: iconEmoji, size: 13)
                }
                Text(value)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(valueColor)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
    }

    private func amountText(_ draft: VoiceBillDraft) -> String {
        guard let amount = draft.amount else { return "没听清，填进去后手动补" }
        return String(format: "%@¥%.2f", draft.isIncome ? "+" : "-", amount)
    }

    private func categoryText(_ draft: VoiceBillDraft) -> String {
        guard let key = draft.categoryKey,
              let category = BookkeepingCategory.find(key: key) else {
            return "其他"
        }
        return category.localizedName
    }

    private func dateText(_ date: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return "今天" }
        if calendar.isDateInYesterday(date) { return "昨天" }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "M月d日"
        return formatter.string(from: date)
    }

    // MARK: - 权限 / 错误

    private var permissionCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("需要麦克风和语音识别权限")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color.textPrimary)
            Text("到系统设置里打开「麦克风」和「语音识别」，就可以用说话记账了。")
                .font(.system(size: 11))
                .foregroundStyle(Color.textSecondary)
                .fixedSize(horizontal: false, vertical: true)

            Button {
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    openURL(url)
                }
            } label: {
                Text("去设置")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.brandPrimary600)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Capsule().fill(Color.brandPrimary500.opacity(0.14)))
            }
            .buttonStyle(.plain)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color.expenseRed.opacity(0.08))
        )
    }

    private func errorText(_ message: String) -> some View {
        Text(message)
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(Color.expenseRed)
            .frame(maxWidth: .infinity, alignment: .center)
    }

    // MARK: - 底部按钮

    private var bottomBar: some View {
        HStack(spacing: 10) {
            if draft != nil {
                Button {
                    Haptics.selection()
                    draft = nil
                    service.reset()
                } label: {
                    Text("重新说")
                        .font(.system(size: 15, weight: .semibold, design: .rounded))
                        .foregroundStyle(Color.brandPrimary600)
                        .frame(maxWidth: .infinity)
                        .frame(height: 48)
                        .background(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .fill(Color.appCardMutedBackground)
                        )
                }
                .buttonStyle(PressableButtonStyle(scale: 0.97))

                Button {
                    applyDraft()
                } label: {
                    Text("填入账单")
                        .font(.system(size: 15, weight: .bold, design: .rounded))
                        .foregroundStyle(Color.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 48)
                        .background(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .fill(Color.actionPrimary)
                        )
                }
                .buttonStyle(PressableButtonStyle(scale: 0.97))
            } else {
                Button {
                    toggleRecording()
                } label: {
                    Text(service.isRecording ? "停止识别" : "开始说话")
                        .font(.system(size: 15, weight: .bold, design: .rounded))
                        .foregroundStyle(Color.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 48)
                        .background(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .fill(service.isRecording ? Color.warningOrange : Color.actionPrimary)
                        )
                }
                .buttonStyle(PressableButtonStyle(scale: 0.97))
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 10)
        .padding(.bottom, 24)
        .background(Color.appPageBackground)
    }

    // MARK: - 动作

    private func toggleRecording() {
        if service.isRecording {
            Haptics.tap()
            service.stop()
            return
        }

        permissionDenied = false
        Task { @MainActor in
            let granted = await service.requestPermission()
            guard granted else {
                permissionDenied = true
                return
            }
            service.start()
        }
    }

    private func startPulse() {
        isPulsing = false
        withAnimation(.easeInOut(duration: 1).repeatForever(autoreverses: true)) {
            isPulsing = true
        }
    }

    private func applyDraft() {
        guard let draft else { return }
        Haptics.success()
        service.stop()
        onApply(draft)
        dismiss()
    }
}

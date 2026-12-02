import SwiftUI
import UIKit
import CoreData

/// 右下角悬浮的语音记账球（参照一木记账的悬浮入口）。
/// 点一下 → 浮出一个小窗 → 说一句 → 自动拆出金额/分类/日期/付款方式 → 直接记下或改一改。
///
/// 挂载在 `MainTabView` 的最外层，四个 Tab 都能用，不占界面空间。
struct VoiceFloatingAssistant: View {
    /// 底部悬浮 TabBar 占掉的高度，球和浮窗要浮在它上方
    let barReservedHeight: CGFloat

    @Environment(\.managedObjectContext) private var viewContext
    @EnvironmentObject private var router: AppRouter
    @StateObject private var service = VoiceDictationService()

    @State private var isExpanded = false
    @State private var draft: VoiceBillDraft?
    @State private var permissionDenied = false
    @State private var isPulsing = false
    @State private var saveError: String?
    @State private var toast: String?
    @State private var isSaving = false

    /// 悬浮球可以沿右边上下拖，位置记在本地，下次打开还在原处
    @AppStorage("voiceAssistantBallLift") private var storedLift: Double = 0
    @State private var dragLift: CGFloat = 0

    private let ballSize: CGFloat = 56
    private let ballChrome: CGFloat = 22
    private let maxLift: CGFloat = 240
    private let examples = "例如：昨天午饭花了三十五"

    // MARK: - Body

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            if isExpanded {
                Color.black.opacity(0.06)
                    .ignoresSafeArea()
                    .transition(.opacity)
                    .onTapGesture { collapse() }
            }

            VStack(alignment: .trailing, spacing: 10) {
                if isExpanded {
                    panel
                        .transition(
                            .scale(scale: 0.86, anchor: .bottomTrailing)
                                .combined(with: .opacity)
                        )
                }

                if let toast {
                    toastPill(toast)
                        .transition(.opacity.combined(with: .move(edge: .bottom)))
                }

                ball
            }
            .padding(.trailing, 16)
            .padding(.bottom, barReservedHeight + 12)
            .offset(y: -currentLift)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
        .animation(.spring(response: 0.34, dampingFraction: 0.82), value: isExpanded)
        .onChange(of: service.isRecording) { recording in
            if recording {
                draft = nil
                saveError = nil
                startPulse()
                return
            }

            isPulsing = false
            guard isExpanded, !service.transcript.isEmpty else { return }
            draft = VoiceBillParser.parse(service.transcript)
            Haptics.success()
        }
        .onAppear {
            storedLift = Double(clampLift(CGFloat(storedLift)))
        }
        .onDisappear {
            service.stop()
        }
    }

    // MARK: - 悬浮球

    private var ball: some View {
        ZStack {
            if service.isRecording {
                Circle()
                    .fill(Color.expenseRed.opacity(0.20))
                    .frame(width: ballSize + ballChrome, height: ballSize + ballChrome)
                    .scaleEffect(isPulsing ? 1.14 : 0.92)
                    .opacity(isPulsing ? 0.12 : 0.75)
            }

            Circle()
                .fill(
                    LinearGradient(
                        colors: [Color.heroGradientTop, Color.heroGradientBottom],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .frame(width: ballSize, height: ballSize)
                .overlay(
                    Circle().stroke(Color.white.opacity(0.45), lineWidth: 1)
                )
                .shadow(color: Color.brandPrimary500.opacity(0.36), radius: 12, y: 6)
                .shadow(color: Color.black.opacity(0.10), radius: 4, y: 2)

            Image(systemName: service.isRecording ? "waveform" : "mic.fill")
                .font(.system(size: 21, weight: .semibold))
                .foregroundStyle(Color.white)
        }
        .frame(width: ballSize + ballChrome, height: ballSize + ballChrome)
        .contentShape(Circle())
        .onTapGesture {
            if isExpanded {
                collapse()
            } else {
                expand()
            }
        }
        .gesture(dragGesture)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("语音记账")
        .accessibilityAddTraits(.isButton)
    }

    private var dragGesture: some Gesture {
        DragGesture(minimumDistance: 12, coordinateSpace: .global)
            .onChanged { value in
                dragLift = -value.translation.height
            }
            .onEnded { _ in
                let target = clampLift(CGFloat(storedLift) + dragLift)
                storedLift = Double(target)
                withAnimation(.spring(response: 0.28, dampingFraction: 0.8)) {
                    dragLift = 0
                }
            }
    }

    private var currentLift: CGFloat {
        clampLift(CGFloat(storedLift) + dragLift)
    }

    private func clampLift(_ lift: CGFloat) -> CGFloat {
        min(max(lift, 0), maxLift)
    }

    // MARK: - 浮窗

    private var panelWidth: CGFloat {
        min(max(UIScreen.main.bounds.width - 32, 300), 380)
    }

    private var panel: some View {
        VStack(alignment: .leading, spacing: 12) {
            panelHeader
            transcriptBox

            if service.isRecording {
                levelBars
            }

            if let draft {
                draftSummary(draft)
            } else if permissionDenied {
                permissionBox
            } else if let message = service.errorMessage {
                errorLine(message)
            } else {
                Text(examples)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Color.textTertiary)
            }

            if let saveError {
                errorLine(saveError)
            }

            actionRow
        }
        .padding(16)
        .frame(width: panelWidth)
        .background(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(Color.appCardBackground)
                .overlay(
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .stroke(Color.borderSoft, lineWidth: 0.8)
                )
        )
        .shadow(color: Color.black.opacity(0.14), radius: 24, x: 0, y: 10)
    }

    private var panelHeader: some View {
        HStack(spacing: 9) {
            ZStack {
                Circle()
                    .fill(Color.brandPrimary500.opacity(0.16))
                    .frame(width: 28, height: 28)
                Image(systemName: service.isRecording ? "waveform" : "mic.fill")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(Color.brandPrimary600)
            }

            VStack(alignment: .leading, spacing: 1) {
                Text("语音记账")
                    .font(.system(size: 14, weight: .bold, design: .rounded))
                    .foregroundStyle(Color.textPrimary)
                Text(statusText)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(Color.textTertiary)
            }

            Spacer(minLength: 6)

            Button {
                Haptics.selection()
                collapse()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(Color.textSecondary)
                    .frame(width: 26, height: 26)
                    .background(Circle().fill(Color.appCardMutedBackground))
            }
            .buttonStyle(PressableButtonStyle(scale: 0.9))
        }
    }

    private var statusText: String {
        if permissionDenied { return "没有麦克风权限" }
        if service.isRecording { return "正在听，说完点「说完了」" }
        if draft != nil { return "识别完成，确认一下" }
        return "点麦克风说一句"
    }

    private var transcriptBox: some View {
        Text(service.transcript.isEmpty ? "点下面的按钮，像说话一样记一笔" : service.transcript)
            .font(.system(size: 15, weight: .medium))
            .foregroundStyle(service.transcript.isEmpty ? Color.textTertiary : Color.textPrimary)
            .lineLimit(3)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 12)
            .padding(.vertical, 11)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.appCardMutedBackground)
            )
            .animation(.easeInOut(duration: 0.15), value: service.transcript)
    }

    private var levelBars: some View {
        HStack(spacing: 4) {
            ForEach(0..<11, id: \.self) { index in
                Capsule()
                    .fill(Color.brandPrimary500.opacity(0.72))
                    .frame(width: 4, height: barHeight(index))
            }
        }
        .frame(height: 20)
        .animation(.easeOut(duration: 0.12), value: service.level)
    }

    private func barHeight(_ index: Int) -> CGFloat {
        let position = CGFloat(index) / 10
        let weight = 1 - abs(position - 0.5) * 1.3
        return 4 + CGFloat(service.level) * 16 * max(0.18, weight)
    }

    // MARK: - 识别结果

    private func draftSummary(_ draft: VoiceBillDraft) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(amountText(draft))
                    .font(.system(size: 22, weight: .bold, design: .rounded))
                    .foregroundStyle(draft.isIncome ? Color.incomeGreen : Color.expenseRed)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)

                Spacer(minLength: 6)

                if let category = category(of: draft) {
                    Text("\(category.emoji) \(category.localizedName)")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color.textSecondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(Color.appCardMutedBackground))
                }
            }

            HStack(spacing: 6) {
                metaTag(dateText(draft.date))
                if let fundText = fundAccountText(draft) {
                    metaTag(fundText)
                }
                if !draft.note.isEmpty {
                    metaTag(String(draft.note.prefix(8)))
                }
                Spacer(minLength: 0)
            }
        }
    }

    private func metaTag(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 10, weight: .medium))
            .foregroundStyle(Color.textTertiary)
            .lineLimit(1)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(Capsule().fill(Color.appCardMutedBackground))
    }

    private func amountText(_ draft: VoiceBillDraft) -> String {
        guard let amount = draft.amount else { return "金额待补" }
        return String(format: "%@¥%.2f", draft.isIncome ? "+" : "−", amount)
    }

    private func category(of draft: VoiceBillDraft) -> BookkeepingCategory? {
        let key = VoiceBillCommitter.resolvedCategoryKey(for: draft)
        return BookkeepingCategory.find(key: key)
    }

    private func fundAccountText(_ draft: VoiceBillDraft) -> String? {
        guard let key = draft.fundAccountKey, let fund = FundAccount.find(key: key) else { return nil }
        return fund.name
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

    // MARK: - 按钮

    @ViewBuilder
    private var actionRow: some View {
        if draft != nil {
            HStack(spacing: 8) {
                Button {
                    Haptics.tap()
                    resetForRetry()
                } label: {
                    Image(systemName: "arrow.counterclockwise")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Color.textSecondary)
                        .frame(width: 44, height: 44)
                        .background(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(Color.appCardMutedBackground)
                        )
                }
                .buttonStyle(PressableButtonStyle(scale: 0.94))
                .accessibilityLabel("重新说")

                Button {
                    Haptics.selection()
                    editDraft()
                } label: {
                    Text("改一改")
                        .font(.system(size: 14, weight: .semibold, design: .rounded))
                        .foregroundStyle(Color.brandPrimary600)
                        .frame(maxWidth: .infinity)
                        .frame(height: 44)
                        .background(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(Color.brandPrimary500.opacity(0.12))
                        )
                }
                .buttonStyle(PressableButtonStyle(scale: 0.96))

                Button {
                    commitDraft()
                } label: {
                    Text(isSaving ? "记下中…" : "记下")
                        .font(.system(size: 14, weight: .bold, design: .rounded))
                        .foregroundStyle(Color.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 44)
                        .background(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(Color.actionPrimary)
                        )
                }
                .buttonStyle(PressableButtonStyle(scale: 0.96))
                .disabled(isSaving)
            }
        } else {
            Button {
                toggleListening()
            } label: {
                Text(service.isRecording ? "说完了" : "开始说话")
                    .font(.system(size: 15, weight: .bold, design: .rounded))
                    .foregroundStyle(Color.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 46)
                    .background(
                        RoundedRectangle(cornerRadius: 13, style: .continuous)
                            .fill(service.isRecording ? Color.warningOrange : Color.actionPrimary)
                    )
            }
            .buttonStyle(PressableButtonStyle(scale: 0.97))
        }
    }

    // MARK: - 权限 / 错误

    private var permissionBox: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("需要麦克风和语音识别权限")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Color.textPrimary)
            Text("到系统设置里打开这两项，就能用说话记账了。")
                .font(.system(size: 10))
                .foregroundStyle(Color.textSecondary)
                .fixedSize(horizontal: false, vertical: true)

            Button {
                guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
                UIApplication.shared.open(url)
            } label: {
                Text("去设置")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.brandPrimary600)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 5)
                    .background(Capsule().fill(Color.brandPrimary500.opacity(0.14)))
            }
            .buttonStyle(.plain)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.expenseRed.opacity(0.08))
        )
    }

    private func errorLine(_ message: String) -> some View {
        Text(message)
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(Color.expenseRed)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func toastPill(_ text: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 12, weight: .bold))
            Text(text)
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                .lineLimit(1)
        }
        .foregroundStyle(Color.white)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(
            Capsule().fill(Color.actionPrimary)
        )
        .padding(.trailing, 2)
    }

    // MARK: - 动作

    private func expand() {
        Haptics.tap()
        draft = nil
        saveError = nil
        permissionDenied = false
        service.reset()
        withAnimation(.spring(response: 0.34, dampingFraction: 0.82)) {
            isExpanded = true
        }
        startListening()
    }

    private func collapse() {
        service.stop()
        withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
            isExpanded = false
        }
        draft = nil
        saveError = nil
        permissionDenied = false
    }

    private func toggleListening() {
        if service.isRecording {
            Haptics.tap()
            service.stop()
            return
        }
        startListening()
    }

    private func startListening() {
        guard !service.isRecording else { return }
        permissionDenied = false
        saveError = nil
        Task { @MainActor in
            let granted = await service.requestPermission()
            guard granted else {
                permissionDenied = true
                Haptics.warning()
                return
            }
            service.start()
        }
    }

    private func resetForRetry() {
        draft = nil
        saveError = nil
        service.reset()
        startListening()
    }

    private func startPulse() {
        isPulsing = false
        withAnimation(.easeInOut(duration: 1).repeatForever(autoreverses: true)) {
            isPulsing = true
        }
    }

    private func editDraft() {
        guard let draft else { return }
        service.stop()
        isExpanded = false
        self.draft = nil
        router.presentQuickRecord(withVoiceDraft: draft)
    }

    private func commitDraft() {
        guard let draft, !isSaving else { return }

        if draft.amount == nil {
            Haptics.warning()
            saveError = VoiceBillCommitter.Failure.missingAmount.message
            return
        }

        isSaving = true
        service.stop()

        switch VoiceBillCommitter.commit(draft, in: viewContext) {
        case .success:
            Haptics.success()
            isSaving = false
            self.draft = nil
            showToast(toastText(for: draft))
            collapse()
        case .failure(let failure):
            Haptics.warning()
            isSaving = false
            saveError = failure.message
        }
    }

    private func toastText(for draft: VoiceBillDraft) -> String {
        let amount = draft.amount ?? 0
        let direction = draft.isIncome ? "收入" : "支出"
        return String(format: "已记下 %@ ¥%.2f", direction, amount)
    }

    private func showToast(_ text: String) {
        withAnimation(.easeInOut(duration: 0.2)) {
            toast = text
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.4) {
            withAnimation(.easeInOut(duration: 0.2)) {
                if toast == text {
                    toast = nil
                }
            }
        }
    }
}

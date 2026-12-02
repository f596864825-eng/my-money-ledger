import SwiftUI

/// 一行账单的滑动操作。
/// - 从右往左滑 → 露出 `trailing`（删除）
/// - 从左往右滑 → 露出 `leading`（编辑）
struct SwipeActionItem {
    let title: String
    let systemImage: String
    let tint: Color
    let action: () -> Void

    init(title: String, systemImage: String, tint: Color, action: @escaping () -> Void) {
        self.title = title
        self.systemImage = systemImage
        self.tint = tint
        self.action = action
    }
}

/// 自绘卡片里的「滑动露出按钮」容器。
///
/// 为什么不用 `.swipeActions`：它只对 `List` 生效，而账单列表是 ScrollView + 自绘卡片。
/// 为什么用 `simultaneousGesture`：普通 `gesture` 会抢走外层 ScrollView 的纵向滚动，
/// 同时识别之后纵向仍然交给列表滚动，横向才移动卡片。
struct SwipeActionRow<Content: View>: View {
    /// 这一行的身份，用来和「当前打开的行」比对
    private let rowID: UUID
    /// 同一个列表里当前被滑开的那一行；滑开新的一行时，上一行会自动收回
    private let openRowID: UUID?
    /// 把「当前打开的行」写回列表
    private let setOpenRowID: ((UUID?) -> Void)?

    private let leading: SwipeActionItem?
    private let trailing: SwipeActionItem?
    private let cornerRadius: CGFloat
    private let content: () -> Content

    /// 卡片当前横向位移：负数=左滑（露出删除），正数=右滑（露出编辑）
    @State private var offset: CGFloat = 0
    @State private var dragStartOffset: CGFloat = 0
    @State private var isTracking = false

    private let actionWidth: CGFloat = 76
    /// 滑过 actionWidth 的多少倍就直接执行动作（全滑）
    private let fullSwipeRatio: CGFloat = 2.0

    init(
        rowID: UUID,
        openRowID: UUID? = nil,
        setOpenRowID: ((UUID?) -> Void)? = nil,
        leading: SwipeActionItem? = nil,
        trailing: SwipeActionItem? = nil,
        cornerRadius: CGFloat = 10,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.rowID = rowID
        self.openRowID = openRowID
        self.setOpenRowID = setOpenRowID
        self.leading = leading
        self.trailing = trailing
        self.cornerRadius = cornerRadius
        self.content = content
    }

    private var maxLeading: CGFloat { leading == nil ? 0 : actionWidth }
    private var maxTrailing: CGFloat { trailing == nil ? 0 : actionWidth }

    var body: some View {
        ZStack(alignment: .leading) {
            actionLayer
            content()
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.appCardBackground)
                .overlay(tapToCloseLayer)
                .offset(x: offset)
        }
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .contentShape(Rectangle())
        .simultaneousGesture(swipeGesture)
        .onChange(of: openRowID) { newValue in
            // 别的行被滑开了，这一行自动收回
            guard newValue != rowID, offset != 0 else { return }
            close(animated: true)
        }
    }

    /// 告诉列表「现在是我被滑开了」，别的行收到后会自己收回
    private func claimOpenSlot() {
        guard openRowID != rowID else { return }
        setOpenRowID?(rowID)
    }

    private func releaseOpenSlot() {
        guard openRowID == rowID else { return }
        setOpenRowID?(nil)
    }

    // MARK: - 底下露出的按钮

    private var actionLayer: some View {
        HStack(spacing: 0) {
            if let leading {
                actionButton(leading)
            }
            Spacer(minLength: 0)
            if let trailing {
                actionButton(trailing)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func actionButton(_ item: SwipeActionItem) -> some View {
        Button {
            close(animated: true)
            Haptics.tap()
            item.action()
        } label: {
            VStack(spacing: 3) {
                Image(systemName: item.systemImage)
                    .font(.system(size: 15, weight: .semibold))
                Text(item.title)
                    .font(.system(size: 11, weight: .semibold))
            }
            .foregroundColor(.white)
            .frame(width: actionWidth)
            .frame(maxHeight: .infinity)
            .background(item.tint)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// 卡片已经滑开时，点卡片本身先收回，不会误触进详情
    @ViewBuilder
    private var tapToCloseLayer: some View {
        if offset != 0 {
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture { close(animated: true) }
        }
    }

    // MARK: - 手势

    private var swipeGesture: some Gesture {
        DragGesture(minimumDistance: 8, coordinateSpace: .local)
            .onChanged { value in
                let dx = value.translation.width
                let dy = value.translation.height

                if !isTracking {
                    // 纵向为主的手势交给列表滚动，不接管
                    guard abs(dx) > abs(dy) * 1.2, abs(dx) > 8 else {
                        // 列表在滚：顺手把别的行滑开的收回，免得一堆开着
                        if abs(dy) > abs(dx), openRowID != nil, openRowID != rowID {
                            setOpenRowID?(nil)
                        }
                        return
                    }
                    isTracking = true
                    dragStartOffset = offset
                    claimOpenSlot()
                }

                var target = dragStartOffset + dx
                if maxLeading == 0 {
                    target = min(target, 0)
                } else if target > maxLeading {
                    target = maxLeading + (target - maxLeading) * 0.3
                }
                if maxTrailing == 0 {
                    target = max(target, 0)
                } else if target < -maxTrailing {
                    target = -maxTrailing + (target + maxTrailing) * 0.3
                }
                offset = target
            }
            .onEnded { _ in
                guard isTracking else {
                    // 如果这一下是纵向滚动，顺手把已经滑开的卡片收回去
                    if offset != 0 { close(animated: true) }
                    return
                }
                isTracking = false
                finishSwipe()
            }
    }

    private func finishSwipe() {
        if offset <= -actionWidth * fullSwipeRatio, let trailing {
            close(animated: false)
            Haptics.warning()
            trailing.action()
            return
        }
        if offset >= actionWidth * fullSwipeRatio, let leading {
            close(animated: false)
            Haptics.tap()
            leading.action()
            return
        }
        if offset <= -actionWidth * 0.45, trailing != nil {
            snap(to: -actionWidth)
            return
        }
        if offset >= actionWidth * 0.45, leading != nil {
            snap(to: actionWidth)
            return
        }
        close(animated: true)
    }

    private func snap(to value: CGFloat) {
        withAnimation(DS.Motion.snappy) { offset = value }
    }

    private func close(animated: Bool) {
        releaseOpenSlot()
        if animated {
            withAnimation(DS.Motion.snappy) { offset = 0 }
        } else {
            offset = 0
        }
    }
}

/// 删除后的「撤销」提示条，5 秒后自动消失。
struct UndoToast: View {
    let message: String
    var actionTitle: String = "撤销"
    let action: () -> Void
    let onExpire: () -> Void

    private static let lifetime: TimeInterval = 5

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "trash.circle.fill")
                .font(.system(size: 16, weight: .semibold))
                .foregroundColor(Color.expenseRed)

            Text(message)
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(Color.textPrimary)
                .lineLimit(1)

            Spacer(minLength: 4)

            Button(action: action) {
                Text(actionTitle)
                    .font(.system(size: 13, weight: .bold))
                    .foregroundColor(Color.brandPrimary600)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Capsule().fill(Color.brandPrimary500.opacity(0.14)))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color.appCardBackground)
                .shadow(color: Color.black.opacity(0.12), radius: 14, y: 6)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Color.borderSoft, lineWidth: 0.8)
        )
        .onAppear {
            DispatchQueue.main.asyncAfter(deadline: .now() + UndoToast.lifetime) {
                onExpire()
            }
        }
    }
}

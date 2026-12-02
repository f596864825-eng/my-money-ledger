import SwiftUI
import CoreData

/// 「钱去哪了」：把一个月拆成「跑不掉的底盘」+「自己选的花销」，
/// 再用「重复的小事」和「和上月比」把看不见的钱说出来。
struct WhereaboutsView: View {
    @Environment(\.dismiss) private var dismiss

    @FetchRequest(
        sortDescriptors: [NSSortDescriptor(keyPath: \BookkeepingTransaction.date, ascending: false)],
        animation: .default
    )
    private var allTransactions: FetchedResults<BookkeepingTransaction>

    @ObservedObject private var accountStore = MoneyAccountStore.shared

    @State private var selectedMonth: Date
    @State private var report: WhereaboutsReport?

    init(initialMonth: Date = Date()) {
        _selectedMonth = State(initialValue: initialMonth.startOfMonth)
    }

    private var screenWidth: CGFloat { UIScreen.main.bounds.width }
    private var pagePadding: CGFloat { Constants.Layout.pageHorizontalPadding(for: screenWidth) }
    private var isCurrentMonth: Bool { selectedMonth.startOfMonth == Date().startOfMonth }

    private static let monthFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "yyyy年M月"
        return formatter
    }()

    // MARK: - Body

    var body: some View {
        VStack(spacing: 0) {
            navigationBar
            monthSwitcher

            if let report {
                if report.isEmpty {
                    emptyState
                    Spacer(minLength: 0)
                } else {
                    content(report)
                }
            } else {
                Spacer(minLength: 0)
            }
        }
        .background(Color.appPageBackground.ignoresSafeArea())
        .navigationBarHidden(true)
        .onAppear { recompute() }
        .onChange(of: selectedMonth) { _ in recompute() }
        .onReceive(NotificationCenter.default.publisher(for: .NSManagedObjectContextDidSave)) { _ in
            DispatchQueue.main.async { recompute() }
        }
    }

    // MARK: - 顶部

    private var navigationBar: some View {
        HStack(spacing: 12) {
            Button {
                Haptics.selection()
                dismiss()
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(Color.textPrimary)
                    .frame(width: 36, height: 36)
                    .background(Circle().fill(Color.appCardBackground))
            }
            .buttonStyle(PressableButtonStyle(scale: 0.92))

            VStack(alignment: .leading, spacing: 1) {
                Text("钱去哪了")
                    .font(.system(size: 20, weight: .bold, design: .rounded))
                    .foregroundStyle(Color.textPrimary)
                Text(subtitleText)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Color.textTertiary)
            }

            Spacer()

            if !isCurrentMonth {
                Button {
                    Haptics.selection()
                    withAnimation(.easeInOut(duration: 0.18)) {
                        selectedMonth = Date().startOfMonth
                    }
                } label: {
                    Text("回到本月")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Color.brandPrimary600)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(
                            Capsule().fill(Color.brandPrimary500.opacity(0.12))
                        )
                }
                .buttonStyle(PressableButtonStyle(scale: 0.94))
            }
        }
        .padding(.horizontal, pagePadding)
        .padding(.top, 6)
        .padding(.bottom, 4)
    }

    private var subtitleText: String {
        guard let report = report else { return "正在算…" }
        return "\(report.transactionCount) 笔支出 · 记了 \(report.activeDays) 天"
    }

    private var monthSwitcher: some View {
        HStack(spacing: 0) {
            monthArrow(icon: "chevron.left", enabled: true) { shiftMonth(-1) }

            Text(Self.monthFormatter.string(from: selectedMonth))
                .font(.system(size: 17, weight: .bold, design: .rounded))
                .foregroundStyle(Color.textPrimary)
                .frame(maxWidth: .infinity)

            monthArrow(icon: "chevron.right", enabled: !isCurrentMonth) { shiftMonth(1) }
        }
        .padding(.horizontal, pagePadding)
        .padding(.vertical, 6)
    }

    private func monthArrow(icon: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button {
            guard enabled else { return }
            Haptics.selection()
            action()
        } label: {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(enabled ? Color.brandPrimary600 : Color.textTertiary.opacity(0.4))
                .frame(width: 40, height: 36)
                .background(Circle().fill(Color.appCardBackground))
                .opacity(enabled ? 1 : 0.5)
        }
        .buttonStyle(PressableButtonStyle(scale: 0.92))
        .disabled(!enabled)
    }

    private var emptyState: some View {
        EmptyStateView(
            icon: "chart.pie",
            title: "这个月还没有支出",
            message: isCurrentMonth
                ? "记几笔再回来看，它会告诉你钱都去哪了。"
                : "这个月没有支出记录，可以用上方箭头换个看。"
        )
        .padding(.top, 40)
    }

    // MARK: - 主体

    private func content(_ report: WhereaboutsReport) -> some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 12) {
                heroCard(report)
                fixedCard(report)
                bucketsCard(report)
                repeatsCard(report)

                if let comparison = report.comparison {
                    comparisonCard(comparison)
                }

                if !report.hasEnoughData {
                    hintCard(report)
                }

                creditCardLine

                Text("只统计支出；转账和退款不计入。底盘是按「同一笔钱每月重复」认出来的，认错了欢迎来骂我。")
                    .font(.system(size: 10.5))
                    .foregroundStyle(Color.textTertiary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 12)
                    .padding(.top, 2)
            }
            .padding(.horizontal, pagePadding)
            .padding(.top, 6)
            .padding(.bottom, DS.Space.xxl)
        }
    }

    // MARK: - 一睁眼就没了的钱

    private func heroCard(_ report: WhereaboutsReport) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("一睁眼就没了的钱")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Color.white.opacity(0.78))

            Text(money(report.fixedTotal))
                .font(.dsAmount(34, weight: .bold))
                .foregroundStyle(Color.white)
                .lineLimit(1)
                .minimumScaleFactor(0.6)

            Text("占本月支出的 \(percentText(report.fixedShare))，这部分其实轮不到你决定。")
                .font(.system(size: 12))
                .foregroundStyle(Color.white.opacity(0.82))
                .fixedSize(horizontal: false, vertical: true)

            Rectangle()
                .fill(Color.white.opacity(0.22))
                .frame(height: 0.8)
                .padding(.vertical, 2)

            HStack(alignment: .firstTextBaseline) {
                Text("真正由你决定")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.78))
                Spacer()
                Text(money(report.flexibleTotal))
                    .font(.dsAmount(18, weight: .bold))
                    .foregroundStyle(Color.white)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            LinearGradient(
                colors: [Color.homeHeroGradientTop, Color.homeHeroGradientBottom],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        )
        .clipShape(RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous))
    }

    // MARK: - 底盘明细

    private func fixedCard(_ report: WhereaboutsReport) -> some View {
        VStack(spacing: 0) {
            cardHeader(
                title: "底盘明细",
                trailing: report.fixedItems.isEmpty ? nil : "\(report.fixedItems.count) 项"
            )
            .padding(.bottom, report.fixedItems.isEmpty ? 0 : 2)

            if report.fixedItems.isEmpty {
                Text("还没认出固定支出。记满两个月，房租、房贷、订阅这类会自己归到这里。")
                    .font(.system(size: 12))
                    .foregroundStyle(Color.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 4)
            } else {
                ForEach(Array(report.fixedItems.prefix(6).enumerated()), id: \.element.id) { index, item in
                    HStack(spacing: 10) {
                        Text(item.emoji)
                            .font(.system(size: 15))
                            .frame(width: 30, height: 30)
                            .background(Circle().fill(Color.secondaryCardBackground))

                        VStack(alignment: .leading, spacing: 1) {
                            Text(item.title)
                                .font(.system(size: 14, weight: .medium))
                                .foregroundStyle(Color.textPrimary)
                                .lineLimit(1)
                            Text(item.detail)
                                .font(.system(size: 10.5))
                                .foregroundStyle(Color.textTertiary)
                        }

                        Spacer(minLength: 8)

                        Text(money(item.amount))
                            .font(.dsAmount(14, weight: .semibold))
                            .foregroundStyle(Color.textPrimary)
                    }
                    .padding(.vertical, 7)

                    if index != min(report.fixedItems.count, 6) - 1 {
                        Divider().background(Color.borderSoft).padding(.leading, 40)
                    }
                }

                if report.fixedItems.count > 6 {
                    Text("还有 \(report.fixedItems.count - 6) 项没列出来")
                        .font(.system(size: 11))
                        .foregroundStyle(Color.textTertiary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.top, 6)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: DS.Radius.group, style: .continuous)
                .fill(Color.appCardBackground)
        )
    }

    // MARK: - 剩下的钱

    private func bucketsCard(_ report: WhereaboutsReport) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            cardHeader(title: "剩下的钱去哪了", trailing: nil)

            if report.buckets.isEmpty {
                Text("这个月几乎全是固定支出，没有可以自己决定的部分。")
                    .font(.system(size: 12))
                    .foregroundStyle(Color.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                ForEach(report.buckets) { bucket in
                    bucketRow(bucket, flexibleTotal: report.flexibleTotal)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: DS.Radius.group, style: .continuous)
                .fill(Color.appCardBackground)
        )
    }

    private func bucketRow(_ bucket: WhereaboutsReport.Bucket, flexibleTotal: Double) -> some View {
        let ratio = flexibleTotal > 0 ? min(max(bucket.amount / flexibleTotal, 0), 1) : 0

        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(bucket.emoji)
                    .font(.system(size: 13))

                Text(bucket.title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.textPrimary)

                Spacer(minLength: 8)

                Text(money(bucket.amount))
                    .font(.dsAmount(14, weight: .semibold))
                    .foregroundStyle(Color.textPrimary)

                Text(percentText(ratio))
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Color.textTertiary)
                    .frame(width: 38, alignment: .trailing)
            }

            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.borderSoft)
                    Capsule()
                        .fill(color(for: bucket.id))
                        .frame(width: max(geometry.size.width * ratio, ratio > 0 ? 4 : 0))
                }
            }
            .frame(height: 5)

            Text(bucket.sentence)
                .font(.system(size: 10.5))
                .foregroundStyle(Color.textTertiary)
        }
    }

    private func color(for bucketID: String) -> Color {
        switch bucketID {
        case "eat": return Color.semanticWarning
        case "living": return Color.brandPrimary500
        case "want": return Color.semanticInfo
        default: return Color.semanticDanger
        }
    }

    // MARK: - 重复的小事

    @ViewBuilder
    private func repeatsCard(_ report: WhereaboutsReport) -> some View {
        if !report.repeats.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                cardHeader(title: "重复的小事", trailing: "年化")

                ForEach(Array(report.repeats.enumerated()), id: \.element.id) { index, item in
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 8) {
                            Text(item.emoji)
                                .font(.system(size: 13))
                            Text(item.title)
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(Color.textPrimary)
                                .lineLimit(1)
                            Spacer(minLength: 8)
                            Text("本月 \(item.count) 次")
                                .font(.system(size: 11))
                                .foregroundStyle(Color.textTertiary)
                        }

                        HStack(spacing: 6) {
                            Text(money(item.total))
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(Color.textSecondary)
                            Text("·")
                                .font(.system(size: 10))
                                .foregroundStyle(Color.textTertiary)
                            Text("按这个节奏一年约 \(money(item.annual))")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(Color.brandPrimary600)
                        }
                    }

                    if index != report.repeats.count - 1 {
                        Divider().background(Color.borderSoft)
                    }
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: DS.Radius.group, style: .continuous)
                    .fill(Color.appCardBackground)
            )
        }
    }

    // MARK: - 和上月比

    private func comparisonCard(_ comparison: WhereaboutsReport.Comparison) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: comparison.delta > 0 ? "arrow.up.right" : "arrow.down.right")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(comparison.delta > 0 ? Color.expenseRed : Color.incomeGreen)
                Text("和上月比")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.textSecondary)
                Spacer()
            }

            Text(comparison.headline)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(Color.textPrimary)
                .fixedSize(horizontal: false, vertical: true)

            if let reason = comparison.reason {
                Text(reason)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(comparison.delta > 0 ? Color.expenseRed : Color.incomeGreen)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let detail = comparison.detail {
                Text(detail)
                    .font(.system(size: 12))
                    .foregroundStyle(Color.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: DS.Radius.group, style: .continuous)
                .fill(Color.pastelTeal)
        )
    }

    // MARK: - 数据不足提示

    private func hintCard(_ report: WhereaboutsReport) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "hourglass")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Color.textTertiary)
            Text("这个月只记了 \(report.activeDays) 天，规律还看不太清。再记几天，「重复的小事」会自己冒出来。")
                .font(.system(size: 11.5))
                .foregroundStyle(Color.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: DS.Radius.chip + 4, style: .continuous)
                .fill(Color.secondaryCardBackground)
        )
    }

    // MARK: - 信用卡待还

    @ViewBuilder
    private var creditCardLine: some View {
        let owed = accountStore.accounts.creditCards.reduce(0.0) { $0 + $1.owed }
        if owed > 0 {
            HStack(spacing: 8) {
                Image(systemName: "creditcard.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(Color.textTertiary)
                Text("另外，信用卡还欠着 \(money(owed))")
                    .font(.system(size: 11.5))
                    .foregroundStyle(Color.textSecondary)
                Spacer()
                Text("不计入上面")
                    .font(.system(size: 10.5))
                    .foregroundStyle(Color.textTertiary)
            }
            .padding(.horizontal, 2)
        }
    }

    // MARK: - 通用

    private func cardHeader(title: String, trailing: String?) -> some View {
        HStack(spacing: 8) {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color.textPrimary)
            Spacer()
            if let trailing {
                Text(trailing)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(Color.textTertiary)
            }
        }
    }

    private func money(_ value: Double) -> String {
        if abs(value - value.rounded()) < 0.01 {
            let formatter = NumberFormatter()
            formatter.numberStyle = .decimal
            formatter.maximumFractionDigits = 0
            let number = formatter.string(from: NSNumber(value: value)) ?? "\(Int(value))"
            return "¥" + number
        }
        return value.currencyString
    }

    private func percentText(_ value: Double) -> String {
        "\(Int((value * 100).rounded()))%"
    }

    // MARK: - 动作

    private func shiftMonth(_ delta: Int) {
        guard let next = Calendar.current.date(byAdding: .month, value: delta, to: selectedMonth) else {
            return
        }
        withAnimation(.easeInOut(duration: 0.18)) {
            selectedMonth = next.startOfMonth
        }
    }

    private func recompute() {
        report = WhereaboutsAnalyzer.makeReport(
            month: selectedMonth,
            transactions: Array(allTransactions)
        )
    }
}

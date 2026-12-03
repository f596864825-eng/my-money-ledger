import SwiftUI
import CoreData

/// 「体检」：把流水压成 8 个结论。
///
/// 设计原则：每个区块只回答一个问题，不画多余的图。
/// 顺序按「今天 → 长期 → 花法 → 怎么省」排，越靠上越该每天看。
struct DiagnosticsView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.managedObjectContext) private var viewContext

    @FetchRequest(
        sortDescriptors: [NSSortDescriptor(keyPath: \BookkeepingTransaction.date, ascending: false)],
        animation: .default
    )
    private var allTransactions: FetchedResults<BookkeepingTransaction>

    @ObservedObject private var accountStore = MoneyAccountStore.shared

    @AppStorage(DiagnosticsDefaults.monthlyIncomeKey) private var monthlyIncome: Double = 0

    @State private var forecast: CashFlowForecast?
    @State private var freedom: FreedomMetrics?
    @State private var subscriptions: [DetectedSubscription] = []
    @State private var inflation: InflationReport?
    @State private var timeProfile: SpendTimeProfile?
    @State private var suggestions: [BudgetSuggestion] = []
    @State private var baseSplit: WhereaboutsReport?
    @State private var biggestExpense: Double = 0

    @State private var showAllSubscriptions = false
    @State private var showBudgetConfirm = false
    @State private var incomeText: String = ""
    @State private var budgetMessage: String?
    @State private var saveErrorMessage: String?

    private var screenWidth: CGFloat { UIScreen.main.bounds.width }
    private var pagePadding: CGFloat { Constants.Layout.pageHorizontalPadding(for: screenWidth) }

    private static let moneyFormatter: NumberFormatter = {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.maximumFractionDigits = 0
        return formatter
    }()

    private static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "M 月 d 日"
        return formatter
    }()

    private static let weekdayNames = ["周日", "周一", "周二", "周三", "周四", "周五", "周六"]

    // MARK: - Body

    var body: some View {
        VStack(spacing: 0) {
            navigationBar

            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 14) {
                    allowanceCard
                    freedomCard
                    baseSplitCard
                    subscriptionCard
                    inflationCard
                    timeCard
                    budgetCard
                    incomeCard
                    footnote
                }
                .padding(.horizontal, pagePadding)
                .padding(.top, 8)
                .padding(.bottom, DS.Space.xxl)
            }
        }
        .background(Color.appPageBackground.ignoresSafeArea())
        .navigationBarHidden(true)
        .confirmationDialog(
            "会覆盖已有分类的预算",
            isPresented: $showBudgetConfirm,
            titleVisibility: .visible
        ) {
            Button("覆盖并写入", role: .destructive) { applySuggestions() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("你自己设过额度的分类会被改成建议值，没设过的只新增。")
        }
        .onAppear {
            incomeText = monthlyIncome > 0 ? String(format: "%.0f", monthlyIncome) : ""
            recompute()
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSManagedObjectContextDidSave)) { _ in
            DispatchQueue.main.async { recompute() }
        }
        .alert("保存失败", isPresented: Binding(
            get: { saveErrorMessage != nil },
            set: { if !$0 { saveErrorMessage = nil } }
        )) {
            Button("知道了", role: .cancel) { saveErrorMessage = nil }
        } message: {
            Text(saveErrorMessage ?? "")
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
                Text("体检")
                    .font(.system(size: 20, weight: .bold, design: .rounded))
                    .foregroundStyle(Color.textPrimary)
                Text("只用手机里的账，不上传")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Color.textTertiary)
            }

            Spacer()
        }
        .padding(.horizontal, pagePadding)
        .padding(.top, 10)
        .padding(.bottom, 6)
    }

    // MARK: - 1. 今天还能花

    private var allowanceCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("今天还能花")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.textSecondary)
                Spacer()
                if let forecast {
                    Text(basisLabel(forecast))
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(Color.textTertiary)
                }
            }

            if let forecast, forecast.hasData {
                let todayText = money(forecast.todayLeft)
                Text(todayText)
                    .font(.dsAmount(34))
                    .foregroundStyle(forecast.isOver ? Color.semanticWarning : Color.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)

                progressBar(ratio: forecast.usedRatio, tint: forecast.isOver ? Color.semanticWarning : Color.brandPrimary500)
                    .frame(height: 8)

                let detail = detailLine(forecast)
                Text(detail)
                    .font(.system(size: 12))
                    .foregroundStyle(Color.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("还算不出来")
                    .font(.system(size: 22, weight: .bold, design: .rounded))
                    .foregroundStyle(Color.textPrimary)
                    .lineLimit(1)

                let hint = emptyHint()
                Text(hint)
                    .font(.system(size: 12))
                    .foregroundStyle(Color.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .dsCard(radius: DS.Radius.card)
    }

    private func basisLabel(_ forecast: CashFlowForecast) -> String {
        switch forecast.basis {
        case .budget: return "按你设的月预算"
        case .history: return "按近三个月估算"
        case .none: return ""
        }
    }

    private func detailLine(_ forecast: CashFlowForecast) -> String {
        if forecast.isOver {
            return "已经超出 " + money(-forecast.remaining) + "，剩下的日子省着点。"
        }
        var parts: [String] = []
        parts.append("本月还剩 " + money(forecast.remaining))
        parts.append("还有 \(forecast.daysLeft) 天")
        var line = parts.joined(separator: " · ")
        if forecast.todaySpent > 0 {
            line += "\n今天已花 " + money(forecast.todaySpent)
            if forecast.reserved > 0 {
                line += "，另有 " + money(forecast.reserved) + " 待扣"
            }
        } else if forecast.reserved > 0 {
            line += "\n其中 " + money(forecast.reserved) + " 是还没扣的订阅"
        }
        return line
    }

    private func emptyHint() -> String {
        if let forecast, forecast.spent > 0 {
            return "本月已花 " + money(forecast.spent) + "。再记满一个月，或者给自己设一个月预算，这里就能算出每天能花多少。"
        }
        return "还没有足够的流水。记满一个月，或者设一个月预算，就能算出每天还能花多少。"
    }

    // MARK: - 2. 自由度 / 应急金

    private var freedomCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text("财务自由度")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.textSecondary)
                Spacer()
                if let freedom, freedom.hasData {
                    Text(percentText(freedom.freedomPercent))
                        .font(.dsAmount(20))
                        .foregroundStyle(Color.textPrimary)
                        .lineLimit(1)
                }
            }

            if let freedom, freedom.hasData {
                progressBar(ratio: freedom.freedomPercent, tint: Color.brandPrimary500)
                    .frame(height: 8)

                let target = freedom.monthlySpend * 12 * FreedomCalculator.safeWithdrawalMultiple
                Text("净资产 " + money(freedom.netWorth) + " ÷ 目标 " + money(target) + "（25 倍年支出）")
                    .font(.system(size: 11))
                    .foregroundStyle(Color.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)

                Divider().background(Color.borderSoft)

                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("应急金")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color.textSecondary)
                    Spacer()
                    Text(monthsText(freedom.emergencyMonths))
                        .font(.dsAmount(17))
                        .foregroundStyle(emergencyColor(freedom.level))
                        .lineLimit(1)
                    Text(emergencyLabel(freedom.level))
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(emergencyColor(freedom.level))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(
                            Capsule().fill(emergencyColor(freedom.level).opacity(0.12))
                        )
                        .fixedSize()
                }

                Text("可动现金 " + money(freedom.spendableCash) + " ÷ 月支出 " + money(freedom.monthlySpend))
                    .font(.system(size: 11))
                    .foregroundStyle(freedom.spendableCash > 0 ? Color.textTertiary : Color.semanticWarning)
                    .fixedSize(horizontal: false, vertical: true)

                if freedom.spendableCash <= 0 {
                    Text("首页的账户余额还是 0，填了这里才算得准。")
                        .font(.system(size: 11))
                        .foregroundStyle(Color.semanticWarning)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                Text("记满一个月，就能算出你能撑几个月。")
                    .font(.system(size: 12))
                    .foregroundStyle(Color.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .dsCard(radius: DS.Radius.card)
    }

    private func monthsText(_ months: Double) -> String {
        String(format: "%.1f 个月", months)
    }

    private func emergencyLabel(_ level: FreedomMetrics.Level) -> String {
        switch level {
        case .noData: return "无数据"
        case .thin: return "偏薄"
        case .okay: return "还行"
        case .solid: return "扎实"
        }
    }

    private func emergencyColor(_ level: FreedomMetrics.Level) -> Color {
        switch level {
        case .noData: return Color.textTertiary
        case .thin: return Color.semanticWarning
        case .okay: return Color.textSecondary
        case .solid: return Color.incomeGreen
        }
    }

    // MARK: - 3. 底盘 / 弹性

    private var baseSplitCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("底盘 / 弹性")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.textSecondary)
                Spacer()
                if let baseSplit, !baseSplit.isEmpty {
                    Text(shareText(baseSplit.fixedShare) + " 跑不掉")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(Color.textTertiary)
                }
            }

            if let baseSplit, !baseSplit.isEmpty, baseSplit.hasEnoughData {
                SplitBar(
                    leadingRatio: baseSplit.fixedShare,
                    leadingColor: Color.brandPrimary500.opacity(0.28),
                    trailingColor: Color.brandPrimary500
                )
                .frame(height: 10)

                HStack(spacing: 16) {
                    splitLegend(title: "底盘", amount: baseSplit.fixedTotal, color: Color.brandPrimary500.opacity(0.28))
                    splitLegend(title: "弹性", amount: baseSplit.flexibleTotal, color: Color.brandPrimary500)
                }

                let sentence = splitSentence(baseSplit)
                Text(sentence)
                    .font(.system(size: 12))
                    .foregroundStyle(Color.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("这个月记得还少，先不急着下结论。")
                    .font(.system(size: 12))
                    .foregroundStyle(Color.textTertiary)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .dsCard(radius: DS.Radius.card)
    }

    private func splitSentence(_ report: WhereaboutsReport) -> String {
        let fixed = money(report.fixedTotal)
        let flexible = money(report.flexibleTotal)
        if report.fixedShare >= 0.7 {
            return "每 100 块里有 \(Int((report.fixedShare * 100).rounded())) 块是跑不掉的，真正能动的只有 \(flexible) 左右。"
        }
        return "跑不掉的 \(fixed)，能自己调的是 \(flexible)。"
    }

    private func splitLegend(title: String, amount: Double, color: Color) -> some View {
        let value = money(amount)
        return HStack(spacing: 5) {
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(color)
                .frame(width: 8, height: 8)
            Text(title)
                .font(.system(size: 11))
                .foregroundStyle(Color.textTertiary)
            Text(value)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Color.textPrimary)
                .lineLimit(1)
        }
    }

    // MARK: - 4. 订阅体检

    private var subscriptionCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("订阅体检")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.textSecondary)
                Spacer()
                if !subscriptions.isEmpty {
                    Text("一年 " + money(annualTotal()))
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(Color.semanticWarning)
                }
            }

            if subscriptions.isEmpty {
                Text("还没认出周期性扣款。用上两三个月，这里会自动列出所有自动续费。")
                    .font(.system(size: 12))
                    .foregroundStyle(Color.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                let shown = showAllSubscriptions ? subscriptions : Array(subscriptions.prefix(4))
                VStack(spacing: 0) {
                    ForEach(shown) { item in
                        subscriptionRow(item)
                        if item.id != shown.last?.id {
                            Divider()
                                .background(Color.borderSoft)
                                .padding(.leading, 0)
                        }
                    }
                }

                if subscriptions.count > 4 {
                    Button {
                        Haptics.selection()
                        withAnimation(.easeInOut(duration: 0.18)) {
                            showAllSubscriptions.toggle()
                        }
                    } label: {
                        Text(showAllSubscriptions ? "收起" : "还有 \(subscriptions.count - 4) 个")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Color.brandPrimary600)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .dsCard(radius: DS.Radius.card)
    }

    private func annualTotal() -> Double {
        subscriptions.reduce(0.0) { $0 + $1.annualCost }
    }

    private func subscriptionRow(_ item: DetectedSubscription) -> some View {
        let amountText = item.cycle.label + " " + money(item.amount)
        let annualText = money(item.annualCost) + "/年"
        let meta = metaLine(item)

        return HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Color.textPrimary)
                    .lineLimit(1)
                Text(meta)
                    .font(.system(size: 10))
                    .foregroundStyle(item.isLongRunning ? Color.semanticWarning : Color.textTertiary)
                    .lineLimit(1)
            }

            Spacer(minLength: 6)

            VStack(alignment: .trailing, spacing: 2) {
                Text(annualText)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.textPrimary)
                    .lineLimit(1)
                Text(amountText)
                    .font(.system(size: 10))
                    .foregroundStyle(Color.textTertiary)
                    .lineLimit(1)
            }
            .fixedSize(horizontal: true, vertical: false)
        }
        .padding(.vertical, 8)
    }

    private func metaLine(_ item: DetectedSubscription) -> String {
        var parts: [String] = []
        parts.append("已扣 \(item.monthsCharged) 个月")
        if let due = item.nextDue {
            parts.append("下次 " + Self.dayFormatter.string(from: due))
        }
        return parts.joined(separator: " · ")
    }

    // MARK: - 5. 常去的地方涨价了

    private var inflationCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("常去的地方")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.textSecondary)
                Spacer()
                if let inflation, let overall = inflation.overallChange {
                    Text("你的单笔均价 " + signedPercent(overall))
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(overall > 0 ? Color.semanticWarning : Color.incomeGreen)
                }
            }

            if let inflation, !inflation.shifts.isEmpty {
                VStack(spacing: 0) {
                    ForEach(inflation.shifts) { shift in
                        priceShiftRow(shift)
                        if shift.id != inflation.shifts.last?.id {
                            Divider()
                                .background(Color.borderSoft)
                        }
                    }
                }

                Text("按单笔均价估算：同一家店，最近 90 天比再往前 90 天。")
                    .font(.system(size: 10))
                    .foregroundStyle(Color.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("需要同一家店在两个时间段都去过。再用一阵子就能看出来。")
                    .font(.system(size: 12))
                    .foregroundStyle(Color.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .dsCard(radius: DS.Radius.card)
    }

    private func priceShiftRow(_ shift: MerchantPriceShift) -> some View {
        let before = money(shift.previousAverage)
        let after = money(shift.recentAverage)
        let changeText = signedPercent(shift.change)
        let tint = shift.isRise ? Color.semanticWarning : Color.incomeGreen

        return HStack(spacing: 10) {
            Text(shift.title)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Color.textPrimary)
                .lineLimit(1)

            Spacer(minLength: 6)

            Text(before + " → " + after)
                .font(.system(size: 12))
                .foregroundStyle(Color.textSecondary)
                .lineLimit(1)
                .fixedSize()

            Text(changeText)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(tint)
                .frame(minWidth: 46, alignment: .trailing)
                .lineLimit(1)
        }
        .padding(.vertical, 8)
    }

    // MARK: - 6. 几点最花钱

    private var timeCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("几点最花钱")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.textSecondary)
                Spacer()
                if let profile = timeProfile, profile.hasData {
                    Text("近 30 天")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(Color.textTertiary)
                }
            }

            if let profile = timeProfile, profile.hasData {
                hourBars(profile)
                    .frame(height: 52)

                VStack(alignment: .leading, spacing: 4) {
                    let lateLine = lateNightLine(profile)
                    Text(lateLine)
                        .font(.system(size: 12))
                        .foregroundStyle(Color.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)

                    let peakLine = peakLine(profile)
                    Text(peakLine)
                        .font(.system(size: 12))
                        .foregroundStyle(Color.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                Text("还没有足够的流水。")
                    .font(.system(size: 12))
                    .foregroundStyle(Color.textTertiary)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .dsCard(radius: DS.Radius.card)
    }

    private func hourBars(_ profile: SpendTimeProfile) -> some View {
        let maxValue = profile.hourTotals.max() ?? 0
        let peakHours = peakHourSet(profile)

        return HStack(alignment: .bottom, spacing: 2) {
            ForEach(0..<24, id: \.self) { hour in
                let ratio = maxValue > 0 ? profile.hourTotals[hour] / maxValue : 0
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(peakHours.contains(hour) ? Color.brandPrimary500 : Color.brandPrimary500.opacity(0.18))
                    .frame(height: max(3, CGFloat(ratio) * 48))
                    .frame(maxWidth: .infinity, alignment: .bottom)
            }
        }
    }

    private func peakHourSet(_ profile: SpendTimeProfile) -> Set<Int> {
        var result = Set<Int>()
        if profile.total <= 0 { return result }
        for offset in 0..<3 {
            result.insert((profile.peakStartHour + offset) % 24)
        }
        return result
    }

    private func lateNightLine(_ profile: SpendTimeProfile) -> String {
        let amount = money(profile.lateNightAmount)
        let share = percentText(profile.lateNightShare)
        return "22 点以后花了 \(amount)，占全部的 \(share)。"
    }

    private func peakLine(_ profile: SpendTimeProfile) -> String {
        let start = profile.peakStartHour
        let end = (start + 3) % 24
        let range = "\(start)–\(end) 点"
        let amount = money(profile.peakAmount)
        let weekday = Self.weekdayNames[min(max(profile.peakWeekday, 0), 6)]
        let weekdayAmount = money(profile.peakWeekdayAmount)
        return "最贵的是 \(range)（\(amount)）；\(weekday)一天最多，花了 \(weekdayAmount)。"
    }

    // MARK: - 7. 自动预算

    private var budgetCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("自动预算")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.textSecondary)
                Spacer()
            }

            if suggestions.isEmpty {
                Text("记满一个月，这里会按你的实际支出给出每个分类的额度。")
                    .font(.system(size: 12))
                    .foregroundStyle(Color.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("按最近三个月的月均支出给的额度，不用自己填。")
                    .font(.system(size: 11))
                    .foregroundStyle(Color.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)

                VStack(spacing: 0) {
                    ForEach(suggestions) { item in
                        budgetRow(item)
                        if item.id != suggestions.last?.id {
                            Divider().background(Color.borderSoft)
                        }
                    }
                }

                Button {
                    if hasBudgetOverwrite {
                        showBudgetConfirm = true
                    } else {
                        applySuggestions()
                    }
                } label: {
                    Text("按这个额度建预算")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color.white)
                        .frame(maxWidth: .infinity, minHeight: 42)
                        .background(Capsule().fill(Color.brandPrimary500))
                }
                .buttonStyle(PressableButtonStyle(scale: 0.98))

                if let budgetMessage {
                    Text(budgetMessage)
                        .font(.system(size: 11))
                        .foregroundStyle(Color.incomeGreen)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .dsCard(radius: DS.Radius.card)
    }

    /// 已经有预算的分类，这次会被改掉——得先问一句，不能直接覆盖用户手填的数字
    private var hasBudgetOverwrite: Bool {
        suggestions.contains { item in
            guard let current = item.current else { return false }
            return abs(current - item.suggested) > 0.5
        }
    }

    private func budgetRow(_ item: BudgetSuggestion) -> some View {        let suggested = money(item.suggested)
        let current = item.current.map { money($0) } ?? "未设"
        let changed = item.current == nil || abs((item.current ?? 0) - item.suggested) > 0.5

        return HStack(spacing: 10) {
            CategoryIconView(key: item.categoryKey, emoji: item.emoji, size: 13)
                .frame(width: 22)

            Text(item.title)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Color.textPrimary)
                .lineLimit(1)

            Spacer(minLength: 6)

            Text(current)
                .font(.system(size: 11))
                .foregroundStyle(Color.textTertiary)
                .lineLimit(1)

            Text(suggested)
                .font(.system(size: 13, weight: changed ? .semibold : .regular))
                .foregroundStyle(changed ? Color.textPrimary : Color.textSecondary)
                .frame(minWidth: 62, alignment: .trailing)
                .lineLimit(1)
                .fixedSize()
        }
        .padding(.vertical, 7)
    }

    // MARK: - 8. 月收入（可选）

    private var incomeCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("你的月收入（可选）")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color.textSecondary)

            HStack {
                Text("¥")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(Color.textTertiary)

                TextField("比如 8000", text: $incomeText)
                    .keyboardType(.decimalPad)
                    .font(.system(size: 15))
                    .foregroundStyle(Color.textPrimary)
                    .onChange(of: incomeText) { value in
                        let digits = value.filter { $0.isNumber || $0 == "." }
                        if digits != value { incomeText = digits }
                        monthlyIncome = Double(digits) ?? 0
                    }

                if !incomeText.isEmpty {
                    Button {
                        Haptics.selection()
                        incomeText = ""
                        monthlyIncome = 0
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 14))
                            .foregroundStyle(Color.textTertiary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous)
                    .fill(Color.appCardMutedBackground)
            )

            let hint = incomeHint()
            Text(hint)
                .font(.system(size: 11))
                .foregroundStyle(Color.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .dsCard(radius: DS.Radius.card)
    }

    private func incomeHint() -> String {
        guard monthlyIncome > 0, biggestExpense > 0 else {
            return "填了以后，每笔账单会多一行「这笔等于你几天工资」，也会显示十年后的机会成本。只存在本机。"
        }
        let daily = monthlyIncome / 30
        let days = OpportunityCost.daysOfLiving(amount: biggestExpense, dailySpend: daily)
        let amount = money(biggestExpense)
        let dayText = String(format: "%.1f", days)
        return "本月最大一笔 \(amount) 约等于 \(dayText) 天收入。"
    }

    // MARK: - 脚注

    private var footnote: some View {
        Text("所有结论都在手机本地算出来。样本不足时宁可不说，也不编一个数字给你。")
            .font(.system(size: 10))
            .foregroundStyle(Color.textTertiary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 4)
            .padding(.top, 4)
    }

    // MARK: - 组件

    private func progressBar(ratio: Double, tint: Color) -> some View {
        GeometryReader { proxy in
            let clamped = min(max(ratio, 0), 1)
            let filled = proxy.size.width * CGFloat(clamped)
            ZStack(alignment: .leading) {
                Capsule().fill(Color.appCardMutedBackground)
                Capsule()
                    .fill(tint)
                    .frame(width: max(filled, clamped > 0 ? 6 : 0))
            }
        }
    }

    // MARK: - 数据

    private func recompute() {
        let entries = allTransactions.map { EntrySnapshot(transaction: $0) }
        let now = Date()

        let subs = SubscriptionDetector.detect(from: entries, now: now)
        let reserved = SubscriptionDetector.reservedThisMonth(subs, now: now)
        let budgets = currentBudgets()

        subscriptions = subs
        forecast = CashFlowForecaster.make(
            entries: entries,
            monthlyBudget: budgets.values.reduce(0, +),
            reserved: reserved,
            now: now
        )
        freedom = FreedomCalculator.make(
            entries: entries,
            spendableCash: accountStore.accounts.spendableCash,
            netWorth: accountStore.accounts.netWorth,
            now: now
        )
        inflation = InflationAnalyzer.make(entries: entries, now: now)
        timeProfile = SpendTimeAnalyzer.make(entries: entries, now: now)
        suggestions = AutoBudgetSuggester.suggest(
            from: entries,
            monthlyBudgets: budgets,
            now: now
        )
        baseSplit = WhereaboutsAnalyzer.makeReport(
            month: now,
            transactions: Array(allTransactions)
        )
        biggestExpense = entries
            .filter { $0.isExpense && Calendar.current.isDate($0.date, equalTo: now, toGranularity: .month) }
            .map { $0.amount }
            .max() ?? 0
    }

    private func currentBudgets() -> [String: Double] {
        let month = Date().startOfMonth
        let request: NSFetchRequest<BudgetEntry> = BudgetEntry.fetchRequest()
        request.predicate = NSPredicate(format: "month == %@", month as NSDate)

        guard let entries = try? viewContext.fetch(request) else { return [:] }
        var result: [String: Double] = [:]
        for entry in entries {
            result[entry.categoryKey] = entry.monthlyAmount
        }
        return result
    }

    private func applySuggestions() {
        guard !suggestions.isEmpty else { return }
        let month = Date().startOfMonth
        let request: NSFetchRequest<BudgetEntry> = BudgetEntry.fetchRequest()
        request.predicate = NSPredicate(format: "month == %@", month as NSDate)

        do {
            let existing = try viewContext.fetch(request)
            var byCategory: [String: BudgetEntry] = [:]
            for entry in existing {
                byCategory[entry.categoryKey] = entry
            }

            for suggestion in suggestions {
                if let entry = byCategory[suggestion.categoryKey] {
                    entry.monthlyAmount = suggestion.suggested
                } else {
                    _ = BudgetEntry(
                        context: viewContext,
                        categoryKey: suggestion.categoryKey,
                        monthlyAmount: suggestion.suggested,
                        month: month
                    )
                }
            }

            if let error = PersistenceSaveCoordinator.save(viewContext) {
                saveErrorMessage = error
                return
            }

            Haptics.success()
            budgetMessage = "已写入 \(suggestions.count) 个分类的预算"
            recompute()
        } catch {
            viewContext.rollback()
            saveErrorMessage = error.localizedDescription
        }
    }

    // MARK: - 格式化

    private func money(_ value: Double) -> String {
        let number = Self.moneyFormatter.string(from: NSNumber(value: value)) ?? String(format: "%.0f", value)
        return "¥" + number
    }

    private func percentText(_ value: Double) -> String {
        String(format: "%.1f%%", value * 100)
    }

    private func shareText(_ value: Double) -> String {
        String(format: "%.0f%%", value * 100)
    }

    private func signedPercent(_ value: Double) -> String {
        let sign = value > 0 ? "+" : ""
        return sign + String(format: "%.0f%%", value * 100)
    }
}

// MARK: - 两段进度条

private struct SplitBar: View {
    let leadingRatio: Double
    let leadingColor: Color
    let trailingColor: Color

    var body: some View {
        GeometryReader { proxy in
            let ratio = min(max(leadingRatio, 0), 1)
            let filled = proxy.size.width * CGFloat(ratio)
            HStack(spacing: 2) {
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .fill(leadingColor)
                    .frame(width: max(filled - 1, 2))
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .fill(trailingColor)
            }
        }
    }
}

import SwiftUI
import CoreData

/// 首页财务总览：一屏看清"我到底有多少钱"。
/// 净资产 = 资产账户合计 - 信用卡/花呗欠款
/// 视觉风格：米白底 + 抹茶绿主色 + 大圆角卡片（参考一木记账）
struct FinanceOverviewView: View {
    @Environment(\.managedObjectContext) private var viewContext
    @EnvironmentObject private var router: AppRouter
    @StateObject private var vm = FinanceOverviewViewModel()
    /// 「本月已省」读的是优惠旁挂表。挂一个 ObservedObject，
    /// 记账/补填完回到首页，数字当场就变，不用杀进程。
    @ObservedObject private var discountStore = DiscountStore.shared
    /// iOS 15 上同一个视图挂多个 .sheet 会互相抢占，统一收成一个路由。
    @State private var activeSheet: HomeSheet?

    private enum HomeSheet: Identifiable {
        case account(MoneyAccountKind)
        case card(CreditCard?, BankCardKind)
        case repay(CreditCard)
        case backup
        case history
        case whereabouts
        case paymentMethods
        case diagnostics
        case detail(NSManagedObjectID)
        case savings

        var id: String {
            switch self {
            case .account(let kind): return "account-\(kind.rawValue)"
            case .card(let card, let kind): return "card-\(card?.id.uuidString ?? "new")-\(kind.rawValue)"
            case .repay(let card): return "repay-\(card.id.uuidString)"
            case .backup: return "backup"
            case .history: return "history"
            case .whereabouts: return "whereabouts"
            case .paymentMethods: return "paymentMethods"
            case .diagnostics: return "diagnostics"
            case .detail(let objectID): return "detail-\(objectID.uriRepresentation().absoluteString)"
            case .savings: return "savings"
            }
        }
    }

    /// 储蓄卡 / 信用卡两块的展开状态。存在本机，下次进来还是上次的样子。
    @AppStorage("home.debitCardsExpanded") private var debitExpanded = false
    @AppStorage("home.creditCardsExpanded") private var creditExpanded = false
    /// 隐私模式：隐藏首页所有金额数字
    @AppStorage("home.hideAmounts") private var hideAmounts = false

    /// 刚滑掉的账单，用来弹「撤销」。
    private struct DeletedBill: Identifiable {
        let id = UUID()
        let title: String
        let snapshot: BillSnapshot
    }

    @State private var deletedBill: DeletedBill?
    @State private var saveErrorMessage: String?
    /// 列表里同一时间只允许滑开一行
    @State private var openSwipeRowID: UUID?
    /// 刚记完的大额支出，用来在首页提醒一次
    @State private var impulse: ImpulseRecord?
    @State private var impulseDays: Double = 0

    private var screenWidth: CGFloat { UIScreen.main.bounds.width }
    private var pagePadding: CGFloat { Constants.Layout.pageHorizontalPadding(for: screenWidth) }

    var body: some View {
        NavigationView {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 14) {
                    header
                    heroCard
                    quickActionPillsRow
                    impulseCard
                    accountsSection
                    recentSection
                    cashAndDebtRow
                    allowanceStrip
                    analysisTilesRow
                    cumulativeCard
                }
                .padding(.horizontal, pagePadding)
                .padding(.top, 4)
                .padding(.bottom, DS.Space.xxl)
            }
            .background(Color.appPageBackground.ignoresSafeArea())
            .navigationBarHidden(true)
            .overlay(alignment: .bottom) {
                if let deletedBill {
                    UndoToast(
                        message: "已删除「\(deletedBill.title)」",
                        action: { undoDelete(deletedBill) },
                        onExpire: {
                            if self.deletedBill?.id == deletedBill.id {
                                self.deletedBill = nil
                            }
                        }
                    )
                    .padding(.horizontal, pagePadding)
                    .padding(.bottom, 96)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(.easeInOut(duration: 0.2), value: deletedBill?.id)
            .persistenceSaveErrorAlert($saveErrorMessage)
        }
        .onAppear {
            vm.loadTransactions(from: viewContext)
            checkImpulse()
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSManagedObjectContextDidSave)) { _ in
            // 记账页保存后马上跳回首页，onAppear 不一定会再触发一次，
            // 所以这里也查一遍，否则大额提醒会漏掉。
            DispatchQueue.main.async { checkImpulse() }
        }
        .sheet(item: $activeSheet) { sheet in
            switch sheet {
            case .account(let kind):
                AccountBalanceEditorView(kind: kind)
            case .card(let card, let kind):
                CreditCardEditorView(card: card, initialKind: kind)
            case .repay(let card):
                RepaymentSheet(card: card)
            case .backup:
                NavigationView {
                    MoneyBackupView()
                }
            case .history:
                NavigationView {
                    MoneyHistoryView()
                }
                .navigationViewStyle(.stack)
            case .whereabouts:
                NavigationView {
                    WhereaboutsView()
                }
                .navigationViewStyle(.stack)
            case .paymentMethods:
                NavigationView {
                    PaymentMethodStatsView()
                }
                .navigationViewStyle(.stack)
            case .diagnostics:
                NavigationView {
                    DiagnosticsView()
                }
                .navigationViewStyle(.stack)
            case .detail(let objectID):
                NavigationView {
                    BillDetailView(transactionID: objectID)
                }
                .navigationViewStyle(.stack)
            case .savings:
                NavigationView {
                    SavingsView()
                }
                .navigationViewStyle(.stack)
            }
        }
    }

    // MARK: - Header
    private var header: some View {
        HStack(spacing: 10) {
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(Color.actionPrimary)
                .frame(width: 34, height: 34)
                .overlay(
                    Image(systemName: "book.closed.fill")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Color.white)
                )

            VStack(alignment: .leading, spacing: 1) {
                Text("金库")
                    .font(.system(size: 20, weight: .bold, design: .rounded))
                    .foregroundStyle(Color.textPrimary)
                Text("日常账本")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Color.textTertiary)
            }

            Spacer()

            HStack(spacing: 8) {
                headerIconButton(hideAmounts ? "eye.slash" : "eye") {
                    withAnimation(.easeInOut(duration: 0.15)) {
                        hideAmounts.toggle()
                    }
                }
                headerIconButton("externaldrive") { activeSheet = .backup }
                headerIconButton("gearshape") {
                    // 齿轮 = 设置，跳到「我的」页的设置入口
                    router.selectedTab = .profile
                }
            }
        }
        .padding(.top, 6)
    }

    private func headerIconButton(_ icon: String, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.selection()
            action()
        } label: {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Color.brandPrimary600)
                .frame(width: 36, height: 36)
                .background(
                    Circle()
                        .fill(Color.appCardBackground)
                        .shadow(color: Color.black.opacity(0.04), radius: 6, y: 2)
                )
        }
        .buttonStyle(PressableButtonStyle(scale: 0.92))
    }

    // MARK: - Hero Card（全新翡翠青绿主卡片）
    private var heroCard: some View {
        let budget = vm.monthlyBudgetTotal
        let usageRatio: Double = budget > 0 ? min(max(vm.monthExpense / budget, 0), 1) : 0
        let remainingBudget = max(budget - vm.monthExpense, 0)

        return ZStack(alignment: .topTrailing) {
            LinearGradient(
                colors: [
                    Color(red: 0.05, green: 0.58, blue: 0.53),
                    Color(red: 0.02, green: 0.45, blue: 0.39)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            Circle()
                .fill(Color.white.opacity(0.14))
                .frame(width: 140, height: 140)
                .blur(radius: 26)
                .offset(x: 42, y: -42)

            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text("净资产（资产 − 欠款）")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.82))
                    Spacer()
                    Text("实时")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Color.white)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(Color.white.opacity(0.18)))
                }

                Text(formatMoney(vm.netWorth))
                    .font(.dsAmount(34, weight: .bold))
                    .foregroundStyle(Color.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.55)
                    .padding(.top, 4)

                Rectangle()
                    .fill(Color.white.opacity(0.16))
                    .frame(height: 0.5)
                    .padding(.vertical, 12)

                HStack(alignment: .top, spacing: 0) {
                    heroMetric(title: "本月支出", value: vm.monthExpense, color: Color.white)
                    heroMetric(title: "本月收入", value: vm.monthIncome, color: Color.white)
                    heroMetric(title: "本月结余", value: vm.monthNet, color: Color.white)
                }

                if budget > 0 {
                    VStack(spacing: 5) {
                        HStack {
                            Text("预算已用 \(Int((usageRatio * 100).rounded()))%")
                            Spacer()
                            Text("剩 \(formatMoney(remainingBudget))")
                                .monospacedDigit()
                        }
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.85))

                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(Color.white.opacity(0.22))
                                Capsule()
                                    .fill(Color.white)
                                    .frame(width: max(geo.size.width * usageRatio, 4))
                            }
                        }
                        .frame(height: 5)
                    }
                    .padding(.top, 12)
                } else {
                    Text("资产 \(formatMoney(vm.accounts.totalAssets))  −  欠款 \(formatMoney(vm.totalDebt))")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.75))
                        .padding(.top, 10)
                }
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity)
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .shadow(color: Color(red: 0.02, green: 0.45, blue: 0.39).opacity(0.24), radius: 14, y: 6)
    }

    private func heroMetric(title: String, value: Double, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Color.white.opacity(0.72))
            Text(formatMoney(value))
                .font(.dsAmount(15, weight: .semibold))
                .foregroundStyle(color)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - 大按钮：记一笔
    private var quickRecordButton: some View {
        Button {
            Haptics.tap()
            router.trigger(.quickRecord)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "square.and.pencil")
                    .font(.system(size: 16, weight: .semibold))
                Text("添加一条新记账")
                    .font(.system(size: 16, weight: .semibold, design: .rounded))
            }
            .foregroundStyle(Color.white)
            .frame(maxWidth: .infinity)
            .frame(height: 52)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color.actionPrimary)
            )
        }
        .buttonStyle(PressableButtonStyle(scale: 0.97))
    }

    // MARK: - 快捷入口胶囊（截图识别 / 账单明细 / 还信用卡 / 本月已省）
    private var quickActionPillsRow: some View {
        HStack(spacing: 8) {
            quickPill(icon: "camera.viewfinder", title: "截图识别", tint: Color.brandPrimary600) {
                router.trigger(.quickRecord)
            }
            quickPill(icon: "list.bullet.rectangle", title: "历史明细", tint: Color.neutralBlue) {
                activeSheet = .history
            }
            quickPill(icon: "creditcard", title: "还信用卡", tint: Color.expenseRed) {
                if let card = vm.accounts.liabilityCards.first {
                    activeSheet = .repay(card)
                } else {
                    activeSheet = .card(nil, .credit)
                }
            }
            quickPill(icon: "tag.fill", title: "本月已省", tint: Color.profitGreen) {
                activeSheet = .savings
            }
        }
    }

    private func quickPill(icon: String, title: String, tint: Color, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.selection()
            action()
        } label: {
            VStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(tint)
                Text(title)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Color.textPrimary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .dsCard(radius: DS.Radius.group)
        }
        .buttonStyle(PressableButtonStyle(scale: 0.96))
    }

    // MARK: - Cash & Debt Row
    private var cashAndDebtRow: some View {
        HStack(spacing: 12) {
            miniCard(
                title: "手头可用现金",
                value: vm.spendableCash,
                icon: "banknote",
                color: Color.incomeGreen
            )
            miniCard(
                title: "信用卡/花呗欠款",
                value: vm.totalDebt,
                icon: "creditcard",
                color: Color.expenseRed
            )
        }
    }

    private func miniCard(title: String, value: Double, icon: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .semibold))
                Text(title)
                    .font(.system(size: 11, weight: .medium))
                Spacer(minLength: 0)
            }
            .foregroundStyle(Color.textSecondary)

            Text(formatMoney(value))
                .font(.dsAmount(19, weight: .bold))
                .foregroundStyle(color)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .dsCard(radius: DS.Radius.group)
    }

    // MARK: - Recent Transactions
    private var recentSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "list.bullet.rectangle")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.brandPrimary600)
                Text("最近记账")
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                    .foregroundStyle(Color.textPrimary)
                Spacer()
                Button {
                    Haptics.selection()
                    activeSheet = .history
                } label: {
                    HStack(spacing: 2) {
                        Text("往日明细")
                            .font(.system(size: 12, weight: .semibold))
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9, weight: .bold))
                    }
                    .foregroundStyle(Color.brandPrimary600)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Capsule().fill(Color.brandPrimary500.opacity(0.12)))
                }
                .buttonStyle(PressableButtonStyle(scale: 0.94))
            }
            .padding(.horizontal, 2)

            if vm.recentTransactions.isEmpty {
                Button {
                    Haptics.selection()
                    router.trigger(.quickRecord)
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "square.and.pencil")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(Color.brandPrimary500)
                        Text("还没有记账，点这里记第一笔")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(Color.textSecondary)
                        Spacer()
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity)
                    .dsCard(radius: DS.Radius.group)
                }
                .buttonStyle(PressableButtonStyle(scale: 0.99))
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(vm.recentTransactions.enumerated()), id: \.element.id) { index, item in
                        SwipeActionRow(
                            rowID: item.id,
                            openRowID: openSwipeRowID,
                            setOpenRowID: { openSwipeRowID = $0 },
                            leading: SwipeActionItem(
                                title: "编辑",
                                systemImage: "square.and.pencil",
                                tint: Color.brandPrimary600,
                                action: { openDetail(item) }
                            ),
                            trailing: SwipeActionItem(
                                title: "删除",
                                systemImage: "trash",
                                tint: Color.expenseRed,
                                action: { delete(item) }
                            ),
                            cornerRadius: 10
                        ) {
                            VStack(spacing: 0) {
                                recentRow(item)
                                    .contentShape(Rectangle())
                                    .onTapGesture { openDetail(item) }

                                if index != vm.recentTransactions.count - 1 {
                                    Divider()
                                        .background(Color.borderSoft)
                                        .padding(.leading, 52)
                                }
                            }
                        }
                    }

                    Divider()
                        .background(Color.borderSoft)

                    Button {
                        Haptics.selection()
                        activeSheet = .history
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "clock.arrow.circlepath")
                                .font(.system(size: 12, weight: .semibold))
                            Text("按月查看往日明细")
                                .font(.system(size: 13, weight: .semibold))
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(Color.textTertiary)
                        }
                        .foregroundStyle(Color.brandPrimary600)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 12)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(PressableButtonStyle(scale: 0.99))
                }
                .dsGroupCard()
            }
        }
        .padding(.top, 4)
    }

    // MARK: - 今天还能花 / 冷静卡 / 分析入口

    /// 账户区三块放在一起，一是首页的子视图数量别顶到 ViewBuilder 的上限，
    /// 二是滚动到这一段时它们本来就该是连续的。
    private var accountsSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            // 储蓄卡已经并进「账户余额」那一块（可展开逐张看余额），
            // 不再单独占一个区块，否则同一批卡会在首页出现两次。
            balanceSection
            creditCardSection
        }
    }

    /// 首页这张小条和「体检」页用的是同一个算法、同一个预算口径，
    /// 否则两处数字对不上，用户会以为算错了。
    private var forecast: CashFlowForecast {
        CashFlowForecaster.make(
            entries: vm.snapshots,
            monthlyBudget: vm.monthlyBudgetTotal > 0 ? vm.monthlyBudgetTotal : nil
        )
    }

    /// 「本月已省」。
    ///
    /// 做成一条细带而不是大卡片：首页已经有净资产大卡、今天还能花、最近记账、
    /// 账户区，再加一张占半屏的卡会把「我到底有多少钱」挤下去。
    /// 一条带子的高度换来一个每天都能看见的数字，值。
    private var savingsStrip: some View {
        let total = discountStore.totalSaved(inMonthOf: Date())
        let count = discountStore.count(inMonthOf: Date())

        return Button {
            Haptics.selection()
            activeSheet = .savings
        } label: {
            HStack(spacing: 10) {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(Color.brandPrimary500.opacity(0.14))
                    .frame(width: 28, height: 28)
                    .overlay(
                        Image(systemName: "tag.fill")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Color.brandPrimary600)
                    )

                VStack(alignment: .leading, spacing: 1) {
                    Text("本月已省")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Color.textTertiary)
                    Text(hideAmounts ? "¥****" : DiscountFormat.money(total))
                        .font(.system(size: 17, weight: .bold, design: .rounded))
                        .foregroundStyle(total > 0 ? Color.profitGreen : Color.textSecondary)
                        .monospacedDigit()
                        .lineLimit(1)
                }

                Spacer(minLength: 8)

                if count > 0 {
                    Text("\(count) 笔有优惠")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Color.textTertiary)
                } else {
                    Text("记账时填上优惠")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Color.textTertiary)
                }

                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(Color.textTertiary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color.appCardBackground)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(Color.borderSoft, lineWidth: 0.8)
            )
        }
        .buttonStyle(PressableButtonStyle(scale: 0.985))
    }

    private var allowanceStrip: some View {
        let data = forecast

        return Button {
            Haptics.selection()
            activeSheet = .diagnostics
        } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("今天还能花")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Color.textTertiary)

                    if data.hasData {
                        Text(shortMoney(data.todayLeft))
                            .font(.dsAmount(24))
                            .foregroundStyle(data.isOver ? Color.semanticWarning : Color.textPrimary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                    } else {
                        Text("—")
                            .font(.dsAmount(24))
                            .foregroundStyle(Color.textTertiary)
                    }
                }

                Spacer(minLength: 8)

                VStack(alignment: .trailing, spacing: 2) {
                    if data.hasData {
                        Text("本月剩 " + shortMoney(max(data.remaining, 0)))
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(Color.textSecondary)
                            .lineLimit(1)
                        Text(allowanceCaption(data))
                            .font(.system(size: 10))
                            .foregroundStyle(Color.textTertiary)
                            .lineLimit(1)
                    } else {
                        Text("记满一个月就能算")
                            .font(.system(size: 10))
                            .foregroundStyle(Color.textTertiary)
                            .lineLimit(1)
                    }
                }
                .fixedSize(horizontal: true, vertical: false)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity)
            .dsCard(radius: DS.Radius.group)
        }
        .buttonStyle(PressableButtonStyle(scale: 0.99))
    }

    private func allowanceCaption(_ data: CashFlowForecast) -> String {
        if data.basis == .budget {
            return "还有 \(data.daysLeft) 天 · 按月预算"
        }
        return "还有 \(data.daysLeft) 天 · 按近三月"
    }

    /// 大额提醒：只在刚记完、且金额确实超过日常水平时出现一次。
    /// 不做"二次确认弹窗"，因为记完就该落账，拦着不让记反而烦。
    @ViewBuilder
    private var impulseCard: some View {
        if let record = impulse {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.circle.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(Color.semanticWarning)

                    Text("刚刚这笔有点大")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color.textPrimary)

                    Spacer(minLength: 4)

                    Button {
                        Haptics.selection()
                        withAnimation(.easeInOut(duration: 0.18)) {
                            impulse = nil
                        }
                        ImpulseStore.clear()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(Color.textTertiary)
                            .frame(width: 24, height: 24)
                    }
                    .buttonStyle(.plain)
                }

                Text(impulseSentence(record))
                    .font(.system(size: 12))
                    .foregroundStyle(Color.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 10) {
                    Button {
                        Haptics.selection()
                        withAnimation(.easeInOut(duration: 0.18)) {
                            impulse = nil
                        }
                        ImpulseStore.clear()
                    } label: {
                        Text("留着")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Color.textPrimary)
                            .frame(maxWidth: .infinity, minHeight: 34)
                            .background(Capsule().fill(Color.appCardMutedBackground))
                    }
                    .buttonStyle(PressableButtonStyle(scale: 0.97))

                    Button {
                        revokeImpulse(record)
                    } label: {
                        Text("撤销这笔")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Color.expenseRed)
                            .frame(maxWidth: .infinity, minHeight: 34)
                            .background(Capsule().fill(Color.expenseRed.opacity(0.10)))
                    }
                    .buttonStyle(PressableButtonStyle(scale: 0.97))
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .dsCard(radius: DS.Radius.group)
        }
    }

    private func impulseSentence(_ record: ImpulseRecord) -> String {
        let amount = shortMoney(record.amount)
        let days = String(format: "%.1f", impulseDays)
        if impulseDays >= 1 {
            return amount + " 约等于你 " + days + " 天的生活费。"
        }
        let ratio = String(format: "%.1f", max(impulseDays, 0))
        return amount + " 是你平时一天的 " + ratio + " 倍。"
    }

    /// 三个分析入口原来占三张卡，一共 180pt，把首页压得很长。
    /// 改成一行三个小方块，同样的入口只占一半高度。
    private var analysisTilesRow: some View {
        HStack(spacing: 8) {
            analysisTile(
                icon: "chart.pie.fill",
                tint: Color.actionPrimary,
                title: "钱去哪了",
                subtitle: "底盘 vs 弹性"
            ) {
                activeSheet = .whereabouts
            }

            analysisTile(
                icon: "creditcard.fill",
                tint: Color.brandPrimary500,
                title: "付款方式",
                subtitle: "每张卡多少"
            ) {
                activeSheet = .paymentMethods
            }

            analysisTile(
                icon: "waveform.path.ecg",
                tint: Color.textSecondary,
                title: "体检",
                subtitle: "订阅·涨价"
            ) {
                activeSheet = .diagnostics
            }
        }
    }

    private func analysisTile(
        icon: String,
        tint: Color,
        title: String,
        subtitle: String,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            Haptics.selection()
            action()
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color.white)
                    .frame(width: 24, height: 24)
                    .background(Circle().fill(tint))

                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)

                Text(subtitle)
                    .font(.system(size: 10))
                    .foregroundStyle(Color.textTertiary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 11)
            .frame(maxWidth: .infinity, alignment: .leading)
            .dsCard(radius: DS.Radius.group)
        }
        .buttonStyle(PressableButtonStyle(scale: 0.97))
        .frame(maxWidth: .infinity)
    }

    private static let wholeMoneyFormatter: NumberFormatter = {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.maximumFractionDigits = 0
        return formatter
    }()

    private func shortMoney(_ value: Double) -> String {
        if hideAmounts { return "¥****" }
        if abs(value - value.rounded()) < 0.01 {
            let number = Self.wholeMoneyFormatter.string(from: NSNumber(value: value)) ?? "\(Int(value))"
            return "¥" + number
        }
        return String(format: "¥%.2f", value)
    }

    // MARK: - 大额提醒的数据

    private func checkImpulse() {
        guard let record = ImpulseStore.takeRecent() else { return }

        let average = ImpulseGuard.dailyAverage(from: vm.snapshots)
        guard ImpulseGuard.shouldWarn(amount: record.amount, dailyAverage: average) else {
            ImpulseStore.clear()
            return
        }

        impulseDays = average > 0 ? record.amount / average : 0
        withAnimation(.easeInOut(duration: 0.2)) {
            impulse = record
        }
    }

    private func revokeImpulse(_ record: ImpulseRecord) {
        let request: NSFetchRequest<BookkeepingTransaction> = BookkeepingTransaction.fetchRequest()
        request.predicate = NSPredicate(format: "id == %@", record.transactionID as NSUUID)

        if let found = try? viewContext.fetch(request).first {
            let deletedID = found.id
            let deletedBillSource = found.billSource
            viewContext.delete(found)
            if let error = PersistenceSaveCoordinator.save(viewContext) {
                saveErrorMessage = error
                return
            }
            DiscountStore.shared.remove(for: deletedID)
            if let source = deletedBillSource, source.hasPrefix("refund_of:"),
               let origID = UUID(uuidString: String(source.dropFirst("refund_of:".count))) {
                DiscountStore.shared.clearRefunded(for: origID)
            }
        }

        ImpulseStore.clear()
        withAnimation(.easeInOut(duration: 0.2)) {
            impulse = nil
        }
        Haptics.soft()
    }

    private func recentRow(_ item: RecentTransactionItem) -> some View {
        HStack(spacing: 12) {
            CategoryIconView(key: item.categoryKey, emoji: item.emoji, size: 15)
                .frame(width: 30, height: 30)
                .background(Circle().fill(Color.brandPrimary500.opacity(0.10)))

            VStack(alignment: .leading, spacing: 2) {
                Text(item.title)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(Color.textPrimary)
                    .lineLimit(1)
                HStack(spacing: 4) {
                    Text(item.dateText)
                    if let payment = item.paymentText, !payment.isEmpty {
                        Text("·")
                        Text(payment)
                            .lineLimit(1)
                    }
                }
                .font(.system(size: 11))
                .foregroundStyle(Color.textTertiary)

                // 有优惠的单子多一行「原价 ¥15.00 省 ¥0.30」，没有的不占高度
                DiscountSubline(transactionID: item.id, fontSize: 10)
            }

            Spacer(minLength: 8)

            Text(hideAmounts ? "¥****" : item.amountText)
                .font(.dsAmount(15, weight: .semibold))
                .foregroundStyle(
                    item.isTransfer
                        ? Color.textSecondary
                        : (item.isIncome ? Color.incomeGreen : Color.expenseRed)
                )
                .lineLimit(1)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }

    // MARK: - Balance Section
    private var balanceSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionHeader(title: "账户余额", systemImage: "wallet.pass")
            VStack(spacing: 0) {
                accountRow(kind: .cash)
                rowDivider
                accountRow(kind: .wechat)
                rowDivider
                accountRow(kind: .alipay)
                rowDivider
                debitSummaryRow

                if debitExpanded {
                    if vm.accounts.debitCards.isEmpty {
                        emptyDebitInline
                    } else {
                        ForEach(vm.accounts.debitCards) { card in
                            debitInlineRow(card)
                        }
                        addDebitInline
                    }
                }

                Text(debitExpanded
                     ? "点某张卡改它现在的余额；用这张卡付的账会自动从这里减。"
                     : "储蓄卡余额由各卡汇总，点这一行可以逐张查看和填写。")
                    .font(.system(size: 11))
                    .foregroundStyle(Color.textTertiary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 14)
                    .padding(.top, 4)
                    .padding(.bottom, 12)
            }
            .dsGroupCard()
        }
        .padding(.top, 4)
    }

    private var rowDivider: some View {
        Divider()
            .background(Color.borderSoft)
            .padding(.leading, 58)
    }

    /// 「储蓄卡」这一行不能被直接改数字：它是各张卡余额的合计。
    private var debitSummaryRow: some View {
        Button {
            Haptics.selection()
            withAnimation(.easeInOut(duration: 0.22)) {
                debitExpanded.toggle()
            }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: MoneyAccountKind.debit.icon)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Color.brandPrimary600)
                    .frame(width: 32, height: 32)
                    .background(Circle().fill(Color.brandPrimary500.opacity(0.12)))

                VStack(alignment: .leading, spacing: 1) {
                    Text("储蓄卡")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(Color.textPrimary)
                    Text(debitSubtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(Color.textTertiary)
                }

                Spacer()

                Text(formatMoney(vm.accounts.debitTotal))
                    .font(.dsAmount(16, weight: .semibold))
                    .foregroundStyle(vm.accounts.debitTotal < 0 ? Color.expenseRed : Color.textPrimary)

                Image(systemName: debitExpanded ? "chevron.up" : "chevron.down")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(Color.textTertiary)
                    .frame(width: 16)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableButtonStyle(scale: 0.99))
    }

    private var debitSubtitle: String {
        let cards = vm.accounts.debitCards
        if cards.isEmpty { return "还没添加" }
        return "\(cards.count) 张卡"
    }

    private func debitInlineRow(_ card: CreditCard) -> some View {
        Button {
            Haptics.selection()
            activeSheet = .card(card, .debit)
        } label: {
            HStack(spacing: 10) {
                Rectangle()
                    .fill(Color.clear)
                    .frame(width: 44, height: 1)

                Image(systemName: "building.columns.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color.brandPrimary600)
                    .frame(width: 24, height: 24)
                    .background(Circle().fill(Color.brandPrimary500.opacity(0.10)))

                VStack(alignment: .leading, spacing: 1) {
                    Text(card.name)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Color.textPrimary)
                    Text(card.last4.map { "尾号 \($0)" } ?? "没填卡号")
                        .font(.system(size: 10))
                        .foregroundStyle(card.last4 == nil ? Color.semanticWarning : Color.textTertiary)
                }

                Spacer()

                Text(formatMoney(card.balance))
                    .font(.dsAmount(14, weight: .semibold))
                    .foregroundStyle(card.balance < 0 ? Color.expenseRed : Color.textPrimary)

                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(Color.textTertiary)
            }
            .padding(.trailing, 14)
            .padding(.vertical, 9)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableButtonStyle(scale: 0.99))
    }

    private var addDebitInline: some View {
        Button {
            Haptics.selection()
            activeSheet = .card(nil, .debit)
        } label: {
            HStack(spacing: 8) {
                Rectangle()
                    .fill(Color.clear)
                    .frame(width: 44, height: 1)
                Image(systemName: "plus.circle.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.brandPrimary500)
                Text("添加储蓄卡")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Color.textSecondary)
                Spacer()
            }
            .padding(.trailing, 14)
            .padding(.vertical, 9)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableButtonStyle(scale: 0.99))
    }

    private var emptyDebitInline: some View {
        Button {
            Haptics.selection()
            activeSheet = .card(nil, .debit)
        } label: {
            HStack(spacing: 8) {
                Rectangle()
                    .fill(Color.clear)
                    .frame(width: 44, height: 1)
                Text("还没有储蓄卡，加一张才能按卡记余额")
                    .font(.system(size: 12))
                    .foregroundStyle(Color.textSecondary)
                Spacer()
                Image(systemName: "plus.circle.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.brandPrimary500)
            }
            .padding(.trailing, 14)
            .padding(.vertical, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableButtonStyle(scale: 0.99))
    }

    private func accountRow(kind: MoneyAccountKind) -> some View {
        Button {
            Haptics.selection()
            activeSheet = .account(kind)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: kind.icon)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Color.brandPrimary600)
                    .frame(width: 32, height: 32)
                    .background(Circle().fill(Color.brandPrimary500.opacity(0.12)))
                Text(kind.displayName)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Color.textPrimary)
                Spacer()
                Text(formatMoney(vm.accounts.assetBalances[kind] ?? 0))
                    .font(.dsAmount(16, weight: .semibold))
                    .foregroundStyle((vm.accounts.assetBalances[kind] ?? 0) < 0 ? Color.expenseRed : Color.textPrimary)
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(Color.textTertiary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableButtonStyle(scale: 0.99))
    }

    // MARK: - Credit Card Section
    private var creditCardSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            creditSectionHeader

            if vm.accounts.liabilityCards.isEmpty {
                emptyCard
            } else if creditExpanded {
                ForEach(vm.accounts.liabilityCards) { card in
                    creditCardRow(card)
                }
                addCreditInline
            } else {
                creditCollapsedSummary
            }
        }
        .padding(.top, 4)
    }

    private var creditSectionHeader: some View {
        HStack(spacing: 6) {
            Image(systemName: "creditcard")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color.brandPrimary600)
            Text("信用卡 / 花呗 / 借呗")
                .font(.system(size: 15, weight: .semibold, design: .rounded))
                .foregroundStyle(Color.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)

            Spacer()

            if !vm.accounts.liabilityCards.isEmpty {
                Text("总欠款 \(formatMoney(vm.accounts.totalDebt))")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.expenseRed)
                    .lineLimit(1)

                Button {
                    Haptics.selection()
                    withAnimation(.easeInOut(duration: 0.22)) {
                        creditExpanded.toggle()
                    }
                } label: {
                    HStack(spacing: 2) {
                        Text(creditExpanded ? "收起" : "展开")
                            .font(.system(size: 11, weight: .medium))
                        Image(systemName: creditExpanded ? "chevron.up" : "chevron.down")
                            .font(.system(size: 9, weight: .bold))
                    }
                    .foregroundStyle(Color.brandPrimary600)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(
                        Capsule().fill(Color.brandPrimary500.opacity(0.10))
                    )
                }
                .buttonStyle(PressableButtonStyle(scale: 0.94))
            }

            Button {
                Haptics.selection()
                activeSheet = .card(nil, .credit)
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(Color.brandPrimary600)
                    .frame(width: 24, height: 24)
                    .background(Circle().fill(Color.appCardBackground))
            }
            .buttonStyle(PressableButtonStyle(scale: 0.9))
        }
        .padding(.horizontal, 2)
    }

    /// 收起时不是什么都不显示 —— 给一张汇总卡，一眼看到总欠款和有几张卡。
    private var creditCollapsedSummary: some View {
        Button {
            Haptics.selection()
            withAnimation(.easeInOut(duration: 0.22)) {
                creditExpanded = true
            }
        } label: {
            HStack(alignment: .center, spacing: 12) {
                Image(systemName: "creditcard.fill")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Color.brandPrimary600)
                    .frame(width: 34, height: 34)
                    .background(Circle().fill(Color.brandPrimary500.opacity(0.12)))

                VStack(alignment: .leading, spacing: 3) {
                    Text("\(vm.accounts.liabilityCards.count) 项待还")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Color.textPrimary)
                    Text(collapsedCreditSubtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(Color.textTertiary)
                        .lineLimit(1)
                }

                Spacer(minLength: 8)

                Text(formatMoney(vm.accounts.totalDebt))
                    .font(.dsAmount(18, weight: .bold))
                    .foregroundStyle(Color.expenseRed)
            }
            .padding(14)
            .contentShape(Rectangle())
            .dsCard(radius: DS.Radius.group)
        }
        .buttonStyle(PressableButtonStyle(scale: 0.99))
    }

    private var collapsedCreditSubtitle: String {
        let cards = vm.accounts.liabilityCards
        guard let nearest = cards.min(by: { $0.repaymentDay < $1.repaymentDay }) else { return "" }
        return "下一笔 \(nearest.repaymentDay) 日还款 · 点开逐张看"
    }

    private var addCreditInline: some View {
        Button {
            Haptics.selection()
            activeSheet = .card(nil, .credit)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "plus.circle.fill")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Color.brandPrimary500)
                Text("添加信用卡、花呗或借呗")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Color.textSecondary)
                Spacer()
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: DS.Radius.group, style: .continuous)
                    .fill(Color.appCardBackground)
            )
            .overlay(
                RoundedRectangle(cornerRadius: DS.Radius.group, style: .continuous)
                    .strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
                    .foregroundStyle(Color.borderSoft)
            )
        }
        .buttonStyle(PressableButtonStyle(scale: 0.99))
    }

    /// 额度那一行的说明。借呗没有「额度 / 可用」的说法，用「总额度 / 可借」更贴切。
    private func limitSummary(for card: CreditCard) -> String {
        guard card.limit > 0 else { return "没填额度" }
        if card.kind == .jiebei {
            return "总额度 \(formatMoney(card.limit)) · 可借 \(formatMoney(card.availableLimit))"
        }
        return "额度 \(formatMoney(card.limit)) · 可用 \(formatMoney(card.availableLimit))"
    }

    private func creditCardRow(_ card: CreditCard) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            // 卡片主体单独是一个 Button，还款按钮放在它外面 ——
            // 如果套一层 onTapGesture，点还款会同时打开编辑页，两个弹层互相盖。
            Button {
                Haptics.selection()
                activeSheet = .card(card, card.kind)
            } label: {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Image(systemName: card.kind.icon)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Color.brandPrimary600)
                            .frame(width: 30, height: 30)
                            .background(Circle().fill(Color.brandPrimary500.opacity(0.12)))
                        Text(card.name)
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(Color.textPrimary)
                        Spacer()
                        Text(formatMoney(card.owed))
                            .font(.dsAmount(17, weight: .bold))
                            .foregroundStyle(Color.expenseRed)
                    }
                    HStack {
                        // 花呗的额度经常留空，写「额度 ¥0.00 · 可用 ¥0.00」反而像出错了
                        // 借呗的「可用」是「还能借多少」，换个说法更不容易误解
                        Text(limitSummary(for: card))
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(card.limit > 0 ? Color.textSecondary : Color.textTertiary)
                        Spacer()
                        Text("每月 \(card.repaymentDay) 日还款")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(Color.textTertiary)
                    }
                    .padding(.leading, 42)
                    if card.limit > 0 {
                        ProgressView(value: card.usagePercent)
                            .tint(Color.mintAccent)
                            .scaleEffect(x: 1, y: 0.8, anchor: .center)
                            .padding(.leading, 42)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(PressableButtonStyle(scale: 0.99))

            // 还款是这张卡上唯一的动作按钮。放在卡片里而不是藏进编辑页，
            // 因为还款是高频操作，进两层菜单才能还一笔太绕。
            HStack(spacing: 8) {
                if let repaid = monthlyRepaidText(card) {
                    Text(repaid)
                        .font(.system(size: 10))
                        .foregroundStyle(Color.textTertiary)
                }
                Spacer()
                Button {
                    Haptics.selection()
                    activeSheet = .repay(card)
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "arrow.down.left.circle")
                            .font(.system(size: 10, weight: .semibold))
                        Text("还款")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .foregroundStyle(Color.brandPrimary600)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Capsule().fill(Color.brandPrimary500.opacity(0.10)))
                }
                .buttonStyle(PressableButtonStyle(scale: 0.94))
            }
            .padding(.leading, 42)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .dsCard(radius: DS.Radius.group)
    }

    /// 本月已还的金额，没还过就不显示。
    private func monthlyRepaidText(_ card: CreditCard) -> String? {
        let now = Date()
        let total = vm.accounts.repayments
            .filter { $0.cardID == card.id && $0.date >= now.startOfMonth && $0.date <= now.endOfMonth }
            .reduce(0) { $0 + $1.amount }
        guard total > 0 else { return nil }
        return "本月已还 \(formatMoney(total))"
    }

    private var emptyCard: some View {
        Button {
            Haptics.selection()
            activeSheet = .card(nil, .credit)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "plus.circle.fill")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Color.brandPrimary500)
                Text("添加信用卡、花呗或借呗，记录欠款和还款日")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(Color.textSecondary)
                Spacer()
            }
            .padding(16)
            .frame(maxWidth: .infinity)
            .dsCard(radius: DS.Radius.group)
        }
        .buttonStyle(PressableButtonStyle(scale: 0.99))
    }

    // MARK: - Cumulative
    private var cumulativeCard: some View {
        HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text("累计结余")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Color.textSecondary)
                Text(formatMoney(vm.cumulativeNet))
                    .font(.dsAmount(20, weight: .bold))
                    .foregroundStyle(vm.cumulativeNet >= 0 ? Color.incomeGreen : Color.expenseRed)
            }
            Spacer()
            Image(systemName: "chart.line.uptrend.xyaxis")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Color.brandPrimary400)
        }
        .padding(14)
        .dsCard(radius: DS.Radius.group)
    }

    // MARK: - Helpers

    private func openDetail(_ item: RecentTransactionItem) {
        Haptics.selection()
        openSwipeRowID = nil
        activeSheet = .detail(item.objectID)
    }

    /// 首页最近记账：右滑到底直接删除，保留 5 秒撤销。
    private func delete(_ item: RecentTransactionItem) {
        openSwipeRowID = nil
        guard let transaction = (try? viewContext.existingObject(with: item.objectID)) as? BookkeepingTransaction,
              !transaction.isDeleted else {
            saveErrorMessage = "这条记录已经不在了，刷新后再试。"
            return
        }
        guard let snapshot = BillDeleter.delete(transaction, in: viewContext) else {
            saveErrorMessage = "删除失败，请重试。"
            return
        }
        Haptics.warning()
        deletedBill = DeletedBill(title: item.title, snapshot: snapshot)
    }

    private func undoDelete(_ bill: DeletedBill) {
        guard deletedBill?.id == bill.id else { return }
        deletedBill = nil

        if !BillDeleter.restore(bill.snapshot, in: viewContext) {
            saveErrorMessage = "撤销失败，请重新记一笔。"
            return
        }
        Haptics.success()
    }

    private func sectionHeader(title: String, systemImage: String, action: (() -> Void)? = nil) -> some View {
        HStack(spacing: 6) {
            Image(systemName: systemImage)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color.brandPrimary600)
            Text(title)
                .font(.system(size: 15, weight: .semibold, design: .rounded))
                .foregroundStyle(Color.textPrimary)
            Spacer()
            if let action {
                Button(action: {
                    Haptics.selection()
                    action()
                }) {
                    Image(systemName: "plus")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(Color.brandPrimary600)
                        .frame(width: 24, height: 24)
                        .background(Circle().fill(Color.appCardBackground))
                }
                .buttonStyle(PressableButtonStyle(scale: 0.9))
            }
        }
        .padding(.horizontal, 2)
    }

    private static let decimalMoneyFormatter: NumberFormatter = {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.minimumFractionDigits = 2
        formatter.maximumFractionDigits = 2
        return formatter
    }()

    private func formatMoney(_ value: Double) -> String {
        if hideAmounts { return "¥****" }
        let normalized = value == 0 ? 0 : value
        let formatted = Self.decimalMoneyFormatter.string(from: NSNumber(value: abs(normalized)))
            ?? String(format: "%.2f", abs(normalized))
        return normalized < 0 ? "-¥\(formatted)" : "¥\(formatted)"
    }
}

#Preview {
    FinanceOverviewView()
        .environment(\.managedObjectContext, PersistenceController.preview.container.viewContext)
        .environmentObject(AppRouter())
}

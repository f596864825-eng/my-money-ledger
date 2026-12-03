import SwiftUI
import CoreData

/// 首页财务总览：一屏看清"我到底有多少钱"。
/// 净资产 = 资产账户合计 - 信用卡/花呗欠款
/// 视觉风格：米白底 + 抹茶绿主色 + 大圆角卡片（参考一木记账）
struct FinanceOverviewView: View {
    @Environment(\.managedObjectContext) private var viewContext
    @EnvironmentObject private var router: AppRouter
    @StateObject private var vm = FinanceOverviewViewModel()
    /// iOS 15 上同一个视图挂多个 .sheet 会互相抢占，统一收成一个路由。
    @State private var activeSheet: HomeSheet?

    private enum HomeSheet: Identifiable {
        case account(MoneyAccountKind)
        case card(CreditCard?, BankCardKind)
        case backup
        case history
        case whereabouts
        case paymentMethods
        case detail(NSManagedObjectID)

        var id: String {
            switch self {
            case .account(let kind): return "account-\(kind.rawValue)"
            case .card(let card, let kind): return "card-\(card?.id.uuidString ?? "new")-\(kind.rawValue)"
            case .backup: return "backup"
            case .history: return "history"
            case .whereabouts: return "whereabouts"
            case .paymentMethods: return "paymentMethods"
            case .detail(let objectID): return "detail-\(objectID.uriRepresentation().absoluteString)"
            }
        }
    }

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

    private var screenWidth: CGFloat { UIScreen.main.bounds.width }
    private var pagePadding: CGFloat { Constants.Layout.pageHorizontalPadding(for: screenWidth) }

    private var assetKinds: [MoneyAccountKind] {
        MoneyAccountKind.allCases.filter { !$0.isLiability }
    }

    var body: some View {
        NavigationView {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 14) {
                    header
                    heroCard
                    quickRecordButton
                    cashAndDebtRow
                    recentSection
                    whereaboutsEntry
                    paymentMethodsEntry
                    balanceSection
                    creditCardSection
                    debitCardSection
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
        .onAppear { vm.loadTransactions(from: viewContext) }
        .sheet(item: $activeSheet) { sheet in
            switch sheet {
            case .account(let kind):
                AccountBalanceEditorView(kind: kind)
            case .card(let card, let kind):
                CreditCardEditorView(card: card, initialKind: kind)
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
            case .detail(let objectID):
                NavigationView {
                    BillDetailView(transactionID: objectID)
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

    // MARK: - Hero Card（一木式浅绿卡片）
    private var heroCard: some View {
        ZStack(alignment: .topTrailing) {
            LinearGradient(
                colors: [Color.mintCardTop, Color.mintCardBottom],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            // 装饰：柔和光斑，模拟一木卡片的插画留白
            Circle()
                .fill(Color.white.opacity(0.55))
                .frame(width: 150, height: 150)
                .blur(radius: 30)
                .offset(x: 46, y: -46)
            Circle()
                .fill(Color.mintAccentSoft.opacity(0.35))
                .frame(width: 110, height: 110)
                .blur(radius: 24)
                .offset(x: -10, y: 90)

            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top, spacing: 0) {
                    heroMetric(title: "本月收入", value: vm.monthIncome, color: Color.textPrimary)
                    heroMetric(title: "本月支出", value: vm.monthExpense, color: Color.expenseRed)
                    heroMetric(title: "本月结余", value: vm.monthNet,
                               color: vm.monthNet >= 0 ? Color.incomeGreen : Color.expenseRed)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text("净资产（元）")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Color.textSecondary)
                    Text(formatMoney(vm.netWorth))
                        .font(.dsAmount(36, weight: .bold))
                        .foregroundStyle(Color.mintAccent)
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                    Text("资产 \(formatMoney(vm.accounts.totalAssets))  −  欠款 \(formatMoney(vm.totalDebt))")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Color.textTertiary)
                }
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity)
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private func heroMetric(title: String, value: Double, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Color.textSecondary)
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

    /// 「钱去哪了」入口：不弹窗、不打断，只给一个安静的入口。
    private var whereaboutsEntry: some View {
        Button {
            Haptics.selection()
            activeSheet = .whereabouts
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "chart.pie.fill")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Color.white)
                    .frame(width: 32, height: 32)
                    .background(Circle().fill(Color.actionPrimary))

                VStack(alignment: .leading, spacing: 2) {
                    Text("钱去哪了")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Color.textPrimary)
                    Text("哪部分是跑不掉的，哪部分是你自己花的")
                        .font(.system(size: 11))
                        .foregroundStyle(Color.textTertiary)
                        .lineLimit(1)
                }

                Spacer(minLength: 6)

                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(Color.textTertiary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity)
            .dsCard(radius: DS.Radius.group)
        }
        .buttonStyle(PressableButtonStyle(scale: 0.99))
    }

    /// 「本月付款方式」入口：每张卡 / 花呗 / 零钱各花了多少。
    private var paymentMethodsEntry: some View {
        Button {
            Haptics.selection()
            activeSheet = .paymentMethods
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "creditcard.fill")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Color.white)
                    .frame(width: 32, height: 32)
                    .background(Circle().fill(Color.brandPrimary500))

                VStack(alignment: .leading, spacing: 2) {
                    Text("本月付款方式")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Color.textPrimary)
                    Text("每张卡、花呗、零钱各花了多少")
                        .font(.system(size: 11))
                        .foregroundStyle(Color.textTertiary)
                        .lineLimit(1)
                }

                Spacer(minLength: 6)

                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(Color.textTertiary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity)
            .dsCard(radius: DS.Radius.group)
        }
        .buttonStyle(PressableButtonStyle(scale: 0.99))
    }

    private func recentRow(_ item: RecentTransactionItem) -> some View {
        HStack(spacing: 12) {
            Text(item.emoji)
                .font(.system(size: 15))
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
            }

            Spacer(minLength: 8)

            Text(item.amountText)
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
            sectionHeader(title: "账户余额", systemImage: "wallet.bifold")
            VStack(spacing: 0) {
                ForEach(assetKinds) { kind in
                    accountRow(kind: kind)
                    if kind != assetKinds.last {
                        Divider()
                            .background(Color.borderSoft)
                            .padding(.leading, 58)
                    }
                }
                Text("余额请按各账户「现在实际有多少钱」填写，首页净资产据此计算。")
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
                    .foregroundStyle(Color.textPrimary)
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
            sectionHeader(title: "信用卡 / 花呗", systemImage: "creditcard", action: {
                activeSheet = .card(nil, .credit)
            })

            if vm.accounts.liabilityCards.isEmpty {
                emptyCard
            } else {
                ForEach(vm.accounts.liabilityCards) { card in
                    creditCardRow(card)
                }
            }
        }
        .padding(.top, 4)
    }

    // MARK: - 储蓄卡（买单时能精确到「微信里的哪张」）

    private var debitCardSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionHeader(title: "储蓄卡", systemImage: "building.columns", action: {
                activeSheet = .card(nil, .debit)
            })

            if vm.accounts.debitCards.isEmpty {
                emptyDebitCard
            } else {
                ForEach(vm.accounts.debitCards) { card in
                    debitCardRow(card)
                }
            }
        }
        .padding(.top, 4)
    }

    private func debitCardRow(_ card: CreditCard) -> some View {
        Button {
            Haptics.selection()
            activeSheet = .card(card, .debit)
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "building.columns.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.brandPrimary600)
                    .frame(width: 30, height: 30)
                    .background(Circle().fill(Color.brandPrimary500.opacity(0.12)))

                VStack(alignment: .leading, spacing: 2) {
                    Text(card.name)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(Color.textPrimary)
                    Text(card.last4 == nil ? "没填卡号，截图识别对不上" : "尾号 \(card.last4 ?? "")")
                        .font(.system(size: 11))
                        .foregroundStyle(card.last4 == nil ? Color.semanticWarning : Color.textTertiary)
                }

                Spacer()

                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(Color.textTertiary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .frame(maxWidth: .infinity, alignment: .leading)
            .dsCard(radius: DS.Radius.group)
        }
        .buttonStyle(PressableButtonStyle(scale: 0.99))
    }

    private var emptyDebitCard: some View {
        Button {
            Haptics.selection()
            activeSheet = .card(nil, .debit)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "plus.circle.fill")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Color.brandPrimary500)
                Text("添加储蓄卡，买单时能直接选「微信·招商银行(1234)」")
                    .font(.system(size: 12))
                    .foregroundStyle(Color.textSecondary)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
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

    private func creditCardRow(_ card: CreditCard) -> some View {
        Button {
            Haptics.selection()
            activeSheet = .card(card, card.kind)
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Image(systemName: "creditcard.fill")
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
                    Text("额度 \(formatMoney(card.limit)) · 可用 \(formatMoney(card.availableLimit))")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Color.textSecondary)
                    Spacer()
                    Text("每月 \(card.repaymentDay) 日还款")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Color.textTertiary)
                }
                .padding(.leading, 42)
                ProgressView(value: card.usagePercent)
                    .tint(Color.mintAccent)
                    .scaleEffect(x: 1, y: 0.8, anchor: .center)
                    .padding(.leading, 42)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .dsCard(radius: DS.Radius.group)
        }
        .buttonStyle(PressableButtonStyle(scale: 0.99))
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
                Text("添加信用卡，记录欠款和还款日")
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

    private func formatMoney(_ value: Double) -> String {
        String(format: "¥%.2f", value)
    }
}

#Preview {
    FinanceOverviewView()
        .environment(\.managedObjectContext, PersistenceController.preview.container.viewContext)
        .environmentObject(AppRouter())
}

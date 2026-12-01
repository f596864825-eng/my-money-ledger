import SwiftUI
import CoreData

/// 首页财务总览：一屏看清"我到底有多少钱"。
/// 净资产 = 资产账户合计 - 信用卡/花呗欠款
struct FinanceOverviewView: View {
    @Environment(\.managedObjectContext) private var viewContext
    @StateObject private var vm = FinanceOverviewViewModel()
    private let accountStore = MoneyAccountStore.shared
    @State private var showAccountEditor = false
    @State private var editingKind: MoneyAccountKind?
    @State private var showCardEditor = false
    @State private var editingCard: CreditCard?
    @State private var showBackup = false

    private var screenWidth: CGFloat { UIScreen.main.bounds.width }
    private var pagePadding: CGFloat { Constants.Layout.pageHorizontalPadding(for: screenWidth) }

    var body: some View {
        NavigationView {
            ScrollView {
                VStack(alignment: .leading, spacing: DS.Space.m) {
                    header
                    netWorthCard
                    cashAndDebtRow
                    balanceSection
                    creditCardSection
                    monthlySection
                }
                .padding(.horizontal, pagePadding)
                .padding(.top, DS.Space.xs)
                .padding(.bottom, DS.Space.xxl)
            }
            .background(Color.appPageBackground.ignoresSafeArea())
            .navigationBarHidden(true)
        }
        .onAppear { vm.loadTransactions(from: viewContext) }
        .sheet(isPresented: $showAccountEditor) {
            if let kind = editingKind {
                AccountBalanceEditorView(kind: kind)
            }
        }
        .sheet(isPresented: $showCardEditor) {
            CreditCardEditorView(card: editingCard)
        }
        .sheet(isPresented: $showBackup) {
            NavigationView {
                MoneyBackupView()
            }
        }
    }

    // MARK: - Header
    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text("财务总览")
                    .font(.dsOverline)
                    .foregroundStyle(Color.textTertiary)
                Text("我的钱")
                    .font(.dsLargeTitle)
                    .foregroundStyle(Color.textPrimary)
            }
            Spacer()
            HStack(spacing: 8) {
                Button {
                    Haptics.selection()
                    showBackup = true
                } label: {
                    Image(systemName: "externaldrive")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(Color.brandPrimary500)
                        .frame(width: 40, height: 40)
                        .background(Circle().fill(Color.brandPrimary500.opacity(0.1)))
                }
                .buttonStyle(PressableButtonStyle())

                Button {
                    Haptics.selection()
                    showAccountEditor = true
                    editingKind = .cash
                } label: {
                    Image(systemName: "gearshape")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(Color.brandPrimary500)
                        .frame(width: 40, height: 40)
                        .background(Circle().fill(Color.brandPrimary500.opacity(0.1)))
                }
                .buttonStyle(PressableButtonStyle())
            }
        }
    }

    // MARK: - Net Worth Card
    private var netWorthCard: some View {
        VStack(alignment: .leading, spacing: DS.Space.s) {
            HStack {
                Text("净资产")
                    .font(.dsHeadline)
                    .foregroundStyle(Color.white.opacity(0.85))
                Spacer()
                Image(systemName: "chart.line.uptrend.xyaxis")
                    .foregroundStyle(Color.white.opacity(0.7))
            }
            Text(formatMoney(vm.netWorth))
                .font(.dsAmount(38, weight: .bold))
                .foregroundStyle(Color.white)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
            Text("资产 \(formatMoney(vm.accounts.totalAssets))  −  欠款 \(formatMoney(vm.totalDebt))")
                .font(.dsCaption)
                .foregroundStyle(Color.white.opacity(0.75))
        }
        .padding(DS.Space.l)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            LinearGradient(
                colors: [Color.heroGradientTop, Color.heroGradientBottom],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        )
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    // MARK: - Cash & Debt Row
    private var cashAndDebtRow: some View {
        HStack(spacing: DS.Space.m) {
            miniCard(
                title: "手头可用现金",
                value: vm.spendableCash,
                icon: "banknote",
                color: Color.semanticSuccess
            )
            miniCard(
                title: "信用卡/花呗欠款",
                value: vm.totalDebt,
                icon: "creditcard",
                color: Color.semanticDanger
            )
        }
    }

    private func miniCard(title: String, value: Double, icon: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: DS.Space.xs) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 12, weight: .semibold))
                Text(title)
                    .font(.dsCaption)
                Spacer()
            }
            .foregroundStyle(Color.textSecondary)

            Text(formatMoney(value))
                .font(.dsAmount(20, weight: .semibold))
                .foregroundStyle(color)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        }
        .padding(DS.Space.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.appCardBackground)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Color.borderSoft, lineWidth: 0.8)
        )
    }

    // MARK: - Balance Section
    private var balanceSection: some View {
        VStack(alignment: .leading, spacing: DS.Space.s) {
            sectionHeader(title: "账户余额", systemImage: "wallet.bifold")
            ForEach(MoneyAccountKind.allCases.filter { !$0.isLiability }, id: \.self) { kind in
                accountRow(kind: kind)
            }
        }
    }

    private func accountRow(kind: MoneyAccountKind) -> some View {
        Button {
            Haptics.selection()
            editingKind = kind
            showAccountEditor = true
        } label: {
            HStack(spacing: DS.Space.s) {
                Image(systemName: kind.icon)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Color.brandPrimary500)
                    .frame(width: 34, height: 34)
                    .background(Circle().fill(Color.brandPrimary500.opacity(0.1)))
                Text(kind.displayName)
                    .font(.dsBody)
                    .foregroundStyle(Color.textPrimary)
                Spacer()
                Text(formatMoney(accountStore.balance(for: kind)))
                    .font(.dsAmount(16, weight: .semibold))
                    .foregroundStyle(Color.textPrimary)
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.textTertiary)
            }
            .padding(.vertical, 6)
        }
        .buttonStyle(PressableButtonStyle(scale: 0.98))
    }

    // MARK: - Credit Card Section
    private var creditCardSection: some View {
        VStack(alignment: .leading, spacing: DS.Space.s) {
            sectionHeader(title: "信用卡 / 花呗", systemImage: "creditcard", action: {
                editingCard = nil
                showCardEditor = true
            })

            if vm.accounts.creditCards.isEmpty {
                emptyCard
            } else {
                ForEach(vm.accounts.creditCards) { card in
                    creditCardRow(card)
                }
            }
        }
    }

    private func creditCardRow(_ card: CreditCard) -> some View {
        Button {
            Haptics.selection()
            editingCard = card
            showCardEditor = true
        } label: {
            VStack(alignment: .leading, spacing: DS.Space.xs) {
                HStack {
                    Text(card.name)
                        .font(.dsHeadline)
                        .foregroundStyle(Color.textPrimary)
                    Spacer()
                    Text(formatMoney(card.owed))
                        .font(.dsAmount(17, weight: .semibold))
                        .foregroundStyle(Color.semanticDanger)
                }
                HStack {
                    Text("额度 \(formatMoney(card.limit)) · 可用 \(formatMoney(card.availableLimit))")
                        .font(.dsCaption)
                        .foregroundStyle(Color.textSecondary)
                    Spacer()
                    Text("每月 \(card.repaymentDay) 日还款")
                        .font(.dsCaption)
                        .foregroundStyle(Color.textTertiary)
                }
                ProgressView(value: card.usagePercent)
                    .tint(Color.semanticWarning)
            }
            .padding(DS.Space.m)
            .background(Color.appCardBackground)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(Color.borderSoft, lineWidth: 0.8)
            )
        }
        .buttonStyle(PressableButtonStyle(scale: 0.98))
    }

    private var emptyCard: some View {
        Button {
            Haptics.selection()
            editingCard = nil
            showCardEditor = true
        } label: {
            HStack {
                Image(systemName: "plus.circle")
                    .foregroundStyle(Color.brandPrimary500)
                Text("添加信用卡，记录欠款和还款日")
                    .font(.dsBody)
                    .foregroundStyle(Color.textSecondary)
            }
            .frame(maxWidth: .infinity)
            .padding(DS.Space.m)
            .background(Color.appCardBackground)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(Color.borderSoft, lineWidth: 0.8)
            )
        }
        .buttonStyle(PressableButtonStyle(scale: 0.98))
    }

    // MARK: - Monthly Section
    private var monthlySection: some View {
        VStack(alignment: .leading, spacing: DS.Space.s) {
            sectionHeader(title: "收支结余", systemImage: "chart.bar")
            HStack(spacing: DS.Space.m) {
                statCell(title: "本月收入", value: vm.monthIncome, color: Color.incomeGreen)
                statCell(title: "本月支出", value: vm.monthExpense, color: Color.textPrimary)
            }
            HStack(spacing: DS.Space.m) {
                statCell(title: "本月结余", value: vm.monthNet, color: vm.monthNet >= 0 ? Color.incomeGreen : Color.semanticDanger)
                statCell(title: "累计结余", value: vm.cumulativeNet, color: vm.cumulativeNet >= 0 ? Color.incomeGreen : Color.semanticDanger)
            }
        }
    }

    private func statCell(title: String, value: Double, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.dsCaption)
                .foregroundStyle(Color.textSecondary)
            Text(formatMoney(value))
                .font(.dsAmount(18, weight: .semibold))
                .foregroundStyle(color)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        }
        .padding(DS.Space.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.appCardBackground)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Color.borderSoft, lineWidth: 0.8)
        )
    }

    // MARK: - Helpers
    private func sectionHeader(title: String, systemImage: String, action: (() -> Void)? = nil) -> some View {
        HStack {
            Image(systemName: systemImage)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Color.brandPrimary500)
            Text(title)
                .font(.dsHeadline)
                .foregroundStyle(Color.textPrimary)
            Spacer()
            if let action {
                Button(action: {
                    Haptics.selection()
                    action()
                }) {
                    Image(systemName: "plus")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Color.brandPrimary500)
                }
                .buttonStyle(PressableButtonStyle())
            }
        }
        .padding(.top, DS.Space.xs)
    }

    private func formatMoney(_ value: Double) -> String {
        String(format: "¥%.2f", value)
    }
}

#Preview {
    FinanceOverviewView()
        .environment(\.managedObjectContext, PersistenceController.preview.container.viewContext)
}

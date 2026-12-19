import SwiftUI
import CoreData
import UIKit

enum TransactionType: String, CaseIterable {
    case expense
    case income
    case transfer
}

struct QuickRecordView: View {
    private static var lastPendingDebugSignature: String?

    @Environment(\.managedObjectContext) private var viewContext
    @Environment(\.colorScheme) private var colorScheme
    @EnvironmentObject private var router: AppRouter
    @ObservedObject private var customCategoryStore = CustomCategoryStore.shared

    @State private var amountString = ""
    @State private var selectedCategory: String?
    @State private var selectedSubcategory: String?
    @State private var note = ""
    @State private var date = Date()
    @State private var transactionType: TransactionType = .expense
    @State private var isRecognizingImage = false
    @State private var selectedFundAccount: String?
    @State private var notInBudget: Bool = false
    @State private var autoDetectedBillSource: BillSource = .unknown
    @State private var autoDetectedMerchantName: String?
    @State private var suppressTypeReset = false
    @State private var parsedCandidates: [ParsedTransactionCandidatePayload] = []
    @State private var selectedCandidateIDs: Set<String> = []
    @State private var showDatePickerOverlay = false
    @State private var isCommittingTransaction = false
    @State private var importedShortcutEventID: String?
    @State private var isShortcutImportedContext = false
    @State private var saveErrorMessage: String?

    // MARK: - 优惠
    /// 优惠金额草稿。默认收起，用户点「有优惠」才展开——
    /// 大多数单子没有优惠，不能每笔记账都多一个框。
    @State private var discountText = ""
    @State private var showDiscount = false
    @State private var discountSource: PurchaseDiscount.Source = .manual
    @State private var discountLabel: String?

    /// iOS 15 同一个视图挂多个 .sheet 会互相抢占，统一收成一个路由。
    @State private var activeSheet: QuickRecordSheet?

    @FocusState private var isNoteFocused: Bool

    private let showBackButton: Bool
    private let onDismiss: (() -> Void)?

    init(showBackButton: Bool = false, onDismiss: (() -> Void)? = nil) {
        self.showBackButton = showBackButton
        self.onDismiss = onDismiss
    }

    private enum QuickRecordSheet: String, Identifiable, Equatable {
        case details
        case addCategory
        case candidates
        case voice
        case photoImport
        case payment

        var id: String { rawValue }
    }

    private func setSheet(_ sheet: QuickRecordSheet, active: Bool) {
        if active {
            activeSheet = sheet
        } else if activeSheet == sheet {
            activeSheet = nil
        }
    }

    private var isIncome: Bool { transactionType == .income }
    private var isTransfer: Bool { transactionType == .transfer }

    private var screenWidth: CGFloat {
        sanitizedDimension(UIScreen.main.bounds.width, fallback: 390, lower: 320, upper: 1024)
    }

    private var layoutBucket: Constants.LayoutBucket {
        Constants.Layout.bucket(for: screenWidth)
    }

    private var categoryColumnCount: Int {
        Constants.Layout.categoryColumnCount(for: screenWidth)
    }

    private var categoryColumns: [GridItem] {
        Array(
            repeating: GridItem(.flexible(), spacing: layoutBucket == .legacyCompact ? 8 : 10),
            count: categoryColumnCount
        )
    }

    private var contentHorizontalPadding: CGFloat {
        Constants.Layout.pageHorizontalPadding(for: screenWidth)
    }

    private var categoryGridHorizontalPadding: CGFloat {
        contentHorizontalPadding
    }

    private var calculatorHorizontalPadding: CGFloat {
        sanitizedDimension(layoutBucket == .legacyCompact ? 8 : 10, fallback: 10, lower: 6, upper: 18)
    }

    private var categoryIconSize: CGFloat {
        sanitizedDimension(Constants.Layout.categoryIconSize(for: screenWidth), fallback: 48, lower: 36, upper: 64)
    }

    private var calculatorButtonHeight: CGFloat {
        sanitizedDimension(layoutBucket == .legacyCompact ? 48 : 54, fallback: 54, lower: 40, upper: 72)
    }

    private var typeToggleHeight: CGFloat {
        sanitizedDimension(Constants.Layout.typeToggleHeight(for: screenWidth), fallback: 40, lower: 32, upper: 56)
    }

    private var categoryEmojiFontSize: CGFloat {
        switch layoutBucket {
        case .legacyCompact: return 22
        case .standard: return 24
        case .large: return 26
        case .max: return 28
        }
    }

    private var categoryLabelFontSize: CGFloat {
        layoutBucket == .legacyCompact ? 10 : 11
    }

    private var keypadNumberTextColor: Color {
        Color.primary
    }

    private var keypadSecondaryTextColor: Color {
        Color.secondary
    }

    private var keypadOperatorTextColor: Color {
        Color.warmTeal
    }

    private var displayAmount: String {
        if amountString.isEmpty { return "0.00" }
        let evaluated = computedTotal
        let normalized = evaluated == 0 ? 0 : evaluated
        return String(format: "%.2f", normalized)
    }

    private var formattedExpressionPreview: String {
        amountString
            .replacingOccurrences(of: "+", with: " + ")
            .replacingOccurrences(of: "−", with: " − ")
            .replacingOccurrences(of: "×", with: " × ")
            .replacingOccurrences(of: "÷", with: " ÷ ")
    }

    private var computedTotal: Double {
        let evaluated = evaluate(amountString)
        guard evaluated.isFinite else { return 0 }
        let rounded = (evaluated * 100).rounded() / 100
        return rounded == 0 ? 0 : rounded
    }

    /// 给优惠那一行用的实付金额。0 就不给推导，免得显示一个「原价 ¥0.30」。
    private var parsedPaidAmount: Double? {
        computedTotal > 0 ? computedTotal : nil
    }

    private var safeDatePickerWidth: CGFloat {
        sanitizedDimension(screenWidth - 28, fallback: 332, lower: 260, upper: 360)
    }

    private func sanitizedDimension(_ value: CGFloat, fallback: CGFloat, lower: CGFloat, upper: CGFloat) -> CGFloat {
        guard value.isFinite else { return fallback }
        return min(max(value, lower), upper)
    }

    private var currentCategories: [BookkeepingCategory] {
        if isTransfer {
            return [BookkeepingCategory(key: "transfer", name: "转账", emoji: "↗️", colorHex: "546E7A", subcategories: [])]
        }
        // 排序、隐藏、自定义分类、二级扩展都在 CategoryTree 里合并，调用方不用再拼一遍
        return CategoryTree.categories(isIncome: isIncome)
    }

    var body: some View {
        ZStack {
            VStack(spacing: 0) {
                // Type toggle: 支出 / 收入
                typeToggleSection
                    .padding(.horizontal, contentHorizontalPadding)
                    .padding(.top, 6)
                    .padding(.bottom, 4)

                // Category grid (vertical scroll, 4 columns) — hidden for transfer
                if isTransfer {
                    VStack(spacing: 6) {
                        Text("↗️")
                            .font(.system(size: 32))
                        Text("转账")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundColor(.secondary)
                    }
                    .frame(maxHeight: .infinity)
                } else {
                    ScrollView(.vertical, showsIndicators: false) {
                        LazyVGrid(columns: categoryColumns, spacing: 10) {
                            ForEach(currentCategories) { category in
                                categoryCell(category)
                            }
                            // Add custom category button
                            addCategoryButton
                        }
                        .padding(.horizontal, categoryGridHorizontalPadding)
                        .padding(.vertical, 6)
                    }
                    .frame(maxHeight: .infinity)
                }

                subcategoryBar

                // Amount display area
                amountDisplayBar
                    .padding(.horizontal, contentHorizontalPadding)
                    .padding(.top, 6)
                    .padding(.bottom, 8)

                // Quick action row
                quickActionRow
                    .padding(.horizontal, contentHorizontalPadding)
                    .padding(.bottom, 6)

                // 优惠录入：只在点了「有优惠」之后出现，且只对支出有意义
                if showDiscount && !isIncome && !isTransfer {
                    DiscountEditorRow(discountText: $discountText, paidAmount: parsedPaidAmount)
                        .padding(.horizontal, contentHorizontalPadding)
                        .padding(.bottom, 6)
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }

                // Calculator keyboard (系统键盘优先：备注聚焦时隐藏)
                if !isNoteFocused {
                    calculatorSection
                        .padding(.horizontal, calculatorHorizontalPadding)
                        .padding(.bottom, 8)
                        .transition(.opacity.combined(with: .move(edge: .bottom)))
                }
            }
            .animation(.easeInOut(duration: 0.2), value: isNoteFocused)
            .background(Color.appPageBackground)

            if showDatePickerOverlay {
                datePickerOverlay
                    .transition(.opacity.combined(with: .scale(scale: 0.96)))
                    .zIndex(10)
            }
        }
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Text("记一笔")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundColor(.primary)
            }
        }
        .toolbar {
            ToolbarItem(placement: .navigationBarLeading) {
                if showBackButton {
                    Button(action: handleDismiss) {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 17, weight: .semibold))
                    }
                }
            }
        }
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("完成") {
                    isNoteFocused = false
                }
            }
        }
        .onAppear {
            loadDefaults()
            loadPendingParams()
        }
        .sheet(item: $activeSheet) { sheet in
            switch sheet {
            case .details:
                RecordDetailsView(
                    note: $note,
                    date: $date,
                    transactionType: $transactionType,
                    selectedCategory: $selectedCategory,
                    selectedSubcategory: $selectedSubcategory
                )
            case .addCategory:
                CustomCategoryFormView(
                    store: customCategoryStore,
                    isIncome: isIncome,
                    existingCategory: nil
                )
            case .candidates:
                candidateSelectionSheet
            case .voice:
                VoiceRecordSheet { draft in
                    applyVoiceDraft(draft)
                }
            case .payment:
                PaymentMethodPickerSheet(selectedKey: $selectedFundAccount)
            case .photoImport:
                PhotoPicker(
                    onPick: { image in
                        activeSheet = nil
                        recognizePickedImage(image)
                    },
                    onCancel: { activeSheet = nil }
                )
            }
        }
        .persistenceSaveErrorAlert($saveErrorMessage)
        .onChange(of: transactionType) { _ in
            guard !suppressTypeReset else { return }
            selectedCategory = nil
            selectedSubcategory = nil
            if isTransfer {
                selectedCategory = "transfer"
            }
        }
    }

    // MARK: - Type Toggle (支出 / 收入 / 转账)

    /// 选了带二级的分类时，网格下面浮一条二级胶囊。
    /// 一木就是这种两级结构：一级定大类，二级才说清这笔钱具体花在哪。
    /// 不选也允许——「餐饮」直接记一笔午餐很常见，不必强制。
    @ViewBuilder
    private var subcategoryBar: some View {
        if !isTransfer,
           let parent = currentCategories.first(where: { $0.key == selectedCategory }),
           !parent.subcategories.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    subcategoryChip(title: "全部", key: nil)

                    ForEach(parent.subcategories) { sub in
                        subcategoryChip(
                            title: sub.localizedName,
                            key: sub.key,
                            emoji: sub.emoji,
                            iconKey: sub.key
                        )
                    }
                }
                .padding(.horizontal, contentHorizontalPadding)
            }
            .frame(height: 32)
            .padding(.bottom, 2)
        }
    }

    private func subcategoryChip(
        title: String,
        key: String?,
        emoji: String = "",
        iconKey: String? = nil
    ) -> some View {
        let isOn = selectedSubcategory == key

        return Button {
            Haptics.selection()
            selectedSubcategory = key
        } label: {
            HStack(spacing: 4) {
                if let iconKey {
                    CategoryIconView(key: iconKey, emoji: emoji, size: 11, onLightBackground: true)
                }
                Text(title)
                    .font(.system(size: 11.5, weight: isOn ? .semibold : .regular))
                    .lineLimit(1)
            }
            .foregroundStyle(isOn ? Color.brandPrimary600 : Color.textSecondary)
            .padding(.horizontal, 10)
            .frame(height: 26)
            .background(
                Capsule().fill(isOn ? Color.brandPrimary500.opacity(0.16) : Color.appPillBackground)
            )
            .overlay(
                Capsule().stroke(isOn ? Color.brandPrimary500.opacity(0.55) : Color.clear, lineWidth: 0.8)
            )
        }
        .buttonStyle(.plain)
    }

    private var typeToggleSection: some View {
        DSSegmentedControl(
            items: [TransactionType.expense, .income, .transfer],
            selection: Binding(
                get: { transactionType },
                set: { newValue in
                    isNoteFocused = false
                    transactionType = newValue
                }
            ),
            title: { type in
                switch type {
                case .expense: return "支出"
                case .income: return "收入"
                default: return "转账"
                }
            },
            height: max(typeToggleHeight, 38)
        )
    }

    // MARK: - Category Grid (4 columns, vertical scroll)

    private func categoryCell(_ category: BookkeepingCategory) -> some View {
        let isSelected = selectedCategory == category.key
        return Button(action: {
            isNoteFocused = false
            withAnimation(.spring(response: 0.28, dampingFraction: 0.72)) {
                selectedCategory = category.key
                // 餐饮这类带时段二级的分类，按当前时间先猜一个（中午→午餐），猜错点一下就行
                selectedSubcategory = SubcategorySuggestion.suggest(for: category, at: date)
            }
            hapticFeedback()
        }) {
            VStack(spacing: 5) {
                CategoryIconView(
                    key: category.key,
                    emoji: category.emoji,
                    size: categoryEmojiFontSize * 0.9,
                    onLightBackground: true
                )
                .frame(width: categoryIconSize, height: categoryIconSize)
                    .background(
                        Circle()
                            .fill(Color(hex: category.colorHex))
                    )
                    .overlay(
                        Circle()
                            .stroke(isSelected ? Color.warmTeal : Color.borderSoft.opacity(0.6), lineWidth: isSelected ? 2.5 : 0.6)
                    )
                    .scaleEffect(isSelected ? 1.08 : 1.0)
                    .shadow(color: isSelected ? Color.warmTeal.opacity(0.3) : Color.black.opacity(0.03), radius: isSelected ? 6 : 2, y: isSelected ? 3 : 1)

                Text(category.localizedName)
                    .font(.system(size: categoryLabelFontSize, weight: isSelected ? .bold : .medium))
                    .foregroundColor(isSelected ? Color.warmTeal : .secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
        }
        .buttonStyle(.plain)
    }

    // MARK: - Add Category Button

    private var addCategoryButton: some View {
        Button(action: {
            isNoteFocused = false
            setSheet(.addCategory, active: true)
        }) {
            VStack(spacing: 5) {
                Image(systemName: "plus")
                    .font(.system(size: 18, weight: .medium))
                    .foregroundColor(.secondary)
                    .frame(width: categoryIconSize, height: categoryIconSize)
                    .background(
                        Circle()
                            .fill(Color.appPillBackground)
                    )
                    .overlay(
                        Circle()
                            .strokeBorder(style: StrokeStyle(lineWidth: 1.2, dash: [4]))
                            .foregroundColor(Color.borderMedium)
                    )
                Text("自定义")
                    .font(.system(size: categoryLabelFontSize, weight: .medium))
                    .foregroundColor(Color.secondary)
                    .lineLimit(1)
            }
        }
        .buttonStyle(.plain)
    }

    // MARK: - Amount Display Bar

    private var amountDisplayBar: some View {
        HStack(spacing: 8) {
            // 语音记账：说一句自动填金额/分类/备注
            Button {
                isNoteFocused = false
                Haptics.tap()
                activeSheet = .voice
            } label: {
                Image(systemName: "mic.fill")
                    .font(.system(size: 15))
                    .foregroundColor(.warmTeal)
                    .frame(width: 34, height: 34)
                    .background(Circle().fill(Color.warmTeal.opacity(0.12)))
                    .overlay(Circle().stroke(Color.warmTeal.opacity(0.22), lineWidth: 0.6))
            }
            .buttonStyle(PressableButtonStyle(scale: 0.9))
            .accessibilityLabel("语音记账")

            TextField("备注（自动识别或手动输入）", text: $note)
                .font(.system(size: 15))
                .foregroundColor(.primary)
                .submitLabel(.done)
                .lineLimit(1)
                .focused($isNoteFocused)
                .onSubmit { isNoteFocused = false }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(Color.appPillBackground)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

            VStack(alignment: .trailing, spacing: 1) {
                if amountString.contains(where: { "+−×÷".contains($0) }) {
                    Text(formattedExpressionPreview)
                        .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                        .truncationMode(.head)
                }

                HStack(alignment: .firstTextBaseline, spacing: 2) {
                    if computedTotal < 0 {
                        Text("-")
                            .font(.system(size: 22, weight: .bold, design: .rounded))
                            .foregroundColor(.primary)
                    }
                    Text("¥")
                        .font(.system(size: 19, weight: .semibold, design: .rounded))
                        .foregroundColor(.secondary)
                    Text(String(format: "%.2f", abs(computedTotal)))
                        .font(.system(size: 34, weight: .bold, design: .rounded))
                        .foregroundColor(computedTotal > 0 ? (isIncome ? Color.incomeGreen : (isTransfer ? .primary : Color.warmTeal)) : .primary)
                        .monospacedDigit()
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Color.appCardBackground)
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Color.borderSoft, lineWidth: 0.8)
        )
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .shadow(color: Color.black.opacity(0.04), radius: 8, y: 2)
    }

    // MARK: - Quick Action Row

    private var quickActionRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                if isRecognizingImage {
                    HStack(spacing: 4) {
                        ProgressView()
                            .scaleEffect(0.75)
                        Text("识别截图中…")
                            .font(.system(size: 12))
                    }
                    .foregroundColor(.secondary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Color(.tertiarySystemGroupedBackground))
                    .cornerRadius(14)
                }

                quickActionChip(icon: "photo.on.rectangle", title: "截图识别") {
                    isNoteFocused = false
                    Haptics.selection()
                    activeSheet = .photoImport
                }
                quickActionChip(icon: "calendar", title: dateText) {
                    isNoteFocused = false
                    withAnimation(.easeInOut(duration: 0.2)) {
                        showDatePickerOverlay = true
                    }
                }
                paymentChip
                // 有优惠？大多数单没有，所以默认是一个收起的入口
                if !isIncome && !isTransfer {
                    Button(action: {
                        isNoteFocused = false
                        Haptics.selection()
                        withAnimation(.easeInOut(duration: 0.2)) {
                            showDiscount.toggle()
                        }
                        if !showDiscount { discountText = "" }
                    }) {
                        HStack(spacing: 4) {
                            Image(systemName: showDiscount ? "tag.fill" : "tag")
                                .font(.system(size: 11))
                            Text(discountChipTitle)
                                .font(.system(size: 12))
                        }
                        .foregroundColor(showDiscount ? Color.warmTeal : .secondary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(showDiscount ? Color.warmTeal.opacity(0.1) : Color(.tertiarySystemGroupedBackground))
                        .cornerRadius(14)
                    }
                    .buttonStyle(.plain)
                }
                if let cat = selectedCategory, let catObj = BookkeepingCategory.find(key: cat) {
                    quickActionChip(icon: nil, title: catObj.localizedName) {
                        isNoteFocused = false
                        setSheet(.details, active: true)
                    }
                }
                // Budget toggle
                Button(action: { notInBudget.toggle() }) {
                    HStack(spacing: 4) {
                        Image(systemName: notInBudget ? "checkmark.circle.fill" : "circle")
                            .font(.system(size: 11))
                        Text("不计入预算")
                            .font(.system(size: 12))
                    }
                    .foregroundColor(notInBudget ? Color.warmTeal : .secondary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(notInBudget ? Color.warmTeal.opacity(0.1) : Color(.tertiarySystemGroupedBackground))
                    .cornerRadius(14)
                }
                .buttonStyle(.plain)
            }
        }
    }

    /// 标签上写什么：填了就报省了多少，没填就是「有优惠」
    private var discountChipTitle: String {
        if let discount = DiscountFormat.parse(discountText) {
            return "省 " + DiscountFormat.money(discount)
        }
        return showDiscount ? "填优惠" : "有优惠"
    }

    private var datePickerOverlay: some View {
        ZStack {
            Color.black.opacity(0.3)
                .ignoresSafeArea()
                .onTapGesture {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        showDatePickerOverlay = false
                    }
                }

            VStack(spacing: 12) {
                HStack {
                    Text("选择日期")
                        .font(.system(size: 17, weight: .semibold))
                    Spacer()
                    Button("今天") {
                        date = Date()
                    }
                    .font(.system(size: 14, weight: .medium))
                    .foregroundColor(.warmTeal)
                }

                DatePicker(
                    "",
                    selection: $date,
                    displayedComponents: .date
                )
                .datePickerStyle(.graphical)
                .labelsHidden()
                .tint(.warmTeal)

                Button {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        showDatePickerOverlay = false
                    }
                } label: {
                    Text("确认")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(Color.warmTeal)
                        .clipShape(Capsule())
                }
                .buttonStyle(.plain)
            }
            .padding(16)
            .frame(maxWidth: safeDatePickerWidth)
            .background(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(Color.appCardBackground)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .stroke(Color.borderSoft, lineWidth: 1)
            )
            .shadow(color: Color.black.opacity(0.12), radius: 18, y: 8)
            .padding(.horizontal, 14)
        }
    }

    private var dateText: String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return L10n.tr("今天") }
        if calendar.isDateInYesterday(date) { return L10n.tr("昨天") }
        let formatter = DateFormatter()
        formatter.locale = .autoupdatingCurrent
        formatter.setLocalizedDateFormatFromTemplate("Md")
        return formatter.string(from: date)
    }

    /// 付款方式：选过就显示「微信·招行信用卡(1234)」，没选显示「付款方式」
    private var paymentChip: some View {
        let method = PaymentMethod.fromStorage(selectedFundAccount)
        let title = method?.resolvedTitle() ?? "付款方式"
        let isSet = method != nil
        return Button {
            isNoteFocused = false
            Haptics.selection()
            setSheet(.payment, active: true)
        } label: {
            HStack(spacing: 4) {
                // 选过就显示那个 App 的徽标，没选才退回一张卡片的通用图标
                if let method {
                    PaymentPlatformBadge(platform: method.platform, size: 13)
                } else {
                    Image(systemName: "creditcard")
                        .font(.system(size: 11))
                }
                Text(title)
                    .font(.system(size: 12, weight: isSet ? .medium : .regular))
                    .lineLimit(1)
            }
            .foregroundColor(isSet ? Color.brandPrimary600 : .secondary)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(isSet ? Color.brandPrimary500.opacity(0.12) : Color(.tertiarySystemGroupedBackground))
            .cornerRadius(14)
        }
        .buttonStyle(.plain)
    }

    private func quickActionChip(icon: String?, title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if let icon = icon {
                    Image(systemName: icon)
                        .font(.system(size: 11))
                }
                Text(title)
                    .font(.system(size: 12))
                    .lineLimit(1)
            }
            .foregroundColor(.secondary)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(Color(.tertiarySystemGroupedBackground))
            .cornerRadius(14)
        }
        .buttonStyle(.plain)
    }

    // MARK: - Calculator Keyboard

    private var calculatorSection: some View {
        VStack(spacing: 6) {
            // Row 1: 1, 2, 3, ⌫
            HStack(spacing: 6) {
                calcDigitButton("1")
                calcDigitButton("2")
                calcDigitButton("3")
                calcActionButton("⌫", color: .secondary) {
                    if !amountString.isEmpty { amountString.removeLast() }
                }
                .simultaneousGesture(
                    LongPressGesture(minimumDuration: 0.5).onEnded { _ in
                        guard !amountString.isEmpty else { return }
                        Haptics.warning()
                        amountString = ""
                    }
                )
                .accessibilityHint("长按清空金额")
            }

            // Row 2: 4, 5, 6, +
            HStack(spacing: 6) {
                calcDigitButton("4")
                calcDigitButton("5")
                calcDigitButton("6")
                calcOperatorButton("+")
            }

            // Row 3: 7, 8, 9, −
            HStack(spacing: 6) {
                calcDigitButton("7")
                calcDigitButton("8")
                calcDigitButton("9")
                calcOperatorButton("−")
            }

            // Row 4: ., 0, 完成
            HStack(spacing: 6) {
                calcDecimalButton()
                calcDigitButton("0")
                calcSaveButton()
            }
        }
    }

    // MARK: - Calculator Buttons

    private func calcDigitButton(_ digit: String) -> some View {
        Button(action: {
            isNoteFocused = false
            hapticFeedback()
            appendDigit(digit)
        }) {
            Text(digit)
                .font(.system(size: 22, weight: .semibold, design: .rounded))
                .frame(maxWidth: .infinity, minHeight: calculatorButtonHeight, maxHeight: calculatorButtonHeight)
                .background(Color.appCardBackground)
                .foregroundColor(keypadNumberTextColor)
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(Color.borderSoft.opacity(0.8), lineWidth: 0.7)
                )
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .shadow(color: Color.black.opacity(0.03), radius: 2, y: 1)
        }
        .tactilePressFeedback(scale: 0.96)
    }

    private func calcDecimalButton() -> some View {
        Button(action: {
            isNoteFocused = false
            hapticFeedback()
            let operators = CharacterSet(charactersIn: "+−×÷")
            let lastOpIndex = amountString.lastIndex(where: { char in
                String(char).rangeOfCharacter(from: operators) != nil
            })
            let currentSegment = lastOpIndex.map { String(amountString[amountString.index(after: $0)...]) } ?? amountString
            if currentSegment.isEmpty {
                amountString += "0."
            } else if !currentSegment.contains(".") {
                amountString += "."
            }
        }) {
            Text(".")
                .font(.system(size: 24, weight: .bold, design: .rounded))
                .frame(maxWidth: .infinity, minHeight: calculatorButtonHeight, maxHeight: calculatorButtonHeight)
                .background(Color.appCardBackground)
                .foregroundColor(keypadNumberTextColor)
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(Color.borderSoft.opacity(0.8), lineWidth: 0.7)
                )
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .shadow(color: Color.black.opacity(0.03), radius: 2, y: 1)
        }
        .tactilePressFeedback(scale: 0.96)
    }

    private func calcOperatorButton(_ op: String) -> some View {
        Button(action: {
            isNoteFocused = false
            hapticFeedback()
            appendOperator(op)
        }) {
            Text(op)
                .font(.system(size: 22, weight: .semibold, design: .rounded))
                .frame(maxWidth: .infinity, minHeight: calculatorButtonHeight, maxHeight: calculatorButtonHeight)
                .background(Color.warmTeal.opacity(0.12))
                .foregroundColor(keypadOperatorTextColor)
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(Color.warmTeal.opacity(0.25), lineWidth: 0.8)
                )
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .tactilePressFeedback(scale: 0.96)
    }

    private func calcActionButton(_ label: String, color: Color, action: @escaping () -> Void) -> some View {
        Button(action: {
            isNoteFocused = false
            hapticFeedback()
            action()
        }) {
            Group {
                if label == "⌫" {
                    Image(systemName: "delete.left")
                        .font(.system(size: 19, weight: .medium))
                } else {
                    Text(label)
                        .font(.system(size: 16, weight: .semibold, design: .rounded))
                }
            }
                .frame(maxWidth: .infinity, minHeight: calculatorButtonHeight, maxHeight: calculatorButtonHeight)
                .background(Color.appPillBackground)
                .foregroundColor(colorScheme == .dark ? keypadSecondaryTextColor : color)
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(Color.borderSoft.opacity(0.7), lineWidth: 0.6)
                )
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .tactilePressFeedback(scale: 0.96)
    }

    private func calcSaveButton() -> some View {
        let canSave = computedTotal > 0 && !isCommittingTransaction
        return Button(action: {
            isNoteFocused = false
            saveAndDismiss()
        }) {
            ZStack {
                if canSave {
                    LinearGradient(
                        colors: [Color.heroGradientTop, Color.heroGradientBottom],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                } else {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color.appPillBackground)
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .stroke(Color.borderSoft.opacity(0.6), lineWidth: 0.6)
                        )
                }

                Text(isCommittingTransaction ? "保存中..." : "完成")
                    .font(.system(size: 17, weight: .bold, design: .rounded))
                    .foregroundColor(canSave ? .white : Color.secondary.opacity(0.6))
            }
            .frame(maxWidth: .infinity, minHeight: calculatorButtonHeight, maxHeight: calculatorButtonHeight)
            .shadow(color: canSave ? Color.warmTeal.opacity(0.35) : .clear, radius: 8, y: 3)
        }
        .tactilePressFeedback(scale: 0.96)
        .disabled(!canSave)
    }

    // MARK: - Helpers

    private func appendDigit(_ digit: String) {
        // Get the current number segment (after last operator)
        let operators = CharacterSet(charactersIn: "+−×÷")
        let lastOpIndex = amountString.lastIndex(where: { char in
            String(char).rangeOfCharacter(from: operators) != nil
        })
        let currentSegment = lastOpIndex.map { String(amountString[amountString.index(after: $0)...]) } ?? amountString
        let newSegment = currentSegment + digit

        // Limit digits
        let parts = newSegment.components(separatedBy: ".")
        if let intPart = parts.first, intPart.count > Constants.Bookkeeping.maxAmountDigits { return }
        if parts.count > 1, parts[1].count > 2 { return }

        amountString += digit
    }

    private func appendOperator(_ op: String) {
        guard !amountString.isEmpty else { return }
        // If last char is already an operator, replace it
        let operators = CharacterSet(charactersIn: "+−×÷")
        if let last = amountString.last, String(last).rangeOfCharacter(from: operators) != nil {
            amountString.removeLast()
        }
        amountString += op
    }

    /// Evaluate a math expression like "1000+500−200×3÷2"
    private func evaluate(_ expr: String) -> Double {
        guard !expr.isEmpty else { return 0 }

        // Tokenize
        var tokens: [String] = []
        var currentNumber = ""
        let operators = CharacterSet(charactersIn: "+−×÷")

        for char in expr {
            let s = String(char)
            if s.rangeOfCharacter(from: operators) != nil {
                if !currentNumber.isEmpty {
                    tokens.append(currentNumber)
                    currentNumber = ""
                }
                tokens.append(s)
            } else {
                currentNumber += s
            }
        }
        if !currentNumber.isEmpty {
            tokens.append(currentNumber)
        }

        guard !tokens.isEmpty else { return 0 }

        // If starts with operator or first token isn't a number
        var numbers: [Double] = []
        var ops: [String] = []

        for (i, token) in tokens.enumerated() {
            if i % 2 == 0 {
                guard let n = Double(token) else { return 0 }
                numbers.append(n)
            } else {
                ops.append(token)
            }
        }

        // 表达式以运算符结尾（如 "100+50+"），仅丢弃末尾运算符，保留前面已输入的完整算式求值
        while ops.count >= numbers.count && !ops.isEmpty {
            ops.removeLast()
        }
        guard !numbers.isEmpty else { return 0 }

        // Process × and ÷ first (higher precedence)
        var i = 0
        while i < ops.count {
            if ops[i] == "×" || ops[i] == "÷" {
                let left = numbers[i]
                let right = numbers[i + 1]
                let result = ops[i] == "×" ? left * right : (right != 0 ? left / right : 0)
                numbers[i] = result
                numbers.remove(at: i + 1)
                ops.remove(at: i)
            } else {
                i += 1
            }
        }

        // Process + and −
        var result = numbers.first ?? 0
        for j in 0..<ops.count {
            guard j + 1 < numbers.count else { break }
            let next = numbers[j + 1]
            result = ops[j] == "+" ? result + next : result - next
        }

        return result
    }

    // MARK: - Candidate Selection

    @ViewBuilder
    private var candidateSelectionSheet: some View {
        NavigationView {
            VStack(spacing: 0) {
                if parsedCandidates.isEmpty {
                    EmptyStateView(
                        icon: "list.bullet.rectangle",
                        title: "暂无候选",
                        message: "请返回继续识别截图"
                    )
                    .padding(.top, 40)
                } else {
                    List {
                        ForEach(parsedCandidates) { candidate in
                            candidateRow(candidate)
                                .contentShape(Rectangle())
                                .onTapGesture {
                                    toggleCandidateSelection(candidate.id)
                                }
                        }
                    }
                    .listStyle(.plain)

                    VStack(spacing: 10) {
                        Button(action: fillCurrentFromSelectedCandidate) {
                            Text("填入当前编辑（单笔）")
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundColor(.white)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 13)
                                .background(Color.warmTeal)
                                .cornerRadius(12)
                        }

                        Button(action: batchImportSelectedCandidates) {
                            Text("批量入账（多笔）")
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundColor(Color.warmTeal)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 13)
                                .background(Color.warmTeal.opacity(0.12))
                                .cornerRadius(12)
                        }
                        .disabled(selectedCandidateIDs.isEmpty)
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .padding(.bottom, 18)
                    .background(Color.appCardBackground)
                }
            }
            .navigationTitle("识别候选")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("关闭") { setSheet(.candidates, active: false) }
                }
            }
        }
    }

    private func candidateRow(_ candidate: ParsedTransactionCandidatePayload) -> some View {
        let isSelected = selectedCandidateIDs.contains(candidate.id)
        let amount = candidate.amount ?? 0
        let source = BillSource(rawValue: candidate.billSourceRaw) ?? .unknown

        return HStack(spacing: 10) {
            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                .foregroundColor(isSelected ? .warmTeal : .secondary)

            VStack(alignment: .leading, spacing: 4) {
                Text(candidate.merchantName ?? candidate.toBiz ?? candidate.note ?? "未识别商户")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundColor(.primary)
                    .lineLimit(1)

                HStack(spacing: 6) {
                    Text(source.displayName)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(.secondary)
                    if let category = candidate.categoryKey {
                        Text(category)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundColor(.secondary)
                    }
                    if let dateText = candidate.dateISO8601,
                       let parsedDate = ISO8601DateFormatter().date(from: dateText) {
                        Text(parsedDate.shortDateString)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundColor(.secondary)
                    }
                }
            }

            Spacer()

            Text(candidate.isIncome ? "+\(amount.currencyString)" : "-\(amount.currencyString)")
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(candidate.isIncome ? .profitGreen : .warmCoral)
        }
        .padding(.vertical, 6)
    }

    private func toggleCandidateSelection(_ id: String) {
        if selectedCandidateIDs.contains(id) {
            selectedCandidateIDs.remove(id)
        } else {
            selectedCandidateIDs.insert(id)
        }
    }

    private func handleDismiss() {
        isNoteFocused = false
        if let onDismiss {
            onDismiss()
        } else {
            router.dismissQuickRecord(printTargetURI: nil)
        }
    }

    private func hapticFeedback() {
        Haptics.tap()
    }

    // MARK: - 语音 / 截图识别

    /// 把语音解析出来的草稿填进记一笔页面。
    private func applyVoiceDraft(_ draft: VoiceBillDraft) {
        // 先定收支方向，再选分类，避免类型切换时把刚选好的分类清掉
        if draft.categoryKey != nil || draft.amount != nil {
            applyAutoTransactionType(draft.isIncome)
        }

        if let amount = draft.amount, amount > 0 {
            amountString = amountInputString(from: amount)
        }
        if let key = draft.categoryKey {
            selectedCategory = key
            selectedSubcategory = nil
        }
        let trimmedNote = draft.note.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedNote.isEmpty {
            note = trimmedNote
        }
        if let fund = draft.fundAccountKey {
            selectedFundAccount = fund
        }
        date = draft.date
    }

    /// 相册里挑一张账单截图 → 离线 OCR → 填进表单
    private func recognizePickedImage(_ image: UIImage) {
        isRecognizingImage = true

        Task {
            defer {
                Task { @MainActor in
                    isRecognizingImage = false
                }
            }

            do {
                let ocrResult = try await ProductionOCRService.shared.recognizeTextWithDetails(from: image)
                let parser = ProductionTransactionParserService()
                let parsedTransactions = parser.parse(ocrResult)
                let parsed = parser.bestCandidate(from: parsedTransactions)

                await MainActor.run {
                    // 截图就是这一笔，识别出来的金额、分类、付款方式都该盖掉上次记住的默认值，
                    // 否则用户会看到「付款方式」还停在上次那张卡上，以为没识别出来。
                    handleParsedTransactions(
                        parsedTransactions,
                        fallbackText: ocrResult.fullText,
                        overwriteExisting: true
                    )

                    if parsedTransactions.isEmpty, let parsed = parsed {
                        applyCandidatePayload(
                            ParsedTransactionCandidatePayload(transaction: parsed),
                            overwriteExisting: true,
                            fallbackText: ocrResult.fullText
                        )
                    }

                    if parsedTransactions.isEmpty, let compact = compactNote(from: ocrResult.fullText) {
                        note = compact
                    }
                    // 同样尝试从相册选中的截图中提取优惠，并与原价 − 优惠对齐实付
                    if parsed?.isIncome != true,
                       let suggestion = DiscountParser.parse(
                            lines: ocrResult.lines.map { $0.text },
                            paidHint: parsed?.amount
                       ) {
                        if let parsedAmount = parsed?.amount {
                            amountString = amountInputString(
                                from: DiscountParser.resolvedPaid(parsedAmount: parsedAmount, suggestion: suggestion)
                            )
                        }
                        applyPendingDiscount(
                            discount: suggestion.discountAmount,
                            source: suggestion.source.rawValue,
                            label: suggestion.label
                        )
                    }
                    if ocrResult.fullText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        saveErrorMessage = "这张图里没认出文字，换一张账单截图试试。"
                    }
                }
            } catch {
                await MainActor.run {
                    saveErrorMessage = "截图识别失败：\(error.localizedDescription)"
                }
            }
        }
    }

    // MARK: - Actions

    /// 保存并直接返回（参考AChai的doneAction:isContinuous:直接完成模式）
    private func categoryNameForImpulse(_ key: String) -> String {
        BookkeepingCategory.find(key: key)?.localizedName ?? "支出"
    }

    private func saveAndDismiss() {
        guard !isCommittingTransaction else { return }
        let amount = computedTotal
        guard amount > 0 else { return }
        isCommittingTransaction = true

        if let eventID = importedShortcutEventID,
           ShortcutStorage.hasConsumedRecordEvent(eventID),
           isShortcutImportedContext {
            let existingURI = ShortcutStorage.consumedRecordTransactionURI(for: eventID)
            router.completeQuickRecordAndReturnHome(printTargetURI: existingURI)
            isCommittingTransaction = false
            return
        }

        let category = selectedCategory ?? (isTransfer ? "transfer" : "other")
        let sourceRaw = autoDetectedBillSource == .unknown ? nil : autoDetectedBillSource.rawValue

        if isShortcutImportedContext,
           let duplicate = findLikelyDuplicateTransaction(
                amount: amount,
                isIncome: isIncome,
                date: date,
                categoryKey: category,
                merchantOrNote: autoDetectedMerchantName ?? note
           ) {
            if let eventID = importedShortcutEventID {
                ShortcutStorage.markRecordEventConsumed(eventID, transactionURI: duplicate.objectID.uriRepresentation())
            }
            router.completeQuickRecordAndReturnHome(
                printTargetURI: duplicate.objectID.uriRepresentation()
            )
            isCommittingTransaction = false
            return
        }

        let transaction = BookkeepingTransaction(
            context: viewContext,
            amount: amount,
            categoryKey: category,
            subcategoryKey: selectedSubcategory,
            note: note.isEmpty ? nil : note,
            date: date,
            isIncome: isIncome,
            fundAccountKey: selectedFundAccount,
            notInBudget: notInBudget,
            billSource: sourceRaw,
            merchantName: autoDetectedMerchantName
        )

        if let error = PersistenceSaveCoordinator.save(viewContext) {
            saveErrorMessage = error
            isCommittingTransaction = false
            return
        }

        // 账写成功了才记优惠。顺序反过来的话，保存失败会在优惠表里留一条没有主的记录，
        // 「本月已省」凭空多一笔，用户永远找不到它。
        if !isIncome, category != "transfer", let discount = DiscountFormat.parse(discountText) {
            DiscountStore.shared.attach(
                transactionID: transaction.id,
                originalAmount: (amount + discount).rounded(to: 2),
                discountAmount: discount,
                source: discountSource,
                label: discountLabel,
                occurredOn: date
            )
        }

        Haptics.success()

        // 记完就走人，提示留给首页：这里的任何弹窗用户都看不见。
        // 只登记，不判断大小——阈值要用最近 30 天的日均来算，首页那边有全量数据。
        if !isIncome && category != "transfer" {
            let title = note.isEmpty ? (autoDetectedMerchantName ?? categoryNameForImpulse(category)) : note
            ImpulseStore.remember(transactionID: transaction.id, amount: amount, title: title)
        }

        saveDefaults(category: category)
        updateWidgetData()

        hapticFeedback()
        setSheet(.details, active: false)
        setSheet(.addCategory, active: false)
        setSheet(.candidates, active: false)
        if let eventID = importedShortcutEventID {
            ShortcutStorage.markRecordEventConsumed(
                eventID,
                transactionURI: transaction.objectID.uriRepresentation()
            )
        }
        router.completeQuickRecordAndReturnHome(
            printTargetURI: transaction.objectID.uriRepresentation()
        )
        isCommittingTransaction = false
    }

    private func fillCurrentFromSelectedCandidate() {
        guard let candidate = selectedCandidates().first ?? parsedCandidates.first else { return }
        applyCandidatePayload(candidate, overwriteExisting: true, fallbackText: candidate.note)
        setSheet(.candidates, active: false)
    }

    private func batchImportSelectedCandidates() {
        guard !isCommittingTransaction else { return }
        let selected = selectedCandidates()
        guard !selected.isEmpty else { return }
        isCommittingTransaction = true

        if let eventID = importedShortcutEventID,
           ShortcutStorage.hasConsumedRecordEvent(eventID),
           isShortcutImportedContext {
            let existingURI = ShortcutStorage.consumedRecordTransactionURI(for: eventID)
            router.completeQuickRecordAndReturnHome(printTargetURI: existingURI)
            isCommittingTransaction = false
            return
        }

        var topmostInsertedTransaction: BookkeepingTransaction?

        for payload in selected {
            let parsed = payload.toParsedTransaction()
            let amount = max(0, parsed.amount ?? 0)
            guard amount > 0 else { continue }

            let category = parsed.categoryKey ?? (parsed.isIncome ? "other_income" : "other")
            let sourceRaw = parsed.billSource == .unknown ? nil : parsed.billSource.rawValue
            let fundKey = mapFundNameToFundAccountKey(parsed.fundName ?? "")
            let importedDate = resolvedImportedTransactionDate(from: parsed.date)
            let merchantOrNote = (parsed.merchantName ?? parsed.toBiz ?? parsed.note)?.trimmingCharacters(in: .whitespacesAndNewlines)

            if isShortcutImportedContext,
               findLikelyDuplicateTransaction(
                    amount: amount,
                    isIncome: parsed.isIncome,
                    date: importedDate,
                    categoryKey: category,
                    merchantOrNote: merchantOrNote
               ) != nil {
                continue
            }

            let transaction = BookkeepingTransaction(
                context: viewContext,
                amount: amount,
                categoryKey: category,
                subcategoryKey: nil,
                note: parsed.suggestedNote,
                date: importedDate,
                isIncome: parsed.isIncome,
                fundAccountKey: fundKey,
                notInBudget: false,
                billSource: sourceRaw,
                merchantName: parsed.merchantName ?? parsed.toBiz
            )
            if let currentTop = topmostInsertedTransaction {
                let shouldPromote: Bool
                if transaction.date == currentTop.date {
                    shouldPromote = transaction.objectID.uriRepresentation().absoluteString > currentTop.objectID.uriRepresentation().absoluteString
                } else {
                    shouldPromote = transaction.date > currentTop.date
                }
                if shouldPromote {
                    topmostInsertedTransaction = transaction
                }
            } else {
                topmostInsertedTransaction = transaction
            }
        }

        if let error = PersistenceSaveCoordinator.save(viewContext) {
            saveErrorMessage = error
            isCommittingTransaction = false
            return
        }

        updateWidgetData()
        hapticFeedback()
        setSheet(.candidates, active: false)
        setSheet(.details, active: false)
        setSheet(.addCategory, active: false)
        if let eventID = importedShortcutEventID {
            ShortcutStorage.markRecordEventConsumed(
                eventID,
                transactionURI: topmostInsertedTransaction?.objectID.uriRepresentation()
            )
        }
        router.completeQuickRecordAndReturnHome(
            printTargetURI: topmostInsertedTransaction?.objectID.uriRepresentation()
        )
        isCommittingTransaction = false
    }

    private func selectedCandidates() -> [ParsedTransactionCandidatePayload] {
        parsedCandidates.filter { selectedCandidateIDs.contains($0.id) }
    }

    /// 对候选账单按「金额（精确到分）+ 方向 + 日期（精确到天）」去重，
    /// 避免单张账单详情页因 OCR 噪声被误拆成多条后频繁弹出多选框打断用户。
    private func deduplicatedCandidates(
        from payloads: [ParsedTransactionCandidatePayload]
    ) -> [ParsedTransactionCandidatePayload] {
        var result: [ParsedTransactionCandidatePayload] = []
        var seen: Set<String> = []
        let calendar = Calendar.current
        for item in payloads {
            let amountKey = item.amount.map { String(format: "%.2f", $0) } ?? "nil"
            let dayKey = item.date.map {
                let c = calendar.dateComponents([.year, .month, .day], from: $0)
                return "\(c.year ?? 0)-\(c.month ?? 0)-\(c.day ?? 0)"
            } ?? "nil"
            let key = "\(amountKey)|\(item.isIncome.map(String.init) ?? "nil")|\(dayKey)"
            if seen.insert(key).inserted {
                result.append(item)
            }
        }
        return result
    }

    private func handleParsedTransactions(
        _ parsedTransactions: [ParsedTransaction],
        fallbackText: String,
        overwriteExisting: Bool
    ) {
        guard !parsedTransactions.isEmpty else { return }

        let rawPayloads = parsedTransactions.map(ParsedTransactionCandidatePayload.init(transaction:))
        let payloads = deduplicatedCandidates(from: rawPayloads)
        parsedCandidates = payloads
        selectedCandidateIDs = Set(payloads.prefix(1).map(\.id))

        if let first = payloads.first {
            applyCandidatePayload(first, overwriteExisting: overwriteExisting, fallbackText: fallbackText)
        }

        // 只有去重后确实存在 2 笔及以上不同账单时，才弹出多选框让用户挑选/批量入账
        setSheet(.candidates, active: payloads.count > 1)
    }

    private func applyCandidatePayload(
        _ payload: ParsedTransactionCandidatePayload,
        overwriteExisting: Bool,
        fallbackText: String?
    ) {
        let parsed = payload.toParsedTransaction()

        if overwriteExisting || amountString.isEmpty, let amount = parsed.amount {
            amountString = amountInputString(from: amount)
        }

        // 分类必须跟识别出来的收支方向一致，也不能留上一次的默认值。
        // 老坑：用户记过一笔转账，默认分类就成了「转账」；之后每张截图只要没识别出分类，
        // 这行 `if let` 就跳过，于是所有消费都被记成转账 —— 而转账不计收支，
        // 这些钱在预算、月支出、净资产里全都不见了。
        let parsedIsIncome = parsed.isIncome
        if overwriteExisting || selectedCategory == nil {
            if let categoryKey = parsed.categoryKey,
               !categoryKey.isEmpty,
               CategoryGuesser.isValid(categoryKey, isIncome: parsedIsIncome) {
                selectedCategory = categoryKey
                selectedSubcategory = nil
            } else if let current = selectedCategory,
                      !categoryAllows(current, isIncome: parsedIsIncome) || current == "transfer" {
                // 识别不出分类时，宁可落「其他」，也不能让上次残留的「转账」留下来
                selectedCategory = parsedIsIncome ? "other_income" : CategoryGuesser.fallbackExpenseKey
                selectedSubcategory = nil
            }
        }

        if overwriteExisting || note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            if let suggestedNote = parsed.suggestedNote {
                note = suggestedNote
            } else if let fallbackText, let compact = compactNote(from: fallbackText) {
                note = compact
            }
        }

        applyAutoTransactionType(parsed.isIncome)

        if overwriteExisting || selectedFundAccount == nil {
            if let fund = resolvedFundAccountKey(from: parsed, rawText: fallbackText ?? "") {
                selectedFundAccount = fund
            }
        }

        // 平台不能和识别结果打架。
        // 一张微信账单上留着「支付宝·余额」（上次记住的默认值），看起来就像识别错了支付宝。
        // 识别出账单平台时，把另一个 App 的旧默认值换掉；银行卡/现金是用户手选的，不动。
        if overwriteExisting, let detected = parsed.billSource.paymentPlatform {
            if selectedFundAccount == nil {
                selectedFundAccount = PaymentMethod(platform: detected, tool: .balance).storageKey
            } else if let current = PaymentMethod.fromStorage(selectedFundAccount),
                      (current.platform == .wechat || current.platform == .alipay),
                      current.platform != detected {
                selectedFundAccount = PaymentMethod(platform: detected, tool: .balance).storageKey
            }
        }

        if let parsedDate = parsed.date, shouldApplyParsedDate(parsedDate) {
            date = parsedDate
        }

        autoDetectedBillSource = parsed.billSource
        autoDetectedMerchantName = preferredCounterparty(from: parsed)
    }

    private func loadDefaults() {
        let defaults = UserDefaults.standard
        let savedCategory = defaults.string(forKey: Constants.Bookkeeping.lastCategoryKey)
        let validExpenseKeys = Set(CategoryTree.categories(isIncome: false).map(\.key))
        if let savedCategory, savedCategory != "transfer", validExpenseKeys.contains(savedCategory) {
            selectedCategory = savedCategory
            selectedSubcategory = defaults.string(forKey: Constants.Bookkeeping.lastSubcategoryKey)
        } else {
            selectedCategory = nil
            selectedSubcategory = nil
        }
        selectedFundAccount = defaults.string(forKey: Constants.Bookkeeping.lastFundAccountKey)
        autoDetectedBillSource = .unknown
        autoDetectedMerchantName = nil
        parsedCandidates = []
        selectedCandidateIDs = []
        setSheet(.candidates, active: false)
    }

    private func saveDefaults(category: String) {
        let defaults = UserDefaults.standard
        defaults.set(category, forKey: Constants.Bookkeeping.lastCategoryKey)
        defaults.set(selectedSubcategory, forKey: Constants.Bookkeeping.lastSubcategoryKey)
        defaults.set(selectedFundAccount, forKey: Constants.Bookkeeping.lastFundAccountKey)

        let recentKey = isIncome
            ? Constants.Bookkeeping.recentIncomeCategoryKeys
            : Constants.Bookkeeping.recentExpenseCategoryKeys
        var recent = defaults.stringArray(forKey: recentKey) ?? []
        recent.removeAll { $0 == category }
        recent.insert(category, at: 0)
        if recent.count > Constants.Bookkeeping.maxRecentCategoryHistory {
            recent = Array(recent.prefix(Constants.Bookkeeping.maxRecentCategoryHistory))
        }
        defaults.set(recent, forKey: recentKey)

        let frequencyKey = isIncome
            ? Constants.Bookkeeping.incomeCategoryFrequencyMap
            : Constants.Bookkeeping.expenseCategoryFrequencyMap
        var frequency = defaults.dictionary(forKey: frequencyKey) as? [String: Int] ?? [:]
        frequency[category, default: 0] += 1
        defaults.set(frequency, forKey: frequencyKey)

        let contextPrefix = isIncome
            ? Constants.Bookkeeping.incomeCategoryContextFrequencyPrefix
            : Constants.Bookkeeping.expenseCategoryContextFrequencyPrefix
        let contextKey = contextPrefix + usageContextKey(for: date)
        var contextFrequency = defaults.dictionary(forKey: contextKey) as? [String: Int] ?? [:]
        contextFrequency[category, default: 0] += 1
        defaults.set(contextFrequency, forKey: contextKey)
    }

    private func usageContextKey(for date: Date) -> String {
        let calendar = Calendar.current
        let isWeekend = calendar.isDateInWeekend(date)
        let hour = calendar.component(.hour, from: date)
        let period = (6..<18).contains(hour) ? "day" : "night"
        return "\(isWeekend ? "weekend" : "weekday").\(period)"
    }

    /// 截图链路的金额纠正：候选里挑中的有时是「原价」而不是「实付」。
    ///
    /// 认到优惠之后一律按「原价 − 优惠」算，账里不能多记 0.3 块。
    private func correctAmountForDiscount(original: Double?, discount: Double?) {
        guard let discount, discount > 0,
              let original, original > discount else { return }
        amountString = amountInputString(from: (original - discount).rounded(to: 2))
    }

    /// 把截图里认出来的优惠预填进来，并把那一行展开——
    /// 用户看到「原价 / 省 / 实付」三个数字再点保存，这就是那一步确认。
    private func applyPendingDiscount(discount: Double?, source: String?, label: String?) {
        guard let discount, discount > 0 else { return }
        discountText = DiscountFormat.plain(discount)
        showDiscount = true
        discountSource = source.flatMap { PurchaseDiscount.Source(rawValue: $0) } ?? .manual
        discountLabel = label
    }

    private func loadPendingParams() {
        #if DEBUG
        let debugSignature = "\(router.pendingRecordParams != nil)|\(ShortcutStorage.pendingAction?.rawValue ?? "nil")|\(ShortcutStorage.pendingRecordImagePath ?? "nil")"
        if debugSignature != Self.lastPendingDebugSignature {
            print("[QuickRecord] loadPendingParams state changed: pendingRecordParams=\(router.pendingRecordParams != nil), pendingAction=\(ShortcutStorage.pendingAction?.rawValue ?? "nil"), pendingImagePath=\(ShortcutStorage.pendingRecordImagePath ?? "nil")")
            Self.lastPendingDebugSignature = debugSignature
        }
        #endif
        importedShortcutEventID = nil
        isShortcutImportedContext = false

        // Priority 1: params already passed through router (iOS 16+ in-process or deep link)
        if let params = router.pendingRecordParams {
            importedShortcutEventID = params.eventID
            isShortcutImportedContext = params.isFromShortcut
            applyPendingDiscount(discount: params.discount, source: params.discountSource, label: params.discountLabel)
            if let amount = params.amount {
                amountString = amountInputString(from: amount)
            }
            if let income = params.isIncome {
                applyAutoTransactionType(income)
            }
            if let key = params.categoryKey {
                selectedCategory = key
                selectedSubcategory = nil
            }
            if let parsedDate = params.date, shouldApplyParsedDate(parsedDate) {
                date = parsedDate
            }
            if let noteValue = params.note {
                note = noteValue
            }
            if let fundKey = params.fundAccountKey {
                selectedFundAccount = fundKey
            }
            if let rawCandidates = params.candidates, !rawCandidates.isEmpty {
                let candidates = deduplicatedCandidates(from: rawCandidates)
                parsedCandidates = candidates
                selectedCandidateIDs = Set(candidates.prefix(1).map(\.id))
                if let first = candidates.first {
                    applyCandidatePayload(first, overwriteExisting: true, fallbackText: params.note)
                }
                // 候选里带的可能是原价，认到优惠时按「原价 − 优惠」钉回实付
                correctAmountForDiscount(original: params.originalAmount, discount: params.discount)
                setSheet(.candidates, active: candidates.count > 1)

                let imagePath = params.imagePath ?? ShortcutStorage.pendingRecordImagePath
                if let imagePath, !imagePath.isEmpty {
                    cleanupPendingImage(at: imagePath)
                    ShortcutStorage.pendingRecordImagePath = nil
                }
                router.pendingRecordParams = nil
                ShortcutStorage.clearPendingAction()
                return
            }

            let imagePath = params.imagePath ?? ShortcutStorage.pendingRecordImagePath
            router.pendingRecordParams = nil
            ShortcutStorage.clearPendingAction()
            if let imagePath, !imagePath.isEmpty {
                isShortcutImportedContext = true
                recognizePendingImage(at: imagePath)
            } else if let ocrText = params.note, !ocrText.isEmpty,
                      params.amount == nil, params.categoryKey == nil {
                // iOS 15 legacy: shortcut passed OCR text via note field — parse it
                isShortcutImportedContext = true
                parseAndFillFromText(ocrText)
            }
            return
        }

        // Priority 2: fallback — read directly from ShortcutStorage
        // This covers iOS 15 legacy intent where the text/image is persisted to App Group
        // and the router may have already consumed the action before this view loads.
        var didLoad = false
        var loadedCandidates = false

        if let storageParams = ShortcutStorage.pendingRecordParams {
            importedShortcutEventID = storageParams.eventID
            applyPendingDiscount(
                discount: storageParams.discount,
                source: storageParams.discountSource,
                label: storageParams.discountLabel
            )
            if let amount = storageParams.amount {
                amountString = amountInputString(from: amount)
                didLoad = true
            }
            if let income = storageParams.isIncome {
                applyAutoTransactionType(income)
                didLoad = true
            }
            if let key = storageParams.categoryKey {
                selectedCategory = key
                selectedSubcategory = nil
                didLoad = true
            }
            if let noteValue = storageParams.note {
                note = noteValue
                didLoad = true
            }
            if let dateString = storageParams.date,
               let parsedDate = ISO8601DateFormatter().date(from: dateString),
               shouldApplyParsedDate(parsedDate) {
                date = parsedDate
                didLoad = true
            }
            if let candidates = storageParams.candidates, !candidates.isEmpty {
                parsedCandidates = candidates
                selectedCandidateIDs = Set(candidates.prefix(1).map(\.id))
                if let first = candidates.first {
                    applyCandidatePayload(first, overwriteExisting: true, fallbackText: storageParams.note)
                }
                // 同上：候选金额可能是原价
                correctAmountForDiscount(
                    original: storageParams.originalAmount,
                    discount: storageParams.discount
                )
                setSheet(.candidates, active: candidates.count > 1)
                didLoad = true
                loadedCandidates = true
            }
        }

        if !loadedCandidates,
           let imagePath = ShortcutStorage.pendingRecordImagePath, !imagePath.isEmpty {
            ShortcutStorage.pendingRecordImagePath = nil
            isShortcutImportedContext = true
            recognizePendingImage(at: imagePath)
            didLoad = true
        } else if loadedCandidates,
                  let imagePath = ShortcutStorage.pendingRecordImagePath, !imagePath.isEmpty {
            ShortcutStorage.pendingRecordImagePath = nil
            isShortcutImportedContext = true
            cleanupPendingImage(at: imagePath)
        } else if !loadedCandidates,
                  let storageParams = ShortcutStorage.pendingRecordParams,
                  let ocrText = storageParams.note, !ocrText.isEmpty,
                  storageParams.amount == nil, storageParams.categoryKey == nil {
            // iOS 15 legacy: shortcut passed OCR text — parse it for amount/category
            ShortcutStorage.clearPendingAction()
            isShortcutImportedContext = true
            parseAndFillFromText(ocrText)
            return
        } else if ShortcutStorage.pendingAction == .addRecord {
            // Shortcut triggered "addRecord" but no image path — open empty record page
            ShortcutStorage.clearPendingAction()
            isShortcutImportedContext = true
            return
        }

        if didLoad {
            ShortcutStorage.clearPendingAction()
        }
    }

    private func recognizePendingImage(at path: String) {
        guard !path.isEmpty else { return }
        #if DEBUG
        print("[QuickRecord] recognizePendingImage at: \(path)")
        #endif
        isRecognizingImage = true

        Task {
            defer {
                Task { @MainActor in
                    isRecognizingImage = false
                }
                cleanupPendingImage(at: path)
            }

            guard let image = UIImage(contentsOfFile: path) else {
                #if DEBUG
                print("[QuickRecord] Failed to load image from path: \(path)")
                #endif
                return
            }
            #if DEBUG
            print("[QuickRecord] Image loaded, size: \(image.size), running OCR...")
            #endif

            do {
                let ocrResult = try await ProductionOCRService.shared.recognizeTextWithDetails(from: image)
                let parser = ProductionTransactionParserService()
                let parsedTransactions = parser.parse(ocrResult)
                let parsed = parser.bestCandidate(from: parsedTransactions)

                await MainActor.run {
                    handleParsedTransactions(
                        parsedTransactions,
                        fallbackText: ocrResult.fullText,
                        overwriteExisting: false
                    )

                    if parsedTransactions.isEmpty, let parsed {
                        applyCandidatePayload(
                            ParsedTransactionCandidatePayload(transaction: parsed),
                            overwriteExisting: false,
                            fallbackText: ocrResult.fullText
                        )
                    }

                    // 同一张图里再找优惠。认到了就预填并展开，
                    // 顺手用「原价 − 优惠」把金额钉死，防止把原价记成实付。
                    if parsed?.isIncome != true,
                       let suggestion = DiscountParser.parse(
                            lines: ocrResult.lines.map { $0.text },
                            paidHint: parsed?.amount
                       ) {
                        if let parsedAmount = parsed?.amount {
                            amountString = amountInputString(
                                from: DiscountParser.resolvedPaid(parsedAmount: parsedAmount, suggestion: suggestion)
                            )
                        }
                        applyPendingDiscount(
                            discount: suggestion.discountAmount,
                            source: suggestion.source.rawValue,
                            label: suggestion.label
                        )
                    }
                }
            } catch {
                // Keep silent to avoid interrupting quick-entry flow.
            }
        }
    }

    private func cleanupPendingImage(at path: String) {
        guard !path.isEmpty else { return }
        try? FileManager.default.removeItem(atPath: path)
    }

    /// Parse OCR text (passed from shortcut's "Extract Text" action) to fill amount/category/note.
    private func parseAndFillFromText(_ text: String) {
        #if DEBUG
        print("[QuickRecord] parseAndFillFromText: \(text.prefix(80))...")
        #endif
        isRecognizingImage = true
        let parser = ProductionTransactionParserService()
        let parsedTransactions = parser.parse(text)
        handleParsedTransactions(parsedTransactions, fallbackText: text, overwriteExisting: false)

        if parsedTransactions.isEmpty {
            if let compact = compactNote(from: text) {
                note = compact
            }
        }

        isRecognizingImage = false
    }

    private func preferredCounterparty(from parsed: ParsedTransaction?) -> String? {
        guard let parsed else { return nil }

        let merchant = parsed.merchantName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !merchant.isEmpty, OCRSemanticFilter.isLikelyMerchantText(merchant) {
            return merchant
        }

        let toBiz = parsed.toBiz?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !toBiz.isEmpty, OCRSemanticFilter.isLikelyMerchantText(toBiz) {
            return toBiz
        }
        return nil
    }

    private func resolvedFundAccountKey(from parsed: ParsedTransaction?, rawText: String) -> String? {
        guard let parsed else { return nil }

        if let fundName = parsed.fundName,
           let mapped = mapFundNameToFundAccountKey(fundName) {
            return mapped
        }

        guard parsed.billSource != .unknown else { return nil }
        return BillSource.inferFundAccount(from: parsed.billSource, rawText: rawText)
    }

    /// 「招商银行信用卡(1234)」→ `wechat|credit|1234` 这样的组合写法，
    /// 这样既能看出是微信付的，也能认出是哪张卡。
    private func mapFundNameToFundAccountKey(_ fundName: String) -> String? {
        if let method = PaymentMethodParser.parseField(fundName) {
            return method.storageKey
        }
        let normalized = fundName.lowercased()
        if normalized.contains("微信") { return "wechat" }
        if normalized.contains("支付宝") { return "alipay" }
        return nil
    }

    /// 这个分类 key 到底属于支出格还是收入格。
    private func categoryAllows(_ key: String, isIncome: Bool) -> Bool {
        if let custom = CustomCategoryStore.shared.find(key: key) {
            return custom.isIncome == isIncome
        }
        return CategoryGuesser.isValid(key, isIncome: isIncome)
    }

    private func applyAutoTransactionType(_ isIncomeValue: Bool) {
        let targetType: TransactionType = isIncomeValue ? .income : .expense
        guard transactionType != targetType else { return }

        suppressTypeReset = true
        transactionType = targetType
        DispatchQueue.main.async {
            suppressTypeReset = false
        }
    }

    private func compactNote(from text: String) -> String? {
        OCRSemanticFilter.firstMeaningfulNoteLine(from: text, maxLength: 40)
    }

    private func amountInputString(from amount: Double) -> String {
        guard amount.isFinite else { return "0" }
        if amount == floor(amount) {
            return String(format: "%.0f", amount)
        }

        let fixed = String(format: "%.2f", amount)
        if fixed.hasSuffix("0") {
            return String(fixed.dropLast())
        }
        return fixed
    }

    private func shouldApplyParsedDate(_ parsedDate: Date) -> Bool {
        // 快捷导入默认使用账单真实时间；是否展示由首页日期筛选控制。
        let year = Calendar.current.component(.year, from: parsedDate)
        return (2000...2100).contains(year)
    }

    private func resolvedImportedTransactionDate(from parsedDate: Date?) -> Date {
        guard let parsedDate else { return Date() }
        return shouldApplyParsedDate(parsedDate) ? parsedDate : Date()
    }

    private func findLikelyDuplicateTransaction(
        amount: Double,
        isIncome: Bool,
        date: Date,
        categoryKey: String,
        merchantOrNote: String?
    ) -> BookkeepingTransaction? {
        let window: TimeInterval = 180
        let lower = date.addingTimeInterval(-window)
        let upper = date.addingTimeInterval(window)
        let roundedAmount = (amount * 100).rounded() / 100

        let request: NSFetchRequest<BookkeepingTransaction> = BookkeepingTransaction.fetchRequest()
        request.sortDescriptors = [
            NSSortDescriptor(keyPath: \BookkeepingTransaction.date, ascending: false),
            NSSortDescriptor(keyPath: \BookkeepingTransaction.createdAt, ascending: false)
        ]
        request.fetchLimit = 20
        request.predicate = NSPredicate(
            format: "date >= %@ AND date <= %@ AND isIncome == %@ AND amount >= %f AND amount <= %f",
            lower as NSDate,
            upper as NSDate,
            NSNumber(value: isIncome),
            roundedAmount - 0.01,
            roundedAmount + 0.01
        )

        guard let matches = try? viewContext.fetch(request), !matches.isEmpty else {
            return nil
        }

        let normalizedTargetText = normalizeDedupText(merchantOrNote)
        if normalizedTargetText.isEmpty {
            return matches.first { $0.categoryKey == categoryKey } ?? matches.first
        }

        return matches.first { tx in
            guard tx.categoryKey == categoryKey else { return false }
            let noteText = normalizeDedupText(tx.note)
            let merchantText = normalizeDedupText(tx.merchantName)
            return noteText == normalizedTargetText || merchantText == normalizedTargetText
        } ?? matches.first
    }

    private func normalizeDedupText(_ text: String?) -> String {
        guard let text else { return "" }
        return text
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: "\\s+", with: "", options: .regularExpression)
    }

    private func updateWidgetData() {
        TodayWidgetSync.refresh(in: viewContext)
    }
}

// MARK: - Record Details Sheet

struct RecordDetailsView: View {
    @Binding var note: String
    @Binding var date: Date
    @Binding var transactionType: TransactionType
    @Binding var selectedCategory: String?
    @Binding var selectedSubcategory: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationView {
            Form {
                Section(header: Text("类型")) {
                    Picker("类型", selection: $transactionType) {
                        Text("支出").tag(TransactionType.expense)
                        Text("收入").tag(TransactionType.income)
                        Text("转账").tag(TransactionType.transfer)
                    }
                    .pickerStyle(.segmented)
                }

                Section(header: Text("日期")) {
                    DatePicker("日期", selection: $date, displayedComponents: .date)
                }

                Section(header: Text("备注")) {
                    TextField("添加备注（可选）", text: $note)
                }
            }
            .navigationTitle("账单详情")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("完成") { dismiss() }
                        .foregroundColor(.warmTeal)
                }
            }
        }
    }
}

#Preview {
    NavigationView {
        QuickRecordView(showBackButton: true)
            .environment(\.managedObjectContext, PersistenceController.preview.container.viewContext)
            .environmentObject(AppRouter())
    }
    .navigationViewStyle(.stack)
}

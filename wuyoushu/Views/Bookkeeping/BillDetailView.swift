import SwiftUI
import UIKit
import CoreData

/// 账单详情 / 编辑页 — 默认直编
/// 支持修改金额、类目、备注、日期、资金账户、预算标记、来源
/// 支持删除和退款（按原单方向反向冲销）
@MainActor
struct BillDetailView: View {
    @ObservedObject private var syncedCategories = CustomCategoryStore.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.managedObjectContext) private var viewContext

    let transactionID: NSManagedObjectID

    @State private var transaction: BookkeepingTransaction?

    @State private var editAmount: String = ""
    @State private var editNote: String = ""
    @State private var editDate: Date = Date()
    @State private var editIsIncome: Bool = false
    @State private var editCategoryKey: String = ""
    @State private var editSubcategoryKey: String?
    @State private var showCategoryPicker = false
    @State private var editFundAccountKey: String = ""
    @State private var editNotInBudget: Bool = false
    @State private var editBillSource: String = ""

    @State private var showDeleteConfirm = false
    @State private var showRefundConfirm = false
    @State private var showFundAccountPicker = false
    @State private var isCommitting = false
    @State private var saveErrorMessage: String?

    /// 体检页里填的月收入，用来把金额换算成「几天收入」
    @AppStorage(DiagnosticsDefaults.monthlyIncomeKey) private var monthlyIncome: Double = 0

    private var parsedAmountForCost: Double? {
        let cleaned = editAmount.replacingOccurrences(of: ",", with: "")
        return Double(cleaned)
    }

    /// 按当前金额文字量出来的宽度，留 28pt 给光标和两边余量。
    private var amountFieldWidth: CGFloat {
        let sample = editAmount.isEmpty ? "0.00" : editAmount
        let font = UIFont.monospacedDigitSystemFont(ofSize: 36, weight: .bold)
        let width = (sample as NSString).size(withAttributes: [.font: font]).width
        return max(width + 28, 96)
    }

    private var categoryEmoji: String {
        BookkeepingCategory.find(key: editCategoryKey)?.emoji ?? "📦"
    }

    private var editableCategories: [BookkeepingCategory] {
        CategoryTree.categories(isIncome: editIsIncome)
    }

    private var canSave: Bool {
        guard transaction != nil else { return false }
        guard let amount = Double(editAmount) else { return false }
        return amount > 0 && !isCommitting
    }

    var body: some View {
        Group {
            if transaction != nil {
                ScrollView {
                    VStack(spacing: 0) {
                        headerCard
                            .padding(.horizontal, 16)
                            .padding(.top, 12)

                        detailList
                            .padding(.top, 16)

                        actionButtons
                            .padding(.top, 24)
                            .padding(.bottom, 40)
                    }
                }
            } else {
                missingRecordState
            }
        }
        .background(Color.appPageBackground)
        .navigationTitle("账单详情")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarLeading) {
                Button("关闭") { dismiss() }
                    .disabled(isCommitting)
            }
            ToolbarItem(placement: .navigationBarTrailing) {
                Button("保存") { saveChanges() }
                    .font(.body.weight(.semibold))
                    .disabled(!canSave)
            }
        }
        .confirmationDialog("确定删除这条记录？", isPresented: $showDeleteConfirm, titleVisibility: .visible) {
            Button("删除", role: .destructive) { deleteTransaction() }
        }
        .confirmationDialog("生成退款冲销记录？", isPresented: $showRefundConfirm, titleVisibility: .visible) {
            Button("退款", role: .destructive) { createRefund() }
        }
        .persistenceSaveErrorAlert($saveErrorMessage)
        .onAppear { loadTransaction() }
    }

    // MARK: - States

    private var missingRecordState: some View {
        VStack(spacing: 12) {
            Image(systemName: "doc.text.magnifyingglass")
                .font(.system(size: 32, weight: .semibold))
                .foregroundStyle(.secondary)
            Text("记录不存在或已删除")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(.primary)
            Text("请返回列表后重试")
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.horizontal, 24)
    }

    // MARK: - Header

    /// 机会成本：这一行只在体检页填过月收入后才出现。
    /// 写「天收入」而不是「天工资」，因为有人是月入不是月薪。
    private func opportunityLine(amount: Double) -> some View {
        let daily = monthlyIncome / 30
        let days = OpportunityCost.daysOfLiving(amount: amount, dailySpend: daily)
        let future = OpportunityCost.futureValue(amount: amount)
        let dayText = String(format: "%.1f", days)
        let futureText = String(format: "¥%.0f", future)
        let line = "≈ " + dayText + " 天收入 · 按年化 6% 放十年是 " + futureText
        return Text(line)
            .font(.system(size: 11))
            .foregroundStyle(Color.textTertiary)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
    }

    private var headerCard: some View {
        VStack(spacing: 12) {
            CategoryIconView(key: editCategoryKey, emoji: categoryEmoji, size: 34)
                .frame(height: 44)

            // 金额框必须按文字实际宽度收窄。
            // 之前给的是「占满剩余空间 + 文字居中」，TextField 一撑开就把「¥」顶到卡片最左边，
            // 数字在剩下的空间里居中 —— 截图里 ¥ 和 18.48 隔了半个屏幕，就是这么来的。
            HStack(spacing: 2) {
                Text("¥")
                    .font(.system(size: 26, weight: .semibold, design: .rounded))
                    .foregroundStyle(.secondary)
                TextField("0.00", text: $editAmount)
                    .font(.system(size: 36, weight: .bold, design: .rounded))
                    .multilineTextAlignment(.center)
                    .keyboardType(.decimalPad)
                    .monospacedDigit()
                    .frame(width: amountFieldWidth)
            }
            .foregroundStyle(editIsIncome ? Color.profitGreen : .primary)
            .animation(.easeOut(duration: 0.12), value: amountFieldWidth)

            if !editIsIncome, monthlyIncome > 0, let amount = parsedAmountForCost, amount > 0 {
                opportunityLine(amount: amount)
            }

            HStack(spacing: 8) {
                typeToggleButton(label: "支出", active: !editIsIncome)
                    .onTapGesture { switchIncome(false) }
                typeToggleButton(label: "收入", active: editIsIncome)
                    .onTapGesture { switchIncome(true) }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 24)
        .cardStyle(variant: .default, radius: CardRadius.large)
    }

    private func typeToggleButton(label: String, active: Bool) -> some View {
        Text(label)
            .font(.system(size: 13, weight: active ? .bold : .medium, design: .rounded))
            .foregroundStyle(active ? .white : .secondary)
            .padding(.horizontal, 22)
            .padding(.vertical, 7)
            .background(
                Group {
                    if active {
                        LinearGradient(
                            colors: [Color.heroGradientTop, Color.heroGradientBottom],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    } else {
                        Color.appPillBackground
                    }
                }
            )
            .clipShape(Capsule())
            .shadow(color: active ? Color.warmTeal.opacity(0.3) : .clear, radius: 4, y: 2)
    }

    // MARK: - Row Icon Helper

    private func rowIcon(_ systemName: String, color: Color) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(color.opacity(0.12))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .stroke(color.opacity(0.2), lineWidth: 0.6)
                )
            Image(systemName: systemName)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(color)
        }
        .frame(width: 28, height: 28)
    }

    // MARK: - Detail List

    private var detailList: some View {
        VStack(spacing: 0) {
            categoryPickerRow
            merchantRow
            editNoteRow
            editDateRow
            fundAccountPickerRow
            toggleRow(systemName: "target", color: .semanticWarning, label: "不计入预算", isOn: $editNotInBudget)
            editSourceRow

            if let transaction {
                detailRow(systemName: "number", color: .secondary, label: "账单ID", value: transaction.id.uuidString.prefix(8).description + "…")
            }
        }
        .padding(.vertical, 4)
        .cardStyle(variant: .default, radius: CardRadius.medium)
        .padding(.horizontal, 16)
    }

    private func detailRow(systemName: String, color: Color, label: String, value: String) -> some View {
        HStack(spacing: 12) {
            rowIcon(systemName, color: color)

            Text(label)
                .font(.system(size: 14))
                .foregroundStyle(.secondary)

            Spacer()

            Text(value)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .overlay(alignment: .bottom) {
            Divider().padding(.leading, 56)
        }
    }

    /// 导入进来的记录常常只有商户名、没有备注，单独显示出来，避免用户以为名字丢了
    @ViewBuilder
    private var merchantRow: some View {
        if let merchant = transaction?.merchantName?.trimmingCharacters(in: .whitespacesAndNewlines),
           !merchant.isEmpty {
            detailRow(systemName: "storefront", color: .warmTeal, label: "商户", value: merchant)
        }
    }

    private var editNoteRow: some View {
        HStack(spacing: 12) {
            rowIcon("note.text", color: .warmTeal)
            Text("备注")
                .font(.system(size: 14))
                .foregroundStyle(.secondary)
            Spacer()
            TextField("添加备注", text: $editNote)
                .font(.system(size: 14))
                .multilineTextAlignment(.trailing)
                .foregroundStyle(.primary)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .overlay(alignment: .bottom) {
            Divider().padding(.leading, 56)
        }
    }

    private var editDateRow: some View {
        HStack(spacing: 12) {
            rowIcon("calendar", color: .semanticInfo)
            Text("日期")
                .font(.system(size: 14))
                .foregroundStyle(.secondary)
            Spacer()
            DatePicker("", selection: $editDate, displayedComponents: [.date, .hourAndMinute])
                .labelsHidden()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .overlay(alignment: .bottom) {
            Divider().padding(.leading, 56)
        }
    }

    /// 类目行：系统 menu 风格的 Picker 只渲染纯文字，图标一个都显示不出来，
    /// 所以改成「一行文字 + 点开一整页图标网格」，顺带能把二级分类一起选掉。
    private var categoryPickerRow: some View {
        Button {
            showCategoryPicker = true
        } label: {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.warmTeal.opacity(0.12))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .stroke(Color.warmTeal.opacity(0.2), lineWidth: 0.6)
                        )
                    CategoryIconView(key: editCategoryKey, emoji: categoryEmoji, size: 15)
                }
                .frame(width: 28, height: 28)

                Text("类目")
                    .font(.system(size: 14))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 8)

                Text(categoryDisplayText)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(Color.primary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .trailing)

                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color.textTertiary)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .overlay(alignment: .bottom) {
            Divider().padding(.leading, 56)
        }
    }

    /// 「餐饮」或「餐饮 · 午餐」，二级没选就只显示一级。
    private var categoryDisplayText: String {
        guard let category = BookkeepingCategory.find(key: editCategoryKey) else { return "未设置" }
        // 二级必须真的属于这个一级，老数据里可能有跨分类的脏值（比如「交通 · 午餐」）
        guard let subKey = editSubcategoryKey,
              let sub = BookkeepingCategory.findSubcategory(key: subKey),
              BookkeepingCategory.find(key: subKey)?.key == category.key else {
            return category.localizedName
        }
        return category.localizedName + " · " + sub.localizedName
    }

    /// 付款方式这一行不能用系统 menu 风格 Picker。
    /// 宽度不够时它会把标题折成三行（「微信 / · 储蓄卡 / (3529)」），
    /// 撑高的内容还会溢出行外，直接压到下面「不计入预算」的开关上。
    /// 改成「一行文字 + 点击弹出选择器」，长名字统一尾部截断，行高恒定。
    private var fundAccountPickerRow: some View {
        Button {
            showFundAccountPicker = true
        } label: {
            HStack(spacing: 12) {
                rowIcon("creditcard.fill", color: .warmYellow)

                Text("付款方式")
                    .font(.system(size: 14))
                    .foregroundStyle(.secondary)
                    .fixedSize()

                Spacer(minLength: 8)

                HStack(spacing: 5) {
                    // 平台徽标换成各家的图标；名字里不再塞 emoji，省下来的宽度留给卡名
                    if let method = PaymentMethod.fromStorage(editFundAccountKey) {
                        PaymentPlatformBadge(platform: method.platform, size: 15)
                    }
                    Text(fundAccountDisplayText)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(editFundAccountKey.isEmpty ? Color.textSecondary : Color.primary)
                .frame(maxWidth: .infinity, alignment: .trailing)

                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color.textTertiary)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .overlay(alignment: .bottom) {
            Divider().padding(.leading, 56)
        }
        .sheet(isPresented: $showFundAccountPicker) {
            PaymentMethodPickerSheet(selectedKey: fundAccountSelectionBinding)
        }
        .sheet(isPresented: $showCategoryPicker) {
            CategoryPickerSheet(
                categoryKey: $editCategoryKey,
                subcategoryKey: $editSubcategoryKey,
                isIncome: editIsIncome
            )
        }
    }

    /// 明细页要能看出「微信里的这张卡」和「支付宝里的这张卡」，所以用带平台前缀的名字
    private var fundAccountDisplayText: String {
        guard let method = PaymentMethod.fromStorage(editFundAccountKey) else { return "未设置" }
        return method.pickerTitle(cardName: method.matchedCard()?.name)
    }

    /// Picker 组件要的是 `String?`，表单里存的是 `String`（空串表示没选）
    private var fundAccountSelectionBinding: Binding<String?> {
        Binding(
            get: { editFundAccountKey.isEmpty ? nil : editFundAccountKey },
            set: { editFundAccountKey = $0 ?? "" }
        )
    }

    /// 来源显示成中文。原来这里是个可编辑输入框，直接把存储值 `wechatPay` 露在界面上，
    /// 既看不懂也容易被改成解析不出来的字符串。
    private var editSourceRow: some View {
        detailRow(
            systemName: "arrow.left.arrow.right",
            color: .secondary,
            label: "来源",
            value: billSourceDisplayText
        )
    }

    private var billSourceDisplayText: String {
        guard !editBillSource.isEmpty else { return "手动录入" }
        return BillSource(rawValue: editBillSource)?.displayName ?? editBillSource
    }

    private func toggleRow(systemName: String, color: Color, label: String, isOn: Binding<Bool>) -> some View {
        HStack(spacing: 12) {
            rowIcon(systemName, color: color)
            Text(label)
                .font(.system(size: 14))
                .foregroundStyle(.secondary)
                .fixedSize()
            Spacer(minLength: 8)
            Toggle("", isOn: isOn)
                .labelsHidden()
                .fixedSize()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .overlay(alignment: .bottom) {
            Divider().padding(.leading, 56)
        }
    }

    // MARK: - Action Buttons

    private var actionButtons: some View {
        VStack(spacing: 12) {
            Button(action: { showRefundConfirm = true }) {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.uturn.backward")
                    Text("退款冲销")
                }
                .font(.system(size: 15, weight: .semibold, design: .rounded))
                .foregroundStyle(Color.warningOrange)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color.warningOrange.opacity(0.12))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .stroke(Color.warningOrange.opacity(0.25), lineWidth: 0.8)
                        )
                )
            }
            .tactilePressFeedback()
            .disabled(isCommitting || transaction == nil)

            Button(action: { showDeleteConfirm = true }) {
                HStack(spacing: 6) {
                    Image(systemName: "trash")
                    Text("删除记录")
                }
                .font(.system(size: 15, weight: .semibold, design: .rounded))
                .foregroundStyle(Color.lossRed)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color.lossRed.opacity(0.12))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .stroke(Color.lossRed.opacity(0.25), lineWidth: 0.8)
                        )
                )
            }
            .tactilePressFeedback()
            .disabled(isCommitting || transaction == nil)
        }
        .padding(.horizontal, 16)
    }

    // MARK: - Actions

    private func loadTransaction() {
        do {
            guard let fetched = try viewContext.existingObject(with: transactionID) as? BookkeepingTransaction else {
                transaction = nil
                return
            }
            transaction = fetched

            editAmount = String(format: "%.2f", fetched.normalizedAmount)
            editNote = fetched.note ?? ""
            editDate = fetched.date
            editIsIncome = fetched.isIncome
            editCategoryKey = fetched.categoryKey
            editSubcategoryKey = fetched.subcategoryKey
            editFundAccountKey = fetched.fundAccountKey ?? ""
            editNotInBudget = fetched.notInBudget
            editBillSource = fetched.billSource ?? ""

            if editCategoryKey.isEmpty {
                editCategoryKey = editableCategories.first?.key ?? ""
            }
        } catch {
            transaction = nil
            print("[BillDetailView] load failed: \(error)")
        }
    }

    private func switchIncome(_ income: Bool) {
        guard !isCommitting else { return }
        editIsIncome = income
        if !editableCategories.contains(where: { $0.key == editCategoryKey }) {
            editCategoryKey = editableCategories.first?.key ?? ""
            editSubcategoryKey = nil
        }
    }

    private func saveChanges() {
        guard let transaction, let amount = Double(editAmount), amount > 0 else { return }
        guard !isCommitting else { return }

        isCommitting = true

        transaction.amount = amount
        transaction.note = editNote.isEmpty ? nil : editNote
        transaction.date = editDate
        transaction.isIncome = editIsIncome
        transaction.categoryKey = editCategoryKey
        transaction.subcategoryKey = editSubcategoryKey
        transaction.fundAccountKey = editFundAccountKey.isEmpty ? nil : editFundAccountKey
        transaction.notInBudget = editNotInBudget
        transaction.billSource = editBillSource.isEmpty ? nil : editBillSource

        saveErrorMessage = PersistenceSaveCoordinator.save(viewContext)
        isCommitting = false

        // 老问题：保存成功却停在原页，用户根本分不清有没有存上。
        // 写库成功就直接关掉，并给一条轻提示；失败则留在页面弹错误。
        if saveErrorMessage == nil {
            ToastCenter.shared.saved("已保存")
            dismiss()
        }
    }

    private func deleteTransaction() {
        guard let transaction else { return }
        guard !isCommitting else { return }

        isCommitting = true
        viewContext.delete(transaction)

        if let error = PersistenceSaveCoordinator.save(viewContext) {
            saveErrorMessage = error
            isCommitting = false
            return
        }
        self.transaction = nil
        ToastCenter.shared.show("已删除")
        dismiss()
    }

    private func createRefund() {
        guard let transaction else { return }
        guard !isCommitting else { return }

        isCommitting = true

        let originalID = transaction.id.uuidString
        let reversedIncome = !transaction.isIncome
        _ = BookkeepingTransaction(
            context: viewContext,
            amount: transaction.normalizedAmount,
            categoryKey: transaction.categoryKey,
            note: "退款冲销(原单\(String(originalID.prefix(8)))): \(transaction.note ?? transaction.categoryName)",
            date: Date(),
            isIncome: reversedIncome,
            fundAccountKey: transaction.fundAccountKey,
            notInBudget: transaction.notInBudget,
            billSource: "refund_of:\(originalID)",
            merchantName: transaction.merchantName
        )

        if let error = PersistenceSaveCoordinator.save(viewContext) {
            saveErrorMessage = error
            isCommitting = false
            return
        }
        ToastCenter.shared.show("已生成退款记录")
        dismiss()
    }
}

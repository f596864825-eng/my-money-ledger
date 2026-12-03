import SwiftUI

/// 编辑单个资产账户的当前余额
struct AccountBalanceEditorView: View {
    let kind: MoneyAccountKind
    @ObservedObject private var store = MoneyAccountStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var amountText: String = ""

    var body: some View {
        NavigationView {
            Form {
                Section(header: Text("当前余额")) {
                    HStack {
                        Text("¥")
                            .font(.dsAmount(22, weight: .semibold))
                            .foregroundStyle(Color.textSecondary)
                        TextField("0.00", text: $amountText)
                            .font(.dsAmount(22, weight: .semibold))
                            .keyboardType(.decimalPad)
                    }
                }
                Section(header: Text("账户")) {
                    HStack {
                        Image(systemName: kind.icon)
                            .foregroundStyle(Color.brandPrimary500)
                        Text(kind.displayName)
                            .foregroundStyle(Color.textPrimary)
                    }
                }
                Section(footer: Text("这里填写你现在这个账户里实际有多少钱。首页的可用现金和净资产会根据它自动更新。")) {
                    EmptyView()
                }
            }
            .navigationTitle("设置余额")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        // 留空表示「不改动」，避免误触把余额清成 0
                        let trimmed = amountText.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !trimmed.isEmpty, let value = Self.parseMoney(trimmed) {
                            store.setBalance(value, for: kind)
                        }
                        Haptics.success()
                        dismiss()
                    }
                }
            }
            .onAppear {
                let current = store.balance(for: kind)
                amountText = current == 0 ? "" : String(format: "%.2f", current)
            }
        }
    }

    /// 兼容中文输入法下的小数点与全角数字。
    static func parseMoney(_ text: String) -> Double? {
        let normalized = text
            .replacingOccurrences(of: "，", with: ".")
            .replacingOccurrences(of: ",", with: ".")
            .replacingOccurrences(of: "。", with: ".")
            .replacingOccurrences(of: " ", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty else { return nil }
        return Double(normalized)
    }
}

/// 新增 / 编辑信用卡，含还款操作
struct CreditCardEditorView: View {
    let card: CreditCard?
    @ObservedObject private var store = MoneyAccountStore.shared
    @Environment(\.dismiss) private var dismiss

    @State private var name: String = ""
    @State private var limitText: String = ""
    @State private var owedText: String = ""
    @State private var repaymentDay: Int = 1
    @State private var repayText: String = ""
    @State private var chargeText: String = ""
    @State private var last4: String = ""
    @State private var showDeleteConfirm = false

    private var isEditing: Bool { card != nil }

    /// 从存储里取这张卡的最新状态，避免用打开页面时的旧值做累加。
    private var liveCard: CreditCard? {
        guard let card else { return nil }
        return store.accounts.creditCards.first { $0.id == card.id }
    }

    var body: some View {
        NavigationView {
            Form {
                Section(header: Text("卡片信息"), footer: Text("「卡号后四位」填了以后，微信/支付宝账单截图里出现这张卡，就能自动认出来是哪张。")) {
                    TextField("名称，如 招行信用卡", text: $name)
                    HStack {
                        Text("额度")
                        Spacer()
                        TextField("0.00", text: $limitText)
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                            .frame(width: 120)
                    }
                    HStack {
                        Text("当前欠款")
                        Spacer()
                        TextField("0.00", text: $owedText)
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                            .frame(width: 120)
                    }
                    HStack {
                        Text("卡号后四位")
                        Spacer()
                        TextField("如 1234", text: $last4)
                            .keyboardType(.numberPad)
                            .multilineTextAlignment(.trailing)
                            .frame(width: 100)
                            .onChange(of: last4) { value in
                                // 只留数字，最多 4 位
                                let digits = String(value.filter { $0.isNumber }.prefix(4))
                                if digits != value { last4 = digits }
                            }
                    }
                    Stepper(value: $repaymentDay, in: 1...31) {
                        HStack {
                            Text("每月还款日")
                            Spacer()
                            Text("\(repaymentDay) 日")
                                .foregroundStyle(Color.textSecondary)
                        }
                    }
                }

                if isEditing {
                    Section(header: Text("快速还款"), footer: Text("输入本次还款金额，欠款会立即减少，并同步到首页净资产。")) {
                        HStack {
                            Text("还款金额")
                            Spacer()
                            TextField("0.00", text: $repayText)
                                .keyboardType(.decimalPad)
                                .multilineTextAlignment(.trailing)
                                .frame(width: 120)
                        }
                        Button {
                            performRepay()
                        } label: {
                            Text("确认还款")
                                .foregroundStyle(Color.brandPrimary500)
                        }
                        .disabled((AccountBalanceEditorView.parseMoney(repayText) ?? 0) <= 0)
                    }

                    Section(header: Text("记一笔消费"), footer: Text("刷卡后在这里加上金额，欠款会立即增加。")) {
                        HStack {
                            Text("消费金额")
                            Spacer()
                            TextField("0.00", text: $chargeText)
                                .keyboardType(.decimalPad)
                                .multilineTextAlignment(.trailing)
                                .frame(width: 120)
                        }
                        Button {
                            performCharge()
                        } label: {
                            Text("确认增加欠款")
                                .foregroundStyle(Color.expenseRed)
                        }
                        .disabled((AccountBalanceEditorView.parseMoney(chargeText) ?? 0) <= 0)
                    }

                    Section {
                        Button(role: .destructive) {
                            showDeleteConfirm = true
                        } label: {
                            Text("删除这张卡")
                        }
                    }
                }
            }
            .navigationTitle(isEditing ? "编辑卡片" : "添加卡片")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") { save() }
                }
            }
            .onAppear {
                if let card {
                    name = card.name
                    limitText = card.limit == 0 ? "" : String(format: "%.2f", card.limit)
                    owedText = card.owed == 0 ? "" : String(format: "%.2f", card.owed)
                    repaymentDay = card.repaymentDay
                    last4 = card.last4 ?? ""
                }
            }
            .alert("确认删除", isPresented: $showDeleteConfirm) {
                Button("删除", role: .destructive) {
                    if let card { store.removeCreditCard(id: card.id) }
                    dismiss()
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("删除后这张卡的欠款不再计入净资产，账单记录不受影响。")
            }
        }
    }

    /// 立即还款：以存储里的实时欠款为基准扣减，再把输入框同步成最新欠款，
    /// 这样连续还款、或还款后又点「保存」都不会把欠款写回旧值。
    private func performRepay() {
        guard let card, let amount = AccountBalanceEditorView.parseMoney(repayText), amount > 0 else { return }
        store.repay(cardID: card.id, amount: amount)
        if let live = liveCard {
            owedText = live.owed == 0 ? "" : String(format: "%.2f", live.owed)
        }
        repayText = ""
        Haptics.success()
    }

    private func performCharge() {
        guard let card, let amount = AccountBalanceEditorView.parseMoney(chargeText), amount > 0 else { return }
        store.charge(cardID: card.id, amount: amount)
        if let live = liveCard {
            owedText = live.owed == 0 ? "" : String(format: "%.2f", live.owed)
        }
        chargeText = ""
        Haptics.success()
    }

    private func save() {
        let trimmedLimit = limitText.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedOwed = owedText.trimmingCharacters(in: .whitespacesAndNewlines)

        // 留空表示不改动（编辑态），新增态留空按 0 处理
        let limit = trimmedLimit.isEmpty
            ? (liveCard?.limit ?? 0)
            : (AccountBalanceEditorView.parseMoney(trimmedLimit) ?? liveCard?.limit ?? 0)
        let owed = trimmedOwed.isEmpty
            ? (liveCard?.owed ?? 0)
            : (AccountBalanceEditorView.parseMoney(trimmedOwed) ?? liveCard?.owed ?? 0)

        let newCard = CreditCard(
            id: card?.id ?? UUID(),
            name: name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "信用卡" : name,
            limit: max(limit, 0),
            owed: max(owed, 0),
            repaymentDay: repaymentDay,
            last4: last4.isEmpty ? nil : last4
        )
        if isEditing {
            store.updateCreditCard(newCard)
        } else {
            store.addCreditCard(newCard)
        }
        Haptics.success()
        dismiss()
    }
}

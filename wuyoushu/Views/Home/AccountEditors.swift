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
                        let value = Double(amountText) ?? 0
                        store.setBalance(value, for: kind)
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
    @State private var showDeleteConfirm = false

    private var isEditing: Bool { card != nil }

    var body: some View {
        NavigationView {
            Form {
                Section(header: Text("卡片信息")) {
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
                    Section(header: Text("快速还款"), footer: Text("输入本次还款金额，欠款会自动减少。")) {
                        HStack {
                            Text("还款金额")
                            Spacer()
                            TextField("0.00", text: $repayText)
                                .keyboardType(.decimalPad)
                                .multilineTextAlignment(.trailing)
                                .frame(width: 120)
                        }
                        Button {
                            let amount = Double(repayText) ?? 0
                            guard amount > 0, let card else { return }
                            store.repay(cardID: card.id, amount: amount)
                            let newOwed = max(card.owed - amount, 0)
                            owedText = String(format: "%.2f", newOwed)
                            repayText = ""
                            Haptics.success()
                        } label: {
                            Text("确认还款")
                                .foregroundStyle(Color.brandPrimary500)
                        }
                        .disabled((Double(repayText) ?? 0) <= 0)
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
                }
            }
            .alert("确认删除", isPresented: $showDeleteConfirm) {
                Button("删除", role: .destructive) {
                    if let card { store.removeCreditCard(id: card.id) }
                    dismiss()
                }
                Button("取消", role: .cancel) {}
            }
        }
    }

    private func save() {
        let newCard = CreditCard(
            id: card?.id ?? UUID(),
            name: name.isEmpty ? "信用卡" : name,
            limit: Double(limitText) ?? 0,
            owed: Double(owedText) ?? 0,
            repaymentDay: repaymentDay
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

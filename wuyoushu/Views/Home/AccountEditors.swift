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
                if kind == .debit {
                    // 储蓄卡没有单一余额，它是各张卡相加的结果。
                    // 万一被别处打开，也不能让人在这里填一个对不上的总数。
                    Section(header: Text("储蓄卡余额")) {
                        Text("储蓄卡余额由各张卡汇总得出，请回到首页展开「储蓄卡」逐张填写。")
                            .font(.system(size: 13))
                            .foregroundStyle(Color.textSecondary)
                    }
                } else {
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
                    Section(footer: Text("这里填写你现在这个账户里实际有多少钱。首页的可用现金和净资产会根据它自动更新。之后用这个账户付的钱会在这里自动减。")) {
                        EmptyView()
                    }
                }

                if kind != .debit {
                    BalanceCalibrationSection(target: .asset(kind.rawValue))
                }
            }
            .navigationTitle("设置余额")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                // 条件放在 ToolbarItem 内部：直接在外层写 if 会让
                // toolbar(content:) 的重载解析产生歧义（ambiguous use）。
                ToolbarItem(placement: .confirmationAction) {
                    if kind != .debit {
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
        guard !normalized.isEmpty, let value = Double(normalized), value.isFinite else { return nil }
        return value
    }
}

/// 新增 / 编辑信用卡或储蓄卡，含还款操作
struct CreditCardEditorView: View {
    let card: CreditCard?
    /// 新增时预选的类型：从「信用卡」入口进来是 credit，从「储蓄卡」入口进来是 debit
    let initialKind: BankCardKind
    @ObservedObject private var store = MoneyAccountStore.shared
    @Environment(\.dismiss) private var dismiss

    init(card: CreditCard?, initialKind: BankCardKind = .credit) {
        self.card = card
        self.initialKind = initialKind
    }

    @State private var name: String = ""
    @State private var limitText: String = ""
    @State private var owedText: String = ""
    /// 储蓄卡的余额
    @State private var balanceText: String = ""
    @State private var repaymentDay: Int = 1
    @State private var repayText: String = ""
    @State private var chargeText: String = ""
    /// 还款的钱从哪个账户出
    @State private var repaySourceKey: String = ""
    /// 用户输入的完整卡号（或只输后四位），保存时只留后四位
    @State private var cardNumber: String = ""
    @State private var kind: BankCardKind = .credit
    @State private var showDeleteConfirm = false

    private var isEditing: Bool { card != nil }
    private var isDebit: Bool { kind == .debit }
    /// 花呗和借呗没有实体卡，额度都可以留空
    private var isCreditLike: Bool { kind == .huabei || kind == .jiebei }
    /// 花呗没有实体卡，也没有还款日之外的东西要填卡号
    private var showsCardNumber: Bool { kind.hasCardNumber }

    /// 这个入口能选哪些类型。
    ///
    /// 以前一律是「信用卡 / 储蓄卡」两项，于是「信用卡 / 花呗」那一块的 ＋
    /// 也能开出储蓄卡，和下面「储蓄卡」那一块的 ＋ 完全重复。
    /// 现在按入口分：负债入口只给「信用卡 / 花呗」，储蓄卡入口只有储蓄卡；
    /// 编辑已有卡片时类型锁死，免得改类型后欠款、卡号的语义全乱。
    private var availableKinds: [BankCardKind] {
        if let card { return [card.kind] }
        return initialKind == .debit ? [.debit] : [.credit, .huabei, .jiebei]
    }

    private var namePlaceholder: String {
        switch kind {
        case .debit: return "银行名，如 招商银行"
        case .huabei: return "名称，如 花呗"
        case .jiebei: return "名称，如 借呗"
        case .credit: return "名称，如 招行信用卡"
        }
    }

    private var sectionFooter: String {
        switch kind {
        case .debit:
            return "填这张卡现在有多少钱，用这张卡付的账会自动从这里减。各卡余额会汇总到首页「储蓄卡」那一行。卡号填完整的也行，只保存后四位。"
        case .huabei:
            return "花呗按负债算：填上当前欠款，首页净资产会自动扣掉。额度可以留空。"
        case .jiebei:
            return "借呗按负债算：填上还没还的金额，首页净资产会自动扣掉。额度（可借额度）可以留空。用借呗的钱不用记成消费，只在这里维护欠款和还款。"
        case .credit:
            return "卡号填了以后，微信/支付宝账单截图里出现这张卡，就能自动认出是哪张。卡号填完整的也行，只保存后四位。"
        }
    }

    /// 输入了 4 位以上时，提示会存下哪四位
    private var last4Preview: String? {
        let digits = cardNumber.filter { $0.isNumber }
        guard digits.count >= 4 else { return nil }
        return String(digits.suffix(4))
    }

    /// 从存储里取这张卡的最新状态，避免用打开页面时的旧值做累加。
    private var liveCard: CreditCard? {
        guard let card else { return nil }
        return store.accounts.creditCards.first { $0.id == card.id }
    }

    /// 还款可以从哪儿出钱：现金、微信、支付宝，以及每一张储蓄卡。
    private struct RepaySource: Identifiable {
        let id: String
        let name: String
    }

    private var repaymentSources: [RepaySource] {
        var list: [RepaySource] = [
            RepaySource(id: "cash", name: "现金"),
            RepaySource(id: "wechat", name: "微信"),
            RepaySource(id: "alipay", name: "支付宝")
        ]
        for debit in store.accounts.debitCards {
            let key = PaymentMethod(
                platform: .bank,
                tool: .debit,
                last4: debit.last4,
                cardID: debit.id
            ).storageKey
            let suffix = debit.last4.map { "(\($0))" } ?? ""
            list.append(RepaySource(id: key, name: debit.name + suffix))
        }
        return list
    }

    var body: some View {
        NavigationView {
            Form {
                Section(
                    header: Text("卡片信息"),
                    footer: Text(sectionFooter)
                ) {
                    // 只有一个类型时不必给用户看一个只有一项的分段控件
                    if availableKinds.count > 1 {
                        Picker("类型", selection: $kind) {
                            ForEach(availableKinds) { item in
                                Text(item.displayName).tag(item)
                            }
                        }
                        .pickerStyle(.segmented)
                    }

                    TextField(namePlaceholder, text: $name)

                    if showsCardNumber {
                        HStack {
                            Text("卡号")
                            Spacer()
                            TextField("完整卡号或后四位", text: $cardNumber)
                                .keyboardType(.numberPad)
                                .multilineTextAlignment(.trailing)
                                .onChange(of: cardNumber) { value in
                                    // 只留数字，最多 19 位（完整卡号长度）
                                    let digits = String(value.filter { $0.isNumber }.prefix(19))
                                    if digits != value { cardNumber = digits }
                                }
                        }
                        if let last4Preview, cardNumber.count > 4 {
                            HStack {
                                Spacer()
                                Text("只保存尾号 \(last4Preview)")
                                    .font(.system(size: 11))
                                    .foregroundStyle(Color.textTertiary)
                            }
                        }
                    }

                    if !isDebit {
                        HStack {
                            Text("额度")
                            Spacer()
                            TextField(isCreditLike ? "可留空" : "0.00", text: $limitText)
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
                    } else {
                        // 储蓄卡只填余额。之后用这张卡付的钱会自动在这里减。
                        HStack {
                            Text("当前余额")
                            Spacer()
                            TextField("0.00", text: $balanceText)
                                .keyboardType(.decimalPad)
                                .multilineTextAlignment(.trailing)
                                .frame(width: 120)
                        }
                    }
                }

                if isEditing, !isDebit {
                    Section(header: Text("快速还款"), footer: Text("输入本次还款金额并选从哪个账户出：信用卡欠款减少，储蓄卡/微信/支付宝的余额同时减少。")) {
                        HStack {
                            Text("还款金额")
                            Spacer()
                            TextField("0.00", text: $repayText)
                                .keyboardType(.decimalPad)
                                .multilineTextAlignment(.trailing)
                                .frame(width: 120)
                        }
                        Picker("从哪个账户出", selection: $repaySourceKey) {
                            ForEach(repaymentSources) { source in
                                Text(source.name).tag(source.id)
                            }
                        }
                        .pickerStyle(.menu)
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
                }

                if isEditing {
                    Section {
                        Button(role: .destructive) {
                            showDeleteConfirm = true
                        } label: {
                            Text("删除这张卡")
                        }
                    }
                }

                if let card {
                    BalanceCalibrationSection(target: .card(card.id))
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
                    kind = card.kind
                    limitText = card.limit == 0 ? "" : String(format: "%.2f", card.limit)
                    owedText = card.owed == 0 ? "" : String(format: "%.2f", card.owed)
                    balanceText = card.balance == 0 ? "" : String(format: "%.2f", card.balance)
                    repaymentDay = card.repaymentDay
                    cardNumber = card.last4 ?? ""
                } else {
                    kind = initialKind
                }
                // 还款默认从第一张储蓄卡出，没有储蓄卡就默认现金
                if repaySourceKey.isEmpty {
                    repaySourceKey = store.accounts.debitCards.first.map { card in
                        PaymentMethod(platform: .bank, tool: .debit, last4: card.last4, cardID: card.id).storageKey
                    } ?? "cash"
                }
            }
            .alert("确认删除", isPresented: $showDeleteConfirm) {
                Button("删除", role: .destructive) {
                    if let card { store.removeCreditCard(id: card.id) }
                    dismiss()
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text(isDebit
                     ? "删除后买单时选不到这张卡，已记的账单不受影响。"
                     : "删除后这张卡的欠款不再计入净资产，账单记录不受影响。")
            }
        }
    }

    /// 立即还款：以存储里的实时欠款为基准扣减，再把输入框同步成最新欠款，
    /// 这样连续还款、或还款后又点「保存」都不会把欠款写回旧值。
    private func performRepay() {
        guard let card, let amount = AccountBalanceEditorView.parseMoney(repayText), amount > 0 else { return }
        let source = repaySourceKey.isEmpty ? repaymentSources.first?.id : repaySourceKey
        store.recordRepayment(cardID: card.id, amount: amount, sourceKey: source)
        if let live = liveCard {
            owedText = live.owed == 0 ? "" : String(format: "%.2f", live.owed)
        }
        repayText = ""
        ToastCenter.shared.saved("已还 \(String(format: "%.2f", amount))")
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
        let trimmedBalance = balanceText.trimmingCharacters(in: .whitespacesAndNewlines)

        // 留空表示不改动（编辑态），新增态留空按 0 处理
        let limit = trimmedLimit.isEmpty
            ? (liveCard?.limit ?? 0)
            : (AccountBalanceEditorView.parseMoney(trimmedLimit) ?? liveCard?.limit ?? 0)
        let owed = trimmedOwed.isEmpty
            ? (liveCard?.owed ?? 0)
            : (AccountBalanceEditorView.parseMoney(trimmedOwed) ?? liveCard?.owed ?? 0)
        let balance = trimmedBalance.isEmpty
            ? (liveCard?.balance ?? 0)
            : (AccountBalanceEditorView.parseMoney(trimmedBalance) ?? liveCard?.balance ?? 0)

        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        // 没填名字就用类型名兜底：信用卡 / 储蓄卡 / 花呗 / 借呗
        let resolvedName = trimmedName.isEmpty ? kind.displayName : trimmedName

        let newCard = CreditCard(
            id: card?.id ?? UUID(),
            name: resolvedName,
            // 储蓄卡不是负债，额度和欠款一律按 0 存，免得混进净资产
            limit: isDebit ? 0 : max(limit, 0),
            owed: isDebit ? 0 : max(owed, 0),
            // 储蓄卡余额允许为负（用户可能忘了补填），这里不夹 0
            balance: isDebit ? balance : 0,
            repaymentDay: repaymentDay,
            billDay: liveCard?.billDay,
            note: liveCard?.note,
            // 花呗没有实体卡，不存尾号，免得去买单时多出一条认不出的卡
            last4: showsCardNumber ? last4Preview : nil,
            kind: kind
        )
        if isEditing {
            store.updateCreditCard(newCard)
        } else {
            store.addCreditCard(newCard)
        }
        Haptics.success()
        ToastCenter.shared.saved(isEditing ? "已保存" : "已添加")
        dismiss()
    }
}

/// 信用卡还款：填金额、选从哪个账户出，欠款和存款同时变。
///
/// 单独做成一个弹层，是因为还款要同时动两个账户 ——
/// 放在卡片编辑页里既不容易发现，也说不清钱是从哪儿扣的。
struct RepaymentSheet: View {
    let card: CreditCard
    @ObservedObject private var store = MoneyAccountStore.shared
    @Environment(\.dismiss) private var dismiss

    @State private var amountText: String = ""
    @State private var sourceKey: String = ""

    private struct Source: Identifiable {
        let id: String
        let name: String
    }

    private var liveCard: CreditCard? {
        store.accounts.creditCards.first { $0.id == card.id }
    }

    private var owed: Double { liveCard?.owed ?? card.owed }

    private var amount: Double {
        AccountBalanceEditorView.parseMoney(amountText) ?? 0
    }

    /// 还款可以从哪儿出钱：现金、微信、支付宝，以及每一张储蓄卡。
    private var sources: [Source] {
        var list: [Source] = [
            Source(id: "cash", name: "现金"),
            Source(id: "wechat", name: "微信"),
            Source(id: "alipay", name: "支付宝")
        ]
        for debit in store.accounts.debitCards {
            let key = PaymentMethod(
                platform: .bank,
                tool: .debit,
                last4: debit.last4,
                cardID: debit.id
            ).storageKey
            let suffix = debit.last4.map { "(\($0))" } ?? ""
            list.append(Source(id: key, name: debit.name + suffix))
        }
        return list
    }

    private var selectedSourceName: String {
        sources.first { $0.id == sourceKey }?.name ?? "未选择"
    }

    private var remainingOwed: Double {
        max(owed - amount, 0)
    }

    var body: some View {
        NavigationView {
            Form {
                Section {
                    HStack {
                        Text("卡片")
                        Spacer()
                        Text(liveCard?.name ?? card.name)
                            .foregroundStyle(Color.textSecondary)
                    }
                    HStack {
                        Text("当前欠款")
                        Spacer()
                        Text(String(format: "¥%.2f", owed))
                            .foregroundStyle(Color.expenseRed)
                    }
                }

                Section(header: Text("还款金额")) {
                    HStack {
                        Text("¥")
                            .font(.dsAmount(20, weight: .semibold))
                            .foregroundStyle(Color.textSecondary)
                        TextField("0.00", text: $amountText)
                            .font(.dsAmount(20, weight: .semibold))
                            .keyboardType(.decimalPad)
                    }
                    if amount > 0 {
                        HStack {
                            Text("还完之后欠 \(String(format: "¥%.2f", remainingOwed))")
                                .font(.system(size: 11))
                                .foregroundStyle(Color.textTertiary)
                            Spacer()
                            if amount > owed {
                                Text("超出欠款的部分不会扣成负数")
                                    .font(.system(size: 11))
                                    .foregroundStyle(Color.semanticWarning)
                            }
                        }
                    }
                }

                Section(
                    header: Text("从哪个账户出"),
                    footer: Text("这笔钱会从「\(selectedSourceName)」里扣掉，同时这张卡的欠款减少。两边的数字都会立刻变。")
                ) {
                    Picker("来源", selection: $sourceKey) {
                        ForEach(sources) { source in
                            Text(source.name).tag(source.id)
                        }
                    }
                    .pickerStyle(.menu)
                }

                Section {
                    Button {
                        performRepay()
                    } label: {
                        Text("确认还款")
                            .frame(maxWidth: .infinity)
                            .foregroundStyle(amount > 0 ? Color.brandPrimary500 : Color.textTertiary)
                    }
                    .disabled(amount <= 0)
                }
            }
            .navigationTitle("还款")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
            .onAppear {
                if sourceKey.isEmpty {
                    sourceKey = store.accounts.debitCards.first.map { debit in
                        PaymentMethod(
                            platform: .bank,
                            tool: .debit,
                            last4: debit.last4,
                            cardID: debit.id
                        ).storageKey
                    } ?? "cash"
                }
            }
        }
        .navigationViewStyle(.stack)
    }

    private func performRepay() {
        guard amount > 0 else { return }
        store.recordRepayment(cardID: card.id, amount: amount, sourceKey: sourceKey)
        ToastCenter.shared.saved("已还 \(String(format: "%.2f", amount))")
        Haptics.success()
        dismiss()
    }
}

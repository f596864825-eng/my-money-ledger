import Foundation
import CoreData

/// 一条账单的完整快照。删除后用来「撤销」，不依赖 Core Data 的撤销栈。
struct BillSnapshot {
    let id: UUID
    let amount: Double
    let categoryKey: String
    let subcategoryKey: String?
    let note: String?
    let date: Date
    let isIncome: Bool
    let fundAccountKey: String?
    let notInBudget: Bool
    let billSource: String?
    let merchantName: String?
    /// 这一单的优惠。不带给一起删掉，5 秒后撤销回来账里就少了「省了多少」。
    let discount: PurchaseDiscount?

    init(_ transaction: BookkeepingTransaction) {
        id = transaction.id
        amount = transaction.normalizedAmount
        categoryKey = transaction.categoryKey
        subcategoryKey = transaction.subcategoryKey
        note = transaction.note
        date = transaction.date
        isIncome = transaction.isIncome
        fundAccountKey = transaction.fundAccountKey
        notInBudget = transaction.notInBudget
        billSource = transaction.billSource
        merchantName = transaction.merchantName
        discount = DiscountStore.shared.record(for: transaction.id)
    }

    @discardableResult
    func restore(in context: NSManagedObjectContext) -> BookkeepingTransaction {
        // 沿用原来的 id：优惠记录是按交易 id 挂着的一张表，
        // 撤销时换了 id，那条优惠就成了对不上号的孤儿。
        let restored = BookkeepingTransaction(
            context: context,
            id: id,
            amount: amount,
            categoryKey: categoryKey,
            subcategoryKey: subcategoryKey,
            note: note,
            date: date,
            isIncome: isIncome,
            fundAccountKey: fundAccountKey,
            notInBudget: notInBudget,
            billSource: billSource,
            merchantName: merchantName
        )
        return restored
    }
}

/// 列表里直接删除一条账单：读快照 → 删除 → 落盘。
/// 返回快照表示成功（可用于撤销），返回 nil 表示失败（已回滚）。
enum BillDeleter {
    static func delete(
        _ transaction: BookkeepingTransaction,
        in context: NSManagedObjectContext
    ) -> BillSnapshot? {
        let snapshot = BillSnapshot(transaction)
        context.delete(transaction)
        do {
            try context.save()
        } catch {
            context.rollback()
            return nil
        }
        // 落盘成功才清优惠。清早了、保存又失败，账回来了优惠却没了。
        DiscountStore.shared.remove(for: snapshot.id)
        if let source = snapshot.billSource, source.hasPrefix("refund_of:"),
           let origID = UUID(uuidString: String(source.dropFirst("refund_of:".count))) {
            DiscountStore.shared.clearRefunded(for: origID)
        }
        return snapshot
    }

    /// 撤销删除：按快照重新建一条。返回是否成功。
    static func restore(_ snapshot: BillSnapshot, in context: NSManagedObjectContext) -> Bool {
        snapshot.restore(in: context)
        do {
            try context.save()
        } catch {
            context.rollback()
            return false
        }
        // 落盘成功后再恢复优惠，避免保存失败时留下孤儿优惠记录
        if let discount = snapshot.discount {
            DiscountStore.shared.upsert(discount)
        }
        if let source = snapshot.billSource, source.hasPrefix("refund_of:"),
           let origID = UUID(uuidString: String(source.dropFirst("refund_of:".count))) {
            DiscountStore.shared.markRefunded(for: origID)
        }
        return true
    }
}

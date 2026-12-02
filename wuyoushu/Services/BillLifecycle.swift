import Foundation
import CoreData

/// 一条账单的完整快照。删除后用来「撤销」，不依赖 Core Data 的撤销栈。
struct BillSnapshot {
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

    init(_ transaction: BookkeepingTransaction) {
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
    }

    @discardableResult
    func restore(in context: NSManagedObjectContext) -> BookkeepingTransaction {
        BookkeepingTransaction(
            context: context,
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
        return true
    }
}

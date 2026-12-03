import Foundation
import CoreData

/// 内置分类补上「居家生活」之后，老用户自己建的同名分类会变成两条一样的入口。
///
/// 这里做一次性归并：显示名和内置分类撞了的自建分类，把它名下的账单、预算
/// 全部改挂到内置分类上，然后删掉这条自建记录。只跑一次，跑完打标记；
/// 名字对不上的（比如用户自己起的「奶茶基金」）一律不动。
enum CategoryMigration {

    private static let flagKey = "category_builtin_dedupe_v1"

    static func mergeDuplicateCustomCategories(context: NSManagedObjectContext) {
        guard !UserDefaults.standard.bool(forKey: flagKey) else { return }

        var index: [String: BookkeepingCategory] = [:]
        for category in BookkeepingCategory.expenseCategories {
            index[normalize(category.localizedName, isIncome: false)] = category
        }
        for category in BookkeepingCategory.incomeCategories {
            index[normalize(category.localizedName, isIncome: true)] = category
        }

        let duplicates = CustomCategoryStore.shared.categories.filter { custom in
            index[normalize(custom.name, isIncome: custom.isIncome)] != nil
        }
        guard !duplicates.isEmpty else {
            UserDefaults.standard.set(true, forKey: flagKey)
            return
        }

        var mutated = false
        for custom in duplicates {
            guard let target = index[normalize(custom.name, isIncome: custom.isIncome)] else { continue }
            moveTransactions(from: custom.categoryKey, to: target.key, context: context)
            moveBudgets(from: custom.categoryKey, to: target.key, context: context)
            _ = CustomCategoryStore.shared.delete(custom)
            mutated = true
        }

        if mutated {
            try? context.save()
        }
        UserDefaults.standard.set(true, forKey: flagKey)
    }

    // MARK: - 明细

    private static func normalize(_ name: String, isIncome: Bool) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: " ", with: "")
        return (isIncome ? "in|" : "out|") + trimmed.lowercased()
    }

    private static func moveTransactions(from oldKey: String, to newKey: String, context: NSManagedObjectContext) {
        let request = NSFetchRequest<NSManagedObject>(entityName: "BookkeepingTransaction")
        request.predicate = NSPredicate(format: "categoryKey == %@", oldKey)
        guard let rows = try? context.fetch(request) else { return }
        for row in rows {
            row.setValue(newKey, forKey: "categoryKey")
            // 自建分类没有二级，内置分类的二级也不能瞎猜
            row.setValue(nil, forKey: "subcategoryKey")
        }
    }

    /// 预算是按「分类 + 月份」唯一的一条。目标月份已经存在就合并金额，否则直接改挂。
    private static func moveBudgets(from oldKey: String, to newKey: String, context: NSManagedObjectContext) {
        let request = NSFetchRequest<NSManagedObject>(entityName: "BudgetEntry")
        request.predicate = NSPredicate(format: "categoryKey == %@", oldKey)
        guard let rows = try? context.fetch(request) else { return }

        for row in rows {
            guard let month = row.value(forKey: "month") as? Date else {
                row.setValue(newKey, forKey: "categoryKey")
                continue
            }

            let existingRequest = NSFetchRequest<NSManagedObject>(entityName: "BudgetEntry")
            existingRequest.predicate = NSPredicate(
                format: "categoryKey == %@ AND month == %@",
                newKey,
                month as NSDate
            )
            let existing = (try? context.fetch(existingRequest))?.first

            if let existing {
                let oldAmount = row.value(forKey: "monthlyAmount") as? Double ?? 0
                let newAmount = existing.value(forKey: "monthlyAmount") as? Double ?? 0
                existing.setValue(newAmount + oldAmount, forKey: "monthlyAmount")
                context.delete(row)
            } else {
                row.setValue(newKey, forKey: "categoryKey")
            }
        }
    }
}

import Foundation
import CoreData

/// 桌面小组件的「今天花了多少」缓存。
/// 记一笔、语音浮窗、批量导入这些入口都会改数据，统一走这里，避免各写一份。
enum TodayWidgetSync {
    static func refresh(in context: NSManagedObjectContext) {
        guard let defaults = UserDefaults(suiteName: Constants.Bookkeeping.widgetSuiteName) else { return }

        let today = Date()
        let dayStart = today.startOfDay
        let dayEnd = Calendar.current.date(byAdding: .day, value: 1, to: dayStart) ?? dayStart.addingTimeInterval(86_400)
        let request: NSFetchRequest<BookkeepingTransaction> = BookkeepingTransaction.fetchRequest()
        request.predicate = NSPredicate(
            format: "date >= %@ AND date < %@ AND isIncome == NO AND categoryKey != %@",
            dayStart as NSDate,
            dayEnd as NSDate,
            "transfer"
        )

        do {
            let transactions = try context.fetch(request)
            let totalExpense = transactions.reduce(0.0) { $0 + $1.normalizedAmount }
            let summary = TodaySummary(
                totalExpense: totalExpense,
                transactionCount: transactions.count,
                dateString: today.shortDateString
            )
            if let data = try? JSONEncoder().encode(summary) {
                defaults.set(data, forKey: Constants.Bookkeeping.widgetTodaySummaryKey)
            }
        } catch {
            // 小组件写失败不影响记账主流程
        }
    }
}

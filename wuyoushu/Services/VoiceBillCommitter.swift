import Foundation
import CoreData

/// 语音浮窗里「直接记下」用：把解析好的口述草稿落成一条账单。
enum VoiceBillCommitter {
    enum Failure: Error {
        case missingAmount
        case saveFailed(String)

        var message: String {
            switch self {
            case .missingAmount:
                return "没听清金额，点「改一改」手动补一下。"
            case .saveFailed(let reason):
                return "没存上：\(reason)"
            }
        }
    }

    static func commit(
        _ draft: VoiceBillDraft,
        in context: NSManagedObjectContext
    ) -> Result<BookkeepingTransaction, Failure> {
        guard let amount = draft.amount, amount > 0 else {
            return .failure(.missingAmount)
        }

        let trimmedNote = draft.note.trimmingCharacters(in: .whitespacesAndNewlines)
        let transaction = BookkeepingTransaction(
            context: context,
            amount: amount,
            categoryKey: resolvedCategoryKey(for: draft),
            subcategoryKey: nil,
            note: trimmedNote.isEmpty ? nil : trimmedNote,
            date: draft.date,
            isIncome: draft.isIncome,
            fundAccountKey: resolvedFundAccountKey(for: draft),
            notInBudget: false,
            billSource: BillSource.unknown.rawValue,
            merchantName: nil
        )

        do {
            try context.save()
        } catch {
            context.rollback()
            return .failure(.saveFailed(error.localizedDescription))
        }

        TodayWidgetSync.refresh(in: context)
        return .success(transaction)
    }

    /// 语音解析出的分类可能和收支方向不匹配（比如把「工资」说成花掉了），这里兜一下底。
    static func resolvedCategoryKey(for draft: VoiceBillDraft) -> String {
        let fallback = draft.isIncome ? "other_income" : "other"
        guard let key = draft.categoryKey,
              let category = BookkeepingCategory.find(key: key) else {
            return fallback
        }
        let pool = draft.isIncome
            ? BookkeepingCategory.incomeCategories
            : BookkeepingCategory.expenseCategories
        return pool.contains(where: { $0.key == category.key }) ? category.key : fallback
    }

    static func resolvedFundAccountKey(for draft: VoiceBillDraft) -> String? {
        guard let key = draft.fundAccountKey, FundAccount.find(key: key) != nil else { return nil }
        return key
    }
}

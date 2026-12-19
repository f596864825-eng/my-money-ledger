import Foundation

/// 一次余额校准的记录。
///
/// 为什么单独存一份而不是静默改基准：余额突然从 8326.5 变成 8500，
/// 用户过两天一定会怀疑「我的钱怎么自己变了」。
/// 留一条记录，既能解释这笔差额，也能一键撤回。
struct BalanceCalibration: Codable, Identifiable, Hashable {
    enum Target: Codable, Hashable {
        case asset(String)
        case card(UUID)
    }

    enum Field: String, Codable {
        case balance
        case owed
    }

    var id: UUID
    var date: Date
    var label: String
    var target: Target
    var field: Field
    var oldValue: Double
    var newValue: Double
    /// 改之前的基准，撤销时原样放回去
    var previousAnchorAmount: Double?
    var previousAnchorDate: Date?
    var note: String?

    var delta: Double {
        (newValue - oldValue).rounded(toPlaces: 2)
    }

    init(
        id: UUID = UUID(),
        date: Date = Date(),
        label: String,
        target: Target,
        field: Field,
        oldValue: Double,
        newValue: Double,
        previousAnchorAmount: Double? = nil,
        previousAnchorDate: Date? = nil,
        note: String? = nil
    ) {
        self.id = id
        self.date = date
        self.label = label
        self.target = target
        self.field = field
        self.oldValue = oldValue
        self.newValue = newValue
        self.previousAnchorAmount = previousAnchorAmount
        self.previousAnchorDate = previousAnchorDate
        self.note = note
    }
}

private extension Double {
    func rounded(toPlaces places: Int) -> Double {
        let divisor = pow(10.0, Double(places))
        return (self * divisor).rounded() / divisor
    }
}

/// 校准记录的本地存储。和账户数据一样，只存本机 UserDefaults。
final class BalanceCalibrationStore {
    static let shared = BalanceCalibrationStore()

    private let storageKey = "balanceCalibrations.v1"
    private let limit = 100

    private(set) var records: [BalanceCalibration] = []

    private init() {
        if let data = UserDefaults.standard.data(forKey: storageKey),
           let decoded = try? JSONDecoder().decode([BalanceCalibration].self, from: data) {
            records = decoded
        }
    }

    func add(_ record: BalanceCalibration) {
        records.insert(record, at: 0)
        if records.count > limit {
            records = Array(records.prefix(limit))
        }
        persist()
    }

    func remove(id: UUID) -> BalanceCalibration? {
        guard let index = records.firstIndex(where: { $0.id == id }) else { return nil }
        let removed = records.remove(at: index)
        persist()
        return removed
    }

    func records(for target: BalanceCalibration.Target) -> [BalanceCalibration] {
        records.filter { $0.target == target }
    }

    func latest() -> BalanceCalibration? {
        records.first
    }

    func removeAll() {
        records.removeAll()
        persist()
    }

    private func persist() {
        guard let data = try? JSONEncoder().encode(records) else { return }
        UserDefaults.standard.set(data, forKey: storageKey)
    }
}

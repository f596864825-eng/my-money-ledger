import SwiftUI
import UniformTypeIdentifiers

/// 账户余额与信用卡欠款的独立备份。与「我的-完整数据备份」互补：
/// 那个备份账单/资产等 CoreData 数据，这个备份首页新增的账户/信用卡数据。
struct MoneyBackupView: View {
    @State private var document: MoneyBackupDocument?
    @State private var isExporting = false
    @State private var showPicker = false
    @State private var pendingAccounts: MoneyAccounts?
    @State private var pendingDate: Date?
    @State private var showsRestoreConfirmation = false
    @State private var alertTitle = ""
    @State private var alertMessage: String?

    private let store = MoneyAccountStore.shared

    var body: some View {
        Form {
            Section("账户数据备份") {
                Text("包含现金、微信、支付宝、储蓄卡余额，以及所有信用卡/花呗/借呗的欠款、额度和还款日。文件保存在你选择的位置，不上传任何服务器。")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)

                Button {
                    exportBackup()
                } label: {
                    Label("导出账户数据", systemImage: "square.and.arrow.up")
                }

                Button {
                    showPicker = true
                } label: {
                    Label("从备份恢复", systemImage: "square.and.arrow.down")
                }
            }

            if let pendingAccounts, let pendingDate {
                Section("备份预览") {
                    row("导出时间", pendingDate.formatted(date: .abbreviated, time: .shortened))
                    row("手头可用现金", money(pendingAccounts.spendableCash))
                    row("信用卡/花呗/借呗欠款", money(pendingAccounts.totalDebt))
                    row("信用卡数量", "\(pendingAccounts.creditCards.count)")

                    Button("恢复此备份", role: .destructive) {
                        showsRestoreConfirmation = true
                    }
                }
            }

            Section {
                Text("换机、重装或重签前导出一次，数据就不会丢。恢复会用备份内容覆盖当前账户数据，请先导出当前数据作为回退。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle("账户数据备份")
        .navigationBarTitleDisplayMode(.inline)
        .fileExporter(
            isPresented: $isExporting,
            document: document,
            contentType: .json,
            defaultFilename: "金库-账户备份-\(Self.fileStamp())"
        ) { result in
            switch result {
            case .success:
                showAlert(title: "已导出", message: "账户数据备份文件已保存。建议存到「文件」App 或发给自己留存。")
            case .failure(let error):
                showAlert(title: "导出失败", message: error.localizedDescription)
            }
        }
        .sheet(isPresented: $showPicker) {
            // 与账单导入一致：用原生 UIDocumentPicker，iOS 15 上 fileImporter 回调经常不触发
            DocumentPicker(
                contentTypes: [.json, .data],
                onPick: { url in
                    showPicker = false
                    importBackup(from: url)
                },
                onCancel: { showPicker = false }
            )
            .ignoresSafeArea()
        }
        .confirmationDialog(
            "用此备份覆盖当前账户数据？",
            isPresented: $showsRestoreConfirmation,
            titleVisibility: .visible
        ) {
            Button("覆盖并恢复", role: .destructive) {
                restoreBackup()
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("恢复后，当前账户余额和信用卡欠款将被备份内容替换。")
        }
        .alert(alertTitle, isPresented: Binding(
            get: { alertMessage != nil },
            set: { if !$0 { alertMessage = nil } }
        )) {
            Button("好", role: .cancel) { alertMessage = nil }
        } message: {
            Text(alertMessage ?? "")
        }
    }

    private func row(_ title: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
            Spacer(minLength: 12)
            Text(value)
                .multilineTextAlignment(.trailing)
                .foregroundStyle(.secondary)
        }
    }

    private func money(_ value: Double) -> String {
        String(format: "¥%.2f", value)
    }

    private static func fileStamp() -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyyMMdd-HHmmss"
        return f.string(from: Date())
    }

    private func exportBackup() {
        guard let data = store.exportBackupData() else {
            showAlert(title: "导出失败", message: "账户数据读取失败，请重试。")
            return
        }
        document = MoneyBackupDocument(data: data)
        isExporting = true
    }

    private func importBackup(from url: URL) {
        let hasAccess = url.startAccessingSecurityScopedResource()
        defer {
            if hasAccess { url.stopAccessingSecurityScopedResource() }
        }
        do {
            let data = try Data(contentsOf: url)
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .millisecondsSince1970
            let envelope = try decoder.decode(MoneyBackupEnvelope.self, from: data)
            guard envelope.formatVersion == MoneyAccountStore.backupFormatVersion else {
                showAlert(title: "备份版本不支持", message: "这个文件不是本 App 的账户备份，或版本不兼容。")
                return
            }
            pendingAccounts = envelope.accounts
            pendingDate = envelope.exportedAt
        } catch {
            showAlert(
                title: "无法读取备份",
                message: "请确认选择的是「金库-账户备份」导出的 .json 文件。\n\n\(error.localizedDescription)"
            )
        }
    }

    private func restoreBackup() {
        guard let pendingAccounts else { return }
        // 直接用已解析的快照恢复（避免二次读文件）
        store.restoreAccounts(pendingAccounts)
        self.pendingAccounts = nil
        self.pendingDate = nil
        showAlert(title: "恢复完成", message: "账户数据已从备份恢复。")
    }

    private func showAlert(title: String, message: String) {
        alertTitle = title
        alertMessage = message
    }
}

struct MoneyBackupDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }

    let data: Data

    init(data: Data) {
        self.data = data
    }

    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else {
            throw CocoaError(.fileReadCorruptFile)
        }
        self.data = data
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

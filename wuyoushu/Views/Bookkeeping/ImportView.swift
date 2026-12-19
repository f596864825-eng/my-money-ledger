import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct ImportView: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var viewModel = ImportViewModel()

    var body: some View {
        VStack(spacing: 0) {
            switch viewModel.step {
            case .selectFile:
                fileSelectSection
            case .preview:
                previewSection
            case .matching:
                matchingSection
            case .confirm:
                confirmSection
            case .importing:
                importingSection
            case .result:
                resultSection
            }
        }
        .navigationTitle(viewModel.step.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                if viewModel.step == .preview || viewModel.step == .matching {
                    Button("下一步") {
                        viewModel.nextStep()
                    }
                    .font(.body.weight(.semibold))
                    .disabled(!viewModel.canProceed)
                }
            }
        }
            .sheet(item: $viewModel.activeSheet) { route in
                switch route {
                case .file:
                    DocumentPicker(
                        contentTypes: [.commaSeparatedText, .plainText, .text, .data],
                        onPick: { url in
                            viewModel.activeSheet = nil
                            viewModel.handleFileSelected(url)
                        },
                        onCancel: { viewModel.activeSheet = nil }
                    )
                    .ignoresSafeArea()
                case .paste:
                    pasteSheet
                case .photo:
                    PhotoPicker(
                        onPick: { image in
                            viewModel.activeSheet = nil
                            viewModel.handlePickedImage(image)
                        },
                        onCancel: { viewModel.activeSheet = nil }
                    )
                    .ignoresSafeArea()
                }
            }
            .overlay {
                if viewModel.isRecognizing {
                    ZStack {
                        Color.black.opacity(0.28).ignoresSafeArea()
                        VStack(spacing: 12) {
                            ProgressView()
                                .progressViewStyle(CircularProgressViewStyle(tint: .white))
                            Text("正在识别截图…")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(.white)
                        }
                        .padding(.horizontal, 26)
                        .padding(.vertical, 20)
                        .background(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .fill(Color.black.opacity(0.75))
                        )
                    }
                }
            }
            .alert("错误", isPresented: .init(
                get: { viewModel.errorMessage != nil },
                set: { if !$0 { viewModel.errorMessage = nil } }
            )) {
                Button("确定") { viewModel.errorMessage = nil }
            } message: {
                Text(viewModel.errorMessage ?? "")
            }
    }

    // MARK: - File Select

    private var fileSelectSection: some View {
        ScrollView {
            VStack(spacing: 16) {
                Image(systemName: "square.and.arrow.down")
                    .font(.system(size: 44))
                    .foregroundStyle(Color.brandPrimary500)
                    .padding(.top, 24)

                VStack(spacing: 6) {
                    Text("导入账单")
                        .font(.system(size: 20, weight: .bold, design: .rounded))
                        .foregroundStyle(Color.textPrimary)
                    Text("支持 CSV / 文本；Excel 请先另存为 CSV")
                        .font(.system(size: 12))
                        .foregroundStyle(Color.textSecondary)
                }

                VStack(spacing: 10) {
                    importActionButton(title: "从截图识别（最简单）", icon: "photo.on.rectangle.angled", isPrimary: true) {
                        viewModel.activeSheet = .photo
                    }
                    importActionButton(title: "从剪贴板导入", icon: "doc.on.clipboard", isPrimary: false) {
                        viewModel.importFromClipboard()
                    }
                    importActionButton(title: "粘贴文本导入", icon: "text.cursor", isPrimary: false) {
                        viewModel.pasteText = ""
                        viewModel.activeSheet = .paste
                    }
                    importActionButton(title: "从文件选择（CSV）", icon: "folder.fill", isPrimary: false) {
                        viewModel.activeSheet = .file
                    }
                }
                .padding(.horizontal, 22)

                fileLocationHelp
            }
            .padding(.bottom, 28)
        }
    }

    private func importActionButton(
        title: String,
        icon: String,
        isPrimary: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            Haptics.selection()
            action()
        } label: {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 14, weight: .semibold))
                Text(title)
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
            }
            .foregroundStyle(isPrimary ? Color.white : Color.textPrimary)
            .frame(maxWidth: .infinity)
            .frame(height: 48)
            .background(
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .fill(isPrimary ? Color.brandPrimary500 : Color.appCardBackground)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .stroke(isPrimary ? Color.clear : Color.borderSoft, lineWidth: 0.8)
            )
        }
        .buttonStyle(PressableButtonStyle(scale: 0.97))
    }

    private var fileLocationHelp: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                Image(systemName: "questionmark.circle")
                    .font(.system(size: 12, weight: .semibold))
                Text("导入前先看清楚")
                    .font(.system(size: 12, weight: .semibold))
            }
            .foregroundStyle(Color.brandPrimary600)

            Text("① 最简单：打开微信/支付宝的账单列表，截图（能看清日期、商户、金额），回来点「从截图识别」选那张图。\n② 文字也行：在账单页长按全选复制，回来点「从剪贴板导入」。\n③ 有 CSV 文件时：先存进系统「文件」App，再点「从文件选择」。\n④ 微信「账单」里导出的 zip 要先解压出 csv，App 不能直接读压缩包。")
                .font(.system(size: 12))
                .foregroundStyle(Color.textSecondary)
                .lineSpacing(4)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(13)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color.appCardBackground)
        )
        .padding(.horizontal, 22)
    }

    // MARK: - 粘贴文本

    private var pasteSheet: some View {
        NavigationView {
            VStack(spacing: 10) {
                TextField("给这笔记账起个名字（可留空）", text: $viewModel.pasteTitle)
                    .font(.system(size: 14))
                    .padding(.horizontal, 12)
                    .frame(height: 42)
                    .background(Color.appCardBackground)
                    .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))

                ZStack(alignment: .topLeading) {
                    if viewModel.pasteText.isEmpty {
                        Text("把账单内容粘贴到这里…\n\n支持 CSV（逗号/制表符分隔），第一行可以是表头。")
                            .font(.system(size: 13))
                            .foregroundStyle(Color.textTertiary)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 14)
                    }
                    TextEditor(text: $viewModel.pasteText)
                        .font(.system(size: 13))
                        .padding(8)
                        .opacity(viewModel.pasteText.isEmpty ? 0.001 : 1)
                }
                .background(Color.appCardBackground)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .frame(maxHeight: .infinity)

                Button {
                    viewModel.activeSheet = nil
                    viewModel.importText(viewModel.pasteText)
                } label: {
                    Text("解析并预览")
                        .font(.system(size: 15, weight: .semibold, design: .rounded))
                        .foregroundStyle(Color.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 48)
                        .background(
                            RoundedRectangle(cornerRadius: 13, style: .continuous)
                                .fill(Color.brandPrimary500)
                        )
                }
                .buttonStyle(PressableButtonStyle(scale: 0.97))
                .disabled(viewModel.pasteText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .opacity(viewModel.pasteText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 0.5 : 1)
            }
            .padding(14)
            .background(Color.appPageBackground.ignoresSafeArea())
            .navigationTitle("粘贴文本导入")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("取消") { viewModel.activeSheet = nil }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("粘贴") {
                        if let s = UIPasteboard.general.string, !s.isEmpty {
                            viewModel.pasteText = s
                        }
                    }
                    .foregroundStyle(Color.brandPrimary600)
                }
            }
        }
    }

    // MARK: - Preview

    private var previewSection: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                // File info
                HStack(spacing: 8) {
                    Image(systemName: "doc.text")
                        .foregroundStyle(Color.textSecondary)
                    Text(viewModel.fileModel?.fileName ?? "")
                        .font(.system(size: 13))
                        .foregroundStyle(Color.textPrimary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer(minLength: 8)
                    Text("\(viewModel.fileModel?.rowCount ?? 0) 条")
                        .font(.system(size: 12))
                        .foregroundStyle(Color.textSecondary)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color.appCardBackground)
                )

                if !viewModel.parseSummary.isEmpty {
                    Text("识别结果：\(viewModel.parseSummary)")
                        .font(.system(size: 11))
                        .foregroundStyle(Color.textTertiary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                // Column mapping
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 5) {
                        Text("请指定每列对应的字段")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Color.textPrimary)
                        Spacer()
                        Text("* 为必填")
                            .font(.system(size: 11))
                            .foregroundStyle(Color.textTertiary)
                    }

                    columnMappingRow(title: "日期 *", selection: $viewModel.dateColumnIndex)
                    columnMappingRow(title: "金额 *", selection: $viewModel.amountColumnIndex)
                    columnMappingRow(title: "类别 *", selection: $viewModel.categoryColumnIndex)
                    columnMappingRow(title: "收支类型", selection: $viewModel.typeColumnIndex)
                    columnMappingRow(title: "子类别", selection: $viewModel.subcategoryColumnIndex)
                    columnMappingRow(title: "备注", selection: $viewModel.noteColumnIndex)
                    columnMappingRow(title: "账户", selection: $viewModel.fundAccountColumnIndex)
                    columnMappingRow(title: "商户", selection: $viewModel.merchantColumnIndex)

                    if viewModel.typeColumnIndex == nil {
                        Text("没有选择「收支类型」时，所有记录会按支出导入。微信/支付宝账单请选择「收/支」列。")
                            .font(.system(size: 11))
                            .foregroundStyle(Color.semanticWarning)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(Color.appCardBackground)
                )

                // Preview table
                VStack(alignment: .leading, spacing: 8) {
                    Text("预览（前 5 行）")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Color.textSecondary)

                    VStack(spacing: 0) {
                        ForEach(Array(viewModel.previewRows.enumerated()), id: \.offset) { index, row in
                            HStack(spacing: 8) {
                                Text("\(index + 1)")
                                    .font(.system(size: 10))
                                    .foregroundStyle(Color.textTertiary)
                                    .frame(width: 16, alignment: .leading)
                                Text(previewLine(for: row))
                                    .font(.system(size: 12))
                                    .foregroundStyle(Color.textPrimary)
                                    .lineLimit(1)
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 9)

                            if index != viewModel.previewRows.count - 1 {
                                Divider().background(Color.borderSoft)
                            }
                        }
                    }
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(Color.appCardBackground)
                    )
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
    }

    /// 只挑出已映射的列做预览，避免一行塞十几列看不清
    private func previewLine(for row: [String]) -> String {
        var parts: [String] = []
        if let i = viewModel.dateColumnIndex, i < row.count { parts.append(row[i]) }
        if let i = viewModel.amountColumnIndex, i < row.count { parts.append(row[i]) }
        if let i = viewModel.categoryColumnIndex, i < row.count { parts.append(row[i]) }
        if let i = viewModel.merchantColumnIndex, i < row.count, !row[i].isEmpty {
            parts.append(row[i])
        }
        if let i = viewModel.fundAccountColumnIndex, i < row.count, !row[i].isEmpty {
            parts.append(row[i])
        }
        if parts.isEmpty { return row.joined(separator: " · ") }
        return parts.joined(separator: " · ")
    }

    private func columnMappingRow(title: String, selection: Binding<Int?>) -> some View {
        let columnCount = max(viewModel.tableHeader.count, viewModel.firstRow.count)
        return HStack(spacing: 8) {
            Text(title)
                .font(.system(size: 13))
                .foregroundStyle(Color.textPrimary)
                .frame(width: 74, alignment: .leading)

            Picker("", selection: selection) {
                Text("未选择").tag(nil as Int?)
                ForEach(Array(0..<columnCount), id: \.self) { index in
                    Text(columnLabel(index: index)).tag(index as Int?)
                }
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func columnLabel(index: Int) -> String {
        let header = index < viewModel.tableHeader.count
            ? viewModel.tableHeader[index].trimmingCharacters(in: .whitespacesAndNewlines)
            : ""
        let rawSample = index < viewModel.firstRow.count ? viewModel.firstRow[index] : ""
        let value = rawSample.trimmingCharacters(in: .whitespacesAndNewlines)
        let samplePart = value.isEmpty ? "空" : String(value.prefix(12))
        if header.isEmpty { return samplePart }
        return "\(String(header.prefix(10))) · \(samplePart)"
    }

    // MARK: - Matching

    private var matchingSection: some View {
        VStack(spacing: 0) {
            // Summary
            HStack {
                Label("\(viewModel.matchedCount) 已匹配", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                    .font(.subheadline)
                Spacer()
                Label("\(viewModel.unmatchedCount) 待处理", systemImage: "exclamationmark.circle")
                    .foregroundStyle(.orange)
                    .font(.subheadline)
            }
            .padding()
            .background(Color.appPageBackground)

            if !viewModel.unmatchedCategories.isEmpty {
                List {
                    Section(header: Text("以下类别将自动创建（也可手动指定）")) {
                        ForEach(viewModel.unmatchedCategories) { unmatched in
                            unmatchedCategoryRow(unmatched)
                        }
                    }
                }
                .listStyle(.insetGrouped)
            }

            if !viewModel.autoMatchedResults.isEmpty {
                List {
                    Section(header: Text("自动匹配结果")) {
                        ForEach(viewModel.autoMatchedResults.prefix(10), id: \.originalName) { result in
                            HStack {
                                Text(result.originalName)
                                    .font(.subheadline)
                                Spacer()
                                if let cat = result.matchedCategory {
                                    CategoryLabel.text(key: cat.key, emoji: cat.emoji, name: cat.localizedName)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                } else {
                                    Text("未匹配")
                                        .font(.caption)
                                        .foregroundStyle(.red)
                                }
                            }
                        }
                    }
                }
                .listStyle(.insetGrouped)
            }
        }
    }

    private func unmatchedCategoryRow(_ unmatched: UnmatchedCategoryDisplay) -> some View {
        HStack {
            VStack(alignment: .leading) {
                Text(unmatched.originalName)
                    .font(.subheadline)
                Text("\(unmatched.occurrenceCount) 次")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Menu {
                ForEach(CategoryTree.categories(isIncome: false) + CategoryTree.categories(isIncome: true)) { cat in
                    Button(action: {
                        viewModel.setMapping(for: unmatched.originalName, categoryKey: cat.key)
                    }) {
                        CategoryLabel.text(key: cat.key, emoji: cat.emoji, name: cat.localizedName)
                    }
                }
            } label: {
                HStack {
                    if let key = unmatched.matchedKey {
                        if let cat = BookkeepingCategory.find(key: key) {
                            Text("\(cat.emoji) \(cat.localizedName)")
                                .font(.caption)
                                .foregroundStyle(.green)
                        }
                    } else {
                        Text("选择类别")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Image(systemName: "chevron.down")
                        .font(.caption2)
                }
            }
        }
    }

    // MARK: - Confirm

    private var confirmSection: some View {
        VStack(spacing: 20) {
            Spacer()

            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 64))
                .foregroundStyle(Color.warmTeal)

            VStack(spacing: 8) {
                Text("确认导入")
                    .font(.title2.bold())

                Text("共 \(viewModel.importableCount) 条有效记录，预计新增 \(viewModel.expectedNewCount) 条")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Text("已导入指纹匹配 \(viewModel.duplicatePreview.confirmedCount) 条，确认重复会自动跳过")
                    .font(.caption)
                    .foregroundStyle(viewModel.duplicatePreview.confirmedCount > 0 ? .orange : .secondary)
                Text("疑似重复 \(viewModel.duplicatePreview.suspectedCount) 条：旧账单字段相似或当前文件内重复")
                    .font(.caption)
                    .foregroundStyle(viewModel.duplicatePreview.suspectedCount > 0 ? .orange : .secondary)
                Toggle(
                    viewModel.skipSuspectedDuplicates ? "跳过疑似重复" : "仍然导入疑似重复",
                    isOn: $viewModel.skipSuspectedDuplicates
                )
                .font(.subheadline)
                .disabled(viewModel.duplicatePreview.suspectedCount == 0)
                Text(viewModel.skipSuspectedDuplicates
                     ? "已选择跳过疑似重复项。"
                     : "已选择导入疑似重复项；同一分钟的相同交易也会保留。")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                if viewModel.invalidDateCount > 0 {
                    Text("另有 \(viewModel.invalidDateCount) 条日期无法识别，确认后会跳过。")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }

            VStack(spacing: 8) {
                HStack {
                    Text("类别已匹配")
                    Spacer()
                    Text("\(viewModel.matchedCount) 条")
                        .foregroundStyle(.green)
                }
                HStack {
                    Text("类别未匹配")
                    Spacer()
                    Text("\(viewModel.unmatchedCount) 条")
                        .foregroundStyle(viewModel.unmatchedCount > 0 ? .orange : .secondary)
                }
            }
            .font(.subheadline)
            .padding()
            .background(Color(.systemGray6))
            .cornerRadius(12)
            .padding(.horizontal, 32)

            Button(action: {
                Task {
                    await viewModel.executeImport()
                }
            }) {
                Text("确认导入")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                    .background(Color.warmTeal)
                    .foregroundStyle(.white)
                    .cornerRadius(12)
            }
            .padding(.horizontal, 32)

            Spacer()
        }
    }

    // MARK: - Importing

    private var importingSection: some View {
        VStack(spacing: 20) {
            Spacer()

            ProgressView()
                .scaleEffect(1.5)

            Text("正在导入...")
                .font(.headline)

            Text("请勿关闭应用")
                .font(.caption)
                .foregroundStyle(.secondary)

            Spacer()
        }
    }

    // MARK: - Result

    private var resultSection: some View {
        VStack(spacing: 20) {
            Spacer()

            if viewModel.importSuccess {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 64))
                    .foregroundStyle(.green)

                VStack(spacing: 8) {
                    Text("导入完成")
                        .font(.title2.bold())

                    Text("成功导入 \(viewModel.importedCount) 条")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)

                    if viewModel.confirmedDuplicateCount > 0 {
                        Text("指纹确认重复，已跳过 \(viewModel.confirmedDuplicateCount) 条")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }

                    if viewModel.suspectedDuplicateSkippedCount > 0 {
                        Text("按所选策略跳过疑似重复 \(viewModel.suspectedDuplicateSkippedCount) 条")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }

                    if viewModel.invalidDateCount > 0 {
                        Text("跳过日期无效记录 \(viewModel.invalidDateCount) 条")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }

                    if viewModel.failedCount > 0 {
                        Text("失败 \(viewModel.failedCount) 条（类别无法匹配）")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }

                    if viewModel.autoCreatedCategoryCount > 0 {
                        Text("已自动创建 \(viewModel.autoCreatedCategoryCount) 个新分类")
                            .font(.caption)
                            .foregroundStyle(.blue)
                    }
                }
            } else {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 64))
                    .foregroundStyle(.red)

                VStack(spacing: 8) {
                    Text("导入失败")
                        .font(.title2.bold())

                    Text(viewModel.errorMessage ?? "未知错误")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)

                    if viewModel.invalidDateCount > 0 {
                        Text("另有 \(viewModel.invalidDateCount) 条记录因日期无法识别而跳过。")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                }
            }

            Button(action: { dismiss() }) {
                Text("完成")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                    .background(Color.warmTeal)
                    .foregroundStyle(.white)
                    .cornerRadius(12)
            }
            .padding(.horizontal, 32)

            Spacer()
        }
    }
}

// MARK: - ViewModel

@MainActor
final class ImportViewModel: ObservableObject {
    enum Step: String {
        case selectFile = "导入账单"
        case preview = "预览数据"
        case matching = "类目匹配"
        case confirm = "确认导入"
        case importing = "导入中"
        case result = "导入结果"

        var title: String { rawValue }
    }

    @Published var step: Step = .selectFile
    enum SheetRoute: String, Identifiable {
        case file
        case paste
        case photo
        var id: String { rawValue }
    }

    @Published var activeSheet: SheetRoute?
    @Published var isRecognizing = false
    /// 一句话识别说明，例如「逗号分隔 · 共 42 行」
    @Published var parseSummary = ""
    @Published var pasteText = ""
    @Published var pasteTitle = ""
    @Published var errorMessage: String?

    @Published var fileModel: ImportFileModel?
    @Published var tableHeader: [String] = []
    @Published var allRows: [[String]] = []
    /// 第一条数据行，用于在列映射里展示示例
    @Published var firstRow: [String] = []
    @Published var previewRows: [[String]] = []

    // Column mapping
    @Published var dateColumnIndex: Int?
    @Published var amountColumnIndex: Int?
    @Published var typeColumnIndex: Int?          // 收支类型列（支出/收入）
    @Published var categoryColumnIndex: Int?
    @Published var subcategoryColumnIndex: Int?
    @Published var noteColumnIndex: Int?
    @Published var fundAccountColumnIndex: Int?
    @Published var merchantColumnIndex: Int?

    // Matching
    @Published var autoMatchedResults: [CategoryMatchResult] = []
    @Published var unmatchedCategories: [UnmatchedCategoryDisplay] = []
    @Published var userMappings: [String: String] = [:]  // originalName -> categoryKey

    // Result
    @Published var importSuccess = false
    @Published var importedCount = 0
    @Published var duplicateCount = 0
    @Published var confirmedDuplicateCount = 0
    @Published var suspectedDuplicateSkippedCount = 0
    @Published var failedCount = 0
    @Published var invalidDateCount = 0
    @Published var duplicatePreview = ImportDuplicatePreview()
    @Published var skipSuspectedDuplicates = true
    @Published var autoCreatedCategoryCount = 0  // 自动创建的新分类数量

    private let importService = ImportExportService.shared
    private var importRecords: [ImportBillRecord] = []
    private var isExecutingImport = false

    var canProceed: Bool {
        switch step {
        case .preview:
            return dateColumnIndex != nil && amountColumnIndex != nil && categoryColumnIndex != nil
        case .matching:
            return true  // 未匹配的分类会在导入时自动创建，无需手动选择
        default:
            return true
        }
    }

    var matchedCount: Int {
        importRecords.filter { $0.matchedCategoryKey != nil }.count
    }

    var unmatchedCount: Int {
        importRecords.filter { $0.matchedCategoryKey == nil }.count
    }

    var importableCount: Int {
        importRecords.filter {
            $0.matchedCategoryKey != nil || !$0.categoryName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }.count
    }

    var expectedNewCount: Int {
        let skippedSuspected = skipSuspectedDuplicates ? duplicatePreview.suspectedCount : 0
        return max(0, importableCount - duplicatePreview.confirmedCount - skippedSuspected)
    }

    func handleFileSelected(_ url: URL) {
        Task { await loadFile(url) }
    }

    private func loadFile(_ url: URL) async {
        resetColumnMapping()

        var accessed = false
        if url.startAccessingSecurityScopedResource() { accessed = true }
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }

        let ext = url.pathExtension.lowercased()
        if ext == "zip" {
            errorMessage = "这是压缩包。微信/支付宝导出的账单是 zip，需要先解压出里面的 CSV 再导入。"
            return
        }
        if !["csv", "txt", "tsv", ""].contains(ext) {
            errorMessage = "这个格式（.\(ext)）暂时读不了。请把账单存成 CSV / TXT 再试，或直接复制文字用「从剪贴板导入」。"
            return
        }

        guard let data = try? Data(contentsOf: url), !data.isEmpty else {
            errorMessage = "这个文件读不到内容（大小是 0）。如果刚下载完，等两秒再试；也可以改用「从剪贴板导入」。"
            return
        }
        guard let text = BillTextParser.decode(data),
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            errorMessage = "文件里没有文字内容（可能是 Excel 表格或图片）。请导出为 CSV，或复制文字后用「从剪贴板导入」。"
            return
        }

        apply(text: text, fileName: url.lastPathComponent, fileSize: Int64(data.count), url: url)
    }

    /// 粘贴 / 剪贴板 / 文件三条通道共用同一套解析逻辑
    func apply(text: String, fileName: String, fileSize: Int64? = nil, url: URL? = nil) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            errorMessage = "内容是空的，请先复制账单文字。"
            return
        }

        resetColumnMapping()

        guard let table = BillTextParser.parse(trimmed), !table.rows.isEmpty else {
            errorMessage = diagnostics(for: trimmed, reason: "没找到任何带日期和金额的数据行")
            return
        }

        var header = table.header
        var rows = table.rows
        var summary = table.summary

        // 先按表格列做映射；认不出「日期/金额」时退回逐行自由文本解析
        autoDetectColumns(columns: header, firstRow: rows.first ?? [])
        if dateColumnIndex == nil || amountColumnIndex == nil || categoryColumnIndex == nil {
            if let freeform = BillTextParser.parseFreeform(BillTextParser.normalize(trimmed).components(separatedBy: "\n")),
               !freeform.rows.isEmpty {
                header = freeform.header
                rows = freeform.rows
                summary = freeform.summary
                resetColumnMapping()
                autoDetectColumns(columns: header, firstRow: rows.first ?? [])
            }
        }

        guard dateColumnIndex != nil, amountColumnIndex != nil, categoryColumnIndex != nil else {
            errorMessage = diagnostics(for: trimmed, reason: "认不出「日期」「金额」分别在哪一列")
            return
        }

        parseSummary = summary
        tableHeader = header
        allRows = rows
        firstRow = rows.first ?? header
        previewRows = Array(rows.prefix(5))
        fileModel = ImportFileModel(
            url: url ?? URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(fileName),
            fileName: fileName,
            fileSize: fileSize ?? Int64(trimmed.utf8.count),
            rowCount: rows.count,
            columns: header,
            detectedFormat: .csv
        )
        step = .preview
    }

    private func diagnostics(for text: String, reason: String) -> String {
        let lines = text
            .components(separatedBy: .newlines)
            .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        let head = lines.prefix(2).map { String($0.prefix(40)) }.joined(separator: "\n")
        return """
        读到 \(text.count) 个字符、\(lines.count) 行，但\(reason)。

        开头是这样：
        \(head.isEmpty ? "（空）" : head)

        如果这不是账单内容，请回到微信/支付宝的账单页，全选复制后再试。
        """
    }

    func importText(_ text: String) {
        let title = pasteTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        apply(text: text, fileName: title.isEmpty ? "粘贴导入" : title)
    }

    /// 识别相册里的账单截图
    func handlePickedImage(_ image: UIImage) {
        isRecognizing = true
        Task {
            let text = await BillOCRService.recognizeText(in: image)
            isRecognizing = false

            let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleaned.isEmpty else {
                errorMessage = "这张图里没识别出文字。截图时请把「日期、商户、金额」一起截进去，尽量别糊、别裁边。"
                return
            }
            apply(text: cleaned, fileName: "截图识别")
        }
    }

    /// 从系统剪贴板读取文本并解析。
    func importFromClipboard() {
        guard let text = UIPasteboard.general.string,
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            errorMessage = "剪贴板里没有文字。请先在账单页面全选复制；如果系统弹窗问「是否允许粘贴」，请选「允许粘贴」。"
            return
        }
        apply(text: text, fileName: "剪贴板导入")
    }

    /// 在前若干行里找出最像表头的一行。
    /// 判定：非空单元格 ≥ 3，且命中账单常见列名 ≥ 2 个。
    static func locateHeader(columns: [String], rows: [[String]]) -> (header: [String], rows: [[String]]) {
        let all = [columns] + rows
        guard all.count > 1 else { return (columns, rows) }

        let keywords = ["交易时间", "时间", "日期", "金额", "收/支", "收支", "分类", "类别",
                        "交易对方", "商品", "备注", "账户", "商户", "支付方式", "交易单号", "名称"]

        var bestIndex = 0
        var bestScore = 0
        let scanLimit = min(all.count, 40)

        for i in 0..<scanLimit {
            let row = all[i]
            let nonEmpty = row.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            // 说明行（"起始时间：xxx 终止时间：xxx"）通常只有 1 个非空单元格
            guard nonEmpty.count >= 3 else { continue }

            var score = 0
            for cell in row {
                let c = cell
                    .replacingOccurrences(of: "\u{FEFF}", with: "")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                // 表头单元格都很短，用长度过滤掉数据行
                guard !c.isEmpty, c.count <= 12 else { continue }
                if keywords.contains(where: { c.contains($0) }) { score += 1 }
            }
            if score > bestScore {
                bestScore = score
                bestIndex = i
            }
        }

        // 完全找不到表头：说明整份内容都是数据行，用占位列名，避免把第一行数据当表头吃掉
        guard bestScore >= 2 else {
            let width = max(columns.count, rows.first?.count ?? 0)
            let placeholder = (0..<max(width, 1)).map { "第 \($0 + 1) 列" }
            return (placeholder, [columns] + rows)
        }
        let header = all[bestIndex]
        let dataRows = bestIndex + 1 < all.count ? Array(all[(bestIndex + 1)...]) : []
        return (header, dataRows)
    }

    func nextStep() {
        switch step {
        case .preview:
            if prepareMatching() {
                step = .matching
            }
        case .matching:
            step = .confirm
        default:
            break
        }
    }

    func executeImport() async {
        guard !isExecutingImport else { return }
        // 防御：列映射缺失时不要强制解包崩溃
        guard let dateIdx = dateColumnIndex,
              let amountIdx = amountColumnIndex,
              let categoryIdx = categoryColumnIndex else {
            errorMessage = "请先选择日期、金额、类别这三列。"
            step = .preview
            return
        }
        isExecutingImport = true
        defer { isExecutingImport = false }
        step = .importing
        let originalCategoryIDs = Set(CustomCategoryStore.shared.categories.map(\.id))
        var newlyCreatedCategories: [CustomCategory] = []

        do {
            let mapping = ColumnMapping(
                dateColumn: dateIdx,
                amountColumn: amountIdx,
                typeColumn: typeColumnIndex,
                categoryColumn: categoryIdx,
                subcategoryColumn: subcategoryColumnIndex,
                noteColumn: noteColumnIndex,
                fundAccountColumn: fundAccountColumnIndex,
                merchantColumn: merchantColumnIndex
            )

            var records = importService.convertToBillRecords(rows: allRows, columnMapping: mapping)
            invalidDateCount = importService.invalidDateRowCount
            if records.isEmpty {
                let amountHeader: String = {
                    guard let idx = amountColumnIndex, idx >= 0, idx < tableHeader.count else { return "未知列" }
                    return tableHeader[idx]
                }()
                errorMessage = "未检测到可导入记录。当前金额列为「\(amountHeader)」，请确认选择的是实际“金额”而非“已退款金额”等辅助列。"
                importSuccess = false
                step = .result
                return
            }

            // Apply mappings
            for i in records.indices {
                if let mapping = userMappings[records[i].categoryName] {
                    records[i].matchedCategoryKey = mapping
                }
            }

            // Auto-match remaining
            let results = importService.autoMatchCategories(records: records)

            // Collect unmatched category names (separate by income/expense)
            var unmatchedExpenseNames: [String] = []
            var unmatchedIncomeNames: [String] = []
            for (i, result) in results.enumerated() {
                if records[i].matchedCategoryKey == nil {
                    if let key = result.matchedCategory?.key {
                        records[i].matchedCategoryKey = key
                        records[i].matchedSubcategoryKey = result.matchedSubcategory?.key
                    } else {
                        // 收集未匹配的分类名，按收支类型分组
                        if !records[i].categoryName.isEmpty {
                            if records[i].isIncome {
                                unmatchedIncomeNames.append(records[i].categoryName)
                            } else {
                                unmatchedExpenseNames.append(records[i].categoryName)
                            }
                        }
                    }
                }
            }

            // 自动为未匹配的分类创建自定义分类
            var createdMappings: [String: String] = [:]
            if !unmatchedExpenseNames.isEmpty {
                let uniqueNames = Array(Set(unmatchedExpenseNames))
                let mappings = importService.autoCreateCategoriesForUnmatched(
                    unmatchedNames: uniqueNames,
                    isIncome: false
                )
                createdMappings.merge(mappings) { _, new in new }
            }
            if !unmatchedIncomeNames.isEmpty {
                let uniqueNames = Array(Set(unmatchedIncomeNames))
                let mappings = importService.autoCreateCategoriesForUnmatched(
                    unmatchedNames: uniqueNames,
                    isIncome: true
                )
                createdMappings.merge(mappings) { _, new in new }
            }

            // 跟踪自动创建的分类数量
            autoCreatedCategoryCount = createdMappings.count
            newlyCreatedCategories = CustomCategoryStore.shared.categories.filter { !originalCategoryIDs.contains($0.id) }

            // 将新创建的分类映射到记录
            for (i, record) in records.enumerated() {
                if record.matchedCategoryKey == nil,
                   let newKey = createdMappings[record.categoryName] {
                    records[i].matchedCategoryKey = newKey
                }
            }

            // 导入前抓一份账户余额。导入结束后按这份还原，
            // 否则几百条历史账单会把各卡余额一次性扣成巨额负数。
            let balanceSnapshot = MoneyAccountStore.shared.accounts

            let batch = try await importService.executeImport(
                records: records,
                invalidDateCount: invalidDateCount,
                skipSuspectedDuplicates: skipSuspectedDuplicates
            )

            MoneyAccountStore.shared.freezeBalances(from: balanceSnapshot)

            importedCount = batch.importedCount
            duplicateCount = batch.duplicateCount
            confirmedDuplicateCount = batch.confirmedDuplicateCount
            suspectedDuplicateSkippedCount = batch.suspectedDuplicateSkippedCount
            failedCount = batch.failedCount
            importSuccess = true
            step = .result
        } catch {
            for category in newlyCreatedCategories {
                CustomCategoryStore.shared.delete(category)
            }
            errorMessage = error.localizedDescription
            importSuccess = false
            step = .result
        }
    }

    private func resetColumnMapping() {
        dateColumnIndex = nil
        amountColumnIndex = nil
        typeColumnIndex = nil
        categoryColumnIndex = nil
        subcategoryColumnIndex = nil
        noteColumnIndex = nil
        fundAccountColumnIndex = nil
        merchantColumnIndex = nil
        userMappings = [:]
        importRecords = []
        autoMatchedResults = []
        unmatchedCategories = []
    }

    private func autoDetectColumns(columns: [String], firstRow: [String]) {
        for (index, header) in columns.enumerated() {
            let lower = normalizedHeader(header)

            if typeColumnIndex == nil && (
                lower == "收/支" ||
                lower == "收/付" ||
                lower == "收支" ||
                lower == "类型" ||
                lower == "type" ||
                lower.contains("收支") ||
                lower.contains("资金流向") ||
                lower.contains("借贷标志") ||
                lower.contains("借贷类型")
            ) {
                typeColumnIndex = index
            } else if dateColumnIndex == nil && (lower.contains("日期") || lower.contains("date") || lower.contains("时间")) {
                dateColumnIndex = index
            } else if amountColumnIndex == nil && (
                lower == "金额" ||
                lower == "amount" ||
                ((lower.contains("金额") || lower.contains("amount") || lower.contains("钱") || lower.contains("数目")) &&
                    !lower.contains("退款") &&
                    !lower.contains("已退"))
            ) {
                amountColumnIndex = index
            } else if categoryColumnIndex == nil && (
                lower == "分类" ||
                lower == "类别" ||
                lower == "交易分类" ||
                (lower.contains("category") && !lower.contains("sub"))
            ) {
                categoryColumnIndex = index
            } else if subcategoryColumnIndex == nil && (lower.contains("子类别") || lower.contains("子分类") || lower.contains("sub")) {
                subcategoryColumnIndex = index
            } else if noteColumnIndex == nil && (lower.contains("备注") || lower.contains("note") || lower.contains("描述") || lower.contains("商品") || lower.contains("说明")) {
                noteColumnIndex = index
            } else if fundAccountColumnIndex == nil && (lower.contains("账户") || lower.contains("account") || lower.contains("钱包") || lower.contains("支付方式") || lower.contains("付款方式")) {
                fundAccountColumnIndex = index
            } else if merchantColumnIndex == nil && (lower.contains("商户") || lower.contains("merchant") || lower.contains("商家") || lower.contains("交易对方") || lower.contains("对方")) {
                merchantColumnIndex = index
            }
        }

        // 没有独立分类列时，用商户/说明作为类别名的来源，至少让每条记录有名字
        if categoryColumnIndex == nil {
            if let merchant = merchantColumnIndex {
                categoryColumnIndex = merchant
            } else if let note = noteColumnIndex {
                categoryColumnIndex = note
            }
        }
    }

    private func normalizedHeader(_ value: String) -> String {
        value
            .replacingOccurrences(of: "\u{FEFF}", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
    }

    @discardableResult
    private func prepareMatching() -> Bool {
        guard let dateIdx = dateColumnIndex,
              let amountIdx = amountColumnIndex,
              let categoryIdx = categoryColumnIndex else {
            errorMessage = "请先选择日期、金额、类别这三列。"
            return false
        }
        let mapping = ColumnMapping(
            dateColumn: dateIdx,
            amountColumn: amountIdx,
            typeColumn: typeColumnIndex,
            categoryColumn: categoryIdx,
            subcategoryColumn: subcategoryColumnIndex,
            noteColumn: noteColumnIndex,
            fundAccountColumn: fundAccountColumnIndex,
            merchantColumn: merchantColumnIndex
        )

        importRecords = importService.convertToBillRecords(rows: allRows, columnMapping: mapping)
        invalidDateCount = importService.invalidDateRowCount
        autoMatchedResults = importService.autoMatchCategories(records: importRecords)

        // 将自动匹配结果写回 importRecords，避免已匹配的项出现在待处理列表
        for (i, result) in autoMatchedResults.enumerated() {
            if let key = result.matchedCategory?.key {
                importRecords[i].matchedCategoryKey = key
                importRecords[i].matchedSubcategoryKey = result.matchedSubcategory?.key
            }
        }

        // Build unmatched list（仅包含真正未匹配的）
        let unmatched = importService.collectUnmatchedCategories(records: importRecords)
        unmatchedCategories = unmatched.map { um in
            UnmatchedCategoryDisplay(
                originalName: um.originalName,
                occurrenceCount: um.occurrenceCount,
                matchedKey: nil
            )
        }
        refreshDuplicatePreview()
        return true
    }

    func setMapping(for originalName: String, categoryKey: String) {
        if let index = unmatchedCategories.firstIndex(where: { $0.originalName == originalName }) {
            unmatchedCategories[index].matchedKey = categoryKey
            userMappings[originalName] = categoryKey
            for recordIndex in importRecords.indices where importRecords[recordIndex].categoryName == originalName {
                importRecords[recordIndex].matchedCategoryKey = categoryKey
            }
            refreshDuplicatePreview()
        }
    }

    private func refreshDuplicatePreview() {
        var previewRecords = importRecords
        for index in previewRecords.indices {
            if let mapping = userMappings[previewRecords[index].categoryName] {
                previewRecords[index].matchedCategoryKey = mapping
            }
        }
        do {
            duplicatePreview = try importService.duplicateCountPreview(records: previewRecords)
        } catch {
            duplicatePreview = ImportDuplicatePreview()
            errorMessage = "读取现有账单失败：\(error.localizedDescription)"
        }
    }
}

struct UnmatchedCategoryDisplay: Identifiable {
    let originalName: String
    let occurrenceCount: Int
    var matchedKey: String?
    var id: String { originalName }
}

#Preview {
    ImportView()
}

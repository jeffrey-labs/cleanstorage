import AppKit
import CleanStorageCore
import CleanStorageUI
import SwiftUI

private struct PendingAnalysisFileRemoval: Identifiable {
    let id = UUID()
    let path: String
    let mode: RemovalMode
}

struct FileAnalysisView: View {
    @Bindable var session: CleanStorageSession
    @State private var pendingRemoval: PendingAnalysisFileRemoval?

    var body: some View {
        let allRecords = session.resultFiles
        let records = session.filteredResultFiles
        if allRecords.isEmpty {
            ContentUnavailableView(
                "没有可分析的文件",
                systemImage: "doc.text.magnifyingglass",
                description: Text("扫描完成后，这里会按类型汇总文件，并显示所选文件的内容预览。")
            )
        } else {
            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 0) {
                    summaryStrip
                    Divider()
                    HStack(spacing: 12) {
                        Label(
                            "显示 \(records.count)/\(allRecords.count) 个文件 · 重复 \(session.visibleDuplicateFileCount) 个（已选 \(session.visibleSelectedTrashCount)/\(session.visibleSelectableTrashCount) 个副本）",
                            systemImage: "checklist"
                        )
                        .font(.callout)
                        .foregroundStyle(.secondary)

                        Spacer()

                        Toggle(
                            "仅看重复文件",
                            isOn: Binding(
                                get: { session.showDuplicatesOnly },
                                set: { session.setShowDuplicatesOnly($0) }
                            )
                        )
                        .toggleStyle(.checkbox)
                        .controlSize(.small)

                        if session.visibleSelectableTrashCount > 0 || session.visibleSelectedTrashCount > 0 {
                            Button {
                                session.toggleSelectAllVisible()
                            } label: {
                                Label(
                                    session.isAllVisibleSelectableChecked ? "已全选" : "全选",
                                    systemImage: session.isAllVisibleSelectableChecked ? "checkmark.square.fill" : "square"
                                )
                            }
                            .buttonStyle(.bordered)
                            .tint(session.isAllVisibleSelectableChecked ? .accentColor : nil)
                            .controlSize(.small)
                            .disabled(session.isBusy || session.visibleSelectableTrashCount == 0)

                            Button("取消全选") {
                                session.clearVisibleTrashSelection()
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .disabled(session.isBusy || session.visibleSelectedTrashCount == 0)

                            Button("♻️ 移到回收站") {
                                session.beginTrashPreview(mode: .trash)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(.orange)
                            .controlSize(.small)
                            .disabled(!session.canTrash)

                            Button("直接删除", role: .destructive) {
                                session.beginTrashPreview(mode: .permanentDelete)
                            }
                            .buttonStyle(.bordered)
                            .tint(.red)
                            .controlSize(.small)
                            .disabled(!session.canTrash)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    Divider()
                    if records.isEmpty {
                        ContentUnavailableView {
                            Label("当前筛选条件下没有匹配文件", systemImage: "line.3.horizontal.decrease.circle")
                        } description: {
                            Text("请勾选文件类型或取消「仅看重复文件」以查看扫描结果。")
                        } actions: {
                            Button("重置筛选") {
                                session.resetResultFilters()
                            }
                            .buttonStyle(.bordered)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        List(records, id: \.path, selection: selectedPath) { record in
                            let isChecked = session.isSelectedForTrash(record.path)
                            let canToggle = session.canSelectForTrash(record.path)
                            HStack(spacing: 10) {
                                Toggle(
                                    "",
                                    isOn: Binding(
                                        get: { session.isSelectedForTrash(record.path) },
                                        set: { session.setTrashSelection(record.path, selected: $0) }
                                    )
                                )
                                .toggleStyle(.checkbox)
                                .labelsHidden()
                                .disabled(!canToggle)
                                Image(nsImage: FileIconCache.icon(forPath: record.path))
                                    .resizable()
                                    .frame(width: 16, height: 16)
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(spacing: 6) {
                                        Text(URL(fileURLWithPath: record.path).lastPathComponent)
                                        if let groupNumber = session.duplicateGroupNumber(for: record.path) {
                                            Text(isChecked ? "已选中 · 重复 #\(groupNumber)" : "重复 #\(groupNumber)")
                                                .font(.caption2.weight(.semibold))
                                                .padding(.horizontal, 6)
                                                .padding(.vertical, 1)
                                                .background(
                                                    (isChecked ? Color.orange : Color.green).opacity(0.16),
                                                    in: Capsule()
                                                )
                                                .foregroundStyle(isChecked ? .orange : .green)
                                        }
                                    }
                                    Text(DisplayText.fileKind(record.kind))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Text(ByteFormat.string(record.logicalSize))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .monospacedDigit()
                            }
                            .tag(record.path)
                        }
                    }
                }

                Divider()
                FileContentPreviewPane(
                    analysis: session.selectedFileAnalysis,
                    canRemove: session.selectedFileAnalysis.map { session.canRemoveSingleFile($0.path) } ?? false,
                    onTrash: {
                        if let path = session.selectedFileAnalysis?.path {
                            pendingRemoval = PendingAnalysisFileRemoval(path: path, mode: .trash)
                        }
                    },
                    onDelete: {
                        if let path = session.selectedFileAnalysis?.path {
                            pendingRemoval = PendingAnalysisFileRemoval(path: path, mode: .permanentDelete)
                        }
                    }
                )
                    .frame(minWidth: 280, idealWidth: 340, maxWidth: 420)
            }
            .onAppear {
                if session.selectedFilePath == nil, let first = records.first?.path {
                    session.selectFile(first)
                }
            }
            .alert(
                pendingRemoval?.mode == .permanentDelete ? "确认直接删除文件？" : "确认移到回收站 ♻️？",
                isPresented: Binding(
                    get: { pendingRemoval != nil },
                    set: { if !$0 { pendingRemoval = nil } }
                ),
                presenting: pendingRemoval
            ) { target in
                Button("取消", role: .cancel) {
                    pendingRemoval = nil
                }
                if target.mode == .permanentDelete {
                    Button("确认直接删除", role: .destructive) {
                        pendingRemoval = nil
                        Task { await session.removeSingleFile(at: target.path, mode: .permanentDelete) }
                    }
                } else {
                    Button("♻️ 移到回收站") {
                        pendingRemoval = nil
                        Task { await session.removeSingleFile(at: target.path, mode: .trash) }
                    }
                }
            } message: { target in
                if target.mode == .permanentDelete {
                    Text("将永久删除「\(URL(fileURLWithPath: target.path).lastPathComponent)」，此操作不可撤销！\n\(target.path)")
                } else {
                    Text("将把「\(URL(fileURLWithPath: target.path).lastPathComponent)」移到回收站，之后可从废纸篓恢复。\n\(target.path)")
                }
            }
        }
    }

    private var selectedPath: Binding<String?> {
        Binding(
            get: { session.selectedFilePath },
            set: { session.selectFile($0) }
        )
    }

    private var summaryStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("勾选过滤类型")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    HStack(spacing: 6) {
                        Button("全选") {
                            session.includeAllResultKinds()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                        .disabled(session.isAllResultKindsIncluded)

                        Button("清空") {
                            session.clearAllResultKinds()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                        .disabled(session.includedResultKinds.isEmpty)
                    }
                    Text("共 \(session.resultFiles.count) 个文件")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                .padding(10)
                .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))

                ForEach(session.contentSummary, id: \.kind) { item in
                    let isIncluded = session.isResultKindIncluded(item.kind)
                    let dupCount = session.duplicateCount(for: item.kind)
                    VStack(alignment: .leading, spacing: 4) {
                        Toggle(
                            isOn: Binding(
                                get: { session.isResultKindIncluded(item.kind) },
                                set: { session.setResultKind(item.kind, included: $0) }
                            )
                        ) {
                            Label(
                                DisplayText.fileKind(item.kind),
                                systemImage: DisplayText.fileKindIcon(item.kind)
                            )
                            .font(.caption.weight(.medium))
                        }
                        .toggleStyle(.checkbox)
                        .controlSize(.small)

                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text("\(item.fileCount)")
                                .font(.title3.monospacedDigit())
                            if dupCount > 0 {
                                Text("\(dupCount) 重复")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(.orange)
                                    .monospacedDigit()
                            }
                        }
                        Text(ByteFormat.string(item.totalBytes))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(10)
                    .background(
                        isIncluded ? Color.accentColor.opacity(0.16) : Color.secondary.opacity(0.08),
                        in: RoundedRectangle(cornerRadius: 8)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 8)
                            .strokeBorder(
                                isIncluded ? Color.accentColor.opacity(0.5) : Color.clear,
                                lineWidth: 1
                            )
                    )
                }
            }
            .padding(12)
        }
    }
}

struct FileContentPreviewPane: View {
    var analysis: FileContentAnalysis?
    var canRemove: Bool = false
    var onTrash: (() -> Void)?
    var onDelete: (() -> Void)?

    var body: some View {
        if let analysis {
            VStack(alignment: .leading, spacing: 12) {
                Text(URL(fileURLWithPath: analysis.path).lastPathComponent)
                    .font(.title3.weight(.semibold))
                Text(analysis.path)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)

                HStack(spacing: 16) {
                    labeled("类型", DisplayText.fileKind(analysis.kind))
                    labeled("格式", analysis.typeDescription)
                    labeled("大小", ByteFormat.string(analysis.logicalSize))
                }

                if canRemove, onTrash != nil || onDelete != nil {
                    HStack(spacing: 8) {
                        if let onTrash {
                            Button("♻️ 移到回收站", action: onTrash)
                                .buttonStyle(.bordered)
                                .tint(.orange)
                                .controlSize(.small)
                        }
                        if let onDelete {
                            Button("直接删除", role: .destructive, action: onDelete)
                                .buttonStyle(.bordered)
                                .tint(.red)
                                .controlSize(.small)
                        }
                        Spacer()
                        Button {
                            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: analysis.path)])
                        } label: {
                            Image(systemName: "folder")
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .help("在 Finder 中显示")
                    }
                }

                Divider()
                previewBody(analysis.preview, path: analysis.path)
                Spacer()
            }
            .padding(16)
        } else {
            ContentUnavailableView(
                "选择一个文件",
                systemImage: "doc",
                description: Text("选中文件后会读取内容并显示预览。")
            )
        }
    }

    @ViewBuilder
    private func previewBody(_ preview: FileContentPreview, path: String) -> some View {
        switch preview {
        case .text(let text):
            ScrollView {
                Text(text.isEmpty ? "（空文件）" : text)
                    .font(.body.monospaced())
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        case .image:
            DownsampledImagePreview(path: path)
        case .binary(let hexPrefix):
            VStack(alignment: .leading, spacing: 8) {
                Text("二进制内容（开头）")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(hexPrefix.isEmpty ? "（无内容）" : hexPrefix)
                    .font(.body.monospaced())
                    .textSelection(.enabled)
            }
        case .unavailable(let reason):
            Text(reason)
                .foregroundStyle(.secondary)
        }
    }

    private func labeled(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
        }
    }
}

private struct DownsampledImagePreview: View {
    var path: String

    @State private var thumbnail: NSImage?
    @State private var didFinishLoading = false

    var body: some View {
        Group {
            if let thumbnail {
                Image(nsImage: thumbnail)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: .infinity, maxHeight: 360)
            } else if didFinishLoading {
                Text("无法生成图片预览")
                    .foregroundStyle(.secondary)
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: 120)
            }
        }
        .task(id: path) {
            thumbnail = nil
            didFinishLoading = false
            let targetPath = path
            let loaded = await Task.detached(priority: .userInitiated) {
                ImageThumbnailLoader.loadThumbnail(path: targetPath)
            }.value
            guard !Task.isCancelled else { return }
            thumbnail = loaded
            didFinishLoading = true
        }
    }
}

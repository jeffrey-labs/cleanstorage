import AppKit
import CleanStorageCore
import CleanStorageUI
import SwiftUI

struct FileAnalysisView: View {
    @Bindable var session: CleanStorageSession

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
                    if session.visibleSelectableTrashCount > 0 || session.visibleSelectedTrashCount > 0 {
                        HStack(spacing: 12) {
                            Label(
                                "已选中 \(session.visibleSelectedTrashCount)/\(session.visibleSelectableTrashCount) 个重复副本（每组保留 1 份）",
                                systemImage: "checklist"
                            )
                            .font(.callout)
                            .foregroundStyle(.secondary)

                            Spacer()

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
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        Divider()
                    }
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

                Divider()
                FileContentPreviewPane(analysis: session.selectedFileAnalysis)
                    .frame(minWidth: 280, idealWidth: 340, maxWidth: 420)
            }
            .onAppear {
                if session.selectedFilePath == nil, let first = records.first?.path {
                    session.selectFile(first)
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
                Button {
                    session.setResultKindFilter(nil)
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Label("全部", systemImage: "square.grid.2x2")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text("\(session.resultFiles.count)")
                            .font(.title3.monospacedDigit())
                        Text(ByteFormat.string(session.contentSummary.reduce(Int64(0)) { $0 + $1.totalBytes }))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(10)
                    .background(
                        session.activeResultKindFilter == nil
                            ? Color.accentColor.opacity(0.16)
                            : Color.secondary.opacity(0.1),
                        in: RoundedRectangle(cornerRadius: 8)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 8)
                            .strokeBorder(
                                session.activeResultKindFilter == nil ? Color.accentColor.opacity(0.5) : Color.clear,
                                lineWidth: 1
                            )
                    )
                }
                .buttonStyle(.plain)

                ForEach(session.contentSummary, id: \.kind) { item in
                    let isSelected = session.activeResultKindFilter == item.kind
                    Button {
                        session.setResultKindFilter(isSelected ? nil : item.kind)
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Label(
                                DisplayText.fileKind(item.kind),
                                systemImage: DisplayText.fileKindIcon(item.kind)
                            )
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            Text("\(item.fileCount)")
                                .font(.title3.monospacedDigit())
                            Text(ByteFormat.string(item.totalBytes))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .padding(10)
                        .background(
                            isSelected ? Color.accentColor.opacity(0.16) : Color.secondary.opacity(0.1),
                            in: RoundedRectangle(cornerRadius: 8)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 8)
                                .strokeBorder(
                                    isSelected ? Color.accentColor.opacity(0.5) : Color.clear,
                                    lineWidth: 1
                                )
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(12)
        }
    }
}

struct FileContentPreviewPane: View {
    var analysis: FileContentAnalysis?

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

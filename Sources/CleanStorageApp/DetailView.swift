import AppKit
import CleanStorageCore
import CleanStorageUI
import SwiftUI

struct DetailView: View {
    @Bindable var session: CleanStorageSession
    var section: SidebarSection
    var chooseFolder: () -> Void

    var body: some View {
        Group {
            switch session.phase {
            case .idle:
                idleState
            case .scanning:
                scanningState
            case .results, .confirmingTrash, .moving, .finished:
                resultsState
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    @ViewBuilder
    private var idleState: some View {
        if session.selectedPath == nil {
            ContentUnavailableView {
                Label("扫描重复文件", systemImage: "internaldrive")
            } description: {
                Text("选择一个文件夹。工具会找出内容完全相同的文件，确认后把多余副本移到废纸篓。")
            } actions: {
                Button("选择文件夹", action: chooseFolder)
                    .buttonStyle(.borderedProminent)
            }
        } else {
            ContentUnavailableView {
                Label("准备扫描", systemImage: "magnifyingglass")
            } description: {
                Text(session.selectedPath ?? "")
            } actions: {
                Button("开始扫描") {
                    Task { await session.scan() }
                }
                .buttonStyle(.borderedProminent)
                Button("更换文件夹", action: chooseFolder)
            }
        }
    }

    private var scanningState: some View {
        let progress = session.scanProgress
        return VStack(alignment: .leading, spacing: 16) {
            Text(progress.map { DisplayText.scanStage($0.stage) } ?? "正在扫描重复文件")
                .font(.title3)
            Text(session.selectedPath ?? "")
                .font(.callout)
                .foregroundStyle(.secondary)
                .textSelection(.enabled)

            if let progress, !progress.isIndeterminate {
                ProgressView(value: progress.fractionCompleted)
                    .progressViewStyle(.linear)
                HStack {
                    Text("\(progress.processedCount) / \(max(progress.totalCount, progress.processedCount))")
                        .monospacedDigit()
                    Spacer()
                    Text("已发现 \(progress.discoveredFileCount) 个文件")
                        .foregroundStyle(.secondary)
                }
                .font(.callout)
            } else {
                ProgressView()
                    .progressViewStyle(.linear)
                Text("已发现 \(progress?.discoveredFileCount ?? 0) 个文件")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            if let currentPath = progress?.currentPath {
                VStack(alignment: .leading, spacing: 4) {
                    Text("正在分析文件内容")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(currentPath)
                        .font(.callout)
                        .textSelection(.enabled)
                        .lineLimit(3)
                }
            }

            Button("取消扫描") {
                session.cancelScan()
            }
        }
        .frame(maxWidth: 560, alignment: .leading)
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private var resultsState: some View {
        VStack(spacing: 0) {
            if let result = session.applyResult, session.phase == .results || session.phase == .finished {
                ResultBanner(result: result) {
                    Task { await session.scan() }
                }
            }

            switch section {
            case .duplicates:
                ScanResultFileList(session: session)
            case .analysis:
                FileAnalysisView(session: session)
            case .skipped:
                SkippedList(session: session)
            case .dataless:
                DatalessList(session: session)
            }
        }
    }
}

private struct ResultBanner: View {
    var result: TrashApplyResult
    var rescan: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: result.failed.isEmpty ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                .foregroundStyle(result.failed.isEmpty ? .green : .orange)
            VStack(alignment: .leading, spacing: 2) {
                Text("已移到废纸篓 \(result.moved.count) 个文件")
                    .font(.headline)
                if !result.failed.isEmpty {
                    Text("\(result.failed.count) 个文件未能移动，仍留在原处。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            Button("重新扫描", action: rescan)
        }
        .padding(12)
        .background(.bar)
    }
}

private struct ScanResultFileList: View {
    @Bindable var session: CleanStorageSession

    var body: some View {
        let files = session.resultFiles
        if files.isEmpty {
            ContentUnavailableView(
                "没有扫描到文件",
                systemImage: "checkmark.seal",
                description: Text("这个位置里没有可列出的文件。")
            )
        } else {
            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 0) {
                    if session.snapshot?.result.groups.isEmpty == true {
                        Text("没有发现内容完全相同的文件。勾选框仅用于选择要移到废纸篓的重复副本。")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 10)
                        Divider()
                    } else {
                        Text("已勾选的重复副本会在确认后移到废纸篓。每组至少保留 1 份。")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 10)
                        Divider()
                    }

                    List(files, id: \.path) { file in
                        FileRow(
                            path: file.path,
                            sizeText: ByteFormat.string(file.allocatedSize),
                            role: session.role(for: file.path),
                            isSelected: session.selectedFilePath == file.path,
                            isChecked: session.isSelectedForTrash(file.path),
                            canToggle: session.canSelectForTrash(file.path),
                            onToggle: { selected in
                                session.setTrashSelection(file.path, selected: selected)
                            },
                            onSelect: {
                                session.selectFile(file.path)
                            }
                        )
                    }
                }
                Divider()
                FileContentPreviewPane(analysis: session.selectedFileAnalysis)
                    .frame(minWidth: 280, idealWidth: 340, maxWidth: 420)
            }
            .onAppear {
                if session.selectedFilePath == nil, let first = files.first?.path {
                    session.selectFile(first)
                }
            }
        }
    }
}

private struct FileRow: View {
    var path: String
    var sizeText: String
    var role: FileRole
    var isSelected: Bool = false
    var isChecked: Bool = false
    var canToggle: Bool = false
    var onToggle: (Bool) -> Void = { _ in }
    var onSelect: () -> Void = {}

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Toggle("", isOn: checkedBinding)
                .toggleStyle(.checkbox)
                .labelsHidden()
                .disabled(!canToggle)
                .help(canToggle ? "勾选后将移到废纸篓" : "此文件不能移到废纸篓")
            HStack(alignment: .top, spacing: 12) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: path))
                    .resizable()
                    .frame(width: 20, height: 20)
                VStack(alignment: .leading, spacing: 2) {
                    Text(URL(fileURLWithPath: path).lastPathComponent)
                        .font(.body)
                    Text(path)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .lineLimit(2)
                }
                Spacer()
                Text(sizeText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                RoleBadge(role: role)
            }
            .contentShape(Rectangle())
            .onTapGesture(perform: onSelect)
        }
        .padding(.vertical, 4)
        .padding(.horizontal, 4)
        .background(isSelected ? Color.accentColor.opacity(0.12) : Color.clear, in: RoundedRectangle(cornerRadius: 6))
        .contextMenu {
            Button("在 Finder 中显示") {
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
            }
        }
    }

    private var checkedBinding: Binding<Bool> {
        Binding(
            get: { isChecked },
            set: { onToggle($0) }
        )
    }
}

private struct RoleBadge: View {
    var role: FileRole

    var body: some View {
        Text(title)
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(color.opacity(0.15), in: Capsule())
            .foregroundStyle(color)
    }

    private var title: String {
        switch role {
        case .keep:
            return "保留"
        case .trash:
            return "将移走"
        case .skipped:
            return "跳过"
        case .unknown:
            return "—"
        }
    }

    private var color: Color {
        switch role {
        case .keep:
            return .green
        case .trash:
            return .orange
        case .skipped:
            return .secondary
        case .unknown:
            return .secondary
        }
    }
}

private struct SkippedList: View {
    @Bindable var session: CleanStorageSession

    var body: some View {
        let items = combinedSkipped
        if items.isEmpty {
            ContentUnavailableView(
                "没有跳过的文件",
                systemImage: "checkmark.circle",
                description: Text("扫描和清理过程中没有需要跳过的路径。")
            )
        } else {
            List(items, id: \.path) { item in
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.path)
                        .textSelection(.enabled)
                    Text(DisplayText.skipReason(item.reason))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 2)
            }
        }
    }

    private var combinedSkipped: [SkippedItem] {
        var items = session.snapshot?.result.skipped ?? []
        let extra = session.plan?.skipped ?? []
        let existing = Set(items.map(\.path))
        items.append(contentsOf: extra.filter { !existing.contains($0.path) })
        if let failed = session.applyResult?.failed {
            let known = Set(items.map(\.path))
            items.append(contentsOf: failed.filter { !known.contains($0.path) })
        }
        return items.sorted { $0.path < $1.path }
    }
}

private struct DatalessList: View {
    @Bindable var session: CleanStorageSession

    var body: some View {
        let items = session.snapshot?.result.dataless ?? []
        if items.isEmpty {
            ContentUnavailableView(
                "没有 iCloud 占位文件",
                systemImage: "icloud",
                description: Text("占位文件只统计，不会读取内容，也不会参与查重。")
            )
        } else {
            List(items, id: \.path) { item in
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(item.path)
                            .textSelection(.enabled)
                        Text("未下载，未参与查重")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text(ByteFormat.string(item.logicalSize))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }
        }
    }
}

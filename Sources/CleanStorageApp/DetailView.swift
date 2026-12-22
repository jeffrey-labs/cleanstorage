import AppKit
import CleanStorageCore
import CleanStorageUI
import SwiftUI

struct DetailView: View {
    @Bindable var session: CleanStorageSession
    @Bindable var storageSession: FolderStorageSession
    var section: SidebarSection
    var chooseFolder: () -> Void
    var openDuplicateScanAt: (String) -> Void = { _ in }

    var body: some View {
        Group {
            if section == .storage {
                FolderStorageView(
                    storageSession: storageSession,
                    onOpenDuplicateScan: openDuplicateScanAt
                )
            } else {
                switch session.phase {
                case .idle:
                    idleState
                case .scanning:
                    scanningState
                case .results, .confirmingTrash, .moving, .finished:
                    resultsState
                }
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
                VStack(spacing: 4) {
                    Text(session.selectedPath ?? "")
                    Text("扫描类型：\(DisplayText.scanKindsSummary(session.selectedScanKinds))")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            } actions: {
                Button("开始扫描") {
                    Task { await session.scan() }
                }
                .buttonStyle(.borderedProminent)
                .disabled(!session.canScan)
                Button("更换文件夹", action: chooseFolder)
            }
        }
    }

    private var scanningState: some View {
        let progress = session.scanProgress
        return VStack(alignment: .leading, spacing: 16) {
            Text(progress.map { DisplayText.scanStage($0.stage) } ?? "正在扫描重复文件")
                .font(.title3)
            VStack(alignment: .leading, spacing: 4) {
                Text(session.selectedPath ?? "")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                Text("扫描类型：\(DisplayText.scanKindsSummary(session.selectedScanKinds))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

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
            case .storage:
                FolderStorageView(
                    storageSession: storageSession,
                    onOpenDuplicateScan: openDuplicateScanAt
                )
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
        let allFiles = session.resultFiles
        let files = session.filteredResultFiles
        if allFiles.isEmpty {
            ContentUnavailableView(
                "没有扫描到文件",
                systemImage: "checkmark.seal",
                description: Text("当前筛选类型（\(DisplayText.scanKindsSummary(session.selectedScanKinds))）下没有可列出的文件。")
            )
        } else {
            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 0) {
                    if session.contentSummary.count > 1 || session.activeResultKindFilter != nil {
                        ResultKindFilterBar(session: session)
                        Divider()
                    }

                    if session.snapshot?.result.groups.isEmpty == true {
                        Text("没有发现内容完全相同的文件。勾选框仅用于选择要移到废纸篓的重复副本。")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 10)
                        Divider()
                    } else {
                        HStack(spacing: 12) {
                            Label(
                                "发现 \(session.snapshot?.result.groups.count ?? 0) 组共 \(session.duplicateFileCount) 个重复文件，已选中 \(session.visibleSelectedTrashCount)/\(session.visibleSelectableTrashCount) 个重复副本（每组保留 1 份）",
                                systemImage: "checklist"
                            )
                            .font(.callout)
                            .foregroundStyle(.secondary)

                            Spacer()

                            Toggle("仅看重复", isOn: showDuplicatesOnlyBinding)
                                .toggleStyle(.checkbox)
                                .controlSize(.small)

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
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        Divider()
                    }

                    List(files, id: \.path) { file in
                        FileRow(
                            path: file.path,
                            kindText: DisplayText.fileKind(file.kind),
                            sizeText: ByteFormat.string(file.allocatedSize),
                            role: session.role(for: file.path),
                            duplicateGroupNumber: session.duplicateGroupNumber(for: file.path),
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

    private var showDuplicatesOnlyBinding: Binding<Bool> {
        Binding(
            get: { session.showDuplicatesOnly },
            set: { session.setShowDuplicatesOnly($0) }
        )
    }
}

private struct ResultKindFilterBar: View {
    @Bindable var session: CleanStorageSession

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                KindFilterChip(
                    title: "全部",
                    count: session.resultFiles.count,
                    systemImage: "square.grid.2x2",
                    isSelected: session.activeResultKindFilter == nil
                ) {
                    session.setResultKindFilter(nil)
                }

                ForEach(session.contentSummary, id: \.kind) { item in
                    KindFilterChip(
                        title: DisplayText.fileKind(item.kind),
                        count: item.fileCount,
                        systemImage: DisplayText.fileKindIcon(item.kind),
                        isSelected: session.activeResultKindFilter == item.kind
                    ) {
                        session.setResultKindFilter(
                            session.activeResultKindFilter == item.kind ? nil : item.kind
                        )
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
        }
    }
}

private struct KindFilterChip: View {
    var title: String
    var count: Int
    var systemImage: String
    var isSelected: Bool
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: systemImage)
                    .font(.caption)
                Text(title)
                Text("\(count)")
                    .foregroundStyle(isSelected ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
                    .monospacedDigit()
            }
            .font(.caption.weight(isSelected ? .semibold : .regular))
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(
                isSelected ? Color.accentColor.opacity(0.18) : Color.secondary.opacity(0.1),
                in: Capsule()
            )
            .overlay(
                Capsule()
                    .strokeBorder(isSelected ? Color.accentColor.opacity(0.5) : Color.clear, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }
}

private struct FileRow: View {
    var path: String
    var kindText: String
    var sizeText: String
    var role: FileRole
    var duplicateGroupNumber: Int?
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
                .help(checkboxHelpText)
            HStack(alignment: .top, spacing: 12) {
                Image(nsImage: FileIconCache.icon(forPath: path))
                    .resizable()
                    .frame(width: 20, height: 20)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(URL(fileURLWithPath: path).lastPathComponent)
                            .font(.body.weight(duplicateGroupNumber != nil ? .medium : .regular))
                        if let groupNumber = duplicateGroupNumber {
                            Label("重复 #\(groupNumber)", systemImage: "doc.on.doc.fill")
                                .font(.caption2.weight(.semibold))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(
                                    (isChecked ? Color.orange : Color.green).opacity(0.16),
                                    in: Capsule()
                                )
                                .foregroundStyle(isChecked ? .orange : .green)
                        }
                    }
                    Text(path)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .lineLimit(2)
                }
                Spacer()
                Text(kindText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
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
        .padding(.horizontal, 6)
        .background(rowBackground, in: RoundedRectangle(cornerRadius: 6))
        .overlay(
            RoundedRectangle(cornerRadius: 6)
                .strokeBorder(rowBorderColor, lineWidth: duplicateGroupNumber != nil ? 1 : 0)
        )
        .contextMenu {
            Button("在 Finder 中显示") {
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
            }
        }
    }

    private var rowBackground: Color {
        if isSelected {
            return Color.accentColor.opacity(0.16)
        }
        if isChecked {
            return Color.orange.opacity(0.08)
        }
        if duplicateGroupNumber != nil {
            return Color.green.opacity(0.05)
        }
        return Color.clear
    }

    private var rowBorderColor: Color {
        if isSelected {
            return Color.accentColor.opacity(0.45)
        }
        if isChecked {
            return Color.orange.opacity(0.35)
        }
        if duplicateGroupNumber != nil {
            return Color.green.opacity(0.25)
        }
        return Color.clear
    }

    private var checkboxHelpText: String {
        if isChecked {
            return "已勾选：重复副本，确认后将移到废纸篓"
        }
        if duplicateGroupNumber != nil && !canToggle {
            return "本组保留的最后一份，不能移到废纸篓"
        }
        return canToggle ? "勾选后将移到废纸篓" : "非重复文件，无需移到废纸篓"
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
        if role != .unknown {
            Text(title)
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(color.opacity(0.15), in: Capsule())
                .foregroundStyle(color)
        }
    }

    private var title: String {
        switch role {
        case .keep:
            return "保留"
        case .trash:
            return "已选中·待移走"
        case .skipped:
            return "跳过"
        case .unknown:
            return ""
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

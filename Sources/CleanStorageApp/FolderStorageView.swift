import AppKit
import CleanStorageCore
import CleanStorageUI
import SwiftUI

private enum StorageDisplayMode: String, CaseIterable, Identifiable {
    case hierarchy
    case grid

    var id: String { rawValue }

    var title: String {
        switch self {
        case .hierarchy:
            return "层级"
        case .grid:
            return "平铺"
        }
    }

    var systemImage: String {
        switch self {
        case .hierarchy:
            return "list.bullet.indent"
        case .grid:
            return "square.grid.2x2"
        }
    }
}

struct FolderStorageView: View {
    @Bindable var storageSession: FolderStorageSession
    var onOpenDuplicateScan: (String) -> Void
    @State private var displayMode: StorageDisplayMode = .hierarchy

    private let gridColumns = [
        GridItem(.adaptive(minimum: 220, maximum: 300), spacing: 12)
    ]

    var body: some View {
        VStack(spacing: 0) {
            diskOverviewBar
            Divider()

            if storageSession.isScanning {
                liveScanningBanner
                Divider()
            } else if storageSession.isRemoving {
                HStack(spacing: 10) {
                    ProgressView()
                        .controlSize(.small)
                    Text("正在处理文件删除…")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(Color.orange.opacity(0.08))
                Divider()
            } else if let removalMessage = storageSession.lastRemovalMessage {
                HStack(spacing: 10) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                    Text(removalMessage)
                        .font(.callout)
                    Spacer()
                    Button {
                        storageSession.clearLastRemovalMessage()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.caption)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(Color.green.opacity(0.08))
                Divider()
            }

            if !storageSession.hasScannedData && storageSession.currentItems.isEmpty && !storageSession.isScanning {
                emptyPromptView
            } else {
                resultsContentView
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
        .alert(
            "存储扫描提示",
            isPresented: Binding(
                get: { storageSession.errorMessage != nil },
                set: { if !$0 { storageSession.clearError() } }
            )
        ) {
            Button("好", role: .cancel) {
                storageSession.clearError()
            }
        } message: {
            Text(storageSession.errorMessage ?? "")
        }
        .alert(
            storageSession.pendingRemoval?.mode == .permanentDelete ? "确认永久删除文件夹？" : "确认移到回收站 ♻️？",
            isPresented: Binding(
                get: { storageSession.pendingRemoval != nil },
                set: { if !$0 { storageSession.cancelPendingRemoval() } }
            ),
            presenting: storageSession.pendingRemoval
        ) { target in
            Button("取消", role: .cancel) {
                storageSession.cancelPendingRemoval()
            }
            if target.mode == .permanentDelete {
                Button("确认直接删除", role: .destructive) {
                    storageSession.cancelPendingRemoval()
                    Task { await storageSession.removeItems(target.items, mode: .permanentDelete) }
                }
            } else {
                Button("♻️ 移到回收站") {
                    storageSession.cancelPendingRemoval()
                    Task { await storageSession.removeItems(target.items, mode: .trash) }
                }
            }
        } message: { target in
            Text(removalConfirmationMessage(for: target))
        }
    }

    private var diskOverviewBar: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 16) {
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(storageSession.volumeInfo?.name ?? "当前 Mac 磁盘")
                            .font(.headline)
                        if let vol = storageSession.volumeInfo, vol.totalBytes > 0 {
                            Text(
                                "总容量 \(ByteFormat.gigabytes(vol.totalBytes))  ·  已用 \(ByteFormat.gigabytes(vol.usedBytes))  ·  可用 \(ByteFormat.gigabytes(vol.availableBytes))"
                            )
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                        } else {
                            Text("查看当前 Mac 层级目录与根级别文件夹的磁盘占用（单位：GB）")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        }
                    }
                } icon: {
                    Image(systemName: "internaldrive.fill")
                        .font(.title2)
                        .foregroundStyle(Color.accentColor)
                }

                Spacer()

                if storageSession.isScanning {
                    Button("取消扫描") {
                        storageSession.cancelScan()
                    }
                    .buttonStyle(.bordered)
                } else {
                    Button("扫描主目录 (~)") {
                        Task { await storageSession.scan(path: NSHomeDirectory()) }
                    }
                    .buttonStyle(.bordered)

                    Button("选择文件夹…") {
                        chooseFolderAndScan()
                    }
                    .buttonStyle(.bordered)

                    Button("全盘扫描 (/)") {
                        Task { await storageSession.scan(path: "/") }
                    }
                    .buttonStyle(.borderedProminent)
                }
            }

            if let vol = storageSession.volumeInfo, vol.totalBytes > 0 {
                let usedRatio = min(max(Double(vol.usedBytes) / Double(vol.totalBytes), 0), 1)
                ProgressView(value: usedRatio)
                    .progressViewStyle(.linear)
                    .tint(usedRatio > 0.85 ? .orange : .accentColor)
            }
        }
        .padding(16)
        .background(.bar)
    }

    private var liveScanningBanner: some View {
        let progress = storageSession.progress
        return HStack(spacing: 12) {
            ProgressView()
                .controlSize(.small)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 12) {
                    Text("正在统计目录存储大小：\(ByteFormat.gigabytes(progress?.accumulatedBytes ?? 0))")
                        .font(.callout.weight(.medium).monospacedDigit())
                    Text("已扫描 \(progress?.scannedDirectoryCount ?? 0) 个文件夹 · \(progress?.scannedFileCount ?? 0) 个文件")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                if let currentPath = progress?.currentPath {
                    Text(currentPath)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            Spacer()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(Color.accentColor.opacity(0.08))
    }

    private var emptyPromptView: some View {
        ContentUnavailableView {
            Label("Mac 文件夹存储大小 (GB)", systemImage: "externaldrive.badge.timemachine")
        } description: {
            Text("点击「全盘扫描 (/)」或「扫描主目录 (~)」，按 GB 统计所有层级文件夹的磁盘占用。")
        } actions: {
            Button("全盘扫描 (/)") {
                Task { await storageSession.scan(path: "/") }
            }
            .buttonStyle(.borderedProminent)

            Button("扫描主目录 (~)") {
                Task { await storageSession.scan(path: NSHomeDirectory()) }
            }
            .buttonStyle(.bordered)
        }
    }

    private var resultsContentView: some View {
        let items = storageSession.currentItems
        let hasSizes = storageSession.hasScannedData
        let totalBytes = max(storageSession.currentDirectoryTotalBytes, 1)

        return VStack(spacing: 0) {
            navigationBar
            Divider()
            selectionActionBar
            Divider()

            if items.isEmpty {
                ContentUnavailableView(
                    storageSession.searchQuery.isEmpty ? "此目录没有子项" : "没有匹配的文件夹",
                    systemImage: "folder",
                    description: Text(
                        storageSession.searchQuery.isEmpty
                            ? "当前目录下没有可显示的文件夹或文件。"
                            : "尝试清空搜索关键词。"
                    )
                )
            } else if displayMode == .grid {
                ScrollView {
                    LazyVGrid(columns: gridColumns, spacing: 12) {
                        ForEach(items) { item in
                            FolderStorageTile(
                                item: item,
                                parentTotalBytes: totalBytes,
                                hasScannedSize: hasSizes,
                                canRemove: storageSession.canRemove(item),
                                isSelected: storageSession.isSelected(item),
                                onToggleSelected: { selected in
                                    storageSession.setSelected(selected, for: item)
                                },
                                onOpen: {
                                    guard item.isDirectory else { return }
                                    Task { await storageSession.openFolder(item.path) }
                                },
                                onDuplicateScan: {
                                    onOpenDuplicateScan(item.path)
                                },
                                onTrash: {
                                    storageSession.requestRemoval(items: [item], mode: .trash)
                                },
                                onDelete: {
                                    storageSession.requestRemoval(items: [item], mode: .permanentDelete)
                                }
                            )
                        }
                    }
                    .padding(16)
                }
            } else {
                List {
                    ForEach(items) { item in
                        FolderHierarchyNodeView(
                            item: item,
                            parentTotalBytes: totalBytes,
                            hasScannedSize: hasSizes,
                            depth: 0,
                            storageSession: storageSession,
                            onDuplicateScan: onOpenDuplicateScan,
                            onRequestRemoval: { targetItem, mode in
                                storageSession.requestRemoval(items: [targetItem], mode: mode)
                            }
                        )
                    }
                }
                .listStyle(.inset)
            }

            if let unreadable = storageSession.snapshot?.unreadableDirectoryCount, unreadable > 0 {
                Divider()
                HStack(spacing: 8) {
                    Image(systemName: "lock.shield")
                        .foregroundStyle(.secondary)
                    Text("有 \(unreadable) 个受系统权限保护的目录未能读取；如需完整全盘统计，请在「系统设置 → 隐私与安全性 → 完全磁盘访问权限」中授权。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(.bar)
            }
        }
    }

    private var navigationBar: some View {
        HStack(spacing: 12) {
            Button {
                Task { await storageSession.navigateUp() }
            } label: {
                Label("返回上级", systemImage: "chevron.left")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(!storageSession.canNavigateUp || storageSession.isScanning)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    let crumbs = storageSession.breadcrumbItems
                    ForEach(Array(crumbs.enumerated()), id: \.element.path) { index, crumb in
                        if index > 0 {
                            Image(systemName: "chevron.right")
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                        }
                        Button(crumb.title) {
                            Task { await storageSession.openFolder(crumb.path) }
                        }
                        .buttonStyle(.plain)
                        .font(.callout.weight(index == crumbs.count - 1 ? .semibold : .regular))
                        .foregroundStyle(index == crumbs.count - 1 ? .primary : .secondary)
                    }
                }
            }

            Spacer()

            if storageSession.hasScannedData {
                Text("当前合计：\(ByteFormat.gigabytes(storageSession.currentDirectoryTotalBytes))")
                    .font(.callout.weight(.semibold).monospacedDigit())
            } else {
                Text("共 \(storageSession.currentItems.count) 个根目录")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }

            Picker("视图", selection: $displayMode) {
                ForEach(StorageDisplayMode.allCases) { mode in
                    Label(mode.title, systemImage: mode.systemImage)
                        .tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 96)
            .controlSize(.small)

            TextField("筛选文件夹", text: $storageSession.searchQuery)
                .textFieldStyle(.roundedBorder)
                .frame(width: 150)
                .controlSize(.small)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private var selectionActionBar: some View {
        let selectedCount = storageSession.effectiveSelectedItems.count
        let selectableCount = storageSession.selectableCurrentItems.count

        return HStack(spacing: 10) {
            Label {
                if selectedCount > 0 {
                    Text("已选 \(selectedCount) 个文件夹（\(ByteFormat.gigabytes(storageSession.selectedTotalBytes))）")
                        .font(.callout.weight(.medium).monospacedDigit())
                } else {
                    Text("勾选文件夹后可移到回收站或直接删除")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            } icon: {
                Image(systemName: selectedCount > 0 ? "checkmark.circle.fill" : "checklist")
                    .foregroundStyle(selectedCount > 0 ? Color.accentColor : Color.secondary)
            }

            Spacer()

            Button {
                storageSession.toggleSelectAllCurrent()
            } label: {
                Label(
                    storageSession.isAllCurrentSelectableChecked ? "已全选" : "全选",
                    systemImage: storageSession.isAllCurrentSelectableChecked ? "checkmark.square.fill" : "square"
                )
            }
            .buttonStyle(.bordered)
            .tint(storageSession.isAllCurrentSelectableChecked ? .accentColor : nil)
            .controlSize(.small)
            .disabled(storageSession.isScanning || storageSession.isRemoving || selectableCount == 0)

            Button("取消全选") {
                storageSession.clearSelection()
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(storageSession.isScanning || storageSession.isRemoving || storageSession.selectedPaths.isEmpty)

            Button("♻️ 移到回收站") {
                storageSession.requestSelectedRemoval(mode: .trash)
            }
            .buttonStyle(.borderedProminent)
            .tint(.orange)
            .controlSize(.small)
            .disabled(!storageSession.canRemoveSelected)

            Button("直接删除", role: .destructive) {
                storageSession.requestSelectedRemoval(mode: .permanentDelete)
            }
            .buttonStyle(.bordered)
            .tint(.red)
            .controlSize(.small)
            .disabled(!storageSession.canRemoveSelected)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(.bar)
    }

    private func removalConfirmationMessage(for target: PendingFolderRemoval) -> String {
        if target.items.count == 1, let item = target.items.first {
            if target.mode == .permanentDelete {
                return "此操作将直接永久删除「\(item.name)」及其全部内容（\(ByteFormat.gigabytes(item.allocatedBytes))），无法从回收站恢复！\n\(item.path)"
            } else {
                return "将把「\(item.name)」（\(ByteFormat.gigabytes(item.allocatedBytes))）移到回收站，之后可从废纸篓恢复。\n\(item.path)"
            }
        }

        let previewNames = target.items.prefix(5).map(\.name).joined(separator: "、")
        let suffix = target.items.count > 5 ? " 等共 \(target.items.count) 个文件夹" : ""
        let sizeText = ByteFormat.gigabytes(target.totalAllocatedBytes)
        if target.mode == .permanentDelete {
            return "此操作将直接永久删除选中的 \(target.items.count) 个文件夹（合计 \(sizeText)），无法从回收站恢复！\n\(previewNames)\(suffix)"
        } else {
            return "将把选中的 \(target.items.count) 个文件夹（合计 \(sizeText)）移到回收站，之后可从废纸篓恢复。\n\(previewNames)\(suffix)"
        }
    }

    private func chooseFolderAndScan() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = false
        panel.prompt = "扫描"
        panel.message = "选择要统计存储大小 (GB) 的文件夹"
        guard panel.runModal() == .OK, let url = panel.url else {
            return
        }
        Task { await storageSession.scan(path: url.path) }
    }
}

private struct FolderHierarchyNodeView: View {
    var item: FolderStorageItem
    var parentTotalBytes: Int64
    var hasScannedSize: Bool
    var depth: Int
    @Bindable var storageSession: FolderStorageSession
    var onDuplicateScan: (String) -> Void
    var onRequestRemoval: (FolderStorageItem, RemovalMode) -> Void

    @State private var isExpanded = false

    private var cachedChildren: [FolderStorageItem]? {
        guard item.isDirectory, !storageSession.isScanning else { return nil }
        return storageSession.children(of: item.path)
    }

    var body: some View {
        if let children = cachedChildren, !children.isEmpty {
            DisclosureGroup(isExpanded: $isExpanded) {
                let childTotal = max(item.allocatedBytes, 1)
                ForEach(children) { child in
                    FolderHierarchyNodeView(
                        item: child,
                        parentTotalBytes: childTotal,
                        hasScannedSize: true,
                        depth: depth + 1,
                        storageSession: storageSession,
                        onDuplicateScan: onDuplicateScan,
                        onRequestRemoval: onRequestRemoval
                    )
                }
            } label: {
                FolderStorageRow(
                    item: item,
                    parentTotalBytes: parentTotalBytes,
                    hasScannedSize: hasScannedSize,
                    canRemove: storageSession.canRemove(item),
                    isSelected: storageSession.isSelected(item),
                    onToggleSelected: { selected in
                        storageSession.setSelected(selected, for: item)
                    },
                    onOpen: {
                        Task { await storageSession.openFolder(item.path) }
                    },
                    onDuplicateScan: {
                        onDuplicateScan(item.path)
                    },
                    onTrash: {
                        onRequestRemoval(item, .trash)
                    },
                    onDelete: {
                        onRequestRemoval(item, .permanentDelete)
                    }
                )
            }
        } else {
            FolderStorageRow(
                item: item,
                parentTotalBytes: parentTotalBytes,
                hasScannedSize: hasScannedSize,
                canRemove: storageSession.canRemove(item),
                isSelected: storageSession.isSelected(item),
                onToggleSelected: { selected in
                    storageSession.setSelected(selected, for: item)
                },
                onOpen: {
                    guard item.isDirectory else { return }
                    Task { await storageSession.openFolder(item.path) }
                },
                onDuplicateScan: {
                    onDuplicateScan(item.path)
                },
                onTrash: {
                    onRequestRemoval(item, .trash)
                },
                onDelete: {
                    onRequestRemoval(item, .permanentDelete)
                }
            )
        }
    }
}

private struct FolderStorageTile: View {
    var item: FolderStorageItem
    var parentTotalBytes: Int64
    var hasScannedSize: Bool
    var canRemove: Bool
    var isSelected: Bool
    var onToggleSelected: (Bool) -> Void
    var onOpen: () -> Void
    var onDuplicateScan: () -> Void
    var onTrash: () -> Void
    var onDelete: () -> Void

    private var share: Double {
        guard hasScannedSize, parentTotalBytes > 0, item.allocatedBytes > 0 else { return 0 }
        return min(max(Double(item.allocatedBytes) / Double(parentTotalBytes), 0), 1)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                Toggle(
                    "",
                    isOn: Binding(
                        get: { isSelected },
                        set: { onToggleSelected($0) }
                    )
                )
                .toggleStyle(.checkbox)
                .labelsHidden()
                .disabled(!canRemove)
                .padding(.top, 2)
                .help(canRemove ? (isSelected ? "取消勾选" : "勾选以批量操作") : "受系统保护或不可直接删除")

                Image(systemName: item.isDirectory ? "folder.fill" : "doc.on.doc")
                    .font(.title2)
                    .foregroundStyle(item.isDirectory ? Color.accentColor : Color.secondary)

                VStack(alignment: .leading, spacing: 2) {
                    Text(item.name)
                        .font(.headline)
                        .lineLimit(1)
                    Text(item.isDirectory ? item.path : "当前目录直接文件")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }

                Spacer(minLength: 4)

                if !item.isAccessible {
                    Image(systemName: "lock.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .help("无访问权限")
                }
            }

            HStack(alignment: .firstTextBaseline) {
                if hasScannedSize {
                    Text(ByteFormat.gigabytes(item.allocatedBytes))
                        .font(.title2.weight(.semibold).monospacedDigit())
                        .foregroundStyle(share >= 0.35 ? .orange : .primary)
                    Spacer()
                    Text(String(format: "%.1f%%", share * 100))
                        .font(.caption.weight(.medium).monospacedDigit())
                        .foregroundStyle(.secondary)
                } else {
                    Text("统计中…")
                        .font(.title3.weight(.medium))
                        .foregroundStyle(.secondary)
                    Spacer()
                }
            }

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.secondary.opacity(0.14))
                    if hasScannedSize {
                        Capsule()
                            .fill(barColor)
                            .frame(width: max(item.allocatedBytes > 0 ? 4 : 0, geo.size.width * share))
                    }
                }
            }
            .frame(height: 6)

            HStack(spacing: 8) {
                if hasScannedSize {
                    Text("\(item.fileCount) 个文件")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                    if item.isDirectory && item.subfolderCount > 0 {
                        Text("· \(item.subfolderCount) 个子目录")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                } else {
                    Text(item.isAccessible ? "可读目录" : "受系统权限保护")
                        .font(.caption2)
                        .foregroundStyle(item.isAccessible ? Color.secondary : Color.orange)
                }
                Spacer()
                if item.isDirectory {
                    Image(systemName: "chevron.right")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
            }
        }
        .padding(14)
        .background(
            isSelected
                ? Color.accentColor.opacity(0.08)
                : Color(nsColor: .controlBackgroundColor),
            in: RoundedRectangle(cornerRadius: 10)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(
                    isSelected
                        ? Color.accentColor
                        : (hasScannedSize && share >= 0.35
                            ? Color.orange.opacity(0.35)
                            : Color.secondary.opacity(0.18)),
                    lineWidth: isSelected ? 1.5 : 1
                )
        )
        .contentShape(RoundedRectangle(cornerRadius: 10))
        .onTapGesture {
            if item.isDirectory {
                onOpen()
            }
        }
        .contextMenu {
            if item.isDirectory {
                Button(hasScannedSize ? "展开此文件夹" : "扫描此文件夹") {
                    onOpen()
                }
                Button("在此目录查重") {
                    onDuplicateScan()
                }
                Button("在 Finder 中显示") {
                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: item.path)])
                }
                if canRemove {
                    Divider()
                    Button("♻️ 移到回收站") {
                        onTrash()
                    }
                    Button("直接删除", role: .destructive) {
                        onDelete()
                    }
                }
            }
        }
    }

    private var barColor: Color {
        if share >= 0.35 {
            return .orange
        }
        if share >= 0.15 {
            return .accentColor
        }
        return .blue.opacity(0.7)
    }
}

private struct FolderStorageRow: View {
    var item: FolderStorageItem
    var parentTotalBytes: Int64
    var hasScannedSize: Bool
    var canRemove: Bool
    var isSelected: Bool
    var onToggleSelected: (Bool) -> Void
    var onOpen: () -> Void
    var onDuplicateScan: () -> Void
    var onTrash: () -> Void
    var onDelete: () -> Void

    private var share: Double {
        guard hasScannedSize, parentTotalBytes > 0, item.allocatedBytes > 0 else { return 0 }
        return min(max(Double(item.allocatedBytes) / Double(parentTotalBytes), 0), 1)
    }

    var body: some View {
        HStack(spacing: 12) {
            Toggle(
                "",
                isOn: Binding(
                    get: { isSelected },
                    set: { onToggleSelected($0) }
                )
            )
            .toggleStyle(.checkbox)
            .labelsHidden()
            .disabled(!canRemove)
            .help(canRemove ? (isSelected ? "取消勾选" : "勾选以批量操作") : "受系统保护或不可直接删除")

            Image(systemName: item.isDirectory ? "folder.fill" : "doc.on.doc")
                .font(.title3)
                .foregroundStyle(item.isDirectory ? Color.accentColor : Color.secondary)
                .frame(width: 22)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(item.name)
                        .font(.body.weight(.medium))
                        .lineLimit(1)

                    if !item.isAccessible {
                        Text("无访问权限")
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(Color.orange.opacity(0.15), in: Capsule())
                            .foregroundStyle(.orange)
                    }

                    Spacer()

                    Text(hasScannedSize ? ByteFormat.gigabytes(item.allocatedBytes) : "统计中…")
                        .font(.body.weight(.semibold).monospacedDigit())
                        .foregroundStyle(hasScannedSize ? .primary : .secondary)

                    if hasScannedSize {
                        Text(String(format: "%.1f%%", share * 100))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .frame(width: 48, alignment: .trailing)
                    }
                }

                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(Color.secondary.opacity(0.14))
                        if hasScannedSize {
                            Capsule()
                                .fill(barColor)
                                .frame(width: max(item.allocatedBytes > 0 ? 4 : 0, geo.size.width * share))
                        }
                    }
                }
                .frame(height: 6)

                HStack(spacing: 12) {
                    if item.isDirectory {
                        Text(item.path)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    Spacer()
                    if hasScannedSize {
                        Text("\(item.fileCount) 个文件")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                        if item.isDirectory && item.subfolderCount > 0 {
                            Text("\(item.subfolderCount) 个子文件夹")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                    }
                }
            }

            if item.isDirectory {
                Button(action: onOpen) {
                    Image(systemName: "arrow.right.circle")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("进入此目录查看更多层级")
            }
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .onTapGesture(count: 2) {
            if item.isDirectory {
                onOpen()
            }
        }
        .contextMenu {
            if item.isDirectory {
                Button("进入此文件夹") {
                    onOpen()
                }
                Button("在此目录查重") {
                    onDuplicateScan()
                }
                Button("在 Finder 中显示") {
                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: item.path)])
                }
                if canRemove {
                    Divider()
                    Button("♻️ 移到回收站") {
                        onTrash()
                    }
                    Button("直接删除", role: .destructive) {
                        onDelete()
                    }
                }
            }
        }
    }

    private var barColor: Color {
        if share >= 0.4 {
            return .orange
        }
        if share >= 0.15 {
            return .accentColor
        }
        return .blue.opacity(0.65)
    }
}

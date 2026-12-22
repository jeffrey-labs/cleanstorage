import CleanStorageCore
import CleanStorageUI
import SwiftUI

struct SidebarView: View {
    @Bindable var session: CleanStorageSession
    @Bindable var storageSession: FolderStorageSession
    @Binding var section: SidebarSection
    var chooseFolder: () -> Void

    var body: some View {
        List(selection: $section) {
            Section("扫描位置") {
                if let path = session.selectedPath {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(URL(fileURLWithPath: path).lastPathComponent)
                            .font(.headline)
                        Text(path)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                            .lineLimit(3)
                    }
                    .padding(.vertical, 4)
                } else {
                    Button("选择文件夹", action: chooseFolder)
                }
            }

            Section("扫描类型") {
                HStack(spacing: 8) {
                    Button("全部") {
                        session.selectAllScanKinds()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(session.isBusy || session.isAllScanKindsSelected)

                    Button("音视频图片") {
                        session.selectOnlyScanKinds(FileKind.mediaKinds)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(session.isBusy || session.isMediaScanKindsSelected)
                }
                .padding(.vertical, 2)

                ForEach(FileKind.allCases, id: \.self) { kind in
                    Toggle(isOn: scanKindBinding(for: kind)) {
                        Label(
                            DisplayText.fileKind(kind),
                            systemImage: DisplayText.fileKindIcon(kind)
                        )
                    }
                    .toggleStyle(.checkbox)
                    .disabled(session.isBusy)
                }

                if session.selectedScanKinds.isEmpty {
                    Text("请至少选择一种文件类型")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }

            Section("结果") {
                ForEach(SidebarSection.allCases) { item in
                    Label {
                        HStack {
                            Text(item.title)
                            Spacer()
                            Text(countText(for: item))
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                    } icon: {
                        Image(systemName: item.systemImage)
                    }
                    .tag(item)
                }
            }

            if let result = session.snapshot?.result {
                Section("统计") {
                    StatRow(title: "已扫描文件", value: "\(result.scannedFileCount)")
                    StatRow(title: "重复组", value: "\(result.groups.count)")
                    StatRow(title: "可释放空间", value: ByteFormat.string(session.selectedReclaimableBytes))
                    if let pending = session.plan?.pending.count {
                        StatRow(title: "待移到废纸篓", value: "\(pending)")
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .navigationSplitViewColumnWidth(min: 240, ideal: 280, max: 340)
        .safeAreaInset(edge: .bottom) {
            VStack(alignment: .leading, spacing: 8) {
                Text(statusText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text("支持移到回收站 ♻️ 或直接删除，操作前均需确认。")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
        }
    }

    private func countText(for section: SidebarSection) -> String {
        if section == .storage {
            if let snapshot = storageSession.snapshot {
                return ByteFormat.gigabytes(snapshot.totalAllocatedBytes)
            }
            if let vol = storageSession.volumeInfo, vol.usedBytes > 0 {
                return ByteFormat.gigabytes(vol.usedBytes)
            }
            return "—"
        }
        guard let result = session.snapshot?.result else {
            return "—"
        }
        switch section {
        case .storage:
            return "—"
        case .duplicates:
            return "\(session.duplicateFileCount)"
        case .analysis:
            return "\(result.scannedFileCount)"
        case .skipped:
            return "\(result.skipped.count + (session.plan?.skipped.count ?? 0))"
        case .dataless:
            return "\(result.dataless.count)"
        }
    }

    private func scanKindBinding(for kind: FileKind) -> Binding<Bool> {
        Binding(
            get: { session.isScanKindSelected(kind) },
            set: { session.setScanKind(kind, selected: $0) }
        )
    }

    private var statusText: String {
        switch session.phase {
        case .idle:
            if session.selectedPath == nil {
                return "先选择文件夹，再开始扫描。"
            }
            if session.selectedScanKinds.isEmpty {
                return "请至少选择一种要扫描的文件类型。"
            }
            return "已选择文件夹，将扫描：\(DisplayText.scanKindsSummary(session.selectedScanKinds))。"
        case .scanning:
            if let progress = session.scanProgress {
                return DisplayText.scanStage(progress.stage)
            }
            return "正在扫描，请稍候…"
        case .results:
            return "扫描完成。勾选重复副本后可移到回收站 ♻️ 或直接删除。"
        case .confirmingTrash:
            return session.pendingRemovalMode == .permanentDelete
                ? "请确认将要直接永久删除的文件。"
                : "请确认将要移到回收站 ♻️ 的文件。"
        case .moving:
            return session.pendingRemovalMode == .permanentDelete
                ? "正在直接删除…"
                : "正在移到回收站…"
        case .finished:
            return session.applyResult?.mode == .permanentDelete
                ? "直接删除完成。"
                : "处理完成。文件可从回收站恢复。"
        }
    }
}

private struct StatRow: View {
    var title: String
    var value: String

    var body: some View {
        HStack {
            Text(title)
            Spacer()
            Text(value)
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
    }
}

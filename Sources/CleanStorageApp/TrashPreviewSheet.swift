import CleanStorageCore
import CleanStorageUI
import SwiftUI

struct TrashPreviewSheet: View {
    @Bindable var session: CleanStorageSession

    private var isPermanentDelete: Bool {
        session.pendingRemovalMode == .permanentDelete
    }

    private var modeBinding: Binding<RemovalMode> {
        Binding(
            get: { session.pendingRemovalMode },
            set: { session.setPendingRemovalMode($0) }
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .center) {
                Text(isPermanentDelete ? "确认直接删除" : "确认移到回收站 ♻️")
                    .font(.title2.weight(.semibold))
                Spacer()
                Picker("处理方式", selection: modeBinding) {
                    Text("♻️ 移到回收站").tag(RemovalMode.trash)
                    Text("直接删除").tag(RemovalMode.permanentDelete)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 220)
                .disabled(session.phase == .moving)
            }

            if isPermanentDelete {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                    Text("警告：直接删除将永久移除以下已勾选的重复副本，不会经过回收站且无法恢复！每组仍会至少保留 1 份，系统保护路径不会删除。")
                        .font(.callout)
                        .foregroundStyle(.red)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.red.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
            } else {
                Text("已勾选的文件将移到回收站 ♻️，每组至少保留 1 份。之后仍可从废纸篓恢复。系统保护路径不会移动。")
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 24) {
                summary(title: isPermanentDelete ? "将永久删除" : "将移到回收站", value: "\(session.plan?.pending.count ?? 0)")
                summary(title: "保留", value: "\(session.plan?.kept.count ?? 0)")
                summary(title: "预计释放", value: ByteFormat.string(session.plan?.reclaimableBytes ?? 0))
            }

            List {
                Section(isPermanentDelete ? "将直接永久删除" : "将移到回收站 ♻️") {
                    ForEach(session.plan?.pending ?? [], id: \.path) { item in
                        previewRow(path: item.path, size: item.allocatedSize)
                    }
                }
                Section("保留") {
                    ForEach(session.plan?.kept ?? [], id: \.path) { item in
                        previewRow(path: item.path, size: item.allocatedSize)
                    }
                }
                if let skipped = session.plan?.skipped, !skipped.isEmpty {
                    Section("跳过") {
                        ForEach(skipped, id: \.path) { item in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.path)
                                Text(DisplayText.skipReason(item.reason))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }

            HStack {
                if session.phase == .moving {
                    ProgressView()
                        .controlSize(.small)
                    Text(isPermanentDelete ? "正在直接删除…" : "正在移到回收站…")
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("取消") {
                    session.cancelTrashPreview()
                }
                .disabled(session.phase == .moving)
                .keyboardShortcut(.cancelAction)

                if isPermanentDelete {
                    Button("确认直接删除", role: .destructive) {
                        Task { await session.confirmTrash() }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.red)
                    .disabled(session.phase == .moving)
                } else {
                    Button("♻️ 移到回收站") {
                        Task { await session.confirmTrash() }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.orange)
                    .disabled(session.phase == .moving)
                    .keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(20)
        .frame(minWidth: 640, minHeight: 480)
        .interactiveDismissDisabled(session.phase == .moving)
    }

    private func summary(title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.title3.monospacedDigit())
        }
    }

    private func previewRow(path: String, size: Int64) -> some View {
        HStack {
            Text(path)
                .textSelection(.enabled)
            Spacer()
            Text(ByteFormat.string(size))
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
    }
}

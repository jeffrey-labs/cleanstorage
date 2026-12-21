import CleanStorageUI
import SwiftUI

struct TrashPreviewSheet: View {
    @Bindable var session: CleanStorageSession

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("确认移到废纸篓")
                .font(.title2.weight(.semibold))
            Text("已勾选的文件将移到废纸篓，每组至少保留 1 份。之后仍可恢复。系统保护路径不会移动。")
                .foregroundStyle(.secondary)

            HStack(spacing: 24) {
                summary(title: "将移走", value: "\(session.plan?.pending.count ?? 0)")
                summary(title: "保留", value: "\(session.plan?.kept.count ?? 0)")
                summary(title: "预计释放", value: ByteFormat.string(session.plan?.reclaimableBytes ?? 0))
            }

            List {
                Section("将移到废纸篓") {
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
                    Text("正在移到废纸篓…")
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("取消") {
                    session.cancelTrashPreview()
                }
                .disabled(session.phase == .moving)
                .keyboardShortcut(.cancelAction)

                Button("移到废纸篓") {
                    Task { await session.confirmTrash() }
                }
                .buttonStyle(.borderedProminent)
                .tint(.orange)
                .disabled(session.phase == .moving)
                .keyboardShortcut(.defaultAction)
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

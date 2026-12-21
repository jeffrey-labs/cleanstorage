import AppKit
import CleanStorageCore
import CleanStorageUI
import SwiftUI

struct FileAnalysisView: View {
    @Bindable var session: CleanStorageSession

    var body: some View {
        let records = session.snapshot?.records ?? []
        if records.isEmpty {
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
                    List(records, id: \.path, selection: selectedPath) { record in
                        HStack {
                            Image(nsImage: NSWorkspace.shared.icon(forFile: record.path))
                                .resizable()
                                .frame(width: 16, height: 16)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(URL(fileURLWithPath: record.path).lastPathComponent)
                                Text(DisplayText.fileKind(FileContentAnalyzer.kind(for: record.path)))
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
                ForEach(session.contentSummary, id: \.kind) { item in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(DisplayText.fileKind(item.kind))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text("\(item.fileCount)")
                            .font(.title3.monospacedDigit())
                        Text(ByteFormat.string(item.totalBytes))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(10)
                    .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 8))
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
            if let image = NSImage(contentsOfFile: path) {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: .infinity, maxHeight: 360)
            } else {
                Text("无法生成图片预览")
                    .foregroundStyle(.secondary)
            }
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

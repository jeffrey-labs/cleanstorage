import AppKit
import CleanStorageUI
import SwiftUI

struct ContentView: View {
    @State private var session = CleanStorageSession()
    @State private var storageSession = FolderStorageSession()
    @State private var section: SidebarSection = .storage

    var body: some View {
        NavigationSplitView {
            SidebarView(
                session: session,
                storageSession: storageSession,
                section: $section,
                chooseFolder: chooseFolder
            )
        } detail: {
            DetailView(
                session: session,
                storageSession: storageSession,
                section: section,
                chooseFolder: chooseFolder,
                openDuplicateScanAt: { path in
                    session.selectPath(path)
                    section = .duplicates
                    Task { await session.scan() }
                }
            )
        }
        .navigationSplitViewStyle(.balanced)
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button("选择文件夹", action: chooseFolder)
                    .disabled(session.isBusy)
                    .keyboardShortcut("o", modifiers: [.command])

                if session.phase == .scanning {
                    Button("取消扫描") {
                        session.cancelScan()
                    }
                } else {
                    Button("开始扫描") {
                        Task { await session.scan() }
                    }
                    .disabled(!session.canScan)
                    .keyboardShortcut("r", modifiers: [.command])
                }

                Button("♻️ 移到回收站") {
                    if section == .storage {
                        storageSession.requestSelectedRemoval(mode: .trash)
                    } else {
                        session.beginTrashPreview(mode: .trash)
                    }
                }
                .disabled(section == .storage ? !storageSession.canRemoveSelected : !session.canTrash)

                Button("直接删除", role: .destructive) {
                    if section == .storage {
                        storageSession.requestSelectedRemoval(mode: .permanentDelete)
                    } else {
                        session.beginTrashPreview(mode: .permanentDelete)
                    }
                }
                .disabled(section == .storage ? !storageSession.canRemoveSelected : !session.canTrash)
            }
        }
        .sheet(isPresented: confirmingTrash) {
            TrashPreviewSheet(session: session)
        }
        .alert("无法完成操作", isPresented: showingError) {
            Button("好", role: .cancel) {
                session.clearError()
            }
        } message: {
            Text(session.errorMessage ?? "")
        }
        .frame(minWidth: 960, minHeight: 640)
        .task {
            let launchedWithPath = await openLaunchPathIfNeeded()
            if !launchedWithPath {
                await storageSession.startInitialScanIfNeeded()
            }
        }
    }

    private func openLaunchPathIfNeeded() async -> Bool {
        guard session.selectedPath == nil else {
            return false
        }
        let arguments = CommandLine.arguments.dropFirst().filter { !$0.hasPrefix("-") }
        guard let path = arguments.first else {
            return false
        }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory), isDirectory.boolValue else {
            return false
        }
        section = .duplicates
        session.selectPath(path)
        await session.scan()
        return true
    }

    private var confirmingTrash: Binding<Bool> {
        Binding(
            get: { session.phase == .confirmingTrash || session.phase == .moving },
            set: { isPresented in
                if !isPresented, session.phase == .confirmingTrash {
                    session.cancelTrashPreview()
                }
            }
        )
    }

    private var showingError: Binding<Bool> {
        Binding(
            get: { session.errorMessage != nil && session.phase != .confirmingTrash },
            set: { isPresented in
                if !isPresented {
                    session.clearError()
                }
            }
        )
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = false
        panel.prompt = "选择"
        panel.message = "选择要扫描重复文件的文件夹"
        if let selectedPath = session.selectedPath {
            panel.directoryURL = URL(fileURLWithPath: selectedPath)
        }
        guard panel.runModal() == .OK, let url = panel.url else {
            return
        }
        session.selectPath(url.path)
    }
}

enum SidebarSection: String, CaseIterable, Identifiable {
    case storage
    case duplicates
    case analysis
    case skipped
    case dataless

    var id: String { rawValue }

    var title: String {
        switch self {
        case .storage:
            return "存储空间 (GB)"
        case .duplicates:
            return "重复文件"
        case .analysis:
            return "文件分析"
        case .skipped:
            return "已跳过"
        case .dataless:
            return "iCloud 占位"
        }
    }

    var systemImage: String {
        switch self {
        case .storage:
            return "internaldrive.fill"
        case .duplicates:
            return "doc.on.doc"
        case .analysis:
            return "doc.text.magnifyingglass"
        case .skipped:
            return "exclamationmark.triangle"
        case .dataless:
            return "icloud"
        }
    }
}

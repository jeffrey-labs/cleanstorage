import CleanStorageCore
import Darwin
import Foundation

@main
enum CleanStorageCLI {
    static func main() {
        let arguments = Array(CommandLine.arguments.dropFirst())
        guard let command = arguments.first else {
            writeError(usage)
            exit(1)
        }

        switch command {
        case "scan":
            runScan(arguments: Array(arguments.dropFirst()))
        case "trash":
            runTrash(arguments: Array(arguments.dropFirst()))
        default:
            writeError(usage)
            exit(1)
        }
    }

    private static let usage = """
    usage: cleanstorage scan <path> [--json]
           cleanstorage trash <path>

    """

    private static func runScan(arguments: [String]) {
        guard arguments.count >= 1 else {
            writeError(usage)
            exit(1)
        }

        let path = arguments[0]
        let extras = Array(arguments.dropFirst())
        let wantsJSON = extras.contains("--json")
        if extras.contains(where: { $0 != "--json" }) {
            writeError(usage)
            exit(1)
        }

        let cancellation = ScanCancellation()
        let signalSource = makeInterruptSource(cancellation)

        do {
            let result = try ScanEngine(cancellation: cancellation).scan(path: path)
            if cancellation.isCancelled {
                exit(2)
            }
            let output = wantsJSON ? try ScanReport.json(result) : ScanReport.text(result)
            print(output)
            _ = signalSource
            exit(0)
        } catch {
            fail(error, action: "scan")
        }
    }

    private static func runTrash(arguments: [String]) {
        guard arguments.count == 1 else {
            writeError(usage)
            exit(1)
        }

        let path = arguments[0]
        let cancellation = ScanCancellation()
        let signalSource = makeInterruptSource(cancellation)

        do {
            let snapshot = try ScanEngine(cancellation: cancellation).scanWithRecords(path: path)
            if cancellation.isCancelled {
                exit(2)
            }

            let plan = TrashPlanner.plan(groups: snapshot.result.groups, records: snapshot.records)
            print(TrashReport.preview(plan))

            if plan.pending.isEmpty {
                _ = signalSource
                exit(0)
            }

            print("确认移到废纸篓？[y/N]")
            let answer = readLine()?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
            guard answer == "y" || answer == "yes" else {
                print("已取消，未移动任何文件")
                exit(0)
            }

            if cancellation.isCancelled {
                exit(2)
            }

            let result = TrashMover(cancellation: cancellation).apply(plan)
            print(TrashReport.result(result))
            if cancellation.isCancelled {
                exit(2)
            }
            _ = signalSource
            exit(0)
        } catch {
            fail(error, action: "trash")
        }
    }

    private static func makeInterruptSource(_ cancellation: ScanCancellation) -> DispatchSourceSignal {
        let signalSource = DispatchSource.makeSignalSource(signal: SIGINT, queue: DispatchQueue.global())
        signal(SIGINT, SIG_IGN)
        signalSource.setEventHandler {
            cancellation.cancel()
        }
        signalSource.resume()
        return signalSource
    }

    private static func fail(_ error: Error, action: String) -> Never {
        switch error {
        case ScanFailure.pathNotFound(let missing):
            writeError("path not found: \(missing)\n")
            exit(1)
        case ScanFailure.invalidInput(let message):
            writeError("\(message)\n")
            exit(1)
        case ScanFailure.interrupted:
            exit(2)
        default:
            writeError("\(action) failed: \(error)\n")
            exit(1)
        }
    }

    static func writeError(_ message: String) {
        FileHandle.standardError.write(Data(message.utf8))
    }
}

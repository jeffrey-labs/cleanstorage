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
    usage: cleanstorage scan <path> [--type <kinds>] [--json]
           cleanstorage trash <path> [--type <kinds>]

      --type <kinds>   按文件类型分类扫描，逗号分隔，可选：
                       image, video, audio, document, archive, other, media, all
                       （也支持中文：图片, 视频, 音频, 文档, 压缩包, 其他, 多媒体, 全部）

    """

    private static func runScan(arguments: [String]) {
        guard arguments.count >= 1 else {
            writeError(usage)
            exit(1)
        }

        let path = arguments[0]
        let extras = Array(arguments.dropFirst())
        let options: CLIOptions
        do {
            options = try parseOptions(extras, allowJSON: true)
        } catch {
            fail(error, action: "scan")
        }

        let cancellation = ScanCancellation()
        let signalSource = makeInterruptSource(cancellation)

        do {
            let result = try ScanEngine(cancellation: cancellation).scan(
                path: path,
                includedKinds: options.includedKinds
            )
            if cancellation.isCancelled {
                exit(2)
            }
            if options.wantsJSON {
                let data = try ScanReport.jsonData(result)
                FileHandle.standardOutput.write(data)
                FileHandle.standardOutput.write(Data([0x0A]))
            } else {
                ScanReport.writeText(result, to: .standardOutput)
            }
            _ = signalSource
            exit(0)
        } catch {
            fail(error, action: "scan")
        }
    }

    private static func runTrash(arguments: [String]) {
        guard arguments.count >= 1 else {
            writeError(usage)
            exit(1)
        }

        let path = arguments[0]
        let extras = Array(arguments.dropFirst())
        let options: CLIOptions
        do {
            options = try parseOptions(extras, allowJSON: false)
        } catch {
            fail(error, action: "trash")
        }

        let cancellation = ScanCancellation()
        let signalSource = makeInterruptSource(cancellation)

        do {
            let snapshot = try ScanEngine(cancellation: cancellation).scanWithRecords(
                path: path,
                includedKinds: options.includedKinds
            )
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

    private struct CLIOptions {
        var wantsJSON: Bool = false
        var includedKinds: Set<FileKind>?
    }

    private static func parseOptions(_ arguments: [String], allowJSON: Bool) throws -> CLIOptions {
        var options = CLIOptions()
        var index = 0
        while index < arguments.count {
            let arg = arguments[index]
            if allowJSON && arg == "--json" {
                options.wantsJSON = true
                index += 1
            } else if arg == "--type" || arg == "--types" {
                guard index + 1 < arguments.count else {
                    throw ScanFailure.invalidInput("参数 \(arg) 缺少类型值（如 image,video,audio）")
                }
                let parsed = try FileKind.parseList(arguments[index + 1])
                options.includedKinds = (options.includedKinds ?? []).union(parsed)
                index += 2
            } else if arg.hasPrefix("--type=") {
                let value = String(arg.dropFirst("--type=".count))
                let parsed = try FileKind.parseList(value)
                options.includedKinds = (options.includedKinds ?? []).union(parsed)
                index += 1
            } else if arg.hasPrefix("--types=") {
                let value = String(arg.dropFirst("--types=".count))
                let parsed = try FileKind.parseList(value)
                options.includedKinds = (options.includedKinds ?? []).union(parsed)
                index += 1
            } else {
                writeError(usage)
                exit(1)
            }
        }
        return options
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

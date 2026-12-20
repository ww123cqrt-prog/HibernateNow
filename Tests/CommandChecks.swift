import Foundation

@main
struct CommandChecks {
    static func main() throws {
        let noisy = try PowerCommand.run("/bin/sh", [
            "-c", "/usr/bin/yes warning | /usr/bin/head -n 50000 >&2; echo done"
        ])
        precondition(noisy.status == 0 && noisy.output == "done")
        let start = ProcessInfo.processInfo.systemUptime
        do {
            _ = try PowerCommand.run("/bin/sleep", ["10"], timeout: 0.2)
            preconditionFailure("A stalled process was not stopped")
        } catch PowerError.commandTimedOut {}
        precondition(ProcessInfo.processInfo.systemUptime - start < 3)
        print("command drainage and timeout checks passed")
    }
}

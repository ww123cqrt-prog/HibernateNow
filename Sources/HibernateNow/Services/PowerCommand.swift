import Foundation

enum PowerCommand {
    // Keep stdout parseable even if pmset emits diagnostics on stderr.
    private final class Stream: @unchecked Sendable {
        let pipe = Pipe()
        private(set) var data = Data()

        func drain(in group: DispatchGroup) {
            pipe.fileHandleForWriting.closeFile()
            DispatchQueue.global().async(group: group) {
                self.data = self.pipe.fileHandleForReading.readDataToEndOfFile()
            }
        }

        // Only read after the dispatch group has completed.
        var text: String {
            String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    static func run(_ path: String, _ arguments: [String], timeout: TimeInterval = 5) throws
        -> (status: Int32, output: String, error: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        process.environment = ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "LANG": "C", "LC_ALL": "C"]
        process.currentDirectoryURL = URL(fileURLWithPath: "/")
        process.standardInput = FileHandle.nullDevice
        let output = Stream(), errors = Stream()
        process.standardOutput = output.pipe
        process.standardError = errors.pipe
        let done = DispatchGroup()
        done.enter()
        process.terminationHandler = { _ in done.leave() }
        try process.run()
        output.drain(in: done)
        errors.drain(in: done)
        if done.wait(timeout: .now() + timeout) == .timedOut {
            if process.isRunning { process.terminate() }
            if done.wait(timeout: .now() + 0.3) == .timedOut, process.isRunning {
                kill(process.processIdentifier, SIGKILL)
            }
            throw PowerError.commandTimedOut
        }
        return (process.terminationStatus, output.text, errors.text)
    }
}

import Foundation

struct PowerSettingsClient {
    func read() throws -> PowerSnapshot {
        do { return try readOnce() }
        catch PowerError.unreadableSettings { return try readOnce() }
    }

    private func readOnce() throws -> PowerSnapshot {
        try PowerSnapshot.parse(
            live: runPMSet(["-g"]),
            custom: runPMSet(["-g", "custom"]),
            source: runPMSet(["-g", "ps"])
        )
    }

    private func runPMSet(_ arguments: [String]) throws -> String {
        let result = try PowerCommand.run("/usr/bin/pmset", arguments)
        guard result.status == 0 else { throw PowerError.commandFailed(result.error) }
        return result.output
    }
}

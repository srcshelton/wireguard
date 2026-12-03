// SPDX-License-Identifier: MIT
import Foundation

@main
private enum AvailabilityTests {
    static func main() throws {
        if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "--write" {
            let log = open_log(CommandLine.arguments[2])!
            write_msg_to_log(log, "TEST", "synthetic entry")
            close_log(log)
            return
        }
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: path) }
        let observer = ActivityLogAvailability()
        observer.start(url: path)
        precondition(!observer.hasEntries && !FileManager.default.fileExists(atPath: path.path))
        try Data([0]).write(to: path)
        precondition(!observer.refresh() && open_log(path.path) == nil)
        let originalBytes = try Data(contentsOf: path)
        precondition(originalBytes == Data([0]))
        try FileManager.default.removeItem(at: path)
        let empty = open_log(path.path)!
        close_log(empty)
        precondition(!observer.refresh(), "An allocated ring contains no records until the first committed write")
        let writer = Process()
        writer.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
        writer.arguments = ["--write", path.path]
        try writer.run()
        writer.waitUntilExit()
        precondition(writer.terminationStatus == 0)
        wait { observer.hasEntries }

        let reader = LogViewHelper(logFilePath: path.path)!
        let other = LogViewHelper(logFilePath: path.path)!
        precondition(fetch(reader)?.last?.message == "[TEST] synthetic entry")
        precondition(fetch(other)?.count == 1 && fetch(other) == nil)
        var cleared = false
        reader.clear { success in precondition(success); cleared = true }
        wait { cleared }
        precondition(fetch(other)?.isEmpty == true && fetch(reader)?.isEmpty == true)
        precondition(!observer.refresh())
        let liveWriter = open_log(path.path)!
        write_msg_to_log(liveWriter, "NET", "new activity")
        close_log(liveWriter)
        precondition(fetch(reader)?.map(\.message) == ["[NET] new activity"])
        precondition(observer.refresh())
        try FileManager.default.removeItem(at: path)
        wait { !observer.hasEntries }
        observer.stop()
        observer.start(url: nil)
        precondition(!observer.refresh())
        print("Live empty, first cross-process write, removal and absent log checks passed.")
    }

    static func fetch(_ reader: LogViewHelper) -> [LogViewHelper.LogEntry]? {
        var done = false
        var snapshot: [LogViewHelper.LogEntry]?
        reader.fetch { snapshot = $0; done = true }
        wait { done }
        return snapshot
    }

    static func wait(until condition: () -> Bool) {
        let deadline = Date(timeIntervalSinceNow: 5)
        while !condition() && Date() < deadline {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
        }
        precondition(condition(), "Settings did not observe the real ring transition")
    }
}

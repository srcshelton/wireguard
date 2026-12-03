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
        precondition(!observer.refresh())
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

        try FileManager.default.removeItem(at: path)
        wait { !observer.hasEntries }
        observer.stop()
        observer.start(url: nil)
        precondition(!observer.refresh())
        print("Live empty, first cross-process write, removal and absent log checks passed.")
    }

    static func wait(until condition: () -> Bool) {
        let deadline = Date(timeIntervalSinceNow: 5)
        while !condition() && Date() < deadline {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
        }
        precondition(condition(), "Settings did not observe the real ring transition")
    }
}

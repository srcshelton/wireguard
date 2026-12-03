// SPDX-License-Identifier: MIT
// Copyright © 2018-2023 WireGuard LLC. All Rights Reserved.

import Foundation

final class LogViewHelper {
    final class LogEntry {
        let timestamp: String
        let message: String

        init(timestamp: String, message: String) {
            self.timestamp = timestamp
            self.message = message
        }

        func text() -> String { timestamp + " " + message }
    }

    private final class Batch {
        var entries = [LogEntry]()
        let formatter: ISO8601DateFormatter

        init(formatter: ISO8601DateFormatter) { self.formatter = formatter }
    }

    private let reader = DispatchQueue(label: "WireGuard.LogReader")
    private let log: OpaquePointer
    private var cursor = log_cursor()
    private var entries = [LogEntry]()
    private let formatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.timeZone = .current
        formatter.formatOptions = [.withFullDate, .withTime, .withColonSeparatorInTime, .withSpaceBetweenDateAndTime, .withFractionalSeconds]
        return formatter
    }()

    init?(logFilePath: String?) {
        guard let logFilePath, let log = open_log(logFilePath) else { return nil }
        self.log = log
    }

    deinit { close_log(log) }

    // A nil snapshot means nothing changed. Each view retains at most the ring's capacity.
    func fetch(completion: @escaping ([LogEntry]?) -> Void) {
        reader.async {
            let batch = Batch(formatter: self.formatter)
            let result = read_log_updates(self.log, &self.cursor, Unmanaged.passUnretained(batch).toOpaque()) { text, time, context in
                guard let text, let context else { return }
                let batch = Unmanaged<Batch>.fromOpaque(context).takeUnretainedValue()
                let date = Date(timeIntervalSince1970: Double(time) / 1_000_000_000)
                batch.entries.append(LogEntry(timestamp: batch.formatter.string(from: date), message: String(cString: text)))
            }
            var snapshot: [LogEntry]?
            if result > 0 {
                self.entries = batch.entries
                snapshot = self.entries
            } else if result == 0 && !batch.entries.isEmpty {
                self.entries.append(contentsOf: batch.entries)
                if self.entries.count > Int(LOG_CAPACITY) { self.entries.removeFirst(self.entries.count - Int(LOG_CAPACITY)) }
                snapshot = self.entries
            }
            DispatchQueue.main.async { [snapshot] in completion(snapshot) }
        }
    }

    func clear(completion: @escaping (Bool) -> Void) {
        reader.async {
            let cleared = clear_log(self.log) == 0
            DispatchQueue.main.async { completion(cleared) }
        }
    }
}

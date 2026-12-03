// SPDX-License-Identifier: MIT
import Combine
import Foundation

/// The app and packet tunnel provider write independently into the same memory-mapped ring.
final class ActivityLogAvailability: ObservableObject {
    @Published private(set) var hasEntries = false
    private var url: URL?
    private var timer: Timer?
    private var ticks = 0

    func start(url: URL?) {
        self.url = url
        refresh()
        guard url != nil, timer == nil else { return }
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            guard let self else { return }
            ticks = (ticks + 1) % 5
            refresh(scanWrappedCursor: hasEntries || ticks == 0)
        }
        timer.tolerance = 0.2
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    @discardableResult
    func refresh(scanWrappedCursor: Bool = true) -> Bool {
        let available = url.map { probe_log_entries($0.path, scanWrappedCursor) } ?? false
        if hasEntries != available { hasEntries = available }
        return available
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        url = nil
    }

    deinit { timer?.invalidate() }
}

import Foundation

/// An app that isn't ready when its window shows up, like a game that is still loading, may never report that window
/// again. WindowServer knows every window. So apps with windows that AeroSpace doesn't manage are asked again, less
/// and less often: some windows can never be managed
struct Retries {
    static let most = 8  // In about half a minute
    private var counts: [WindowID: Int] = [:]
    /// Apps that didn't answer in time
    fileprivate var hanging: Set<pid_t> = []
    fileprivate var isWaiting = false

    /// nil if there's nothing left to try
    mutating func delay(for unmanaged: some Collection<WindowID>) -> Duration? {
        counts = counts.filter { unmanaged.contains($0.key) }
        guard let fewest = unmanaged.map({ counts[$0, default: 0] }).min(), fewest < Self.most else { return nil }
        return min(.milliseconds(250) * (1 << fewest), .seconds(8))
    }

    /// The windows whose apps are worth another try
    mutating func next(of unmanaged: some Collection<WindowID>) -> [WindowID] {
        let windows = unmanaged.filter { counts[$0, default: 0] < Self.most }
        for window in windows { counts[window, default: 0] += 1 }
        return windows
    }
}

extension WindowManager {
    func retryLater(_ hanging: Set<pid_t>) {
        retries.hanging.formUnion(hanging)
        let delay = retries.hanging.isEmpty ? retries.delay(for: unmanagedWindows().keys) : .seconds(1)
        guard let delay, !retries.isWaiting else { return }
        retries.isWaiting = true
        Task {
            try? await Task.sleep(for: delay)
            retries.isWaiting = false
            let unmanaged = unmanagedWindows()
            refresh(.apps(retries.hanging.union(retries.next(of: unmanaged.keys).compactMap { unmanaged[$0] })))
            retries.hanging = []
        }
    }

    private func unmanagedWindows() -> [WindowID: pid_t] {
        let unknown = (desktop.windowsOnScreen() ?? []).filter {
            $0.level == 0 && windows[$0.id] == nil && $0.pid != getpid()
        }
        return Dictionary(unknown.filter { desktop.isRegularApp($0.pid) }.map { ($0.id, $0.pid) }) { first, _ in first }
    }
}

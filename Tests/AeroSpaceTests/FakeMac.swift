import CoreGraphics

@testable import AeroSpace

/// A Mac for the tests. Its apps do what they're told at once, unless a test says otherwise
final class FakeMac: Desktop {
    var monitors = [
        Monitor(
            frame: CGRect(x: 0, y: 0, width: 1920, height: 1080), visible: CGRect(x: 0, y: 30, width: 1920, height: 1050))
    ]
    var frontmostApp: pid_t?
    var mouse = CGPoint.zero
    var isMouseDown = false
    var isLocked = false
    var apps: [pid_t: FakeApp] = [:]
    /// Front to back
    var stack: [WindowID] = []
    /// Windows that were just closed. WindowServer has them for a moment longer
    var fading: [WindowID: WindowServer.Window] = [:]

    func launch(_ name: String) -> FakeApp {
        let app = FakeApp(self, pid_t(apps.count + 100), name)
        apps[app.pid] = app
        return app
    }

    /// Command-Q, and then macOS picks another app
    func quit(_ app: FakeApp, activates next: FakeApp? = nil) {
        apps[app.pid] = nil
        stack.removeAll { app.content[$0] != nil }
        app.content = [:]
        frontmostApp = next?.pid
        if let window = next?.focused { stack = [window] + stack.filter { $0 != window } }
    }

    func windowsOnScreen() -> [WindowServer.Window]? {
        stack.compactMap { windows([$0])?[$0] }.filter { window in monitors.contains { $0.frame.intersects(window.frame) } }
    }

    func windows(_ ids: some Sequence<WindowID>) -> [WindowID: WindowServer.Window]? {
        var found: [WindowID: WindowServer.Window] = [:]
        for app in apps.values {
            for id in ids {
                if let window = app.content[id] {
                    found[id] = .init(id: id, pid: app.pid, level: window.traits.level ?? 0, frame: window.frame)
                }
            }
        }
        return found.merging(fading.filter { ids.contains($0.key) }) { window, _ in window }
    }

    func regularApps() async -> Set<pid_t> { Set(apps.keys) }
    func isRegularApp(_ pid: pid_t) -> Bool { apps[pid] != nil }
    func isRunning(_ pid: pid_t) -> Bool { apps[pid] != nil }
    func open(_ pid: pid_t) async -> (any App)? { apps[pid] }
}

final class FakeApp: App {
    struct Window {
        var frame: CGRect
        var traits: WindowTraits
        var isMinimized = false
        var isNativeFullscreen = false
    }

    private let mac: FakeMac
    let pid: pid_t
    let name: String
    var bundleId: String? { "test.\(name)" }
    var isRunning: Bool { mac.apps[pid] != nil }
    var isHidden = false
    var focused: WindowID?
    var content: [WindowID: Window] = [:]
    /// Accessibility doesn't see them, but WindowServer does
    var unseen: Set<WindowID> = []
    var isHanging = false
    /// Accessibility has given up on the app
    var isSilent = false
    /// The app moves its windows this much later than it's told to
    var delay: Duration?
    private(set) var requests: [(window: WindowID, frame: FrameRequest)] = []
    private var pending: [WindowID: Task<Void, Never>] = [:]

    init(_ mac: FakeMac, _ pid: pid_t, _ name: String) {
        self.mac = mac
        self.pid = pid
        self.name = name
    }

    /// With the keyboard, like most new windows
    func open(
        _ id: WindowID, _ frame: CGRect = CGRect(x: 100, y: 100, width: 600, height: 400), _ kind: WindowKind = .window,
        focus: Bool = true
    ) {
        var traits = WindowTraits(level: 0, subrole: "AXStandardWindow", closeButton: .enabled, fullscreenButton: .enabled)
        if kind == .dialog { traits.fullscreenButton = nil }
        if kind == .popup { traits = WindowTraits(level: 0, subrole: "AXUnknown") }
        content[id] = Window(frame: frame, traits: traits)
        if focus { self.focus(id) } else { mac.stack.append(id) }
    }

    /// The user closes it, and the app has the keyboard in another of its windows then
    func shut(_ id: WindowID, fades: Bool = false) {
        if fades { mac.fading[id] = mac.windows([id])?[id] }
        content[id] = nil
        mac.stack.removeAll { $0 == id }
        if focused == id { focused = content.keys.first }
    }

    private func answer<T>(_ value: T) async throws -> T {
        if isSilent { throw NoAnswer() }
        while isHanging { try await Task.sleep(for: .milliseconds(1)) }
        try Task.checkCancellation()
        return value
    }

    func focusedWindow() async throws -> WindowID? { try await answer(focused.flatMap { unseen.contains($0) ? nil : $0 }) }
    func windows(keepsMissing: Bool) async throws -> Set<WindowID> {
        try await answer(Set(content.keys).subtracting(unseen))
    }
    func exists(_ window: WindowID) async throws -> Bool { try await answer(content[window] != nil) }
    func traits(of window: WindowID) async throws -> WindowTraits? {
        var traits = content[window]?.traits
        traits?.isNativeFullscreen = content[window]?.isNativeFullscreen
        traits?.isMinimized = content[window]?.isMinimized
        return try await answer(traits)
    }
    func isMinimized(_ window: WindowID) async throws -> Bool { try await answer(content[window]?.isMinimized == true) }
    func isNativeFullscreen(_ window: WindowID) async throws -> Bool {
        try await answer(content[window]?.isNativeFullscreen == true)
    }

    func setFrame(_ frame: FrameRequest, of window: WindowID, screens: [CGRect]) {
        let frame = frame.onWholePoints
        pending[window]?.cancel()
        pending[window] = nil
        if frame.without(unchangedFrom: content[window]?.frame).isEmpty { return }
        requests.append((window, frame))
        guard let delay else { return take(frame, window) }
        pending[window] = Task {
            try? await Task.sleep(for: delay)
            if Task.isCancelled { return }
            pending[window] = nil
            take(frame, window)
        }
    }

    private func take(_ frame: FrameRequest, _ window: WindowID) {
        if let origin = frame.origin { content[window]?.frame.origin = origin }
        if let size = frame.size { content[window]?.frame.size = size }
        // macOS keeps the title bar in reach
        if let top = content[window]?.frame.minY {
            content[window]?.frame.origin.y = min(top, mac.monitors.map(\.frame.maxY).max()! - 32)
        }
    }

    func hasPendingFrame(_ window: WindowID) -> Bool { pending[window] != nil }

    /// The user clicks on it, or AeroSpace gives it the keyboard
    @discardableResult
    func focus(_ window: WindowID) -> AppThread.Job {
        focused = window
        isHidden = false
        mac.frontmostApp = pid
        mac.stack = [window] + mac.stack.filter { $0 != window }
        return AppThread.Job()
    }

    var justMoved: Set<WindowID> = []
    func wasJustMoved(_ window: WindowID) -> Bool { justMoved.contains(window) }

    func close(_ window: WindowID) { shut(window) }
    func stop() {}
    func finish(before deadline: DispatchTime) {}
}

extension WindowManager {
    /// Commands like in the config, and everything that comes after them
    func type(_ commands: String...) async throws {
        run(try commands.map { text throws(ConfigError) in try Command(text) })
        await settle()
    }

    /// Something has happened to an app, or to all of them
    func notice(_ apps: FakeApp...) async {
        refresh(apps.isEmpty ? .all : .apps(Set(apps.map(\.pid))))
        await settle()
    }

    func settle() async {
        await finishRefreshes()
        await parking?.value
    }
}

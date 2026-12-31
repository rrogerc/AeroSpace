import AppKit
import Synchronization

/// An app that AeroSpace manages the windows of. The tests have apps of their own.
///
/// What `throws` asks the app and waits for it. It throws if the app doesn't answer, or if a command came meanwhile. The
/// rest only sends a request
protocol App: AnyObject, Sendable {
    var pid: pid_t { get }
    var name: String { get }
    var bundleId: String? { get }
    var isRunning: Bool { get }
    /// With "Hide" in its menu
    var isHidden: Bool { get }

    /// The window that has the keyboard when the app is in front. nil if AeroSpace can't manage it
    func focusedWindow() async throws -> WindowID?
    /// `keepsMissing`: windows that the app doesn't list aren't gone
    func windows(keepsMissing: Bool) async throws -> Set<WindowID>
    /// The app knows better than WindowServer, which still has a closed window for a quarter of a second
    func exists(_ window: WindowID) async throws -> Bool
    /// nil if the window is gone
    func traits(of window: WindowID) async throws -> WindowTraits?
    func isMinimized(_ window: WindowID) async throws -> Bool
    /// With the green button, on a desktop of its own
    func isNativeFullscreen(_ window: WindowID) async throws -> Bool

    func setFrame(_ frame: FrameRequest, of window: WindowID, screens: [CGRect])
    /// The app hasn't answered the last frame request yet
    func hasPendingFrame(_ window: WindowID) -> Bool
    /// A moment ago, by `setFrame`. So its notifications don't mean that the user moves it
    func wasJustMoved(_ window: WindowID) -> Bool
    func focus(_ window: WindowID) -> AppThread.Job
    func close(_ window: WindowID)
    func stop()
    /// Waits until the frames have arrived, but not for an app that hangs
    func finish(before deadline: DispatchTime)
}

final class RunningApp: App {
    private let process: NSRunningApplication
    private let thread: AppThread
    private var frames: [WindowID: AppThread.Job] = [:]
    private let moves = Moves()

    let pid: pid_t
    let bundleId: String?
    private(set) lazy var name = process.localizedName ?? bundleId ?? "pid \(pid)"
    var isRunning: Bool { !process.isTerminated }
    var isHidden: Bool { process.isHidden }

    /// nil if the app isn't ready
    static func start(_ process: NSRunningApplication) async -> RunningApp? {
        await AppThread.start(for: process.processIdentifier).map { RunningApp(process, $0) }
    }

    private init(_ process: NSRunningApplication, _ thread: AppThread) {
        self.process = process
        self.thread = thread
        pid = process.processIdentifier
        bundleId = process.bundleIdentifier
    }

    // MARK: - Questions

    func focusedWindow() async throws -> WindowID? { try await thread.ask { try $0.focusedWindow() } }

    func windows(keepsMissing: Bool) async throws -> Set<WindowID> {
        let windows = try await thread.ask { try $0.updateWindows(keepsMissing: keepsMissing) }
        frames = frames.filter { windows.contains($0.key) }
        return windows
    }

    func exists(_ window: WindowID) async throws -> Bool { try await thread.ask { try $0.exists(window) } }

    func traits(of window: WindowID) async throws -> WindowTraits? {
        guard var traits = try await thread.ask({ try $0.traits(of: window) }) else { return nil }
        traits.bundleId = bundleId
        traits.isRegularApp = process.activationPolicy == .regular
        traits.level = WindowServer.windows([window])?[window]?.level
        return traits
    }

    func isMinimized(_ window: WindowID) async throws -> Bool {
        try await thread.ask { try $0.windows[window]?.value(kAXMinimizedAttribute) } ?? false
    }

    func isNativeFullscreen(_ window: WindowID) async throws -> Bool {
        try await thread.ask { try $0.windows[window]?.value("AXFullScreen") } ?? false
    }

    // MARK: - Requests

    func setFrame(_ frame: FrameRequest, of window: WindowID, screens: [CGRect]) {
        frames[window]?.cancel()
        let frame = frame.onWholePoints
        frames[window] = thread.submit(isPartOfBatch: true) { [moves] app, job in
            guard let element = app.windows[window] else { return }
            // Asked now and not before: the app has answered the requests before this one, and the user may have
            // dragged the window. Hiding a window only moves it, and doesn't wait for WindowServer
            let current = frame.size == nil ? nil : WindowServer.frame(of: window)
            let request = frame.without(unchangedFrom: current)
            if request.isEmpty { return }
            app.animations.suppress()
            var steps = request.steps(
                from: current, screens: screens,
                // WindowServer has a new frame a frame or two after the app has answered. Six are more than any app took
                isSettled: !moves.has(window, within: .milliseconds(100)),
                answersAtOnce: app.pace.answersAtOnce()
            )
            // A detour must start from where the window really is. WindowServer can be half a second behind, when it
            // waits for a transaction that Zen didn't finish. An app that takes a frame to answer isn't asked
            if request.isDetour(steps), app.pace.answersAtOnce(), let current, let position = element.position,
                (position - current.origin).length >= 1
            {
                steps = request.steps(from: current, screens: screens, isSettled: false)
            }
            var isMoveAfterMove = false
            for step in steps {
                if job.isCancelled { return }
                switch step {
                case .move(let position):
                    let start = ContinuousClock.now
                    element.move(to: position)
                    if isMoveAfterMove { app.pace.sawMoveAfterMove(answeredAfter: .now - start) }
                    isMoveAfterMove = true
                case .resize(let size):
                    element.resize(to: size)
                    isMoveAfterMove = false
                }
                moves.note(window)
            }
        }
    }

    func hasPendingFrame(_ window: WindowID) -> Bool { frames[window]?.isPending == true }

    func wasJustMoved(_ window: WindowID) -> Bool { moves.has(window, within: .milliseconds(250)) }

    /// After the frames that the app was asked for before, so the window is on screen when it gets the keyboard
    func focus(_ window: WindowID) -> AppThread.Job {
        thread.submit(isPartOfBatch: true) { [pid] app, job in
            guard let element = app.windows[window] else { return }
            if PrivateAPI.focus(window, of: pid) {
                if job.isCancelled || element.perform(kAXRaiseAction) { return }
            }
            // The public way, if something of it didn't work
            if !job.isCancelled { element.set(kAXMainAttribute, kCFBooleanTrue) }
            if !job.isCancelled { element.perform(kAXRaiseAction) }
            if !job.isCancelled { app.element.set(kAXFrontmostAttribute, kCFBooleanTrue) }
        }
    }

    func close(_ window: WindowID) {
        frames[window]?.cancel()
        thread.submit { app, _ in
            let button: AXUIElement? = try? app.windows[window]?.value(kAXCloseButtonAttribute)
            button?.perform(kAXPressAction)
        }
    }

    func stop() {
        for frame in frames.values { frame.cancel() }
        thread.stop()
    }

    func finish(before deadline: DispatchTime) {
        let finished = DispatchSemaphore(value: 0)
        thread.submit { app, _ in
            app.animations.restore()
            finished.signal()
        }
        _ = finished.wait(timeout: deadline)
    }
}

/// When AeroSpace has moved a window the last time. For the main thread and the thread of the app
private nonisolated final class Moves: Sendable {
    private let times = Mutex<[WindowID: ContinuousClock.Instant]>([:])

    func note(_ window: WindowID) { times.withLock { $0[window] = .now } }

    func has(_ window: WindowID, within time: Duration) -> Bool {
        times.withLock { $0[window].map { .now - $0 < time } == true }
    }
}

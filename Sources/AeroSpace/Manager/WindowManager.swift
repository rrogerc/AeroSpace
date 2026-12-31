import Foundation
import os

/// Makes the real windows follow the `World`, and tells the `World` what apps and the user did.
///
/// Two things change the world, and never at the same time:
/// - Commands (`perform`): a hotkey, the menu, the command line, the mouse. They don't ask an app anything if they can
///   help it, and run within milliseconds.
/// - Refreshes (`refresh`), when an app or macOS reports something. They ask apps, which takes as long as it takes. A
///   command interrupts a refresh, and the refresh starts over after it.
final class WindowManager {
    static var shared = WindowManager(desktop: MacDesktop())

    var world: World
    var windows: [WindowID: Window] = [:]
    var config = Config()
    var mode = "main" { didSet { updateHotkeys() } }
    private(set) var configError: ConfigError?
    /// Until the first look at the windows that were there before AeroSpace
    var isStarting = true
    /// For the menu bar, and whatever else shows the world
    var onChange: () -> Void = {}

    let desktop: any Desktop
    private var apps: [pid_t: any App] = [:]
    private var starting: [pid_t: Task<(any App)?, Never>] = [:]

    // The window that has the keyboard, and the front app, as far as macOS has told. The focus of the world can be ahead
    // of them: an app takes a moment to react
    var keyWindow: WindowID?
    var frontApp: pid_t?
    /// When the focused window was closed, minimized, or hidden
    var focusedWindowLeft: ContinuousClock.Instant?
    /// The app that was in front before, unless it was hidden there. Then nobody has switched to another one: macOS has
    /// picked it
    var switchedFrom: pid_t?
    /// When AeroSpace gave the keyboard to a window, until macOS says that the window has it
    var given: [WindowID: ContinuousClock.Instant] = [:]
    var focusing: AppThread.Job?
    /// The window that had the focus when macOS gave the keyboard to another workspace
    var followed: (from: WindowID?, at: ContinuousClock.Instant)?

    /// The window that follows the mouse. It gets its frame when it's dropped
    var dragged: WindowID?
    var isDragWaiting = false

    /// Windows on their way back on screen, and until when it's worth to wait for them
    var arriving: [WindowID: ContinuousClock.Instant] = [:]
    var parking: Task<Void, Never>?

    /// The world before windows left. The ones that come back get their old tiles, unless a command has changed the
    /// layout since then: a minimized window, a hidden app, or all windows after the screen was locked, when
    /// accessibility doesn't see any. A restart of AeroSpace looks the same: see `SavedWorld`
    var backup: World?

    private var commands: [(needsFocus: Bool, run: () -> Void)] = []
    private var performing: Task<Void, Never>?
    private var wanted = Scope.apps([])
    private var refreshing: (scope: Scope, task: Task<Void, Never>)?
    var retries = Retries()

    static let signposter = OSSignposter(subsystem: "bobko.aerospace", category: .pointsOfInterest)

    init(desktop: any Desktop) {
        self.desktop = desktop
        world = World(monitors: desktop.monitors)
    }

    /// Finds the windows that are there already. `saved` says where they were before a restart of AeroSpace
    func start(from saved: World? = nil) async {
        if let saved {
            backup = saved
            world.showWorkspaces(of: saved)
        }
        try? await look(at: .all)
        isStarting = false
    }

    // MARK: - Commands

    /// Runs right away, or after the commands that are waiting. The windows move once all of them are through, so
    /// several quick workspace switches only show the last workspace.
    ///
    /// `needsFocus`: the command works on the window that has the keyboard
    func perform(needsFocus: Bool = true, _ command: @escaping () -> Void) {
        commands.append((needsFocus, command))
        if performing != nil { return }
        interruptRefresh()
        performing = Task {
            let interval = Self.signposter.beginInterval("commands")
            defer { Self.signposter.endInterval("commands", interval) }
            await syncFocus()
            let before = world
            while !commands.isEmpty { commands.removeFirst().run() }
            performing = nil
            apply(changesSince: before)
        }
    }

    /// Learns of a focus change that nobody has told yet: a click on another window right before the command.
    ///
    /// An app that is busy doesn't hold up the command. A workspace switch doesn't depend on the answer, so it waits
    /// even less
    private func syncFocus() async {
        if isFocusUnchanged { return }
        let patience: Duration = commands.contains(where: \.needsFocus) ? .milliseconds(500) : .milliseconds(30)
        _ = try? await within(patience) { try await self.updateFocus() }
    }

    private func apply(changesSince before: World) {
        if !world.isArranged(like: before) { backup = nil }
        layout()
        if world.focusedWindow != before.focusedWindow { giveKeyboard(to: world.focusedWindow) }
        moveMouse(from: before)
        onChange()
        let shown = [before.focused, world.focused].flatMap { world.workspaces[$0]?.windows ?? [] }
        refresh(.apps(Set(shown.compactMap { windows[$0]?.app.pid })))
    }

    func reloadConfig() {
        do {
            config = try Config.load()
            configError = nil
            world.gap = config.gap
            mode = "main"
        } catch {
            configError = error  // The old config stays
        }
    }

    private func updateHotkeys() { Keyboard.shared.hotkeys = Set((config.modes[mode] ?? [:]).keys) }

    /// Until the commands are through
    func finishCommands() async { while let performing { await performing.value } }

    // MARK: - Refreshes

    /// The apps that something happened to
    enum Scope: Equatable {
        case all
        case apps(Set<pid_t>)

        func union(_ other: Scope) -> Scope {
            if case (.apps(let a), .apps(let b)) = (self, other) { .apps(a.union(b)) } else { .all }
        }
    }

    /// Soon, together with whatever else is reported until then. A new window doesn't wait: until AeroSpace finds it,
    /// it's where its app has put it
    func refresh(_ scope: Scope, atOnce: Bool = false) {
        wanted = wanted.union(scope)
        // A refresh that is already looking starts over with the new scope. It could be waiting for an app that hangs
        if atOnce || refreshing.map({ $0.scope != .apps([]) }) == true { interruptRefresh() }
        startRefresh(after: atOnce ? .zero : .milliseconds(30))  // Apps report everything in several notifications
    }

    private func startRefresh(after delay: Duration = .milliseconds(30)) {
        if performing != nil || refreshing != nil || wanted == .apps([]) { return }
        let task = Task {
            if delay > .zero { try? await Task.sleep(for: delay) }
            if Task.isCancelled { return }
            let scope = wanted
            refreshing?.scope = scope
            wanted = .apps([])
            try? await look(at: scope)
            if Task.isCancelled { return }  // `interruptRefresh` has taken over
            refreshing = nil
            startRefresh()
        }
        refreshing = (.apps([]), task)  // Nothing is being looked at until the wait is over
    }

    private func interruptRefresh() {
        guard let (scope, task) = refreshing else { return }
        task.cancel()
        refreshing = nil
        wanted = wanted.union(scope)
    }

    /// Until nothing is left to do
    func finishRefreshes() async {
        await finishCommands()
        while let task = refreshing?.task { await task.value }
    }

    /// Finds out what has changed in these apps, and in the front one
    func look(at scope: Scope) async throws {
        let interval = Self.signposter.beginInterval("refresh")
        defer { Self.signposter.endInterval("refresh", interval) }

        world.update(monitors: desktop.monitors)
        for (pid, app) in apps where !app.isRunning {
            apps[pid] = nil
            app.stop()
            for (id, window) in windows where window.app.pid == pid { died(id) }
        }
        var pids: Set<pid_t> =
            switch scope {
            case .all: await desktop.regularApps().union(apps.keys)
            // Other apps count too once one of their windows had the keyboard, like "About This Mac"
            case .apps(let pids): pids.filter { apps[$0] != nil || desktop.isRegularApp($0) }
            }
        if let front = desktop.frontmostApp { pids.insert(front) }

        // All at the same time, so an app that hangs doesn't hold up the others
        let looks = pids.map { pid in Task { try await within(.seconds(2)) { try await self.look(at: pid) } } }
        var hanging: Set<pid_t> = []
        try await withTaskCancellationHandler {
            for (pid, look) in zip(pids, looks) where try await look.value == nil { hanging.insert(pid) }
        } onCancel: {
            for look in looks { look.cancel() }
        }
        try Task.checkCancellation()

        layout()
        onChange()
        retryLater(hanging)
    }

    /// After every question to the app, it throws if a command came meanwhile. So it never works on an old world
    private func look(at pid: pid_t) async throws {
        var before = world
        func showChanges() {
            if world == before { return }
            layout()
            moveMouse(from: before)
            before = world
        }
        if pid == desktop.frontmostApp {
            try await updateFocus()
            showChanges()  // Somebody switched to another app: its workspace doesn't wait for the rest
        }
        guard let app = await app(pid) else { return }
        // Accessibility doesn't see any window while the screen is locked
        let found = try await app.windows(keepsMissing: desktop.isLocked)
        for (id, window) in windows where window.app === app && !found.contains(id) { died(id) }
        for id in found.sorted() { try await adopt(id, of: app) }
        showChanges()
        for (id, window) in windows where window.app === app { try await updateState(of: window, id) }
        showChanges()
    }

    func app(_ pid: pid_t) async -> (any App)? {
        if let app = apps[pid] { return app }
        let task = starting[pid] ?? Task { await desktop.open(pid) }
        starting[pid] = task
        let app = await task.value
        if starting.removeValue(forKey: pid) != nil { apps[pid] = app }
        return apps[pid]
    }
}

/// nil if the work takes longer. It goes on by itself then: a request that an app is busy with can't be taken back
func within<T: Sendable>(_ patience: Duration, _ work: @escaping () async throws -> T) async throws -> T? {
    let (answers, answer) = AsyncStream.makeStream(of: T?.self)
    let working = Task { answer.yield(try? await work()) }
    let timer = Task {
        // The default tolerance is a part of the duration: too much for a wait that somebody looks at
        try await Task.sleep(for: patience, tolerance: .zero)
        answer.yield(nil)
    }
    defer {
        working.cancel()
        timer.cancel()
    }
    for await first in answers {
        try Task.checkCancellation()
        return first
    }
    throw CancellationError()
}

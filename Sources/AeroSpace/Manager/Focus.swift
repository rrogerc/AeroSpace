import CoreGraphics

extension WindowManager {
    /// WindowServer can tell that the keyboard is still where it was, without asking the app: the front app is the
    /// same, and so is its front window. Or it shows no window at all, because its workspace is hidden
    var isFocusUnchanged: Bool {
        guard desktop.frontmostApp == frontApp, let frontApp, let windows = desktop.windowsOnScreen() else { return false }
        guard let front = windows.first(where: { $0.pid == frontApp }) else { return true }
        return front.id == keyWindow && front.level == 0
    }

    /// Asks the front app which of its windows has the keyboard, and follows it there
    func updateFocus() async throws {
        if desktop.isLocked { return }  // The world waits behind the lock screen
        guard let pid = desktop.frontmostApp, let app = await app(pid), let window = try await app.focusedWindow() else {
            return follow(nil)
        }
        try await adopt(window, of: app)
        let isElsewhere = world.workspace(of: window).map { $0 != world.focused } == true
        follow(window, afterDeparture: isElsewhere ? try await noticeDeparture() : false)
    }

    /// When the focused window is closed, minimized or hidden, its app or macOS gives the keyboard to another one,
    /// wherever that is. The app of the window knows first whether that has happened: WindowServer still has a closed
    /// window for a quarter of a second
    private func noticeDeparture() async throws -> Bool {
        guard let focused = world.focusedWindow, let app = windows[focused]?.app else { return false }
        let last = focusedWindowLeft
        _ = try await within(.milliseconds(50)) { [self] in
            if try await !app.exists(focused) { return died(focused) }
            // An app is hidden with all of its windows, and none of them gets the keyboard
            for (id, window) in windows where window.app === app && (id == focused || app.isHidden) {
                try await updateState(of: window, id)
            }
        }
        return focusedWindowLeft != last
    }

    /// nil takes back what the last window was asked for, if that hasn't happened yet
    func giveKeyboard(to id: WindowID?) {
        focusing?.cancel()
        focusing = id.flatMap { windows[$0]?.app.focus($0) }
        if let id { given[id] = .now }
    }

    /// The keyboard has gone to this window: the world follows, unless nobody asked for that
    func follow(_ window: WindowID?, afterDeparture: Bool = false) {
        if let window, windows[window]?.isPopup == true { return }
        defer {
            keyWindow = window
            frontApp = desktop.frontmostApp
        }
        guard let window else { return }
        // A slow app can come to the front after the next command, and following it would undo that command
        let isLate = given.removeValue(forKey: window).map { .now - $0 < .seconds(2) } == true
        if window == keyWindow { return }
        defer { focusedWindowLeft = nil }
        if let workspace = world.workspace(of: window), workspace != world.focused {
            let isUnasked =
                world.isShown(workspace)
                ? afterDeparture && world.focusedWindow != nil : isLate || isMacOSFallback(to: window)
            // Otherwise, the keyboard would stay in a window that nobody sees
            if isUnasked { return giveKeyboard(to: world.focusedWindow) }
            followed = (world.focusedWindow, .now)
        }
        world.focus(window)
    }

    /// When the window with the keyboard goes away, or its app quits, macOS picks another app. Following that one to a
    /// hidden workspace would be a switch that nobody asked for
    private func isMacOSFallback(to window: WindowID) -> Bool {
        if let focusedWindowLeft, .now - focusedWindowLeft < .seconds(1) { return true }
        // Its app is quitting, and doesn't answer anymore. WindowServer knows better
        if let focused = world.focusedWindow, let known = desktop.windows([focused]), known[focused] == nil {
            died(focused)
            return true
        }
        // Or it was a window that AeroSpace never got to know, like the one of a game that was still loading
        if let frontApp, frontApp != windows[window]?.app.pid, !desktop.isRunning(frontApp) { return true }
        return false
    }

    /// The mouse goes with the keyboard to another monitor, unless it's there already
    func moveMouse(from before: World) {
        let monitor = world.monitor(of: world.focused).frame
        if monitor != before.monitor(of: before.focused).frame && !monitor.contains(desktop.mouse) {
            desktop.mouse = monitor.center
        }
    }
}

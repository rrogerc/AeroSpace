import CoreGraphics

/// What the `World` doesn't know about a window
final class Window {
    /// Where macOS has put the window, away from its tile
    enum State { case minimized, fullscreen, hidden }

    let app: any App
    /// Not a window for the user, see `WindowKind`. Such a window isn't part of the world
    var isPopup = false
    /// It doesn't get a tile
    var floats: Bool
    var state: State?
    /// The workspace of a window whose app is hidden
    var home: String?
    /// The size without a tile
    var floatingSize: CGSize?

    /// It's in the corner of its monitor, because its workspace is hidden
    var isParked = false
    /// Where a floating window was before that, as a share of the monitor
    var position = CGPoint.zero

    init(app: any App, floats: Bool) {
        self.app = app
        self.floats = floats
    }
}

// MARK: - Windows that come and go

extension WindowManager {
    func adopt(_ id: WindowID, of app: any App) async throws {
        if windows[id] != nil { return }
        guard let traits = try await app.traits(of: id), windows[id] == nil else { return }
        // Such a window says that it's a dialog, whatever it is. There's time until it comes back
        if traits.isMinimized == true || app.isHidden { return }
        let kind = traits.kind
        let window = Window(app: app, floats: floats(kind, app))
        window.isPopup = kind == .popup
        window.state = traits.isNativeFullscreen == true ? .fullscreen : nil
        windows[id] = window
        if !window.isPopup { place(window, id) }
    }

    private func floats(_ kind: WindowKind, _ app: any App) -> Bool {
        if config.float.contains(app.bundleId ?? "") { return true }
        if config.tile.contains(app.bundleId ?? "") { return false }
        return kind == .dialog
    }

    private func place(_ window: Window, _ id: WindowID) {
        let frame = desktop.windows([id])?[id]?.frame
        window.floatingSize = frame?.size
        if let backup, backup.workspace(of: id) != nil {
            world.bringBack(id, from: backup)
            if window.state == nil { window.floats = !world.isTiled(id) }
            return
        }
        // When AeroSpace starts, every window belongs to the workspace of the monitor that it's on, and splits the one
        // that was found before it
        let workspace = isStarting ? frame.map { world.monitor(at: $0.center).workspace } : nil
        let isTiled = !window.floats && window.state == nil
        world.add(id, to: workspace ?? world.focused, tiled: isTiled, getsFocus: isStarting)
    }

    func died(_ id: WindowID) {
        if let window = windows.removeValue(forKey: id) { takeAway(id, of: window.app) }
    }

    /// The window was closed, minimized, or hidden with its app. The other ones of its workspace take its place, and
    /// one of them the keyboard
    private func takeAway(_ id: WindowID, of app: any App) {
        given[id] = nil
        guard let workspace = world.workspace(of: id) else { return }
        // Some games hide or minimize themselves when somebody switches to another app. The keyboard stays there then
        let isLeftBehind = windows[id] != nil && switchedFrom == app.pid
        if world.focusedWindow == id && !isLeftBehind { focusedWindowLeft = .now }
        backUp()
        world.remove(id)
        if isLeftBehind { return }
        // The workspace keeps the keyboard, also if macOS has already given it to a window somewhere else
        let hasLostKeyboard =
            workspace == world.previous && followed.map { $0.from == id && .now - $0.at < .seconds(1) } == true
        guard workspace == world.focused || hasLostKeyboard else { return }
        world.show(workspace)
        // Not if the app does that by itself: closing a popup of Reminders would raise its window again and again
        if let next = world.focusedWindow, hasLostKeyboard || windows[next]?.app.pid != app.pid { giveKeyboard(to: next) }
    }

    /// Before a window loses its tile. They often go one after the other, and the backup has all of them
    private func backUp() {
        let saved = Set(backup?.workspaces.values.flatMap(\.windows) ?? [])
        if !world.workspaces.values.flatMap(\.windows).allSatisfy(saved.contains) { backup = world }
    }

    /// Follows what the user did with the buttons of macOS, and with "Hide" in the menu of an app
    func updateState(of window: Window, _ id: WindowID) async throws {
        if window.isPopup {
            // An app can make a window out of something that looked like a popup at first
            guard let kind = try await window.app.traits(of: id)?.kind, kind != .popup, window.isPopup else { return }
            window.isPopup = false
            window.floats = floats(kind, window.app)
            return place(window, id)
        }
        let state: Window.State? =
            if window.app.isHidden {
                .hidden
            } else if try await window.app.isNativeFullscreen(id) {
                .fullscreen
            } else {
                try await window.app.isMinimized(id) ? .minimized : nil
            }
        guard state != window.state, windows[id] === window else { return }
        window.state = state
        let workspace = world.workspace(of: id) ?? window.home ?? world.focused
        switch state {
        case .minimized, .hidden:
            // A minimized window comes back where the user is, and the windows of a hidden app where they were
            window.home = state == .hidden ? workspace : nil
            takeAway(id, of: window.app)
        case .fullscreen, nil:
            window.home = nil
            let focused = world.focusedWindow
            if state == .fullscreen { backUp() }
            if let backup, backup.workspace(of: id) == workspace, !world.isTiled(id) {
                world.bringBack(id, from: backup)
            } else if world.workspace(of: id) == nil {
                world.add(id, to: workspace, tiled: false)
            }
            world.setTiled(id, state == nil && !window.floats)
            // If it has the keyboard, somebody switched to it, and that's why it comes back
            if let focused = id == keyWindow ? id : focused { world.focus(focused) }
        }
    }
}

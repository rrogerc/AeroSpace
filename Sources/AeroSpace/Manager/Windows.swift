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
        guard let window = windows.removeValue(forKey: id) else { return }
        given[id] = nil
        if world.focusedWindow == id { focusedWindowDied = .now }
        guard let workspace = world.workspace(of: id) else { return }
        // Windows go missing one after the other. The backup has all of them
        let saved = Set(backup?.workspaces.values.flatMap(\.windows) ?? [])
        if !world.workspaces.values.flatMap(\.windows).allSatisfy(saved.contains) { backup = world }
        world.remove(id)
        // The workspace keeps the keyboard, also if macOS has already given it to an app somewhere else
        let hasLostKeyboard = workspace == world.previous && lastFollowed.map { .now - $0 < .seconds(1) } == true
        guard workspace == world.focused || hasLostKeyboard else { return }
        world.show(workspace)
        // Not if the app has the keyboard already: closing a popup of Reminders would raise its window again and again
        if let next = world.focusedWindow, windows[next]?.app.pid != window.app.pid { giveKeyboard(to: next) }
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
        let isFullscreen = try await window.app.isNativeFullscreen(id)
        let isMinimized = isFullscreen ? false : try await window.app.isMinimized(id)
        let state: Window.State? =
            isFullscreen ? .fullscreen : isMinimized ? .minimized : window.app.isHidden ? .hidden : nil
        guard state != window.state, windows[id] === window else { return }
        window.state = state
        let workspace = world.workspace(of: id) ?? window.home ?? world.focused
        switch state {
        case .minimized, .hidden:
            // A minimized window comes back where the user is, and the windows of a hidden app where they were
            window.home = state == .hidden ? workspace : nil
            world.remove(id)
        case .fullscreen, nil:
            window.home = nil
            if world.workspace(of: id) == nil { world.add(id, to: workspace, tiled: false) }
            world.setTiled(id, state == nil && !window.floats)
            if id == keyWindow { world.focus(id) }  // Somebody switched to it, and that's why it comes back
        }
    }
}

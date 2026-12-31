import AppKit

extension WindowManager {
    /// A hotkey can have several commands
    func run(_ commands: [Command]) {
        for command in commands { perform(needsFocus: command.needsFocus) { [self] in run(command) } }
    }

    private func run(_ command: Command) {
        switch command {
        case .focus(let direction):
            let floating = desktop.windows(floatingWindows(of: world.focused)) ?? [:]
            if let window = world.window(direction, floating: floating.mapValues(\.frame)) { world.focus(window) }
        case .move(let direction): world.move(direction)
        case .resize(let points): world.resize(by: points)
        case .fullscreen(let width): toggleFullscreen(width)
        case .toggleSplit: world.toggleSplit()
        case .toggleFloating: toggleFloating()
        case .resetLayout: world.resetLayout()
        case .closeAllWindowsButCurrent:
            for id in world.workspaces[world.focused]?.windows.dropFirst() ?? [] { windows[id]?.app.close(id) }

        case .workspace(let name): world.show(name)
        case .workspaceBackAndForth: if let previous = world.previous { world.show(previous) }
        case .moveNodeToWorkspace(let name): world.sendWindow(to: name)
        case .moveWorkspaceToNextMonitor: world.moveWorkspaceToNextMonitor()

        case .mode(let name): mode = name
        case .reloadConfig: reloadConfig()
        case .execAndForget(let script):
            let process = Process()
            process.executableURL = URL(filePath: "/bin/bash")
            process.arguments = ["-c", script]
            try? process.run()
        }
    }

    private func toggleFullscreen(_ width: CGFloat?) {
        guard let id = world.focusedWindow else { return }
        if world.isTiled(id) { return world.toggleFullscreen(width: width) }
        // A floating window only gets the size, and can be moved from there
        let frame = world.fullscreenFrame(on: world.focused, width: width)
        windows[id]?.app.setFrame(
            FrameRequest(origin: frame.origin, size: frame.size), of: id, screens: world.monitors.map(\.frame))
    }

    private func toggleFloating() {
        guard let id = world.focusedWindow, let window = windows[id], window.state == nil else { return }
        window.floats.toggle()
        if window.floats {
            // Back to the size that it had when it floated last
            let size = window.floatingSize
            window.app.setFrame(FrameRequest(size: size), of: id, screens: world.monitors.map(\.frame))
        } else {
            window.floatingSize = desktop.windows([id])?[id]?.frame.size
        }
        world.setTiled(id, !window.floats)
    }
}

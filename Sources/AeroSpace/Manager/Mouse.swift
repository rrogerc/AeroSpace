import ApplicationServices

extension WindowManager {
    /// A notification of accessibility. `window` is 0 for an event of the app
    func heard(_ event: String, from pid: pid_t, window: WindowID) {
        let isMove = [kAXMovedNotification, kAXResizedNotification].contains(event)
        if desktop.isMouseDown, isMove, (dragged ?? window) == window, let known = windows[window], !known.isParked {
            // Not if it was AeroSpace: somebody drags a file, and switches the workspace meanwhile
            if !known.app.wasJustMoved(window) { drag(window, resizes: event == kAXResizedNotification) }
        } else {
            refresh(.apps([pid]), atOnce: event == kAXWindowCreatedNotification)
        }
    }

    /// The window moves with the mouse, and the others make room for it at once
    private func drag(_ id: WindowID, resizes: Bool) {
        if isDragWaiting { return }  // The mouse sends more of these than anybody can see
        isDragWaiting = true
        perform { [self] in
            isDragWaiting = false
            // Only the window with the keyboard. Another one that moves meanwhile was moved by its app
            guard desktop.isMouseDown, world.focusedWindow == id, let frame = desktop.windows([id])?[id]?.frame else {
                return
            }
            if world.isTiled(id) { dragged = id }
            if world.workspaces[world.focused]?.fullscreen?.window == id { return }  // It goes back when it's dropped
            if resizes {
                resize(id, to: frame)
            } else {
                world.drag(id, to: world.isTiled(id) ? desktop.mouse : frame.center)
            }
        }
    }

    private func resize(_ id: WindowID, to frame: CGRect) {
        guard let tile = world.workspace(of: id).flatMap({ world.frames(of: $0)[id] }) else { return }
        for edge in Direction.allCases {
            let distance = (frame.edge(edge) - tile.edge(edge)) * (edge.isForward ? 1 : -1)
            if abs(distance) > 5 { world.moveEdge(edge, of: id, by: distance) }  // Less than that is rounding
        }
    }

    func mouseUp() {
        if dragged != nil {
            dragged = nil
            layout()
        }
        let monitor = world.monitor(at: desktop.mouse)
        if monitor.workspace != world.focused && monitor.visible.contains(desktop.mouse) {
            perform { [self] in world.show(monitor.workspace) }  // A click on another monitor, also on its empty desktop
        } else {
            // Apps don't always tell when a window closes, and new windows waited for the mouse button
            refresh(.all)
        }
    }
}

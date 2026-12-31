import Foundation

extension WindowManager {
    /// Gives every window of the shown workspaces its frame, and hides the other ones
    func layout() {
        for monitor in world.monitors {
            for (id, frame) in world.frames(of: monitor.workspace) where id != dragged {
                show(id, FrameRequest(origin: frame.origin, size: frame.size))
            }
            showFloatingWindows(on: monitor)
        }
        parking?.cancel()
        parking = Task { await park() }
    }

    private func show(_ id: WindowID, _ frame: FrameRequest) {
        guard let window = windows[id] else { return }
        if window.isParked {
            window.isParked = false
            arriving[id] = .now + .milliseconds(250)
        }
        window.app.setFrame(frame, of: id, screens: world.monitors.map(\.frame))
    }

    // MARK: - Floating windows

    func floatingWindows(of workspace: String) -> [WindowID] {
        guard let workspace = world.workspaces[workspace] else { return [] }
        return workspace.windows.filter { !workspace.isTiled($0) && windows[$0]?.state == nil }
    }

    /// AeroSpace only moves a floating window when it was hidden, or when its workspace is on another monitor now
    private func showFloatingWindows(on monitor: Monitor) {
        let floating = floatingWindows(of: monitor.workspace)
        let strays =
            world.monitors.count == 1 ? [:] : desktop.windows(floating.filter { windows[$0]?.isParked == false }) ?? [:]
        for id in floating {
            guard let window = windows[id] else { continue }
            if let stray = strays[id] {
                let current = world.monitor(at: stray.frame.center)
                if current == monitor || id == dragged { continue }
                window.remember(stray.frame, on: current)
            } else if !window.isParked {
                continue
            }
            show(id, FrameRequest(origin: window.origin(on: monitor)))
        }
    }

    // MARK: - Hidden workspaces

    /// Hides the windows of the other workspaces, once the ones that take their place are on screen. Otherwise the
    /// wallpaper would flash in between: some apps move their windows a frame later than others
    private func park() async {
        let activity = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiatedAllowingIdleSystemSleep, .latencyCritical], reason: "Switching workspaces")
        defer { ProcessInfo.processInfo.endActivity(activity) }
        // Not for a window that has to go again already, after a quick switch back
        arriving = arriving.filter { id, _ in world.workspace(of: id).map(world.isShown) == true }
        while !arriving.isEmpty {
            let frames = desktop.windows(arriving.keys) ?? [:]
            arriving = arriving.filter { id, deadline in
                frames[id].map { world.isOffScreen($0.frame) } == true && .now < deadline
            }
            if arriving.isEmpty { break }
            try? await Task.sleep(for: .milliseconds(4), tolerance: .zero)
            if Task.isCancelled { return }  // The next layout goes on with this
        }

        let hidden = world.workspaces.filter { !world.isShown($0.key) }
        let frames = desktop.windows(hidden.values.flatMap(\.windows)) ?? [:]
        for (name, workspace) in hidden {
            for id in workspace.windows {
                guard let window = windows[id], window.state == nil, let frame = frames[id]?.frame else { continue }
                let isOffScreen = world.isOffScreen(frame)
                if window.isParked && (isOffScreen || window.app.hasPendingFrame(id)) { continue }
                // Not if it's still in the corner after a quick switch, or if macOS took it out of there
                if !workspace.isTiled(id) && !window.isParked && !isOffScreen {
                    window.remember(frame, on: world.monitor(at: frame.center))
                }
                window.isParked = true
                let corner = world.corner(
                    of: world.monitor(of: name), for: frame.size, touchesScreen: window.app.bundleId != "us.zoom.xos")
                window.app.setFrame(FrameRequest(origin: corner), of: id, screens: world.monitors.map(\.frame))
            }
        }
    }

    /// Puts every window back on screen, where it would be if its workspace was shown
    func quit() {
        parking?.cancel()
        dragged = nil
        for name in world.workspaces.keys {
            for (id, frame) in world.frames(of: name) { show(id, FrameRequest(origin: frame.origin, size: frame.size)) }
            for id in floatingWindows(of: name) {
                guard let window = windows[id], window.isParked else { continue }
                show(id, FrameRequest(origin: window.origin(on: world.monitor(of: name))))
            }
        }
        let deadline = DispatchTime.now() + 2
        for app in Dictionary(grouping: windows.values, by: \.app.pid).values.compactMap(\.first?.app) {
            app.finish(before: deadline)
        }
    }
}

extension Window {
    fileprivate func remember(_ frame: CGRect, on monitor: Monitor) {
        floatingSize = frame.size
        let origin = frame.origin - monitor.frame.origin
        position = CGPoint(x: origin.x / monitor.frame.width, y: origin.y / monitor.frame.height)
    }

    /// The same place on a monitor of any size, and all of the window on it if it fits
    fileprivate func origin(on monitor: Monitor) -> CGPoint {
        let frame = monitor.frame
        let size = floatingSize ?? .zero
        return CGPoint(
            x: (frame.minX + frame.width * position.x).clamped(to: frame.minX...max(frame.minX, frame.maxX - size.width)),
            y: (frame.minY + frame.height * position.y).clamped(to: frame.minY...max(frame.minY, frame.maxY - size.height))
        )
    }
}

nonisolated extension World {
    /// Hidden windows keep one point on screen
    func isOffScreen(_ frame: CGRect) -> Bool {
        monitors.allSatisfy {
            let seen = $0.frame.intersection(frame)
            return seen.width <= 1 || seen.height <= 1
        }
    }

    /// Hidden windows wait in the bottom right corner, or in the left one if there's another monitor on the right
    func hidesOnTheRight(_ monitor: Monitor) -> Bool {
        let frame = monitor.frame
        func touches(_ x: CGFloat, _ towardsMiddle: CGFloat) -> Int {
            // The corner itself counts most
            let points = [
                (CGPoint(x: x, y: frame.maxY + 2), 10),
                (CGPoint(x: x, y: frame.maxY - frame.height / 10), 1),
                (CGPoint(x: x + towardsMiddle * frame.width / 10, y: frame.maxY + 2), 1),
            ]
            return points.reduce(0) { sum, point in sum + point.1 * monitors.count { $0.frame.contains(point.0) } }
        }
        return touches(frame.maxX + 2, -1) <= touches(frame.minX - 2, 1)
    }

    /// `touchesScreen`: macOS moves a window that is all the way off screen back by forty points, so one stays. Zoom is
    /// the exception, and jumps back if it stays
    func corner(of monitor: Monitor, for size: CGSize, touchesScreen: Bool) -> CGPoint {
        let visible = monitor.visible
        let inset: CGFloat = touchesScreen ? 1 : 0
        return CGPoint(
            x: hidesOnTheRight(monitor) ? visible.maxX - inset : visible.minX + inset - size.width, y: visible.maxY - inset)
    }
}

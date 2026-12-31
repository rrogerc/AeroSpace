import CoreGraphics

/// Where every window belongs: the workspaces, and the monitors that show them.
///
/// Commands change this value, and `WindowManager` makes the real windows follow. So it can be tested without any
/// windows, and saved and restored as it is
nonisolated struct World: Codable, Equatable, Sendable {
    private(set) var workspaces: [String: Workspace] = [:]
    /// From left to right. Never empty
    private(set) var monitors: [Monitor]
    /// The workspaces that had the keyboard, the one that has it now first. One of the monitors shows that one
    private var history = ["1"]
    /// Between two windows, and between a window and the edge of its monitor
    var gap: CGFloat = 0
}

nonisolated struct Monitor: Codable, Equatable, Sendable {
    let frame: CGRect
    /// Without the menu bar and the Dock
    let visible: CGRect
    /// The workspace that it shows
    fileprivate(set) var workspace = ""
}

nonisolated struct Workspace: Codable, Equatable, Sendable {
    /// Every window, the one that had the keyboard last first. A window without a tile floats
    fileprivate(set) var windows: [WindowID] = [] { didSet { endFullscreenIfItIsOver() } }
    fileprivate(set) var tiles: Tile? { didSet { endFullscreenIfItIsOver() } }
    fileprivate(set) var fullscreen: Fullscreen? { didSet { endFullscreenIfItIsOver() } }
    /// The top left corner of the monitor that showed it last
    fileprivate var monitor: CGPoint?

    struct Fullscreen: Codable, Equatable, Sendable {
        let window: WindowID
        /// The share of the monitor. nil for all of it
        let width: CGFloat?
    }

    func isTiled(_ window: WindowID) -> Bool { tiles?.contains(window) == true }

    /// The tile that had the keyboard last. The next new window splits it
    var recentTile: WindowID? { windows.first(where: isTiled) }

    /// A fullscreen window covers the other tiles, so it ends when one of those gets the keyboard. And without other
    /// tiles there's nothing to cover, unless it has a width of its own
    private mutating func endFullscreenIfItIsOver() {
        guard let fullscreen else { return }
        if recentTile != fullscreen.window || fullscreen.width == nil && tiles == .window(fullscreen.window) {
            self.fullscreen = nil
        }
    }

    /// With a tile, the window takes half of the one that had the keyboard last
    fileprivate mutating func setTiled(_ window: WindowID, _ tiled: Bool, in area: CGRect) {
        if isTiled(window) == tiled { return }
        if !tiled {
            tiles = tiles?.filter { $0 != window }
        } else if let recentTile {
            tiles?.insert(window, splitting: recentTile, in: area)
        } else {
            tiles = .window(window)
        }
    }

    fileprivate mutating func remove(_ window: WindowID) {
        tiles = tiles?.filter { $0 != window }
        windows.removeAll { $0 == window }
    }

    fileprivate mutating func raise(_ window: WindowID) { windows = [window] + windows.filter { $0 != window } }
}

// MARK: - Reading

nonisolated extension World {
    init(monitors: [Monitor], gap: CGFloat = 0) {
        self.monitors = []
        self.gap = gap
        update(monitors: monitors)
        history = [focused]
    }

    /// The workspace with the keyboard
    private(set) var focused: String {
        get { history[0] }
        set { history = [newValue] + history.filter { $0 != newValue } }
    }

    /// The one that had it before
    var previous: String? { history.dropFirst().first }

    /// The window that commands work on
    var focusedWindow: WindowID? { workspaces[focused]?.windows.first }

    func workspace(of window: WindowID) -> String? { workspaces.first { $0.value.windows.contains(window) }?.key }

    func isShown(_ workspace: String) -> Bool { monitors.contains { $0.workspace == workspace } }

    func isTiled(_ window: WindowID) -> Bool { workspaces.values.contains { $0.isTiled(window) } }

    /// The same tiles, whoever has the keyboard
    func isArranged(like other: World) -> Bool {
        workspaces.compactMapValues(\.tiles) == other.workspaces.compactMapValues(\.tiles)
            && workspaces.compactMapValues(\.fullscreen) == other.workspaces.compactMapValues(\.fullscreen)
    }

    func monitor(of workspace: String) -> Monitor { monitors[monitorIndex(of: workspace)] }

    private func monitorIndex(of workspace: String) -> Int {
        monitors.firstIndex { $0.workspace == workspace }
            ?? workspaces[workspace]?.monitor.map(closestMonitor)
            ?? monitors.firstIndex { $0.frame.origin == .zero } ?? 0
    }

    private func closestMonitor(to corner: CGPoint) -> Int {
        monitors.indices.min { (monitors[$0].frame.origin - corner).length < (monitors[$1].frame.origin - corner).length }
            ?? 0
    }

    func monitor(at point: CGPoint) -> Monitor {
        monitors.min { $0.frame.distance(to: point) < $1.frame.distance(to: point) } ?? monitors[0]
    }

    /// The tiles fill this area without gaps. Then every one of them gives up half a gap on each side, and so does the
    /// area at the edge of the monitor
    private func area(of workspace: String) -> CGRect { monitor(of: workspace).visible.without(margin: gap / 2) }

    /// The frames of the tiled windows
    func frames(of workspace: String) -> [WindowID: CGRect] {
        guard let content = workspaces[workspace], let tiles = content.tiles else { return [:] }
        var frames = tiles.frames(in: area(of: workspace)).mapValues { $0.without(margin: gap / 2) }
        if let fullscreen = content.fullscreen {
            frames[fullscreen.window] = fullscreenFrame(on: workspace, width: fullscreen.width)
        }
        return frames
    }

    func fullscreenFrame(on workspace: String, width: CGFloat?) -> CGRect {
        let whole = monitor(of: workspace).visible.without(margin: gap)
        return whole.insetBy(dx: whole.width * (1 - (width ?? 1)) / 2, dy: 0)
    }
}

// MARK: - Windows and monitors that come and go

nonisolated extension World {
    /// Without `getsFocus`, the window that has the keyboard in that workspace stays ahead of the new one
    mutating func add(_ window: WindowID, to name: String, tiled: Bool, getsFocus: Bool = false) {
        var workspace = workspaces[name] ?? Workspace()
        workspace.setTiled(window, tiled, in: area(of: name))
        workspace.windows.insert(window, at: getsFocus ? 0 : min(1, workspace.windows.count))
        workspaces[name] = workspace
    }

    mutating func remove(_ window: WindowID) {
        guard let name = workspace(of: window) else { return }
        workspaces[name]?.remove(window)
        forgetEmptyWorkspaces()
    }

    mutating func setTiled(_ window: WindowID, _ tiled: Bool) {
        guard let name = workspace(of: window) else { return }
        let area = area(of: name)
        workspaces[name]?.setTiled(window, tiled, in: area)
    }

    private mutating func forgetEmptyWorkspaces() {
        workspaces = workspaces.filter { !$0.value.windows.isEmpty || isShown($0.key) }
    }

    /// Every monitor takes over from the old monitor that was closest to its place
    mutating func update(monitors new: [Monitor]) {
        let old = monitors
        if new.isEmpty
            || Set(new.map(\.frame)) == Set(old.map(\.frame)) && Set(new.map(\.visible)) == Set(old.map(\.visible))
        {
            return
        }
        monitors = new.sorted { ($0.frame.minX, $0.frame.minY) < ($1.frame.minX, $1.frame.minY) }
        for index in monitors.indices {
            let corner = monitors[index].frame.origin
            let candidates = old.filter { closestMonitor(to: $0.frame.origin) == index }
            let closest = candidates.min { ($0.frame.origin - corner).length < ($1.frame.origin - corner).length }
            monitors[index].workspace = closest?.workspace ?? ""
        }
        for index in monitors.indices {
            show(monitors[index].workspace.isEmpty ? spareWorkspace(for: index) : monitors[index].workspace, on: index)
        }
        if !isShown(focused) { focused = monitors[monitorIndex(of: focused)].workspace }
        forgetEmptyWorkspaces()
    }

    private mutating func show(_ name: String, on index: Int) {
        monitors[index].workspace = name
        workspaces[name, default: Workspace()].monitor = monitors[index].frame.origin
    }

    /// For a monitor that has nothing to show: a hidden workspace that was there last, or an empty one
    private func spareWorkspace(for index: Int) -> String {
        let hidden = workspaces.filter { !isShown($0.key) && $0.value.monitor == monitors[index].frame.origin }
        return history.first { hidden[$0] != nil } ?? hidden.keys.min { $0.isBefore($1) }
            ?? (1...).lazy.map(String.init).first { workspaces[$0]?.windows.isEmpty != false && !isShown($0) }!
    }

    /// The workspaces that the monitors show in the backup, without any windows
    mutating func showWorkspaces(of backup: World) {
        let (monitors, gap) = (monitors, gap)
        self = backup
        self.gap = gap
        workspaces = workspaces.mapValues { workspace in
            var workspace = workspace
            for window in workspace.windows { workspace.remove(window) }
            return workspace
        }
        update(monitors: monitors)
        forgetEmptyWorkspaces()
    }

    /// A window goes back to where it is in the backup. The layout of before comes back with it, unless other windows
    /// have moved in since then
    mutating func bringBack(_ window: WindowID, from backup: World) {
        guard let name = backup.workspace(of: window), var workspace = backup.workspaces[name] else { return }
        remove(window)  // It may be there without its tile
        let others = workspaces[name]?.windows ?? []
        if !Set(others).isSubset(of: workspace.windows) {
            return add(window, to: name, tiled: backup.isTiled(window))
        }
        // Others may still be away, or without a tile
        workspace.tiles = workspace.tiles?.filter { $0 == window || isTiled($0) }
        workspace.windows.removeAll { $0 != window && !others.contains($0) }
        workspace.monitor = workspaces[name]?.monitor ?? workspace.monitor
        workspaces[name] = workspace
    }
}

// MARK: - Commands

nonisolated extension World {
    mutating func focus(_ window: WindowID) {
        guard let name = workspace(of: window) else { return }
        workspaces[name]?.raise(window)
        show(name)
    }

    /// Shows the workspace on its monitor, and gives it the keyboard
    mutating func show(_ name: String) {
        show(name, on: monitorIndex(of: name))
        focused = name
        forgetEmptyWorkspaces()
    }

    /// The window that `focus left` goes to: of the tiles that touch the focused one on that side, the one that had
    /// the keyboard last. Floating windows are in no one's way, so they're only reached where no tile is
    func window(_ direction: Direction, floating: [WindowID: CGRect]) -> WindowID? {
        guard let workspace = workspaces[focused], let window = focusedWindow else { return nil }
        if let tiles = workspace.tiles {
            let neighbors = tiles.neighbors(of: window, direction, in: area(of: focused))
            if let neighbor = workspace.windows.first(where: neighbors.contains) { return neighbor }
        }
        let frames = frames(of: focused).merging(floating) { tile, _ in tile }
        guard let center = frames[window]?.center else { return nil }
        return workspace.windows
            .filter { $0 != window && !(workspace.isTiled($0) && workspace.isTiled(window)) }
            .compactMap { other in frames[other].map { (window: other, center: $0.center) } }
            .filter { $0.center.distance(direction, of: center) > 0 }
            .min { ($0.center - center).length < ($1.center - center).length }?.window
    }

    mutating func move(_ direction: Direction) { changeTiles { $0.move($1, direction, in: $2) } }

    /// The window grows, and the other half of its split shrinks
    mutating func resize(by points: CGFloat) {
        changeTiles { tiles, window, area in
            guard let edge = tiles.split(around: window)?.innerEdge(of: window) else { return }
            tiles.moveEdge(edge, of: window, by: points, in: area)
        }
    }

    /// Side by side becomes one above the other, and back
    mutating func toggleSplit() {
        changeTiles { tiles, window, _ in tiles.changeSplit(around: window) { $0.axis = $0.axis.other } }
    }

    /// As if the windows had been opened one after the other
    mutating func resetLayout() { changeTiles { tiles, _, area in tiles = Tile(spiral: tiles.windows, in: area) ?? tiles } }

    /// Changes the tiles of the focused workspace, unless a floating window has the keyboard
    private mutating func changeTiles(_ change: (inout Tile, WindowID, CGRect) -> Void) {
        guard let window = focusedWindow, var tiles = workspaces[focused]?.tiles, tiles.contains(window) else { return }
        change(&tiles, window, area(of: focused))
        workspaces[focused]?.tiles = tiles
    }

    /// Any fullscreen command ends fullscreen
    mutating func toggleFullscreen(width: CGFloat?) {
        guard let window = focusedWindow, let workspace = workspaces[focused], workspace.isTiled(window) else { return }
        let isOver = workspace.fullscreen != nil
        workspaces[focused]?.fullscreen = isOver ? nil : Workspace.Fullscreen(window: window, width: width)
    }

    /// The window with the keyboard goes, and the focus stays
    mutating func sendWindow(to name: String) {
        guard let window = focusedWindow, name != focused, let from = workspaces[focused] else { return }
        remove(window)
        add(window, to: name, tiled: from.isTiled(window), getsFocus: true)
        if from.fullscreen?.window == window { workspaces[name]?.fullscreen = from.fullscreen }
    }

    mutating func moveWorkspaceToNextMonitor() {
        let index = monitorIndex(of: focused)
        let next = (index + 1) % monitors.count
        if next == index { return }
        show(focused, on: next)
        monitors[index].workspace = ""
        show(spareWorkspace(for: index), on: index)
        forgetEmptyWorkspaces()
    }

    // With the mouse

    /// A tile trades places with the one at the point. On another monitor, it takes half of that one, and a floating
    /// window goes there too
    mutating func drag(_ window: WindowID, to point: CGPoint) {
        let name = monitor(at: point).workspace
        let area = area(of: name)
        let other = workspaces[name]?.tiles?.window(at: point, in: area)
        let wasTiled = isTiled(window)
        if name == workspace(of: window) {
            if wasTiled, let other { workspaces[name]?.tiles?.swap(window, other) }
            return
        }
        remove(window)
        add(window, to: name, tiled: false, getsFocus: true)
        if wasTiled, let other {
            workspaces[name]?.tiles?.insert(window, splitting: other, in: area, at: point)
        } else {
            setTiled(window, wasTiled)
        }
        show(name)
    }

    mutating func moveEdge(_ edge: Direction, of window: WindowID, by distance: CGFloat) {
        guard let name = workspace(of: window) else { return }
        let area = area(of: name)
        workspaces[name]?.tiles?.moveEdge(edge, of: window, by: distance, in: area)
    }
}

nonisolated extension String {
    /// The order of workspace names: 1, 2, 10, a, b
    func isBefore(_ other: String) -> Bool { (count, self) < (other.count, other) }
}

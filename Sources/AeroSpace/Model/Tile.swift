import CoreGraphics

typealias WindowID = CGWindowID

/// The layout of a workspace: one window, or a split with two halves that are tiles again. There is no other shape,
/// because every new window takes half of the place of another one. Hyprland calls this layout dwindle, and
/// `move` and `focus` work like they do there.
///
/// A tile is a plain value. It knows nothing about real windows, and a copy of it is a backup
nonisolated indirect enum Tile: Codable, Equatable, Sendable {
    case window(WindowID)
    case split(Split)
}

nonisolated struct Split: Codable, Equatable, Sendable {
    var axis: Axis
    /// What the first half gets: the left or the top one
    var share: CGFloat = 0.5 {
        didSet { share = share.clamped(to: 0.1...0.9) }
    }
    var first: Tile
    var second: Tile

    /// The edge that the window shares with the other half. nil if it's deeper in one of the halves
    func innerEdge(of window: WindowID) -> Direction? {
        if first == .window(window) { return axis == .horizontal ? .right : .down }
        if second == .window(window) { return axis == .horizontal ? .left : .up }
        return nil
    }

    /// The halves trade places, and get the same size
    var traded: Split { Split(axis: axis, first: second, second: first) }
}

// MARK: - Reading

nonisolated extension Tile {
    /// From left to right, and from top to bottom
    var windows: [WindowID] {
        switch self {
        case .window(let window): [window]
        case .split(let split): split.first.windows + split.second.windows
        }
    }

    func contains(_ window: WindowID) -> Bool { windows.contains(window) }

    /// The split that the window is one half of. nil for a window alone
    func split(around window: WindowID) -> Split? {
        guard case .split(let split) = self else { return nil }
        if split.innerEdge(of: window) != nil { return split }
        return split.first.split(around: window) ?? split.second.split(around: window)
    }

    /// The tiles fill the area without gaps between them
    func frames(in area: CGRect) -> [WindowID: CGRect] {
        switch self {
        case .window(let window): return [window: area]
        case .split(let split):
            let halves = area.halves(split.axis, share: split.share)
            return split.first.frames(in: halves.first).merging(split.second.frames(in: halves.second)) { first, _ in first }
        }
    }

    /// The window whose tile the point is in. For a point outside of the area, one at that side
    func window(at point: CGPoint, in area: CGRect) -> WindowID {
        switch self {
        case .window(let window): return window
        case .split(let split):
            let halves = area.halves(split.axis, share: split.share)
            return point.along(split.axis) < halves.second.range(split.axis).lowerBound
                ? split.first.window(at: point, in: halves.first)
                : split.second.window(at: point, in: halves.second)
        }
    }

    /// The windows that touch the edge of a window on that side. Not the ones that are only diagonally across
    func neighbors(of window: WindowID, _ direction: Direction, in area: CGRect) -> Set<WindowID> {
        let frames = frames(in: area)
        guard let frame = frames[window] else { return [] }
        let side = frame.range(direction.axis.other)
        return Set(
            frames.filter { _, other in
                let shared = side.clamped(to: other.range(direction.axis.other))
                return abs(frame.edge(direction) - other.edge(direction.opposite)) < 1
                    && shared.upperBound - shared.lowerBound > 1
            }.keys)
    }
}

// MARK: - Changing

nonisolated extension Tile {
    /// The layout of windows that were opened one after the other, each of them splitting the one before
    init?(spiral windows: [WindowID], in area: CGRect) {
        guard let first = windows.first else { return nil }
        self = .window(first)
        for (previous, window) in zip(windows, windows.dropFirst()) { insert(window, splitting: previous, in: area) }
    }

    func map(_ change: (WindowID) -> Tile) -> Tile {
        switch self {
        case .window(let window): return change(window)
        case .split(var split):
            split.first = split.first.map(change)
            split.second = split.second.map(change)
            return .split(split)
        }
    }

    /// nil if no window stays. If one half of a split goes, the other one takes its place
    func filter(_ stays: (WindowID) -> Bool) -> Tile? {
        switch self {
        case .window(let window): return stays(window) ? self : nil
        case .split(var split):
            guard let first = split.first.filter(stays) else { return split.second.filter(stays) }
            guard let second = split.second.filter(stays) else { return first }
            split.first = first
            split.second = second
            return .split(split)
        }
    }

    /// The new window takes half of another window's tile: the right or the bottom half, whatever is less narrow.
    /// With a `point`, it takes the half that the point is in
    mutating func insert(_ window: WindowID, splitting other: WindowID, in area: CGRect, at point: CGPoint? = nil) {
        guard let tile = frames(in: area)[other] else { return }
        let axis: Axis = tile.width > tile.height ? .horizontal : .vertical
        let goesFirst = point.map { $0.along(axis) < tile.center.along(axis) } ?? false
        let split = Split(axis: axis, first: .window(other), second: .window(window))
        self = map { $0 == other ? .split(goesFirst ? split.traded : split) : .window($0) }
    }

    mutating func swap(_ a: WindowID, _ b: WindowID) {
        self = map { .window($0 == a ? b : $0 == b ? a : $0) }
    }

    /// Changes the split that the window is one half of
    mutating func changeSplit(around window: WindowID, _ change: (inout Split) -> Void) {
        guard case .split(var split) = self else { return }
        if split.innerEdge(of: window) != nil {
            change(&split)
        } else {
            split.first.changeSplit(around: window, change)
            split.second.changeSplit(around: window, change)
        }
        self = .split(split)
    }

    /// The window leaves its split, and splits the window just past its edge on that side
    mutating func move(_ window: WindowID, _ direction: Direction, in area: CGRect) {
        guard let frame = frames(in: area)[window], let others = filter({ $0 != window }) else { return }
        // At the edge of the workspace, it takes that half of the whole workspace
        if abs(frame.edge(direction) - area.edge(direction)) < 1 {
            let halves = Split(axis: direction.axis, first: .window(window), second: others)
            self = .split(direction.isForward ? halves.traded : halves)
            return
        }
        // Towards the window in the other half of its split, the two trade places
        if let split = split(around: window), split.innerEdge(of: window) == direction,
            case (.window, .window) = (split.first, split.second)
        {
            changeSplit(around: window) { $0 = $0.traded }
            return
        }
        let edge = frame.edge(direction) + (direction.isForward ? 1 : -1)
        let past = direction.axis == .horizontal ? CGPoint(x: edge, y: frame.midY) : CGPoint(x: frame.midX, y: edge)
        self = others
        insert(window, splitting: others.window(at: past, in: area), in: area, at: past)
    }

    /// Moves one edge of a window outwards, with the divider that it touches. The windows on the other side of the
    /// divider share the change, and the ones on this side keep their sizes. Returns whether there is a divider
    @discardableResult
    mutating func moveEdge(_ edge: Direction, of window: WindowID, by distance: CGFloat, in area: CGRect) -> Bool {
        guard case .split(var split) = self else { return false }
        let isInFirst = split.first.contains(window)
        guard isInFirst || split.second.contains(window) else { return false }
        let halves = area.halves(split.axis, share: split.share)
        defer { self = .split(split) }
        if isInFirst
            ? split.first.moveEdge(edge, of: window, by: distance, in: halves.first)
            : split.second.moveEdge(edge, of: window, by: distance, in: halves.second)
        {
            return true
        }
        guard split.axis == edge.axis, isInFirst == edge.isForward else { return false }
        split.share += (isInFirst ? distance : -distance) / area.length(split.axis)
        if isInFirst {
            split.first.grow(window, by: distance, edge.axis, from: halves.first.length(edge.axis))
        } else {
            split.second.grow(window, by: distance, edge.axis, from: halves.second.length(edge.axis))
        }
        return true
    }

    /// The tile has become longer. The window gets all of it, and the others keep their sizes
    private mutating func grow(_ window: WindowID, by distance: CGFloat, _ axis: Axis, from length: CGFloat) {
        guard case .split(var split) = self else { return }
        let isInFirst = split.first.contains(window)
        var half = length
        if split.axis == axis {
            half = length * (isInFirst ? split.share : 1 - split.share)
            let grown = (half + distance) / (length + distance)
            split.share = isInFirst ? grown : 1 - grown
        }
        if isInFirst {
            split.first.grow(window, by: distance, axis, from: half)
        } else {
            split.second.grow(window, by: distance, axis, from: half)
        }
        self = .split(split)
    }
}

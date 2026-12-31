import CoreGraphics

// Every frame in AeroSpace has the origin in the top left corner of the main monitor, like the ones of accessibility
// and WindowServer. Only AppKit counts from the bottom: see `NSScreen` in Desktop.swift

nonisolated enum Axis: String, Codable {
    case horizontal, vertical

    var other: Axis { self == .horizontal ? .vertical : .horizontal }
}

nonisolated enum Direction: String, CaseIterable {
    case left, down, up, right

    var axis: Axis { self == .left || self == .right ? .horizontal : .vertical }
    /// To the right or down, where coordinates grow
    var isForward: Bool { self == .right || self == .down }
    var opposite: Direction {
        switch self {
        case .left: .right
        case .right: .left
        case .up: .down
        case .down: .up
        }
    }
}

nonisolated extension CGPoint {
    static func + (a: CGPoint, b: CGPoint) -> CGPoint { CGPoint(x: a.x + b.x, y: a.y + b.y) }
    static func - (a: CGPoint, b: CGPoint) -> CGPoint { CGPoint(x: a.x - b.x, y: a.y - b.y) }

    var length: CGFloat { hypot(x, y) }

    func along(_ axis: Axis) -> CGFloat { axis == .horizontal ? x : y }

    /// How far the point is that way, seen from another one. Negative on the other side
    func distance(_ direction: Direction, of other: CGPoint) -> CGFloat {
        (along(direction.axis) - other.along(direction.axis)) * (direction.isForward ? 1 : -1)
    }
}

nonisolated extension CGRect {
    var center: CGPoint { CGPoint(x: midX, y: midY) }

    func length(_ axis: Axis) -> CGFloat { axis == .horizontal ? width : height }

    func range(_ axis: Axis) -> ClosedRange<CGFloat> { axis == .horizontal ? minX...maxX : minY...maxY }

    func edge(_ direction: Direction) -> CGFloat {
        direction.isForward ? range(direction.axis).upperBound : range(direction.axis).lowerBound
    }

    /// The left and the right part, or the top and the bottom one
    func halves(_ axis: Axis, share: CGFloat) -> (first: CGRect, second: CGRect) {
        let (first, second) = divided(atDistance: length(axis) * share, from: axis == .horizontal ? .minXEdge : .minYEdge)
        return (first, second)
    }

    /// Without a margin on each side. Something of the rect is always left, and `insetBy` would make infinity of it
    func without(margin: CGFloat) -> CGRect {
        insetBy(dx: min(margin, (width - 1) / 2), dy: min(margin, (height - 1) / 2))
    }

    /// How far a point is from the rect. 0 for a point inside
    func distance(to point: CGPoint) -> CGFloat {
        CGPoint(x: max(minX - point.x, 0, point.x - maxX), y: max(minY - point.y, 0, point.y - maxY)).length
    }
}

nonisolated extension Comparable {
    func clamped(to range: ClosedRange<Self>) -> Self { min(max(self, range.lowerBound), range.upperBound) }
}

import CoreGraphics

/// A frame that a window is asked to take. nil for the part that stays as it is
nonisolated struct FrameRequest: Equatable {
    var origin: CGPoint?
    var size: CGSize?

    /// One accessibility request
    enum Step: Equatable {
        case move(CGPoint)
        case resize(CGSize)
    }

    var isEmpty: Bool { origin == nil && size == nil }

    func without(unchangedFrom frame: CGRect?) -> FrameRequest {
        guard let frame else { return self }
        if size != nil && size != frame.size { return self }  // A resize can also move the window
        return FrameRequest(origin: origin == frame.origin ? nil : origin, size: nil)
    }

    /// Apps keep their windows on whole points, and AppKit rounds a frame its own way. A tile with half points would
    /// never have the frame that it was asked to take, and every layout would ask again. Edges are rounded and not
    /// sizes, so the gaps stay even
    var onWholePoints: FrameRequest {
        guard let origin else {
            return FrameRequest(size: size.map { CGSize(width: $0.width.halfUp, height: $0.height.halfUp) })
        }
        let rounded = CGPoint(x: origin.x.halfUp, y: origin.y.halfUp)
        return FrameRequest(
            origin: rounded,
            size: size.map {
                CGSize(width: (origin.x + $0.width).halfUp - rounded.x, height: (origin.y + $0.height).halfUp - rounded.y)
            })
    }

    /// The requests that give a window its frame, in the order that shows the least of what is behind it.
    ///
    /// Position and size are two requests, and an app shows the result of the first one by itself, for a frame or
    /// more. If the window doesn't cover its old and new place meanwhile, the wallpaper flashes there. So the window
    /// - moves first, if it covers the place from its new position: it shrinks to the right or down
    /// - or goes past the edge of the screen for a moment, if it grows to the left or up (`Route.reachingPast`)
    /// - or gets its size twice, if that edge is too far away (`Route.growingTwice`)
    /// - or gets size, position, size: https://github.com/nikitabobko/AeroSpace/issues/143. That's for a window that
    ///   leaves nothing bare anyway, and when another screen is in the way
    ///
    /// `isSettled`: the window really has `frame`. Right after a request, WindowServer may still know the one before.
    /// `answersAtOnce`: the app doesn't take a frame for every request, see `AnswerPace`
    func steps(from frame: CGRect?, screens: [CGRect], isSettled: Bool = true, answersAtOnce: Bool = true) -> [Step] {
        guard let origin, let size else { return [size.map(Step.resize), origin.map(Step.move)].compactMap(\.self) }
        let moveFirst: [Step] = [.move(origin), .resize(size)]
        let sizeFirst: [Step] = [.resize(size), .move(origin), .resize(size)]
        guard let frame else { return sizeFirst }
        let usual = movesFirst(from: frame, screens: screens) ? moveFirst : sizeFirst
        let target = CGRect(origin: origin, size: size)
        guard isSettled, frame.origin != origin, !frame.isEmpty,
            let screen = screens.first(where: { $0.contains(frame) }), screen.contains(target)
        else { return usual }
        let route = Route(from: frame, to: target, on: screen, others: screens.filter { $0 != screen })
        guard var best = route.path(usual), best.bare > Route.unseenStrip else { return usual }
        let reachingPast = route.reachingPast
        for steps in [moveFirst, sizeFirst, reachingPast, route.growingTwice] {
            if let path = steps.flatMap(route.path), path.cost < best.cost { best = path }
        }
        return best.steps == reachingPast && answersAtOnce ? route.nudged(best.steps) : best.steps
    }

    /// AppKit doesn't let a resize push the window past the right or the bottom edge of its screen. So a window that
    /// grows to the left or up can't get its size before it has moved. But on its way it must not reach into another
    /// screen: macOS has its own rules for windows on two of them
    private func movesFirst(from frame: CGRect, screens: [CGRect]) -> Bool {
        guard let origin, let size else { return false }
        if screens.contains(where: { $0.contains(CGRect(origin: frame.origin, size: size)) }) { return false }
        let onTheWay = CGRect(origin: origin, size: frame.size).union(CGRect(origin: origin, size: size))
        return screens.contains { $0.contains(onTheWay) }
    }

    /// The steps take the window somewhere else on the way. A window that has its frame already would leave its place
    /// and come back
    func isDetour(_ steps: [Step]) -> Bool {
        steps.contains { step in
            switch step {
            case .move(let point): point != origin
            case .resize(let size): size != self.size
            }
        }
    }
}

/// The ways from one frame to another on one screen, and what each of them shows on the way
private nonisolated struct Route {
    let start: CGRect
    let target: CGRect
    let screen: CGRect
    let others: [CGRect]
    /// Where the window is before and after. Whatever shows up there on the way is a flash
    let kept: CGRect

    /// A strip this thin isn't seen in the frame or two that it's there
    static let unseenStrip: CGFloat = 1
    /// What one more request is worth, in points of the strip that it keeps covered: a game takes a frame for each
    static let request: CGFloat = 16
    /// And one more resize: the app lays itself out once more
    static let resize: CGFloat = 64

    init(from start: CGRect, to target: CGRect, on screen: CGRect, others: [CGRect]) {
        self.start = start
        self.target = target
        self.screen = screen
        self.others = others
        self.kept = start.intersection(target)
    }

    struct Path {
        let steps: [FrameRequest.Step]
        /// The widest strip of `kept` that a frame on the way leaves uncovered
        let bare: CGFloat
        let resizes: Int
        var cost: CGFloat { bare + Route.request * CGFloat(steps.count) + Route.resize * CGFloat(resizes) }
    }

    /// nil if the steps don't lead to the target, or lead through another screen
    func path(_ steps: [FrameRequest.Step]) -> Path? {
        var frame = start
        var bare: CGFloat = 0
        var resizes = 0
        for (index, step) in steps.enumerated() {
            switch step {
            case .move(let origin): frame.origin = origin
            case .resize(let size):
                let resized = resize(frame, to: size)
                if resized.size != frame.size { resizes += 1 }
                frame = resized
            }
            if others.contains(where: { $0.intersects(frame) }) { return nil }
            if index < steps.count - 1 { bare = max(bare, bareStrip(frame)) }
        }
        return frame == target ? Path(steps: steps, bare: bare, resizes: resizes) : nil
    }

    /// What AppKit makes of a size: it works it out like a drag of the bottom right corner, which stops at the edge
    /// of the screen. Not for a window that is past that edge already. Read from AppKit of macOS 27.2
    /// (`-[NSWindow _frame:resizedFromEdge:withDelta:withEvent:]`), and checked on a window
    private func resize(_ frame: CGRect, to size: CGSize) -> CGRect {
        var result = frame
        result.size.width =
            size.width > frame.width && frame.maxX <= screen.maxX
            ? min(size.width, max(frame.width, screen.maxX - frame.minX))
            : size.width
        result.size.height =
            size.height > frame.height && frame.maxY <= screen.maxY
            ? min(size.height, max(frame.height, screen.maxY - frame.minY))
            : size.height
        return result
    }

    private func bareStrip(_ frame: CGRect) -> CGFloat {
        if kept.isEmpty { return 0 }
        return max(
            (frame.minX - kept.minX).clamped(to: 0...kept.width), (kept.maxX - frame.maxX).clamped(to: 0...kept.width),
            (frame.minY - kept.minY).clamped(to: 0...kept.height), (kept.maxY - frame.maxY).clamped(to: 0...kept.height)
        )
    }

    /// How far the window is from reaching a point past the right and the bottom edge of the screen, where its size
    /// would be clamped
    private var reach: CGPoint {
        CGPoint(
            x: start.minX + target.width > screen.maxX ? screen.maxX + 1 - start.maxX : 0,
            y: start.minY + target.height > screen.maxY ? screen.maxY + 1 - start.maxY : 0
        )
    }

    /// The window moves until it's a point past the edge, where its size isn't clamped, grows off screen, and moves to
    /// its place. With a gap of 13 points, only a strip of 14 is bare meanwhile. The size once more in the end is for
    /// an app that keeps its windows on the screen
    var reachingPast: [FrameRequest.Step]? {
        if reach == .zero { return nil }
        return [.move(start.origin + reach), .resize(target.size), .move(target.origin), .resize(target.size)]
    }

    /// For a window too far from the edge: it grows as far as the edge, moves a point further, gets its size, and
    /// moves to its place. It covers its place all the way, but its app lays it out twice
    var growingTwice: [FrameRequest.Step]? {
        let grown = resize(start, to: target.size)
        if grown.size == target.size { return nil }
        let past = start.origin + CGPoint(x: grown.width < target.width ? 1 : 0, y: grown.height < target.height ? 1 : 0)
        return [.resize(target.size), .move(past), .resize(target.size), .move(target.origin), .resize(target.size)]
    }

    /// An app shows its first change at once, and what follows together, when its frame is over. So a move of one
    /// point goes first, which nobody sees, and the way past the edge shows up together with the rest. Not for an app
    /// that takes a frame for every request
    func nudged(_ steps: [FrameRequest.Step]) -> [FrameRequest.Step] {
        if max(reach.x, reach.y) <= 1 { return steps }
        return [.move(start.origin + CGPoint(x: min(reach.x, 1), y: min(reach.y, 1)))] + steps
    }
}
nonisolated

    extension CGFloat
{
    /// Unlike `rounded()`, halves always go the same way. Two edges with a gap between them must not round apart
    fileprivate var halfUp: CGFloat { (self + 0.5).rounded(.down) }
}

/// Whether an app answers a request when it gets it, or once a frame like a game (Godot: 27 ms a request). Such an app
/// shows the result of every request for a frame, so it's spared the ones that aren't needed.
///
/// Only a move right after another move tells the two apart. It's no work, so an app answers it in a millisecond or
/// two. Any other request takes as long as the layout of the app, or whatever it's busy with
nonisolated struct AnswerPace {
    private var slowInARow = 0
    private var onceAFrameUntil: ContinuousClock.Instant?

    func answersAtOnce(now: ContinuousClock.Instant = .now) -> Bool { onceAFrameUntil.map { now >= $0 } ?? true }

    /// Twice in a row, because any app can be busy once. And for ten minutes, because such an app isn't sent another
    /// move right after a move anymore
    mutating func sawMoveAfterMove(answeredAfter time: Duration, now: ContinuousClock.Instant = .now) {
        if time < .milliseconds(8) {
            self = AnswerPace()
        } else {
            slowInARow += 1
            if slowInARow >= 2 { onceAFrameUntil = now + .seconds(600) }
        }
    }
}

import CoreGraphics
import Foundation
import PrivateApi

/// WindowServer metadata does not require the owning app to service an AX request.
struct WindowServerWindowInfo {
    let windowId: UInt32
    let pid: Int32
    let layer: Int
    let bounds: CGRect

    init?(_ info: [String: Any]) {
        guard let windowId = info[kCGWindowNumber as String] as? UInt32,
              let pid = info[kCGWindowOwnerPID as String] as? Int32,
              let layer = info[kCGWindowLayer as String] as? Int,
              let rawBounds = info[kCGWindowBounds as String] as? [String: Any],
              let bounds = CGRect(dictionaryRepresentation: rawBounds as CFDictionary)
        else { return nil }
        self.init(windowId: windowId, pid: pid, layer: layer, bounds: bounds)
    }

    init?(windowId: UInt32, pid: Int32, layer: Int, bounds: CGRect) {
        guard bounds.origin.x.isFinite, bounds.origin.y.isFinite,
              bounds.size.width.isFinite, bounds.size.height.isFinite,
              bounds.size.width > 0, bounds.size.height > 0,
              bounds.maxX.isFinite, bounds.maxY.isFinite
        else { return nil }
        self.windowId = windowId
        self.pid = pid
        self.layer = layer
        self.bounds = bounds
    }

    var rect: Rect {
        // WindowServer, like AX, uses a top-left origin. CGRect.toRect() is for AppKit coordinates.
        Rect(topLeftX: bounds.minX, topLeftY: bounds.minY, width: bounds.width, height: bounds.height)
    }
}

func getWindowServerWindow(_ windowId: UInt32, pid: Int32) -> WindowServerWindowInfo? {
    let state = signposter.beginInterval("observeWindowFrame", "pid: \(pid, privacy: .public)")
    defer { signposter.endInterval("observeWindowFrame", state) }
    if let info = PrivateWindowMetadata.read([windowId])?.first, info.windowId == windowId, info.pid == pid { return info }
    guard let records = CGWindowListCopyWindowInfo(.optionIncludingWindow, windowId) as? [[String: Any]],
          let record = records.first,
          let info = WindowServerWindowInfo(record),
          info.windowId == windowId, info.pid == pid
    else { return nil }
    return info
}

/// nil if WindowServer can't be queried. Unlike AX, a busy or quitting app can't delay or fake the answer
func windowServerWindowExists(_ windowId: UInt32) -> Bool? {
    guard let records = CGWindowListCopyWindowInfo(.optionIncludingWindow, windowId) as? [[String: Any]] else { return nil }
    return records.contains { ($0[kCGWindowNumber as String] as? UInt32) == windowId }
}

/// Normal windows (layer 0) on screen. Unlike getOnScreenWindowServerWindows, skips records that can't be read
func getOnScreenNormalWindows() -> [WindowServerWindowInfo] {
    let records = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
    return records.compactMap { WindowServerWindowInfo($0) }.filter { $0.layer == 0 }
}

func getOnScreenWindowServerWindows() -> [WindowServerWindowInfo]? {
    let state = signposter.beginInterval("observeNativeWindowOrder")
    defer { signposter.endInterval("observeNativeWindowOrder", state) }
    guard let records = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return nil }
    // Preserve front-to-back order. If metadata is incomplete, use the AX fallback for focus.
    var result: [WindowServerWindowInfo] = []
    for record in records {
        guard let info = WindowServerWindowInfo(record) else { return nil }
        result.append(info)
    }
    return result
}

func getWindowServerWindows(_ windowIds: [UInt32]) -> [WindowServerWindowInfo]? {
    guard !windowIds.isEmpty else { return [] }
    let state = signposter.beginInterval("observeLayoutWindowFrames")
    defer { signposter.endInterval("observeLayoutWindowFrames", state) }
    if let records = PrivateWindowMetadata.read(windowIds) { return records }
    // Unlike a bridged Swift array, this API expects CGWindowIDs stored directly as
    // pointer-sized integers, not CFNumbers. Nil callbacks ensure they aren't dereferenced.
    guard let ids = CFArrayCreateMutable(nil, windowIds.count, nil) else { return nil }
    for windowId in windowIds {
        unsafe CFArrayAppendValue(ids, UnsafeRawPointer(bitPattern: UInt(windowId)))
    }
    guard let records = CGWindowListCreateDescriptionFromArray(ids) as? [[String: Any]] else { return nil }
    return records.compactMap(WindowServerWindowInfo.init)
}

enum PrivateWindowMetadata {
    static let isEnabled = ProcessInfo.processInfo.environment["AEROSPACE_PRIVATE_WINDOW_QUERIES"] == "1"

    static func read(_ windowIds: [UInt32]) -> [WindowServerWindowInfo]? {
        guard isEnabled else { return nil }
        if windowIds.isEmpty { return [] }
        var output = Array(repeating: AeroSpaceWindowInfo(), count: windowIds.count)
        var count = 0
        let error = windowIds.withUnsafeBufferPointer { ids in
            output.withUnsafeMutableBufferPointer { records in
                unsafe AeroSpaceCopyWindowInfo(ids.baseAddress, ids.count, records.baseAddress, records.count, &count)
            }
        }
        guard error == .success else { return nil }
        return decode(output, count: count, windowIds: windowIds)
    }

    static func decode(_ output: [AeroSpaceWindowInfo], count: Int, windowIds: [UInt32]) -> [WindowServerWindowInfo]? {
        guard count >= 0, count <= output.count else { return nil }
        let requested = Set(windowIds)
        var records: [WindowServerWindowInfo] = []
        for record in output.prefix(count) {
            guard requested.contains(record.windowId), record.pid > 0,
                  let info = WindowServerWindowInfo(windowId: record.windowId, pid: record.pid, layer: Int(record.layer), bounds: record.bounds)
            else { return nil }
            records.append(info)
        }
        return records
    }
}

/// Capture already hidden windows together, before reconciling their placements. Missing
/// metadata falls back to the usual AX path for that window, without affecting the others.
@MainActor
func observeHiddenWindowFrames(_ windows: [MacWindow]) -> [UInt32: HiddenWindowFrameObservation] {
    let settled = windows.filter { $0.isHiddenInCorner && !$0.macApp.hasPendingFrame($0.windowId) }
    guard !settled.isEmpty,
          let records = getWindowServerWindows(settled.map(\.windowId))
    else { return [:] }
    var infos: [UInt32: WindowServerWindowInfo] = [:]
    for info in records { infos[info.windowId] = info }
    var result: [UInt32: HiddenWindowFrameObservation] = [:]
    for window in settled {
        if let info = infos[window.windowId], info.pid == window.macApp.pid {
            result[window.windowId] = HiddenWindowFrameObservation(info: info, precedingFrame: window.macApp.lastFrameJob(window.windowId))
        }
    }
    return result
}

struct HiddenWindowFrameObservation {
    let info: WindowServerWindowInfo
    let precedingFrame: RunLoopJob?
    func isCurrent(latestFrame: RunLoopJob?) -> Bool {
        precedingFrame === latestFrame && latestFrame?.isComplete != false
    }
}

/// macOS can clamp a corner move vertically to retain a reachable title bar.
/// Remember the observed result of that move, while correcting later external moves.
struct HiddenWindowPlacement {
    let target: CGPoint
    let frame: RunLoopJob
    private var acceptedBounds: CGRect?

    init(target: CGPoint, frame: RunLoopJob) {
        self.target = target
        self.frame = frame
    }

    mutating func matches(observation: HiddenWindowFrameObservation?, target: CGPoint, latestFrame: RunLoopJob?, monitors: [Rect]) -> Bool {
        guard self.target == target, frame === latestFrame, !frame.isCancelled,
              let observation, observation.isCurrent(latestFrame: latestFrame)
        else { return false }
        let bounds = observation.info.bounds
        guard bounds.origin.x == target.x, !monitors.isEmpty,
              monitors.allSatisfy({ monitor in
                  let screen = CGRect(x: monitor.topLeftX, y: monitor.topLeftY, width: monitor.width, height: monitor.height)
                  let visible = bounds.intersection(screen)
                  // A hide leaves at most the existing one-point border on any display.
                  return visible.isNull || visible.width <= 1 || visible.height <= 1
              })
        else { return false }
        if let acceptedBounds { return acceptedBounds == bounds }
        acceptedBounds = bounds
        return true
    }
}

struct WindowFrameUpdate: Equatable, Sendable {
    let topLeft: CGPoint?
    let size: CGSize?

    var isEmpty: Bool { topLeft == nil && size == nil }

    func skippingUnchangedValues(comparedTo bounds: CGRect?) -> WindowFrameUpdate {
        guard let bounds else { return self }
        let size = size == bounds.size ? nil : size
        // A resize may also move the window. Preserve the size/position/size workaround in that case.
        let topLeft = size == nil && topLeft == bounds.origin ? nil : topLeft
        return WindowFrameUpdate(topLeft: topLeft, size: size)
    }

    /// Apps keep their windows on whole points. Two tiles side by side on a monitor 2048 points wide are 1004.5 points
    /// wide each, and AppKit rounds such a frame its own way (the same width up or down, depending on the frame
    /// before it). The window then never has the requested frame, and every layout writes it again: four AX requests
    /// for a window that is already in place.
    /// Edges are rounded, not sizes, so the gap between two neighbors stays the same
    var onWholePoints: WindowFrameUpdate {
        guard let topLeft else {
            return WindowFrameUpdate(topLeft: nil, size: size.map { CGSize(width: $0.width.roundedHalfUp, height: $0.height.roundedHalfUp) })
        }
        let origin = CGPoint(x: topLeft.x.roundedHalfUp, y: topLeft.y.roundedHalfUp)
        return WindowFrameUpdate(topLeft: origin, size: size.map {
            CGSize(width: (topLeft.x + $0.width).roundedHalfUp - origin.x, height: (topLeft.y + $0.height).roundedHalfUp - origin.y)
        })
    }

    /// AppKit doesn't let an AX resize push a window past the right or the bottom edge of its screen: it clamps the
    /// size. So the size of a window that grows to the left or up (e.g. the right one of two tiles goes fullscreen)
    /// isn't accepted until the window has moved. With the size first, the window grows as far as the screen edge,
    /// moves, and only then gets its size: three steps on screen for an app that takes a frame or two for each
    /// request, and a game allocates its buffers twice. Such a window moves first.
    /// `screens` and `bounds` have the top left origin of AX
    func movesFirst(from bounds: CGRect, screens: [CGRect]) -> Bool {
        guard let topLeft, let size else { return false }
        let resizedInPlace = CGRect(origin: bounds.origin, size: size)
        if screens.contains(where: { $0.contains(resizedInPlace) }) { return false }
        // The window keeps its size until it has moved. It must not reach into another screen meanwhile: macOS
        // resizes windows that span screens by its own rules (https://github.com/nikitabobko/AeroSpace/issues/143)
        let onTheWay = CGRect(origin: topLeft, size: bounds.size).union(CGRect(origin: topLeft, size: size))
        return screens.contains { $0.contains(onTheWay) }
    }

    /// The AX requests that give the window its frame, in the order that shows the least of what is behind it.
    ///
    /// AX has a request for the position and one for the size, and an app shows the result of the first one by
    /// itself: at once, while whatever follows within the same frame shows up together, a frame later (or more: a
    /// resize is a layout). So the frame after the first request is on screen for a frame or two, with a game for
    /// every request. If that frame doesn't cover the place where the window is before and after, the wallpaper
    /// shows there. The right one of two tiles that goes fullscreen moved to the left half first, with the size of
    /// its tile, and its own half was bare until it had its size. On the way back it got its size first, in the
    /// left half.
    ///
    /// So the order is the one whose frames on the way cover that place best:
    /// - The position first, if the window covers the place from there (it shrinks to the right or down).
    /// - Past the edge first (`reachingPast`), for a window that grows to the left or up.
    /// - The size twice (`growingTwice`), if the edge is too far away for that.
    /// - The usual order if it leaves nothing bare, if the window isn't seen, and wherever AppKit's rule for the
    ///   size isn't known: with another screen in the way.
    ///
    /// The usual order asks for nothing but the position and the size that the window ends up with: sent to a window
    /// that has them already, it changes nothing. The other orders take the window somewhere else on the way
    /// (`isDetour`), so they need its real frame. `isSettled`: `bounds` are that. Right after a request they may
    /// still be the frame of before, and the window would leave its place and come back.
    /// `answersAtOnce`: the app doesn't take a frame for every request, see `nudged`.
    /// `screens` and `bounds` have the top left origin of AX
    func steps(
        from bounds: CGRect?,
        screens: [CGRect],
        isSeen: Bool = true,
        isSettled: Bool = true,
        answersAtOnce: Bool = true,
    ) -> [WindowFrameStep] {
        guard let topLeft, let size else {
            return [size.map(WindowFrameStep.resize), topLeft.map(WindowFrameStep.move)].compactMap { $0 }
        }
        let moveFirst: [WindowFrameStep] = [.move(topLeft), .resize(size)]
        // Set size and then the position. The order is important https://github.com/nikitabobko/AeroSpace/issues/143
        //                                                        https://github.com/nikitabobko/AeroSpace/issues/335
        let sizeFirst: [WindowFrameStep] = [.resize(size), .move(topLeft), .resize(size)]
        guard let bounds else { return sizeFirst }
        let usual = movesFirst(from: bounds, screens: screens) ? moveFirst : sizeFirst
        let target = CGRect(origin: topLeft, size: size)
        guard isSeen, isSettled, bounds.origin != topLeft, bounds.width > 0, bounds.height > 0,
              let screen = screens.first(where: { $0.contains(bounds) }), screen.contains(target)
        else { return usual }
        let route = WindowFrameRoute(from: bounds, to: target, on: screen, others: screens.filter { $0 != screen })
        guard let usualPath = route.path(usual), usualPath.bare > WindowFrameRoute.unseenStrip else { return usual }
        var best = usualPath
        let reachingPast = route.reachingPast
        for steps in [moveFirst, sizeFirst, reachingPast, route.growingTwice] {
            if let path = steps.flatMap(route.path), path.cost < best.cost { best = path }
        }
        return best.steps == reachingPast && answersAtOnce ? route.nudged(best.steps) : best.steps
    }

    /// The steps take the window somewhere else on the way. Sent to a window that has its frame already, they make
    /// it leave its place and come back
    func isDetour(_ steps: [WindowFrameStep]) -> Bool {
        steps.contains { step in
            switch step {
                case .move(let point): point != topLeft
                case .resize(let size): size != self.size
            }
        }
    }
}

/// One AX request of a frame change
enum WindowFrameStep: Equatable, Sendable {
    case move(CGPoint)
    case resize(CGSize)
}

/// The ways from one frame to another on one screen, and what each of them shows on the way: see
/// `WindowFrameUpdate.steps`
private struct WindowFrameRoute {
    let start: CGRect
    let target: CGRect
    let screen: CGRect
    let others: [CGRect]
    /// Where the window is before and after. Whatever shows up there on the way is a flash
    let kept: CGRect

    /// A strip this thin isn't seen in the frame or two that it's there
    static let unseenStrip: CGFloat = 1
    /// What one more request is worth, in points of the strip that it keeps covered. A game takes a frame for each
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
        let steps: [WindowFrameStep]
        /// The widest strip of `kept` that a frame on the way leaves uncovered
        let bare: CGFloat
        let resizes: Int
        var cost: CGFloat { bare + WindowFrameRoute.request * CGFloat(steps.count) + WindowFrameRoute.resize * CGFloat(resizes) }
    }

    /// nil if the steps don't lead to the target, or lead through another screen: macOS resizes a window that spans
    /// screens by its own rules (https://github.com/nikitabobko/AeroSpace/issues/143)
    func path(_ steps: [WindowFrameStep]) -> Path? {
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

    /// What AppKit makes of an AX request for a size. It works it out like a drag of the bottom right corner
    /// (`-[NSWindow _frame:resizedFromEdge:withDelta:withEvent:]`), and a drag stops at the edge of the screen
    /// (`_NSWindowComputeNormalMaxAllowedMovement`). Not for a window that is past that edge already: its edge goes
    /// wherever it's asked to. Read from AppKit of macOS 27.2, and checked on a window
    private func resize(_ frame: CGRect, to size: CGSize) -> CGRect {
        var result = frame
        result.size.width = size.width > frame.width && frame.maxX <= screen.maxX
            ? min(size.width, max(frame.width, screen.maxX - frame.minX))
            : size.width
        result.size.height = size.height > frame.height && frame.maxY <= screen.maxY
            ? min(size.height, max(frame.height, screen.maxY - frame.minY))
            : size.height
        return result
    }

    private func bareStrip(_ frame: CGRect) -> CGFloat {
        if kept.isNull || kept.isEmpty { return 0 }
        return max(
            (frame.minX - kept.minX).coerce(in: 0 ... kept.width),
            (kept.maxX - frame.maxX).coerce(in: 0 ... kept.width),
            (frame.minY - kept.minY).coerce(in: 0 ... kept.height),
            (kept.maxY - frame.maxY).coerce(in: 0 ... kept.height),
        )
    }

    /// How far the window is from reaching a point past the right and the bottom edge of the screen, where its size
    /// would be clamped
    private var reach: CGPoint {
        CGPoint(
            x: start.minX + target.width > screen.maxX ? screen.maxX + 1 - start.maxX : 0,
            y: start.minY + target.height > screen.maxY ? screen.maxY + 1 - start.maxY : 0,
        )
    }

    /// The window moves until it reaches a point past the edge, where its size isn't clamped, gets its size (it
    /// grows off screen), and moves to its place. With an outer gap of 13 points that's 14 points to the right or
    /// down: a strip that wide is bare on the way, instead of the whole place of the window.
    /// The size once more in the end, like in the usual order: for a window that didn't get it past the edge after
    /// all (its app keeps it on the screen, or clamps by a rule of its own). Any other window has it already
    var reachingPast: [WindowFrameStep]? {
        let reach = reach
        if reach == .zero { return nil }
        return [.move(start.origin + reach), .resize(target.size), .move(target.origin), .resize(target.size)]
    }

    /// For a window that is too far from the edge to reach past it: it grows as far as the edge (the size is clamped
    /// there), moves a point further, gets its size, and moves to its place. The window covers its place all the
    /// way, but its app lays it out twice
    var growingTwice: [WindowFrameStep]? {
        let grown = resize(start, to: target.size)
        if grown.size == target.size { return nil }
        let step = CGPoint(x: grown.width < target.width ? 1 : 0, y: grown.height < target.height ? 1 : 0)
        let past = start.origin + step
        return [.resize(target.size), .move(past), .resize(target.size), .move(target.origin), .resize(target.size)]
    }

    /// An app sends WindowServer its first change of a frame at once, and the changes that follow together, when
    /// the frame is over. So the move past the edge was on screen by itself until the window had its size: for
    /// three or four frames with an app that takes 40 ms to lay itself out. A move of one point before it takes
    /// that place: nobody sees it, and the move past the edge shows up with the size and the last move.
    /// Not for an app that takes a frame for every request (a game): it would only be one more frame
    func nudged(_ steps: [WindowFrameStep]) -> [WindowFrameStep] {
        let reach = reach
        if max(reach.x, reach.y) <= 1 { return steps } // The move past the edge is that small itself
        return [.move(start.origin + CGPoint(x: min(reach.x, 1), y: min(reach.y, 1)))] + steps
    }
}

extension CGFloat {
    /// Unlike `rounded()`, halves always go the same way. Two edges with a gap between them must not round apart
    fileprivate var roundedHalfUp: CGFloat { (self + 0.5).rounded(.down) }
}

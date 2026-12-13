@testable import AppBundle
import Common
import CoreGraphics
import XCTest

/// The frames are the ones of two tiles on a monitor 2048 points wide, with gaps of 13 points
final class WindowFrameUpdateTest: XCTestCase {
    private let screen = CGRect(x: 0, y: 0, width: 2048, height: 1152)
    private let fullscreen = CGRect(x: 13, y: 13, width: 2022, height: 1126)
    private let leftTile = CGRect(x: 13, y: 13, width: 1005, height: 1126)
    private let rightTile = CGRect(x: 1031, y: 13, width: 1004, height: 1126)

    func testTilesWithHalfPointsLandOnWholePointsAndKeepTheirGaps() {
        let left = update(CGRect(x: 13, y: 13, width: 1004.5, height: 1126)).onWholePoints
        let right = update(CGRect(x: 1030.5, y: 13, width: 1004.5, height: 1126)).onWholePoints
        XCTAssertEqual(left, update(leftTile))
        XCTAssertEqual(right, update(rightTile))
        XCTAssertEqual(rightTile.minX - leftTile.maxX, 13) // Inner gap
        XCTAssertEqual(screen.maxX - rightTile.maxX, 13) // Outer gap

        let top = update(CGRect(x: 13, y: 13, width: 2022, height: 556.5)).onWholePoints
        let bottom = update(CGRect(x: 13, y: 582.5, width: 2022, height: 556.5)).onWholePoints
        XCTAssertEqual(top, update(CGRect(x: 13, y: 13, width: 2022, height: 557)))
        XCTAssertEqual(bottom, update(CGRect(x: 13, y: 583, width: 2022, height: 556)))
    }

    func testWholePointsAreNotChanged() {
        for frame in [fullscreen, leftTile, rightTile, CGRect(x: -1920, y: -1080, width: 800, height: 600)] {
            XCTAssertEqual(update(frame).onWholePoints, update(frame))
        }
        XCTAssertEqual(WindowFrameUpdate(topLeft: nil, size: nil).onWholePoints, WindowFrameUpdate(topLeft: nil, size: nil))
    }

    func testHalvesRoundTheSameWayOnBothSidesOfZero() {
        // Two tiles on a monitor above the main one, with x from -1024 to 1024: the gap between them is around zero.
        // Rounding halves away from zero would move its edges apart
        let left = update(CGRect(x: -1011, y: -1139, width: 1004.5, height: 1126)).onWholePoints
        let right = update(CGRect(x: 6.5, y: -1139, width: 1004.5, height: 1126)).onWholePoints
        XCTAssertEqual(left, update(CGRect(x: -1011, y: -1139, width: 1005, height: 1126)))
        XCTAssertEqual(right, update(CGRect(x: 7, y: -1139, width: 1004, height: 1126)))
        XCTAssertEqual(right.topLeft.orDie().x - (left.topLeft.orDie().x + left.size.orDie().width), 13)
    }

    func testMoveOrResizeAloneIsRoundedToo() {
        XCTAssertEqual(
            WindowFrameUpdate(topLeft: CGPoint(x: 356.74, y: 12.5), size: nil).onWholePoints,
            WindowFrameUpdate(topLeft: CGPoint(x: 357, y: 13), size: nil),
        )
        XCTAssertEqual(
            WindowFrameUpdate(topLeft: nil, size: CGSize(width: 1334.52, height: 600.5)).onWholePoints,
            WindowFrameUpdate(topLeft: nil, size: CGSize(width: 1335, height: 601)),
        )
    }

    func testWholePointFrameOfATileIsNotWrittenAgain() {
        let requested = update(CGRect(x: 1030.5, y: 13, width: 1004.5, height: 1126))
        // What AppKit made of the half points. It never matched the request
        let roundedByApp = CGRect(x: 1030, y: 13, width: 1005, height: 1126)
        XCTAssertFalse(requested.skippingUnchangedValues(comparedTo: roundedByApp).isEmpty)
        XCTAssertTrue(requested.onWholePoints.skippingUnchangedValues(comparedTo: rightTile).isEmpty)
    }

    /// The right tile can't get the fullscreen size where it is: AppKit clamps it at the right edge of the screen
    func testWindowThatGrowsToTheLeftOrUpMovesFirst() {
        XCTAssertTrue(update(fullscreen).movesFirst(from: rightTile, screens: [screen]))
        let bottomTile = CGRect(x: 13, y: 583, width: 2022, height: 556)
        XCTAssertTrue(update(fullscreen).movesFirst(from: bottomTile, screens: [screen]))
        let bottomRightTile = CGRect(x: 1031, y: 583, width: 1004, height: 556)
        XCTAssertTrue(update(fullscreen).movesFirst(from: bottomRightTile, screens: [screen]))
        // The right tile takes space from the left one
        XCTAssertTrue(update(CGRect(x: 831, y: 13, width: 1204, height: 1126)).movesFirst(from: rightTile, screens: [screen]))
    }

    func testWindowThatFitsWhereItIsGetsItsSizeFirst() {
        XCTAssertFalse(update(fullscreen).movesFirst(from: leftTile, screens: [screen]))
        XCTAssertFalse(update(rightTile).movesFirst(from: fullscreen, screens: [screen]))
        XCTAssertFalse(update(leftTile).movesFirst(from: rightTile, screens: [screen]))
        XCTAssertFalse(update(fullscreen).movesFirst(from: fullscreen, screens: [screen]))
    }

    func testOnlyAFrameWithBothPositionAndSizeCanMoveFirst() {
        XCTAssertFalse(WindowFrameUpdate(topLeft: fullscreen.origin, size: nil).movesFirst(from: rightTile, screens: [screen]))
        XCTAssertFalse(WindowFrameUpdate(topLeft: nil, size: fullscreen.size).movesFirst(from: rightTile, screens: [screen]))
    }

    /// A window that reaches into another monitor while it waits for its size is the case of
    /// https://github.com/nikitabobko/AeroSpace/issues/143. The size goes first there, like before
    func testWindowDoesNotMoveFirstIfItWouldSpanMonitorsOnTheWay() {
        let left = CGRect(x: -1920, y: 0, width: 1920, height: 1080)
        // A wide window that hangs over the right edge of the main monitor gets a tile at the right edge of the left one
        let overhanging = CGRect(x: 1900, y: 13, width: 600, height: 600)
        let target = CGRect(x: -450, y: 13, width: 400, height: 600)
        XCTAssertFalse(update(target).movesFirst(from: overhanging, screens: [left, screen]))
        // A window taller than the monitor where it goes
        let leftFullscreen = CGRect(x: -1907, y: 13, width: 1894, height: 1054)
        XCTAssertFalse(update(leftFullscreen).movesFirst(from: rightTile, screens: [left, screen]))
        // A frame that fits no monitor
        XCTAssertFalse(update(CGRect(x: 13, y: 13, width: 3000, height: 1126)).movesFirst(from: rightTile, screens: [screen]))
        XCTAssertFalse(update(fullscreen).movesFirst(from: rightTile, screens: []))
    }

    func testWindowMovesFirstOnTheMonitorWhereItEndsUp() {
        let left = CGRect(x: -1920, y: 0, width: 1920, height: 1080)
        // From the right tile of the left monitor to its fullscreen
        let from = CGRect(x: -953, y: 13, width: 940, height: 1054)
        let target = CGRect(x: -1907, y: 13, width: 1894, height: 1054)
        XCTAssertTrue(update(target).movesFirst(from: from, screens: [left, screen]))
    }

    // MARK: - The order of the requests: what the window shows on the way

    private let bottomTile = CGRect(x: 13, y: 583, width: 2022, height: 556)
    private let bottomRightTile = CGRect(x: 1031, y: 583, width: 1004, height: 556)

    /// The right one of two tiles goes fullscreen. It used to move to the left half first, and its own half showed
    /// the wallpaper until it had its size
    func testWindowThatGrowsToTheLeftGetsItsSizePastTheEdgeOfTheScreen() {
        XCTAssertEqual(steps(from: rightTile, to: fullscreen), [
            .move(CGPoint(x: 1032, y: 13)), // Nobody sees a point. What follows shows up together
            .move(CGPoint(x: 1045, y: 13)), // The right edge of the window is at 2049: AppKit doesn't clamp its size
            .resize(fullscreen.size),
            .move(fullscreen.origin),
            .resize(fullscreen.size), // For an app that didn't let its window past the edge
        ])
        XCTAssertEqual(steps(from: bottomTile, to: fullscreen), [
            .move(CGPoint(x: 13, y: 584)),
            .move(CGPoint(x: 13, y: 597)),
            .resize(fullscreen.size),
            .move(fullscreen.origin),
            .resize(fullscreen.size),
        ])
        XCTAssertEqual(steps(from: bottomRightTile, to: fullscreen), [
            .move(CGPoint(x: 1032, y: 584)),
            .move(CGPoint(x: 1045, y: 597)),
            .resize(fullscreen.size),
            .move(fullscreen.origin),
            .resize(fullscreen.size),
        ])
        // `fullscreen --width 0.66`
        let centered = CGRect(x: 357, y: 13, width: 1334, height: 1126)
        XCTAssertEqual(steps(from: rightTile, to: centered), [
            .move(CGPoint(x: 1032, y: 13)),
            .move(CGPoint(x: 1045, y: 13)),
            .resize(centered.size),
            .move(centered.origin),
            .resize(centered.size),
        ])
    }

    /// And on the way back it got the size of its tile first, in the left half
    func testWindowThatShrinksToTheRightOrDownMovesFirst() {
        XCTAssertEqual(steps(from: fullscreen, to: rightTile), [.move(rightTile.origin), .resize(rightTile.size)])
        XCTAssertEqual(steps(from: fullscreen, to: bottomTile), [.move(bottomTile.origin), .resize(bottomTile.size)])
        XCTAssertEqual(steps(from: fullscreen, to: bottomRightTile), [.move(bottomRightTile.origin), .resize(bottomRightTile.size)])
        let centered = CGRect(x: 357, y: 13, width: 1334, height: 1126)
        XCTAssertEqual(steps(from: centered, to: rightTile), [.move(rightTile.origin), .resize(rightTile.size)])
    }

    /// A game shows the result of every request for a frame. The point that hides the move past the edge would be
    /// one more of them
    func testAppThatTakesAFrameForEveryRequestIsNotNudged() {
        XCTAssertEqual(steps(from: rightTile, to: fullscreen, answersAtOnce: false), [
            .move(CGPoint(x: 1045, y: 13)),
            .resize(fullscreen.size),
            .move(fullscreen.origin),
            .resize(fullscreen.size),
        ])
        XCTAssertEqual(
            steps(from: fullscreen, to: rightTile, answersAtOnce: false),
            [.move(rightTile.origin), .resize(rightTile.size)],
        )
    }

    func testWindowAtTheEdgeOfTheScreenReachesPastItWithOnePoint() {
        // No outer gaps: the move past the edge is the point that nobody sees
        let flushTile = CGRect(x: 1024, y: 0, width: 1024, height: 1152)
        let whole = CGRect(x: 0, y: 0, width: 2048, height: 1152)
        XCTAssertEqual(steps(from: flushTile, to: whole), [
            .move(CGPoint(x: 1025, y: 0)),
            .resize(whole.size),
            .move(whole.origin),
            .resize(whole.size),
        ])
    }

    func testOrderThatLeavesNothingBareStaysAsItIs() {
        let sizeFirst = { (frame: CGRect) -> [WindowFrameStep] in [.resize(frame.size), .move(frame.origin), .resize(frame.size)] }
        // The left tile: its position doesn't change
        XCTAssertEqual(steps(from: leftTile, to: fullscreen), sizeFirst(fullscreen))
        XCTAssertEqual(steps(from: fullscreen, to: leftTile), sizeFirst(leftTile))
        // `fullscreen --width 0.66` on the left tile: with its new size it still covers the part that it keeps
        let centered = CGRect(x: 357, y: 13, width: 1334, height: 1126)
        XCTAssertEqual(steps(from: leftTile, to: centered), sizeFirst(centered))
        XCTAssertEqual(steps(from: centered, to: leftTile), sizeFirst(leftTile))
        // Two tiles trade places: there is no place that the window covers before and after
        XCTAssertEqual(steps(from: leftTile, to: rightTile), sizeFirst(rightTile))
        XCTAssertEqual(steps(from: rightTile, to: leftTile), sizeFirst(leftTile))
    }

    /// The middle one of three columns is 677 points from the right edge of the screen: a move past it would leave
    /// the whole column bare. With the size first, clamped at that edge, the window covers its column all the way
    func testWindowThatIsFarFromTheEdgeGrowsTwice() {
        let middle = CGRect(x: 690, y: 13, width: 668, height: 1126)
        XCTAssertEqual(steps(from: middle, to: fullscreen), [.resize(fullscreen.size), .move(fullscreen.origin), .resize(fullscreen.size)])
        // A tile in the lower right quarter, with a neighbor on its right. With the size that fits from where it is
        // (1017 x 569), the window doesn't cover its tile from the top left corner of the screen. So it gets all of
        // its size where it is: clamped, a point further, and again
        let inner = CGRect(x: 1031, y: 583, width: 495, height: 556)
        XCTAssertEqual(steps(from: inner, to: fullscreen), [
            .resize(fullscreen.size),
            .move(CGPoint(x: 1032, y: 584)),
            .resize(fullscreen.size),
            .move(fullscreen.origin),
            .resize(fullscreen.size),
        ])
        // Only its height is clamped
        let lowerLeft = CGRect(x: 13, y: 583, width: 1005, height: 556)
        XCTAssertEqual(steps(from: lowerLeft, to: CGRect(x: 13, y: 13, width: 1005, height: 1126)).first, .move(CGPoint(x: 13, y: 584)))
    }

    /// One more request is worth it for a strip of more than 16 points, not for less: the split between two tiles
    /// that follows the mouse moves a few points at a time
    func testSmallChangeTakesTheFewestRequests() {
        // Less than the outer gap: the size fits where the window is
        let fivePointsWider = CGRect(x: 1026, y: 13, width: 1009, height: 1126)
        XCTAssertEqual(
            steps(from: rightTile, to: fivePointsWider),
            [.resize(fivePointsWider.size), .move(fivePointsWider.origin), .resize(fivePointsWider.size)],
        )
        let twentyPointsWider = CGRect(x: 1011, y: 13, width: 1024, height: 1126)
        XCTAssertEqual(steps(from: rightTile, to: twentyPointsWider), [.move(twentyPointsWider.origin), .resize(twentyPointsWider.size)])
        let fiftyPointsWider = CGRect(x: 981, y: 13, width: 1054, height: 1126)
        XCTAssertEqual(steps(from: rightTile, to: fiftyPointsWider), [
            .move(CGPoint(x: 1032, y: 13)),
            .move(CGPoint(x: 1045, y: 13)),
            .resize(fiftyPointsWider.size),
            .move(fiftyPointsWider.origin),
            .resize(fiftyPointsWider.size),
        ])
        // One point of the tile is bare on the way: nobody sees that
        let narrower = CGRect(x: 1032, y: 13, width: 1003, height: 1126)
        XCTAssertEqual(steps(from: rightTile, to: narrower), [.resize(narrower.size), .move(narrower.origin), .resize(narrower.size)])
    }

    func testWindowDoesNotReachPastTheEdgeIntoAnotherScreen() {
        // The right tile of the left monitor would reach into the main one: the order of before
        let left = CGRect(x: -1920, y: 0, width: 1920, height: 1080)
        let from = CGRect(x: -953, y: 13, width: 940, height: 1054)
        let target = CGRect(x: -1907, y: 13, width: 1894, height: 1054)
        XCTAssertEqual(steps(from: from, to: target, screens: [left, screen]), [.move(target.origin), .resize(target.size)])
        // And back: with its size of before, the window would reach from its tile into the main monitor
        XCTAssertEqual(
            steps(from: target, to: from, screens: [left, screen]),
            [.resize(from.size), .move(from.origin), .resize(from.size)],
        )
        // The right tile of the main monitor has no screen on its right
        XCTAssertEqual(steps(from: rightTile, to: fullscreen, screens: [left, screen]).count, 5)
        XCTAssertEqual(steps(from: fullscreen, to: rightTile, screens: [left, screen]), [.move(rightTile.origin), .resize(rightTile.size)])
    }

    func testWindowThatIsNotOnOneScreenGetsTheOrderOfBefore() {
        let sizeFirst: [WindowFrameStep] = [.resize(rightTile.size), .move(rightTile.origin), .resize(rightTile.size)]
        // Hidden in the corner of the screen
        let hidden = CGRect(x: 2047, y: 1151, width: 2022, height: 1126)
        XCTAssertEqual(steps(from: hidden, to: rightTile), sizeFirst)
        // WindowServer doesn't know the window
        XCTAssertEqual(update(rightTile).steps(from: nil, screens: [screen]), sizeFirst)
        XCTAssertEqual(steps(from: fullscreen, to: rightTile, screens: []), sizeFirst)
        // A frame that doesn't fit its screen
        let tooWide = CGRect(x: 13, y: 13, width: 3000, height: 1126)
        XCTAssertEqual(steps(from: rightTile, to: tooWide), [.resize(tooWide.size), .move(tooWide.origin), .resize(tooWide.size)])
    }

    /// A new window gets its frame behind the curtain: nothing of it shows on the way
    func testWindowThatIsNotSeenGetsTheOrderOfBefore() {
        XCTAssertEqual(
            update(fullscreen).steps(from: rightTile, screens: [screen], isSeen: false),
            [.move(fullscreen.origin), .resize(fullscreen.size)],
        )
        XCTAssertEqual(
            update(rightTile).steps(from: fullscreen, screens: [screen], isSeen: false),
            [.resize(rightTile.size), .move(rightTile.origin), .resize(rightTile.size)],
        )
    }

    /// The refresh that follows a change of a frame asks for the same frame again. If WindowServer doesn't have it
    /// yet, the window must not go past the edge once more: it would leave its place and come back
    func testWindowThatWasJustAskedForAFrameGetsTheOrderOfBefore() {
        XCTAssertEqual(
            update(fullscreen).steps(from: rightTile, screens: [screen], isSettled: false),
            [.move(fullscreen.origin), .resize(fullscreen.size)],
        )
        XCTAssertEqual(
            update(rightTile).steps(from: fullscreen, screens: [screen], isSettled: false),
            [.resize(rightTile.size), .move(rightTile.origin), .resize(rightTile.size)],
        )
    }

    /// Only the orders that go past the edge, or grow twice, are worth a question about where the window really is
    func testOnlyAnOrderWithAPlaceOnTheWayIsADetour() {
        let toFullscreen = update(fullscreen)
        XCTAssertTrue(toFullscreen.isDetour(steps(from: rightTile, to: fullscreen)))
        XCTAssertTrue(toFullscreen.isDetour(steps(from: rightTile, to: fullscreen, answersAtOnce: false)))
        XCTAssertTrue(toFullscreen.isDetour(steps(from: CGRect(x: 1031, y: 583, width: 495, height: 556), to: fullscreen)))
        XCTAssertFalse(toFullscreen.isDetour(steps(from: leftTile, to: fullscreen)))
        XCTAssertFalse(toFullscreen.isDetour(toFullscreen.steps(from: rightTile, screens: [screen], isSettled: false)))
        XCTAssertFalse(toFullscreen.isDetour(steps(from: CGRect(x: 690, y: 13, width: 668, height: 1126), to: fullscreen)))
        XCTAssertFalse(update(rightTile).isDetour(steps(from: fullscreen, to: rightTile)))
        XCTAssertFalse(WindowFrameUpdate(topLeft: fullscreen.origin, size: nil).isDetour([.move(fullscreen.origin)]))
    }

    func testMoveOrResizeAloneIsOneRequest() {
        XCTAssertEqual(WindowFrameUpdate(topLeft: fullscreen.origin, size: nil).steps(from: rightTile, screens: [screen]), [.move(fullscreen.origin)])
        XCTAssertEqual(WindowFrameUpdate(topLeft: nil, size: fullscreen.size).steps(from: rightTile, screens: [screen]), [.resize(fullscreen.size)])
        XCTAssertEqual(WindowFrameUpdate(topLeft: nil, size: nil).steps(from: rightTile, screens: [screen]), [])
    }

    func testAppThatAnswersAMoveAFrameLaterTwiceInARowTakesAFrameForEveryRequest() {
        let pace = AnswerPace()
        let start = ContinuousClock.now
        XCTAssertTrue(pace.answersAtOnce(now: start))
        pace.sawMoveRightAfterAnother(answeredAfter: .milliseconds(27), now: start) // Any app can be busy once
        XCTAssertTrue(pace.answersAtOnce(now: start))
        pace.sawMoveRightAfterAnother(answeredAfter: .milliseconds(17), now: start) // A game, between two frames
        XCTAssertFalse(pace.answersAtOnce(now: start))
        // Ten minutes later it's asked the same way once more, and one answer is enough: nothing spoke against it
        XCTAssertFalse(pace.answersAtOnce(now: start + .seconds(599)))
        XCTAssertTrue(pace.answersAtOnce(now: start + .seconds(600)))
        pace.sawMoveRightAfterAnother(answeredAfter: .milliseconds(30), now: start + .seconds(601))
        XCTAssertFalse(pace.answersAtOnce(now: start + .seconds(602)))
    }

    func testAppThatAnswersAMoveAtOnceIsNoLongerTakenForAGame() {
        let pace = AnswerPace()
        let start = ContinuousClock.now
        pace.sawMoveRightAfterAnother(answeredAfter: .milliseconds(40), now: start)
        pace.sawMoveRightAfterAnother(answeredAfter: .milliseconds(2), now: start) // Ghostty, Zen
        pace.sawMoveRightAfterAnother(answeredAfter: .milliseconds(40), now: start)
        XCTAssertTrue(pace.answersAtOnce(now: start)) // Not twice in a row
        pace.sawMoveRightAfterAnother(answeredAfter: .milliseconds(40), now: start)
        XCTAssertFalse(pace.answersAtOnce(now: start))
        pace.sawMoveRightAfterAnother(answeredAfter: .milliseconds(1), now: start)
        XCTAssertTrue(pace.answersAtOnce(now: start))
    }

    private func update(_ frame: CGRect) -> WindowFrameUpdate { WindowFrameUpdate(topLeft: frame.origin, size: frame.size) }

    private func steps(from: CGRect, to: CGRect, screens: [CGRect]? = nil, answersAtOnce: Bool = true) -> [WindowFrameStep] {
        update(to).steps(from: from, screens: screens ?? [screen], answersAtOnce: answersAtOnce)
    }
}

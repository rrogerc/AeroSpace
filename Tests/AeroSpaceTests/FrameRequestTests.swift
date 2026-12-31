import ApplicationServices
import Testing

@testable import AeroSpace

/// Two tiles on a monitor 2048 points wide, with gaps of 13 points
@Suite struct FrameRequestTests {
    private let screen = CGRect(x: 0, y: 0, width: 2048, height: 1152)
    private let fullscreen = CGRect(x: 13, y: 13, width: 2022, height: 1126)
    private let leftTile = CGRect(x: 13, y: 13, width: 1005, height: 1126)
    private let rightTile = CGRect(x: 1031, y: 13, width: 1004, height: 1126)
    private let bottomTile = CGRect(x: 13, y: 583, width: 2022, height: 556)

    private func request(_ frame: CGRect) -> FrameRequest { FrameRequest(origin: frame.origin, size: frame.size) }

    private func steps(
        from: CGRect, to: CGRect, screens: [CGRect]? = nil, isSettled: Bool = true, answersAtOnce: Bool = true
    ) -> [FrameRequest.Step] {
        request(to).steps(from: from, screens: screens ?? [screen], isSettled: isSettled, answersAtOnce: answersAtOnce)
    }

    @Test func halfPointsAreRoundedWithoutChangingTheGaps() {
        let left = request(CGRect(x: 13, y: 13, width: 1004.5, height: 1126)).onWholePoints
        let right = request(CGRect(x: 1030.5, y: 13, width: 1004.5, height: 1126)).onWholePoints
        #expect(left == request(leftTile))
        #expect(right == request(rightTile))
        #expect(rightTile.minX - leftTile.maxX == 13 && screen.maxX - rightTile.maxX == 13)
        // Around zero too, on a monitor above the main one
        #expect(
            request(CGRect(x: -1011, y: 0, width: 1004.5, height: 9)).onWholePoints
                == request(CGRect(x: -1011, y: 0, width: 1005, height: 9)))
        #expect(
            request(CGRect(x: 6.5, y: 0, width: 1004.5, height: 9)).onWholePoints
                == request(CGRect(x: 7, y: 0, width: 1004, height: 9)))
    }

    @Test func whatTheWindowHasIsNotAskedForAgain() {
        #expect(request(rightTile).without(unchangedFrom: rightTile).isEmpty)
        #expect(
            request(rightTile).without(unchangedFrom: rightTile.offsetBy(dx: 5, dy: 0))
                == FrameRequest(origin: rightTile.origin))
        #expect(request(rightTile).without(unchangedFrom: leftTile) == request(rightTile))  // A resize can move it too
    }

    /// The right tile goes fullscreen. AppKit clamps the size at the edge of the screen, unless the window is past it
    @Test func aWindowThatGrowsToTheLeftGoesPastTheEdge() {
        #expect(
            steps(from: rightTile, to: fullscreen) == [
                .move(CGPoint(x: 1032, y: 13)),  // Nobody sees a point, and what follows shows up together
                .move(CGPoint(x: 1045, y: 13)),
                .resize(fullscreen.size),
                .move(fullscreen.origin),
                .resize(fullscreen.size),  // For an app that didn't let its window past the edge
            ])
        #expect(
            steps(from: bottomTile, to: fullscreen).prefix(2) == [
                .move(CGPoint(x: 13, y: 584)), .move(CGPoint(x: 13, y: 597)),
            ])
    }

    /// The point that hides the move past the edge would be one more frame of a game
    @Test func aGameIsSparedOneRequest() {
        #expect(steps(from: rightTile, to: fullscreen, answersAtOnce: false).first == .move(CGPoint(x: 1045, y: 13)))
    }

    @Test func aWindowThatShrinksToTheRightMovesFirst() {
        #expect(steps(from: fullscreen, to: rightTile) == [.move(rightTile.origin), .resize(rightTile.size)])
        #expect(steps(from: fullscreen, to: bottomTile) == [.move(bottomTile.origin), .resize(bottomTile.size)])
    }

    @Test func theUsualOrderIsFineWhereNothingShows() {
        for (from, to) in [(leftTile, fullscreen), (fullscreen, leftTile), (leftTile, rightTile)] {
            #expect(steps(from: from, to: to) == [.resize(to.size), .move(to.origin), .resize(to.size)])
        }
    }

    @Test func aTileFarFromTheEdgeGrowsTwice() {
        let inner = CGRect(x: 1031, y: 583, width: 495, height: 556)
        #expect(
            steps(from: inner, to: fullscreen) == [
                .resize(fullscreen.size), .move(CGPoint(x: 1032, y: 584)), .resize(fullscreen.size),
                .move(fullscreen.origin), .resize(fullscreen.size),
            ])
    }

    /// The divider between two tiles follows the mouse a few points at a time
    @Test func aSmallChangeTakesFewRequests() {
        let wider = CGRect(x: 1011, y: 13, width: 1024, height: 1126)
        #expect(steps(from: rightTile, to: wider) == [.move(wider.origin), .resize(wider.size)])
    }

    @Test func noDetourWithoutTheRealFrameOrThroughAnotherScreen() {
        let usual: [FrameRequest.Step] = [.move(fullscreen.origin), .resize(fullscreen.size)]
        #expect(steps(from: rightTile, to: fullscreen, isSettled: false) == usual)
        #expect(steps(from: rightTile, to: fullscreen, screens: [screen, screen.offsetBy(dx: 2048, dy: 0)]) == usual)
        #expect(request(fullscreen).isDetour(steps(from: rightTile, to: fullscreen)))
        #expect(!request(fullscreen).isDetour(usual))
        // Hidden in the corner
        #expect(steps(from: CGRect(x: 2047, y: 1120, width: 2022, height: 1126), to: rightTile).count == 3)
    }

    @Test func anAppThatIsSlowTwiceInARowTakesAFrameForEveryRequest() {
        var pace = AnswerPace()
        let start = ContinuousClock.now
        pace.sawMoveAfterMove(answeredAfter: .milliseconds(27), now: start)  // Any app can be busy once
        #expect(pace.answersAtOnce(now: start))
        pace.sawMoveAfterMove(answeredAfter: .milliseconds(17), now: start)
        #expect(!pace.answersAtOnce(now: start + .seconds(599)))
        #expect(pace.answersAtOnce(now: start + .seconds(600)))
        pace.sawMoveAfterMove(answeredAfter: .milliseconds(1), now: start)
        #expect(pace.answersAtOnce(now: start))
    }
}

@Suite struct AnimationsTests {
    /// What an app was asked and told, in order
    private final class Log {
        var isOn: Bool
        var error = AXError.success
        var events: [String] = []

        init(isOn: Bool) { self.isOn = isOn }

        func batches(_ count: Int, _ animations: inout Animations) -> [String] {
            events = []
            for _ in 0..<count {
                animations.suppress()
                animations.suppress()  // Every frame of the batch says so
                events.append("frames")
                animations.restore()
            }
            return events
        }
    }

    private func animations(_ log: Log, answersToWrites: AXError = .success) -> Animations {
        Animations(
            read: {
                log.events.append("read")
                return (log.error, log.isOn)
            },
            write: {
                log.events.append($0 ? "on" : "off")
                log.isOn = $0
                return answersToWrites
            })
    }

    @Test func framesAreSentWithoutAnimations() {
        let log = Log(isOn: true)
        var animations = animations(log)
        #expect(log.batches(1, &animations) == ["read", "off", "frames", "on"])
    }

    /// A game takes a frame or two to answer
    @Test func framesDoNotWaitForAnAnswerThatWasNoTheLastTime() {
        let log = Log(isOn: false)
        var animations = animations(log)
        #expect(log.batches(3, &animations) == ["read", "frames", "frames", "read", "frames", "read"])
        log.isOn = true  // Another app has enabled it
        #expect(log.batches(2, &animations) == ["frames", "read", "read", "off", "frames", "on"])
    }

    /// It says "not implemented" when it's told to disable the attribute, and does it
    @Test func zenIsAskedEveryTime() {
        let log = Log(isOn: true)
        var animations = animations(log, answersToWrites: .notImplemented)
        #expect(log.batches(2, &animations) == ["read", "off", "frames", "read", "frames"])
        log.isOn = true  // Zen has created a window
        #expect(log.batches(1, &animations) == ["read", "off", "frames"])
    }

    @Test func onlyAnAppWithoutTheAttributeIsNeverAskedAgain() {
        for (error, times) in [(AXError.attributeUnsupported, 1), (.noValue, 1), (.cannotComplete, 3)] {
            let log = Log(isOn: false)
            log.error = error
            var animations = animations(log)
            #expect(log.batches(3, &animations).filter { $0 == "read" }.count == times)
        }
    }
}

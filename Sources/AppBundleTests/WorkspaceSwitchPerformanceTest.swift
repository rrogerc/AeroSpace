@testable import AppBundle
import CoreGraphics
import Common
import XCTest

@MainActor
final class WorkspaceSwitchPerformanceTest: XCTestCase {
    override func setUp() async throws {
        setUpWorkspacesForTests()
        updateFocusCache(nil)
    }

    func testWindowServerBoundsUseTopLeftCoordinatesIncludingNegativeMonitors() throws {
        let info = try XCTUnwrap(WindowServerWindowInfo(record(bounds: CGRect(x: -1920, y: -1080, width: 800, height: 600))))
        XCTAssertEqual(info.rect.topLeftCorner, CGPoint(x: -1920, y: -1080))
        XCTAssertEqual(info.rect.size, CGSize(width: 800, height: 600))
    }

    func testRejectsIncompleteAndInvalidWindowServerBounds() {
        XCTAssertNil(WindowServerWindowInfo([:]))
        for bounds in [
            CGRect(x: 0, y: 0, width: 0, height: 600),
            CGRect(x: 0, y: 0, width: -800, height: 600),
            CGRect(x: 0, y: CGFloat.infinity, width: 800, height: 600),
            CGRect(x: 0, y: 0, width: 800, height: CGFloat.nan),
        ] {
            XCTAssertNil(WindowServerWindowInfo(record(bounds: bounds)))
        }
        var missingOwner = record()
        missingOwner[kCGWindowOwnerPID as String] = nil
        XCTAssertNil(WindowServerWindowInfo(missingOwner))
    }

    func testCommandCanReuseConfirmedNativeFocus() throws {
        let window = focusedWindow()
        let windows = try [XCTUnwrap(WindowServerWindowInfo(record()))]
        XCTAssertTrue(cachedNativeFocusedWindow(frontmostPid: 0, windows: windows) === window)
    }

    func testCommandAsksTheAppWhenAnotherAppOrWindowIsFrontmost() throws {
        _ = focusedWindow()
        let windows = try [XCTUnwrap(WindowServerWindowInfo(record()))]
        XCTAssertNil(cachedNativeFocusedWindow(frontmostPid: 99, windows: windows))
        XCTAssertNil(cachedNativeFocusedWindow(frontmostPid: nil, windows: windows))
        let newWindow = try XCTUnwrap(WindowServerWindowInfo(record(windowId: 2)))
        XCTAssertNil(cachedNativeFocusedWindow(frontmostPid: 0, windows: [newWindow] + windows))
        XCTAssertNil(cachedNativeFocusedWindow(frontmostPid: 0, windows: []))
    }

    func testCommandAsksTheAppAboutPopupOrUnconfirmedFocus() throws {
        let window = focusedWindow()
        let popup = try XCTUnwrap(WindowServerWindowInfo(record(windowId: 2, layer: 3)))
        let nativeWindow = try XCTUnwrap(WindowServerWindowInfo(record()))
        XCTAssertNil(cachedNativeFocusedWindow(frontmostPid: 0, windows: [popup, nativeWindow]))
        window.isHiddenInCornerForTest = true
        XCTAssertNil(cachedNativeFocusedWindow(frontmostPid: 0, windows: [nativeWindow]))
        window.isHiddenInCornerForTest = false
        updateFocusCache(nil)
        XCTAssertNil(cachedNativeFocusedWindow(frontmostPid: 0, windows: [nativeWindow]))
    }

    /// A game stays frontmost after a switch to an empty workspace, and it takes long to answer AX with its window off
    /// screen. The switch back to it must not wait for the answer
    func testCommandDoesNotAskFrontmostAppThatShowsNoWindow() throws {
        frontmostPidForTests = TestApp.shared.pid
        let game = focusedWindow()
        let empty = Workspace.get(byName: "empty")
        XCTAssertTrue(empty.focusWorkspace())
        let otherApp = try [XCTUnwrap(WindowServerWindowInfo(record(windowId: 2, pid: 99)))]
        XCTAssertTrue(isNativeFocusOffScreen(frontmostPid: TestApp.shared.pid, windows: otherApp))
        XCTAssertTrue(isNativeFocusOffScreen(frontmostPid: TestApp.shared.pid, windows: []))

        XCTAssertTrue(lastKnownNativeFocusedWindow === game)
        updateFocusCache(lastKnownNativeFocusedWindow)
        XCTAssertTrue(focus.workspace === empty) // The answer of the last sync doesn't bring the game's workspace back
        XCTAssertNil(focus.windowOrNil)
    }

    func testCommandAsksFrontmostAppThatShowsWindowOrWasNotSynced() throws {
        XCTAssertFalse(isNativeFocusOffScreen(frontmostPid: TestApp.shared.pid, windows: [])) // Not synced yet
        frontmostPidForTests = TestApp.shared.pid
        _ = focusedWindow()
        let window = try XCTUnwrap(WindowServerWindowInfo(record()))
        let popup = try XCTUnwrap(WindowServerWindowInfo(record(windowId: 2, layer: 3)))
        XCTAssertFalse(isNativeFocusOffScreen(frontmostPid: TestApp.shared.pid, windows: [window]))
        XCTAssertFalse(isNativeFocusOffScreen(frontmostPid: TestApp.shared.pid, windows: [popup])) // Maybe a new window
        // Another app was activated since the sync (e.g. cmd-tab to an app of a hidden workspace)
        XCTAssertFalse(isNativeFocusOffScreen(frontmostPid: 99, windows: []))
        XCTAssertFalse(isNativeFocusOffScreen(frontmostPid: nil, windows: []))
    }

    /// An app that is busy answers late: with a request of the refresh that followed the previous command, if
    /// WindowServer makes the app wait (half a second, when another app left a transaction unfinished). A workspace
    /// switch doesn't depend on which window has the focus, so it doesn't wait for the answer
    func testWorkspaceSwitchDoesNotWaitForFrontmostAppThatAnswersLate() async throws {
        let window = focusedWindow()
        let other = TestWindow.new(id: 2, parent: focus.workspace.rootTilingContainer)
        let app = SlowTestApp(answer: other)
        appForTests = app
        defer { appForTests = nil }

        let answer = try await getNativeFocusedWindowBeforeCommand(.cancellable, patience: .milliseconds(20))
        XCTAssertNil(answer)
        XCTAssertTrue(app.isAsked)
        // Nothing was learned, so nothing changes
        XCTAssertTrue(lastKnownNativeFocusedWindow === window)
        XCTAssertTrue(focus.windowOrNil === window)

        // The answer comes when the switch is over. It's not the answer to anybody's question anymore
        app.release()
        await app.finished()
        XCTAssertTrue(app.wasCancelled)
        XCTAssertTrue(focus.windowOrNil === window)
    }

    func testWorkspaceSwitchTakesTheAnswerOfFrontmostAppThatAnswersInTime() async throws {
        _ = focusedWindow()
        let other = TestWindow.new(id: 2, parent: focus.workspace.rootTilingContainer)
        let app = SlowTestApp(answer: other)
        app.release() // Answers at once
        appForTests = app
        defer { appForTests = nil }

        let answer = try await getNativeFocusedWindowBeforeCommand(.cancellable, patience: .seconds(5))
        XCTAssertTrue(try XCTUnwrap(answer).window === other)
        XCTAssertFalse(app.wasCancelled)
    }

    /// `close` or `fullscreen` act on the focused window, so they need to know which one it is
    func testCommandThatActsOnTheFocusedWindowWaitsForFrontmostApp() async throws {
        _ = focusedWindow()
        let other = TestWindow.new(id: 2, parent: focus.workspace.rootTilingContainer)
        let app = SlowTestApp(answer: other)
        appForTests = app
        defer { appForTests = nil }

        let lateAnswer = Task.startUnstructured { @MainActor in
            try await Task.sleep(for: .milliseconds(60))
            XCTAssertTrue(app.isAsked)
            XCTAssertFalse(app.hasAnswered) // The command is still waiting
            app.release()
        }
        let answer = try await getNativeFocusedWindowBeforeCommand(.cancellable)
        try await lateAnswer.value
        XCTAssertTrue(try XCTUnwrap(answer).window === other)
    }

    func testOldFocusReplyStaysStaleAfterSwitchingAwayAndBack() {
        let original = focus.workspace
        let token = NativeFocusRefreshToken()
        XCTAssertTrue(token.isCurrent)
        _ = Workspace.get(byName: "other").focusWorkspace()
        XCTAssertFalse(token.isCurrent)
        _ = original.focusWorkspace()
        XCTAssertFalse(token.isCurrent)
    }

    func testVisibleNativeSingleWindowDoesNotNeedASlowAxFocusReply() throws {
        let window = TestWindow.new(id: 1, parent: focus.workspace.rootTilingContainer)
        _ = window.focusWindow()
        let windows = try [XCTUnwrap(WindowServerWindowInfo(record()))]
        let gate = NativeVisibilityGate()
        gate.complete(true)
        XCTAssertNil(cachedNativeFocusedWindow(frontmostPid: 0, windows: windows))
        XCTAssertTrue(cachedNativeFocusedWindow(frontmostPid: 0, windows: windows, nativeVisibility: gate, appWindowCount: 1) === window)
    }

    func testNativeFocusShortcutStillRejectsUnacknowledgedMovesAndMultipleWindows() throws {
        let window = TestWindow.new(id: 1, parent: focus.workspace.rootTilingContainer)
        _ = window.focusWindow()
        let windows = try [XCTUnwrap(WindowServerWindowInfo(record()))]
        let gate = NativeVisibilityGate()
        XCTAssertNil(cachedNativeFocusedWindow(frontmostPid: 0, windows: windows, nativeVisibility: gate, appWindowCount: 1))
        gate.complete(true)
        XCTAssertNil(cachedNativeFocusedWindow(frontmostPid: 0, windows: windows, nativeVisibility: gate, appWindowCount: 2))
        gate.cancel()
        XCTAssertNil(cachedNativeFocusedWindow(frontmostPid: 0, windows: windows, nativeVisibility: gate, appWindowCount: 1))
    }

    func testNativeFocusShortcutDoesNotMistakeAPopupOrDifferentWindowForTheTarget() throws {
        let window = TestWindow.new(id: 1, parent: focus.workspace.rootTilingContainer)
        _ = window.focusWindow()
        let gate = NativeVisibilityGate()
        gate.complete(true)
        let windows = try [XCTUnwrap(WindowServerWindowInfo(record()))]
        XCTAssertNil(cachedNativeFocusedWindow(frontmostPid: 99, windows: windows, nativeVisibility: gate, appWindowCount: 1))
        for front in [record(windowId: 2), record(windowId: 3, layer: 3)] {
            let changed = try [XCTUnwrap(WindowServerWindowInfo(front))] + windows
            XCTAssertNil(cachedNativeFocusedWindow(frontmostPid: 0, windows: changed, nativeVisibility: gate, appWindowCount: 1))
        }
    }

    func testNoOpFocusDoesNotInvalidateRefresh() {
        let token = NativeFocusRefreshToken()
        _ = focus.workspace.focusWorkspace()
        XCTAssertTrue(token.isCurrent)
    }

    func testSwitchWithSameSizeNeedsOnlyPositionWrite() {
        let bounds = CGRect(x: 2047, y: 1120, width: 800, height: 600)
        let update = WindowFrameUpdate(topLeft: CGPoint(x: 13, y: 13), size: bounds.size)
        XCTAssertEqual(update.skippingUnchangedValues(comparedTo: bounds), WindowFrameUpdate(topLeft: update.topLeft, size: nil))
    }

    func testSkipsOnlyObservedUnchangedFrames() {
        let bounds = CGRect(x: 13, y: 13, width: 800, height: 600)
        let update = WindowFrameUpdate(topLeft: bounds.origin, size: bounds.size)
        XCTAssertTrue(update.skippingUnchangedValues(comparedTo: bounds).isEmpty)
        // A later mouse drag must be corrected even when the requested frame did not change.
        let dragged = CGRect(x: 300, y: 200, width: 800, height: 600)
        XCTAssertEqual(update.skippingUnchangedValues(comparedTo: dragged), WindowFrameUpdate(topLeft: bounds.origin, size: nil))
        XCTAssertEqual(update.skippingUnchangedValues(comparedTo: nil), update)
    }

    func testHiddenFrameObservationDoesNotSurviveAQueuedOrCompletedNewMove() throws {
        let oldMove = RunLoopJob(.cancellable)
        oldMove.complete()
        let observation = HiddenWindowFrameObservation(info: try XCTUnwrap(WindowServerWindowInfo(record())), precedingFrame: oldMove)
        XCTAssertTrue(observation.isCurrent(latestFrame: oldMove))
        let newMove = RunLoopJob(.cancellable)
        XCTAssertFalse(observation.isCurrent(latestFrame: newMove))
        newMove.complete()
        XCTAssertFalse(observation.isCurrent(latestFrame: newMove))
        XCTAssertFalse(observation.isCurrent(latestFrame: nil))
    }

    func testCancelledMoveIsNotSettledUntilWorkerFinishesIt() throws {
        let move = RunLoopJob(.cancellable)
        let observation = HiddenWindowFrameObservation(info: try XCTUnwrap(WindowServerWindowInfo(record())), precedingFrame: move)
        move.cancel()
        XCTAssertFalse(observation.isCurrent(latestFrame: move))
        move.complete()
        XCTAssertTrue(observation.isCurrent(latestFrame: move))
    }

    func testResizeRetainsPositionAndRetriesAppClampedSizes() {
        let bounds = CGRect(x: 13, y: 13, width: 800, height: 600)
        let update = WindowFrameUpdate(topLeft: bounds.origin, size: CGSize(width: 1000, height: 600))
        XCTAssertEqual(update.skippingUnchangedValues(comparedTo: bounds), update)
        let clamped = CGRect(x: 13, y: 13, width: 900, height: 600)
        XCTAssertEqual(update.skippingUnchangedValues(comparedTo: clamped), update)
    }

    func testOnlyWorkspaceCommandsAreWorkspaceSwitches() {
        for command in ["workspace 1", "workspace next", "workspace-back-and-forth"] {
            XCTAssertTrue(parseCommand(command).cmdOrDie.flatten().allSatisfy(\.isWorkspaceSwitch))
        }
        for command in ["focus left", "move left", "move-node-to-workspace 1", "close", "fullscreen"] {
            XCTAssertFalse(parseCommand(command).cmdOrDie.flatten().contains(where: \.isWorkspaceSwitch))
        }
    }

    private func focusedWindow() -> TestWindow {
        let window = TestWindow.new(id: 1, parent: focus.workspace.rootTilingContainer)
        _ = window.focusWindow()
        updateFocusCache(window)
        return window
    }

    private func record(windowId: UInt32 = 1, pid: Int32 = 0, layer: Int = 0, bounds: CGRect = CGRect(x: 13, y: 13, width: 800, height: 600)) -> [String: Any] {
        [
            kCGWindowNumber as String: windowId,
            kCGWindowOwnerPID as String: pid,
            kCGWindowLayer as String: layer,
            kCGWindowBounds as String: bounds.dictionaryRepresentation,
        ]
    }
}


/// The frontmost app, which answers when the test lets it
private final class SlowTestApp: AbstractApp {
    let pid: Int32 = 77
    let rawAppBundleId: String? = "bobko.AeroSpace.slow-test-app"
    let name: String? = "slow-test-app"
    let execPath: String? = nil
    let bundlePath: String? = nil
    private let answer: Window?
    private var released = false
    private(set) var isAsked = false
    private(set) var hasAnswered = false
    private(set) var wasCancelled = false
    private var waiting: CheckedContinuation<(), Never>?
    private var whenFinished: CheckedContinuation<(), Never>?

    init(answer: Window?) { self.answer = answer }

    @MainActor func getFocusedWindow(_ cm: CancellationMode) async throws -> Window? {
        isAsked = true
        if !released { await withCheckedContinuation { waiting = $0 } }
        hasAnswered = true
        defer {
            whenFinished?.resume()
            whenFinished = nil
        }
        // Like AppRequestQueue.run: an AX request can't be taken back, but its late answer doesn't reach a caller that
        // has stopped waiting
        do {
            try checkCancellation(cm)
        } catch {
            wasCancelled = true
            throw error
        }
        return answer
    }

    @MainActor func release() {
        released = true
        waiting?.resume()
        waiting = nil
    }

    @MainActor func finished() async {
        if hasAnswered { return }
        await withCheckedContinuation { whenFinished = $0 }
    }
}

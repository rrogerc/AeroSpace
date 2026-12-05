@testable import AppBundle
import Dispatch
import Foundation
import os
import XCTest

final class NativeFocusPreparationTest: XCTestCase {
    func testActivationCanOverlapFrameWhileRaiseStaysBehindIt() {
        let events = OSAllocatedUnfairLock(initialState: [String]())
        let ready = DispatchSemaphore(value: 0)
        let frameStarted = DispatchSemaphore(value: 0)
        let activationPrepared = DispatchSemaphore(value: 0)
        let finishFrame = DispatchSemaphore(value: 0)
        let stopped = DispatchSemaphore(value: 0)
        let thread = Thread {
            let port = Port()
            RunLoop.current.add(port, forMode: .default)
            ready.signal()
            CFRunLoopRun()
            port.invalidate()
            stopped.signal()
        }
        thread.start()
        XCTAssertEqual(ready.wait(timeout: .now() + 3), .success)
        let requests = AppRequestQueue(thread)
        requests.runAsync(job: RunLoopJob(.cancellable)) { _ in
            events.withLock { $0.append("frame begins") }
            frameStarted.signal()
            finishFrame.wait()
            events.withLock { $0.append("frame ends") }
        }
        XCTAssertEqual(frameStarted.wait(timeout: .now() + 3), .success)
        let job = RunLoopJob(.cancellable)
        let prepared = NativeFocusPreparation().prepare(job: job) {
            events.withLock { $0.append("activate") }
            activationPrepared.signal()
            return true
        }
        requests.runAsync(job: job) { job in
            do {
                try performNativeFocus(job: job, activationOnly: true,
                                       makeKeyWindow: { prepared.blockingGet() },
                                       setMain: { XCTFail("Unexpected public main") },
                                       raise: { events.withLock { $0.append("raise") }; return .success },
                                       activate: { XCTFail("Unexpected public activation") })
            } catch { XCTFail("Unexpected cancellation") }
        }
        requests.runAsync(job: RunLoopJob(.nonCancellable), priority: .background) { _ in CFRunLoopStop(CFRunLoopGetCurrent()) }
        XCTAssertEqual(activationPrepared.wait(timeout: .now() + 3), .success)
        XCTAssertEqual(events.withLock { $0 }, ["frame begins", "activate"])
        finishFrame.signal()
        XCTAssertEqual(stopped.wait(timeout: .now() + 3), .success)
        XCTAssertEqual(events.withLock { $0 }, ["frame begins", "activate", "frame ends", "raise"])
    }

    func testCancelledQueuedPreparationDoesNotActivate() {
        let queue = DispatchQueue(label: "test cancelled activation")
        let preparation = NativeFocusPreparation(queue: queue)
        let job = RunLoopJob(.cancellable)
        job.cancel()
        let result = preparation.prepare(job: job) { XCTFail("Cancelled activation ran"); return true }
        queue.sync {}
        XCTAssertFalse(result.blockingGet())
    }

    func testCancelledNativeMoveCannotActivateTheParkingSpace() {
        let queue = DispatchQueue(label: "test cancelled native visibility")
        let visibility = NativeVisibilityGate()
        let preparation = NativeFocusPreparation(queue: queue)
        let job = RunLoopJob(.cancellable)
        let result = preparation.prepare(job: job, visibility: visibility) {
            XCTFail("A window still in the parking Space must not activate")
            return true
        }
        visibility.cancel()
        queue.sync {}
        XCTAssertFalse(result.blockingGet())
    }

    func testAcknowledgedNativeMoveAllowsPreparationWithoutWaitingForAXInventory() {
        let visibility = NativeVisibilityGate()
        visibility.complete(true)
        let queue = DispatchQueue(label: "test visible native window")
        let result = NativeFocusPreparation(queue: queue).prepare(job: RunLoopJob(.cancellable), visibility: visibility) { true }
        queue.sync {}
        XCTAssertTrue(result.blockingGet())
    }

    func testCancellationDuringPreparationPreventsRaise() {
        let queue = DispatchQueue(label: "test interrupted activation")
        let preparation = NativeFocusPreparation(queue: queue)
        let job = RunLoopJob(.cancellable)
        let result = preparation.prepare(job: job) { job.cancel(); return true }
        queue.sync {}
        XCTAssertThrowsError(try performNativeFocus(job: job, activationOnly: true,
                                                    makeKeyWindow: { result.blockingGet() },
                                                    setMain: { XCTFail("Cancelled main") },
                                                    raise: { XCTFail("Cancelled raise"); return .success },
                                                    activate: { XCTFail("Cancelled fallback") }))
    }

    func testRejectedPreparationStillUsesPublicFallback() throws {
        let queue = DispatchQueue(label: "test failed activation")
        let preparation = NativeFocusPreparation(queue: queue)
        let job = RunLoopJob(.cancellable)
        let result = preparation.prepare(job: job) { false }
        queue.sync {}
        var events: [String] = []
        try performNativeFocus(job: job, activationOnly: false,
                               makeKeyWindow: { result.blockingGet() },
                               setMain: { events.append("main") },
                               raise: { events.append("raise"); return .success },
                               activate: { events.append("activate") })
        XCTAssertEqual(events, ["main", "raise", "activate"])
    }

    /// A window that is the main window of its app already gets the focus by the activation of its app alone, and
    /// macOS is asked for that, not the app. A request that the app is busy with (the window list of a refresh takes
    /// half a second when WindowServer makes the app wait) must not keep the keyboard in the window of the previous
    /// workspace meanwhile
    func testPlainActivationDoesNotWaitForARequestThatTheAppIsBusyWith() {
        let events = OSAllocatedUnfairLock(initialState: [String]())
        let ready = DispatchSemaphore(value: 0)
        let requestStarted = DispatchSemaphore(value: 0)
        let activated = DispatchSemaphore(value: 0)
        let finishRequest = DispatchSemaphore(value: 0)
        let stopped = DispatchSemaphore(value: 0)
        let thread = Thread {
            let port = Port()
            RunLoop.current.add(port, forMode: .default)
            ready.signal()
            CFRunLoopRun()
            port.invalidate()
            stopped.signal()
        }
        thread.start()
        XCTAssertEqual(ready.wait(timeout: .now() + 3), .success)
        let requests = AppRequestQueue(thread)
        requests.runAsync(job: RunLoopJob(.cancellable), priority: .background) { _ in
            events.withLock { $0.append("window list asked") }
            requestStarted.signal()
            finishRequest.wait()
            events.withLock { $0.append("window list answered") }
        }
        XCTAssertEqual(requestStarted.wait(timeout: .now() + 3), .success)

        let visibility = NativeVisibilityGate()
        visibility.complete(true)
        let job = RunLoopJob(.cancellable)
        NativeFocusPreparation().activate(job: job, visibility: visibility) {
            events.withLock { $0.append("activate") }
            activated.signal()
        }
        XCTAssertEqual(activated.wait(timeout: .now() + 3), .success)
        XCTAssertEqual(events.withLock { $0 }, ["window list asked", "activate"])

        requests.runAsync(job: RunLoopJob(.nonCancellable), priority: .background) { _ in CFRunLoopStop(CFRunLoopGetCurrent()) }
        finishRequest.signal()
        XCTAssertEqual(stopped.wait(timeout: .now() + 3), .success)
        XCTAssertEqual(events.withLock { $0 }, ["window list asked", "activate", "window list answered"])
    }

    func testPlainActivationWaitsUntilTheWindowIsBackOnTheDesktop() {
        let queue = DispatchQueue(label: "test plain activation of a parked window")
        let visibility = NativeVisibilityGate()
        let activated = DispatchSemaphore(value: 0)
        let job = RunLoopJob(.cancellable)
        NativeFocusPreparation(queue: queue).activate(job: job, visibility: visibility) { activated.signal() }
        XCTAssertEqual(activated.wait(timeout: .now() + .milliseconds(50)), .timedOut)
        XCTAssertFalse(job.isComplete)
        visibility.complete(true)
        XCTAssertEqual(activated.wait(timeout: .now() + 3), .success)
        queue.sync {}
        XCTAssertTrue(job.isComplete)
    }

    func testPlainActivationOfWindowThatStaysParkedDoesNotActivate() {
        let queue = DispatchQueue(label: "test plain activation of a window that stays parked")
        let visibility = NativeVisibilityGate()
        let job = RunLoopJob(.cancellable)
        NativeFocusPreparation(queue: queue).activate(job: job, visibility: visibility) {
            XCTFail("A window that is still parked must not get the focus")
        }
        visibility.cancel()
        queue.sync {}
        XCTAssertTrue(job.isComplete)
    }

    func testSupersededPlainActivationDoesNotActivate() {
        let queue = DispatchQueue(label: "test superseded plain activation")
        let preparation = NativeFocusPreparation(queue: queue)
        let events = OSAllocatedUnfairLock(initialState: [Int]())
        let gate = DispatchSemaphore(value: 0)
        queue.async { gate.wait() }
        let visibility = NativeVisibilityGate()
        visibility.complete(true)
        let stale = RunLoopJob(.cancellable)
        preparation.activate(job: stale, visibility: visibility) { events.withLock { $0.append(1) } }
        preparation.activate(job: RunLoopJob(.cancellable), visibility: visibility) { events.withLock { $0.append(2) } }
        stale.cancel() // A newer focus cancels the job of the one before it
        gate.signal()
        queue.sync {}
        XCTAssertTrue(stale.isComplete)
        XCTAssertEqual(events.withLock { $0 }, [2])
    }

    func testOnlyAFocusThatAsksTheAppNothingIsAPlainActivation() {
        XCTAssertTrue(MacApp.isPlainActivation(activationOnly: true, allowPrivateFocus: false))
        // The window isn't the main window of its app: the app is asked to make it one, and to raise it
        XCTAssertFalse(MacApp.isPlainActivation(activationOnly: false, allowPrivateFocus: false))
        // The private focus raises the window through AX after it
        XCTAssertFalse(MacApp.isPlainActivation(activationOnly: true, allowPrivateFocus: true))
        XCTAssertFalse(MacApp.isPlainActivation(activationOnly: false, allowPrivateFocus: true))
    }

    func testQueuedSupersededRequestCannotRunAfterNewerActivation() {
        let queue = DispatchQueue(label: "test serial activations")
        let preparation = NativeFocusPreparation(queue: queue)
        let events = OSAllocatedUnfairLock(initialState: [Int]())
        let gate = DispatchSemaphore(value: 0)
        queue.async { gate.wait() }
        let stale = RunLoopJob(.cancellable)
        let first = preparation.prepare(job: stale) { events.withLock { $0.append(1) }; return true }
        let second = preparation.prepare(job: RunLoopJob(.cancellable)) { events.withLock { $0.append(2) }; return true }
        stale.cancel()
        gate.signal()
        queue.sync {}
        XCTAssertFalse(first.blockingGet())
        XCTAssertTrue(second.blockingGet())
        XCTAssertEqual(events.withLock { $0 }, [2])
    }
}

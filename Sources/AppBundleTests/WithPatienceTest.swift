@testable import AppBundle
import Common
import os
import XCTest

@MainActor
final class WithPatienceTest: XCTestCase {
    func testAnswerInTimeIsReturned() async throws {
        let answer = try await withPatience(.seconds(5)) { "answer" }
        XCTAssertEqual(answer, "answer")
    }

    func testAnswerAfterASuspensionIsReturned() async throws {
        let answer = try await withPatience(.seconds(5)) {
            await Task.yield()
            return "answer"
        }
        XCTAssertEqual(answer, "answer")
    }

    func testNoAnswerInTimeIsNilAndCancelsTheOperation() async throws {
        let app = SlowApp()
        let started = ContinuousClock.now
        let answer = try await withPatience(.milliseconds(20)) { await app.answer() }
        XCTAssertNil(answer)
        // The operation is still waiting for its app: nobody waited for it
        XCTAssertLessThan(ContinuousClock.now - started, .seconds(2))
        XCTAssertTrue(app.isAsked)
        XCTAssertFalse(app.hasAnswered)
        XCTAssertTrue(app.wasCancelled)

        // The late answer of the app goes nowhere
        app.release()
        await app.finished()
        XCTAssertTrue(app.hasAnswered)
    }

    func testErrorOfTheOperationIsThrown() async {
        struct Refused: Error {}
        do {
            _ = try await withPatience(.seconds(5)) { () throws -> String in throw Refused() }
            XCTFail("Expected the error of the operation")
        } catch {
            XCTAssertTrue(error is Refused)
        }
    }

    func testAnswerThatIsNilIsNotMistakenForNoAnswer() async throws {
        guard let answer = try await withPatience(.seconds(5), { nil as String? }) else {
            return XCTFail("The operation answered in time: its answer is nil")
        }
        XCTAssertNil(answer)
    }
}

/// Asked once, and answers when the test releases it
@MainActor
private final class SlowApp {
    private(set) var isAsked = false
    private(set) var hasAnswered = false
    private let cancelled = OSAllocatedUnfairLock(initialState: false)
    private var answerContinuation: CheckedContinuation<(), Never>?
    private var finishedContinuation: CheckedContinuation<(), Never>?

    var wasCancelled: Bool { cancelled.withLock { $0 } }

    func answer() async -> String {
        isAsked = true
        await withTaskCancellationHandler {
            await withCheckedContinuation { answerContinuation = $0 }
        } onCancel: { [cancelled] in
            cancelled.withLock { $0 = true }
        }
        hasAnswered = true
        finishedContinuation?.resume()
        finishedContinuation = nil
        return "late answer"
    }

    func release() {
        answerContinuation?.resume()
        answerContinuation = nil
    }

    func finished() async {
        if hasAnswered { return }
        await withCheckedContinuation { finishedContinuation = $0 }
    }
}

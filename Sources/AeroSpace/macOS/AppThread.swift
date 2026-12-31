import ApplicationServices
import Synchronization

/// The thread that talks to one app.
///
/// An accessibility request blocks until the app answers, or until macOS gives up on it: see `NoAnswer`. A game answers
/// once a frame. So every app gets a thread, and the main thread never waits for one.
nonisolated final class AppThread: Sendable {
    /// `now` is for what somebody is waiting for: frames and focus. `later` is for looking around
    enum Lane { case now, later }

    /// A request that may have become pointless by the time the app gets to it
    final class Job: Sendable {
        private let cancelled = Atomic(false)
        private let finished = Atomic(false)
        var isCancelled: Bool { cancelled.load(ordering: .relaxed) }
        var isPending: Bool { !finished.load(ordering: .relaxed) }
        func cancel() { cancelled.store(true, ordering: .relaxed) }
        fileprivate func finish() { finished.store(true, ordering: .relaxed) }
    }

    private struct Request {
        let job: Job
        /// Frames in a row belong together: see `Animations`
        let isPartOfBatch: Bool
        /// Doesn't touch the app if the job is cancelled
        let run: @Sendable (AppElement) -> Void
    }

    private struct Requests {
        var now: [Request] = []
        var later: [Request] = []
        var isClosed = false
    }

    private let requests = Mutex(Requests())
    // Only the thread itself touches the app, and a run loop takes blocks from any thread
    private nonisolated(unsafe) let app: AppElement
    private nonisolated(unsafe) let runLoop: CFRunLoop

    private init(_ app: AppElement, _ runLoop: CFRunLoop) {
        self.app = app
        self.runLoop = runLoop
    }

    /// nil if the app doesn't answer accessibility (yet)
    static func start(for pid: pid_t) async -> AppThread? {
        await withCheckedContinuation { continuation in
            let thread = Thread {
                guard let app = AppElement(pid) else { return continuation.resume(returning: nil) }
                continuation.resume(returning: AppThread(app, CFRunLoopGetCurrent()))
                CFRunLoopRun()
                app.stopListening()
            }
            thread.name = "AeroSpace, app \(pid)"
            thread.qualityOfService = .userInitiated
            thread.start()
        }
    }

    /// Whatever comes after this is cancelled
    func stop() {
        submit(.later) { _, _ in CFRunLoopStop(CFRunLoopGetCurrent()) }
        requests.withLock { $0.isClosed = true }
    }

    /// Requests of one lane run in the order that they were submitted in. A request that was cancelled before its turn
    /// doesn't run
    @discardableResult
    func submit(_ lane: Lane = .now, isPartOfBatch: Bool = false, _ work: @escaping @Sendable (AppElement, Job) -> Void)
        -> Job
    {
        let job = Job()
        enqueue(lane, Request(job: job, isPartOfBatch: isPartOfBatch) { app in if !job.isCancelled { work(app, job) } })
        return job
    }

    /// Asks the app something when nobody waits for anything else. Throws if the app doesn't answer, or if the task is
    /// cancelled, also when the answer has come by then: a command has changed something meanwhile
    func ask<T: Sendable>(_ question: @escaping @Sendable (AppElement) throws -> T) async throws -> T {
        let job = Job()
        let answer: Result<T, any Error> = await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                enqueue(
                    .later,
                    Request(job: job, isPartOfBatch: false) { app in
                        continuation.resume(
                            returning: job.isCancelled ? .failure(CancellationError()) : Result { try question(app) })
                    })
            }
        } onCancel: {
            job.cancel()
        }
        try Task.checkCancellation()
        return try answer.get()
    }

    private func enqueue(_ lane: Lane, _ request: Request) {
        let isClosed = requests.withLock { requests in
            switch lane {
            case _ where requests.isClosed: break
            case .now: requests.now.append(request)
            case .later: requests.later.append(request)
            }
            return requests.isClosed
        }
        if isClosed {
            request.job.cancel()
            return request.run(app)
        }
        // One turn of the run loop for every request, so the notifications of the app get theirs in between
        CFRunLoopPerformBlock(runLoop, CFRunLoopMode.defaultMode.rawValue) { [self] in runNext() }
        CFRunLoopWakeUp(runLoop)
    }

    private func runNext() {
        let (request, next) = requests.withLock { requests in
            let request = requests.now.isEmpty ? requests.later.removeFirst() : requests.now.removeFirst()
            return (request, requests.now.first ?? requests.later.first)
        }
        request.run(app)
        request.job.finish()
        if next?.isPartOfBatch != true { app.animations.restore() }
    }
}

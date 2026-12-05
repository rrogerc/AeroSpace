import Common

/// Runs `operation`, and stops waiting for it after `patience`: then the result is nil. The operation is cancelled
/// in that case, and goes on by itself until it notices: a request that an app is busy with can't be taken back
@MainActor
func withPatience<T>(_ patience: Duration, _ operation: @escaping @MainActor () async throws -> T) async throws -> T? {
    let race = PatienceRace<T>()
    let work = Task.startUnstructured { @MainActor in
        let outcome: Result<T?, any Error>
        do {
            outcome = .success(try await operation())
        } catch {
            outcome = .failure(error)
        }
        race.finish(outcome)
    }
    let timer = Task.startUnstructured { @MainActor in
        // The default tolerance of a sleep is a part of its duration: too much for a wait that somebody looks at
        try? await Task.sleep(for: patience, tolerance: .zero)
        if !Task.isCancelled, race.finish(.success(nil)) { work.cancel() }
    }
    defer { timer.cancel() }
    await withTaskCancellationHandler { await race.wait() } onCancel: { work.cancel() }
    return try race.outcome.orDie().get()
}

/// The operation and the timer of `withPatience` both run on the main actor, so the first one to finish wins
@MainActor
private final class PatienceRace<T> {
    private(set) var outcome: Result<T?, any Error>?
    private var waiter: CheckedContinuation<(), Never>?

    /// false if the race is over already
    @discardableResult
    func finish(_ outcome: Result<T?, any Error>) -> Bool {
        if self.outcome != nil { return false }
        self.outcome = outcome
        waiter?.resume()
        waiter = nil
        return true
    }

    func wait() async {
        if outcome != nil { return }
        await withCheckedContinuation { waiter = $0 }
    }
}

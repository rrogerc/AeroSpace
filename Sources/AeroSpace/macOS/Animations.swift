import ApplicationServices

/// With its attribute AXEnhancedUserInterface enabled, an app animates every frame that comes through accessibility
/// for a quarter of a second. So the attribute is off while frames are sent
nonisolated struct Animations {
    let read: () -> (error: AXError, isOn: Bool)
    let write: (Bool) -> AXError

    private var isSuppressed = false
    private var mustRestore = false
    private var asksAfterwards = false
    private var isUnsupported = false
    private var wasOffLastTime = false
    /// Zen enables the attribute by itself: whenever it creates a window, and again half a second after it was disabled
    private var wasEverOn = false

    init(read: @escaping () -> (error: AXError, isOn: Bool), write: @escaping (Bool) -> AXError) {
        self.read = read
        self.write = write
    }

    /// Before the first frame of a batch.
    ///
    /// The question takes time, a frame or two with a game. An app that has never had the attribute on is asked after
    /// the frames, so they don't wait. If it turns out to be on, only that one batch was animated
    mutating func suppress() {
        if isSuppressed { return }
        isSuppressed = true
        if isUnsupported || mustRestore { return }
        if wasOffLastTime && !wasEverOn { asksAfterwards = true } else { ask(disable: true) }
    }

    /// After the last frame of a batch
    mutating func restore() {
        if !isSuppressed { return }
        isSuppressed = false
        if mustRestore {
            let error = write(true)
            // After a temporary error, the next batch tries again
            if error == .success || error.saysUnsupported { mustRestore = false }
            if error.saysUnsupported { isUnsupported = true }
        }
        if asksAfterwards {
            asksAfterwards = false
            ask(disable: false)
        }
    }

    private mutating func ask(disable: Bool) {
        wasOffLastTime = false
        let answer = read()
        if answer.error.saysUnsupported { isUnsupported = true }
        guard answer.error == .success else { return }
        wasOffLastTime = !answer.isOn
        if answer.isOn { wasEverOn = true }
        guard answer.isOn, disable else { return }
        let error = write(false)
        // Zen says "not implemented", and does it. It enables the attribute again by itself
        if error == .success { mustRestore = true }
        if error.saysUnsupported { isUnsupported = true }
    }
}
nonisolated

    extension AXError
{
    fileprivate var saysUnsupported: Bool { self == .attributeUnsupported || self == .noValue }
}

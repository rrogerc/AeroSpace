import CoreGraphics
import Foundation
import Synchronization

/// Takes the hotkeys out of what is typed.
///
/// An event tap holds back every key press of the whole Mac until it answers. So it runs on a thread of its own: a busy
/// main thread would make typing lag everywhere
nonisolated final class Keyboard: Sendable {
    static let shared = Keyboard()

    private struct State {
        var hotkeys: Set<Hotkey> = []
        /// Keys that were pressed as a hotkey. The app in front doesn't get to know about their release either
        var held: Set<CGKeyCode> = []
        var onPress: @MainActor @Sendable (Hotkey) -> Void = { _ in }
    }
    private let state = Mutex(State())
    private nonisolated(unsafe) var tap: CFMachPort?  // Only on the thread

    var hotkeys: Set<Hotkey> {
        get { state.withLock(\.hotkeys) }
        set { state.withLock { $0.hotkeys = newValue } }
    }

    /// Needs the permission for accessibility
    func listen(_ onPress: @escaping @MainActor @Sendable (Hotkey) -> Void) {
        state.withLock { $0.onPress = onPress }
        let thread = Thread { [self] in
            let events = CGEventMask(1 << CGEventType.keyDown.rawValue | 1 << CGEventType.keyUp.rawValue)
            tap = CGEvent.tapCreate(
                tap: .cghidEventTap, place: .headInsertEventTap, options: .defaultTap, eventsOfInterest: events,
                callback: { _, type, event, _ in Keyboard.shared.handle(type, event) ? nil : .passUnretained(event) },
                userInfo: nil)
            guard let tap else { return NSLog("AeroSpace can't listen to the keyboard") }
            CFRunLoopAddSource(CFRunLoopGetCurrent(), CFMachPortCreateRunLoopSource(nil, tap, 0), .commonModes)
            CFRunLoopRun()
        }
        thread.name = "AeroSpace, keyboard"
        thread.qualityOfService = .userInteractive
        thread.start()
    }

    /// Whether the event ends here
    private func handle(_ type: CGEventType, _ event: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            state.withLock { $0.held = [] }  // Their release may have been missed
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return false
        }
        let key = CGKeyCode(event.getIntegerValueField(.keyboardEventKeycode))
        if type == .keyUp { return state.withLock { $0.held.remove(key) != nil } }
        let isRepeat = event.getIntegerValueField(.keyboardEventAutorepeat) != 0
        return press(Hotkey(key: key, modifiers: event.flags), isRepeat: isRepeat)
    }

    /// One press is one command, however long the key is held down
    func press(_ hotkey: Hotkey, isRepeat: Bool) -> Bool {
        // The command may have changed the mode, and the key belongs to it all the same. The other way around, a key that
        // was pressed for the app in front stays with that app, also when Alt comes in later
        if isRepeat { return state.withLock { $0.held.contains(hotkey.key) } }
        let (isHotkey, onPress) = state.withLock { state in
            let isHotkey = state.hotkeys.contains(hotkey)
            if isHotkey { state.held.insert(hotkey.key) } else { state.held.remove(hotkey.key) }
            return (isHotkey, state.onPress)
        }
        if isHotkey { DispatchQueue.main.async { onPress(hotkey) } }
        return isHotkey
    }
}

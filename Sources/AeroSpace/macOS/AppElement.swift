import AppKit

/// The app hangs, or it's busy for longer than accessibility waits (a second and a half). That says nothing about its
/// windows: they aren't gone, and none of them has lost the keyboard
nonisolated struct NoAnswer: Error {}

/// An app and its windows, as accessibility sees them. Only the `AppThread` of the app touches it
nonisolated final class AppElement {
    let element: AXUIElement
    /// The windows that AeroSpace gets the notifications of. The other ones can't be managed
    private(set) var windows: [WindowID: AXUIElement] = [:]
    var animations: Animations
    var pace = AnswerPace()
    private let observer: AXObserver

    private static let appEvents = [kAXWindowCreatedNotification, kAXFocusedWindowChangedNotification]
    private static let windowEvents = [
        kAXUIElementDestroyedNotification, kAXWindowMiniaturizedNotification, kAXWindowDeminiaturizedNotification,
        kAXMovedNotification, kAXResizedNotification,
    ]

    /// nil if the app doesn't answer, because it's still starting
    init?(_ pid: pid_t) {
        let element = AXUIElementCreateApplication(pid)
        var observer: AXObserver?
        let error = AXObserverCreate(
            pid,
            { _, element, event, context in
                var pid: pid_t = 0
                AXUIElementGetPid(element, &pid)
                // The context is the ID itself, not a pointer: a notification can come after its window is gone
                let window = WindowID(UInt(bitPattern: context))
                let event = event as String
                Task { @MainActor in WindowManager.shared.heard(event, from: pid, window: window) }
            }, &observer)
        guard error == .success, let observer else { return nil }
        self.element = element
        self.observer = observer
        animations = Animations(
            read: {
                var isOn: CFTypeRef?
                let error = AXUIElementCopyAttributeValue(element, "AXEnhancedUserInterface" as CFString, &isOn)
                return (error, isOn as? Bool ?? false)
            },
            write: { element.set("AXEnhancedUserInterface", $0 as CFBoolean) }
        )
        guard listen(to: Self.appEvents, of: element, 0) else { return nil }
        CFRunLoopAddSource(CFRunLoopGetCurrent(), AXObserverGetRunLoopSource(observer), .defaultMode)
    }

    func stopListening() { CFRunLoopRemoveSource(CFRunLoopGetCurrent(), AXObserverGetRunLoopSource(observer), .defaultMode) }

    /// All of the events or none
    private func listen(to events: [String], of element: AXUIElement, _ window: WindowID) -> Bool {
        let context = UnsafeMutableRawPointer(bitPattern: UInt(window))
        let listensToAll = events.allSatisfy {
            let error = AXObserverAddNotification(observer, element, $0 as CFString, context)
            return error == .success || error == .notificationAlreadyRegistered
        }
        if !listensToAll { stopListening(to: events, of: element) }
        return listensToAll
    }

    private func stopListening(to events: [String], of element: AXUIElement) {
        for event in events { AXObserverRemoveNotification(observer, element, event as CFString) }
    }

    /// The window that has the keyboard when the app is in front. nil if there's none, or one that can't be managed
    func focusedWindow() throws(NoAnswer) -> WindowID? {
        guard let window: AXUIElement = try element.value(kAXFocusedWindowAttribute),
            let id = try PrivateAPI.id(of: window), add(window, id)
        else { return nil }
        return id
    }

    /// Whether the window can be managed
    private func add(_ window: AXUIElement, _ id: WindowID) -> Bool {
        if windows[id] != nil { return true }
        // A tab that is dragged out of its window is a new window that follows the mouse. It has time until it's dropped
        if NSEvent.pressedMouseButtons == 1 || !listen(to: Self.windowEvents, of: window, id) { return false }
        windows[id] = window
        return true
    }

    /// Looks for windows that came and went.
    ///
    /// `keepsMissing`: while the screen is locked, accessibility doesn't see any window
    func updateWindows(keepsMissing: Bool) throws(NoAnswer) -> Set<WindowID> {
        var listed: [WindowID: AXUIElement] = [:]
        for window: AXUIElement in try element.value(kAXWindowsAttribute) ?? [] {
            // The desktop of the Finder is in the list too, and has no ID
            if let id = try PrivateAPI.id(of: window) { listed[id] = window }
        }
        for (id, window) in windows where !keepsMissing {
            if let same = listed[id], CFEqual(same, window) { continue }
            if try PrivateAPI.id(of: window) != nil { continue }  // On another desktop of macOS, for example
            stopListening(to: Self.windowEvents, of: window)
            windows[id] = nil
        }
        for (id, window) in listed { _ = add(window, id) }
        return Set(windows.keys)
    }

    func exists(_ window: WindowID) throws(NoAnswer) -> Bool {
        guard let window = windows[window] else { return false }
        return try PrivateAPI.id(of: window) != nil
    }

    func traits(of id: WindowID) throws(NoAnswer) -> WindowTraits? {
        guard let window = windows[id] else { return nil }
        let names = [
            kAXSubroleAttribute, kAXIdentifierAttribute, kAXTitleAttribute, kAXCloseButtonAttribute,
            kAXFullScreenButtonAttribute, kAXMinimizeButtonAttribute, kAXZoomButtonAttribute, kAXFocusedAttribute,
            kAXMainAttribute, "AXFullScreen", kAXMinimizedAttribute,
        ]
        let values = try window.values(names)  // One request instead of eleven
        func button(_ name: String) throws(NoAnswer) -> WindowTraits.Button? {
            guard let button = values[name] as CFTypeRef? else { return nil }
            return try (button as! AXUIElement).value(kAXEnabledAttribute) == true ? .enabled : .disabled
        }
        let focused: AXUIElement? = try element.value(kAXFocusedWindowAttribute)
        return WindowTraits(
            level: nil,
            subrole: values[kAXSubroleAttribute] as? String,
            identifier: values[kAXIdentifierAttribute] as? String,
            title: values[kAXTitleAttribute] as? String,
            closeButton: try button(kAXCloseButtonAttribute),
            fullscreenButton: try button(kAXFullScreenButtonAttribute),
            minimizeButton: try button(kAXMinimizeButtonAttribute),
            hasZoomButton: values[kAXZoomButtonAttribute] != nil,
            isFocused: values[kAXFocusedAttribute] as? Bool,
            isMain: values[kAXMainAttribute] as? Bool,
            isFocusedInApp: focused.map { CFEqual($0, window) } == true,
            isNativeFullscreen: values["AXFullScreen"] as? Bool,
            isMinimized: values[kAXMinimizedAttribute] as? Bool
        )
    }
}

nonisolated extension AXUIElement {
    /// nil if there's no such value
    func value<T>(_ attribute: String) throws(NoAnswer) -> T? {
        var value: CFTypeRef?
        let error = AXUIElementCopyAttributeValue(self, attribute as CFString, &value)
        if error == .cannotComplete { throw NoAnswer() }
        return error == .success ? value as? T : nil
    }

    /// Without the attributes that the element doesn't have
    func values(_ attributes: [String]) throws(NoAnswer) -> [String: AnyObject] {
        var values: CFArray?
        let error = AXUIElementCopyMultipleAttributeValues(self, attributes as CFArray, [], &values)
        if error == .cannotComplete { throw NoAnswer() }
        return Dictionary(zip(attributes, values as? [AnyObject] ?? [])) { first, _ in first }.filter { _, value in
            // An error stands in for a value that there isn't
            !(CFGetTypeID(value) == AXValueGetTypeID() && AXValueGetType(value as! AXValue) == .axError)
                && !(value is NSNull)
        }
    }

    var position: CGPoint? {
        var position = CGPoint.zero
        guard let value: AXValue = try? value(kAXPositionAttribute) else { return nil }
        return AXValueGetValue(value, .cgPoint, &position) ? position : nil
    }

    @discardableResult
    func set(_ attribute: String, _ value: CFTypeRef) -> AXError {
        AXUIElementSetAttributeValue(self, attribute as CFString, value)
    }

    func move(to position: CGPoint) {
        var position = position
        if let value = AXValueCreate(.cgPoint, &position) { set(kAXPositionAttribute, value) }
    }

    func resize(to size: CGSize) {
        var size = size
        if let value = AXValueCreate(.cgSize, &size) { set(kAXSizeAttribute, value) }
    }

    @discardableResult
    func perform(_ action: String) -> Bool { AXUIElementPerformAction(self, action as CFString) == .success }
}

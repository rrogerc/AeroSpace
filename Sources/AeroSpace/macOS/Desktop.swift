import AppKit

/// What AeroSpace asks macOS, except for what it asks an `App`. The tests have a desktop of their own
protocol Desktop: AnyObject {
    var monitors: [Monitor] { get }
    var frontmostApp: pid_t? { get }
    var mouse: CGPoint { get set }
    var isMouseDown: Bool { get }
    var isLocked: Bool { get }

    /// Front to back
    func windowsOnScreen() -> [WindowServer.Window]?
    func windows(_ ids: some Sequence<WindowID>) -> [WindowID: WindowServer.Window]?

    /// The apps that show up in the Dock
    func regularApps() async -> Set<pid_t>
    func isRegularApp(_ pid: pid_t) -> Bool
    func isRunning(_ pid: pid_t) -> Bool
    /// nil if the app isn't ready, or if its windows are none of our business
    func open(_ pid: pid_t) async -> (any App)?
}

final class MacDesktop: Desktop {
    /// While displays come and go, macOS can be without any for a moment. Then it's the last ones
    var monitors: [Monitor] {
        let screens = NSScreen.screens
        if !screens.isEmpty {
            known = screens.map { Monitor(frame: $0.fromTop($0.frame), visible: $0.fromTop($0.visibleFrame)) }
        }
        return known
    }
    private var known = [
        Monitor(frame: CGRect(x: 0, y: 0, width: 1440, height: 900), visible: CGRect(x: 0, y: 0, width: 1440, height: 900))
    ]

    var frontmostApp: pid_t? { NSWorkspace.shared.frontmostApplication?.processIdentifier }

    var mouse: CGPoint {
        get { CGEvent(source: nil)?.location ?? .zero }
        set {
            let event = CGEvent(
                mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: newValue, mouseButton: .left)
            event?.post(tap: .cghidEventTap)
        }
    }

    var isMouseDown: Bool { NSEvent.pressedMouseButtons == 1 }
    var isLocked: Bool { NSWorkspace.shared.frontmostApplication?.isLockScreen == true }

    func windowsOnScreen() -> [WindowServer.Window]? { WindowServer.windowsOnScreen() }
    func windows(_ ids: some Sequence<WindowID>) -> [WindowID: WindowServer.Window]? { WindowServer.windows(ids) }

    /// Off the main thread: every property of a running app is a round trip to LaunchServices, so this takes 30 ms
    @concurrent func regularApps() async -> Set<pid_t> {
        Set(NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }.map(\.processIdentifier))
    }

    func isRegularApp(_ pid: pid_t) -> Bool { NSRunningApplication(processIdentifier: pid)?.activationPolicy == .regular }

    func isRunning(_ pid: pid_t) -> Bool { NSRunningApplication(processIdentifier: pid)?.isTerminated == false }

    func open(_ pid: pid_t) async -> (any App)? {
        // An app can't ask itself, and the lock screen is an app with windows too
        guard pid != getpid(), let process = NSRunningApplication(processIdentifier: pid), !process.isLockScreen else {
            return nil
        }
        return await RunningApp.start(process)
    }
}

nonisolated extension NSRunningApplication {
    var isLockScreen: Bool { bundleIdentifier == "com.apple.loginwindow" }
}

extension NSScreen {
    /// AppKit counts from the bottom left corner of the main monitor, the first one of `screens`
    fileprivate func fromTop(_ rect: CGRect) -> CGRect {
        CGRect(
            x: rect.minX, y: (NSScreen.screens.first?.frame.maxY ?? 0) - rect.maxY, width: rect.width, height: rect.height)
    }
}

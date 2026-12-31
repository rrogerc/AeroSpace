import CoreGraphics
import Foundation

/// WindowServer knows every window, and answers in a millisecond. It doesn't ask the app, so an app that is busy or
/// quitting can't delay the answer
nonisolated enum WindowServer {
    struct Window: Equatable {
        let id: WindowID
        let pid: pid_t
        /// 0 is the level of ordinary windows. Panels, menus and the Dock are above it
        let level: Int
        let frame: CGRect
    }

    /// Front to back. nil if WindowServer doesn't answer
    static func windowsOnScreen() -> [Window]? {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
        return (list as? [[String: Any]])?.compactMap(Window.init)
    }

    /// Also the ones that aren't on screen. nil if WindowServer doesn't answer
    static func windows(_ ids: some Sequence<WindowID>) -> [WindowID: Window]? {
        // This function wants the IDs themselves in place of pointers to objects
        var values = ids.map { UnsafeRawPointer(bitPattern: UInt($0)) }
        if values.isEmpty { return [:] }
        let list = CFArrayCreate(nil, &values, values.count, nil).flatMap(CGWindowListCreateDescriptionFromArray)
        guard let windows = (list as? [[String: Any]])?.compactMap(Window.init) else { return nil }
        return Dictionary(windows.map { ($0.id, $0) }) { first, _ in first }
    }

    static func frame(of window: WindowID) -> CGRect? { windows([window])?[window]?.frame }
}

nonisolated extension WindowServer.Window {
    fileprivate init?(_ info: [String: Any]) {
        guard let id = info[kCGWindowNumber as String] as? WindowID,
            let pid = info[kCGWindowOwnerPID as String] as? pid_t,
            let level = info[kCGWindowLayer as String] as? Int,
            let bounds = info[kCGWindowBounds as String] as? NSDictionary,
            let frame = CGRect(dictionaryRepresentation: bounds)
        else { return nil }
        self.init(id: id, pid: pid, level: level, frame: frame)
    }
}

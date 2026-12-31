import ApplicationServices

/// The four functions that Apple doesn't document. They're looked up at run time: on a macOS without one of them,
/// AeroSpace still starts, and goes without it
nonisolated enum PrivateAPI {
    /// The ID that WindowServer has for a window of accessibility. nil if the window is gone
    static func id(of window: AXUIElement) throws(NoAnswer) -> WindowID? {
        var id = kCGNullWindowID
        let error = getWindow?(window, &id)
        if error == .cannotComplete { throw NoAnswer() }
        return error == .success && id != kCGNullWindowID ? id : nil
    }

    /// Makes the app the front one, with this window in front and as its key window. The public way activates the app
    /// with whatever window it had last. The records are the ones that yabai and rift send
    static func focus(_ window: WindowID, of pid: pid_t) -> Bool {
        guard let getProcess, let setFrontProcess, let postEvent else { return false }
        var process = ProcessSerialNumber()
        guard getProcess(pid, &process) == noErr, setFrontProcess(&process, window, 0x200) == .success else { return false }
        var event = [UInt8](repeating: 0, count: 0x100)
        event[0x04] = 0xf8
        event[0x3a] = 0x10
        withUnsafeBytes(of: window) { event.replaceSubrange(0x3c..<0x40, with: $0) }
        event.replaceSubrange(0x20..<0x30, with: repeatElement(0xff, count: 0x10))
        return ([0x01, 0x02] as [UInt8]).allSatisfy { type in  // The mouse button goes down and up, at no place at all
            event[0x08] = type
            return postEvent(&process, &event) == .success
        }
    }

    private typealias GetWindow = @convention(c) (AXUIElement, UnsafeMutablePointer<WindowID>) -> AXError
    private typealias GetProcess = @convention(c) (pid_t, UnsafeMutablePointer<ProcessSerialNumber>) -> OSStatus
    private typealias SetFrontProcess = @convention(c) (UnsafePointer<ProcessSerialNumber>, WindowID, UInt32) -> CGError
    private typealias PostEvent = @convention(c) (UnsafePointer<ProcessSerialNumber>, UnsafePointer<UInt8>) -> CGError

    private static let getWindow: GetWindow? = function("_AXUIElementGetWindow")
    private static let getProcess: GetProcess? = function("GetProcessForPID")
    private static let setFrontProcess: SetFrontProcess? = function("_SLPSSetFrontProcessWithOptions")
    private static let postEvent: PostEvent? = function("SLPSPostEventRecordTo")

    private static func function<T>(_ name: String) -> T? {
        _ = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY | RTLD_GLOBAL)
        return dlsym(UnsafeMutableRawPointer(bitPattern: -2), name).map { unsafeBitCast($0, to: T.self) }  // RTLD_DEFAULT
    }
}

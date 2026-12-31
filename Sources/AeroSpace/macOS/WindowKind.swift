import ApplicationServices

/// What accessibility calls a window can be a dialog, or something that nobody would call a window: a tooltip, a
/// menu, a bubble that says that the screen is shared
nonisolated enum WindowKind: String, Codable, Sendable {
    /// Gets a tile
    case window
    /// Floats
    case dialog
    /// Is left alone
    case popup
}

/// What tells the kinds apart. Apps keep to no rule here, so there are exceptions for the ones that are installed.
/// The tests have the traits of real windows
nonisolated struct WindowTraits: Codable, Equatable, Sendable {
    enum Button: String, Codable { case enabled, disabled }

    var bundleId: String?
    /// The app has an icon in the Dock
    var isRegularApp = true
    /// The one of WindowServer. nil if it doesn't know the window yet
    var level: Int?
    var subrole: String?
    var identifier: String?
    var title: String?
    var closeButton: Button?
    var fullscreenButton: Button?
    var minimizeButton: Button?
    var hasZoomButton = false
    var isFocused: Bool?
    var isMain: Bool?
    /// The app says that this window has its focus
    var isFocusedInApp = false
    var isNativeFullscreen: Bool?
    var isMinimized: Bool?

    var kind: WindowKind { !isWindow ? .popup : isDialog ? .dialog : .window }

    private var isStandard: Bool { subrole == kAXStandardWindowSubrole }

    private var isWindow: Bool {
        // Their menus, tooltips and notifications look like windows, but they're above the ordinary ones
        let popupsAreAbove = [Known.slack, Known.chrome, Known.zen, Known.outlook, Known.chatGPT]
        if let bundleId, popupsAreAbove.contains(bundleId), level != 0 { return false }
        if bundleId == Known.ghostty && identifier == "com.mitchellh.ghostty.quickTerminal" { return false }
        if bundleId == Known.xcode && identifier == "open_quickly" { return false }
        if !isRegularApp && closeButton == nil && bundleId != Known.steam { return false }

        let hasButtons = closeButton != nil || fullscreenButton != nil || minimizeButton != nil || hasZoomButton
        if bundleId == Known.zen { return hasButtons || isStandard || isFocused == true || isMain == true || isFocusedInApp }
        let isBare = !hasButtons && !isStandard && isFocused == false && isMain == false && !isFocusedInApp
        if isBare && ["", "Window"].contains(title ?? "") { return false }
        return isStandard || [kAXDialogSubrole, kAXFloatingWindowSubrole].contains(subrole)
            || bundleId == "com.apple.finder" && subrole == "Quick Look"
    }

    private var isDialog: Bool {
        if ["com.apple.iphonesimulator", "com.apple.PhotoBooth"].contains(bundleId) { return true }
        if !isStandard { return true }
        if bundleId == Known.zen && minimizeButton != .enabled { return true }  // Picture in picture
        if bundleId == Known.ghostty { return fullscreenButton != .enabled && closeButton == .enabled }
        // A window that can't be fullscreen isn't made to be big. These apps disable the button for other reasons:
        // Chrome while a tab is dragged out, and VS Code with "window.nativeFullScreen": false
        let ignoresButton = [Known.chrome, Known.vsCode, Known.steam, "com.apple.ActivityMonitor"]
        return fullscreenButton != .enabled && !ignoresButton.contains(bundleId ?? "")
    }

    private enum Known {
        static let chatGPT = "com.openai.codex"
        static let chrome = "com.google.Chrome"
        static let ghostty = "com.mitchellh.ghostty"
        static let outlook = "com.microsoft.Outlook"
        static let slack = "com.tinyspeck.slackmacgap"
        static let steam = "com.valvesoftware.steam.helper"
        static let vsCode = "com.microsoft.VSCode"
        static let xcode = "com.apple.dt.Xcode"
        static let zen = "app.zen-browser.zen"
    }
}

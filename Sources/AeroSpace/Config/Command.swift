import Foundation

/// What a hotkey or the command line can ask for
enum Command: Equatable {
    case focus(Direction)
    case move(Direction)
    /// The window grows by so many points, or shrinks by a negative number
    case resize(CGFloat)
    case fullscreen(width: CGFloat?)
    case toggleSplit
    case toggleFloating
    case resetLayout
    case closeAllWindowsButCurrent

    case workspace(String)
    case workspaceBackAndForth
    case moveNodeToWorkspace(String)
    case moveWorkspaceToNextMonitor

    case mode(String)
    case reloadConfig
    case execAndForget(String)
}

extension Command {
    init(_ text: String) throws(ConfigError) {
        let words = text.split(separator: " ").map(String.init)
        let name = words.first ?? ""
        let arguments = words.dropFirst().joined(separator: " ")

        func direction() throws(ConfigError) -> Direction {
            guard let direction = Direction(rawValue: arguments) else {
                throw ConfigError("'\(name)' needs a direction: left, down, up or right")
            }
            return direction
        }
        func argument(_ what: String) throws(ConfigError) -> String {
            if arguments.isEmpty { throw ConfigError("'\(name)' needs \(what)") }
            return arguments
        }
        func number(_ text: String, _ what: String) throws(ConfigError) -> CGFloat {
            guard let number = Double(text), number.isFinite else { throw ConfigError("'\(name)' needs \(what)") }
            return number
        }

        let command: Command? =
            switch name {
            case "focus": .focus(try direction())
            case "move": .move(try direction())
            case "resize": .resize(try number(arguments, "a number of points, like +50 or -50"))
            case "fullscreen" where words.dropFirst().first == "--width":
                .fullscreen(
                    width: try number(words.dropFirst(2).joined(), "a share of the screen, like --width 0.66").clamped(
                        to: 0.1...1))
            case "workspace": .workspace(try argument("a name"))
            case "move-node-to-workspace": .moveNodeToWorkspace(try argument("the name of a workspace"))
            case "mode": .mode(try argument("a name"))
            case "exec-and-forget": .execAndForget(try argument("a shell command"))
            default: Self.withoutArguments[text]
            }
        guard let command else { throw ConfigError("There is no command '\(text)'") }
        self = command
    }

    private static let withoutArguments: [String: Command] = [
        "fullscreen": .fullscreen(width: nil),
        "toggle-split": .toggleSplit,
        "toggle-floating": .toggleFloating,
        "reset-layout": .resetLayout,
        "close-all-windows-but-current": .closeAllWindowsButCurrent,
        "workspace-back-and-forth": .workspaceBackAndForth,
        "move-workspace-to-next-monitor": .moveWorkspaceToNextMonitor,
        "reload-config": .reloadConfig,
    ]

    /// Whether it matters which window has the keyboard
    var needsFocus: Bool {
        switch self {
        case .workspace, .workspaceBackAndForth, .mode, .reloadConfig, .execAndForget: false
        default: true
        }
    }
}

struct ConfigError: Error, Equatable, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}

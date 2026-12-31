import Foundation
import TOMLDecoder

/// ~/.aerospace.toml. See the README for everything that can be in it
struct Config: Equatable {
    /// Around every window, in points
    var gap: CGFloat = 0
    /// The bundle IDs of apps whose windows float, or get a tile, whatever AeroSpace would make of them
    var float: Set<String> = []
    var tile: Set<String> = []
    var modes: [String: [Hotkey: [Command]]] = ["main": [:]]

    static let file = URL.homeDirectory.appending(path: ".aerospace.toml")

    static func load() throws(ConfigError) -> Config {
        guard let text = try? String(contentsOf: file, encoding: .utf8) else { throw ConfigError("Can't read \(file.path)") }
        return try Config(text)
    }

    /// The workspaces that a hotkey shows or sends a window to
    var workspaces: Set<String> {
        Set(
            modes.values.flatMap(\.values).joined().compactMap { command in
                switch command {
                case .workspace(let name), .moveNodeToWorkspace(let name): name
                default: nil
                }
            })
    }
}

extension Config {
    init(_ toml: String) throws(ConfigError) {
        let table = try Self.at("") { try TOMLTable(source: toml) }
        for key in table.keys {
            switch key {
            case "gap": gap = CGFloat(try Self.at(key) { try table.integer(forKey: key) })
            case "float": float = Set(try Self.strings(table, key))
            case "tile": tile = Set(try Self.strings(table, key))
            case "mode":
                let modes = try Self.at(key) { try table.table(forKey: key) }
                for name in modes.keys {
                    let path = "mode.\(name).binding"
                    let bindings = try Self.at(path) { try modes.table(forKey: name).table(forKey: "binding") }
                    self.modes[name] = try Self.hotkeys(bindings, path)
                }
            default: throw ConfigError("There is no option '\(key)'")
            }
        }
        // No hotkey would work in it, also none to leave it
        for case .mode(let name) in modes.values.flatMap(\.values).joined() where modes[name] == nil {
            throw ConfigError("There is no mode '\(name)'")
        }
    }

    private static func hotkeys(_ table: TOMLTable, _ path: String) throws(ConfigError) -> [Hotkey: [Command]] {
        var hotkeys: [Hotkey: [Command]] = [:]
        for key in table.keys {
            do {
                let hotkey = try Hotkey(key)
                if hotkeys[hotkey] != nil { throw ConfigError("Another line has the same keys") }
                hotkeys[hotkey] = try strings(table, key).map { try Command($0) }
            } catch {
                throw ConfigError("\(path).\(key): \(error)")
            }
        }
        return hotkeys
    }

    /// One string, or several in an array
    private static func strings(_ table: TOMLTable, _ key: String) throws(ConfigError) -> [String] {
        if let string = try? table.string(forKey: key) { return [string] }
        return try at(key) {
            let array = try table.array(forKey: key)
            return try (0..<array.count).map(array.string)
        }
    }

    /// The errors of the parser know the line, but not always the option
    private static func at<T>(_ path: String, _ read: () throws -> T) throws(ConfigError) -> T {
        do { return try read() } catch { throw ConfigError(path.isEmpty ? "\(error)" : "\(path): \(error)") }
    }
}

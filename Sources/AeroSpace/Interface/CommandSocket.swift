import Foundation

/// How the command line reaches the running app: a text there, and an answer back. It takes the commands of the config,
/// `state` for everything that AeroSpace knows as JSON, and `version`
nonisolated enum CommandSocket {
    private static let path = supportDirectory.appending(path: "socket").path

    private static func withAddress<T>(_ body: (UnsafePointer<sockaddr>, socklen_t) -> T) -> T {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: path.utf8.prefix($0.count - 1)) }
        return withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { body($0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
    }

    /// Every text ends with a zero byte. The other side could close the connection instead, but once in thirty thousand
    /// times, macOS doesn't tell that
    static func receive(from connection: Int32) -> String {
        var text: [UInt8] = []
        var buffer = [UInt8](repeating: 0, count: 4096)
        while text.last != 0 {
            let count = read(connection, &buffer, buffer.count)
            if count <= 0 { break }
            text += buffer.prefix(count)
        }
        return String(decoding: text.prefix { $0 != 0 }, as: UTF8.self)
    }

    static func send(_ text: String, to connection: FileHandle) { try? connection.write(contentsOf: Data(text.utf8 + [0])) }

    // MARK: - The command line

    static func send(_ command: String) -> (answer: String, isFine: Bool) {
        let connection = socket(AF_UNIX, SOCK_STREAM, 0)
        guard withAddress({ connect(connection, $0, $1) }) == 0 else { return ("AeroSpace isn't running", false) }
        send(command, to: FileHandle(fileDescriptor: connection))
        let answer = receive(from: connection)
        return (String(answer.dropFirst()), answer.first == "+")
    }

    // MARK: - The app

    @MainActor static func listen(_ manager: WindowManager) {
        signal(SIGPIPE, SIG_IGN)  // Somebody who doesn't wait for the answer must not end AeroSpace
        unlink(path)
        let server = socket(AF_UNIX, SOCK_STREAM, 0)
        guard withAddress({ bind(server, $0, $1) }) == 0, Darwin.listen(server, 8) == 0 else {
            return NSLog("AeroSpace can't listen at \(path)")
        }
        Thread.detachNewThread {
            while true {
                let connection = accept(server, nil, nil)
                if connection < 0 { sleep(1) } else { Thread.detachNewThread { answer(connection, manager) } }
            }
        }
    }

    private static func answer(_ connection: Int32, _ manager: WindowManager) {
        let file = FileHandle(fileDescriptor: connection, closeOnDealloc: true)
        let command = receive(from: connection)
        Task { @MainActor in
            let answer: String
            do { answer = "+" + (try await run(command, manager)) } catch { answer = "-\(error)" }
            // Not here: somebody who doesn't read the answer would hold up everything
            DispatchQueue.global().async { send(answer, to: file) }
        }
    }

    @MainActor private static func run(_ command: String, _ manager: WindowManager) async throws(ConfigError) -> String {
        switch command {
        case "version", "--version": return commit
        case "state": return manager.state
        default:
            let command = try Command(command)
            manager.run([command])
            await manager.finishCommands()
            if command == .reloadConfig, let error = manager.configError { throw error }
            return ""
        }
    }
}

extension WindowManager {
    /// Everything that AeroSpace knows
    var state: String {
        struct State: Encodable {
            struct Window: Encodable {
                let app: String, bundleId: String?, pid: pid_t, workspace: String?
                let isTiled: Bool, isPopup: Bool, isParked: Bool, state: String?, frame: CGRect?
            }
            let mode: String, workspace: String, focusedWindow: WindowID?, keyWindow: WindowID?
            let windows: [String: Window], world: World  // With the ID as text, because JSON has no other keys
        }
        let frames = desktop.windows(windows.keys) ?? [:]
        let state = State(
            mode: mode, workspace: world.focused, focusedWindow: world.focusedWindow, keyWindow: keyWindow,
            windows: Dictionary(
                uniqueKeysWithValues: windows.map { id, window in
                    (
                        "\(id)",
                        State.Window(
                            app: window.app.name, bundleId: window.app.bundleId, pid: window.app.pid,
                            workspace: world.workspace(of: id),
                            isTiled: world.isTiled(id), isPopup: window.isPopup, isParked: window.isParked,
                            state: window.state.map { "\($0)" }, frame: frames[id]?.frame)
                    )
                }),
            world: world)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return (try? encoder.encode(state)).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }
}

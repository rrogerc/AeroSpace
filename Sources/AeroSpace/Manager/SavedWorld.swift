import AppKit

nonisolated let supportDirectory: URL = {
    let directory = URL.applicationSupportDirectory.appending(path: "AeroSpace")
    try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    return directory
}()

/// The arrangement of the windows on the disk, so that it survives a restart of AeroSpace.
///
/// It's worth something for as long as the user stays logged in: after that, WindowServer gives out new window IDs
nonisolated struct SavedWorld: Codable, Equatable, Sendable {
    private let session: String
    private let world: World

    private static let file = supportDirectory.appending(path: "world.json")
    private static let disk = DispatchQueue(label: "SavedWorld", qos: .background)
    private nonisolated(unsafe) static var last: SavedWorld?  // Only on the queue

    /// Every login has a login window process of its own, and process IDs start over with every start of the Mac
    private static let session: String = {
        var boot = [UInt8](repeating: 0, count: 37)
        var size = 37
        sysctlbyname("kern.bootsessionuuid", &boot, &size, nil, 0)
        let login = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.loginwindow").first
        return "\(String(decoding: boot.prefix { $0 != 0 }, as: UTF8.self)) \(login?.processIdentifier ?? 0)"
    }()

    static func save(_ world: World) {
        disk.async {
            let new = SavedWorld(session: session, world: world)
            if new == last { return }
            last = new
            try? JSONEncoder().encode(new).write(to: file, options: .atomic)
        }
    }

    /// Before AeroSpace quits
    static func finish() { disk.sync {} }

    static func load() -> World? {
        guard let data = try? Data(contentsOf: file), let saved = try? JSONDecoder().decode(SavedWorld.self, from: data),
            saved.session == session
        else { return nil }
        return saved.world
    }
}

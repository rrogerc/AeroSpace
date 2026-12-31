import AppKit
import Carbon

/// Shows every workspace in the menu bar, in two rows: with workspaces on two rows of keys, each one is where its key
/// is. There's no room for names
final class MenuBar: NSObject, NSMenuDelegate {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let manager: WindowManager
    private var picture = Picture()

    nonisolated struct Cell: Equatable {
        let name: String
        var isFocused = false
        /// On a monitor. The focused one is too
        var isShown = false
        var isEmpty = true
        var isFullscreen = false
    }

    nonisolated struct Picture: Equatable {
        var rows: [[Cell]] = []
        /// The first letter, unless it's the main mode
        var mode: String?
        /// SF Symbols, for what is wrong
        var symbols: [String] = []
    }

    init(_ manager: WindowManager) {
        self.manager = manager
        super.init()
        item.menu = NSMenu()
        item.menu?.delegate = self
    }

    func update() {
        var new = Picture(rows: Self.rows(manager.world, named: manager.config.workspaces))
        new.mode = manager.mode == "main" ? nil : manager.mode.prefix(1).uppercased()
        if !AXIsProcessTrusted() || manager.configError != nil { new.symbols.append("exclamationmark.triangle.fill") }
        // Some app hides what is typed, for a password. Hotkeys don't work until it stops
        if IsSecureEventInputEnabled() { new.symbols.append("lock.fill") }
        if new == picture { return }
        picture = new
        item.button?.image = Self.draw(new)
    }

    /// The workspaces that the config names, and any others with windows. The first half is in the top row
    static func rows(_ world: World, named: Set<String>) -> [[Cell]] {
        let cells = named.union(world.workspaces.keys).sorted { $0.isBefore($1) }.map { name in
            let workspace = world.workspaces[name]
            return Cell(
                name: name, isFocused: name == world.focused, isShown: world.isShown(name),
                isEmpty: workspace?.windows.isEmpty != false, isFullscreen: workspace?.fullscreen != nil)
        }
        let half = (cells.count + 1) / 2
        return cells.isEmpty ? [] : [Array(cells.prefix(half)), Array(cells.dropFirst(half))]
    }

    // MARK: - Drawing. AppKit asks for the picture whenever it likes, maybe not on the main thread

    /// A box is a workspace with windows, and a dot is an empty one. The focused one is solid, and the one of another
    /// monitor is solid and dimmed. A dot in a box stands for a fullscreen window
    nonisolated static func draw(_ picture: Picture) -> NSImage {
        let cell = CGSize(width: 12, height: 9)
        let space: CGFloat = 2
        let height = cell.height * 2 + space
        let texts =
            picture.mode.map {
                [NSAttributedString(string: "\($0) :", attributes: [.font: NSFont.boldSystemFont(ofSize: 13)])]
            } ?? []
        let symbols = picture.symbols.compactMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) }
        let columns = CGFloat(picture.rows.map(\.count).max() ?? 0)
        let left = texts.reduce(0) { $0 + $1.size().width + 4 } + symbols.reduce(0) { $0 + $1.size.width + 4 }
        let size = NSSize(width: left + columns * (cell.width + space) - space, height: height)
        // Drawn from the top. As a template, it takes the color of the menu bar
        let image = NSImage(size: size, flipped: true) { _ in
            var x: CGFloat = 0
            for symbol in symbols {
                symbol.draw(
                    in: NSRect(
                        x: x, y: (height - symbol.size.height) / 2, width: symbol.size.width, height: symbol.size.height),
                    from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
                x += symbol.size.width + 4
            }
            for text in texts {
                text.draw(at: NSPoint(x: x, y: (height - text.size().height) / 2))
                x += text.size().width + 4
            }
            for (row, cells) in picture.rows.enumerated() {
                for (column, content) in cells.enumerated() {
                    let origin = CGPoint(
                        x: x + CGFloat(column) * (cell.width + space), y: CGFloat(row) * (cell.height + space))
                    draw(content, in: CGRect(origin: origin, size: cell))
                }
            }
            return true
        }
        image.isTemplate = true
        return image
    }

    private nonisolated static func draw(_ cell: Cell, in rect: CGRect) {
        func dot(_ size: CGFloat) -> NSBezierPath {
            NSBezierPath(ovalIn: CGRect(origin: rect.center, size: .zero).insetBy(dx: -size / 2, dy: -size / 2))
        }
        func box(inset: CGFloat) -> NSBezierPath {
            NSBezierPath(roundedRect: rect.insetBy(dx: inset, dy: inset), xRadius: 2.5 - inset, yRadius: 2.5 - inset)
        }
        if cell.isShown {
            NSColor.black.withAlphaComponent(cell.isFocused ? 1 : 0.5).set()
            let shape = cell.isEmpty ? dot(6) : box(inset: 0)
            if cell.isFullscreen { shape.append(dot(3)) }  // A hole
            shape.windingRule = .evenOdd
            shape.fill()
        } else if cell.isEmpty {
            NSColor.black.withAlphaComponent(0.4).set()
            dot(2.5).fill()
        } else {
            NSColor.black.withAlphaComponent(0.7).set()
            let outline = box(inset: 0.75)
            outline.lineWidth = 1.5
            outline.stroke()
            if cell.isFullscreen { dot(3).fill() }
        }
    }

    // MARK: - Menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        func add(_ title: String, _ key: String = "", _ action: (() -> Void)? = nil) -> NSMenuItem {
            let item = NSMenuItem(title: title, action: action == nil ? nil : #selector(clicked), keyEquivalent: key)
            item.target = self
            item.representedObject = action
            menu.addItem(item)
            return item
        }
        if !AXIsProcessTrusted() {
            _ = add("AeroSpace needs the permission for Accessibility…") {
                NSWorkspace.shared.open(
                    URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
            }
            menu.addItem(.separator())
        }
        if let error = manager.configError {
            _ = add("The config has a mistake, so it wasn't loaded:")
            _ = add("\(error)", "", openConfig)
            menu.addItem(.separator())
        }
        for (name, workspace) in manager.world.workspaces.sorted(by: { $0.key.isBefore($1.key) })
        where !workspace.windows.isEmpty {
            let apps = Set(workspace.windows.compactMap { manager.windows[$0]?.app.name }).sorted().joined(separator: ", ")
            add("\(name)   \(apps)") { [manager] in manager.run([.workspace(name)]) }.state =
                name == manager.world.focused ? .on : .off
        }
        menu.addItem(.separator())
        _ = add("Open config", ",", openConfig)
        _ = add("Reload config", "r") { [manager] in manager.run([.reloadConfig]) }
        _ = add("Quit AeroSpace \(commit)", "q") { NSApp.terminate(nil) }
    }

    private func openConfig() { NSWorkspace.shared.open(Config.file) }

    @objc private func clicked(_ item: NSMenuItem) { (item.representedObject as? () -> Void)?() }
}

import CoreGraphics
import Testing

@testable import AeroSpace

@Suite struct ConfigTests {
    @Test func everythingThatCanBeInIt() throws {
        let config = try Config(
            """
            gap = 13
            float = 'personal.slowroads.web'
            tile = ['a', 'b']
            [mode.main.binding]
                alt-1 = 'workspace 1'
                alt-shift-q = 'move-node-to-workspace ′1'
                alt-shift-semicolon = 'mode service'
            [mode.service.binding]
                esc = ['reload-config', 'mode main']
            """)
        #expect(config.gap == 13)
        #expect(config.float == ["personal.slowroads.web"] && config.tile == ["a", "b"])
        #expect(config.modes["main"]?[Hotkey(key: 18, modifiers: .maskAlternate)] == [.workspace("1")])
        #expect(config.modes["service"]?[Hotkey(key: 53, modifiers: [])] == [.reloadConfig, .mode("main")])
        #expect(config.workspaces == ["1", "′1"])
    }

    @Test(arguments: [
        ("gaps = 1", "There is no option 'gaps'"),
        ("gap = 'a'", "gap"),
        ("[mode.main.binding]\nalt-foo = 'move left'", "mode.main.binding.alt-foo: There is no key 'foo'"),
        (
            "[mode.main.binding]\nhyper-a = 'move left'",
            "mode.main.binding.hyper-a: There is no modifier 'hyper'. There are cmd, alt, ctrl and shift"
        ),
        ("[mode.main.binding]\nalt-a = 'fly'", "mode.main.binding.alt-a: There is no command 'fly'"),
        ("[mode.main.binding]\nalt-shift-a = 'fly'\nshift-alt-a = 'fly'", "mode.main.binding"),
        ("[mode.main.binding]\nalt-a = 'mode servcie'", "There is no mode 'servcie'"),
        ("gap = ", "(Line 1)"),
    ])
    func mistakesSayWhereTheyAre(_ toml: String, _ message: String) {
        let error = #expect(throws: ConfigError.self) { try Config(toml) }
        #expect(error?.description.hasPrefix(message) == true, "\(error?.description ?? "")")
    }

    @Test func commands() throws {
        for (text, command) in [
            ("focus left", Command.focus(.left)),
            ("resize +50", .resize(50)),
            ("resize -50", .resize(-50)),
            ("fullscreen", .fullscreen(width: nil)),
            ("fullscreen --width 0.66", .fullscreen(width: 0.66)),
            ("workspace-back-and-forth", .workspaceBackAndForth),
            ("exec-and-forget open -a 'Napkin.app'", .execAndForget("open -a 'Napkin.app'")),
        ] {
            #expect(try Command(text) == command)
        }
        for text in [
            "", "focus", "focus north", "resize much", "fullscreen --width", "fullscreen now", "workspace",
            "reload-config twice",
        ] {
            #expect(throws: ConfigError.self, "\(text)") { try Command(text) }
        }
    }

    @Test func onePressIsOneCommand() throws {
        let keyboard = Keyboard()
        let hotkey = try Hotkey("alt-f")
        let other = try Hotkey("f")
        keyboard.hotkeys = [hotkey]
        #expect(!keyboard.press(other, isRepeat: false))
        #expect(keyboard.press(hotkey, isRepeat: false))
        keyboard.hotkeys = []  // The command has changed the mode, and the key is still down
        #expect(keyboard.press(hotkey, isRepeat: true))
        #expect(keyboard.press(other, isRepeat: true))  // Alt was released first
        // The key is held down in a game, and Alt comes in later
        keyboard.hotkeys = [hotkey]
        #expect(!keyboard.press(other, isRepeat: false))
        #expect(!keyboard.press(hotkey, isRepeat: true))
        keyboard.hotkeys = []
        #expect(!keyboard.press(hotkey, isRepeat: false))
        #expect(!keyboard.press(hotkey, isRepeat: true))  // Its release got lost, and it's an ordinary key now
    }

    @Test func capsLockDoesNotMakeAnotherHotkey() {
        #expect(
            Hotkey(key: 1, modifiers: [.maskAlternate, .maskAlphaShift, .maskSecondaryFn])
                == Hotkey(key: 1, modifiers: .maskAlternate))
    }

    /// 1 to 5 are on the number keys, and ′1 to ′5 on the keys below them
    @Test func everyWorkspaceIsWhereItsKeyIs() {
        let monitor = CGRect(x: 0, y: 0, width: 100, height: 100)
        var world = World(monitors: [Monitor(frame: monitor, visible: monitor)])
        world.show("2")
        world.add(1, to: "′1", tiled: true)
        let names = ["′5", "3", "1", "2", "′1", "4", "5", "′2", "′3", "′4"]
        let rows = MenuBar.rows(world, named: Set(names))
        #expect(rows.map { $0.map(\.name) } == [["1", "2", "3", "4", "5"], ["′1", "′2", "′3", "′4", "′5"]])
        #expect(rows[0][1] == MenuBar.Cell(name: "2", isFocused: true, isShown: true))
        #expect(rows[1][0] == MenuBar.Cell(name: "′1", isEmpty: false))
        world.add(2, to: "6", tiled: true)
        #expect(MenuBar.rows(world, named: Set(names))[0].map(\.name) == ["1", "2", "3", "4", "5", "6"])
    }

    @Test func retriesGetRareAndEnd() {
        var retries = Retries()
        var delays: [Duration] = []
        while let delay = retries.delay(for: [10]) {
            delays.append(delay)
            #expect(retries.next(of: [10]) == [10])
        }
        #expect(
            delays == [
                .milliseconds(250), .milliseconds(500), .seconds(1), .seconds(2), .seconds(4), .seconds(8), .seconds(8),
                .seconds(8),
            ])
        #expect(retries.delay(for: [10, 11]) == .milliseconds(250))  // Another window starts at the beginning
        #expect(retries.next(of: [10, 11]) == [11])
        #expect(retries.delay(for: []) == nil)
        #expect(retries.delay(for: [10]) == .milliseconds(250))  // It was managed meanwhile
    }
}

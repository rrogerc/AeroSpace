import Foundation
import Testing

@testable import AeroSpace

@Suite struct WindowManagerTests {
    let mac = FakeMac()
    let manager: WindowManager
    let terminal, browser, music: FakeApp

    /// The terminal has window 1 on the left, and the browser window 2 on the right
    init() async {
        terminal = mac.launch("Terminal")
        browser = mac.launch("Browser")
        music = mac.launch("Music")
        manager = WindowManager(desktop: mac)
        manager.world.gap = 10
        await manager.start()
        terminal.open(1)
        await manager.notice(terminal)
        browser.open(2)
        await manager.notice(browser)
    }

    private var left: CGRect { CGRect(x: 10, y: 40, width: 945, height: 1030) }
    private var right: CGRect { CGRect(x: 965, y: 40, width: 945, height: 1030) }
    private var whole: CGRect { CGRect(x: 10, y: 40, width: 1900, height: 1030) }

    private func frame(_ window: WindowID) -> CGRect? { mac.windows([window])?[window]?.frame }
    private func isParked(_ window: WindowID) -> Bool { frame(window).map(manager.world.isOffScreen) == true }

    // MARK: - Windows

    @Test func newWindowsGetTiles() {
        #expect(frame(1) == left)
        #expect(frame(2) == right)
        #expect(manager.world.focusedWindow == 2)
    }

    /// `aerospace state`
    @Test func theStateIsJSON() throws {
        let state = try #require(try JSONSerialization.jsonObject(with: Data(manager.state.utf8)) as? [String: Any])
        let windows = try #require(state["windows"] as? [String: [String: Any]])
        #expect(windows["1"]?["app"] as? String == "Terminal")
        #expect(windows["2"]?["workspace"] as? String == "1")
        #expect(state["focusedWindow"] as? Int == 2)
    }

    @Test func aClosedWindowGivesItsPlaceAndTheKeyboardToTheOther() async {
        browser.shut(2)
        await manager.notice(browser)
        #expect(frame(1) == whole)
        #expect(mac.frontmostApp == terminal.pid)
    }

    @Test func dialogsFloatAndPopupsAreLeftAlone() async throws {
        browser.open(3, CGRect(x: 700, y: 300, width: 400, height: 200), .dialog)
        browser.open(4, CGRect(x: 900, y: 500, width: 50, height: 20), .popup, focus: false)
        await manager.notice(browser)
        #expect(frame(2) == right)
        #expect(manager.world.focusedWindow == 3)
        #expect(manager.world.workspace(of: 4) == nil)
        // The popup turns out to be a window
        let traits = try #require(browser.content[2]?.traits)
        browser.content[4]?.traits = traits
        await manager.notice(browser)
        #expect(manager.world.isTiled(4))
    }

    @Test func theConfigDecidesWhatFloats() async throws {
        manager.config.float = ["test.Music"]
        manager.config.tile = ["test.Browser"]
        music.open(3)
        browser.open(4, .zero, .dialog)
        await manager.notice()
        #expect(!manager.world.isTiled(3))
        #expect(manager.world.isTiled(4))
    }

    @Test func aHangingAppDoesNotHoldUpTheOthers() async {
        music.isHanging = true
        browser.open(3)
        await manager.notice()
        #expect(manager.world.isTiled(3))
        await manager.finishCommands()
    }

    // MARK: - Hidden workspaces

    @Test func aSwitchHidesTheWindowsInTheCornerAndBringsThemBack() async throws {
        try await manager.type("workspace 2")
        #expect(frame(1)?.origin == CGPoint(x: 1919, y: 1048))
        #expect(isParked(2))
        try await manager.type("workspace 1")
        #expect(frame(1) == left)
        #expect(frame(2) == right)
        #expect(mac.frontmostApp == browser.pid)
    }

    /// Otherwise, the wallpaper would show in between
    @Test func theOldWorkspaceStaysUntilTheNewOneIsOnScreen() async throws {
        try await manager.type("workspace 2")
        music.open(3)
        await manager.notice(music)
        try await manager.type("workspace 1")
        music.delay = .milliseconds(60)
        manager.run([.workspace("2")])
        await manager.finishCommands()
        try await Task.sleep(for: .milliseconds(20))
        #expect(isParked(3) && frame(1) == left)
        await manager.settle()
        #expect(frame(3) == whole && isParked(1) && isParked(2))
    }

    @Test func anAppThatNeverMovesItsWindowDoesNotKeepTheOldWorkspaceForLong() async throws {
        try await manager.type("workspace 2")
        music.open(3)
        await manager.notice(music)
        try await manager.type("workspace 1")
        music.delay = .seconds(100)
        try await manager.type("workspace 2")
        #expect(isParked(1) && isParked(2))
    }

    @Test func quickSwitchesOnlyShowTheLastWorkspace() async throws {
        try await manager.type("workspace 2")
        music.open(3)
        await manager.notice(music)
        try await manager.type("workspace 4")
        let before = music.requests.count
        try await manager.type("workspace 2", "workspace 3", "workspace 1")
        #expect(music.requests.count == before)
        #expect(frame(1) == left)
        #expect(manager.world.previous == "3")
    }

    @Test func aQuickSwitchBackAndForthLosesNothing() async throws {
        browser.open(3, CGRect(x: 700, y: 300, width: 400, height: 200), .dialog)
        await manager.notice(browser)
        try await manager.type("workspace 2")
        browser.delay = .milliseconds(40)
        for workspace in ["1", "2", "1", "2"] {
            manager.run([.workspace(workspace)])
            await manager.finishCommands()
            try await Task.sleep(for: .milliseconds(10))
        }
        await manager.settle()
        try await Task.sleep(for: .milliseconds(60))
        #expect(isParked(1) && isParked(2) && isParked(3))
        browser.delay = nil
        try await manager.type("workspace 1")
        #expect(frame(3) == CGRect(x: 700, y: 300, width: 400, height: 200))
        #expect(frame(2) == right)
    }

    @Test func aHiddenWindowThatComesOutIsHiddenAgain() async throws {
        try await manager.type("workspace 2")
        browser.content[2]?.frame = right
        await manager.notice(browser)
        #expect(isParked(2))
    }

    @Test func quittingPutsEveryWindowBack() async throws {
        browser.open(3, CGRect(x: 700, y: 300, width: 400, height: 200), .dialog)
        await manager.notice(browser)
        try await manager.type("workspace 2")
        manager.quit()
        #expect(frame(1) == left && frame(2) == right)
        #expect(frame(3) == CGRect(x: 700, y: 300, width: 400, height: 200))
    }

    // MARK: - Commands

    @Test func aWindowGoesToAnotherWorkspaceAndTheFocusStays() async throws {
        try await manager.type("move-node-to-workspace 2")
        #expect(isParked(2) && frame(1) == whole)
        #expect(mac.frontmostApp == terminal.pid)
        try await manager.type("workspace 2")
        #expect(frame(2) == whole)
    }

    @Test func commandsWorkOnTheWindowThatWasJustClicked() async throws {
        terminal.focus(1)  // Nobody has told AeroSpace yet
        try await manager.type("move-node-to-workspace 2")
        #expect(manager.world.workspace(of: 1) == "2")
    }

    @Test func aBusyAppDoesNotHoldUpASwitch() async throws {
        terminal.focus(1)
        terminal.isHanging = true
        let time = await ContinuousClock().measure {
            manager.run([.workspace("2")])
            await manager.finishCommands()
        }
        #expect(time < .milliseconds(200))
        #expect(manager.world.focused == "2")
        terminal.isHanging = false
    }

    @Test func aFloatingWindowGetsItsSizeBack() async throws {
        try await manager.type("toggle-floating")
        #expect(frame(2)?.size == CGSize(width: 600, height: 400))
        #expect(frame(1) == whole)
        try await manager.type("toggle-floating")
        #expect(frame(2) == right)
    }

    @Test func focusReachesFloatingWindows() async throws {
        browser.open(3, CGRect(x: 1500, y: 300, width: 300, height: 200), .dialog)
        await manager.notice(browser)
        try await manager.type("focus left")
        #expect(mac.stack.first == 2)
        try await manager.type("focus right")
        #expect(mac.stack.first == 3)
        try await manager.type("focus left", "focus left")
        #expect(mac.stack.first == 1)
    }

    @Test func allOtherWindowsClose() async throws {
        try await manager.type("close-all-windows-but-current")
        #expect(terminal.content.isEmpty)
        #expect(frame(2) == whole)
    }

    // MARK: - Focus

    @Test func theWorkspaceFollowsASwitchToAnotherApp() async throws {
        try await manager.type("workspace 2")
        terminal.focus(1)
        await manager.notice(terminal)
        #expect(manager.world.focused == "1")
        #expect(frame(1) == left && frame(2) == right)
    }

    @Test func theWorkspaceStaysWhenMacOSPicksAnAppAfterAQuit() async throws {
        try await manager.type("workspace 2")
        music.open(3)
        await manager.notice(music)
        mac.quit(music, activates: terminal)
        await manager.notice(terminal)
        #expect(manager.world.focused == "2")
        #expect(isParked(1))
        // The next switch is one of the user again
        browser.focus(2)
        await manager.notice(browser)
        #expect(manager.world.focused == "1")
    }

    /// The app may be gone from accessibility before macOS picks the next one
    @Test func theWorkspaceStaysWhenTheWindowIsGoneFirst() async throws {
        try await manager.type("workspace 2")
        music.open(3)
        await manager.notice(music)
        music.shut(3)
        await manager.notice(music)
        terminal.focus(1)
        await manager.notice(terminal)
        #expect(manager.world.focused == "2")
    }

    /// A game that never answered while it was loading
    @Test func theWorkspaceStaysWhenAnUnknownAppQuits() async throws {
        try await manager.type("workspace 2")
        music.open(3)
        music.unseen = [3]
        await manager.notice(music)
        mac.quit(music, activates: terminal)
        await manager.notice(terminal)
        #expect(manager.world.focused == "2")
    }

    /// The user is on another workspace by the time that the app of workspace 2 has come to the front
    @Test(arguments: ["1", "5"]) func aLateAppDoesNotUndoTheLastSwitch(_ workspace: String) async throws {
        try await manager.type("workspace 2")
        music.open(3)
        await manager.notice(music)
        try await manager.type("workspace 1")
        await manager.notice(browser)
        manager.run([.workspace("2")])
        await manager.finishCommands()
        mac.frontmostApp = browser.pid  // The app takes its time
        manager.run([.workspace(workspace)])
        await manager.finishCommands()
        music.focus(3)
        await manager.notice(music)
        #expect(manager.world.focused == workspace)
        // The next time, it's the user
        try await manager.type("workspace 1")
        await manager.notice(browser)
        music.focus(3)
        await manager.notice(music)
        #expect(manager.world.focused == "2")
    }

    /// The app gives the keyboard to its window on workspace 1, and WindowServer still shows the closed one
    @Test func closingAWindowDoesNotShowTheWorkspaceOfAnotherOne() async throws {
        try await manager.type("workspace 2")
        browser.open(3)
        await manager.notice(browser)
        browser.shut(3, fades: true)
        let before = terminal.requests.count
        await manager.notice(browser)
        #expect(manager.world.focused == "2")
        #expect(terminal.requests.count == before)
    }

    @Test func anAppThatDoesNotAnswerKeepsItsWindowsAndTheKeyboard() async throws {
        await manager.notice()
        browser.isSilent = true
        await manager.notice(browser)
        #expect(manager.world.isTiled(2) && manager.keyWindow == 2)
        try await manager.type("workspace 5")
        await manager.notice(browser)
        browser.isSilent = false
        await manager.notice(browser)
        #expect(manager.world.focused == "5")
    }

    /// WindowServer still knows the window when macOS picks the next app, and accessibility doesn't
    @Test func theWorkspaceComesBackWhenItsWindowWasGoneAfterAll() async throws {
        try await manager.type("workspace 2")
        music.open(3)
        await manager.notice(music)
        terminal.focus(1)
        await manager.notice(terminal)
        #expect(manager.world.focused == "1")
        music.unseen = [3]
        await manager.notice(music)
        #expect(manager.world.focused == "2")
    }

    /// It was minimized, and the app tells that after its other window has the keyboard
    @Test func theKeyboardComesBackFromAnotherWindowOfTheApp() async throws {
        try await manager.type("workspace 2")
        for window: WindowID in [3, 4] {
            browser.open(window)
            await manager.notice(browser)
        }
        browser.focus(2)
        await manager.notice(browser)
        #expect(manager.world.focused == "1")
        browser.content[4]?.isMinimized = true
        await manager.notice(browser)
        #expect(manager.world.focused == "2" && browser.focused == 3)
    }

    @Test func aWindowThatClosesOnTheLastWorkspaceDoesNotUndoAClick() async throws {
        try await manager.type("workspace 2")
        music.open(3)
        await manager.notice(music)
        terminal.focus(1)
        await manager.notice(terminal)
        try await manager.type("workspace 2")
        browser.shut(2)
        await manager.notice(browser)
        #expect(manager.world.focused == "2")
    }

    @Test func aWindowThatClosesOnTheLastWorkspaceDoesNotUndoASwitch() async throws {
        try await manager.type("workspace 2")
        browser.shut(2)
        await manager.notice(browser)
        #expect(manager.world.focused == "2")
    }

    @Test func theDeathOfAnotherWindowDoesNotMatter() async throws {
        try await manager.type("workspace 2")
        music.open(3)
        browser.open(4)
        await manager.notice()
        music.shut(3)
        await manager.notice(music)
        terminal.focus(1)
        await manager.notice(terminal)
        #expect(manager.world.focused == "1")
    }

    // MARK: - What macOS does with windows

    /// macOS picks the terminal on the other workspace then
    @Test func hidingAnAppStaysOnTheWorkspace() async throws {
        try await manager.type("workspace 2")
        for (app, window) in [(music, 3), (browser, 4), (browser, 5)] as [(FakeApp, WindowID)] {
            app.open(window)
            await manager.notice(app)
        }
        browser.isHidden = true
        mac.frontmostApp = terminal.pid
        await manager.notice(terminal)
        #expect(manager.world.focused == "2" && frame(3) == whole)
        #expect(mac.frontmostApp == music.pid && browser.isHidden)
    }

    @Test func hidingTheLastAppStaysOnTheEmptyWorkspace() async throws {
        try await manager.type("workspace 2")
        music.open(3)
        await manager.notice(music)
        music.isHidden = true
        mac.frontmostApp = terminal.pid
        await manager.notice(terminal)
        #expect(manager.world.focused == "2" && manager.world.focusedWindow == nil)
    }

    /// The app gives the keyboard to its window on the other workspace then
    @Test func minimizingAWindowStaysOnTheWorkspace() async throws {
        try await manager.type("workspace 2")
        for (app, window) in [(music, 3), (browser, 4)] as [(FakeApp, WindowID)] {
            app.open(window)
            await manager.notice(app)
        }
        browser.content[4]?.isMinimized = true
        browser.focused = 2
        await manager.notice(browser)
        #expect(manager.world.focused == "2" && frame(3) == whole)
        #expect(mac.frontmostApp == music.pid)
    }

    /// It does that because somebody switches to another app, before or after AeroSpace knows of the switch
    @Test(arguments: [Window.State.minimized, .hidden], [true, false])
    func anAppThatHidesItselfDoesNotUndoTheSwitch(_ state: Window.State, _ isLate: Bool) async throws {
        try await manager.type("workspace 2")
        for (app, window) in [(music, 3), (browser, 4)] as [(FakeApp, WindowID)] {
            app.open(window)
            await manager.notice(app)
        }
        manager.switchedFrom = browser.pid
        terminal.focus(1)
        if isLate { await manager.notice(terminal) }
        await set(state, 4, of: browser)
        await manager.notice()
        #expect(manager.world.focused == "1" && mac.frontmostApp == terminal.pid)
    }

    private func set(_ state: Window.State?, _ window: WindowID, of app: FakeApp) async {
        app.isHidden = state == .hidden
        app.content[window]?.isMinimized = state == .minimized
        app.content[window]?.isNativeFullscreen = state == .fullscreen
        await manager.notice(app)
    }

    /// 1 on the left, and 2 above 3 on the right. The terminal has the keyboard
    private func openThird() async throws -> World {
        music.open(3)
        await manager.notice(music)
        try await manager.type("resize +100", "focus left", "resize +100")
        return manager.world
    }

    @Test(arguments: [Window.State.minimized, .hidden, .fullscreen])
    func aWindowThatComesBackGetsItsOldTile(_ state: Window.State) async throws {
        let before = try await openThird()
        await set(state, 2, of: browser)
        #expect(!manager.world.isTiled(2) && manager.world.isTiled(3))
        try await manager.type("workspace 5", "workspace 1")
        await set(nil, 2, of: browser)
        #expect(manager.world.workspaces == before.workspaces)
    }

    @Test(arguments: [Window.State.minimized, .hidden, .fullscreen])
    func aCommandMeanwhileCountsMoreThanTheOldTile(_ state: Window.State) async throws {
        _ = try await openThird()
        await set(state, 2, of: browser)
        try await manager.type("toggle-split")
        await set(nil, 2, of: browser)
        #expect(manager.world.isTiled(2))
        #expect(frame(3)?.width == whole.width)
    }

    /// Its app brings it back by itself
    @Test func aWindowThatComesBackDoesNotTakeTheFocus() async throws {
        await set(.minimized, 2, of: browser)
        await manager.notice(terminal)
        #expect(manager.keyWindow == 1)
        await set(nil, 2, of: browser)
        #expect(manager.world.focusedWindow == 1)
        #expect(frame(1) == left && frame(2) == right)
    }

    @Test func nativeFullscreenWindowsComeBackOneByOne() async throws {
        let before = try await openThird()
        await set(.fullscreen, 2, of: browser)
        await set(.fullscreen, 3, of: music)
        await set(nil, 2, of: browser)
        #expect(manager.world.isTiled(2) && !manager.world.isTiled(3))
        await set(nil, 3, of: music)
        #expect(manager.world.workspaces == before.workspaces)
    }

    @Test func aMinimizedWindowComesBackWhereTheUserIs() async throws {
        browser.content[2]?.isMinimized = true
        await manager.notice(browser)
        #expect(frame(1) == whole)
        try await manager.type("workspace 2")
        browser.content[2]?.isMinimized = false
        await manager.notice(browser)
        #expect(manager.world.workspace(of: 2) == "2")
        #expect(frame(2) == whole)
    }

    /// It says that it's a dialog until it comes back
    @Test func aWindowThatWasMinimizedBeforeAeroSpaceStartedGetsATileLater() async throws {
        music.open(3, focus: false)
        let traits = try #require(music.content[3]?.traits)
        music.content[3]?.isMinimized = true
        music.content[3]?.traits.subrole = "AXDialog"
        let next = WindowManager(desktop: mac)
        await next.start()
        await next.settle()
        #expect(next.world.workspace(of: 3) == nil)
        music.content[3]?.isMinimized = false
        music.content[3]?.traits = traits
        next.refresh(.all)
        await next.settle()
        #expect(next.world.isTiled(3))
    }

    @Test func aHiddenAppComesBackWhereItWas() async throws {
        browser.isHidden = true
        await manager.notice(browser)
        #expect(frame(1) == whole)
        try await manager.type("workspace 2")
        browser.isHidden = false
        await manager.notice(browser)
        #expect(manager.world.workspace(of: 2) == "1")
    }

    @Test func switchingToAHiddenAppShowsItsWorkspace() async throws {
        browser.isHidden = true
        await manager.notice(browser)
        try await manager.type("workspace 2")
        browser.focus(2)
        await manager.notice(browser)
        #expect(manager.world.focused == "1" && manager.world.focusedWindow == 2)
        #expect(frame(1) == left && frame(2) == right)
    }

    @Test func aMinimizedWindowComesBackWithTheKeyboard() async throws {
        browser.content[2]?.isMinimized = true
        terminal.focus(1)
        await manager.notice()
        browser.content[2]?.isMinimized = false
        browser.focus(2)
        await manager.notice(browser)
        #expect(manager.world.focusedWindow == 2)
    }

    @Test func aNativeFullscreenWindowKeepsItsWorkspace() async throws {
        browser.content[2]?.isNativeFullscreen = true
        browser.content[2]?.frame = mac.monitors[0].frame
        await manager.notice(browser)
        #expect(frame(1) == whole)
        #expect(frame(2) == mac.monitors[0].frame)
        #expect(manager.world.workspace(of: 2) == "1")
        browser.content[2]?.isNativeFullscreen = false
        await manager.notice(browser)
        #expect(manager.world.isTiled(2))
    }

    @Test func theWorkspaceIsTheSameAfterUnlocking() async throws {
        try await manager.type("workspace 5")
        await manager.notice()
        mac.isLocked = true
        mac.frontmostApp = 1
        await manager.notice()
        mac.isLocked = false
        mac.frontmostApp = browser.pid
        await manager.notice()
        #expect(manager.world.focused == "5")
    }

    /// Accessibility sees no windows on a locked screen
    @Test func aLockedScreenChangesNothing() async throws {
        try await manager.type("move left", "workspace 2")
        music.open(3)
        await manager.notice(music)
        let before = manager.world
        for app in [terminal, browser, music] { app.unseen = Set(app.content.keys) }
        await manager.notice()
        #expect(manager.windows.isEmpty)
        for app in [terminal, browser, music] {
            app.unseen = []
            await manager.notice(app)
        }
        #expect(manager.world.workspaces == before.workspaces)
        #expect(manager.world.focused == "2")
    }

    @Test func aRestartChangesNothing() async throws {
        try await manager.type("move left", "resize +100", "workspace 2")
        music.open(3)
        await manager.notice(music)
        manager.quit()
        let next = WindowManager(desktop: mac)
        next.world.gap = 10
        await next.start(from: manager.world)
        await next.settle()
        #expect(next.world == manager.world)
        #expect(isParked(1) && isParked(2) && frame(3) == whole)
    }

    @Test func aNativeFullscreenWindowGetsItsTileBackAfterARestart() async throws {
        browser.content[2]?.isNativeFullscreen = true
        await manager.notice(browser)
        let next = WindowManager(desktop: mac)
        await next.start(from: manager.world)
        #expect(next.world.workspace(of: 2) == "1" && !next.world.isTiled(2))
        browser.content[2]?.isNativeFullscreen = false
        next.refresh(.all)
        await next.settle()
        #expect(next.world.isTiled(2))
    }

    /// Spotify only hides its window when it's closed, and shows the same one again later
    @Test func aWindowThatComesBackLaterDoesNotShuffleNewOnes() async throws {
        try await manager.type("workspace 2")
        music.open(3)
        await manager.notice(music)
        music.unseen = [3]
        await manager.notice(music)
        for id: WindowID in 4...6 {
            terminal.open(id)
            await manager.notice(terminal)
        }
        let before = manager.world.workspaces["2"]?.tiles
        try await manager.type("workspace 1")
        music.unseen = []
        music.focus(3)
        await manager.notice(music)
        #expect(manager.world.focused == "2" && manager.world.focusedWindow == 3)
        #expect(manager.world.workspaces["2"]?.tiles?.filter { $0 != 3 } == before)
    }

    // MARK: - Mouse

    @Test func aDraggedTileTradesPlaces() async throws {
        mac.isMouseDown = true
        mac.mouse = CGPoint(x: 100, y: 100)
        browser.content[2]?.frame.origin = CGPoint(x: 90, y: 90)
        manager.heard("AXMoved", from: browser.pid, window: 2)
        await manager.settle()
        #expect(frame(1) == right)
        #expect(frame(2)?.origin == CGPoint(x: 90, y: 90))  // It's still in the hand
        mac.isMouseDown = false
        manager.mouseUp()
        await manager.settle()
        #expect(frame(2) == left)
    }

    /// Somebody drags a file, and switches the workspace with the button down
    @Test func aWindowThatAeroSpaceMovesIsNotDragged() async throws {
        mac.isMouseDown = true
        mac.mouse = CGPoint(x: 100, y: 100)
        browser.justMoved = [2]
        manager.heard("AXMoved", from: browser.pid, window: 2)
        await manager.settle()
        #expect(frame(1) == left && frame(2) == right)
    }

    @Test func aFullscreenWindowDoesNotChangeTheTilesUnderIt() async throws {
        try await manager.type("fullscreen --width 0.5")
        let before = manager.world
        mac.isMouseDown = true
        for event in ["AXResized", "AXMoved"] {
            browser.content[2]?.frame = CGRect(x: 100, y: 100, width: 300, height: 300)
            manager.heard(event, from: browser.pid, window: 2)
            await manager.settle()
        }
        mac.isMouseDown = false
        manager.mouseUp()
        await manager.settle()
        #expect(manager.world == before)
        #expect(frame(2)?.width == 950)
    }

    @Test func aDraggedEdgeMovesTheDivider() async throws {
        mac.isMouseDown = true
        browser.content[2]?.frame = CGRect(x: 865, y: 40, width: 1045, height: 1030)
        manager.heard("AXResized", from: browser.pid, window: 2)
        await manager.settle()
        mac.isMouseDown = false
        manager.mouseUp()
        await manager.settle()
        #expect(frame(1) == CGRect(x: 10, y: 40, width: 845, height: 1030))
        #expect(frame(2) == CGRect(x: 865, y: 40, width: 1045, height: 1030))
    }

    // MARK: - Monitors

    @Test func windowsMoveBetweenMonitors() async throws {
        let second = Monitor(
            frame: CGRect(x: 1920, y: 0, width: 1000, height: 800), visible: CGRect(x: 1920, y: 0, width: 1000, height: 800))
        mac.monitors.append(second)
        await manager.notice()
        #expect(manager.world.monitors.count == 2)
        try await manager.type("move-workspace-to-next-monitor")
        #expect(manager.world.monitor(of: "1").frame == second.frame)
        #expect(frame(1) == CGRect(x: 1930, y: 10, width: 485, height: 780))
        #expect(second.frame.contains(mac.mouse))
        // A click on the empty monitor
        mac.mouse = CGPoint(x: 500, y: 500)
        manager.mouseUp()
        await manager.settle()
        #expect(manager.world.focused != "1")
        // The monitor goes, and its workspace with it
        mac.monitors.removeLast()
        await manager.notice()
        #expect(manager.world.monitors.count == 1)
        try await manager.type("workspace 1")
        #expect(frame(1) == left)
    }
}

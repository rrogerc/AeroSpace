import CoreGraphics
import Testing

@testable import AeroSpace

@Suite struct WorldTests {
    private let main = Monitor(
        frame: CGRect(x: 0, y: 0, width: 1600, height: 1000), visible: CGRect(x: 0, y: 100, width: 1600, height: 900))
    private let right = Monitor(
        frame: CGRect(x: 1600, y: 0, width: 1000, height: 1000), visible: CGRect(x: 1600, y: 0, width: 1000, height: 1000))

    /// Workspace 1 with the tiles 1 | 2 / 3. The keyboard is in 3
    private func world(_ monitors: Monitor..., gap: CGFloat = 0) -> World {
        var world = World(monitors: monitors.isEmpty ? [main] : monitors, gap: gap)
        for window: WindowID in 1...3 { world.add(window, to: "1", tiled: true, getsFocus: true) }
        return world
    }

    private func tiles(_ world: World, _ workspace: String = "1") -> Tile? { world.workspaces[workspace]?.tiles }

    @Test func everyGapIsTheSame() {
        let frames = world(gap: 20).frames(of: "1")
        #expect(
            frames == [
                1: CGRect(x: 20, y: 120, width: 770, height: 860),
                2: CGRect(x: 810, y: 120, width: 770, height: 420),
                3: CGRect(x: 810, y: 560, width: 770, height: 420),
            ])
    }

    @Test func aNewWindowInTheBackgroundLeavesTheKeyboardWhereItIs() {
        var world = world()
        world.add(4, to: "1", tiled: true)
        #expect(world.focusedWindow == 3)
        #expect(tiles(world) == 1 | 2 / (3 | 4))
    }

    @Test func theWindowThatHadTheKeyboardBeforeGetsItBack() {
        var world = world()
        world.focus(1)
        world.focus(2)
        world.remove(2)
        #expect(world.focusedWindow == 1)
    }

    @Test func focusGoesToTheNeighborThatHadTheKeyboardLast() {
        var world = world()
        world.focus(2)
        world.focus(1)
        #expect(world.window(.right, floating: [:]) == 2)
        world.focus(3)
        world.focus(1)
        #expect(world.window(.right, floating: [:]) == 3)
        #expect(world.window(.left, floating: [:]) == nil)
    }

    @Test func resizeGrowsTheWindowOnBothSidesOfASplit() {
        var world = world()
        world.resize(by: 80)
        #expect(world.frames(of: "1")[3]?.height.rounded() == 530)
        world.focus(1)
        world.resize(by: 80)
        #expect(world.frames(of: "1")[1]?.width.rounded() == 880)
    }

    @Test func splitsToggleAndReset() {
        var world = world()
        world.toggleSplit()
        #expect(tiles(world) == 1 | (2 | 3))
        world.move(.left)
        world.resetLayout()
        #expect(tiles(world) == 1 | 3 / 2)
    }

    @Test func commandsLeaveTheTilesAloneWhenAFloatingWindowHasTheKeyboard() {
        var world = world()
        world.add(4, to: "1", tiled: false, getsFocus: true)
        let before = world
        world.move(.left)
        world.resize(by: 50)
        world.toggleSplit()
        world.toggleFullscreen(width: nil)
        #expect(world == before)
    }

    // MARK: - Fullscreen

    @Test func fullscreenTakesTheWholeMonitorOrAShareOfIt() {
        var world = world(gap: 20)
        world.toggleFullscreen(width: nil)
        #expect(world.frames(of: "1")[3] == CGRect(x: 20, y: 120, width: 1560, height: 860))
        world.toggleFullscreen(width: 0.5)  // Any fullscreen command ends fullscreen
        #expect(world.frames(of: "1")[3] == CGRect(x: 810, y: 560, width: 770, height: 420))
        world.toggleFullscreen(width: 0.5)
        #expect(world.frames(of: "1")[3] == CGRect(x: 410, y: 120, width: 780, height: 860))
    }

    @Test func fullscreenEndsWithTheKeyboardInAnotherTile() {
        var world = world()
        world.toggleFullscreen(width: nil)
        world.add(4, to: "1", tiled: false, getsFocus: true)  // A dialog doesn't end it
        #expect(world.workspaces["1"]?.fullscreen != nil)
        world.focus(1)
        world.focus(3)
        #expect(world.workspaces["1"]?.fullscreen == nil)
    }

    @Test func fullscreenSurvivesWhenAnotherWindowCloses() {
        var world = world()
        world.focus(1)
        world.toggleFullscreen(width: nil)
        world.focus(1)
        world.remove(3)
        #expect(world.workspaces["1"]?.fullscreen?.window == 1)
        #expect(tiles(world) == 1 | 2)
    }

    /// A single tile takes up the workspace already. So the next `fullscreen --width 0.66` centers it, and doesn't end
    /// a fullscreen that nobody can see
    @Test func fullscreenOfASingleTileNeedsAWidth() {
        var world = world()
        world.toggleFullscreen(width: nil)
        world.remove(1)
        world.remove(2)
        #expect(world.workspaces["1"]?.fullscreen == nil)
        world.toggleFullscreen(width: nil)
        #expect(world.workspaces["1"]?.fullscreen == nil)
        world.toggleFullscreen(width: 0.66)
        #expect(world.workspaces["1"]?.fullscreen?.width == 0.66)
    }

    @Test func aSentWindowKeepsItsWidth() {
        var world = world()
        world.toggleFullscreen(width: 0.66)
        world.sendWindow(to: "2")
        #expect(world.workspaces["2"]?.fullscreen?.width == 0.66)
        world.focus(1)
        world.toggleFullscreen(width: nil)
        world.sendWindow(to: "3")
        #expect(world.workspaces["3"]?.fullscreen == nil)  // It's alone there
    }

    /// The first start after a login finds all windows on one workspace
    @Test func everyTileHasASize() {
        var world = World(monitors: [main], gap: 13)
        for window: WindowID in 1...30 { world.add(window, to: "1", tiled: true, getsFocus: true) }
        for frame in world.frames(of: "1").values {
            #expect(frame.width >= 1 && frame.height >= 1 && main.frame.contains(frame))
        }
    }

    // MARK: - Workspaces and monitors

    @Test func backAndForth() {
        var world = world()
        world.show("5")
        world.show("5")
        #expect(world.previous == "1")
        #expect(world.workspaces.keys.sorted() == ["1", "5"])
        world.show("1")
        #expect(world.workspaces.keys.sorted() == ["1"])  // The empty one is forgotten
        #expect(world.previous == "5")
    }

    @Test func aSentWindowSplitsTheOneThatHadTheKeyboardLastThere() {
        var world = world()
        world.show("2")
        world.add(4, to: "2", tiled: true, getsFocus: true)
        world.show("1")
        world.focus(1)
        world.show("2")
        world.sendWindow(to: "1")
        #expect(tiles(world) == 1 / 4 | 2 / 3)
        #expect(world.focused == "2" && world.focusedWindow == nil)
        world.show("1")
        #expect(world.focusedWindow == 4)
    }

    @Test func workspacesStayOnTheirMonitor() {
        var world = world(main, right)
        #expect(world.monitor(of: "1") == world.monitors[0])
        world.focus(3)
        world.moveWorkspaceToNextMonitor()
        #expect(world.monitors.map(\.workspace) == ["2", "1"])  // The two trade places
        #expect(world.frames(of: "1")[1]?.minX == 1600)
        world.show("7")  // Unknown so far: on the main monitor
        #expect(world.monitors[0].workspace == "7")
        world.show("1")
        #expect(world.monitors.map(\.workspace) == ["7", "1"])
    }

    @Test func aMonitorThatGoesLeavesItsWorkspacesToTheOther() {
        var world = world(main, right)
        world.show("2")
        world.add(4, to: "2", tiled: true, getsFocus: true)
        world.update(monitors: [main])
        #expect(world.monitors.count == 1)
        #expect(world.isShown(world.focused))
        world.show("2")
        #expect(world.frames(of: "2")[4] == main.visible)
    }

    /// A display that goes to sleep is gone for a moment
    @Test func aMonitorThatComesBackShowsWhatItHasShown() {
        var world = world(main, right)
        for name in ["2", "7", "8"] {
            world.show(name)
            world.add(WindowID(name)! * 10, to: name, tiled: true, getsFocus: true)
            if name != "2" { world.moveWorkspaceToNextMonitor() }
        }
        let before = world.monitors.map(\.workspace)
        world.update(monitors: [main])
        world.update(monitors: [main, right])
        #expect(world.monitors.map(\.workspace) == before)
    }

    @Test func aDroppedTileTakesTheHalfThatItIsDroppedOn() {
        var world = world(main, right)
        let other = world.monitors[1].workspace
        world.add(4, to: other, tiled: true, getsFocus: true)
        world.drag(3, to: CGPoint(x: 2500, y: 100))
        #expect(tiles(world, other) == 3 / 4)
        #expect(tiles(world) == 1 | 2)
        #expect(world.focused == other && world.focusedWindow == 3)
    }

    @Test func hiddenWindowsWaitWhereNoOtherMonitorIs() {
        let world = world(main, right)
        #expect(!world.hidesOnTheRight(world.monitors[0]))
        #expect(world.hidesOnTheRight(world.monitors[1]))
        let corner = world.corner(of: world.monitors[0], for: CGSize(width: 500, height: 300), touchesScreen: true)
        #expect(corner == CGPoint(x: -499, y: 999))
        #expect(world.isOffScreen(CGRect(origin: corner, size: CGSize(width: 500, height: 300))))
        #expect(!world.isOffScreen(CGRect(x: 1590, y: 100, width: 500, height: 300)))
    }

    // MARK: - Backup

    @Test func windowsComeBackToTheirPlacesOneByOne() {
        var before = world()
        before.move(.left)
        before.show("2")
        before.add(4, to: "2", tiled: true, getsFocus: true)
        before.add(5, to: "2", tiled: false)

        var later = World(monitors: [main])
        later.showWorkspaces(of: before)
        #expect(later.focused == "2" && later.previous == "1" && later.focusedWindow == nil)
        for window: WindowID in [2, 5, 1, 4] { later.bringBack(window, from: before) }
        #expect(tiles(later) == 1 | 2)
        later.bringBack(3, from: before)
        #expect(later == before)
        // With another window there, it's like a new one
        later.remove(1)
        later.focus(3)
        later.add(9, to: "1", tiled: true)
        #expect(tiles(later) == 2 | 3 / 9 || tiles(later) == 3 / 9 | 2)
        later.bringBack(1, from: before)
        #expect(tiles(later)?.filter { $0 != 1 } == 2 | 3 / 9 || tiles(later)?.filter { $0 != 1 } == 3 / 9 | 2)
    }

    @Test func aDraggedTileTradesPlaces() {
        var world = world()
        world.drag(3, to: CGPoint(x: 10, y: 500))
        #expect(tiles(world) == 3 | 2 / 1)
        world.drag(3, to: CGPoint(x: 10, y: 600))  // It's under the mouse now
        #expect(tiles(world) == 3 | 2 / 1)
    }
}

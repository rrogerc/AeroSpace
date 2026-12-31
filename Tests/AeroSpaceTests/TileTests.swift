import CoreGraphics
import Testing

@testable import AeroSpace

/// Twice as wide as high, so the first split is side by side, and the next ones take turns
let area = CGRect(x: 0, y: 0, width: 1600, height: 800)

/// `|` puts two tiles side by side, and `/` one above the other
nonisolated func | (first: Tile, second: Tile) -> Tile { .split(Split(axis: .horizontal, first: first, second: second)) }
nonisolated func / (first: Tile, second: Tile) -> Tile { .split(Split(axis: .vertical, first: first, second: second)) }
nonisolated extension Tile: ExpressibleByIntegerLiteral {
    public init(integerLiteral window: WindowID) { self = .window(window) }
}

@Suite struct TileTests {
    @Test func newWindowsMakeASpiral() throws {
        let tiles = try #require(Tile(spiral: [1, 2, 3, 4, 5], in: area))
        #expect(tiles == 1 | 2 / (3 | 4 / 5))
        #expect(tiles.windows == [1, 2, 3, 4, 5])
        #expect(
            tiles.frames(in: area) == [
                1: CGRect(x: 0, y: 0, width: 800, height: 800),
                2: CGRect(x: 800, y: 0, width: 800, height: 400),
                3: CGRect(x: 800, y: 400, width: 400, height: 400),
                4: CGRect(x: 1200, y: 400, width: 400, height: 200),
                5: CGRect(x: 1200, y: 600, width: 400, height: 200),
            ])
    }

    @Test func aClosedWindowLeavesItsPlaceToTheOtherHalf() {
        let tiles: Tile = 1 | 2 / 3
        #expect(tiles.filter { $0 != 3 } == 1 | 2)
        #expect(tiles.filter { $0 != 1 } == 2 / 3)  // The split keeps its direction
        #expect(tiles.filter { $0 > 5 } == nil)
    }

    @Test func splitsKeepTheirSharesWhenTheyGrow() {
        let tiles: Tile = 1 | .split(Split(axis: .horizontal, share: 0.3, first: 2, second: 3))
        #expect(tiles.filter { $0 != 1 }?.frames(in: area)[2]?.width == 480)
    }

    @Test func movePutsTheWindowNextToTheOnePastItsEdge() {
        var tiles: Tile = 1 | 2 / 3
        tiles.move(3, .left, in: area)
        #expect(tiles == 1 / 3 | 2)
        tiles.move(3, .right, in: area)
        #expect(tiles == 1 | 2 / 3)
    }

    @Test func moveTowardsTheOtherHalfTradesPlacesAndEvensTheSplit() {
        var tiles: Tile = .split(Split(axis: .horizontal, share: 0.9, first: 1, second: 2))
        tiles.move(1, .right, in: area)
        #expect(tiles == 2 | 1)
    }

    @Test func moveAtTheEdgeTakesThatHalfOfTheWorkspace() {
        var tiles: Tile = 1 | 2 / 3
        tiles.move(3, .down, in: area)
        #expect(tiles == (1 | 2) / 3)
        tiles.move(1, .up, in: area)
        #expect(tiles == 1 / (2 / 3))
        var alone: Tile = 1
        alone.move(1, .left, in: area)
        #expect(alone == 1)
    }

    @Test func neighborsAreNotDiagonal() {
        let grid: Tile = 1 / 4 | 2 / 3
        #expect(grid.neighbors(of: 3, .left, in: area) == [4])
        #expect(grid.neighbors(of: 3, .up, in: area) == [2])
        #expect(grid.neighbors(of: 3, .right, in: area).isEmpty)
        #expect((1 | 2 / 3 as Tile).neighbors(of: 1, .right, in: area) == [2, 3])
    }

    /// A tile that has thirds in it: the frames don't add up exactly
    @Test func neighborsOfUnevenTiles() {
        var tiles = 1 | 2 / 3 as Tile
        tiles.moveEdge(.right, of: 1, by: 1600 / 7, in: area)
        #expect(tiles.neighbors(of: 2, .left, in: area) == [1])
        #expect(tiles.neighbors(of: 1, .right, in: area) == [2, 3])
    }

    @Test func aPointIsInExactlyOneTile() {
        let tiles: Tile = 1 | 2 / 3
        #expect(tiles.window(at: CGPoint(x: 799, y: 799), in: area) == 1)
        #expect(tiles.window(at: CGPoint(x: 800, y: 399), in: area) == 2)
        #expect(tiles.window(at: CGPoint(x: 800, y: 400), in: area) == 3)
        #expect(tiles.window(at: CGPoint(x: 5000, y: -10), in: area) == 2)
    }

    @Test func anEdgeMovesOnlyTheDividerThatItTouches() {
        // The left edge of 2 is the divider in the middle. 3 keeps its width, 1 gets narrower
        var tiles: Tile = 1 | (2 | 3)
        tiles.moveEdge(.left, of: 2, by: 100, in: area)
        #expect(widths(tiles) == [1: 700, 2: 500, 3: 400])
        // The right edge of 2 is the divider to 3
        tiles.moveEdge(.right, of: 2, by: -50, in: area)
        #expect(widths(tiles) == [1: 700, 2: 450, 3: 450])
        // On the other side of a divider, the windows share the change
        tiles.moveEdge(.right, of: 1, by: 180, in: area)
        #expect(widths(tiles) == [1: 880, 2: 360, 3: 360])
        // The right edge of 3 is the edge of the workspace
        let found = tiles.moveEdge(.right, of: 3, by: 100, in: area)
        #expect(!found)
        #expect(widths(tiles) == [1: 880, 2: 360, 3: 360])
    }

    @Test func noTileGetsSmallerThanATenth() {
        var tiles: Tile = 1 | 2
        tiles.moveEdge(.right, of: 1, by: 5000, in: area)
        #expect(widths(tiles) == [1: 1440, 2: 160])
    }

    private func widths(_ tiles: Tile) -> [WindowID: CGFloat] {
        tiles.frames(in: area).mapValues { ($0.width * 1000).rounded() / 1000 }
    }
}

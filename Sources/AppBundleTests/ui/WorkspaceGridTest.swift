@testable import AppBundle
import Common
import XCTest

@MainActor
final class WorkspaceGridTest: XCTestCase {
    private let tenWorkspaces = ["1", "2", "3", "4", "5", "′1", "′2", "′3", "′4", "′5"]

    func testWorkspacesOfTwoRowsOfKeysAreWhereTheirKeysAre() {
        // The bindings come out of a dictionary, in any order
        let rows = workspaceGridRows([], namedInConfig: tenWorkspaces.reversed())
        assertEquals(rows.map { $0.map(\.name) }, [["1", "2", "3", "4", "5"], ["′1", "′2", "′3", "′4", "′5"]])
    }

    func testForgottenEmptyWorkspaceKeepsItsPlace() {
        let focused = workspace("2", isFocused: true, isVisible: true)
        let fullscreen = workspace("′1", isEffectivelyEmpty: false, hasFullscreenWindows: true)
        let rows = workspaceGridRows([focused, fullscreen], namedInConfig: tenWorkspaces)
        assertEquals(rows.map { $0.map(\.name) }, [["1", "2", "3", "4", "5"], ["′1", "′2", "′3", "′4", "′5"]])
        assertEquals(rows[0][1], focused)
        assertEquals(rows[1][0], fullscreen)
        assertEquals(rows[0][0], workspace("1"))
        assertEquals(rows.joined().filter { !$0.isEffectivelyEmpty || $0.isFocused }.map(\.name), ["2", "′1"])
    }

    func testWorkspaceThatConfigDoesNotNameIsThereToo() {
        let rows = workspaceGridRows([workspace("6", isEffectivelyEmpty: false)], namedInConfig: tenWorkspaces)
        assertEquals(rows.map { $0.map(\.name) }, [["1", "2", "3", "4", "5", "6"], ["′1", "′2", "′3", "′4", "′5"]])
    }

    func testFewWorkspaces() {
        assertEquals(workspaceGridRows([], namedInConfig: []), [])
        assertEquals(workspaceGridRows([workspace("1")], namedInConfig: ["1"]).map { $0.map(\.name) }, [["1"]])
        assertEquals(workspaceGridRows([], namedInConfig: ["b", "a", "c"]).map { $0.map(\.name) }, [["a", "b"], ["c"]])
    }

    private func workspace(
        _ name: String,
        isFocused: Bool = false,
        isEffectivelyEmpty: Bool = true,
        isVisible: Bool = false,
        hasFullscreenWindows: Bool = false,
    ) -> WorkspaceViewModel {
        WorkspaceViewModel(
            name: name,
            suffix: "",
            isFocused: isFocused,
            isEffectivelyEmpty: isEffectivelyEmpty,
            isVisible: isVisible,
            hasFullscreenWindows: hasFullscreenWindows,
        )
    }
}

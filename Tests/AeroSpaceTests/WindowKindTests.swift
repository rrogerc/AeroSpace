import Foundation
import Testing

@testable import AeroSpace

/// windows.json has what real windows said about themselves. To add one, read the attributes of the window with
/// Accessibility Inspector, and say what it should be
@Suite struct WindowKindTests {
    nonisolated struct Recorded: Decodable, Sendable, CustomTestStringConvertible {
        let name: String, kind: WindowKind, traits: WindowTraits
        var testDescription: String { name }
    }

    nonisolated static let windows = try! JSONDecoder().decode(
        [Recorded].self, from: Data(contentsOf: Bundle.module.url(forResource: "windows", withExtension: "json")!))

    @Test(arguments: windows) func realWindow(_ window: Recorded) { #expect(window.traits.kind == window.kind) }
}

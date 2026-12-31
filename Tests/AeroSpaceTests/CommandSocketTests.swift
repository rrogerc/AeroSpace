import Foundation
import Testing

@testable import AeroSpace

@Suite struct CommandSocketTests {
    @Test(arguments: ["workspace 3", "", String(repeating: "′1", count: 20_000)])
    func aTextArrivesInOnePiece(_ text: String) async {
        var ends: [Int32] = [0, 0]
        socketpair(AF_UNIX, SOCK_STREAM, 0, &ends)
        defer { for end in ends { close(end) } }
        // The connection stays open meanwhile, and holds less than the longest text
        let sender = FileHandle(fileDescriptor: ends[0])
        DispatchQueue.global().async { CommandSocket.send(text, to: sender) }
        #expect(CommandSocket.receive(from: ends[1]) == text)
    }
}

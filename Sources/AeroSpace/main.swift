import AppKit

// The app and its command line are the same program: `aerospace workspace 3` tells the running app what to do.
// Only macOS itself starts the app, not somebody who forgot the command
let command = CommandLine.arguments.dropFirst().joined(separator: " ")

if command.isEmpty && getppid() == 1 {
    NSApplication.shared.setActivationPolicy(.accessory)
    withExtendedLifetime(AppDelegate()) { delegate in  // The application doesn't keep it
        NSApplication.shared.delegate = delegate
        NSApplication.shared.run()
    }
} else if command.isEmpty {
    print("usage: aerospace <command>, like in ~/.aerospace.toml. Or: aerospace state, aerospace version")
    exit(1)
} else {
    let (answer, isFine) = CommandSocket.send(command)
    if !answer.isEmpty { print(answer) }
    exit(isFine ? 0 : 1)
}

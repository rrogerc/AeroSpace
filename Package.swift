// swift-tools-version: 6.2
import PackageDescription

let settings: [SwiftSetting] = [
    // Everything is on the main thread, except what says `nonisolated`: the threads that wait for apps and for keys
    .defaultIsolation(MainActor.self),
    .enableUpcomingFeature("NonisolatedNonsendingByDefault"),
]

let package = Package(
    name: "AeroSpace",
    platforms: [.macOS(.v26)],
    dependencies: [
        .package(url: "https://github.com/dduan/TOMLDecoder", exact: "0.4.4")
    ],
    targets: [
        .executableTarget(name: "AeroSpace", dependencies: ["TOMLDecoder"], swiftSettings: settings),
        .testTarget(
            name: "AeroSpaceTests", dependencies: ["AeroSpace"], resources: [.copy("windows.json")], swiftSettings: settings),
    ]
)

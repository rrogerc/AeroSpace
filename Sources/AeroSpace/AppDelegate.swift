import AppKit

/// The commit that the app was built from: see script/build.sh
let commit = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "debug"

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let manager = WindowManager.shared
    private lazy var menuBar = MenuBar(manager)
    private let edgeLine = EdgeLine()
    private var observations: [Any] = []

    func applicationDidFinishLaunching(_: Notification) {
        manager.reloadConfig()
        menuBar.update()
        Task {
            await waitForPermission()
            manager.onChange = { [self] in
                menuBar.update()
                edgeLine.update(manager.world)
                SavedWorld.save(manager.world)
            }
            observe()
            await manager.start(from: SavedWorld.load())
            CommandSocket.listen(manager)
            Keyboard.shared.listen { [manager] hotkey in
                WindowManager.signposter.emitEvent("hotkey")
                manager.run(manager.config.modes[manager.mode]?[hotkey] ?? [])
            }
        }
    }

    func applicationWillTerminate(_: Notification) {
        manager.quit()
        SavedWorld.finish()
    }

    private func waitForPermission() async {
        if AXIsProcessTrusted() { return }
        // macOS keeps the old entry when the signature of the app has changed, and the old entry is worth nothing
        let reset = try? Process.run(
            URL(filePath: "/usr/bin/tccutil"), arguments: ["reset", "Accessibility", "bobko.aerospace"])
        reset?.waitUntilExit()
        AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        while !AXIsProcessTrusted() { try? await Task.sleep(for: .seconds(1)) }
    }

    /// What macOS tells about apps. Accessibility tells about their windows: see `AppElement`
    private func observe() {
        let workspace = NSWorkspace.shared
        for name in [
            NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didActivateApplicationNotification,
            NSWorkspace.didHideApplicationNotification, NSWorkspace.didUnhideApplicationNotification,
            NSWorkspace.didTerminateApplicationNotification, NSWorkspace.activeSpaceDidChangeNotification,
        ] {
            observations.append(
                workspace.notificationCenter.addObserver(forName: name, object: nil, queue: .main) { event in
                    let app = event.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                    if app?.isLockScreen == true { return }
                    let pid = app?.processIdentifier
                    MainActor.assumeIsolated { WindowManager.shared.refresh(pid.map { .apps([$0]) } ?? .all) }
                })
        }
        // An app that the user hides leaves the front, and is hidden within three milliseconds. One that hides itself,
        // because the user has switched to another one, takes eleven or more
        observations.append(
            workspace.notificationCenter.addObserver(
                forName: NSWorkspace.didDeactivateApplicationNotification, object: nil, queue: .main
            ) { event in
                guard let app = event.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(5), tolerance: .zero)
                    WindowManager.shared.switchedFrom = app.isHidden ? nil : app.processIdentifier
                }
            })
        // Some apps quit without a notification (Clock), but all of them leave this list
        observations.append(
            workspace.observe(\.runningApplications, options: [.old, .new]) { _, change in
                let gone = Set(change.oldValue ?? []).subtracting(change.newValue ?? []).map(\.processIdentifier)
                if !gone.isEmpty { DispatchQueue.main.async { WindowManager.shared.refresh(.apps(Set(gone))) } }
            })
        observations.append(
            NotificationCenter.default.addObserver(
                forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
            ) { _ in MainActor.assumeIsolated { WindowManager.shared.refresh(.all) } })
        observations.append(
            NSEvent.addGlobalMonitorForEvents(matching: .leftMouseUp) { [manager] _ in manager.mouseUp() } as Any)
    }
}

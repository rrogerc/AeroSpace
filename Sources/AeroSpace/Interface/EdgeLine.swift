import AppKit

/// macOS doesn't let a window leave the screen altogether, so one point of every hidden window stays at the edge. A
/// black line covers that edge, and looks like a part of the bezel
final class EdgeLine {
    private var lines: [NSWindow] = []
    private var edges: [CGRect] = []

    func update(_ world: World) {
        let new = world.monitors.map { monitor in
            // The strip is a point wide, with an outline of a pixel
            let width: CGFloat = 2
            let frame = monitor.frame
            return CGRect(
                x: world.hidesOnTheRight(monitor) ? frame.maxX - width : frame.minX, y: frame.minY, width: width,
                height: frame.height)
        }
        if new == edges { return }
        edges = new
        for line in lines { line.orderOut(nil) }
        lines = new.map(makeLine)
    }

    private func makeLine(_ edge: CGRect) -> NSWindow {
        let height = NSScreen.screens.first?.frame.maxY ?? 0
        let frame = NSRect(x: edge.minX, y: height - edge.maxY, width: edge.width, height: edge.height)
        let line = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        line.isReleasedWhenClosed = false
        line.backgroundColor = .black
        line.hasShadow = false
        line.ignoresMouseEvents = true
        line.level = .floating  // Above the hidden windows, and below the menu bar
        line.collectionBehavior = [.canJoinAllSpaces, .fullScreenNone, .stationary, .ignoresCycle]
        line.orderFrontRegardless()
        return line
    }
}

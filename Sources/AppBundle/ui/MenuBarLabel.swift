import Common
import Foundation
import SwiftUI

@MainActor
struct MenuBarLabel: View {
    @Environment(\.colorScheme) var menuColorScheme: ColorScheme
    @EnvironmentObject var viewModel: TrayMenuModel
    let color: Color?
    let style: MenuBarStyle?

    let hStackSpacing = CGFloat(6)
    let itemSize = CGFloat(40)
    let itemBorderSize = CGFloat(3)
    let itemCornerRadius = CGFloat(6)
    let gridSpacing = CGFloat(4)
    let gridCellSize = CGSize(width: 24, height: 18)
    let gridCellCornerRadius = CGFloat(5)
    let gridFullscreenDotSize = CGFloat(6)
    let gridEmptyDotSize = CGFloat(5)
    let gridFocusedEmptyDotSize = CGFloat(12)

    private var finalColor: Color {
        return color ?? (menuColorScheme == .dark ? Color.white : Color.black)
    }

    init(style: MenuBarStyle? = nil, color: Color? = nil) {
        self.style = style
        self.color = color
    }

    var body: some View {
        if #available(macOS 14, *) { // https://github.com/nikitabobko/AeroSpace/issues/1122
            let renderer = ImageRenderer(content: menuBarContent)
            switch renderer.cgImage {
                // Using scale: 1 results in a blurry image for unknown reasons
                case let cgImage?: Image(cgImage, scale: 2, label: Text(viewModel.trayText))

                // In case image can't be rendered fallback to plain text
                case nil: Text(viewModel.trayText)
            }
        } else { // macOS 13 and lower
            Text(viewModel.trayText)
        }
    }

    var menuBarContent: some View {
        return HStack(spacing: hStackSpacing) {
            if viewModel.lastReloadConfigContainedWarnings {
                Image(systemName: "exclamationmark.triangle.fill")
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .symbolRenderingMode(.monochrome)
                    .foregroundStyle(finalColor)
                    .frame(width: itemSize, height: itemSize)
            }
            let style = style ?? viewModel.menuBarSettings.style
            switch style {
                case .i3:
                    squares
                    let workspaces = viewModel.workspaces.filter { !$0.isEffectivelyEmpty && !$0.isVisible }
                    if !workspaces.isEmpty {
                        otherWorkspaces(with: workspaces)
                    }
                case .i3Ordered:
                    mode
                    let orderedWorkspaces = viewModel.workspaces.filter { !$0.isEffectivelyEmpty || $0.isVisible }
                    ForEach(orderedWorkspaces, id: \.name) { item in
                        let trayItem = TrayItem(
                            type: .workspace,
                            name: item.name,
                            isActive: item.isFocused,
                            hasFullscreenWindows: item.hasFullscreenWindows,
                        )
                        itemView(for: trayItem)
                            .opacity(item.isVisible ? 1 : 0.5)
                    }
                case .grid:
                    mode
                    grid
            }
        }
    }

    @ViewBuilder
    private var mode: some View {
        let modeItem = viewModel.trayItems.first { $0.type == .mode }
        if let modeItem {
            itemView(for: modeItem)
            modeSeparator(with: .monospaced)
        }
    }

    /// Two rows are as high as one item of the other styles (`itemSize`), so a cell has no room for a name: a
    /// workspace is told by its place
    private var grid: some View {
        VStack(alignment: .leading, spacing: gridSpacing) {
            ForEach(viewModel.workspaceGrid, id: \.self) { row in
                HStack(spacing: gridSpacing) {
                    ForEach(row, id: \.name) { gridCell(for: $0) }
                }
            }
        }
    }

    /// A box is a workspace with windows, and a dot is an empty one. White and filled is the focused one:
    /// - Solid box: the focused workspace, with windows
    /// - Big dot: the focused workspace, empty
    /// - Outline: another workspace with windows
    /// - Small dot: another empty workspace
    /// - Dot in the middle of a box: one of the windows is fullscreen
    ///
    /// The workspace of another monitor looks like the focused one, dimmed
    @ViewBuilder
    private func gridCell(for workspace: WorkspaceViewModel) -> some View {
        let shape = RoundedRectangle(cornerRadius: gridCellCornerRadius, style: .continuous)
        let fullscreenDot = Circle().frame(width: gridFullscreenDotSize, height: gridFullscreenDotSize)
        ZStack {
            if workspace.isFocused || workspace.isVisible {
                ZStack {
                    if workspace.isEffectivelyEmpty {
                        Circle().frame(width: gridFocusedEmptyDotSize, height: gridFocusedEmptyDotSize)
                    } else {
                        shape
                        if workspace.hasFullscreenWindows {
                            fullscreenDot.blendMode(.destinationOut)
                        }
                    }
                }
                .compositingGroup()
                .opacity(workspace.isFocused ? 1 : 0.5)
            } else if !workspace.isEffectivelyEmpty {
                ZStack {
                    shape.strokeBorder(lineWidth: itemBorderSize)
                    if workspace.hasFullscreenWindows {
                        fullscreenDot
                    }
                }
                .opacity(0.7)
            } else {
                Circle()
                    .frame(width: gridEmptyDotSize, height: gridEmptyDotSize)
                    .opacity(0.4)
            }
        }
        .foregroundStyle(finalColor)
        .frame(width: gridCellSize.width, height: gridCellSize.height)
    }

    private var squares: some View {
        ForEach(viewModel.trayItems, id: \.id) { item in
            itemView(for: item)
            if item.type == .mode {
                modeSeparator(with: .monospaced)
            }
        }
    }

    private func otherWorkspaces(with otherWorkspaces: [WorkspaceViewModel]) -> some View {
        Group {
            Text("|")
                .font(.system(.largeTitle))
                .foregroundStyle(finalColor)
                .bold()
                .padding(.bottom, 6)
            ForEach(otherWorkspaces, id: \.name) { item in
                itemView(for: TrayItem(type: .workspace, name: item.name, isActive: false, hasFullscreenWindows: item.hasFullscreenWindows))
            }
        }
        .opacity(0.6)
    }

    private func modeSeparator(with design: Font.Design) -> some View {
        Text(":")
            .font(.system(.largeTitle, design: design))
            .foregroundStyle(finalColor)
            .bold()
    }

    @ViewBuilder
    fileprivate func itemView(for item: TrayItem) -> some View {
        let view = itemSubView(for: item)
        if item.hasFullscreenWindows {
            let strokeStyle = StrokeStyle(lineWidth: 2, lineCap: .square, lineJoin: .miter, miterLimit: 10, dash: [10, 5], dashPhase: 3)
            view
                .padding(4)
                .overlay {
                    RoundedRectangle(cornerRadius: itemCornerRadius, style: .continuous)
                        .strokeBorder(finalColor, style: strokeStyle)
                }
        } else {
            view
        }
    }

    @ViewBuilder
    fileprivate func itemSubView(for item: TrayItem) -> some View {
        // If workspace name contains emojis we use the plain emoji in text to avoid visibility issues scaling the emoji to fit the squares
        if item.name.containsEmoji() {
            Text(item.name)
                .font(.system(.largeTitle))
                .foregroundStyle(finalColor)
                .frame(height: itemSize)
        } else {
            if let imageName = item.systemImageName {
                Image(systemName: imageName)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .symbolRenderingMode(.monochrome)
                    .foregroundStyle(finalColor)
                    .frame(width: itemSize, height: itemSize)
            } else {
                let text = Text(item.name)
                    .font(.system(.largeTitle))
                    .bold()
                    .padding(.horizontal, itemBorderSize * 2)
                    .frame(height: itemSize)
                if item.isActive {
                    ZStack {
                        text.background {
                            RoundedRectangle(cornerRadius: itemCornerRadius, style: .circular)
                        }
                        text.blendMode(.destinationOut)
                    }
                    .compositingGroup()
                    .foregroundStyle(finalColor)
                    .frame(height: itemSize)
                } else {
                    text.background {
                        RoundedRectangle(cornerRadius: itemCornerRadius, style: .continuous)
                            .strokeBorder(lineWidth: itemBorderSize)
                    }
                    .foregroundStyle(finalColor)
                    .frame(height: itemSize)
                }
            }
        }
    }
}

extension String {
    fileprivate func containsEmoji() -> Bool {
        unicodeScalars.contains { $0.properties.isEmoji && $0.properties.isEmojiPresentation }
    }
}

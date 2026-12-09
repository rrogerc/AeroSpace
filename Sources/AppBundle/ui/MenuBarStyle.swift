import SwiftUI

struct MenuBarSettings {
    /// Upstream's name of the key, so a style that was picked before is still picked
    private static let styleKey = "displayStyle"

    var style: MenuBarStyle {
        get {
            switch UserDefaults.standard.string(forKey: Self.styleKey) {
                // A saved style can be one that doesn't exist any more
                case let value?: MenuBarStyle(rawValue: value) ?? .i3Ordered
                case nil: .i3Ordered
            }
        }
        set {
            UserDefaults.standard.setValue(newValue.rawValue, forKey: Self.styleKey)
            UserDefaults.standard.synchronize()
        }
    }
}

enum MenuBarStyle: String, CaseIterable, Identifiable, Equatable, Hashable {
    case i3
    case i3Ordered
    case grid
    var id: String { rawValue }
    var title: String {
        switch self {
            case .i3: "i3 style grouped"
            case .i3Ordered: "i3 style ordered"
            case .grid: "All workspaces in two rows"
        }
    }
}

@MainActor
func getMenuBarStyleMenu(viewModel: TrayMenuModel) -> some View {
    let color = AppearanceTheme.current == .dark ? Color.white : Color.black
    return Menu {
        ForEach(MenuBarStyle.allCases, id: \.id) { style in
            MenuBarStyleButton(style: style, color: color).environmentObject(viewModel)
        }
    } label: {
        Text("Menu bar style")
    }
}

@MainActor
struct MenuBarStyleButton: View {
    @EnvironmentObject var viewModel: TrayMenuModel
    let style: MenuBarStyle
    let color: Color

    var body: some View {
        Button {
            viewModel.menuBarSettings.style = style
        } label: {
            Toggle(isOn: .constant(viewModel.menuBarSettings.style == style)) {
                MenuBarLabel(style: style, color: color)
                    .environmentObject(viewModel)
                Text(" -  " + style.title)
            }
        }
    }
}

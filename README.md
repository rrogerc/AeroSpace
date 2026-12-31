# AeroSpace

A tiling window manager for macOS that does what one person uses, and nothing else. It started as a fork of
[AeroSpace](https://github.com/nikitabobko/AeroSpace) by Nikita Bobko, and was rebuilt around a single layout.

- **Every window gets a tile.** A new window splits the focused one in two: side by side if it's wide, one above the
  other if it's high. That's the dwindle layout of [Hyprland](https://hypr.land). Dialogs float.
- **Workspaces** are switched with a key, without animations. The menu bar shows all of them, in two rows like their
  keys: a box has windows, a dot is empty, and the solid one is focused.
- **The arrangement stays**, also when AeroSpace restarts.

## Config

`~/.aerospace.toml`, which is a link to `~/dotfiles/aerospace/aerospace.toml`. A mistake in it shows up in the menu,
and the old config stays until it's fixed.

```toml
gap = 13                              # Around every window, in points
float = ['personal.slowroads.web']    # Apps whose windows always float, by bundle ID
tile = ['local.napkin.whiteboard']    # Apps whose windows always get a tile

[mode.main.binding]
    alt-h = 'focus left'
    alt-shift-semicolon = 'mode service'

[mode.service.binding]
    r = ['reset-layout', 'mode main'] # Several commands run one after the other
```

A hotkey is any of `cmd`, `alt`, `ctrl` and `shift` with a letter, a digit, `f1` to `f20`, or one of `minus`, `equal`,
`comma`, `period`, `slash`, `backslash`, `quote`, `semicolon`, `backtick`, `leftSquareBracket`, `rightSquareBracket`,
`space`, `tab`, `enter`, `esc`, `backspace`, `forwardDelete`, `left`, `down`, `up`, `right`, `home`, `end`, `pageUp`,
`pageDown`.

| Command | |
| --- | --- |
| `focus left` | Or `down`, `up`, `right`. To the neighbor that was focused last |
| `move left` | Next to the window on that side. At the edge, it takes that half of the workspace |
| `resize +50` | By so many points. The other half of its split gives them |
| `toggle-split` | Side by side, or one above the other |
| `toggle-floating` | |
| `reset-layout` | As if the windows had been opened one after the other |
| `fullscreen`, `fullscreen --width 0.66` | Ends when another tile gets the focus |
| `close-all-windows-but-current` | Of the workspace |
| `workspace 3` | Any name works. The menu bar sorts them |
| `workspace-back-and-forth` | |
| `move-node-to-workspace 3` | The focus stays |
| `move-workspace-to-next-monitor` | |
| `mode service` | Other hotkeys, until the next `mode` |
| `reload-config` | |
| `exec-and-forget open -a Napkin` | For bash |

The mouse works too: a tile that is dragged trades places with the one under the mouse, and its edges can be dragged.

## Command line

`aerospace` takes the same commands: `aerospace workspace 3`. `aerospace state` prints everything that AeroSpace knows
as JSON, and `aerospace version` the commit that is running.

## Build and install

```sh
script/rebuild-and-install.sh  # Or `aerospace-rebuild`, from anywhere
script/test.sh
```

It takes Xcode, and a self-signed certificate for code signing with the name `aerospace-codesign-certificate` (Keychain
Access, Certificate Assistant). macOS ties the permission for Accessibility to that certificate, so it survives a
rebuild.

## License

MIT, see [LICENSE.txt](LICENSE.txt).

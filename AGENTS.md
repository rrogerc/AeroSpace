# AeroSpace

A tiling window manager for macOS with exactly one user, who runs it all day on macOS 27 with one or two monitors. The
README says what it does. This file says how it's built, and what macOS and apps do that isn't written down anywhere.

- **It only has what its user uses.** No options for others, no compatibility. What isn't used anymore goes, git keeps
  it. A new feature should come with a hotkey, not with a setting.
- **It started as a fork** of [nikitabobko/AeroSpace](https://github.com/nikitabobko/AeroSpace) (remote `upstream`), and
  shares hardly any code with it anymore. Upstream can't be merged. Its fixes are worth reading, and have to be written
  again.
- The last version before the rebuild is the tag `before-rebuild`. Its `AGENTS.md` and
  `docs/dev/native-window-hiding.md` have the measurements behind most of what is below.

## How it works

```
Keyboard, menu, socket ──▶ WindowManager.perform ──┐                    ┌──▶ App.setFrame, App.focus
                                                   ├──▶ World ──▶ layout ┤
Notifications of apps ───▶ WindowManager.refresh ──┘                    └──▶ hidden windows into the corner
```

| Folder | |
| --- | --- |
| `Model/` | Plain values without macOS. `Tile` is the layout of a workspace, a binary tree. `World` has the workspaces and monitors, and every command is a function of it |
| `Manager/` | `WindowManager` makes the windows follow the world, and tells the world what apps did. The only place that changes `world` |
| `macOS/` | What talks to apps (`App`, `AppThread`, `AppElement`) and to WindowServer. `Desktop` and `App` are protocols, so the tests have a Mac of their own (`FakeMac`) |
| `Interface/` | Hotkeys, menu bar, edge line, command line |
| `Config/` | The file and its commands |

**Commands and refreshes never change the world at the same time.** A command runs on the main thread within
milliseconds, and doesn't ask an app anything if WindowServer has the answer (`isFocusUnchanged`). A refresh asks apps,
every app on its own. A command interrupts it, and it starts over afterwards. So whatever comes after an `await` in a
refresh must be behind a check for cancellation, which `AppThread.ask` has.

**A window has a tile, or it floats.** There's no list of floating windows: a window of a workspace without a tile
floats, or macOS has it somewhere else (`Window.state`). `Workspace.windows` is sorted by who had the keyboard last, and
the first one is the focus.

## What macOS and apps do

Hiding:
- A window can't leave the screen: macOS moves it back by 40 points, unless one point stays. It also keeps the title bar
  in reach. So every hidden window leaves a strip in the corner, 1 point wide and 32 to 64 high. `EdgeLine` covers it.
  Zoom is the exception (`World.corner`).
- macOS 27.3 rejects the private calls that hid windows completely. With SIP on, nothing else hides the window of
  another app. yabai has the same problem: https://github.com/asmvik/yabai/issues/2853
- Apps move their windows at their own pace. If the old workspace is hidden first, the wallpaper flashes. So the old one
  waits until WindowServer shows the new one, for 250 ms at most (`park`).

Frames:
- Position and size are two requests, and an app shows the result of the first one by itself. AppKit clamps a size at
  the edge of the screen, except for a window that is past it already. `FrameRequest.steps` picks the order that shows
  the least of what is behind the window.
- With `AXEnhancedUserInterface` on, frames are animated. Zen turns it on again and again (`Animations`).
- A game answers one request per frame, 17 to 67 ms each (`AnswerPace`), and none at all while it loads (`Retries`).
- Apps round half points in their own way, so frames are sent in whole points.
- WindowServer has a new frame a frame or two after the app has answered. While Zen comes to the front, it can be half a
  second behind.
- A move by AeroSpace sends the same notifications as a drag with the mouse (`App.wasJustMoved`).

Focus:
- When an app quits or is hidden, macOS activates another one, on any workspace (`isMacOSFallback`). And when a window
  is closed or minimized, its app gives the keyboard to another one of its windows, wherever that is. WindowServer
  still has a closed window for a quarter of a second, while it fades out, and only the app knows (`noticeDeparture`).
- Some apps hide or minimize themselves when the user switches to another one. They leave the front first, and are hidden
  11 to 26 ms later. With an app that the user hides, it's 3 ms at most (`switchedFrom`).
- The public API activates an app with whatever window it had last. `PrivateAPI.focus` names the window. If Apple
  removes it, the public way takes over.
- A slow app can come to the front after the next command. `follow` doesn't let that undo the command.
- Some apps quit without a notification (Clock). They still leave `NSWorkspace.runningApplications`.

Also:
- Accessibility gives up on an app after a second and a half. `NoAnswer` isn't an answer: the windows of the app aren't
  gone, and it hasn't lost the keyboard.
- An event tap holds up all typing on the Mac until it answers. So `Keyboard` has a thread of its own.
- While some app has Secure Input on, for a password, no hotkey arrives. The menu bar shows a lock.
- On a locked screen, accessibility sees no windows, as if all were closed (`WindowManager.backup`).
- What accessibility calls a window can be a tooltip. `WindowKind` tells them apart, and `windows.json` has what real
  windows say about themselves.

## Working on it

- `script/test.sh` before every commit. `script/rebuild-and-install.sh` builds, installs and restarts. Windows keep
  their place, but all of them show up for a moment: wait until the user pauses.
- `aerospace state` prints everything that the running app knows. For timing, `log show --signpost --predicate
  'subsystem == "bobko.aerospace"'` has every hotkey, command and refresh.
- Most of the tests are about `World` and `WindowManager` on the `FakeMac`. What depends on real apps can be tried on
  windows of an own app with `alphaValue = 0` and the activation policy `.accessory`: AeroSpace leaves those alone. Never
  start `AppDelegate` in a test: it takes the socket and the saved arrangement away from the running app.
- The app is signed with `aerospace-codesign-certificate`. With another signature or bundle ID, macOS forgets the
  permission for Accessibility.
- The config is in the dotfiles (`~/dotfiles/aerospace/aerospace.toml`). A change of the options or commands needs a
  change there, in the README, and in `ConfigTests`.
- Everything is on the main actor unless it says `nonisolated`. The code has few comments, and they say why.

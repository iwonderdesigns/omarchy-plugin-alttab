# Alt-Tab for Omarchy

A Windows/macOS-style Alt-Tab window switcher for the [Omarchy](https://omarchy.org) shell. Unlike Hyprland's built-in window cycling, it lists **every window on every workspace and monitor**, most recently used first.

![The switcher listing windows from several workspaces and monitors](docs/screenshots/switcher.png)

- Hold **Alt** and tap **Tab** to open the list. Each **Tab** steps forward, **Shift+Tab** steps back.
- Let go of **Alt** to jump to the highlighted window. Hyprland switches workspace and monitor for you. A quick tap goes back to the previous window.
- **Type** to filter by title, app or workspace. Once you've typed, the list stays open when you let go of Alt: press **Enter** or click a row to switch.

  ![Filtering the list by typing](docs/screenshots/filter.png)

- **Esc** clears the filter, or cancels when there's none.
- Each row shows the app icon, window title, app name, and where the window lives (`Workspace 3 · DP-1`, `Minimized`, …).
- Minimized windows are brought back onto the current workspace, as the Omarchy dock does.
- Follows your Omarchy theme (it uses the menu colors and font).

## Requirements

- A recent Omarchy with the Quickshell-based shell and the Lua Hyprland config (`~/.config/hypr/bindings.lua`). Tested on Hyprland 0.57.

## Install

1. Add and enable the plugin:

   ```bash
   omarchy plugin add https://github.com/iwonderdesigns/omarchy-plugin-alttab.git --enable
   ```

2. Add the key bindings. The plugin only provides the switcher. Nothing opens it until Hyprland's Alt+Tab is bound to it. Append the contents of [`bindings.lua`](bindings.lua) to `~/.config/hypr/bindings.lua`:

   ```bash
   cat ~/.config/omarchy/plugins/iwonderdesigns.alttab/bindings.lua >> ~/.config/hypr/bindings.lua
   hyprctl reload && hyprctl configerrors
   ```

   This replaces Omarchy's default **Alt+Tab** / **Shift+Alt+Tab** (cycle windows on the current workspace) with the switcher. It also adds a release binding on the Alt keys. That binding is transparent and non-consuming, so apps still receive Alt as usual.

## Update

```bash
omarchy plugin update iwonderdesigns.alttab
```

## Uninstall

1. Delete the Alt-Tab section from `~/.config/hypr/bindings.lua` and run `hyprctl reload`. This restores Omarchy's default Alt+Tab.
2. Remove the plugin:

   ```bash
   omarchy plugin remove iwonderdesigns.alttab
   ```

## How it works

The Hyprland bindings summon the overlay over the shell's IPC with a small JSON payload:

| Payload | Effect |
|---|---|
| `{"step": 1, "session": "<id>"}` | Open the list (selecting the previous window), or step forward if it's already open |
| `{"step": -1, "session": "<id>"}` | Same, stepping backward |
| `{"commit": true, "session": "<id>"}` | Switch to the highlighted window (ignored once you've started typing) |

Hyprland runs the press and release bindings as separate processes. On a quick tap, the commit can therefore reach the shell before the step that opens the list. Each Alt hold carries a session id, so a commit that arrives early is remembered and applied as soon as its step lands. A commit left over from an earlier hold is ignored.

You can drive it by hand for testing:

```bash
omarchy-shell shell summon iwonderdesigns.alttab '{"step":1}'
omarchy-shell shell summon iwonderdesigns.alttab '{"commit":true}'
```

The window list comes from `hyprctl clients -j`, sorted by `focusHistoryID`. Window titles are shown as plain text, never as rich text.

### Demo mode

`{"demo": true}` opens the switcher with made-up windows instead of your real ones, and it never switches anything. Use it to preview the look with your theme or to take screenshots without showing your own window titles:

```bash
omarchy-shell shell summon iwonderdesigns.alttab '{"demo":true}'
omarchy-shell shell summon iwonderdesigns.alttab '{"demo":true,"filter":"ghostty"}'
```

Optional fields: `filter` (text typed into the filter), `index` (which row is highlighted), `backdrop` (a `#rrggbb` colour shown behind the card instead of the dimmed desktop).

## Development

Clone the repo straight into the plugins folder so the shell runs your working copy:

```bash
git clone git@github.com:iwonderdesigns/omarchy-plugin-alttab.git ~/.config/omarchy/plugins/iwonderdesigns.alttab
omarchy-shell shell rescanPlugins
omarchy plugin enable iwonderdesigns.alttab
```

The plugin stays loaded between uses (`keepLoaded`), so the shell **keeps running the old code after you save a change**. Restart the shell to load your edits:

```bash
omarchy restart shell
```

### Screenshots

`scripts/screenshots.sh` regenerates the images in `docs/screenshots/` from demo mode, so no real window titles end up in the repo. It needs `grim`, ImageMagick and `jq`. It briefly shows the switcher on your focused monitor, parks the mouse pointer at the screen edge while it captures, and puts it back afterwards. It refuses to save a capture that doesn't show the demo, for example when the shell is still running old code. If that happens, run `omarchy restart shell` and try again.

```bash
scripts/screenshots.sh
```

### Releases

`scripts/release.sh` bumps `version` in `manifest.json` and adds a `CHANGELOG.md` section listing the commits since the last tag. It then commits and creates a `vX.Y.Z` tag. Run it from a clean `main`:

```bash
scripts/release.sh patch            # 1.1.0 -> 1.1.1
scripts/release.sh minor            # 1.1.0 -> 1.2.0
scripts/release.sh major            # 1.1.0 -> 2.0.0
scripts/release.sh 1.4.0            # an exact version
scripts/release.sh minor --dry-run  # show what would happen, change nothing
scripts/release.sh minor --push     # also push main and the tag
```

Users get a release with `omarchy plugin update iwonderdesigns.alttab`.

## Translations

The plugin's strings live in [`i18n/`](i18n). Only English ships today. Omarchy falls back to English for any language without a file, so additions are welcome: add `i18n/<code>.json` using a code from Omarchy's `default/i18n/locales.json`.

## License

[MIT](LICENSE)

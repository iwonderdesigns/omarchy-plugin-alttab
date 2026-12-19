# Alt-Tab for Omarchy

A Windows/macOS-style Alt-Tab window switcher for the [Omarchy](https://omarchy.org) shell. Unlike Hyprland's built-in window cycling, it lists **every window on every workspace and monitor**, most recently used first.

- Hold **Alt** and tap **Tab** to open the list. Each **Tab** steps forward, **Shift+Tab** steps back.
- Let go of **Alt** to jump to the highlighted window. Hyprland switches workspace and monitor for you. A quick tap goes back to the previous window.
- **Type** to filter by title, app or workspace. Once you've typed, the list stays open when you let go of Alt: press **Enter** or click a row to switch.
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

## Translations

The plugin's strings live in [`i18n/`](i18n). Only English ships today. Omarchy falls back to English for any language without a file, so additions are welcome: add `i18n/<code>.json` using a code from Omarchy's `default/i18n/locales.json`.

## License

[MIT](LICENSE)

.pragma library

// Hyprland client list (hyprctl clients -j) -> switcher rows, most recently
// focused first. Untrusted strings are length-capped; QML shows them as plain text.
function cap(value, max) {
  var s = value === undefined || value === null ? "" : String(value)
  return s.length > max ? s.slice(0, max) : s
}

function buildItems(raw) {
  var clients
  try { clients = JSON.parse(raw) } catch (e) { return [] }
  if (!Array.isArray(clients)) return []
  var out = []
  for (var i = 0; i < clients.length && out.length < 500; i++) {
    var c = clients[i]
    if (!c || c.mapped === false) continue
    var address = cap(c.address, 32)
    if (!/^0x[0-9a-f]+$/i.test(address)) continue
    var ws = c.workspace || {}
    var wsName = cap(ws.name, 64)
    var special = wsName.indexOf("special:") === 0
    out.push({
      address: address,
      appClass: cap(c.class || c.initialClass, 128),
      title: cap(c.title || c.initialTitle || c.class, 300),
      workspaceId: typeof ws.id === "number" ? ws.id : 0,
      workspaceName: special ? wsName.slice(8) : wsName,
      special: special,
      minimized: wsName === "special:minimized",
      monitor: typeof c.monitor === "number" ? c.monitor : -1,
      history: typeof c.focusHistoryID === "number" ? c.focusHistoryID : 9999
    })
  }
  out.sort(function(a, b) { return a.history - b.history })
  return out
}

function filterItems(items, filter, appName) {
  var q = String(filter || "").toLowerCase().trim()
  if (!q) return items
  var words = q.split(/\s+/)
  return items.filter(function(item) {
    var hay = (item.title + " " + item.appClass + " " + appName(item) + " " + item.workspaceName).toLowerCase()
    for (var i = 0; i < words.length; i++) if (hay.indexOf(words[i]) < 0) return false
    return true
  })
}

// Made-up windows for {"demo": true}: screenshots and trying the look without
// showing anyone's real window titles. Nothing in demo mode touches real windows.
function demoItems() {
  var rows = [
    ["dev.zed.Zed", "Switcher.qml — omarchy-plugin-alttab", "1", "DP-1"],
    ["google-chrome", "Omarchy — Google Chrome", "2", "DP-1"],
    ["com.mitchellh.ghostty", "~/Projects", "1", "DP-1"],
    ["obsidian", "Weekly plan — Obsidian", "3", "eDP-1"],
    ["spotify", "Spotify Premium", "4", "eDP-1"],
    ["org.mozilla.Thunderbird", "Inbox — Mozilla Thunderbird", "3", "eDP-1"],
    ["discord", "#general — Discord", "5", "HDMI-A-1"],
    ["folio", "Downloads", "minimized", ""],
    ["com.mitchellh.ghostty", "btop", "2", "DP-1"]
  ]
  return rows.map(function(r, i) {
    var minimized = r[2] === "minimized"
    return {
      address: "0xdemo" + i, appClass: r[0], title: r[1],
      workspaceId: minimized ? -99 : Number(r[2]), workspaceName: minimized ? "minimized" : r[2],
      special: minimized, minimized: minimized, monitor: -1, monitorLabel: r[3], history: i
    }
  })
}

// ~/.config/omarchy/alttab.json -> settings. Anything missing, malformed or
// out of range falls back to the default, so a broken file never breaks Alt-Tab.
var defaults = {
  layout: "list",            // "list" or "thumbnails"
  scope: "all",              // "all", "monitor" (focused monitor) or "workspace" (active workspace)
  includeMinimized: true,
  includeScratchpad: true,
  exclude: [],               // app classes to leave out, case-insensitive
  maxRows: 9,                // list layout: rows before it scrolls
  columns: 4,                // thumbnails layout: most thumbnails per row
  thumbnailWidth: 260,       // thumbnails layout: width of each thumbnail
  showPlace: true            // show "Workspace 3 · DP-1"
}

function clampInt(value, min, max, fallback) {
  var n = Number(value)
  if (!isFinite(n)) return fallback
  return Math.max(min, Math.min(max, Math.round(n)))
}

function validShortcut(value) {
  return typeof value === "string" && /^(Alt|Super|Ctrl)\+(Tab|Space|grave|[A-Z0-9]|F(?:[1-9]|1[0-2]))$/.test(value)
}

function parseConfig(raw) {
  var c = {}
  if (raw && String(raw).trim()) {
    try { c = JSON.parse(String(raw).slice(0, 65536)) } catch (e) { c = {} }
  }
  if (!c || typeof c !== "object" || Array.isArray(c)) c = {}
  var pick = function(key, allowed) { return allowed.indexOf(c[key]) >= 0 ? c[key] : defaults[key] }
  var bool = function(key) { return typeof c[key] === "boolean" ? c[key] : defaults[key] }
  return {
    shortcut: validShortcut(c.shortcut) ? c.shortcut : "Alt+Tab",
    layout: pick("layout", ["list", "thumbnails"]),
    scope: pick("scope", ["all", "monitor", "workspace"]),
    includeMinimized: bool("includeMinimized"),
    includeScratchpad: bool("includeScratchpad"),
    exclude: Array.isArray(c.exclude)
      ? c.exclude.filter(function(x) { return typeof x === "string" && x.length > 0 }).slice(0, 100)
          .map(function(x) { return x.slice(0, 128).toLowerCase() })
      : [],
    maxRows: clampInt(c.maxRows, 3, 20, defaults.maxRows),
    columns: clampInt(c.columns, 1, 8, defaults.columns),
    thumbnailWidth: clampInt(c.thumbnailWidth, 140, 480, defaults.thumbnailWidth),
    showPlace: bool("showPlace")
  }
}

// Drops the windows the settings leave out. Minimized and scratchpad windows
// follow their own switches rather than the scope: they belong to no workspace
// in front of the user, and a minimized one comes back onto the current one.
function applyConfig(items, config, monitorId, workspaceId) {
  return items.filter(function(item) {
    if (config.exclude.indexOf(item.appClass.toLowerCase()) >= 0) return false
    if (item.minimized) return config.includeMinimized
    if (item.special) return config.includeScratchpad
    if (config.scope === "monitor") return item.monitor === monitorId
    if (config.scope === "workspace") return item.workspaceId === workspaceId
    return true
  })
}

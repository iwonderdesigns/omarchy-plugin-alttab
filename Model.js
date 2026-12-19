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

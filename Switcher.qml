import Quickshell
import Quickshell.Io
import Quickshell.Hyprland
import Quickshell.Wayland
import QtQuick
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "Model.js" as Model

// Alt-Tab window switcher. The shortcut and its Shift variant summon
// this overlay with {"step": 1|-1}; each further press steps the selection.
// Letting go of the modifier (seen here, and by a release bind in bindings.lua that
// sends {"commit": true}) focuses the selected window. Typing filters and
// makes the list stay open until Enter, a click or Esc.
//
// Settings live in ~/.config/omarchy/alttab.json (see Model.parseConfig) and
// apply as soon as the file is saved.
Item {
  id: root

  property string omarchyPath: Quickshell.env("OMARCHY_PATH")
  property var shell: null
  property var manifest: null

  property bool opened: false
  property bool loading: false
  property bool sticky: false       // typing, arrows or settings hover: release no longer commits
  property bool pendingCommit: false
  property string session: ""       // id of the Alt hold that opened the list
  property string orphanCommit: ""  // a commit that beat its step here
  property bool demo: false         // {"demo": true}: made-up windows, never switches
  property string backdrop: ""      // demo only: solid colour behind the card
  property int pendingStep: 0
  property real openedAt: 0          // hover is ignored briefly after opening
  property string filterText: ""
  property int selectedIndex: 0
  property int shotCount: 0         // thumbnails captured so far, in list order
  property var items: []
  readonly property bool empty: !editing && items.length === 0
  readonly property int llamaScale: Math.max(1, Math.round(Style.space(4)))
  property var filteredItems: []
  property var config: Model.parseConfig("")
  readonly property string shortcut: config.shortcut
  readonly property string modifier: shortcut.split("+")[0]
  readonly property string trigger: shortcut.split("+")[1]
  readonly property int modifierMask: modifier === "Super" ? Qt.MetaModifier : modifier === "Ctrl" ? Qt.ControlModifier : Qt.AltModifier
  property bool editing: false
  property bool recording: false
  property string draftModifier
  property string draftKey
  property string draftLayout
  property bool saveFailed: false
  property bool saving: false
  property bool configReadable: false
  property string layoutOverride: "" // demo only: "list" or "thumbnails"
  readonly property bool thumbnails: (root.layoutOverride || root.config.layout) === "thumbnails"
  readonly property string configPath: (Quickshell.env("XDG_CONFIG_HOME") || (Quickshell.env("HOME") + "/.config")) + "/omarchy/alttab.json"

  property color background: Commons.Color.menu.background
  property color foreground: Commons.Color.menu.text
  property color border: Commons.Color.menu.border
  property var borderSpec: Border.surfaceSpec("menu", "border", border, Math.max(1, Style.space(2)))
  property color scrim: root.backdrop !== "" ? root.backdrop : Commons.Color.menu.scrim
  property color selectedBackground: Commons.Color.menu.selectedBackground
  property color selectedText: Commons.Color.menu.selectedText
  readonly property int cornerRadius: Style.cornerRadius
  property string fontFamily: Style.font.menuFamily
  property int contentMargin: Style.spacing.panelPadding
  property int contentSpacing: Style.spacing.md
  property int headerHeight: Math.max(Style.space(28), Style.font.body + Style.spacing.controlPaddingY * 2)
  property int rowHeight: Math.max(Style.space(50), Style.font.title + Style.font.caption + Style.space(22))
  property int iconSize: Math.round(rowHeight * 0.6)
  // The overlay's last real size. The panel shrinks to nothing while unmapped;
  // laying out from this instead keeps the rows and cells built between opens.
  property real areaWidth: 0
  property real areaHeight: 0
  // Stands in for a row while the view catches up with a shorter list.
  readonly property var blankItem: ({ address: "", appClass: "", title: "", workspaceId: 0, workspaceName: "", special: false, minimized: false, monitor: -1, history: 9999 })
  property int visibleRows: Math.max(1, Math.min(root.config.maxRows, filteredItems.length))

  // Thumbnails layout: a grid of cells, each a 16:10 thumbnail over two lines of text.
  property int thumbWidth: Style.space(root.config.thumbnailWidth)
  property int thumbHeight: Math.round(thumbWidth * 0.625)
  property int cellPadding: Style.spacing.md
  property int cellWidth: thumbWidth + cellPadding * 2
  property int cellHeight: cellPadding * 2 + thumbHeight + Style.space(6) + Style.font.title + Style.font.caption + Style.space(8)
  property int cardInsetsX: card.contentLeftInset + card.contentRightInset
  property int cardInsetsY: card.contentTopInset + card.contentBottomInset + headerHeight + contentSpacing
  property int maxColumns: Math.max(1, Math.floor((root.areaWidth - Style.gapsOut * 2 - cardInsetsX) / cellWidth))
  property int columns: Math.max(1, Math.min(root.config.columns, maxColumns, filteredItems.length))
  property int gridRows: Math.max(1, Math.ceil(filteredItems.length / columns))
  property int maxGridRows: Math.max(1, Math.floor((root.areaHeight - Style.gapsOut * 2 - cardInsetsY) / cellHeight))

  property int cardWidth: root.empty ? cardInsetsX + 34 * llamaScale
    : root.editing ? Math.min(Style.space(560), root.areaWidth - Style.gapsOut * 2) : root.thumbnails
    ? Math.min(root.areaWidth - Style.gapsOut * 2, cardInsetsX + columns * cellWidth)
    : Math.min(Style.space(680), root.areaWidth - Style.gapsOut * 2)
  property int cardHeight: root.empty ? card.contentTopInset + card.contentBottomInset + 34 * llamaScale
    : root.editing ? settings.implicitHeight + card.contentTopInset + card.contentBottomInset : Math.min(root.areaHeight - Style.gapsOut * 2, cardInsetsY
    + (root.thumbnails ? Math.min(gridRows, maxGridRows) * cellHeight : visibleRows * rowHeight))

  Commons.Translations { id: strings; directory: Qt.resolvedUrl("i18n") }

  readonly property string pluginId: (root.manifest && root.manifest.id) || "iwonderdesigns.alttab"

  // --- Shell entry points -------------------------------------------------

  function open(payloadJson) {
    var payload = {}
    try { payload = JSON.parse(payloadJson || "{}") || {} } catch (e) { payload = {} }

    // Hyprland runs the press and release binds as separate processes, so on a
    // quick tap the commit can arrive before the step that opens the list.
    // Each Alt hold carries a session id; a commit for a session that has not
    // opened yet is remembered and applied as soon as that session's step lands.
    var session = typeof payload.session === "string" ? payload.session.slice(0, 64) : ""

    if (root.editing) return
    if (payload.settings === true) { root.editSettings(); return }
    if (payload.demo === true) { root.openDemo(payload); return }

    if (payload.commit === true) {
      var current = !session || session === root.session
      if ((root.opened || root.loading) && current) {
        if (root.sticky) return
        if (root.loading) root.pendingCommit = true
        else root.releaseModifier()
      } else if (!root.opened && !root.loading) {
        root.orphanCommit = session
        root.hideFromShell()
      }
      return
    }

    var step = payload.step === -1 ? -1 : 1
    if (root.opened && root.empty && emptyDismiss.running) root.close()
    if (root.opened) { root.step(step); return }
    if (root.loading) { root.pendingStep += step; return }

    root.session = session
    root.loading = true
    root.sticky = false
    root.pendingCommit = session !== "" && session === root.orphanCommit
    root.orphanCommit = ""
    root.pendingStep = step
    root.filterText = ""
    clientsProc.running = true
  }

  // Shows made-up windows, for screenshots and for trying the look. Optional:
  // "filter" (text), "index" (selected row), "backdrop" (#rrggbb behind the card),
  // "layout" ("list" or "thumbnails", instead of the configured one).
  function openDemo(payload) {
    root.demo = true
    root.layoutOverride = payload.layout === "list" || payload.layout === "thumbnails" ? payload.layout : ""
    root.loading = false
    root.pendingCommit = false
    root.backdrop = typeof payload.backdrop === "string" && /^#[0-9a-f]{6}$/i.test(payload.backdrop) ? payload.backdrop : ""
    root.items = payload.empty === true ? [] : Model.applyConfig(Model.demoItems(), Object.assign({}, root.config, { scope: "all" }), -1, -1)
    root.filterText = typeof payload.filter === "string" ? payload.filter.slice(0, 64) : ""
    root.sticky = root.filterText !== ""
    root.selectedIndex = 0
    root.rebuild()
    var index = typeof payload.index === "number" ? Math.floor(payload.index) : (root.filterText ? 0 : 1)
    root.selectedIndex = Math.max(0, Math.min(root.filteredItems.length - 1, index))
    root.openedAt = Date.now()
    root.opened = true
    Qt.callLater(function() { keyCatcher.forceActiveFocus() })
  }

  function close() {
    emptyDismiss.stop()
    root.editing = false
    root.demo = false
    root.layoutOverride = ""
    root.backdrop = ""
    root.opened = false
    root.shotCount = 0
    root.loading = false
    root.pendingCommit = false
  }

  function toggle() {
    if (root.opened) root.dismiss()
    else root.open("{}")
  }

  function hideFromShell() {
    if (root.shell && typeof root.shell.hide === "function") root.shell.hide(root.pluginId)
  }

  function dismiss() {
    root.close()
    root.hideFromShell()
  }

  // --- Data ---------------------------------------------------------------

  function monitorName(id) {
    var monitors = Hyprland.monitors.values
    for (var i = 0; i < monitors.length; i++) if (monitors[i].id === id) return monitors[i].name
    return ""
  }

  function entryFor(item) {
    return item && item.appClass ? DesktopEntries.heuristicLookup(item.appClass) : null
  }

  function appName(item) {
    var entry = entryFor(item)
    return entry && entry.name ? entry.name : (item ? item.appClass : "")
  }

  function iconFor(item) {
    var entry = entryFor(item)
    var candidates = [entry ? entry.icon : "", item ? item.appClass : "", item ? item.appClass.toLowerCase() : ""]
    for (var i = 0; i < candidates.length; i++) {
      if (!candidates[i]) continue
      if (candidates[i].indexOf("/") === 0) return "file://" + candidates[i]
      var themed = Quickshell.iconPath(candidates[i], true)
      if (themed.length > 0) return themed
    }
    return Quickshell.iconPath("application-x-executable", true)
  }

  // The live Hyprland window for a row, for its thumbnail. Demo rows have none.
  function toplevelFor(item) {
    if (!item || root.demo) return null
    var toplevels = Hyprland.toplevels.values
    for (var i = 0; i < toplevels.length; i++) {
      var address = String(toplevels[i].address || "").toLowerCase()
      if (address.indexOf("0x") !== 0) address = "0x" + address
      if (address === item.address.toLowerCase()) return toplevels[i].wayland || toplevels[i]
    }
    return null
  }

  function placeFor(item) {
    if (item.minimized) return strings.t("minimized")
    if (item.special) return item.workspaceName ? item.workspaceName : strings.t("scratchpad")
    var ws = item.workspaceName || Commons.I18n.formatNumber(item.workspaceId)
    var mon = item.monitorLabel || (Hyprland.monitors.values.length > 1 ? root.monitorName(item.monitor) : "")
    if (mon) return strings.t("workspaceOn").arg(ws).arg(mon)
    return strings.t("workspace").arg(ws)
  }

  function loadClients(raw) {
    if (!root.loading) return
    var monitor = Hyprland.focusedMonitor
    root.items = Model.applyConfig(Model.buildItems(raw), root.config,
      monitor ? monitor.id : -1, monitor && monitor.activeWorkspace ? monitor.activeWorkspace.id : -1)
    root.loading = false
    root.rebuild()
    var n = root.filteredItems.length
    if (!n) {
      root.pendingStep = 0
      root.openedAt = Date.now()
      root.opened = true
      Qt.callLater(function() { keyCatcher.forceActiveFocus() })
      if (root.pendingCommit) root.releaseModifier()
      return
    }
    // The focused window comes first, so one step forward is the previous window.
    var focusedFirst = root.filteredItems[0].history === 0
    var start = root.pendingStep > 0 ? Math.min(focusedFirst ? 1 : 0, n - 1) : n - 1
    var extra = root.pendingStep > 0 ? root.pendingStep - 1 : root.pendingStep + 1
    root.selectedIndex = ((start + extra) % n + n) % n
    root.pendingStep = 0
    if (root.pendingCommit) { root.pendingCommit = false; root.commit(); return }
    root.openedAt = Date.now()
    if (root.thumbnails) grid.positionViewAtBeginning()
    else list.positionViewAtBeginning()
    root.opened = true
    Qt.callLater(function() {
      keyCatcher.forceActiveFocus()
      root.revealSelected()
    })
  }

  function rebuild() {
    pointerGate.reset()
    root.filteredItems = Model.filterItems(root.items, root.filterText, root.appName)
    if (root.selectedIndex >= root.filteredItems.length) root.selectedIndex = Math.max(0, root.filteredItems.length - 1)
  }

  function setFilter(text) {
    root.sticky = true
    root.filterText = text
    root.selectedIndex = 0
    root.rebuild()
  }

  function step(delta) {
    var n = root.filteredItems.length
    if (n === 0) return
    pointerGate.reset()
    root.selectedIndex = ((root.selectedIndex + delta) % n + n) % n
    root.revealSelected()
  }

  // Up and Down in the thumbnails grid: one row, staying in the column.
  function moveRow(delta) {
    var n = root.filteredItems.length
    if (n === 0) return
    pointerGate.reset()
    var next = root.selectedIndex + delta * root.columns
    if (next < 0 || next >= n) return
    root.selectedIndex = next
    root.revealSelected()
  }

  // Whether a hover event is the user moving the mouse. The overlay maps at
  // 1x1 and then grows to the screen, and the list sizes itself as it fills,
  // so for a moment a still pointer appears to move.
  function hoverMoved(area, mouse) {
    if (Date.now() - root.openedAt < 300) { pointerGate.reset(); return false }
    return pointerGate.moved(area, mouse)
  }

  function revealSelected() {
    if (root.thumbnails) grid.positionViewAtIndex(root.selectedIndex, GridView.Contain)
    else list.positionViewAtIndex(root.selectedIndex, ListView.Contain)
  }

  // Captures are slow enough to hold up the first frame, so the card appears
  // with app icons and the stills fill in after it, one per tick. The first
  // waits a little longer, for the card's own first frame to reach the screen.
  Timer {
    interval: root.shotCount === 0 ? 100 : 16
    repeat: true
    running: root.opened && root.thumbnails && panel.contentRevealed && root.shotCount < root.filteredItems.length
    onTriggered: root.shotCount++
  }

  // --- Switching ----------------------------------------------------------

  // Keep the llama visible even if release arrived before hyprctl finished.
  Timer {
    id: emptyDismiss
    onTriggered: root.dismiss()
  }

  function releaseModifier() {
    var remaining = 650 - (Date.now() - root.openedAt)
    if (root.empty && remaining > 0) {
      emptyDismiss.interval = remaining
      emptyDismiss.restart()
    } else root.commit()
  }

  function commit() {
    var item = root.filteredItems[root.selectedIndex]
    var demo = root.demo
    root.dismiss()
    if (item && !demo) root.focusWindow(item)
  }

  function focusWindow(item) {
    var target = "window = \"address:" + item.address + "\""
    if (item.minimized) {
      // Restore a minimized window onto the workspace in front of the user,
      // as the dock does.
      var monitor = Hyprland.focusedMonitor
      var workspace = monitor && monitor.activeWorkspace ? monitor.activeWorkspace.id : -1
      if (workspace >= 1)
        Hyprland.dispatch("hl.dsp.window.move({ workspace = \"" + workspace + "\", " + target + " })")
    }
    Hyprland.dispatch("hl.dsp.focus({ " + target + " })")
    Hyprland.dispatch("hl.dsp.window.alter_zorder({ mode = \"top\", " + target + " })")
  }

  Process {
    id: clientsProc
    command: ["hyprctl", "clients", "-j"]
    stdout: StdioCollector { onStreamFinished: root.loadClients(text) }
    onExited: function(code) { if (code !== 0 && root.loading) root.dismiss() }
  }

  // A keepLoaded overlay can register runtime binds without writing Hyprland
  // config. Re-register after Hyprland rebuilds its Lua state.
  Connections {
    target: Hyprland
    function onRawEvent(event) {
      if (event && event.name === "configreloaded") registerShortcut.restart()
    }
  }

  Timer {
    id: registerShortcut
    interval: 50
    onTriggered: {
      if (bindProc.running) { restart(); return }
      if (!Model.validShortcut(root.shortcut)) return
      bindProc.command = ["hyprctl", "eval",
        'assert(loadfile((os.getenv("XDG_CONFIG_HOME") or os.getenv("HOME").."/.config").."/omarchy/plugins/iwonderdesigns.alttab/bindings.lua"))("'
        + root.modifier + '","' + root.trigger + '")']
      bindProc.running = true
    }
  }
  Process {
    id: bindProc
    onExited: function(code) { if (code !== 0) console.warn("Alt-Tab: shortcut registration failed") }
  }

  function editSettings() {
    emptyDismiss.stop()
    root.draftLayout = root.config.layout
    root.draftModifier = root.modifier
    root.draftKey = root.trigger
    root.recording = false
    root.saveFailed = false
    root.sticky = true
    root.editing = true
    root.opened = true
    Qt.callLater(function() { keyCatcher.forceActiveFocus() })
  }

  function saveSettings() {
    if (root.saving || root.recording) return
    var value = root.draftModifier + "+" + root.draftKey
    if (!Model.validShortcut(value)) return
    try {
      var raw = configFile.text()
      var data = raw ? JSON.parse(raw) : {}
      if (!root.configReadable || !data || typeof data !== "object" || Array.isArray(data)) throw Error()
      data.shortcut = value
      data.layout = root.draftLayout
      var updated = JSON.stringify(data, null, 2) + "\n"
      if (updated.length > 65536) throw Error()
      if (updated === raw) { root.applySettings(); root.dismiss(); return }
      root.saving = true
      configFile.setText(updated)
    } catch (e) {
      root.saving = false
      root.saveFailed = true
    }
  }

  function keyName(key) {
    if (key === Qt.Key_Tab || key === Qt.Key_Backtab) return "Tab"
    if (key === Qt.Key_Space) return "Space"
    if (key === Qt.Key_QuoteLeft || key === Qt.Key_AsciiTilde) return "grave"
    if (key >= Qt.Key_F1 && key <= Qt.Key_F12) return "F" + (key - Qt.Key_F1 + 1)
    if ((key >= Qt.Key_A && key <= Qt.Key_Z) || (key >= Qt.Key_0 && key <= Qt.Key_9)) return String.fromCharCode(key)
    return ""
  }

  function modifierReleased(key) {
    if (root.modifier === "Ctrl") return key === Qt.Key_Control
    if (root.modifier === "Super") return key === Qt.Key_Meta || key === Qt.Key_Super_L || key === Qt.Key_Super_R
    return key === Qt.Key_Alt || key === Qt.Key_AltGr
  }

  function applySettings() {
    root.configReadable = true
    root.config = Model.parseConfig(configFile.text())
    registerShortcut.restart()
  }

  FileView {
    id: configFile
    path: root.configPath
    watchChanges: true
    printErrors: false
    onLoaded: root.applySettings()
    onLoadFailed: function(error) {
      root.configReadable = error === FileViewError.FileNotFound
      root.config = Model.parseConfig("")
      registerShortcut.restart()
    }
    onSaved: {
      root.saving = false
      // FileView already holds the written text. Reloading identical bytes
      // need not emit loaded, so apply them before closing the settings.
      root.applySettings()
      root.dismiss()
    }
    onSaveFailed: { root.saving = false; root.saveFailed = true }
    onFileChanged: configFile.reload()
  }

  PointerMoveGate {
    id: pointerGate
    // The whole overlay, not the card: the card re-centres as it sizes to the
    // list, which would read as pointer movement under a still mouse.
    referenceItem: panel.contentItem
  }

  // --- UI -----------------------------------------------------------------

  OverlayWindow {
    id: panel
    shown: root.opened
    WlrLayershell.namespace: "omarchy-alttab"
    onWidthChanged: { if (width > 1) root.areaWidth = width; pointerGate.reset() }
    onHeightChanged: { if (height > 1) root.areaHeight = height; pointerGate.reset() }

    Rectangle {
      anchors.fill: parent
      color: root.scrim
    }

    MouseArea {
      anchors.fill: parent
      onClicked: root.dismiss()
    }

    BorderSurface {
      id: card
      width: root.cardWidth
      height: root.cardHeight
      radius: root.cornerRadius
      anchors.centerIn: parent
      color: root.background
      borderSpec: root.borderSpec
      padding: root.contentMargin

      MouseArea { anchors.fill: parent; onClicked: {} }

      Item {
        id: keyCatcher
        anchors.fill: parent
        focus: true

        Keys.priority: Keys.BeforeItem
        Keys.onReleased: function(event) {
          if (root.modifierReleased(event.key) && !event.isAutoRepeat && !root.sticky) {
            root.releaseModifier()
            event.accepted = true
          }
        }
        Keys.onPressed: function(event) {
          if (root.editing) {
            if (event.key === Qt.Key_Escape) root.dismiss()
            else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) root.saveSettings()
            else if (root.keyName(event.key)) {
              root.draftKey = root.keyName(event.key)
              if (event.modifiers & Qt.MetaModifier) root.draftModifier = "Super"
              else if (event.modifiers & Qt.ControlModifier) root.draftModifier = "Ctrl"
              else if (event.modifiers & Qt.AltModifier) root.draftModifier = "Alt"
              root.recording = false
            }
          } else if ((event.modifiers & root.modifierMask) && root.keyName(event.key) === root.trigger) {
            root.step(event.modifiers & Qt.ShiftModifier ? -1 : 1)
          } else if (event.key === Qt.Key_F2) {
            root.editSettings()
          } else if (event.key === Qt.Key_Escape) {
            if (root.filterText && !(event.modifiers & root.modifierMask)) root.setFilter("")
            else root.dismiss()
          } else if (root.empty) {
            if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) root.dismiss()
          } else if (event.key === Qt.Key_Backtab || (event.key === Qt.Key_Tab && (event.modifiers & Qt.ShiftModifier))) {
            root.step(-1)
          } else if (event.key === Qt.Key_Tab) {
            root.step(1)
          } else if (event.key === Qt.Key_Up) {
            root.sticky = true
            if (root.thumbnails) root.moveRow(-1)
            else root.step(-1)
          } else if (event.key === Qt.Key_Down) {
            root.sticky = true
            if (root.thumbnails) root.moveRow(1)
            else root.step(1)
          } else if (root.thumbnails && (Util.readingKey(event) === Qt.Key_Left || Util.readingKey(event) === Qt.Key_Right)) {
            root.sticky = true
            root.step(Util.readingKey(event) === Qt.Key_Left ? -1 : 1)
          } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
            root.commit()
          } else if (Util.editsFilter(event, root.filterText)) {
            root.setFilter(Util.editedFilter(event, root.filterText))
          } else if (event.text && event.text.length === 1 && event.text.charCodeAt(0) >= 32 && event.text.charCodeAt(0) !== 127) {
            root.setFilter(root.filterText + event.text)
          } else {
            return
          }
          event.accepted = true
        }
      }

      Column {
        id: settings
        visible: root.editing
        anchors.centerIn: parent
        width: parent.width - root.cardInsetsX
        spacing: root.contentSpacing

        Text {
          textFormat: Text.PlainText
          text: strings.t("layout")
          font.family: root.fontFamily
          font.pixelSize: Style.font.heading
          color: root.foreground
        }
        Row {
          spacing: Style.spacing.md
          Button {
            text: strings.t("list")
            selected: root.draftLayout === "list"
            onClicked: root.draftLayout = "list"
          }
          Button {
            text: strings.t("thumbnails")
            selected: root.draftLayout === "thumbnails"
            onClicked: root.draftLayout = "thumbnails"
          }
        }

        Text {
          textFormat: Text.PlainText
          text: strings.t("shortcut")
          font.family: root.fontFamily
          font.pixelSize: Style.font.heading
          color: root.foreground
        }
        Row {
          spacing: Style.spacing.md
          Repeater {
            model: ["Alt", "Super", "Ctrl"]
            Button {
              required property string modelData
              text: modelData
              selected: root.draftModifier === modelData
              onClicked: root.draftModifier = modelData
            }
          }
          Button {
            bordered: true
            text: root.recording ? "…" : root.draftKey
            onClicked: root.recording = !root.recording
          }
        }
        Text {
          width: parent.width
          wrapMode: Text.WordWrap
          textFormat: Text.PlainText
          text: root.saveFailed ? strings.t("failed") : root.recording ? strings.t("record") : strings.t("help") + "\n" + strings.t("replace")
          font.family: root.fontFamily
          font.pixelSize: Style.font.body
          color: root.foreground
        }
        Row {
          spacing: Style.spacing.md
          Button { text: strings.t("cancel"); onClicked: root.dismiss() }
          Button { text: strings.t("save"); selected: true; enabled: !root.recording && !root.saving; onClicked: root.saveSettings() }
        }
      }

      Image {
        anchors.centerIn: parent
        visible: root.empty
        source: "sad-llama.png"
        width: sourceSize.width * root.llamaScale
        height: sourceSize.height * root.llamaScale
        smooth: false
        Accessible.name: strings.t("noWindows")
      }

      Column {
        visible: !root.editing && !root.empty
        anchors.fill: parent
        anchors.topMargin: card.contentTopInset
        anchors.rightMargin: card.contentRightInset
        anchors.bottomMargin: card.contentBottomInset
        anchors.leftMargin: card.contentLeftInset
        spacing: root.contentSpacing

        Item {
          width: parent.width
          height: root.headerHeight

          Button {
            id: gear
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            iconText: ""
            text: "F2"
            tooltipText: strings.t("settings")
            // Super+click is intercepted by Hyprland. Pin before the click
            // so both the Qt and IPC release paths ignore the modifier.
            // A stationary pointer under a newly mapped card must not pin
            // a quick tap.
            onHotChanged: {
              if (hot && root.opened && Date.now() - root.openedAt >= 200)
                root.sticky = true
            }
            Timer {
              running: gear.hot && root.opened && !root.editing && !root.sticky
              interval: 200
              onTriggered: root.sticky = true
            }
            onClicked: root.editSettings()
          }

          Text {
            textFormat: Text.PlainText
            anchors.left: parent.left
            anchors.right: gear.left
            anchors.verticalCenter: parent.verticalCenter
            text: gear.hot && root.sticky ? strings.t("releaseToClick").arg(root.modifier) : root.filterText || strings.t("hint")
            color: root.foreground
            opacity: root.filterText || gear.hot ? 1 : 0.5
            font.family: root.fontFamily
            font.pixelSize: root.filterText ? Style.font.heading : Style.font.body
            elide: Text.ElideRight
          }
        }

        Item {
          width: parent.width
          height: parent.height - root.headerHeight - root.contentSpacing

          ListView {
            id: list
            anchors.fill: parent
            visible: !root.thumbnails
            // A count, not the array: a new array would rebuild every row on open.
            model: root.thumbnails ? 0 : root.filteredItems.length
            clip: true
            boundsBehavior: Flickable.StopAtBounds

            delegate: Rectangle {
              id: row
              required property int index
              readonly property var modelData: root.filteredItems[index] || root.blankItem
              readonly property bool selected: index === root.selectedIndex

              width: list.width
              height: root.rowHeight
              radius: root.cornerRadius
              color: selected ? root.selectedBackground : "transparent"

              Image {
                id: icon
                anchors.left: parent.left
                anchors.leftMargin: Style.spacing.md
                anchors.verticalCenter: parent.verticalCenter
                width: root.iconSize
                height: root.iconSize
                sourceSize.width: root.iconSize
                sourceSize.height: root.iconSize
                source: root.iconFor(row.modelData)
                asynchronous: true
                fillMode: Image.PreserveAspectFit
                smooth: true
              }

              Text {
                id: place
                textFormat: Text.PlainText
                anchors.right: parent.right
                anchors.rightMargin: Style.spacing.md
                anchors.verticalCenter: parent.verticalCenter
                text: root.config.showPlace ? root.placeFor(row.modelData) : ""
                color: row.selected ? root.selectedText : root.foreground
                opacity: 0.65
                font.family: root.fontFamily
                font.pixelSize: Style.font.caption
              }

              Column {
                anchors.left: icon.right
                anchors.leftMargin: Style.spacing.md
                anchors.right: place.left
                anchors.rightMargin: Style.spacing.md
                anchors.verticalCenter: parent.verticalCenter
                spacing: Style.space(2)

                Text {
                  textFormat: Text.PlainText
                  width: parent.width
                  text: row.modelData.title
                  color: row.selected ? root.selectedText : root.foreground
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.title
                  elide: Text.ElideRight
                }

                Text {
                  textFormat: Text.PlainText
                  width: parent.width
                  text: root.appName(row.modelData)
                  color: row.selected ? root.selectedText : root.foreground
                  opacity: 0.6
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.caption
                  elide: Text.ElideRight
                }
              }

              MouseArea {
                id: rowMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onPositionChanged: function(mouse) {
                  if (!root.hoverMoved(rowMouse, mouse)) return
                  root.selectedIndex = row.index
                }
                onClicked: {
                  root.selectedIndex = row.index
                  root.commit()
                }
              }
            }
          }

          GridView {
            id: grid
            anchors.fill: parent
            visible: root.thumbnails
            model: root.thumbnails ? root.filteredItems.length : 0
            clip: true
            cellWidth: root.cellWidth
            cellHeight: root.cellHeight
            boundsBehavior: Flickable.StopAtBounds

            delegate: Rectangle {
              id: cell
              required property int index
              readonly property var modelData: root.filteredItems[index] || root.blankItem
              readonly property bool selected: index === root.selectedIndex
              readonly property var toplevel: root.toplevelFor(modelData)
              // Loaded only where it shows, at the size it shows (Qt adds the
              // screen's scale): uploading icons is most of the first frame.
              readonly property string iconSource: root.iconFor(modelData)

              width: root.cellWidth
              height: root.cellHeight
              radius: root.cornerRadius
              color: selected ? root.selectedBackground : "transparent"

              Rectangle {
                id: thumbBox
                x: root.cellPadding
                y: root.cellPadding
                width: root.thumbWidth
                height: root.thumbHeight
                radius: Math.max(0, root.cornerRadius - 2)
                color: Qt.rgba(root.foreground.r, root.foreground.g, root.foreground.b, 0.06)
                clip: true

                // A still of the window, taken just after the switcher opens. Hyprland
                // renders windows on other workspaces and monitors for this too.
                Loader {
                  id: shotLoader
                  anchors.fill: parent
                  active: cell.index < root.shotCount && cell.toplevel !== null
                  sourceComponent: ScreencopyView {
                    id: shot
                    readonly property real aspect: sourceSize.height > 0 ? sourceSize.width / sourceSize.height : 1.6
                    anchors.centerIn: parent
                    width: Math.min(thumbBox.width, thumbBox.height * aspect)
                    height: Math.min(thumbBox.height, thumbBox.width / aspect)
                    captureSource: cell.toplevel
                    live: false
                    paintCursor: false
                    constraintSize: Qt.size(thumbBox.width * 2, thumbBox.height * 2)
                  }
                }

                readonly property bool hasShot: shotLoader.item !== null && shotLoader.item.hasContent
                readonly property bool mock: root.demo

                // Demo rows: a sketch of a window, so screenshots show the layout
                // without anyone's real windows.
                Rectangle {
                  visible: thumbBox.mock
                  anchors.fill: parent
                  anchors.margins: Math.round(thumbBox.height * 0.08)
                  radius: Math.max(0, root.cornerRadius - 2)
                  color: Qt.rgba(root.foreground.r, root.foreground.g, root.foreground.b, 0.07)

                  Rectangle {
                    id: mockBar
                    width: parent.width
                    height: Math.round(parent.height * 0.13)
                    radius: parent.radius
                    color: Qt.rgba(root.foreground.r, root.foreground.g, root.foreground.b, 0.08)
                  }

                  Column {
                    anchors.top: mockBar.bottom
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.margins: Math.round(parent.height * 0.1)
                    spacing: Math.round(parent.height * 0.07)
                    Repeater {
                      model: 4
                      Rectangle {
                        required property int index
                        width: parent.width * [0.8, 0.55, 0.7, 0.4][(index + cell.index) % 4]
                        height: Math.max(2, Math.round(thumbBox.height * 0.045))
                        radius: height / 2
                        color: Qt.rgba(root.foreground.r, root.foreground.g, root.foreground.b, 0.16)
                      }
                    }
                  }
                }

                // No still (demo rows, or a window that can't be captured): the app icon.
                Image {
                  anchors.centerIn: parent
                  visible: !thumbBox.hasShot && !thumbBox.mock
                  width: Math.round(thumbBox.height * 0.42)
                  height: width
                  sourceSize.width: width
                  sourceSize.height: height
                  source: visible ? cell.iconSource : ""
                  asynchronous: true
                  fillMode: Image.PreserveAspectFit
                }

                // With a still: the app icon as a badge in the corner.
                Image {
                  anchors.left: parent.left
                  anchors.bottom: parent.bottom
                  anchors.margins: Style.space(6)
                  visible: thumbBox.hasShot || thumbBox.mock
                  width: Math.round(Math.max(Style.space(22), thumbBox.height * 0.2))
                  height: width
                  sourceSize.width: width
                  sourceSize.height: height
                  source: visible ? cell.iconSource : ""
                  asynchronous: true
                  fillMode: Image.PreserveAspectFit
                }
              }

              // Drawn over the thumbnail, so a still can't cover it.
              Rectangle {
                x: thumbBox.x
                y: thumbBox.y
                width: thumbBox.width
                height: thumbBox.height
                radius: thumbBox.radius
                color: "transparent"
                visible: cell.selected
                border.width: Math.max(2, Style.space(2))
                border.color: root.selectedText
              }

              Column {
                anchors.top: thumbBox.bottom
                anchors.topMargin: Style.space(6)
                anchors.left: thumbBox.left
                anchors.right: thumbBox.right
                spacing: Style.space(2)

                Text {
                  textFormat: Text.PlainText
                  width: parent.width
                  text: cell.modelData.title
                  color: cell.selected ? root.selectedText : root.foreground
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.title
                  elide: Text.ElideRight
                }

                Text {
                  textFormat: Text.PlainText
                  width: parent.width
                  text: root.config.showPlace ? root.appName(cell.modelData) + " · " + root.placeFor(cell.modelData) : root.appName(cell.modelData)
                  color: cell.selected ? root.selectedText : root.foreground
                  opacity: 0.6
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.caption
                  elide: Text.ElideRight
                }
              }

              MouseArea {
                id: cellMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onPositionChanged: function(mouse) {
                  if (!root.hoverMoved(cellMouse, mouse)) return
                  root.selectedIndex = cell.index
                }
                onClicked: {
                  root.selectedIndex = cell.index
                  root.commit()
                }
              }
            }
          }

          Text {
            textFormat: Text.PlainText
            anchors.centerIn: parent
            width: parent.width
            visible: root.filteredItems.length === 0
            text: root.filterText ? strings.t("noMatches").arg(root.filterText) : strings.t("noWindows")
            color: root.foreground
            opacity: 0.7
            font.family: root.fontFamily
            font.pixelSize: Style.font.title
            horizontalAlignment: Text.AlignHCenter
            elide: Text.ElideRight
          }
        }
      }
    }
  }
}

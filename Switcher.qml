import Quickshell
import Quickshell.Io
import Quickshell.Hyprland
import Quickshell.Wayland
import QtQuick
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "Model.js" as Model

// Alt-Tab window switcher. Hyprland's ALT+TAB / ALT+SHIFT+TAB binds summon
// this overlay with {"step": 1|-1}; each further press steps the selection.
// Letting go of Alt (seen here, and by a release bind in bindings.lua that
// sends {"commit": true}) focuses the selected window. Typing filters and
// makes the list stay open until Enter, a click or Esc.
Item {
  id: root

  property string omarchyPath: Quickshell.env("OMARCHY_PATH")
  property var shell: null
  property var manifest: null

  property bool opened: false
  property bool loading: false
  property bool sticky: false       // typing or arrows: Alt release no longer commits
  property bool pendingCommit: false
  property string session: ""       // id of the Alt hold that opened the list
  property string orphanCommit: ""  // a commit that beat its step here
  property bool demo: false         // {"demo": true}: made-up windows, never switches
  property string backdrop: ""      // demo only: solid colour behind the card
  property int pendingStep: 0
  property string filterText: ""
  property int selectedIndex: 0
  property var items: []
  property var filteredItems: []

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
  property int visibleRows: Math.max(1, Math.min(9, filteredItems.length))
  property int cardWidth: Math.min(Style.space(680), panel.width - Style.gapsOut * 2)
  property int cardHeight: Math.min(panel.height - Style.gapsOut * 2,
    card.contentTopInset + card.contentBottomInset + headerHeight + contentSpacing + visibleRows * rowHeight)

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

    if (payload.demo === true) { root.openDemo(payload); return }

    if (payload.commit === true) {
      var current = !session || session === root.session
      if ((root.opened || root.loading) && current) {
        if (root.sticky) return
        if (root.loading) root.pendingCommit = true
        else root.commit()
      } else if (!root.opened && !root.loading) {
        root.orphanCommit = session
        root.hideFromShell()
      }
      return
    }

    var step = payload.step === -1 ? -1 : 1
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
  // "filter" (text), "index" (selected row), "backdrop" (#rrggbb behind the card).
  function openDemo(payload) {
    root.demo = true
    root.loading = false
    root.pendingCommit = false
    root.backdrop = typeof payload.backdrop === "string" && /^#[0-9a-f]{6}$/i.test(payload.backdrop) ? payload.backdrop : ""
    root.items = Model.demoItems()
    root.filterText = typeof payload.filter === "string" ? payload.filter.slice(0, 64) : ""
    root.sticky = root.filterText !== ""
    root.selectedIndex = 0
    root.rebuild()
    var index = typeof payload.index === "number" ? Math.floor(payload.index) : (root.filterText ? 0 : 1)
    root.selectedIndex = Math.max(0, Math.min(root.filteredItems.length - 1, index))
    root.opened = true
    Qt.callLater(function() { keyCatcher.forceActiveFocus() })
  }

  function close() {
    root.demo = false
    root.backdrop = ""
    root.opened = false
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
    root.items = Model.buildItems(raw)
    root.loading = false
    if (root.items.length === 0) { root.dismiss(); return }
    root.rebuild()
    var n = root.filteredItems.length
    // The focused window is first, so one step forward is the previous window.
    var start = root.pendingStep > 0 ? Math.min(1, n - 1) : n - 1
    var extra = root.pendingStep > 0 ? root.pendingStep - 1 : root.pendingStep + 1
    root.selectedIndex = ((start + extra) % n + n) % n
    root.pendingStep = 0
    if (root.pendingCommit) { root.pendingCommit = false; root.commit(); return }
    root.opened = true
    Qt.callLater(function() {
      keyCatcher.forceActiveFocus()
      list.positionViewAtIndex(root.selectedIndex, ListView.Contain)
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
    list.positionViewAtIndex(root.selectedIndex, ListView.Contain)
  }

  // --- Switching ----------------------------------------------------------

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
          if ((event.key === Qt.Key_Alt || event.key === Qt.Key_AltGr) && !event.isAutoRepeat && !root.sticky) {
            root.commit()
            event.accepted = true
          }
        }
        Keys.onPressed: function(event) {
          if (event.key === Qt.Key_Escape) {
            if (root.filterText) root.setFilter("")
            else root.dismiss()
          } else if (event.key === Qt.Key_Backtab || (event.key === Qt.Key_Tab && (event.modifiers & Qt.ShiftModifier))) {
            root.step(-1)
          } else if (event.key === Qt.Key_Tab) {
            root.step(1)
          } else if (event.key === Qt.Key_Up) {
            root.sticky = true
            root.step(-1)
          } else if (event.key === Qt.Key_Down) {
            root.sticky = true
            root.step(1)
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
        anchors.fill: parent
        anchors.topMargin: card.contentTopInset
        anchors.rightMargin: card.contentRightInset
        anchors.bottomMargin: card.contentBottomInset
        anchors.leftMargin: card.contentLeftInset
        spacing: root.contentSpacing

        Item {
          width: parent.width
          height: root.headerHeight

          Text {
            textFormat: Text.PlainText
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            text: root.filterText || strings.t("hint")
            color: root.foreground
            opacity: root.filterText ? 1 : 0.5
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
            model: root.filteredItems
            clip: true
            boundsBehavior: Flickable.StopAtBounds

            delegate: Rectangle {
              id: row
              required property int index
              required property var modelData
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
                sourceSize.width: root.iconSize * 2
                sourceSize.height: root.iconSize * 2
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
                text: root.placeFor(row.modelData)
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
                  if (!pointerGate.moved(rowMouse, mouse)) return
                  root.selectedIndex = row.index
                }
                onClicked: {
                  root.selectedIndex = row.index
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

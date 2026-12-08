import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// Bar icon with a card showing the last light reading and a button that takes a
// new one and sets the screens. The reading itself goes through the service, so
// it behaves exactly like the keybinding.
BarWidget {
  id: root
  moduleName: "io.github.ambarisch.cambient-brightness"
  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  property bool popupOpen: false
  property bool pending: false
  property var reading: null          // { status, level, at } or null
  property real now: Date.now()

  readonly property string statePath:
    (Quickshell.env("XDG_STATE_HOME") || Quickshell.env("HOME") + "/.local/state")
    + "/cambient-brightness/last.json"

  function close() { popupOpen = false }

  function refresh() {
    if (pending || !bar) return
    pending = true
    pendingTimeout.restart()
    bar.run("omarchy-shell cambient-brightness adjust")
  }

  function load(text) {
    var data = null
    try { data = JSON.parse(text) } catch (e) { return }
    if (!data || typeof data.at !== "number") return
    var fresh = pending && (!reading || data.at !== reading.at)
    reading = data
    now = Date.now()
    if (fresh) {
      pending = false
      // The "can't see" notification has buttons; get out of its way.
      if (data.status === "cant-see") close()
    }
  }

  function headline() {
    if (!reading) return strings.t("widget.none")
    if (reading.status === "ok") return Commons.I18n.formatNumber(Number(reading.level), 1)
    if (reading.status === "cant-see") return strings.t("widget.cantSee")
    if (reading.status === "busy") return strings.t("widget.busy")
    return strings.t("widget.error")
  }

  function age() {
    if (!reading) return ""
    var minutes = Math.max(0, Math.floor((now / 1000 - reading.at) / 60))
    if (minutes < 1) return strings.t("widget.justNow")
    if (minutes < 60) return strings.tn("widget.minutesAgo", minutes).arg(Commons.I18n.formatNumber(minutes))
    var hours = Math.floor(minutes / 60)
    return strings.tn("widget.hoursAgo", hours).arg(Commons.I18n.formatNumber(hours))
  }

  onPopupOpenChanged: if (popupOpen) { now = Date.now(); state.reload() }

  Commons.Translations { id: strings; directory: Qt.resolvedUrl("i18n") }

  FileView {
    id: state
    path: root.statePath
    watchChanges: true
    printErrors: false
    onFileChanged: reload()
    onLoaded: root.load(text())
  }

  // The file is replaced on each reading, which a watch can miss. Poll only
  // while someone is looking or waiting.
  Timer {
    interval: 500
    repeat: true
    running: root.popupOpen || root.pending
    onTriggered: { root.now = Date.now(); state.reload() }
  }

  Timer {
    id: pendingTimeout
    interval: 20000
    onTriggered: root.pending = false
  }

  WidgetButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    hasVisualContent: true
    labelVisible: false
    fixedWidth: root.vertical ? -1 : Style.bar.iconSlot
    fixedHeight: root.vertical ? Style.bar.iconSlot : -1
    tooltipText: strings.t("title")
    onPressed: root.popupOpen = !root.popupOpen

    CameraIcon {
      anchors.centerIn: parent
      width: Math.round(Style.bar.iconSize * 1.25)   // fine detail needs the room
      height: width
      color: button.foreground
      scale: button.pressScale
    }
  }

  PopupCard {
    id: popup
    anchorItem: root
    bar: root.bar
    owner: root
    open: root.popupOpen
    contentWidth: popup.fittedContentWidth(Style.space(260))
    contentHeight: popup.fittedContentHeight(column.implicitHeight)

    Column {
      id: column
      width: parent.width
      spacing: Style.space(8)

      Text {
        textFormat: Text.PlainText
        text: strings.t("widget.lastReading")
        color: Commons.Color.popups.text
        opacity: 0.7
        font.family: Style.font.family
        font.pixelSize: Style.font.body
      }

      Text {
        textFormat: Text.PlainText
        width: parent.width
        wrapMode: Text.WordWrap
        text: root.headline()
        color: Commons.Color.popups.text
        font.family: Style.font.family
        font.pixelSize: root.reading && root.reading.status === "ok" ? Style.font.body * 2 : Style.font.subtitle
        font.bold: true
      }

      Text {
        textFormat: Text.PlainText
        width: parent.width
        wrapMode: Text.WordWrap
        visible: root.reading !== null
        text: root.reading && root.reading.status === "ok"
          ? strings.t("widget.relative").arg(root.age()) : root.age()
        color: Commons.Color.popups.text
        opacity: 0.7
        font.family: Style.font.family
        font.pixelSize: Style.font.body
      }

      Button {
        text: strings.t(root.pending ? "reading" : "widget.refresh")
        iconText: "󰑐"
        iconSpinning: root.pending
        bordered: true
        foreground: Commons.Color.popups.text
        onClicked: root.refresh()
      }
    }
  }
}

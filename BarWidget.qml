import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// Bar icon with a card showing the last light reading, each screen's brightness
// curve, and buttons to adjust, remember and reset. Actions go through the
// service, so they behave exactly like the keybindings.
BarWidget {
  id: root
  moduleName: "io.github.ambarisch.cambient-brightness"
  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  property bool popupOpen: false
  property string pending: ""         // "adjust" or "remember" while reading
  property bool confirmingReset: false
  property var curves: null           // output of "cambient-brightness curve"
  property string savedPoints: ""
  property var reading: null          // { status, level, at } or null
  property real now: Date.now()

  readonly property string statePath:
    (Quickshell.env("XDG_STATE_HOME") || Quickshell.env("HOME") + "/.local/state")
    + "/cambient-brightness/last.json"
  readonly property string pointsPath:
    (Quickshell.env("XDG_CONFIG_HOME") || Quickshell.env("HOME") + "/.config")
    + "/cambient-brightness/points.json"
  readonly property string cli: decodeURIComponent(
    Qt.resolvedUrl("bin/cambient-brightness").toString().replace(/^file:\/\//, ""))

  function close() { popupOpen = false }

  function read(action) {
    if (pending !== "" || !bar) return
    confirmingReset = false
    pending = action
    pendingTimeout.restart()
    bar.run("omarchy-shell cambient-brightness " + action)
  }

  function reset() {
    confirmingReset = false
    if (bar) bar.run("omarchy-shell cambient-brightness reset")
  }

  function loadCurves(text) {
    var data = null
    try { data = JSON.parse(text) } catch (e) { return }
    if (data && data.result === "curve") curves = data
  }

  // Where the last reading falls on the chart, counted in checkpoints.
  function marker() {
    if (!reading || reading.status !== "ok") return -1
    return Math.max(0, Math.min(10, Math.log(Math.max(reading.level, 0.1)) / Math.LN2))
  }

  function load(text) {
    var data = null
    try { data = JSON.parse(text) } catch (e) { return }
    if (!data || typeof data.at !== "number") return
    var fresh = pending !== "" && (!reading || data.at !== reading.at)
    reading = data
    now = Date.now()
    if (fresh) {
      // The "can't see" notification has buttons; get out of its way.
      if (data.status === "cant-see" && pending === "adjust") close()
      pending = ""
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

  onPopupOpenChanged: {
    confirmingReset = false
    if (!popupOpen) return
    now = Date.now()
    state.reload()
    memory.reload()
    curveJob.running = true
  }

  Commons.Translations { id: strings; directory: Qt.resolvedUrl("i18n") }

  FileView {
    id: state
    path: root.statePath
    watchChanges: true
    printErrors: false
    onFileChanged: reload()
    onLoaded: root.load(text())
  }

  FileView {
    id: memory
    path: root.pointsPath
    printErrors: false
    onLoaded: {
      if (text() === root.savedPoints) return
      root.savedPoints = text()
      if (root.popupOpen) curveJob.running = true
    }
  }

  Process {
    id: curveJob
    command: [root.cli, "curve"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: root.loadCurves(String(text).trim())
    }
  }

  // The file is replaced on each reading, which a watch can miss. Poll only
  // while someone is looking or waiting.
  Timer {
    interval: 500
    repeat: true
    running: root.popupOpen || root.pending !== ""
    onTriggered: { root.now = Date.now(); state.reload(); memory.reload() }
  }

  Timer {
    id: pendingTimeout
    interval: 20000
    onTriggered: root.pending = ""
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
    contentWidth: popup.fittedContentWidth(Style.space(320))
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

      Repeater {
        model: root.curves ? root.curves.screens : []

        Column {
          required property var modelData
          width: column.width
          spacing: Style.space(4)

          Text {
            textFormat: Text.PlainText
            text: modelData.name
            color: Commons.Color.popups.text
            font.family: Style.font.family
            font.pixelSize: Style.font.body
            font.bold: true
          }

          CurveChart {
            width: parent.width
            height: Style.space(96)
            builtin: root.curves.builtin
            values: modelData.curve
            remembered: modelData.remembered
            checkpoints: root.curves.checkpoints
            marker: root.marker()
            foreground: Commons.Color.popups.text
            accent: Commons.Color.accent
          }
        }
      }

      Text {
        textFormat: Text.PlainText
        width: parent.width
        wrapMode: Text.WordWrap
        visible: root.curves !== null
        text: strings.t("widget.chart.axes") + "\n"
          + "── " + strings.t("widget.chart.yours") + "   " + "- - " + strings.t("widget.chart.builtin")
        color: Commons.Color.popups.text
        opacity: 0.6
        font.family: Style.font.family
        font.pixelSize: Style.font.caption
      }

      Row {
        spacing: Style.space(8)

        Button {
          text: strings.t(root.pending === "adjust" ? "reading" : "widget.refresh")
          iconText: "󰑐"
          iconSpinning: root.pending === "adjust"
          bordered: true
          foreground: Commons.Color.popups.text
          onClicked: root.read("adjust")
        }

        Button {
          text: strings.t(root.pending === "remember" ? "reading" : "widget.remember")
          iconText: "󰆓"
          tooltipText: strings.t("widget.remember.tooltip")
          bordered: true
          foreground: Commons.Color.popups.text
          onClicked: root.read("remember")
        }
      }

      Button {
        visible: !root.confirmingReset
        text: strings.t("widget.reset")
        bordered: true
        foreground: Commons.Color.popups.text
        onClicked: root.confirmingReset = true
      }

      Text {
        textFormat: Text.PlainText
        visible: root.confirmingReset
        width: parent.width
        wrapMode: Text.WordWrap
        text: strings.t("widget.reset.ask")
        color: Commons.Color.popups.text
        font.family: Style.font.family
        font.pixelSize: Style.font.body
      }

      Row {
        visible: root.confirmingReset
        spacing: Style.space(8)

        Button {
          text: strings.t("widget.reset.confirm")
          bordered: true
          foreground: Commons.Color.popups.text
          onClicked: root.reset()
        }

        Button {
          text: strings.t("action.cancel")
          bordered: true
          foreground: Commons.Color.popups.text
          onClicked: root.confirmingReset = false
        }
      }
    }
  }
}

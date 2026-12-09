import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// Bar icon with a card: the last light reading, then for each screen a brightness
// slider, remember and reset, and its curve. Readings and memory go through the
// service, so they behave exactly like the keybindings.
BarWidget {
  id: root
  moduleName: "io.github.ambarisch.cambient-brightness"
  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  property bool popupOpen: false
  property string pending: ""         // "adjust" or "remember" while reading
  property string pendingScreen: ""
  property string confirmingReset: "" // screen being asked about
  property var reading: null          // { status, level, at } or null
  property var curves: null           // output of "cambient-brightness curve"
  property var levels: ({})           // screen name -> percent, null if fixed
  property var queued: ({})           // screen name -> percent still to be set
  property int changes: 0             // bumps on every slider change
  property int changesAtRead: 0
  property string savedPoints: ""
  property string notice: ""          // shown in the card: notifications sit under it
  property string noticeText: ""      // kept while the notice fades out
  property string askDark: ""         // "adjust" or "remember" after the camera couldn't see
  property string askScreen: ""
  property real now: Date.now()

  readonly property int heroSize: Math.round(Style.font.display * 1.4)
  readonly property bool applying: setJob.running || debounce.running || Object.keys(queued).length > 0

  readonly property string statePath:
    (Quickshell.env("XDG_STATE_HOME") || Quickshell.env("HOME") + "/.local/state")
    + "/cambient-brightness/last.json"
  readonly property string pointsPath:
    (Quickshell.env("XDG_CONFIG_HOME") || Quickshell.env("HOME") + "/.config")
    + "/cambient-brightness/points.json"
  readonly property string cli: decodeURIComponent(
    Qt.resolvedUrl("bin/cambient-brightness").toString().replace(/^file:\/\//, ""))

  function close() { popupOpen = false }

  // The card runs the tool itself and shows the outcome itself: notifications
  // are drawn under the card. Screen names go as separate arguments, never
  // through a shell; the tool takes its own lock, so keys and card cannot clash.
  function run(action, screen) {
    var command = [root.cli, action]
    if (screen) command.push(screen)
    var job = tool.createObject(root, { command: command, action: action, screen: screen || "" })
    job.running = true
  }

  Component {
    id: tool
    Process {
      id: call
      property string action: ""
      property string screen: ""
      stdout: StdioCollector {
        waitForEnd: true
        onStreamFinished: {
          root.finished(call.action, call.screen, String(text).trim())
          call.destroy()
        }
      }
    }
  }

  function summary(screens, kept) {
    var parts = (screens || []).map(s => shown(s) + " " + Number(s.percent) + "%")
    parts = parts.concat((kept || []).map(s => strings.t("kept").arg(shown(s))))
    return parts.join(" · ")
  }

  function finished(action, screen, output) {
    pending = ""
    var data
    try { data = JSON.parse(output) } catch (e) { data = { result: "error" } }
    if (data.result === "adjusted") { say(summary(data.screens, data.kept)); levelsSoon.restart() }
    else if (data.result === "remembered")
      say(strings.t(data.dark ? "remembered.dark" : "remembered").arg(summary(data.screens)))
    else if (data.result === "cant-see") { askDark = action; askScreen = screen }   // covered, or dark?
    else if (data.result === "reset") say(strings.t("reset.screen").arg(shown(data)))
    else if (data.result === "busy") say(strings.t("busy"))
    else if (data.result === "running") say(strings.t("running"))
    else say(strings.t("error"))
  }

  function read(action, screen) {
    if (pending !== "") return
    confirmingReset = ""
    pending = action
    pendingScreen = screen
    pendingTimeout.restart()
    askDark = ""
    run(action, screen)
  }

  // The answer to "covered, or dark?" from inside the card.
  function answerDark(yes) {
    var action = askDark, screen = askScreen
    askDark = ""
    if (!yes) return
    if (action === "remember") run("remember-dark", screen)
    else run("dark", "")
  }

  function shown(screen) {
    return screen.builtIn ? strings.t("builtIn") : (screen.label || screen.name)
  }

  function labelOf(name) {
    var screens = curves ? curves.screens : []
    for (var i = 0; i < screens.length; i++)
      if (screens[i].name === name) return shown(screens[i])
    return name
  }

  function say(text) {
    notice = text
    noticeText = text
    noticeTimer.restart()
  }

  function reset(screen) {
    confirmingReset = ""
    run("reset", screen)
  }

  function showLevel(name, percent) {
    var next = Object.assign({}, levels)
    next[name] = Math.max(1, Math.min(100, Math.round(percent)))
    levels = next
    changes++
    var waiting = Object.assign({}, queued)
    waiting[name] = next[name]
    queued = waiting
  }

  // One change at a time; whatever arrives meanwhile is collapsed to the latest.
  function applyNext() {
    var names = Object.keys(queued)
    if (setJob.running || names.length === 0) return
    var name = names[0]
    var waiting = Object.assign({}, queued)
    var percent = waiting[name]
    delete waiting[name]
    queued = waiting
    setJob.command = ["omarchy-brightness-display", "--no-osd", "--monitor", name, percent + "%"]
    setJob.running = true
  }

  function readLevels() {
    if (!popupOpen || applying || levelsJob.running) return
    changesAtRead = changes
    levelsJob.running = true
  }

  function loadLevels(text) {
    var data = null
    try { data = JSON.parse(text) } catch (e) { return }
    // A reading that started before a slider moved is already out of date.
    if (data && data.result === "levels" && changes === changesAtRead && !applying)
      levels = data.levels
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
    reading = data
    now = Date.now()
  }

  function age() {
    if (!reading) return ""
    var minutes = Math.max(0, Math.floor((now / 1000 - reading.at) / 60))
    if (minutes < 1) return strings.t("widget.justNow")
    if (minutes < 60) return strings.tn("widget.minutesAgo", minutes).arg(Commons.I18n.formatNumber(minutes))
    var hours = Math.floor(minutes / 60)
    return strings.tn("widget.hoursAgo", hours).arg(Commons.I18n.formatNumber(hours))
  }

  function subtitle() {
    if (!reading) return strings.t("widget.none")
    if (reading.status === "ok") return strings.t("widget.relative").arg(age())
    var key = reading.status === "cant-see" ? "widget.cantSee"
      : reading.status === "busy" ? "widget.busy" : "widget.error"
    return strings.t("widget.statusAge").arg(strings.t(key)).arg(age())
  }

  onPopupOpenChanged: {
    confirmingReset = ""
    askDark = ""
    if (!popupOpen) return
    now = Date.now()
    state.reload()
    memory.reload()
    curveJob.running = true
    readLevels()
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

  Process {
    id: levelsJob
    command: [root.cli, "levels"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: root.loadLevels(String(text).trim())
    }
  }

  Process {
    id: setJob
    onRunningChanged: if (!running) root.applyNext()
  }

  Timer {
    id: debounce
    interval: 180
    onTriggered: root.applyNext()
  }

  // The file is replaced on each reading, which a watch can miss. Poll only
  // while someone is looking or waiting.
  Timer {
    interval: 500
    repeat: true
    running: root.popupOpen || root.pending !== ""
    onTriggered: { root.now = Date.now(); state.reload(); memory.reload() }
  }

  // Brightness can also change from the keyboard while the card is open.
  Timer {
    interval: 5000
    repeat: true
    running: root.popupOpen
    onTriggered: {
      root.readLevels()
      if (!curveJob.running) curveJob.running = true
    }
  }

  Timer {
    id: levelsSoon
    interval: 1500
    onTriggered: root.readLevels()
  }

  Timer {
    id: noticeTimer
    interval: 5000
    onTriggered: root.notice = ""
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
    contentWidth: popup.fittedContentWidth(Style.space(400))
    contentHeight: popup.fittedContentHeight(column.implicitHeight)

    Column {
      id: column
      width: parent.width
      spacing: Style.space(10)

      PanelHero {
        width: parent.width
        title: strings.t("title")
        meta: root.pending === "adjust" ? strings.t("reading") : root.subtitle()
        foreground: Commons.Color.popups.text
        iconComponent: Component {
          CameraIcon {
            width: root.heroSize
            height: width
            color: Commons.Color.popups.text
          }
        }
        // The light level, with the button that takes a new one beside it.
        trailingControl: Component {
          Row {
            spacing: Style.space(8)

            Text {
              textFormat: Text.PlainText
              anchors.verticalCenter: parent.verticalCenter
              text: root.reading && root.reading.status === "ok"
                ? Commons.I18n.formatNumber(Number(root.reading.level), root.reading.level < 100 ? 1 : 0) : "—"
              color: Commons.Color.popups.text
              font.family: Style.font.family
              font.pixelSize: Math.round(root.heroSize * 0.5)
              font.bold: true
            }

            Button {
              anchors.verticalCenter: parent.verticalCenter
              iconText: "󰑐"
              iconSpinning: root.pending === "adjust"
              tooltipText: strings.t("widget.refresh")
              bordered: true
              foreground: Commons.Color.popups.text
              onClicked: root.read("adjust", "")
            }
          }
        }
      }

      Column {
        visible: root.askDark !== ""
        width: parent.width
        spacing: Style.space(6)

        Text {
          textFormat: Text.PlainText
          width: parent.width
          wrapMode: Text.WordWrap
          text: root.askDark === "remember"
            ? strings.t("widget.cantSee.remember").arg(root.labelOf(root.askScreen)) : strings.t("cantSee")
          color: Commons.Color.popups.text
          font.family: Style.font.family
          font.pixelSize: Style.font.body
        }

        Row {
          spacing: Style.space(8)

          Button {
            text: strings.t(root.askDark === "remember" ? "action.saveDark" : "action.dark")
            bordered: true
            foreground: Commons.Color.popups.text
            onClicked: root.answerDark(true)
          }

          Button {
            text: strings.t("action.cancel")
            bordered: true
            foreground: Commons.Color.popups.text
            onClicked: root.answerDark(false)
          }
        }
      }

      Repeater {
        model: root.curves ? root.curves.screens : []

        Column {
          id: screen
          required property var modelData
          readonly property string name: modelData.name
          readonly property var level: root.levels[name]   // undefined until read
          width: column.width
          spacing: Style.space(6)

          PanelSeparator { width: parent.width; foreground: Commons.Color.popups.text }

          Text {
            textFormat: Text.PlainText
            text: root.shown(screen.modelData)
            color: Commons.Color.popups.text
            font.family: Style.font.family
            font.pixelSize: Style.font.body
            font.bold: true
          }

          Row {
            id: controls
            width: parent.width
            spacing: Style.space(8)
            readonly property real middle: width - percent.width - keep.width - forget.width - spacing * 3

            PanelSlider {
              visible: screen.level !== null
              enabled: screen.level !== undefined
              width: controls.middle
              anchors.verticalCenter: parent.verticalCenter
              bar: root.bar
              minimum: 1
              maximum: 100
              step: 1
              integer: true
              value: screen.level > 0 ? screen.level : 1
              onMoved: function(v) { root.showLevel(screen.name, v); debounce.restart() }
              onReleased: function(v) {
                debounce.stop()
                root.showLevel(screen.name, v)
                root.applyNext()
              }
            }

            Text {
              textFormat: Text.PlainText
              visible: screen.level === null
              width: controls.middle
              anchors.verticalCenter: parent.verticalCenter
              elide: Text.ElideRight
              text: strings.t("widget.noControl")
              color: Commons.Color.popups.text
              opacity: 0.6
              font.family: Style.font.family
              font.pixelSize: Style.font.caption
            }

            Text {
              id: percent
              textFormat: Text.PlainText
              width: Style.space(36)
              anchors.verticalCenter: parent.verticalCenter
              horizontalAlignment: Text.AlignRight
              text: screen.level > 0 ? screen.level + "%" : "…"
              opacity: screen.level === null ? 0 : 1
              color: Commons.Color.popups.text
              font.family: Style.font.family
              font.pixelSize: Style.font.body
            }

            PanelActionButton {
              id: keep
              anchors.verticalCenter: parent.verticalCenter
              iconText: "󰆓"
              tooltipText: strings.t("widget.remember.tooltip")
              bordered: true
              foreground: Commons.Color.popups.text
              // Wait for a slider change to land, so what is saved is what shows.
              enabled: screen.level > 0 && root.pending === "" && !root.applying
              onClicked: root.read("remember", screen.name)
            }

            PanelActionButton {
              id: forget
              anchors.verticalCenter: parent.verticalCenter
              iconText: "󰩺"
              tooltipText: strings.t("widget.reset.tooltip")
              bordered: true
              foreground: Commons.Color.popups.text
              enabled: screen.modelData.hasMemory === true && root.pending === ""
              onClicked: root.confirmingReset = screen.name
            }
          }

          Text {
            textFormat: Text.PlainText
            visible: root.pending === "remember" && root.pendingScreen === screen.name
            text: strings.t("reading")
            color: Commons.Color.popups.text
            opacity: 0.7
            font.family: Style.font.family
            font.pixelSize: Style.font.caption
          }

          Text {
            textFormat: Text.PlainText
            visible: root.confirmingReset === screen.name
            width: parent.width
            wrapMode: Text.WordWrap
            text: strings.t("widget.reset.ask")
            color: Commons.Color.popups.text
            font.family: Style.font.family
            font.pixelSize: Style.font.body
          }

          Row {
            visible: root.confirmingReset === screen.name
            spacing: Style.space(8)

            Button {
              text: strings.t("widget.reset.confirm")
              bordered: true
              foreground: Commons.Color.popups.text
              onClicked: root.reset(screen.name)
            }

            Button {
              text: strings.t("action.cancel")
              bordered: true
              foreground: Commons.Color.popups.text
              onClicked: root.confirmingReset = ""
            }
          }

          CurveChart {
            width: parent.width
            height: Style.space(96)
            builtin: root.curves.builtin
            values: screen.modelData.curve
            remembered: screen.modelData.remembered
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
    }

    // A notice drawn over the card, the way a notification is, so that nothing
    // below it moves.
    BorderSurface {
      id: toast
      readonly property bool shown: root.notice !== ""
      z: 10
      anchors.left: parent.left
      anchors.right: parent.right
      anchors.bottom: parent.bottom
      anchors.leftMargin: Style.space(4)
      anchors.rightMargin: Style.space(4)
      anchors.bottomMargin: Style.space(4)
      implicitHeight: toastRow.implicitHeight + Style.space(10) * 2
      height: implicitHeight
      radius: Style.cornerRadius
      color: Commons.Color.notifications.background
      borderSpec: Border.surfaceSpec("notifications", "border", Commons.Color.notifications.border,
                                     Math.max(1, Style.space(2)))
      opacity: shown ? 1 : 0
      scale: shown ? 1 : 0.97
      visible: opacity > 0

      Behavior on opacity { NumberAnimation { duration: Style.duration(toast.shown ? 180 : 120); easing.type: Easing.OutCubic } }
      Behavior on scale {
        NumberAnimation { duration: Style.duration(180); easing.type: Easing.Bezier; easing.bezierCurve: Style.easeOut }
      }

      MouseArea { anchors.fill: parent; onClicked: root.notice = "" }

      Row {
        id: toastRow
        x: Style.space(12)
        width: parent.width - Style.space(12) * 2
        anchors.verticalCenter: parent.verticalCenter
        spacing: Style.space(12)

        Text {
          textFormat: Text.PlainText
          anchors.verticalCenter: parent.verticalCenter
          text: "󰃠"
          color: Commons.Color.notifications.text
          font.family: Style.font.family
          font.pixelSize: Style.font.displayLarge
        }

        Column {
          width: parent.width - x - Style.space(12)
          anchors.verticalCenter: parent.verticalCenter
          spacing: Style.space(3)

          Text {
            textFormat: Text.PlainText
            width: parent.width
            elide: Text.ElideRight
            text: strings.t("title")
            color: Commons.Color.notifications.text
            font.family: Style.font.family
            font.pixelSize: Style.font.title
            font.bold: true
          }

          Text {
            textFormat: Text.PlainText
            width: parent.width
            wrapMode: Text.WordWrap
            text: root.noticeText
            color: Qt.darker(Commons.Color.notifications.text, 1.15)
            font.family: Style.font.family
            font.pixelSize: Style.font.body
          }
        }
      }
    }
  }
}

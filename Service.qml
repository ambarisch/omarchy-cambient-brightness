import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons

// Runs bin/cambient-brightness on request and tells the user what happened.
// Nothing runs, and the camera stays off, until a key press arrives over IPC.
Item {
  id: root

  property var shell: null
  property var manifest: null

  readonly property string cli: decodeURIComponent(
    Qt.resolvedUrl("bin/cambient-brightness").toString().replace(/^file:\/\//, ""))

  Translations { id: strings; directory: Qt.resolvedUrl("i18n") }

  // fromCard: the bar card asked, and shows the outcome itself, since
  // notifications are drawn under it.
  function start(action, monitor, fromCard) {
    // A second key press of the same kind is ignored; anything else is told why.
    if (job.running) {
      if (!fromCard && action + " " + (monitor || "") !== job.action) notify(strings.t("running"))
      return "running"
    }
    job.action = action + " " + (monitor || "")
    job.fromCard = fromCard === true
    job.command = monitor ? [root.cli, action, monitor] : [root.cli, action]
    job.running = true
    if (action === "adjust" || action === "remember")
      Quickshell.execDetached(["omarchy-osd", "-i", "brightness", "-m", strings.t("reading"), "-d", "5000"])
    return "started"
  }

  // The built-in panel is named here so it follows the language.
  function shown(screen) {
    return screen.builtIn ? strings.t("builtIn") : (screen.label || screen.name)
  }

  function summary(screens, kept) {
    var parts = (screens || []).map(s => shown(s) + " " + Number(s.percent) + "%")
    parts = parts.concat((kept || []).map(s => strings.t("kept").arg(shown(s))))
    return parts.join(" · ")
  }

  function osd(text) {
    Quickshell.execDetached(["omarchy-osd", "-i", "brightness", "-m", text, "-d", "2500"])
  }

  function notify(body) {
    Quickshell.execDetached(["omarchy-notification-send", "-g", "󰃠", strings.t("title"), body])
  }

  // Only the user knows whether the lens is covered or the room is dark.
  function askAboutDark(data) {
    if (data.remember) {
      var call = data.monitor ? ["rememberDarkScreen", data.monitor] : ["rememberDark"]
      Quickshell.execDetached(["omarchy-notification-send", "-g", "󰃠", "-u", "normal", "-t", "30000",
        strings.t("title"), strings.t("cantSee.remember"),
        "--action", strings.t("action.saveDark"), "omarchy-shell", "cambient-brightness"].concat(call)
        .concat(["--action", strings.t("action.cancel"), "true"]))
      return
    }
    Quickshell.execDetached(["omarchy-notification-send", "-g", "󰃠", "-u", "normal", "-t", "30000",
      strings.t("title"), strings.t("cantSee"),
      "--action", strings.t("action.dark"), "omarchy-shell", "cambient-brightness", "dark",
      "--action", strings.t("action.cancel"), "true"])
  }

  function report(output) {
    var data
    try { data = JSON.parse(output) } catch (e) { data = { result: "error" } }

    if (data.result === "adjusted") osd(summary(data.screens, data.kept))
    else if (data.result === "remembered")
      notify(strings.t(data.dark ? "remembered.dark" : "remembered").arg(summary(data.screens)))
    else if (data.result === "cant-see") { if (!job.fromCard) askAboutDark(data) }
    else if (data.result === "reset")
      notify(data.screen ? strings.t("reset.screen").arg(shown(data)) : strings.t("reset.done"))
    else if (data.result === "busy") { if (!job.fromCard) notify(strings.t("busy")) }
    else if (data.result === "running") notify(strings.t("running"))
    else {
      if (data.message) console.warn("cambient-brightness: " + data.message)
      notify(strings.t("error"))
    }
  }

  Process {
    id: job
    property string action: ""
    property bool fromCard: false
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: root.report(String(text).trim())
    }
  }

  IpcHandler {
    target: "cambient-brightness"

    function adjust(): string { return root.start("adjust") }
    function remember(): string { return root.start("remember") }
    function dark(): string { return root.start("dark") }
    function reset(): string { return root.start("reset") }
    function rememberScreen(name: string): string { return root.start("remember", name) }
    function resetScreen(name: string): string { return root.start("reset", name) }
    function rememberDark(): string { return root.start("remember-dark") }
    function rememberDarkScreen(name: string): string { return root.start("remember-dark", name) }

    // For the bar card.
    function cardAdjust(): string { return root.start("adjust", "", true) }
    function cardDark(): string { return root.start("dark", "", true) }
    function cardRemember(name: string): string { return root.start("remember", name, true) }
    function cardRememberDark(name: string): string { return root.start("remember-dark", name, true) }
    function cardReset(name: string): string { return root.start("reset", name, true) }
  }
}

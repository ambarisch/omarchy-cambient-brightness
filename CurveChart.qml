import QtQuick
import qs.Commons

// One screen's brightness against light level. The built-in curve is dashed, the
// user's is solid with a dot on each remembered checkpoint, and an upright line
// marks the last reading. The checkpoints double, so they are evenly spaced here.
Item {
  id: chart

  property var builtin: []
  property var values: []
  property var remembered: []
  property var checkpoints: []
  property real marker: -1            // in checkpoints; below 0 hides it
  property color foreground: "white"
  property color accent: "white"

  readonly property real leftRoom: Style.space(28)
  readonly property real bottomRoom: Style.space(16)
  readonly property real pad: Style.space(4)
  readonly property real plotWidth: width - leftRoom - pad
  readonly property real plotHeight: height - bottomRoom - pad

  function px(index) { return leftRoom + plotWidth * index / 10 }
  function py(percent) { return pad + plotHeight * (1 - percent / 100) }

  onValuesChanged: canvas.requestPaint()
  onRememberedChanged: canvas.requestPaint()
  onMarkerChanged: canvas.requestPaint()
  onForegroundChanged: canvas.requestPaint()
  onAccentChanged: canvas.requestPaint()

  Canvas {
    id: canvas
    anchors.fill: parent
    onWidthChanged: requestPaint()
    onHeightChanged: requestPaint()

    function line(ctx, x0, y0, x1, y1) {
      ctx.beginPath()
      ctx.moveTo(x0, y0)
      ctx.lineTo(x1, y1)
      ctx.stroke()
    }

    function dashed(ctx, x0, y0, x1, y1) {
      var length = Math.hypot(x1 - x0, y1 - y0)
      for (var d = 0; d < length; d += 6) {
        var a = d / length, b = Math.min(d + 3, length) / length
        line(ctx, x0 + (x1 - x0) * a, y0 + (y1 - y0) * a, x0 + (x1 - x0) * b, y0 + (y1 - y0) * b)
      }
    }

    onPaint: {
      var ctx = getContext("2d")
      ctx.reset()
      if (chart.values.length < 2) return

      // Gridlines at 0, 50 and 100 percent.
      ctx.strokeStyle = chart.foreground
      ctx.lineWidth = 1
      ctx.globalAlpha = 0.15
      var grid = [0, 50, 100]
      for (var g = 0; g < grid.length; g++)
        line(ctx, chart.px(0), chart.py(grid[g]), chart.px(10), chart.py(grid[g]))

      if (chart.marker >= 0) {
        ctx.globalAlpha = 0.5
        line(ctx, chart.px(chart.marker), chart.py(0), chart.px(chart.marker), chart.py(100))
      }

      ctx.globalAlpha = 0.55
      for (var i = 1; i < chart.builtin.length; i++)
        dashed(ctx, chart.px(i - 1), chart.py(chart.builtin[i - 1]), chart.px(i), chart.py(chart.builtin[i]))

      ctx.globalAlpha = 1
      ctx.strokeStyle = chart.accent
      ctx.fillStyle = chart.accent
      ctx.lineWidth = 2
      ctx.lineJoin = "round"
      ctx.beginPath()
      ctx.moveTo(chart.px(0), chart.py(chart.values[0]))
      for (var j = 1; j < chart.values.length; j++)
        ctx.lineTo(chart.px(j), chart.py(chart.values[j]))
      ctx.stroke()

      for (var k = 0; k < chart.remembered.length; k++) {
        var at = chart.remembered[k]
        ctx.beginPath()
        ctx.arc(chart.px(at), chart.py(chart.values[at]), 3.5, 0, 2 * Math.PI)
        ctx.fill()
      }
    }
  }

  Repeater {
    model: [0, 50, 100]
    Text {
      required property int modelData
      textFormat: Text.PlainText
      text: modelData
      x: chart.leftRoom - width - Style.space(6)
      y: chart.py(modelData) - height / 2
      color: chart.foreground
      opacity: 0.6
      font.family: Style.font.family
      font.pixelSize: Style.font.caption
    }
  }

  Repeater {
    model: [0, 2, 4, 6, 8, 10]
    Text {
      required property int modelData
      textFormat: Text.PlainText
      text: chart.checkpoints.length > modelData ? chart.checkpoints[modelData] : ""
      x: Math.min(chart.width - width, chart.px(modelData) - width / 2)
      y: chart.height - height
      color: chart.foreground
      opacity: 0.6
      font.family: Style.font.family
      font.pixelSize: Style.font.caption
    }
  }
}

import QtQuick

// A camera whose lens gives off light, drawn so it takes any theme colour and
// stays sharp at any size. Coordinates are on a 1024px square. Lines are heavier
// and rays fewer than in large artwork, so they stay apart on the bar.
Canvas {
  id: icon

  property color color: "white"

  onColorChanged: requestPaint()
  onWidthChanged: requestPaint()
  onHeightChanged: requestPaint()

  onPaint: {
    var ctx = getContext("2d")
    var scale = Math.min(width, height) / 660
    ctx.reset()
    ctx.translate(width / 2, height / 2)
    ctx.scale(scale, scale)
    ctx.translate(-512, -515)   // centre of the drawing
    ctx.strokeStyle = icon.color
    ctx.fillStyle = icon.color
    ctx.lineCap = "round"
    ctx.lineJoin = "round"
    ctx.lineWidth = 48

    // Body, left open where the lens sits.
    ctx.beginPath()
    ctx.moveTo(349, 512)
    ctx.lineTo(218, 512)
    ctx.lineTo(218, 340)
    ctx.quadraticCurveTo(218, 218, 340, 218)
    ctx.lineTo(684, 218)
    ctx.quadraticCurveTo(806, 218, 806, 340)
    ctx.lineTo(806, 512)
    ctx.lineTo(675, 512)
    ctx.stroke()

    // Indicator dot.
    ctx.beginPath()
    ctx.arc(692, 328, 38, 0, 2 * Math.PI)
    ctx.fill()

    // Lens and its glint.
    ctx.beginPath()
    ctx.arc(512, 512, 163, 0, 2 * Math.PI)
    ctx.stroke()
    ctx.beginPath()
    ctx.arc(512, 512, 82, Math.PI, 1.5 * Math.PI)
    ctx.stroke()

    // Rays below the lens.
    ctx.beginPath()
    for (var degrees = 20; degrees <= 160; degrees += 35) {
      var a = degrees * Math.PI / 180
      ctx.moveTo(512 + 236 * Math.cos(a), 512 + 236 * Math.sin(a))
      ctx.lineTo(512 + 304 * Math.cos(a), 512 + 304 * Math.sin(a))
    }
    ctx.stroke()
  }
}

import QtQuick

Canvas {
    id: grid
    property int pitch: 16
    onPitchChanged: requestPaint()
    onWidthChanged: requestPaint()
    onHeightChanged: requestPaint()
    onPaint: {
        const ctx = getContext("2d")
        ctx.clearRect(0, 0, width, height)
        for (let level = 0; level < 2; ++level) {
            const step = level === 0 ? pitch : 4 * pitch
            ctx.beginPath()
            ctx.strokeStyle = level === 0 ? "rgba(181,214,243,0.08)" : "rgba(181,214,243,0.14)"
            ctx.lineWidth = 1
            for (let x = 0.5; x < width; x += step) { ctx.moveTo(x, 0); ctx.lineTo(x, height) }
            for (let y = 0.5; y < height; y += step) { ctx.moveTo(0, y); ctx.lineTo(width, y) }
            ctx.stroke()
        }
    }
}

import QtQuick

Canvas {
    id: grid
    required property color ink
    onInkChanged: requestPaint()
    onPaint: {
        const ctx = getContext("2d")
        ctx.clearRect(0,0,width,height)
        ctx.fillStyle = ink
        for (let y=5; y<height; y+=20)
            for (let x=5; x<width; x+=20) ctx.fillRect(x,y,1.5,1.5)
    }
}

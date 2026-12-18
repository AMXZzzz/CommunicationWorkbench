import QtQuick

// Outline icons share a 24-unit grid so the workbench reads consistently at every density.
Canvas {
    id: icon
    property string name: ""
    property color color: "#65758A"
    property real size: 18
    readonly property real screenScale: Screen.devicePixelRatio
    implicitWidth: size
    implicitHeight: size
    onNameChanged: requestPaint()
    onColorChanged: requestPaint()
    onWidthChanged: requestPaint()
    onHeightChanged: requestPaint()
    onScreenScaleChanged: requestPaint()

    onPaint: {
        const ctx = getContext("2d")
        ctx.reset()
        ctx.scale(width / 24, height / 24)
        ctx.strokeStyle = color
        ctx.fillStyle = color
        ctx.lineWidth = 1.65
        ctx.lineCap = "round"
        ctx.lineJoin = "round"
        function path(points, close) {
            ctx.beginPath()
            ctx.moveTo(points[0], points[1])
            for (let i = 2; i < points.length; i += 2)
                ctx.lineTo(points[i], points[i + 1])
            if (close) ctx.closePath()
            ctx.stroke()
        }
        function box(x, y, w, h, r) {
            ctx.beginPath()
            ctx.roundedRect(x, y, w, h, r, r)
            ctx.stroke()
        }
        function circ(x, y, r) {
            ctx.beginPath()
            ctx.arc(x, y, r, 0, Math.PI * 2)
            ctx.stroke()
        }
        switch (name) {
        case "person":
            circ(12,7.5,4)
            ctx.beginPath()
            ctx.moveTo(4,21)
            ctx.bezierCurveTo(4,12,20,12,20,21)
            ctx.stroke()
            break
        case "brand":
            ctx.lineWidth = 2.0
            path([2,13,6,13,9,5,14,20,17.5,10,22,10]); break
        case "topology":
            circ(5,12,2.5); circ(19,6,2.5); circ(19,18,2.5)
            path([7.5,11.2,16.5,7]); path([7.5,12.8,16.5,17]); break
        case "variables": case "sliders":
            path([4,6,8,6]); path([13,6,20,6]); circ(10.5,6,2.3)
            path([4,12,13,12]); path([18,12,20,12]); circ(15.5,12,2.3)
            path([4,18,6,18]); path([11,18,20,18]); circ(8.5,18,2.3); break
        case "devices": case "plc": case "chip":
            box(4,4,16,7,1.6); box(4,14,16,6,1.5); path([7,7.5,8,7.5]); path([7,17,8,17]); path([15,7.5,17,7.5]); path([15,17,17,17]); break
        case "templates": case "layers":
            path([12,3,22,8,12,13,2,8],true); path([3,12,12,16.5,21,12]); path([3,16,12,20.5,21,16]); break
        case "mes": case "monitor":
            box(2.5,4,19,13,2); path([8,20,16,20]); path([12,17,12,20]); path([5,11,8,11,10,7.2,13,14,15,9.5,18.5,9.5]); break
        case "lines": case "route":
            box(2.5,9,5,5,1); box(16.5,3,5,5,1); box(16.5,16,5,5,1)
            path([7.5,11.5,12,11.5,12,5.5,16.5,5.5]); path([12,11.5,12,18.5,16.5,18.5]); break
        case "log": case "file":
            path([6,3,14,3,19,8,19,21,6,21],true); path([14,3,14,8,19,8]); path([9,12,16,12]); path([9,16,15,16]); break
        case "settings":
            path([10,3,14,3,14.8,5.4,17,6.6,19.5,6.1,21.4,9.3,19.7,11.2,19.7,12.8,21.4,14.8,19.5,18,17,17.5,14.8,18.7,14,21,10,21,9.1,18.7,7,17.5,4.5,18,2.7,14.8,4.3,12.8,4.3,11.2,2.7,9.3,4.5,6.1,7,6.6,9.2,5.4],true); circ(12,12,3); break
        case "sidebar":
            path([3,4,21,4,21,20,3,20],true);path([9,4,9,20]);break
        case "folder":
            path([3,6,9,6,11,8,21,8,21,19,3,19],true); break
        case "workspace":
            box(3,4,18,16,2); path([3,9,21,9]); path([9,9,9,20]); break
        case "terminal":
            box(2.5,4,19,16,2); path([6,9,9,12,6,15]); path([11,15,16,15]); break
        case "plus": case "add": path([12,5,12,19]); path([5,12,19,12]); break
        case "fullscreen":
            path([4,9,4,4,9,4]); path([15,4,20,4,20,9])
            path([20,15,20,20,15,20]); path([9,20,4,20,4,15]); break
        case "exit-fullscreen":
            path([4,9,9,9,9,4]); path([15,4,15,9,20,9])
            path([20,15,15,15,15,20]); path([9,20,9,15,4,15]); break
        case "start": path([6,4,20,12,6,20],true); ctx.fill(); break
        case "stop": ctx.fillRect(5,5,14,14); break
        case "grip":
            for (const x of [8,16]) for (const y of [5,12,19]) {
                ctx.beginPath(); ctx.arc(x,y,1.65,0,Math.PI*2); ctx.fill()
            }
            break
        case "alert": path([12,3,22,20,2,20],true); path([12,9,12,13]); circ(12,16.5,.65); break
        case "refresh": case "read":
            ctx.beginPath(); ctx.arc(12,12,7.4,-1.3,3.4); ctx.stroke()
            path([3.2,9,4.6,13,8,10]); path([16,4,18.5,6.2,18.2,2.5]); break
        case "search": circ(10,10,6); path([14.5,14.5,20,20]); break
        case "down": case "chevronDown": path([6,9,12,15,18,9]); break
        case "chevron": case "right": path([9,6,15,12,9,18]); break
        case "check": path([4,12,9,17,20,6]); break
        case "close": path([6,6,18,18]); path([6,18,18,6]); break
        case "sun":
            circ(12,12,4); path([12,2,12,4]); path([12,20,12,22]); path([2,12,4,12]); path([20,12,22,12])
            path([5,5,6.5,6.5]); path([17.5,17.5,19,19]); path([5,19,6.5,17.5]); path([17.5,6.5,19,5]); break
        case "moon":
            ctx.beginPath(); ctx.moveTo(19.7,15); ctx.bezierCurveTo(12,17.5,6.5,10.7,9.7,4)
            ctx.bezierCurveTo(2.7,6,1.5,14.2,6.6,18.8); ctx.bezierCurveTo(11,22.7,17.5,21.2,19.7,15); ctx.closePath(); ctx.stroke(); break
        case "edit": path([5,15,15.5,4.5,19.5,8.5,9,19,4,20],true); path([13.5,6.5,17.5,10.5]); break
        case "delete": case "trash": path([5,7,19,7]); path([9,7,9,4,15,4,15,7]); path([7,7,8,20,16,20,17,7]); break
        case "ports": case "plug": path([8,4,8,9]); path([16,4,16,9]); path([6,9,18,9,18,12,15,16,9,16,6,12],true); path([12,16,12,21]); break
        case "unplug":
            path([2,2,22,22]); path([3,21,6,18]); path([5,12,4,15,9,20,12,19,14,17])
            path([13,10,17,6,20,9]); path([17,6,20,3]); path([8,11,6,13]); break
        case "clock": circ(12,12,8); path([12,7,12,12,15,14]); break
        case "info": circ(12,12,8); path([12,11,12,16]); circ(12,8,0.4); break
        case "book": case "help":
            path([3,5.5,9.5,5.5,12,7.2,12,19.5,9.5,18,3,18],true)
            path([21,5.5,14.5,5.5,12,7.2,12,19.5,14.5,18,21,18],true); break
        case "send": path([3,11,21,3,15,21,11,14,3,11],true); path([11,14,21,3]); break
        default: box(5,5,14,14,2); break
        }
    }
}

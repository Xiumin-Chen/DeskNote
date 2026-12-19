import AppKit

// 右下角缩放手柄：画一条圆润的大圆角 L 形角线（无图标）；悬停时鼠标变 ↖↘ 双箭头
class ResizeHandle: NSView {
    private var startMouse: NSPoint = .zero
    private var startFrame: NSRect = .zero

    // 角线纯白不透明，骑在便签右下圆角外侧的透明带里（和原生 resize 手柄一致）
    var lineColor: NSColor = NSColor.white {
        didSet { needsDisplay = true }
    }
    // 锁定后禁止拉伸并隐藏角线
    var resizeEnabled = true {
        didSet { window?.invalidateCursorRects(for: self) }
    }

    // 系统没有公开的 ↖↘ resize 光标，自绘一个细黑箭头 + 白描边（贴合系统原生粗细）
    private static let diagonalResizeCursor: NSCursor = {
        let img = NSImage(size: NSSize(width: 24, height: 24))
        img.lockFocus()
        let a = NSPoint(x: 7, y: 17)   // 左上端
        let b = NSPoint(x: 17, y: 7)   // 右下端
        func arrow() -> NSBezierPath {
            let p = NSBezierPath()
            p.lineCapStyle = .round
            p.lineJoinStyle = .round
            p.move(to: a); p.line(to: b)
            p.move(to: a); p.line(to: NSPoint(x: 13, y: 17))
            p.move(to: a); p.line(to: NSPoint(x: 7, y: 11))
            p.move(to: b); p.line(to: NSPoint(x: 11, y: 7))
            p.move(to: b); p.line(to: NSPoint(x: 17, y: 13))
            return p
        }
        let white = arrow(); white.lineWidth = 2.6
        NSColor.white.setStroke(); white.stroke()
        let black = arrow(); black.lineWidth = 1.0
        NSColor.black.setStroke(); black.stroke()
        img.unlockFocus()
        return NSCursor(image: img, hotSpot: NSPoint(x: 12, y: 12))
    }()

    // 用 AppKit 原生光标矩形：鼠标进出手柄时系统即时切换，比 tracking area 的 push/pop 灵敏得多
    override func resetCursorRects() {
        super.resetCursorRects()
        if resizeEnabled && !isHidden {
            addCursorRect(bounds, cursor: ResizeHandle.diagonalResizeCursor)
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        // 角线骑在背景圆角"外侧"：背景层相对窗口内缩 8pt、圆角半径 10，
        // 于是背景圆角圆心距窗口右缘 8+10=18、距底缘 18。把角线圆心再略微外移，
        // 让整条线落在背景之外的透明带里（仍在窗口内，不会被裁）。
        let lw: CGFloat = 9.0                         // 整体加粗
        let bgInset: CGFloat = NoteContentView.inset  // 背景内缩（与内容视图共用同一常量）
        let bgRadius: CGFloat = 10                    // 背景圆角半径
        let push: CGFloat = 1.5                       // 相对背景圆角再往外推

        // resize 视图位于窗口右下 28×28；换算背景圆角圆心到本视图局部坐标：
        // 背景右缘 = bounds.maxX - bgInset；圆心 x = 背景右缘 - bgRadius
        let cx = bounds.maxX - bgInset - bgRadius + push
        let cy = bounds.minY + bgInset + bgRadius - push
        let r = bgRadius - push                        // 半径略收，线整体更靠外
        let k = 0.5522847498 * r
        let xEdge = cx + r                             // 竖直段 x
        let yEdge = cy - r                             // 水平段 y
        let seg: CGFloat = 3.5                         // 两端直线段（进一步缩短）

        lineColor.setStroke()
        let p = NSBezierPath()
        p.lineWidth = lw
        p.lineCapStyle = .round
        p.lineJoinStyle = .round
        p.move(to: NSPoint(x: xEdge, y: cy + seg))     // 竖直段
        p.line(to: NSPoint(x: xEdge, y: cy))
        p.curve(to: NSPoint(x: cx, y: yEdge),          // 圆角弧
                controlPoint1: NSPoint(x: xEdge, y: cy - k),
                controlPoint2: NSPoint(x: cx + k, y: yEdge))
        p.line(to: NSPoint(x: cx - seg, y: yEdge))     // 水平段
        p.stroke()
    }
    override func mouseDown(with event: NSEvent) {
        guard resizeEnabled else { return }   // 锁定后禁止调整大小
        startMouse = NSEvent.mouseLocation
        startFrame = window?.frame ?? .zero
    }
    override func mouseDragged(with event: NSEvent) {
        guard resizeEnabled, let w = window else { return }
        let mouse = NSEvent.mouseLocation
        let dx = mouse.x - startMouse.x
        let dy = mouse.y - startMouse.y
        var f = w.frame
        // 锚定左上：右下角跟随鼠标。origin.x 不变；宽度 +dx。
        // 顶边(startY+startH)固定 → origin.y = startY + dy，高度 = startH - dy
        f.size.width = max(180, startFrame.size.width + dx)
        let newHeight = max(90, startFrame.size.height - dy)
        f.origin.y = startFrame.origin.y + (startFrame.size.height - newHeight)
        f.size.height = newHeight
        w.setFrame(f, display: false)
    }
}

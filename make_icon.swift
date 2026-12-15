import AppKit
import CoreGraphics
import ImageIO
import Foundation

// 生成 1024x1024 的应用图标主图：squircle 暖黄背景 + 白色便签纸 + 折角 + 文字线
// 用法: swift make_icon.swift [输出路径]

let S: CGFloat = 1024
let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "Icon1024.png"
let cs = CGColorSpaceCreateDeviceRGB()

func col(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor {
    CGColor(colorSpace: cs, components: [r, g, b, a])!
}

// 圆角路径（k=0.5523 接近正圆，越大越方，模拟 squircle）
func rounded(_ rect: CGRect, radius rad: CGFloat, k: CGFloat) -> CGPath {
    let p = CGMutablePath()
    let l = rect.minX, t = rect.minY, rr = rect.maxX, b = rect.maxY
    let d = rad * k
    p.move(to: CGPoint(x: l + rad, y: t))
    p.addLine(to: CGPoint(x: rr - rad, y: t))
    p.addCurve(to: CGPoint(x: rr, y: t + rad),
               control1: CGPoint(x: rr - rad + d, y: t),
               control2: CGPoint(x: rr, y: t + rad - d))
    p.addLine(to: CGPoint(x: rr, y: b - rad))
    p.addCurve(to: CGPoint(x: rr - rad, y: b),
               control1: CGPoint(x: rr, y: b - rad + d),
               control2: CGPoint(x: rr - rad + d, y: b))
    p.addLine(to: CGPoint(x: l + rad, y: b))
    p.addCurve(to: CGPoint(x: l, y: b - rad),
               control1: CGPoint(x: l + rad - d, y: b),
               control2: CGPoint(x: l, y: b - rad + d))
    p.addLine(to: CGPoint(x: l, y: t + rad))
    p.addCurve(to: CGPoint(x: l + rad, y: t),
               control1: CGPoint(x: l, y: t + rad - d),
               control2: CGPoint(x: l + rad - d, y: t))
    p.closeSubpath()
    return p
}

guard let ctx = CGContext(data: nil, width: Int(S), height: Int(S),
                          bitsPerComponent: 8, bytesPerRow: 0, space: cs,
                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
    fatalError("无法创建绘图上下文")
}
ctx.setAllowsAntialiasing(true)
ctx.setShouldAntialias(true)
// 原点翻到左上角，y 向下
ctx.translateBy(x: 0, y: S)
ctx.scaleBy(x: 1, y: -1)

// 1) 背景 squircle
let margin: CGFloat = 56
let side = S - 2 * margin
let bgRect = CGRect(x: margin, y: margin, width: side, height: side)
let bgPath = rounded(bgRect, radius: side * 0.235, k: 0.65)

ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: 16), blur: 28, color: col(0.35, 0.20, 0.02, 0.32))
ctx.setFillColor(col(1, 1, 1, 1))
ctx.addPath(bgPath)
ctx.fillPath()
ctx.restoreGState()

ctx.saveGState()
ctx.addPath(bgPath)
ctx.clip()
let bgGrad = CGGradient(colorsSpace: cs,
                        colors: [col(1.00, 0.86, 0.42, 1), col(1.00, 0.62, 0.18, 1)] as CFArray,
                        locations: [0, 1])!
ctx.drawLinearGradient(bgGrad, start: CGPoint(x: 0, y: 0), end: CGPoint(x: S, y: S), options: [])
let gloss = CGGradient(colorsSpace: cs,
                       colors: [col(1, 1, 1, 0.42), col(1, 1, 1, 0)] as CFArray,
                       locations: [0, 1])!
ctx.drawLinearGradient(gloss, start: CGPoint(x: 0, y: 0), end: CGPoint(x: 0, y: S * 0.5), options: [])
ctx.restoreGState()

// 2) 便签纸（轻微倾斜）
ctx.saveGState()
ctx.translateBy(x: S / 2, y: S / 2)
ctx.rotate(by: -6 * CGFloat.pi / 180)
ctx.translateBy(x: -S / 2, y: -S / 2)

let pw: CGFloat = side * 0.58
let ph: CGFloat = side * 0.62
let px = (S - pw) / 2
let py = (S - ph) / 2 + 16
let paperRect = CGRect(x: px, y: py, width: pw, height: ph)
let paperPath = rounded(paperRect, radius: 26, k: 0.5)

ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: 12), blur: 20, color: col(0.30, 0.16, 0.02, 0.30))
ctx.setFillColor(col(1, 1, 1, 1))
ctx.addPath(paperPath)
ctx.fillPath()
ctx.restoreGState()

ctx.setFillColor(col(1.00, 0.99, 0.96, 1))
ctx.addPath(paperPath)
ctx.fillPath()

// 折角（右上角翻起）：切掉角，露出背景色三角，再画折起的纸背
let fold: CGFloat = pw * 0.22
// 露出的背景（与背景渐变同色系）
ctx.setFillColor(col(1.00, 0.70, 0.24, 1))
ctx.beginPath()
ctx.move(to: CGPoint(x: px + pw - fold, y: py))
ctx.addLine(to: CGPoint(x: px + pw, y: py + fold))
ctx.addLine(to: CGPoint(x: px + pw, y: py))
ctx.closePath()
ctx.fillPath()
// 折起的纸背（淡米色三角）
ctx.setFillColor(col(0.98, 0.94, 0.86, 1))
ctx.beginPath()
ctx.move(to: CGPoint(x: px + pw - fold, y: py))
ctx.addLine(to: CGPoint(x: px + pw, y: py + fold))
ctx.addLine(to: CGPoint(x: px + pw - fold * 0.62, y: py + fold * 0.32))
ctx.closePath()
ctx.fillPath()
// 折痕
ctx.setStrokeColor(col(0.86, 0.78, 0.66, 1))
ctx.setLineWidth(2)
ctx.beginPath()
ctx.move(to: CGPoint(x: px + pw - fold, y: py))
ctx.addLine(to: CGPoint(x: px + pw - fold * 0.62, y: py + fold * 0.32))
ctx.strokePath()

// 文字线（宽度递减，圆角）
ctx.setFillColor(col(0.26, 0.24, 0.30, 0.88))
let lineH: CGFloat = pw * 0.052
for (f, w) in [(0.34, 0.74), (0.49, 0.86), (0.64, 0.60), (0.79, 0.78)] {
    let lw = pw * w
    let ly = py + ph * f
    let lr = CGRect(x: px + pw * 0.14, y: ly, width: lw, height: lineH)
    ctx.addPath(rounded(lr, radius: lineH / 2, k: 0.5))
    ctx.fillPath()
}
ctx.restoreGState()

guard let img = ctx.makeImage() else { fatalError("生成图片失败") }
let url = URL(fileURLWithPath: out)
guard let dest = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil) else {
    fatalError("无法写入图片")
}
CGImageDestinationAddImage(dest, img, nil)
guard CGImageDestinationFinalize(dest) else { fatalError("图片写入失败") }
print("已生成 \(out)")

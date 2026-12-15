import AppKit

// MARK: - 数据模型

struct Note: Codable, Identifiable {
    var id: String
    var text: String
    var title: String
    var x: CGFloat
    var y: CGFloat
    var width: CGFloat
    var height: CGFloat
    var fontSize: CGFloat
    var opacity: CGFloat
    var theme: Int
    var locked: Bool
    var collapsed: Bool
    var textColorHex: String?   // nil = 跟随主题默认色
    var borderWidth: CGFloat    // 已废弃：旧版边框调节值，仅为兼容已有数据保留

    enum CodingKeys: String, CodingKey {
        case id, text, title, x, y, width, height, fontSize, opacity, theme, locked, collapsed, textColorHex, borderWidth
    }

    // 兼容旧数据：新增字段缺失时给默认值
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        text = try c.decode(String.self, forKey: .text)
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? "便签"
        x = try c.decode(CGFloat.self, forKey: .x)
        y = try c.decode(CGFloat.self, forKey: .y)
        width = try c.decode(CGFloat.self, forKey: .width)
        height = try c.decode(CGFloat.self, forKey: .height)
        fontSize = try c.decode(CGFloat.self, forKey: .fontSize)
        opacity = try c.decode(CGFloat.self, forKey: .opacity)
        theme = try c.decode(Int.self, forKey: .theme)
        locked = try c.decodeIfPresent(Bool.self, forKey: .locked) ?? false
        collapsed = try c.decodeIfPresent(Bool.self, forKey: .collapsed) ?? false
        textColorHex = try c.decodeIfPresent(String.self, forKey: .textColorHex)
        borderWidth = try c.decodeIfPresent(CGFloat.self, forKey: .borderWidth) ?? 45
    }

    init(id: String, text: String, title: String, x: CGFloat, y: CGFloat,
         width: CGFloat, height: CGFloat, fontSize: CGFloat, opacity: CGFloat,
         theme: Int, locked: Bool = false, collapsed: Bool = false, textColorHex: String? = nil,
         borderWidth: CGFloat = 45) {
        self.id = id; self.text = text; self.title = title
        self.x = x; self.y = y; self.width = width; self.height = height
        self.fontSize = fontSize; self.opacity = opacity; self.theme = theme
        self.locked = locked; self.collapsed = collapsed
        self.textColorHex = textColorHex
        self.borderWidth = borderWidth
    }

    static func new(at origin: CGPoint? = nil) -> Note {
        let d = UserDefaults.standard
        let w = d.object(forKey: "defaultWidth") as? CGFloat ?? 300
        let h = d.object(forKey: "defaultHeight") as? CGFloat ?? 220
        // 默认创建在主屏可视区域正中央
        let pos: CGPoint
        if let origin = origin {
            pos = origin
        } else if let frame = NSScreen.main?.visibleFrame {
            pos = CGPoint(x: frame.midX - w / 2, y: frame.midY - h / 2)
        } else {
            pos = CGPoint(x: 120 + CGFloat.random(in: 0...120), y: 220 + CGFloat.random(in: 0...120))
        }
        return Note(
            id: UUID().uuidString,
            text: "",
            title: "便签",
            x: pos.x,
            y: pos.y,
            width: w,
            height: h,
            fontSize: d.object(forKey: "defaultFontSize") as? CGFloat ?? 16,
            opacity: d.object(forKey: "defaultOpacity") as? CGFloat ?? 0.72,
            theme: d.object(forKey: "defaultTheme") as? Int ?? 0,
            borderWidth: d.object(forKey: "defaultBorderWidth") as? CGFloat ?? 45
        )
    }
}

struct Theme {
    let name: String
    let bg: NSColor
    let fg: NSColor
}

let themes: [Theme] = [
    Theme(name: "暖黄", bg: NSColor(calibratedRed: 1.00, green: 0.93, blue: 0.62, alpha: 1),
          fg: NSColor(calibratedRed: 0.20, green: 0.16, blue: 0.10, alpha: 1)),
    Theme(name: "磨砂白", bg: NSColor(calibratedRed: 1.00, green: 1.00, blue: 1.00, alpha: 1),
          fg: NSColor(calibratedRed: 0.15, green: 0.15, blue: 0.15, alpha: 1)),
    Theme(name: "深墨", bg: NSColor(calibratedRed: 0.13, green: 0.14, blue: 0.17, alpha: 1),
          fg: NSColor(calibratedRed: 0.95, green: 0.95, blue: 0.95, alpha: 1)),
    Theme(name: "薄荷", bg: NSColor(calibratedRed: 0.72, green: 0.93, blue: 0.82, alpha: 1),
          fg: NSColor(calibratedRed: 0.10, green: 0.22, blue: 0.16, alpha: 1)),
    Theme(name: "樱粉", bg: NSColor(calibratedRed: 1.00, green: 0.82, blue: 0.85, alpha: 1),
          fg: NSColor(calibratedRed: 0.30, green: 0.12, blue: 0.16, alpha: 1)),
]

// 字体颜色候选；hex 为 nil 表示跟随主题默认色
let textColors: [(name: String, hex: String?)] = [
    ("跟随主题", nil),
    ("墨黑", "#1C1C1E"),
    ("深灰", "#4A4A4F"),
    ("纯白", "#FFFFFF"),
    ("中国红", "#D7000F"),
    ("橘橙", "#E8820C"),
    ("柠檬黄", "#B38600"),
    ("草绿", "#1E8E3E"),
    ("湖蓝", "#1A73E8"),
    ("紫罗兰", "#7B1FA2"),
    ("青色", "#00838F"),
    ("玫红", "#C2185B"),
]

// hex 字符串 -> NSColor
func colorFromHex(_ hex: String?) -> NSColor? {
    guard let h = hex else { return nil }
    var s = h.trimmingCharacters(in: .whitespacesAndNewlines)
    if s.hasPrefix("#") { s.removeFirst() }
    guard s.count == 6, let v = UInt64(s, radix: 16) else { return nil }
    let r = CGFloat((v >> 16) & 0xFF) / 255
    let g = CGFloat((v >> 8) & 0xFF) / 255
    let b = CGFloat(v & 0xFF) / 255
    return NSColor(calibratedRed: r, green: g, blue: b, alpha: 1)
}

// 生成菜单用的纯色小方块
func swatchImage(_ color: NSColor) -> NSImage {
    let img = NSImage(size: NSSize(width: 16, height: 16))
    img.lockFocus()
    color.setFill()
    NSBezierPath(roundedRect: NSRect(x: 1, y: 1, width: 14, height: 14), xRadius: 3, yRadius: 3).fill()
    NSColor.secondaryLabelColor.setStroke()
    NSBezierPath(roundedRect: NSRect(x: 1, y: 1, width: 14, height: 14), xRadius: 3, yRadius: 3).stroke()
    img.unlockFocus()
    return img
}

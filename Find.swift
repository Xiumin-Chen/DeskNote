import AppKit

// MARK: - 查找逻辑（纯函数，便于测试）

enum FindSearch {
    /// 同时着色的最大匹配数（取当前项附近最近的这些项），其余只计数不着色
    static let maxHighlights = 500

    /// term 在 text 中所有互不重叠的匹配（UTF-16 范围），大小写不敏感。
    /// 匹配不切断组合字符（如 "e" + 重音组成的 "é"），避免只高亮半个字形。
    static func ranges(of term: String, in text: String) -> [NSRange] {
        guard !term.isEmpty else { return [] }
        let s = text as NSString
        var result: [NSRange] = []
        var start = 0
        while start < s.length {
            let rest = NSRange(location: start, length: s.length - start)
            let r = s.range(of: term, options: [.caseInsensitive], range: rest)
            guard r.location != NSNotFound else { break }
            // 匹配的首尾必须落在完整的组合字符边界上，避免切断 "e" + 重音 这类字形
            let first = s.rangeOfComposedCharacterSequence(at: r.location)
            let last = s.rangeOfComposedCharacterSequence(at: r.location + r.length - 1)
            let valid = first.location == r.location && last.location + last.length <= r.location + r.length
            if valid {
                result.append(r)
                start = r.location + r.length
            } else {
                start = r.location + 1
            }
        }
        return result
    }

    /// 匹配项落点：优先取 anchor 之后的第一项，没有则回到第一项（循环）
    static func index(atOrAfter anchor: Int, in matches: [NSRange]) -> Int {
        guard !matches.isEmpty else { return -1 }
        return matches.firstIndex { $0.location >= anchor } ?? 0
    }

    /// 关键词限长：按字符（字）数截取前 max 个，不切断组合字符
    static func limited(_ term: String, max: Int) -> String {
        guard max > 0, term.count > max else { return term }
        return String(term.prefix(max))
    }

    /// 清理高亮用的整段范围：按当前文本长度取，删除/撤销让文本变短后也不会越界
    static func clearRange(textLength: Int) -> NSRange {
        NSRange(location: 0, length: max(0, textLength))
    }

    /// 需要着色的匹配项下标窗口：以当前项为中心取最近的 limit 项
    static func highlightWindow(around current: Int, total: Int, limit: Int = maxHighlights) -> Range<Int> {
        guard total > 0, limit > 0 else { return 0..<0 }
        if total <= limit { return 0..<total }
        let cur = min(max(0, current), total - 1)
        var lo = cur - (limit - 1) / 2
        lo = min(max(0, lo), total - limit)
        return lo..<(lo + limit)
    }
}

// MARK: - 主题 → 查找高亮配色

extension Theme {
    struct FindColors {
        let match: NSColor        // 普通匹配项底色
        let matchText: NSColor?   // 普通项文字色；nil 表示沿用原文字色
        let current: NSColor      // 当前匹配项底色（同时加下划线）
        let currentText: NSColor? // 当前项文字色；nil 表示沿用原文字色
        let noMatch: NSColor      // "0/0" 提示色
    }

    // 查找高亮固定用 sRGB 色值（不用随系统外观变化的动态色，测试与渲染结果一致）
    static let findYellow = srgb(0xFFD60A)
    static let findOrange = srgb(0xFF9500)
    static let findDeepOrange = srgb(0xF4511E)
    static let findRed = srgb(0xD93025)
    static let findDarkText = srgb(0x1C1C1E)
    static let findLightText = srgb(0xFFFFFF)
    /// 高亮上的文字至少要有这么高的 WCAG 对比度，不够就强制换深/浅色字
    static let findMinTextContrast: CGFloat = 4.5

    private static func srgb(_ hex: UInt32, alpha: CGFloat = 1) -> NSColor {
        NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
                green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255,
                alpha: alpha)
    }

    private static func linearize(_ v: CGFloat) -> CGFloat {
        v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
    }

    /// WCAG 相对亮度（线性化，0 黑 ~ 1 白）
    static func relativeLuminance(_ color: NSColor) -> CGFloat {
        let c = color.usingColorSpace(.sRGB) ?? color
        return 0.2126 * linearize(c.redComponent) + 0.7152 * linearize(c.greenComponent) + 0.0722 * linearize(c.blueComponent)
    }

    /// WCAG 对比度（1 ~ 21）
    static func contrast(_ a: NSColor, _ b: NSColor) -> CGFloat {
        let la = relativeLuminance(a) + 0.05, lb = relativeLuminance(b) + 0.05
        return max(la, lb) / min(la, lb)
    }

    /// sRGB 空间欧氏距离，用来衡量高亮与背景/彼此是否可区分
    static func colorDistance(_ a: NSColor, _ b: NSColor) -> CGFloat {
        let x = a.usingColorSpace(.sRGB) ?? a, y = b.usingColorSpace(.sRGB) ?? b
        let dr = x.redComponent - y.redComponent, dg = x.greenComponent - y.greenComponent, db = x.blueComponent - y.blueComponent
        return sqrt(dr * dr + dg * dg + db * db)
    }

    /// 半透明色叠在便签底色上的实际颜色
    static func blendColors(_ top: NSColor, over bottom: NSColor) -> NSColor {
        let t = top.usingColorSpace(.sRGB) ?? top, b = bottom.usingColorSpace(.sRGB) ?? bottom
        let a = t.alphaComponent
        return NSColor(srgbRed: a * t.redComponent + (1 - a) * b.redComponent,
                       green: a * t.greenComponent + (1 - a) * b.greenComponent,
                       blue: a * t.blueComponent + (1 - a) * b.blueComponent,
                       alpha: 1)
    }

    /// 在高亮底色上选对比度更高的黑白文字
    static func bestTextColor(on background: NSColor) -> NSColor {
        contrast(findDarkText, background) >= contrast(findLightText, background) ? findDarkText : findLightText
    }

    var bgLuminance: CGFloat { Theme.relativeLuminance(bg) }

    var isDark: Bool { bgLuminance < 0.5 }

    /// 背景本身偏黄（如"暖黄"）：黄色高亮会融进背景，需要换色
    var bgIsYellowish: Bool {
        let c = bg.usingColorSpace(.sRGB) ?? bg
        return (40.0...75.0).contains(c.hueComponent * 360) && c.saturationComponent > 0.3 && c.brightnessComponent > 0.6
    }

    /// 查找高亮配色：按主题背景的明暗与色相推导，不写死某一主题；
    /// textColor 为便签当前文字色（自定义色或主题前景色），对比度不足 4.5 时强制换成高对比字色
    func findColors(textColor: NSColor) -> FindColors {
        let others: NSColor
        let current: NSColor
        if isDark {
            // 深色便签：普通项用半透明黄，正文浅色字仍可读；当前项用不透明黄
            others = Theme.findYellow.withAlphaComponent(0.35)
            current = Theme.findYellow
        } else if bgIsYellowish {
            // 暖黄便签：普通项橙色，当前项更深更红的红
            others = Theme.findOrange
            current = Theme.findRed
        } else {
            others = Theme.findYellow
            current = Theme.findDeepOrange
        }
        // 半透明项按叠在便签底色上的实际颜色评估
        let othersOpaque = others.alphaComponent < 1 ? Theme.blendColors(others, over: bg) : others
        let matchText: NSColor? = Theme.contrast(textColor, othersOpaque) >= Theme.findMinTextContrast
            ? nil : Theme.bestTextColor(on: othersOpaque)
        let currentText: NSColor?
        if isDark {
            // 深色便签当前项：文字压成便签底色（深色），对比不够时再用黑白兜底
            currentText = Theme.contrast(bg, current) >= Theme.findMinTextContrast ? bg : Theme.bestTextColor(on: current)
        } else {
            currentText = Theme.contrast(textColor, current) >= Theme.findMinTextContrast
                ? nil : Theme.bestTextColor(on: current)
        }
        return FindColors(match: others, matchText: matchText, current: current, currentText: currentText,
                          noMatch: isDark ? Theme.findOrange : Theme.findRed)
    }
}

import AppKit

// MARK: - 便签控制器

final class NoteController: NSObject, NSTextViewDelegate, NSWindowDelegate, NSMenuDelegate {
    var note: Note
    let window: NoteWindow
    let content: NoteContentView
    let textView: NoteTextView
    weak var app: AppDelegate?
    private var expandedHeight: CGFloat
    private var restoreTimer: Timer?
    private var textDirty = false

    init(note: Note, app: AppDelegate) {
        self.note = note
        self.app = app
        self.expandedHeight = note.height

        window = NoteWindow(contentRect: NSRect(x: note.x, y: note.y, width: note.width, height: note.height),
                            styleMask: [.borderless], backing: .buffered, defer: false)
        content = NoteContentView(frame: NSRect(x: 0, y: 0, width: note.width, height: note.height))

        // 显式使用 TextKit 1：查找高亮依赖布局管理器的临时属性，TextKit 2（系统默认）下
        // 临时属性设得上却不会绘制；便签是纯文本，TextKit 1 行为一致且稳定
        textView = NoteTextView(usingTextLayoutManager: false)
        textView.frame = NSRect(x: 0, y: 0, width: note.width - 14, height: note.height - 40)
        textView.isEditable = true
        textView.isSelectable = true
        textView.isRichText = false
        textView.allowsUndo = true   // 启用文本撤销栈，⌘Z 多步撤销依赖此项
        textView.drawsBackground = false
        textView.string = note.text
        textView.textContainerInset = NSSize(width: 6, height: 6)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.containerSize = NSSize(width: note.width - 26, height: CGFloat.greatestFiniteMagnitude)

        content.scroll.documentView = textView
        content.textView = textView
        window.contentView = content

        super.init()
        textView.delegate = self

        content.header.titleText = note.title
        content.header.isLocked = note.locked
        content.header.isCollapsed = note.collapsed
        content.collapsed = note.collapsed
        content.resize.isHidden = note.locked || note.collapsed
        content.resize.resizeEnabled = !note.locked

        content.header.onCollapse = { [weak self] in self?.toggleCollapse() }
        content.header.onLock = { [weak self] in self?.toggleLock() }
        content.header.onFind = { [weak self] in self?.showFind() }
        content.header.onPalette = { [weak self] in self?.showPalette() }
        content.header.onMore = { [weak self] in self?.showMoreMenu() }
        content.header.onTitleChanged = { [weak self] title in
            guard let self = self else { return }
            self.note.title = title
            self.app?.scheduleSave()
        }
        // ⌘S / 右键“存储为…” -> 把当前便签纯文字导出为外部 txt 文件
        textView.onSave = { [weak self] in self?.saveToFile() }
        // ⌘F / 右键“查找…” -> 查找栏
        textView.onFind = { [weak self] in self?.showFind() }
        window.keyShortcutHandler = { [weak self] event in self?.handleKeyShortcut(event) ?? false }
        content.findBar.onSearch = { [weak self] _ in self?.scheduleFind(scroll: true) }
        content.findBar.onNext = { [weak self] in self?.stepFind(1) }
        content.findBar.onPrevious = { [weak self] in self?.stepFind(-1) }
        content.findBar.onClose = { [weak self] in self?.closeFind() }

        if note.collapsed {
            let ch = NoteContentView.collapsedHeight
            var f = window.frame
            f.origin.y = Self.collapsedWindowY(expandedY: f.origin.y, expandedHeight: expandedHeight, collapsedHeight: ch)
            f.size.height = ch
            window.setFrame(f, display: false)
        }

        applyStyle()
        // 关键：代码创建的 NSWindow 默认 isReleasedWhenClosed=true，close() 会自行释放。
        // 而 controller 又强引用 window，关闭后移除 controller 时 ARC 再次释放 → 二次释放崩溃。
        // 设为 false，窗口生命周期完全交给 ARC，删除便签才安全。
        window.isReleasedWhenClosed = false
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false   // 无边框、无阴影，像原生小组件一样融入桌面
        window.ignoresMouseEvents = false
        window.isMovableByWindowBackground = false
        // 文本撤销栈深度（⌘Z 可一直向上撤销）
        textView.undoManager?.levelsOfUndo = 100
        app.applyLevel(to: window)
        window.orderFrontRegardless()
        // 初始布局完成后再挂 delegate，避免启动阶段的程序化 frame 调整触发多余保存
        window.delegate = self
    }

    private var currentTheme: Theme {
        themes[min(max(0, note.theme), themes.count - 1)]
    }

    // 仅更新透明度相关背景，避免拖动透明度滑块时全量刷新文本
    private func applyBackground() {
        content.noteBackgroundColor = currentTheme.bg.withAlphaComponent(note.opacity)
    }

    private func applyFont() {
        textView.font = NSFont.systemFont(ofSize: note.fontSize)
    }

    private func applyTextColor() {
        // 字体颜色：自定义优先，否则跟随主题默认色
        textView.textColor = colorFromHex(note.textColorHex) ?? currentTheme.fg
        // 标题栏文字颜色也跟随，保证在深墨主题选白字时标题仍可见
        content.header.titleOverrideColor = colorFromHex(note.textColorHex)
    }

    func applyStyle() {
        let theme = currentTheme
        applyBackground()
        content.header.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.05).cgColor
        content.header.tintColor = theme.fg
        // 角线纯白不透明，骑在便签右下圆角外侧的透明带里（和原生 resize 手柄一致）
        content.resize.lineColor = NSColor.white
        applyFont()
        applyTextColor()
        // 查找栏、高亮色与计数颜色随主题一起刷新
        content.findBar.apply(theme: theme)
        updateFindHighlights()
        updateFindCount()
        textView.needsDisplay = true
    }

    /// 由窗口的 origin.y 换算存盘用的展开几何 origin.y
    static func storedOriginY(windowY: CGFloat, collapsed: Bool,
                              expandedHeight: CGFloat, collapsedHeight: CGFloat) -> CGFloat {
        collapsed ? windowY - (expandedHeight - collapsedHeight) : windowY
    }

    /// 折叠状态下窗口应有的 origin.y（顶部与展开态对齐）
    static func collapsedWindowY(expandedY: CGFloat, expandedHeight: CGFloat, collapsedHeight: CGFloat) -> CGFloat {
        expandedY + (expandedHeight - collapsedHeight)
    }

    func syncFromWindow() {
        let f = window.frame
        note.x = f.origin.x; note.width = f.size.width
        // 约定：note.y / note.height 永远存“展开几何”，折叠只是显示态。
        // 折叠窗口的 origin.y 比展开基准高 (height - collapsedHeight)，
        // 必须反推回展开 y 再存，否则每次启动/折叠都会叠加一次偏移，便签飘出屏幕。
        if note.collapsed {
            note.y = Self.storedOriginY(windowY: f.origin.y, collapsed: true,
                                        expandedHeight: note.height,
                                        collapsedHeight: NoteContentView.collapsedHeight)
            // note.height 保持展开高度，不写入折叠后的高度
        } else {
            note.y = f.origin.y
            note.height = f.size.height
        }
        // 文本延迟到落盘时再同步，避免每次按键复制整段文字
        if textDirty {
            note.text = textView.string
            textDirty = false
        }
    }

    // 拖动 / 缩放窗口结束时防抖落盘
    func windowDidMove(_ notification: Notification) { app?.scheduleSave() }
    func windowDidResize(_ notification: Notification) { app?.scheduleSave() }

    // 焦点离开便签：延时落回桌面层。延时是为了避免点标题栏配色/更多菜单时
    // 窗口短暂 resign key 就立刻掉下去、菜单跟着错位。
    func windowDidResignKey(_ notification: Notification) {
        restoreTimer?.invalidate()
        restoreTimer = Timer.scheduledTimer(withTimeInterval: 0.35, repeats: false) { [weak self] _ in
            guard let self = self else { return }
            // 若此刻又重新成为 key、或菜单正打开，则取消落回
            if self.window.isKeyWindow || self.menuOpen { return }
            self.window.restoreLevel()
        }
    }
    func windowDidBecomeKey(_ notification: Notification) {
        restoreTimer?.invalidate()
        restoreTimer = nil
    }

    // 菜单（配色/更多）打开期间暂停自动落回，关掉后再判断
    private var menuOpen = false
    func menuWillOpen(_ menu: NSMenu) {
        menuOpen = true
        restoreTimer?.invalidate()
    }
    func menuDidClose(_ menu: NSMenu) {
        menuOpen = false
        if !window.isKeyWindow { window.restoreLevel() }
    }

    func textDidChange(_ notification: Notification) {
        textDirty = true
        app?.scheduleSave()
        // 正文变化后匹配位置会变：查找栏开着时重算高亮，但不打断用户当前滚动位置
        if !content.findBar.isHidden { scheduleFind(scroll: false) }
    }

    func windowWillClose(_ notification: Notification) { stopFind() }

    /// 删除便签前调用：AppDelegate 会先摘掉窗口 delegate 再 close，windowWillClose 不会触发，
    /// 这里手动停掉防抖定时器并清掉高亮
    func prepareForClose() { stopFind() }

    private func stopFind() {
        findTimer?.invalidate()
        findTimer = nil
        findMatches = []
        findIndex = -1
        clearFindHighlights()
    }

    // MARK: 查找（⌘F）

    private var findMatches: [NSRange] = []
    private var findIndex = -1
    private var findTimer: Timer?

    private var findBarIsOpen: Bool { !content.findBar.isHidden }

    /// 便签当前生效的文字色：自定义字体色优先，否则主题前景色
    private var effectiveTextColor: NSColor {
        colorFromHex(note.textColorHex) ?? currentTheme.fg
    }

    // ⌘F 打开查找栏；查找栏开着时 Esc 关闭（编辑标题时 Esc 归标题编辑）
    private func handleKeyShortcut(_ event: NSEvent) -> Bool {
        let mods = event.modifierFlags.intersection([.command, .option, .control, .shift])
        let key = event.charactersIgnoringModifiers?.lowercased()
        if mods == .command, key == "f" {
            showFind()
            return true
        }
        // 查找框里的 ⌘A/⌘X/⌘C/⌘V：桌面层 accessory 窗口里系统编辑快捷键不一定能送到字段编辑器
        if mods == .command, let key = key,
           let editor = window.firstResponder as? NSTextView,
           editor === content.findBar.field.currentEditor() {
            switch key {
            case "a": editor.selectAll(nil); return true
            case "c": editor.copy(nil); return true
            case "x": editor.cut(nil); return true
            case "v": editor.paste(nil); return true
            default: break
            }
        }
        // 焦点可能在正文、查找框或查找栏按钮上，只要不在编辑标题就关掉查找栏；
        // 输入法组合输入中途的 Esc 要留给输入法取消候选，不能直接关掉查找栏
        if event.keyCode == 53, !content.header.isEditingTitle {
            if let editor = window.firstResponder as? NSTextView, editor.hasMarkedText() { return false }
            if findBarIsOpen {
                closeFind()
                return true
            }
            // 查找栏没开时：Esc 取消正文选区（光标收到选区起点）
            if window.firstResponder === textView {
                let sel = textView.selectedRange()
                if sel.length > 0 {
                    textView.setSelectedRange(NSRange(location: sel.location, length: 0))
                    return true
                }
            }
        }
        return false
    }

    private func showFind() {
        // 折叠状态下正文不可见，直接忽略 ⌘F：否则会弹出看不见的查找栏并抢走焦点
        guard !note.collapsed else { return }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKey()
        if !findBarIsOpen {
            // 正文里选中的短文本作为初始关键词（与浏览器一致）
            let sel = textView.selectedRange()
            if sel.length > 0, sel.length <= 100,
               let sub = textView.textStorage?.attributedSubstring(from: sel) {
                let picked = sub.string
                if !picked.contains("\n") {
                    content.findBar.field.stringValue = FindSearch.limited(picked, max: FindBar.maxQueryLength)
                }
            }
            content.findBar.isHidden = false
            content.needsLayout = true
            // 已有关键词时立刻高亮，不等输入
            if !content.findBar.field.stringValue.isEmpty { performFind(scroll: true) }
        }
        content.findBar.focus(in: window)
    }

    private func closeFind() {
        stopFind()
        // 先记下焦点是否在查找框：隐藏查找栏会让字段编辑器退场，焦点会落回窗口
        let wasEditing = window.firstResponder === content.findBar.field.currentEditor()
        content.findBar.isHidden = true
        // 焦点从查找框还回正文，光标位置保持不变
        if wasEditing { window.makeFirstResponder(textView) }
    }

    private func stepFind(_ delta: Int) {
        guard !findMatches.isEmpty else { return }
        findIndex = ((findIndex + delta) % findMatches.count + findMatches.count) % findMatches.count
        updateFindHighlights()
        updateFindCount()
        scrollToShowFindMatch()
    }

    // 输入防抖：用 .common 模式挂定时器，拖动滑块/菜单跟踪期间也能按时触发；关闭时一并销毁
    private func scheduleFind(scroll: Bool) {
        findTimer?.invalidate()
        let timer = Timer(timeInterval: 0.12, repeats: false) { [weak self] _ in
            self?.performFind(scroll: scroll)
        }
        findTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func performFind(scroll: Bool) {
        findTimer = nil
        // 锚点：上一次当前项的位置，否则取正文光标位置；从锚点起找第一个，找不到回到开头
        let anchor = (findIndex >= 0 && findIndex < findMatches.count)
            ? findMatches[findIndex].location : textView.selectedRange().location
        findMatches = FindSearch.ranges(of: FindSearch.limited(content.findBar.field.stringValue, max: FindBar.maxQueryLength),
                                         in: textView.string)
        findIndex = FindSearch.index(atOrAfter: anchor, in: findMatches)
        updateFindHighlights()
        updateFindCount()
        if scroll { scrollToShowFindMatch() }
    }

    private func updateFindCount() {
        let colors = currentTheme.findColors(textColor: effectiveTextColor)
        content.findBar.setCount(current: max(0, findIndex), total: findMatches.count,
                                 hasQuery: !content.findBar.field.stringValue.isEmpty, noMatch: colors.noMatch)
    }

    // 高亮用布局管理器的临时属性：不写入 textStorage，不参与撤销/保存，也不为每个匹配建视图。
    // 只给当前项附近 limit 项着色（FindSearch.maxHighlights），其余仅计数
    private func updateFindHighlights() {
        guard let lm = textView.layoutManager else { return }
        clearFindHighlights()
        if findBarIsOpen && !findMatches.isEmpty {
            let textColor = effectiveTextColor
            let colors = currentTheme.findColors(textColor: textColor)
            let visible = FindSearch.highlightWindow(around: findIndex, total: findMatches.count)
            let textLen = textView.textStorage?.length ?? 0
            for i in visible where findMatches[i].location + findMatches[i].length <= textLen {
                let r = findMatches[i]
                let isCurrent = i == findIndex
                lm.addTemporaryAttribute(.backgroundColor, value: isCurrent ? colors.current : colors.match,
                                         forCharacterRange: r)
                // 对比度不足时强制换高对比字色；对比够就沿用原文字色
                if isCurrent, let text = colors.currentText {
                    lm.addTemporaryAttribute(.foregroundColor, value: text, forCharacterRange: r)
                } else if !isCurrent, let text = colors.matchText {
                    lm.addTemporaryAttribute(.foregroundColor, value: text, forCharacterRange: r)
                }
                if isCurrent {
                    // 除颜色外再加下划线，不依赖颜色也能认出当前项
                    lm.addTemporaryAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue, forCharacterRange: r)
                }
            }
        }
        textView.needsDisplay = true
    }

    // 关闭查找时彻底清掉临时属性，不留下任何高亮。
    // 按当前文本长度整段清除：文本变短后不依赖旧范围，也不会越界
    private func clearFindHighlights() {
        guard let lm = textView.layoutManager else { return }
        let full = FindSearch.clearRange(textLength: textView.textStorage?.length ?? 0)
        guard full.length > 0 else { return }
        lm.removeTemporaryAttribute(.backgroundColor, forCharacterRange: full)
        lm.removeTemporaryAttribute(.foregroundColor, forCharacterRange: full)
        lm.removeTemporaryAttribute(.underlineStyle, forCharacterRange: full)
        textView.needsDisplay = true
    }

    // 把当前匹配项滚到查找栏下方的可见区域中间；不改选区，避免光标跳动。
    // 不做整篇 ensureLayout，长文本下只排版到当前匹配项所在位置
    private func scrollToShowFindMatch() {
        guard findIndex >= 0, findIndex < findMatches.count,
              let lm = textView.layoutManager, let tc = textView.textContainer else { return }
        let range = findMatches[findIndex]
        guard range.location + range.length <= (textView.textStorage?.length ?? 0) else { return }
        let glyphs = lm.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
        // 只排版到当前匹配项为止，不整篇 ensureLayout；否则远端匹配算不出矩形，滚动会失效
        lm.ensureLayout(forGlyphRange: glyphs)
        var rect = lm.boundingRect(forGlyphRange: glyphs, in: tc)   // 文本容器坐标
        rect.origin.x += textView.textContainerInset.width
        rect.origin.y += textView.textContainerInset.height
        let scroll = content.scroll
        let clip = scroll.contentView
        let visible = clip.bounds
        // 查找栏盖住可见区顶部这一段
        let covered = min(scroll.frame.maxY - content.findBar.frame.minY, visible.height - 20)
        guard visible.height - covered > 20 else {
            textView.scrollRangeToVisible(range)
            return
        }
        // 翻转坐标系（y 向下增大）：顶部被查找栏盖住的是 visible.minY 一侧
        let allowed = NSRect(x: visible.minX, y: visible.minY + covered,
                             width: visible.width, height: visible.height - covered)
        if allowed.contains(rect) { return }
        var origin = visible.origin
        origin.y = rect.midY - allowed.midY + visible.minY
        let minY = -scroll.contentInsets.top
        let maxY = max(minY, textView.frame.height - visible.height)
        origin.y = min(max(origin.y, minY), maxY)
        clip.scroll(to: origin)
        scroll.reflectScrolledClipView(clip)
    }

    // MARK: 导出为文件（⌘S）
    private func saveToFile() {
        NSApp.activate(ignoringOtherApps: true)
        let panel = NSSavePanel()
        panel.title = "存储便签"
        panel.nameFieldStringValue = Self.safeFileName(note.title)
        if #available(macOS 12.0, *) {
            panel.allowedContentTypes = [.plainText]
            panel.allowsOtherFileTypes = true
        } else {
            panel.allowedFileTypes = ["txt"]
        }
        panel.isExtensionHidden = false
        panel.message = "将这张便签的文字保存为文本文件"
        panel.beginSheetModal(for: window) { [weak self] resp in
            guard let self = self, resp == .OK, let url = panel.url else { return }
            let text = self.textView.string
            do {
                try text.write(to: url, atomically: true, encoding: .utf8)
            } catch {
                let a = NSAlert()
                a.messageText = "保存失败"
                a.informativeText = error.localizedDescription
                a.addButton(withTitle: "好")
                a.runModal()
            }
        }
    }

    // 去掉文件名里的非法字符，避免保存面板报错
    static func safeFileName(_ s: String) -> String {
        let invalid = CharacterSet(charactersIn: "/\\:?%|*\"<>")
        let cleaned = s.components(separatedBy: invalid).joined(separator: "_")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? "便签" : cleaned
    }

    // MARK: 标题栏动作

    private func toggleLock() {
        note.locked.toggle()
        content.header.isLocked = note.locked
        content.resize.isHidden = note.locked || note.collapsed
        content.resize.resizeEnabled = !note.locked
        app?.scheduleSave()
    }

    private func toggleCollapse() {
        // 折叠后正文不可见，查找栏随之关闭
        if !note.collapsed, findBarIsOpen { closeFind() }
        note.collapsed.toggle()
        content.collapsed = note.collapsed
        content.header.isCollapsed = note.collapsed
        content.resize.isHidden = note.locked || note.collapsed
        var f = window.frame
        let ch = NoteContentView.collapsedHeight
        if note.collapsed {
            expandedHeight = f.size.height
            note.height = expandedHeight
            f.origin.y = Self.collapsedWindowY(expandedY: f.origin.y, expandedHeight: expandedHeight, collapsedHeight: ch)
            f.size.height = ch
        } else {
            f.origin.y = Self.storedOriginY(windowY: f.origin.y, collapsed: true,
                                            expandedHeight: expandedHeight, collapsedHeight: ch)
            f.size.height = expandedHeight
            note.height = expandedHeight
        }
        window.setFrame(f, display: true)
        app?.scheduleSave()
    }

    private func showPalette() {
        let menu = NSMenu()
        // 背景配色
        for (i, t) in themes.enumerated() {
            let item = NSMenuItem(title: t.name, action: #selector(pickTheme(_:)), keyEquivalent: "")
            item.tag = i; item.target = self
            item.state = (i == note.theme) ? .on : .off
            item.image = swatchImage(t.bg)
            menu.addItem(item)
        }
        menu.addItem(.separator())

        // 字体颜色子菜单
        let colorSub = NSMenu()
        for (i, c) in textColors.enumerated() {
            let item = NSMenuItem(title: c.name, action: #selector(pickTextColor(_:)), keyEquivalent: "")
            item.tag = i; item.target = self
            item.state = ((c.hex ?? "__theme__") == (note.textColorHex ?? "__theme__")) ? .on : .off
            if let hex = c.hex, let col = colorFromHex(hex) { item.image = swatchImage(col) }
            colorSub.addItem(item)
        }
        let colorItem = menu.addItem(withTitle: "字体颜色", action: nil, keyEquivalent: "")
        colorItem.submenu = colorSub

        menu.addItem(.separator())

        // 字号 / 透明度：两根无级拉杆
        let fontRow = makeSliderView(labelText: "字号", min: 9, max: 64,
                                     value: Double(note.fontSize), action: #selector(fontSizeChanged(_:)))
        fontRow.1.stringValue = String(format: "%.0f pt", note.fontSize)
        fontSizeLabel = fontRow.1
        addSliderRow(fontRow.0, to: menu)

        let opacityRow = makeSliderView(labelText: "透明度", min: 0, max: 100,
                                        value: Double(note.opacity * 100), action: #selector(opacityChanged(_:)))
        opacityRow.1.stringValue = "\(Int(note.opacity * 100))%"
        opacityLabel = opacityRow.1
        addSliderRow(opacityRow.0, to: menu)

        menu.delegate = self
        let p = NSPoint(x: content.header.paletteBtn.frame.minX - 40, y: content.header.paletteBtn.frame.minY - 4)
        menu.popUp(positioning: nil, at: p, in: content.header)
    }

    private func addSliderRow(_ view: NSView, to menu: NSMenu) {
        let item = NSMenuItem()
        item.view = view
        menu.addItem(item)
    }

    private func makeSliderView(labelText: String, min: Double, max: Double,
                                value: Double, action: Selector) -> (NSView, NSTextField) {
        let wrap = NSView(frame: NSRect(x: 0, y: 0, width: 230, height: 30))
        let label = NSTextField(labelWithString: labelText)
        label.frame = NSRect(x: 6, y: 7, width: 46, height: 16)
        label.font = NSFont.systemFont(ofSize: 12)
        label.textColor = .secondaryLabelColor
        wrap.addSubview(label)

        let slider = NSSlider(value: value, minValue: min, maxValue: max,
                              target: self, action: action)
        slider.frame = NSRect(x: 54, y: 5, width: 126, height: 20)
        slider.isContinuous = true
        slider.controlSize = .small
        wrap.addSubview(slider)

        let val = NSTextField(labelWithString: "")
        val.frame = NSRect(x: 184, y: 7, width: 42, height: 16)
        val.font = NSFont.systemFont(ofSize: 12)
        val.textColor = .secondaryLabelColor
        wrap.addSubview(val)
        return (wrap, val)
    }
    private var opacityLabel: NSTextField?
    private var fontSizeLabel: NSTextField?

    @objc private func opacityChanged(_ sender: NSSlider) {
        // 保留 5% 可操作下限，避免完全透明后点不到便签
        let v = max(5, min(100, sender.doubleValue))
        note.opacity = CGFloat(v) / 100.0
        opacityLabel?.stringValue = "\(Int(v))%"
        applyBackground()
        app?.scheduleSave()
    }

    @objc private func fontSizeChanged(_ sender: NSSlider) {
        note.fontSize = max(9, min(64, CGFloat(sender.doubleValue)))
        fontSizeLabel?.stringValue = String(format: "%.0f pt", note.fontSize)
        applyFont()
        app?.scheduleSave()
    }

    @objc private func pickTextColor(_ item: NSMenuItem) {
        let c = textColors[item.tag]
        note.textColorHex = c.hex
        applyTextColor()
        app?.scheduleSave()
    }

    private func showMoreMenu() {
        let menu = NSMenu()
        menu.addItem(withTitle: "重命名…", action: #selector(rename), keyEquivalent: "").target = self
        menu.addItem(withTitle: note.locked ? "解锁位置" : "锁定位置",
                     action: #selector(toggleLockAction), keyEquivalent: "").target = self
        menu.addItem(withTitle: note.collapsed ? "展开" : "折叠",
                     action: #selector(toggleCollapseAction), keyEquivalent: "").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "新建便签", action: #selector(newNote), keyEquivalent: "").target = self
        menu.addItem(withTitle: "删除此便签", action: #selector(deleteSelf), keyEquivalent: "").target = self
        menu.delegate = self
        let p = NSPoint(x: content.header.moreBtn.frame.minX - 120, y: content.header.moreBtn.frame.minY - 4)
        menu.popUp(positioning: nil, at: p, in: content.header)
    }

    @objc private func toggleLockAction() { toggleLock() }
    @objc private func toggleCollapseAction() { toggleCollapse() }
    @objc private func pickTheme(_ item: NSMenuItem) { applyTheme(item.tag) }
    @objc private func newNote() { app?.newNote() }

    // 删除：菜单项 action 仍在 popUp 的调用栈/自动释放池里，若此刻同步移除 controller，
    // 菜单关闭回调会访问已释放的 self（EXC_BAD_ACCESS），且延时保存来不及写入 → 便签“删不掉还退出”。
    // 延迟到下一轮 runloop，等菜单完全关闭、调用栈展开后再删。
    @objc private func deleteSelf() {
        guard let app = app else { return }
        let id = note.id
        DispatchQueue.main.async { app.deleteNote(id: id) }
    }

    @objc private func rename() {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "重命名便签"
        alert.informativeText = "给这张便签起个名字"
        alert.addButton(withTitle: "确定")
        alert.addButton(withTitle: "取消")
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
        field.stringValue = note.title
        alert.accessoryView = field
        if alert.runModal() == .alertFirstButtonReturn {
            note.title = field.stringValue.isEmpty ? "便签" : field.stringValue
            content.header.titleText = note.title
            app?.scheduleSave()
        }
    }

    private func applyTheme(_ i: Int) {
        note.theme = min(max(0, i), themes.count - 1)
        applyStyle()
        app?.scheduleSave()
    }
}

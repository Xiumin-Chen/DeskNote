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

        textView = NoteTextView(frame: NSRect(x: 0, y: 0, width: note.width - 14, height: note.height - 40))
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
        content.header.onPalette = { [weak self] in self?.showPalette() }
        content.header.onMore = { [weak self] in self?.showMoreMenu() }
        content.header.onTitleChanged = { [weak self] title in
            guard let self = self else { return }
            self.note.title = title
            self.app?.scheduleSave()
        }
        // ⌘S / 右键“存储为…” -> 把当前便签纯文字导出为外部 txt 文件
        textView.onSave = { [weak self] in self?.saveToFile() }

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

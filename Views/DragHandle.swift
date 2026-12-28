import AppKit

// MARK: - 标题栏（折叠 / 锁定 / 查找 / 配色 / 更多）

class DragHandle: NSView {
    let chevronBtn = NSButton(frame: .zero)
    let lockBtn = NSButton(frame: .zero)
    let searchBtn = NSButton(frame: .zero)
    let paletteBtn = NSButton(frame: .zero)
    let moreBtn = NSButton(frame: .zero)
    private let dot = NSView(frame: .zero)
    private let titleLabel = NSTextField(frame: .zero)
    private var dragStartMouse: NSPoint = .zero
    private var dragStartOrigin: NSPoint = .zero

    var onCollapse: (() -> Void)?
    var onLock: (() -> Void)?
    var onFind: (() -> Void)?
    var onPalette: (() -> Void)?
    var onMore: (() -> Void)?
    var onTitleChanged: ((String) -> Void)?

    var isLocked = false { didSet { if oldValue != isLocked { updateLockUI() } } }
    var isEditingTitle: Bool { titleLabel.isEditable }   // 标题就地编辑中（此时 Esc 归标题编辑，不关查找栏）
    var isCollapsed = false { didSet { if oldValue != isCollapsed { updateChevron() } } }
    var titleText = "便签" { didSet { if oldValue != titleText { updateTitle() } } }
    var titleOverrideColor: NSColor? {   // 字体颜色选择后标题同步
        didSet { if oldValue != titleOverrideColor { updateTitle() } }
    }
    var tintColor: NSColor = .secondaryLabelColor {
        didSet {
            if oldValue != tintColor { updateTitle(); updateDot(); updateLockUI() }
        }
    }

    // 缓存 SF Symbol 图片，避免每次刷新样式都重新创建
    private static let chevronDownImage = NSImage(systemSymbolName: "chevron.down", accessibilityDescription: nil)
    private static let chevronRightImage = NSImage(systemSymbolName: "chevron.right", accessibilityDescription: nil)
    private static let lockFillImage = NSImage(systemSymbolName: "lock.fill", accessibilityDescription: nil)
    private static let lockOpenImage = NSImage(systemSymbolName: "lock.open", accessibilityDescription: nil)
    private static let searchImage = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: "查找")
    private static let paletteImage = NSImage(systemSymbolName: "paintpalette", accessibilityDescription: nil)
    private static let moreImage = NSImage(systemSymbolName: "ellipsis.circle", accessibilityDescription: nil)

    private func setup() {
        wantsLayer = true
        layer?.cornerRadius = 6

        let buttons: [(NSButton, Selector)] = [
            (chevronBtn, #selector(collapseTapped)),
            (lockBtn, #selector(lockTapped)),
            (searchBtn, #selector(searchTapped)),
            (paletteBtn, #selector(paletteTapped)),
            (moreBtn, #selector(moreTapped)),
        ]
        for (b, action) in buttons {
            b.title = ""   // 清掉默认 "Button" 文字，否则显示为 "Bu"
            b.bezelStyle = .regularSquare
            b.isBordered = false
            b.imageScaling = .scaleProportionallyDown
            b.contentTintColor = tintColor
            b.target = self
            b.action = action
            addSubview(b)
        }

        searchBtn.image = Self.searchImage
        searchBtn.toolTip = "查找（⌘F）"
        paletteBtn.image = Self.paletteImage
        moreBtn.image = Self.moreImage

        dot.wantsLayer = true
        dot.layer?.cornerRadius = 3.5
        addSubview(dot)

        titleLabel.isEditable = false
        titleLabel.isSelectable = false
        titleLabel.isEnabled = false   // 平时鼠标穿透，标题栏空白处仍可拖拽；双击时才开启编辑
        titleLabel.isBezeled = false
        titleLabel.drawsBackground = false
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.delegate = self
        titleLabel.target = self
        titleLabel.action = #selector(titleEditingDone)
        addSubview(titleLabel)

        updateTitle(); updateDot(); updateChevron(); updateLockUI()
    }

    override init(frame frameRect: NSRect) { super.init(frame: frameRect); setup() }
    required init?(coder: NSCoder) { super.init(coder: coder); setup() }

    override func layout() {
        super.layout()
        let w = bounds.width, h = bounds.height
        let by = (h - 20) / 2
        chevronBtn.frame = NSRect(x: 6, y: by, width: 20, height: 20)
        dot.frame = NSRect(x: 30, y: (h - 7) / 2, width: 7, height: 7)
        // 右侧四个按钮：锁定、查找、配色、更多（各 20pt 宽，步距 24pt，间隔 4pt）
        titleLabel.frame = NSRect(x: 44, y: by, width: max(16, w - 44 - 106), height: 20)
        lockBtn.frame = NSRect(x: w - 98, y: by, width: 20, height: 20)
        searchBtn.frame = NSRect(x: w - 74, y: by, width: 20, height: 20)
        paletteBtn.frame = NSRect(x: w - 50, y: by, width: 20, height: 20)
        moreBtn.frame = NSRect(x: w - 26, y: by, width: 20, height: 20)
    }

    private func updateTitle() {
        titleLabel.attributedStringValue = NSAttributedString(string: titleText, attributes: [
            .font: NSFont.systemFont(ofSize: 13, weight: .medium),
            .foregroundColor: titleOverrideColor ?? tintColor
        ])
    }
    private func updateDot() { dot.layer?.backgroundColor = tintColor.cgColor }
    private func updateChevron() {
        chevronBtn.image = isCollapsed ? Self.chevronRightImage : Self.chevronDownImage
        updateSearchButton()
    }
    // 折叠态正文不可见，搜索按钮置灰（与 ⌘F 在折叠态不弹栏保持一致）；
    // 置灰用降透明度，不依赖 AppKit 对禁用票面按钮的自动变暗
    private func updateSearchButton() {
        searchBtn.isEnabled = !isCollapsed
        searchBtn.contentTintColor = isCollapsed ? tintColor.withAlphaComponent(0.35) : tintColor
        searchBtn.toolTip = isCollapsed ? "展开后可查找" : "查找（⌘F）"
    }
    private func updateLockUI() {
        lockBtn.image = isLocked ? Self.lockFillImage : Self.lockOpenImage
        lockBtn.contentTintColor = isLocked ? .systemBlue : tintColor
        updateSearchButton()
        paletteBtn.contentTintColor = tintColor
        moreBtn.contentTintColor = tintColor
        chevronBtn.contentTintColor = tintColor
    }

    @objc private func collapseTapped() { onCollapse?() }
    @objc private func lockTapped() { onLock?() }
    @objc private func searchTapped() { onFind?() }
    @objc private func paletteTapped() { onPalette?() }
    @objc private func moreTapped() { onMore?() }

    override func mouseDown(with event: NSEvent) {
        // 双击标题文字 → 就地编辑（其余区域仍用于拖拽）
        if event.clickCount == 2 {
            let p = convert(event.locationInWindow, from: nil)
            if titleLabel.frame.contains(p) { beginTitleEdit(); return }
        }
        if isLocked { return }   // 锁定位置后标题栏不再拖动
        super.mouseDown(with: event)
        // 记录按下瞬间的鼠标屏幕坐标与窗口原点，后续用绝对差值定位，避免 delta 累加的方向错乱
        dragStartMouse = NSEvent.mouseLocation
        dragStartOrigin = window?.frame.origin ?? .zero
    }
    override func mouseDragged(with event: NSEvent) {
        if isLocked { return }
        super.mouseDragged(with: event)
        guard let w = window else { return }
        let mouse = NSEvent.mouseLocation
        var f = w.frame
        f.origin.x = dragStartOrigin.x + (mouse.x - dragStartMouse.x)
        f.origin.y = dragStartOrigin.y + (mouse.y - dragStartMouse.y)
        w.setFrame(f, display: false)
    }

    // MARK: 标题就地编辑
    private func beginTitleEdit() {
        guard let w = window else { return }
        titleLabel.stringValue = titleText
        titleLabel.isEnabled = true
        titleLabel.isEditable = true
        titleLabel.isSelectable = true
        titleLabel.isBezeled = true
        titleLabel.bezelStyle = .roundedBezel
        titleLabel.drawsBackground = true
        titleLabel.backgroundColor = .controlBackgroundColor
        w.makeKey()
        w.makeFirstResponder(titleLabel)
        titleLabel.selectText(self)
    }
    @objc private func titleEditingDone() { endTitleEdit() }
    fileprivate func endTitleEdit() {
        guard titleLabel.isEditable else { return }
        let raw = titleLabel.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let final = raw.isEmpty ? "便签" : raw
        titleLabel.isEditable = false
        titleLabel.isSelectable = false
        titleLabel.isEnabled = false
        titleLabel.isBezeled = false
        titleLabel.drawsBackground = false
        titleText = final              // didSet 会刷新带样式的显示
        onTitleChanged?(final)
        if let w = window { w.makeFirstResponder(nil) }
    }
}

extension DragHandle: NSTextFieldDelegate {
    // 回车提交、失焦、Esc 取消都会走这里
    func controlTextDidEndEditing(_ obj: Notification) {
        let movement = (obj.userInfo?["NSTextMovement"] as? NSNumber)?.intValue ?? 0
        if movement == NSTextMovement.cancel.rawValue {
            titleLabel.stringValue = titleText   // Esc：恢复原值
        }
        endTitleEdit()
    }
}

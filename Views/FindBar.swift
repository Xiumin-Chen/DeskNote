import AppKit

// MARK: - 查找栏（浮在正文右上角，不参与正文布局）

final class FindBar: NSView, NSTextFieldDelegate {
    static let barHeight: CGFloat = 28
    /// 搜索关键词最多 15 个字
    static let maxQueryLength = 15

    let field = NSTextField()
    let countLabel = NSTextField(labelWithString: "")
    let upBtn = NSButton(frame: .zero)
    let downBtn = NSButton(frame: .zero)
    let closeBtn = NSButton(frame: .zero)

    var onSearch: ((String) -> Void)?
    var onNext: (() -> Void)?
    var onPrevious: (() -> Void)?
    var onClose: (() -> Void)?

    private static let upImage = NSImage(systemSymbolName: "chevron.up", accessibilityDescription: "上一个")
    private static let downImage = NSImage(systemSymbolName: "chevron.down", accessibilityDescription: "下一个")
    private static let closeImage = NSImage(systemSymbolName: "xmark", accessibilityDescription: "关闭")

    private var tint: NSColor = .textColor

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 8
        layer?.borderWidth = 1

        // 输入框不用系统 bezel（bezel 跟随系统外观，深墨主题下发白突兀），改为按主题自绘底与边框
        field.isBordered = false
        field.isBezeled = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = NSFont.systemFont(ofSize: 13)
        field.delegate = self
        field.cell?.usesSingleLineMode = true
        field.cell?.lineBreakMode = .byTruncatingTail
        field.wantsLayer = true
        field.layer?.cornerRadius = 5
        field.layer?.borderWidth = 1
        field.layer?.masksToBounds = true
        addSubview(field)

        countLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        countLabel.alignment = .right
        countLabel.stringValue = "0/0"
        addSubview(countLabel)

        let buttons: [(NSButton, NSImage?, Selector, String)] = [
            (upBtn, Self.upImage, #selector(upTapped), "上一个（⇧↩）"),
            (downBtn, Self.downImage, #selector(downTapped), "下一个（↩）"),
            (closeBtn, Self.closeImage, #selector(closeTapped), "关闭（Esc）"),
        ]
        for (b, img, action, tip) in buttons {
            b.title = ""
            b.image = img
            b.isBordered = false
            b.imagePosition = .imageOnly
            b.imageScaling = .scaleProportionallyDown
            b.toolTip = tip
            b.target = self
            b.action = action
            addSubview(b)
        }
        apply(theme: themes[0])
    }
    required init?(coder: NSCoder) { fatalError() }

    // 配色全部由主题推导：底色用便签色，文字/图标用主题前景色
    func apply(theme: Theme) {
        tint = theme.fg
        layer?.backgroundColor = theme.bg.cgColor
        layer?.borderColor = theme.fg.withAlphaComponent(0.22).cgColor
        field.textColor = theme.fg
        field.layer?.backgroundColor = theme.fg.withAlphaComponent(0.07).cgColor
        field.layer?.borderColor = theme.fg.withAlphaComponent(0.28).cgColor
        field.placeholderAttributedString = NSAttributedString(string: "查找", attributes: [
            .font: NSFont.systemFont(ofSize: 13),
            .foregroundColor: theme.fg.withAlphaComponent(0.45),
        ])
        upBtn.contentTintColor = theme.fg
        downBtn.contentTintColor = theme.fg
        closeBtn.contentTintColor = theme.fg
    }

    /// 显示 "当前/总数"；无匹配时用 noMatch 色并禁用上下按钮；关键词为空时计数留空
    func setCount(current: Int, total: Int, hasQuery: Bool, noMatch: NSColor) {
        if hasQuery {
            countLabel.stringValue = "\(total == 0 ? 0 : current + 1)/\(total)"
            countLabel.textColor = total == 0 ? noMatch : tint.withAlphaComponent(0.8)
        } else {
            countLabel.stringValue = ""
            countLabel.textColor = tint.withAlphaComponent(0.8)
        }
        upBtn.isEnabled = total > 0
        downBtn.isEnabled = total > 0
    }

    func focus(in window: NSWindow?) {
        window?.makeFirstResponder(field)
        field.selectText(self)
        // 字段编辑器的插入点颜色跟主题前景色走，深墨主题下仍是浅色
        if let ed = field.currentEditor() as? NSTextView { ed.insertionPointColor = tint }
    }

    override func layout() {
        super.layout()
        let w = bounds.width, h = bounds.height
        closeBtn.frame = NSRect(x: w - 28, y: (h - 20) / 2, width: 22, height: 20)
        downBtn.frame = NSRect(x: w - 50, y: (h - 20) / 2, width: 22, height: 20)
        upBtn.frame = NSRect(x: w - 72, y: (h - 20) / 2, width: 22, height: 20)
        // 窄便签时依次压缩/隐藏计数，优先保证输入框可用
        let countW: CGFloat = w >= 260 ? 46 : (w >= 170 ? 34 : 0)
        countLabel.isHidden = countW == 0
        countLabel.frame = NSRect(x: w - 76 - countW, y: (h - 14) / 2, width: max(0, countW - 4), height: 14)
        let fieldRight = countW > 0 ? countLabel.frame.minX - 4 : w - 76
        field.frame = NSRect(x: 6, y: (h - 20) / 2, width: max(24, fieldRight - 6), height: 20)
    }

    @objc private func upTapped() { onPrevious?() }
    @objc private func downTapped() { onNext?() }
    @objc private func closeTapped() { onClose?() }

    // MARK: NSTextFieldDelegate

    // 输入防抖交给控制器，这里只转发；超过 15 字时截断（输入法组合中途先不截，等上屏后再截）
    func controlTextDidChange(_ obj: Notification) {
        if let ed = field.currentEditor() as? NSTextView {
            if ed.hasMarkedText() { onSearch?(field.stringValue); return }
            let limited = FindSearch.limited(field.stringValue, max: Self.maxQueryLength)
            if limited != field.stringValue {
                field.stringValue = limited
                // 光标夹在截断后的长度内：末尾输入落在末尾，中间插入时停在插入点附近
                let len = (limited as NSString).length
                ed.selectedRange = NSRange(location: min(ed.selectedRange().location, len), length: 0)
            }
            onSearch?(limited)
        } else {
            let limited = FindSearch.limited(field.stringValue, max: Self.maxQueryLength)
            if limited != field.stringValue { field.stringValue = limited }
            onSearch?(limited)
        }
    }

    // 回车 / Tab 跳下一个，⇧回车 / ⇧Tab 跳上一个：在字段编辑器把它们当"结束编辑"之前截下来
    //（Esc 由 NoteWindow 在窗口层统一拦截，这里不再处理 cancelOperation）
    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        switch commandSelector {
        case #selector(NSResponder.insertNewline(_:)), #selector(NSResponder.insertTab(_:)):
            onNext?(); return true
        case #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)), #selector(NSResponder.insertBacktab(_:)):
            onPrevious?(); return true
        default:
            return false
        }
    }
}

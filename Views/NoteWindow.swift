import AppKit

// MARK: - 窗口

class NoteWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    // 文本撤销走 NSTextView 自身的撤销栈（allowsUndo + 其 undoManager），
    // 与窗口的 undoManager 无关，故此处不覆写。

    // 点击便签时临时浮到普通窗口之上，焦点离开后自动落回桌面层
    private(set) var temporarilyRaised = false
    var baseLevel: NSWindow.Level = .floating

    func raiseTemporarily() {
        // 已处于常驻置顶模式（floatMode）时无需临时提升
        guard !UserDefaults.standard.bool(forKey: "floatMode") else { return }
        guard !temporarilyRaised else { return }
        temporarilyRaised = true
        level = .floating
    }

    func restoreLevel() {
        guard temporarilyRaised else { return }
        temporarilyRaised = false
        level = baseLevel
    }

    func resetTemporaryState() {
        temporarilyRaised = false
    }

    // ⌘F 查找 / Esc 关闭查找：桌面层 accessory 窗口里快捷键未必能送到第一响应者
    //（焦点可能在查找栏的字段编辑器里），统一在窗口层拦截；返回 true 表示已处理
    var keyShortcutHandler: ((NSEvent) -> Bool)?

    // accessory 应用的桌面层窗口不会自动激活/成为 key，点进去打不了字也拖不动。
    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, let handler = keyShortcutHandler, handler(event) { return }
        if event.type == .leftMouseDown || event.type == .rightMouseDown {
            if !NSApp.isActive { NSApp.activate(ignoringOtherApps: true) }
            if !isKeyWindow { makeKey() }
            raiseTemporarily()
        }
        super.sendEvent(event)
    }
}

// 桌面层 accessory 窗口里，系统粘贴板快捷键有时送不到第一响应者。
// 显式拦截 ⌘C/⌘X/⌘V/⌘A 并直接操作粘贴板，保证复制/粘贴可靠。
class NoteTextView: NSTextView {
    // ⌘S 导出当前便签为外部文件，由控制器填充具体实现
    var onSave: (() -> Void)?
    // 右键菜单"查找…"，由控制器填充具体实现
    var onFind: (() -> Void)?

    override func keyDown(with event: NSEvent) {
        let cmd = event.modifierFlags.contains(.command)
        if cmd, let ch = event.characters?.lowercased() {
            switch ch {
            case "c": copy(self); return
            case "x": cut(self); return
            case "v": paste(self); return
            case "a": selectAll(self); return
            case "s": onSave?(); return
            case "z":
                // 桌面层 accessory 窗口里 ⌘Z 同样可能送不到第一响应者，显式走 undoManager，
                // 连续输入会被 NSTextView 自动归并到同一 undo 栈，支持一直向上撤销。
                if event.modifierFlags.contains(.shift) {
                    undoManager?.redo()
                } else {
                    undoManager?.undo()
                }
                return
            default: break
            }
        }
        super.keyDown(with: event)
    }
    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        super.mouseDown(with: event)
    }
    // 右键菜单也提供复制/粘贴，兼容鼠标操作
    override func menu(for event: NSEvent) -> NSMenu? {
        let m = NSMenu()
        let undo = m.addItem(withTitle: "撤销", action: #selector(doUndo), keyEquivalent: "⌘Z")
        undo.isEnabled = undoManager?.canUndo ?? false
        let redo = m.addItem(withTitle: "重做", action: #selector(doRedo), keyEquivalent: "⇧⌘Z")
        redo.isEnabled = undoManager?.canRedo ?? false
        m.addItem(.separator())
        m.addItem(withTitle: "剪切", action: #selector(cut(_:)), keyEquivalent: "⌘X")
        m.addItem(withTitle: "复制", action: #selector(copy(_:)), keyEquivalent: "⌘C")
        m.addItem(withTitle: "粘贴", action: #selector(paste(_:)), keyEquivalent: "⌘V")
        m.addItem(withTitle: "全选", action: #selector(selectAll(_:)), keyEquivalent: "⌘A")
        m.addItem(withTitle: "查找…", action: #selector(doFind), keyEquivalent: "⌘F")
        m.addItem(.separator())
        m.addItem(withTitle: "存储为…", action: #selector(doSave), keyEquivalent: "⌘S")
        for item in m.items { item.target = self }
        return m
    }
    @objc private func doUndo() { undoManager?.undo() }
    @objc private func doRedo() { undoManager?.redo() }
    @objc private func doSave() { onSave?() }
    @objc private func doFind() { onFind?() }
}

import AppKit
import ServiceManagement
import CoreGraphics

// MARK: - AppDelegate

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem!
    private var controllers: [String: NoteController] = [:]
    private var saveTimer: Timer?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let notes = Store.load()
        for n in notes { controllers[n.id] = NoteController(note: n, app: self) }

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = NSImage(systemSymbolName: "note.text", accessibilityDescription: "桌面便签")
        statusItem.menu = buildMenu()
        statusItem.menu?.delegate = self

        saveNow()
        Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in self?.saveNow() }
        NotificationCenter.default.addObserver(self, selector: #selector(appWillTerminate),
                                               name: NSApplication.willTerminateNotification, object: nil)
    }

    private func buildMenu() -> NSMenu {
        let m = NSMenu()
        m.addItem(withTitle: "新建便签", action: #selector(newNote), keyEquivalent: "n").target = self
        m.addItem(.separator())
        let auto = m.addItem(withTitle: "开机自启动", action: #selector(toggleAutoLaunch), keyEquivalent: "")
        auto.target = self
        auto.state = autoLaunchEnabled ? .on : .off
        m.addItem(.separator())
        m.addItem(withTitle: "退出", action: #selector(quit), keyEquivalent: "q").target = self
        return m
    }

    private var autoLaunchEnabled: Bool {
        if #available(macOS 13.0, *) {
            return SMAppService.mainApp.status == .enabled
        }
        return false
    }
    @objc private func toggleAutoLaunch() {
        if #available(macOS 13.0, *) {
            let svc = SMAppService.mainApp
            do {
                if svc.status == .enabled {
                    try svc.unregister()
                } else {
                    try svc.register()
                }
            } catch {
                let alert = NSAlert()
                alert.messageText = "开机自启动设置失败"
                alert.informativeText = "\(error.localizedDescription)\n请在 系统设置 → 通用 → 登录项与扩展 中手动添加 DeskNote。"
                alert.addButton(withTitle: "好")
                alert.runModal()
            }
            statusItem.menu?.item(withTitle: "开机自启动")?.state = autoLaunchEnabled ? .on : .off
        }
    }

    @objc func newNote() {
        var n = Note.new()
        // 屏幕中央已有便签时轻微错开，避免多张完全重叠
        var shift = 0
        while shift < 20, controllers.values.contains(where: {
            abs($0.note.x - n.x) < 10 && abs($0.note.y - n.y) < 10
        }) {
            shift += 1
            n.x += 24
            n.y -= 24
        }
        let c = NoteController(note: n, app: self)
        controllers[n.id] = c
        NSApp.activate(ignoringOtherApps: true)
        c.window.makeKey()
        scheduleSave()
    }

    func deleteNote(id: String) {
        guard let c = controllers.removeValue(forKey: id) else { return }
        // 先摘掉 delegate，避免 close 过程中回调访问正在释放的对象
        c.window.delegate = nil
        c.window.close()
        // 立即落盘，确保删除不会被延时保存或意外退出抵消
        saveNow()
    }

    @objc private func toggleVisible() {
        let visible = controllers.values.contains { $0.window.isVisible }
        for c in controllers.values {
            if visible { c.window.orderOut(nil) } else { c.window.orderFrontRegardless() }
        }
    }

    @objc private func toggleLevel() {
        let on = !(UserDefaults.standard.bool(forKey: "floatMode"))
        UserDefaults.standard.set(on, forKey: "floatMode")
        for c in controllers.values { applyLevel(to: c.window) }
        statusItem.menu?.item(withTitle: "贴在桌面（不挡窗口）")?.state = on ? .off : .on
    }

    func applyLevel(to window: NSWindow) {
        guard let w = window as? NoteWindow else { return }
        // 切换模式时清掉临时提升状态，避免下次失焦误落回
        w.resetTemporaryState()
        if UserDefaults.standard.bool(forKey: "floatMode") {
            w.level = .floating
        } else {
            let justAboveDesktop = Int(CGWindowLevelForKey(.desktopIconWindow)) + 1
            w.baseLevel = NSWindow.Level(rawValue: justAboveDesktop)
            w.level = w.baseLevel
        }
    }

    @objc private func fontDown() { adjustFontSize(-1) }
    @objc private func fontUp()   { adjustFontSize(+1) }
    private func adjustFontSize(_ delta: CGFloat) {
        for c in controllers.values {
            c.note.fontSize = max(9, min(64, c.note.fontSize + delta)); c.applyStyle()
        }
        saveDefaults(); scheduleSave()
    }
    @objc private func alphaDown() { adjustOpacity(-0.08) }
    @objc private func alphaUp()   { adjustOpacity(+0.08) }
    private func adjustOpacity(_ delta: CGFloat) {
        for c in controllers.values {
            c.note.opacity = max(0.05, min(1.0, c.note.opacity + delta)); c.applyStyle()
        }
        saveDefaults(); scheduleSave()
    }
    @objc private func setTheme(_ sender: NSMenuItem) {
        let i = sender.tag
        for c in controllers.values { c.note.theme = i; c.applyStyle() }
        UserDefaults.standard.set(i, forKey: "defaultTheme")
        for item in sender.menu?.items ?? [] { item.state = item.tag == i ? .on : .off }
        scheduleSave()
    }
    @objc private func quit() { NSApp.terminate(nil) }

    func scheduleSave() {
        saveTimer?.invalidate()
        saveTimer = Timer.scheduledTimer(withTimeInterval: 0.6, repeats: false) { [weak self] _ in self?.saveNow() }
    }
    private func saveNow() {
        for c in controllers.values { c.syncFromWindow() }
        Store.save(controllers.values.map { $0.note })
    }
    private func saveDefaults() {
        guard let c = controllers.values.first else { return }
        let d = UserDefaults.standard
        d.set(c.note.fontSize, forKey: "defaultFontSize")
        d.set(c.note.opacity, forKey: "defaultOpacity")
        d.set(c.note.borderWidth, forKey: "defaultBorderWidth")
        d.set(c.note.width, forKey: "defaultWidth")
        d.set(c.note.height, forKey: "defaultHeight")
    }
    @objc private func appWillTerminate() { saveTimer?.invalidate(); saveNow() }
    func menuWillOpen(_ menu: NSMenu) {
        saveNow()
        menu.item(withTitle: "开机自启动")?.state = autoLaunchEnabled ? .on : .off
    }
}

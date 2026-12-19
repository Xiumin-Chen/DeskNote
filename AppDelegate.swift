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

        // 仅在首次启动（尚未生成 notes.json）时立即落盘；之后改为变更驱动保存
        if !FileManager.default.fileExists(atPath: Store.file.path) { saveNow() }
        NotificationCenter.default.addObserver(self, selector: #selector(appWillTerminate),
                                               name: NSApplication.willTerminateNotification, object: nil)
    }

    private func buildMenu() -> NSMenu {
        let m = NSMenu()
        m.addItem(withTitle: "新建便签", action: #selector(newNote), keyEquivalent: "n").target = self
        m.addItem(withTitle: "清除所有便签", action: #selector(clearAllNotes), keyEquivalent: "").target = self
        m.addItem(.separator())
        let auto = m.addItem(withTitle: "开机自启动", action: #selector(toggleAutoLaunch), keyEquivalent: "")
        auto.target = self
        auto.state = autoLaunchEnabled ? .on : .off
        m.addItem(withTitle: "检查更新", action: #selector(checkForUpdates), keyEquivalent: "").target = self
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

    // MARK: 检查更新
    private static let releasesAPI = "https://api.github.com/repos/Xiumin-Chen/DeskNote/releases/latest"
    private var checkingUpdate = false

    private var localVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }

    // 语义化版本比较：v1.2 > v1.10 之类的 numeric 比较，忽略前导 v
    private func version(_ s: String, greaterThan other: String) -> Bool {
        let norm = { (x: String) in x.trimmingCharacters(in: .whitespaces)
            .replacingOccurrences(of: "v", with: "", options: .caseInsensitive) }
        return norm(s).compare(norm(other), options: .numeric) == .orderedDescending
    }

    @objc private func checkForUpdates() {
        guard !checkingUpdate else { return }
        checkingUpdate = true
        NSApp.activate(ignoringOtherApps: true)

        guard let url = URL(string: Self.releasesAPI) else { checkingUpdate = false; return }
        var req = URLRequest(url: url)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.timeoutInterval = 20

        URLSession.shared.dataTask(with: req) { [weak self] data, resp, error in
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.checkingUpdate = false
                if let error = error {
                    self.updateAlert(title: "检查更新失败", message: "无法连接 GitHub：\(error.localizedDescription)")
                    return
                }
                guard let data = data,
                      let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                      let tag = json["tag_name"] as? String else {
                    self.updateAlert(title: "检查更新失败", message: "未能解析版本信息，请稍后重试。")
                    return
                }
                if self.version(tag, greaterThan: self.localVersion) {
                    let assets = json["assets"] as? [[String: Any]] ?? []
                    let dmg = assets.first { ($0["name"] as? String)?.lowercased().hasSuffix(".dmg") == true }
                    let url = dmg?["browser_download_url"] as? String
                    let note = (json["body"] as? String).flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    self.askUpdate(tag: tag, dmgURL: url, releaseNotes: note)
                } else {
                    self.updateAlert(title: "已是最新版本",
                                     message: "当前版本 \(self.localVersion)，已是最新（GitHub: \(tag)）。")
                }
            }
        }.resume()
    }

    private func askUpdate(tag: String, dmgURL: String?, releaseNotes: String?) {
        let a = NSAlert()
        a.messageText = "发现新版本 \(tag)"
        var info = "当前版本 \(localVersion)，可更新到 \(tag)。"
        if let notes = releaseNotes, !notes.isEmpty {
            info += "\n\n更新内容：\n" + String(notes.prefix(500))
        }
        a.informativeText = info
        a.addButton(withTitle: "下载并安装")
        a.addButton(withTitle: "稍后再说")
        let answer = a.runModal()
        guard answer == .alertFirstButtonReturn else { return }
        if let url = dmgURL {
            downloadAndOpenDMG(url)
        } else {
            NSWorkspace.shared.open(URL(string: "https://github.com/Xiumin-Chen/DeskNote/releases/latest")!)
        }
    }

    private func downloadAndOpenDMG(_ urlString: String) {
        guard let url = URL(string: urlString) else { return }
        let a = NSAlert()
        a.messageText = "正在下载安装包"
        a.informativeText = "下载完成后会自动打开 DMG，请将 DeskNote 拖入“应用程序”完成安装。"
        a.addButton(withTitle: "好的")
        a.runModal()

        let task = URLSession.shared.downloadTask(with: url) { [weak self] tmp, _, error in
            DispatchQueue.main.async {
                guard let self = self else { return }
                if let error = error {
                    self.updateAlert(title: "下载失败", message: error.localizedDescription)
                    return
                }
                guard let tmp = tmp else {
                    self.updateAlert(title: "下载失败", message: "未获取到安装文件。")
                    return
                }
                let dest = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first!
                    .appendingPathComponent("DeskNote-latest.dmg")
                try? FileManager.default.removeItem(at: dest)
                do {
                    try FileManager.default.moveItem(at: tmp, to: dest)
                    NSWorkspace.shared.open(dest)   // 挂载 DMG
                } catch {
                    self.updateAlert(title: "保存失败", message: error.localizedDescription)
                }
            }
        }
        task.resume()
    }

    private func updateAlert(title: String, message: String) {
        let a = NSAlert()
        a.messageText = title
        a.informativeText = message
        a.addButton(withTitle: "好")
        a.runModal()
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

    // 清除所有便签：二次确认后才真正删除，默认聚焦“取消”防误触
    @objc private func clearAllNotes() {
        let count = controllers.count
        if count == 0 {
            updateAlert(title: "没有便签", message: "当前没有可清除的便签。")
            return
        }
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "清除所有便签？"
        alert.informativeText = "将删除全部 \(count) 张便签及其文字内容，此操作不可撤销。建议先用 ⌘S 导出需要保留的内容。"
        alert.addButton(withTitle: "清除全部")
        alert.addButton(withTitle: "取消")
        // 让“取消”成为默认按钮：清掉第一个按钮的回车，把回车给“取消”
        alert.buttons[0].keyEquivalent = ""
        alert.buttons[1].keyEquivalent = "\r"
        // 只有点第一个按钮（清除全部）才执行；点“取消”或 Esc 直接返回
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        // 先摘掉所有 delegate 并关闭窗口，再清空集合，避免 close 回调访问正在释放的对象
        for c in controllers.values {
            c.window.delegate = nil
            c.window.close()
        }
        controllers.removeAll()
        saveTimer?.invalidate()
        saveTimer = nil
        Store.save([])   // 立即落盘为空，重启后不再出现旧便签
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

    @objc private func quit() { NSApp.terminate(nil) }

    func scheduleSave() {
        // 复用同一个单次定时器做防抖，避免每次输入/拖动都重建 Timer
        if let timer = saveTimer {
            timer.fireDate = Date(timeIntervalSinceNow: 0.6)
            return
        }
        saveTimer = Timer.scheduledTimer(withTimeInterval: 0.6, repeats: false) { [weak self] _ in
            self?.saveTimer = nil
            self?.saveNow()
        }
    }
    private func saveNow() {
        saveTimer?.invalidate()
        saveTimer = nil
        for c in controllers.values { c.syncFromWindow() }
        Store.save(controllers.values.map { $0.note })
    }
    @objc private func appWillTerminate() { saveTimer?.invalidate(); saveTimer = nil; saveNow() }
    func menuWillOpen(_ menu: NSMenu) {
        saveNow()
        menu.item(withTitle: "开机自启动")?.state = autoLaunchEnabled ? .on : .off
    }
}

import AppKit
import ServiceManagement
import CoreGraphics
import CryptoKit

// MARK: - AppDelegate

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem!
    private var controllers: [String: NoteController] = [:]
    private var saveTimer: Timer?
    private var strandedCheckTimer: Timer?
    // 保存失败只提示一次：每次按键都会触发保存，磁盘满时不能连环弹框
    private var saveFailureReported = false
    private var quitPromptVisible = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        let loaded = Store.load()
        for n in loaded.notes { controllers[n.id] = NoteController(note: n, app: self) }

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = NSImage(systemSymbolName: "note.text", accessibilityDescription: "桌面便签")
        statusItem.menu = buildMenu()
        statusItem.menu?.delegate = self

        // 仅在首次启动（尚未生成 notes.json）时立即落盘；之后改为变更驱动保存
        if !FileManager.default.fileExists(atPath: Store.file.path) { saveNow() }
        // 读取时发现问题：等启动流程走完再提示，不在启动回调里直接弹框
        if let issue = loaded.issue {
            DispatchQueue.main.async { [weak self] in self?.showLoadIssue(issue) }
        }
        // 开机自启动时外接显示器常要过几秒才被系统识别，过早检查会把那块屏上的便签误判成屏幕外
        scheduleStrandedNotesCheck(after: 3)
        NotificationCenter.default.addObserver(self, selector: #selector(screenParametersChanged),
                                               name: NSApplication.didChangeScreenParametersNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(appWillTerminate),
                                               name: NSApplication.willTerminateNotification, object: nil)
    }

    // MARK: 读取文件时发现问题

    private func showLoadIssue(_ issue: Store.LoadIssue) {
        let a = NSAlert()
        a.alertStyle = .warning
        a.messageText = "读取便签时发现问题"
        var lines: [String] = []
        if issue.isUnreadableFile {
            lines.append("便签文件无法读取或解析。")
        } else {
            lines.append("有 \(issue.unreadableCount) 张便签的数据无法解析，已跳过。")
        }
        if issue.recoveredFromBackup {
            lines.append("已改用上一份自动备份 notes.json.bak 里的内容。")
        } else if issue.isUnreadableFile {
            lines.append("已重新创建一张空白便签。")
        }
        if let url = issue.preservedURL {
            lines.append("出问题的原文件已原样备份到：\n\(url.path)")
            a.addButton(withTitle: "在访达中显示")
        }
        a.informativeText = lines.joined(separator: "\n\n")
        a.addButton(withTitle: "好")
        NSApp.activate(ignoringOtherApps: true)
        // 有“在访达中显示”时它是第一个按钮，回车默认点它；把回车改给“好”
        a.buttons.last?.keyEquivalent = "\r"
        if a.buttons.count == 2 { a.buttons[0].keyEquivalent = "" }
        if a.runModal() == .alertFirstButtonReturn, let url = issue.preservedURL {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        }
    }

    // MARK: 屏幕外的便签

    // 换过显示器布局后，存盘的坐标可能落在所有屏幕之外（看不到也点不到）。延时检查而不是立刻做：
    // 开机自启动时外接显示器常要过几秒才被系统识别。
    private func scheduleStrandedNotesCheck(after delay: TimeInterval) {
        strandedCheckTimer?.invalidate()
        strandedCheckTimer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
            self?.strandedCheckTimer = nil
            self?.bringStrandedNotesOnScreen()
        }
    }

    // 显示器插拔、分辨率变化都会发这个通知，而且常常连着来好几个，同样用延时合并成一次
    @objc private func screenParametersChanged() { scheduleStrandedNotesCheck(after: 1) }

    func bringStrandedNotesOnScreen() {
        let screenFrames = NSScreen.screens.map { $0.frame }
        // 完全不与任何屏幕相交的才算“找不回”；故意贴边只露出半张的便签保持原样
        let stranded = controllers.values
            .filter { Self.isOffAllScreens($0.window.frame, screenFrames: screenFrames) }
            .sorted { $0.note.id < $1.note.id }
        guard !stranded.isEmpty,
              let visible = NSScreen.screens.first?.visibleFrame ?? NSScreen.main?.visibleFrame else { return }
        for (i, c) in stranded.enumerated() {
            // 挪到主屏里离原位置最近的边上；多张同时救回时逐张错开，避免叠成一摞
            var f = Self.frameMovedInside(c.window.frame, bounds: visible)
            f.origin.x += CGFloat(i) * 24
            f.origin.y += CGFloat(i) * 24
            f = Self.frameMovedInside(f, bounds: visible)
            c.window.setFrame(f, display: false)
        }
        scheduleSave()
    }

    static func isOffAllScreens(_ frame: NSRect, screenFrames: [NSRect]) -> Bool {
        for screen in screenFrames {
            let overlap = screen.intersection(frame)
            if !overlap.isNull && overlap.width > 0 && overlap.height > 0 { return false }
        }
        return true
    }

    /// 把 frame 平移进 bounds（必要时缩小到 bounds 大小），保持尽量靠近原位置
    static func frameMovedInside(_ frame: NSRect, bounds: NSRect) -> NSRect {
        var f = frame
        f.size.width = min(f.width, bounds.width)
        f.size.height = min(f.height, bounds.height)
        f.origin.x = min(max(f.origin.x, bounds.minX), bounds.maxX - f.size.width)
        f.origin.y = min(max(f.origin.y, bounds.minY), bounds.maxY - f.size.height)
        return f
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
    static func version(_ s: String, greaterThan other: String) -> Bool {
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
                if Self.version(tag, greaterThan: self.localVersion) {
                    let assets = json["assets"] as? [[String: Any]] ?? []
                    let dmg = assets.first { ($0["name"] as? String)?.lowercased().hasSuffix(".dmg") == true }
                    let url = dmg?["browser_download_url"] as? String
                    // GitHub 会为每个资产附带 "sha256:<十六进制>" 摘要，下载后据此校验
                    let sha256 = Self.sha256Hex(fromDigest: dmg?["digest"] as? String)
                    let note = (json["body"] as? String).flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    self.askUpdate(tag: tag, dmgURL: url, sha256: sha256, releaseNotes: note)
                } else {
                    self.updateAlert(title: "已是最新版本",
                                     message: "当前版本 \(self.localVersion)，已是最新（GitHub: \(tag)）。")
                }
            }
        }.resume()
    }

    private func askUpdate(tag: String, dmgURL: String?, sha256: String?, releaseNotes: String?) {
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
            guard let sha256 = sha256 else {
                // 拿不到摘要时不静默跳过校验，改为让用户去发布页手动下载
                updateAlert(title: "缺少校验信息",
                            message: "发布信息中没有安装包的 SHA-256 校验值，无法自动校验，已取消自动安装。请前往 GitHub Releases 手动下载。")
                NSWorkspace.shared.open(URL(string: "https://github.com/Xiumin-Chen/DeskNote/releases/latest")!)
                return
            }
            downloadAndOpenDMG(url, expectedSHA256: sha256)
        } else {
            NSWorkspace.shared.open(URL(string: "https://github.com/Xiumin-Chen/DeskNote/releases/latest")!)
        }
    }

    /// 解析 GitHub 资产的 digest 字段（"sha256:<64 位十六进制>"）
    static func sha256Hex(fromDigest digest: String?) -> String? {
        guard let digest = digest?.trimmingCharacters(in: .whitespacesAndNewlines) else { return nil }
        let parts = digest.split(separator: ":", maxSplits: 1).map(String.init)
        guard parts.count == 2, parts[0].lowercased() == "sha256" else { return nil }
        let hex = parts[1].lowercased()
        guard hex.count == 64, hex.allSatisfy({ $0.isHexDigit }) else { return nil }
        return hex
    }

    static func fileSHA256Hex(at url: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        var hasher = SHA256()
        while true {
            let chunk: Data?
            do {
                chunk = try handle.read(upToCount: 1 << 20)
            } catch {
                return nil
            }
            guard let data = chunk, !data.isEmpty else { break }
            hasher.update(data: data)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private func downloadAndOpenDMG(_ urlString: String, expectedSHA256: String) {
        guard let url = URL(string: urlString) else { return }
        let a = NSAlert()
        a.messageText = "正在下载安装包"
        a.informativeText = "下载完成后会自动打开 DMG，请将 DeskNote 拖入“应用程序”完成安装。"
        a.addButton(withTitle: "好的")
        a.runModal()

        let task = URLSession.shared.downloadTask(with: url) { [weak self] tmp, _, error in
            // 回调在后台队列：系统给的临时文件必须在本回调返回前处理完，
            // 否则系统可能先把临时文件删掉，再在主线程里 move 就会偶发失败。
            if let error = error {
                DispatchQueue.main.async { self?.updateAlert(title: "下载失败", message: error.localizedDescription) }
                return
            }
            guard let tmp = tmp else {
                DispatchQueue.main.async { self?.updateAlert(title: "下载失败", message: "未获取到安装文件。") }
                return
            }
            guard let actual = Self.fileSHA256Hex(at: tmp) else {
                DispatchQueue.main.async { self?.updateAlert(title: "校验失败", message: "无法读取下载的安装包进行校验。") }
                return
            }
            guard actual == expectedSHA256 else {
                try? FileManager.default.removeItem(at: tmp)
                DispatchQueue.main.async {
                    self?.updateAlert(title: "安装包校验失败",
                                      message: "下载的文件与发布页提供的 SHA-256 不一致，已取消安装。请稍后重试或前往 GitHub Releases 手动下载。")
                }
                return
            }
            guard let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first else {
                DispatchQueue.main.async { self?.updateAlert(title: "保存失败", message: "找不到“下载”文件夹。") }
                return
            }
            let dest = downloads.appendingPathComponent("DeskNote-latest.dmg")
            do {
                try? FileManager.default.removeItem(at: dest)
                try FileManager.default.moveItem(at: tmp, to: dest)
            } catch {
                DispatchQueue.main.async { self?.updateAlert(title: "保存失败", message: error.localizedDescription) }
                return
            }
            DispatchQueue.main.async {
                guard let self = self else { return }
                if !NSWorkspace.shared.open(dest) {   // 挂载 DMG
                    self.updateAlert(title: "无法自动打开",
                                     message: "安装包已保存到：\n\(dest.path)\n请手动打开。")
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
        // 先清查找资源并摘掉 delegate，避免 close 过程中回调访问正在释放的对象
        c.prepareForClose()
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
            c.prepareForClose()
            c.window.delegate = nil
            c.window.close()
        }
        controllers.removeAll()
        saveNow()   // 立即落盘为空，重启后不再出现旧便签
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
    @discardableResult
    private func saveNow(reportFailure: Bool = true) -> Error? {
        saveTimer?.invalidate()
        saveTimer = nil
        for c in controllers.values { c.syncFromWindow() }
        do {
            try Store.save(controllers.values.map { $0.note })
            saveFailureReported = false
            return nil
        } catch {
            if reportFailure { reportSaveFailure(error) }
            return error
        }
    }

    // 保存失败只提示一次：每次按键都会触发保存，磁盘满时不能连环弹框
    private func reportSaveFailure(_ error: Error) {
        guard !saveFailureReported, !quitPromptVisible else { return }
        saveFailureReported = true
        let a = NSAlert()
        a.alertStyle = .warning
        a.messageText = "便签自动保存失败"
        a.informativeText = "修改还没有写入磁盘：\(error.localizedDescription)\n\n请检查磁盘空间与文件夹权限。之后每次改动仍会继续尝试保存；保存成功前请勿退出应用。"
        a.addButton(withTitle: "好")
        NSApp.activate(ignoringOtherApps: true)
        a.runModal()
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let failure = saveNow(reportFailure: false)
        guard let error = failure else { return .terminateNow }
        guard !quitPromptVisible else { return .terminateCancel }
        quitPromptVisible = true
        defer { quitPromptVisible = false }
        let a = NSAlert()
        a.alertStyle = .critical
        a.messageText = "便签保存失败"
        a.informativeText = "退出后本次修改可能丢失：\(error.localizedDescription)\n\n建议取消退出，检查磁盘空间或文件夹权限后再试。"
        a.addButton(withTitle: "取消退出")
        a.addButton(withTitle: "仍然退出")
        // 默认聚焦“取消退出”，防误触丢数据
        a.buttons[0].keyEquivalent = "\r"
        a.buttons[1].keyEquivalent = ""
        NSApp.activate(ignoringOtherApps: true)
        return a.runModal() == .alertSecondButtonReturn ? .terminateNow : .terminateCancel
    }

    @objc private func appWillTerminate() { _ = saveNow(reportFailure: false) }
    func menuWillOpen(_ menu: NSMenu) {
        saveNow()
        menu.item(withTitle: "开机自启动")?.state = autoLaunchEnabled ? .on : .off
    }
}

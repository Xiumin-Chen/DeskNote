import AppKit
import Darwin

// MARK: - 单实例保护

// 同一份数据目录只允许一个进程写 notes.json，避免两个实例互相覆盖。
// 用文件锁而不是只在退出时检查，进程崩溃或被杀时锁也会由系统自动释放。
func acquireSingleInstanceLock() -> Bool {
    let lockURL = Store.dir.appendingPathComponent("instance.lock")
    let fd = open(lockURL.path, O_CREAT | O_RDWR, 0o600)
    guard fd >= 0 else { return true }   // 锁文件建不了时不阻止启动，保存失败会另行提示
    if flock(fd, LOCK_EX | LOCK_NB) == 0 {
        // 故意不关闭 fd：保持锁到进程退出
        return true
    }
    let code = errno
    close(fd)
    return code != EWOULDBLOCK && code != EAGAIN
}

if !acquireSingleInstanceLock() {
    // 已有实例在运行：尽量把旧实例带到前台，然后安静退出
    if let bundleID = Bundle.main.bundleIdentifier {
        let me = ProcessInfo.processInfo.processIdentifier
        if let existing = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
            .first(where: { $0.processIdentifier != me }) {
            _ = existing.activate(options: [.activateAllWindows])
        }
    }
    exit(0)
}

// MARK: - 入口

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()

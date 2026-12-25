import AppKit
import CryptoKit
import Darwin

var failures = 0

func check(_ condition: Bool, _ name: String) {
    if condition {
        print("  ✓ \(name)")
    } else {
        failures += 1
        print("  ✗ \(name)")
    }
}

func runTests() -> Int32 {
    let fm = FileManager.default
    let tmpDir = fm.temporaryDirectory.appendingPathComponent("desknote-tests-\(UUID().uuidString)", isDirectory: true)
    do {
        try fm.createDirectory(at: tmpDir, withIntermediateDirectories: true)
    } catch {
        print("无法创建测试临时目录：\(error)")
        return 1
    }
    defer { try? fm.removeItem(at: tmpDir) }

    // MARK: 旧字段解码

    print("旧字段解码")
    let legacyJSON = """
    [{"id":"legacy","text":"hello","x":10,"y":20,"width":300,"height":220,"fontSize":16,"opacity":0.72,"theme":2}]
    """
    if let data = legacyJSON.data(using: .utf8),
       let notes = try? JSONDecoder().decode([Note].self, from: data),
       let note = notes.first {
        check(notes.count == 1, "能读出 1 张旧版便签")
        check(note.title == "便签", "缺失 title 时使用默认标题")
        check(note.locked == false, "缺失 locked 时默认为 false")
        check(note.collapsed == false, "缺失 collapsed 时默认为 false")
        check(note.textColorHex == nil, "缺失 textColorHex 时为 nil")
        check(note.borderWidth == 45, "缺失 borderWidth 时使用默认值 45")
    } else {
        check(false, "旧字段 JSON 能解析")
    }

    // MARK: 折叠坐标换算

    print("折叠坐标换算")
    let expandedHeight: CGFloat = 220
    let collapsedHeight = NoteContentView.collapsedHeight
    let expandedY: CGFloat = 100
    let collapsedWindowY = NoteController.collapsedWindowY(
        expandedY: expandedY, expandedHeight: expandedHeight, collapsedHeight: collapsedHeight)
    check(collapsedWindowY == expandedY + (expandedHeight - collapsedHeight), "折叠后窗口 origin.y 上移展开高度差")
    let storedY = NoteController.storedOriginY(
        windowY: collapsedWindowY, collapsed: true,
        expandedHeight: expandedHeight, collapsedHeight: collapsedHeight)
    check(storedY == expandedY, "折叠窗口坐标能反推回展开 origin.y")
    check(NoteController.storedOriginY(
        windowY: expandedY, collapsed: false,
        expandedHeight: expandedHeight, collapsedHeight: collapsedHeight) == expandedY, "展开状态坐标保持原值")

    // MARK: 版本比较

    print("版本比较")
    check(AppDelegate.version("v1.10", greaterThan: "v1.2"), "v1.10 大于 v1.2（按数字比较）")
    check(AppDelegate.version("1.3", greaterThan: "v1.2"), "1.3 大于 v1.2")
    check(AppDelegate.version("v2.0.1", greaterThan: "v2.0.0"), "v2.0.1 大于 v2.0.0")
    check(!AppDelegate.version("v1.2", greaterThan: "1.2"), "相同版本不算更大")
    check(!AppDelegate.version("v1.1", greaterThan: "v1.2"), "v1.1 不大于 v1.2")

    // MARK: 文件名清理

    print("文件名清理")
    check(NoteController.safeFileName("a/b\\c:d?e%f|g*h\"i<j>k") == "a_b_c_d_e_f_g_h_i_j_k", "非法字符替换为下划线")
    check(NoteController.safeFileName("  会议 记录  ") == "会议 记录", "去掉首尾空白")
    check(NoteController.safeFileName("   ") == "便签", "空标题回退为“便签”")

    // MARK: 屏幕外便签几何

    print("屏幕外便签几何")
    let screens = [NSRect(x: 0, y: 0, width: 1920, height: 1080)]
    check(AppDelegate.isOffAllScreens(NSRect(x: 2500, y: 200, width: 300, height: 220), screenFrames: screens),
          "完全在屏幕外判定为找不回")
    check(!AppDelegate.isOffAllScreens(NSRect(x: 1900, y: 200, width: 300, height: 220), screenFrames: screens),
          "只露出一部分的便签保持原样")
    check(AppDelegate.isOffAllScreens(NSRect(x: 1920, y: 200, width: 300, height: 220), screenFrames: screens),
          "仅贴着屏幕边缘、没有可见宽度的也算屏幕外")
    let visible = NSRect(x: 0, y: 25, width: 1920, height: 1055)
    let moved = AppDelegate.frameMovedInside(NSRect(x: 3000, y: -500, width: 300, height: 220), bounds: visible)
    check(moved.minX >= visible.minX && moved.maxX <= visible.maxX &&
          moved.minY >= visible.minY && moved.maxY <= visible.maxY, "屏幕外的便签被挪回主屏可见区域")
    check(moved.width == 300 && moved.height == 220, "救回便签时保持尺寸不变")
    check(moved.maxX == visible.maxX && moved.minY == visible.minY, "挪到离原位置最近的右下边")
    let giant = AppDelegate.frameMovedInside(NSRect(x: 5000, y: 5000, width: 3000, height: 2000), bounds: visible)
    check(giant.width == visible.width && giant.height == visible.height, "比屏幕还大的便签缩小到可见区域")
    check(giant.origin.x == visible.origin.x && giant.origin.y == visible.origin.y, "缩放后完全落在可见区域内")

    // MARK: 更新包 SHA-256

    print("更新包 SHA-256")
    let hex = String(repeating: "a", count: 64)
    check(AppDelegate.sha256Hex(fromDigest: "sha256:\(hex)") == hex, "解析 GitHub sha256 摘要")
    check(AppDelegate.sha256Hex(fromDigest: "SHA256:\(hex.uppercased())") == hex, "大小写不敏感并统一为小写")
    check(AppDelegate.sha256Hex(fromDigest: "md5:\(hex)") == nil, "非 sha256 摘要返回 nil")
    check(AppDelegate.sha256Hex(fromDigest: "sha256:1234") == nil, "长度不对的摘要返回 nil")
    check(AppDelegate.sha256Hex(fromDigest: nil) == nil, "缺失摘要返回 nil")
    let abcURL = tmpDir.appendingPathComponent("abc.txt")
    try? Data("abc".utf8).write(to: abcURL)
    check(AppDelegate.fileSHA256Hex(at: abcURL) == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad",
          "文件 SHA-256 与标准值一致")
    check(AppDelegate.fileSHA256Hex(at: tmpDir.appendingPathComponent("missing")) == nil, "文件不存在时返回 nil")

    // MARK: Store 损坏文件处理

    print("Store 损坏文件处理")
    let partialURL = tmpDir.appendingPathComponent("partial.json")
    let partialJSON = """
    [
      {"id":"good","text":"ok","x":10,"y":20,"width":300,"height":220,"fontSize":16,"opacity":0.72,"theme":0},
      {"id":"bad","text":"broken","x":10,"y":20,"width":"oops","height":220,"fontSize":16,"opacity":0.72,"theme":0}
    ]
    """
    try? Data(partialJSON.utf8).write(to: partialURL)
    let partial = Store.load(from: partialURL)
    check(partial.notes.count == 1 && partial.notes.first?.id == "good", "逐张解析：只跳过坏掉的便签")
    check(partial.issue?.isUnreadableFile == false, "部分损坏不算整个文件不可读")
    check(partial.issue?.unreadableCount == 1, "报告跳过了 1 张损坏便签")
    check(partial.issue?.preservedURL != nil, "原文件被另存备份")
    if let preserved = partial.issue?.preservedURL {
        check((try? Data(contentsOf: preserved)) == Data(partialJSON.utf8), "备份内容与原文件逐字节一致")
    }
    check((try? Data(contentsOf: partialURL)) == Data(partialJSON.utf8), "读取阶段不改动原文件")

    let brokenURL = tmpDir.appendingPathComponent("broken.json")
    try? Data("not json at all".utf8).write(to: brokenURL)
    let broken = Store.load(from: brokenURL)
    check(broken.notes.count == 1 && broken.notes.first?.text == "", "完全损坏且无备份时给出空白便签")
    check(broken.issue?.isUnreadableFile == true, "完全损坏标记为整个文件不可读")
    check(broken.issue?.recoveredFromBackup == false, "没有备份时 recoveredFromBackup 为 false")
    check(broken.issue?.preservedURL != nil, "完全损坏的原文件也被保留")

    let corruptWithBackupURL = tmpDir.appendingPathComponent("corrupt.json")
    try? Data("corrupt".utf8).write(to: corruptWithBackupURL)
    let backupJSON = """
    [{"id":"from-backup","text":"saved","x":10,"y":20,"width":300,"height":220,"fontSize":16,"opacity":0.72,"theme":0}]
    """
    try? Data(backupJSON.utf8).write(to: Store.backupURL(for: corruptWithBackupURL))
    let recovered = Store.load(from: corruptWithBackupURL)
    check(recovered.notes.first?.id == "from-backup", "主文件损坏时从 .bak 恢复")
    check(recovered.issue?.recoveredFromBackup == true, "标记为已从备份恢复")
    check(recovered.issue?.preservedURL != nil, "损坏的主文件仍保留备份")

    // MARK: Store 保存与备份

    print("Store 保存与备份")
    let saveURL = tmpDir.appendingPathComponent("save.json")
    let first = Note(id: "one", text: "first", title: "一", x: 10, y: 20, width: 300, height: 220,
                     fontSize: 16, opacity: 0.72, theme: 0)
    let second = Note(id: "two", text: "second", title: "二", x: 30, y: 40, width: 300, height: 220,
                      fontSize: 16, opacity: 0.72, theme: 1)
    do {
        try Store.save([first], to: saveURL)
        check(!fm.fileExists(atPath: Store.backupURL(for: saveURL).path), "第一次保存时不会产生多余备份")
        try Store.save([second], to: saveURL)
        let mainNotes = try JSONDecoder().decode([Note].self, from: Data(contentsOf: saveURL))
        let backupNotes = try JSONDecoder().decode([Note].self, from: Data(contentsOf: Store.backupURL(for: saveURL)))
        check(mainNotes.first?.id == "two", "主文件写入最新内容")
        check(backupNotes.first?.id == "one", "上一次内容保留为 .bak 备份")
    } catch {
        check(false, "正常保存与备份不应抛错：\(error)")
    }
    let unwritableURL = tmpDir.appendingPathComponent("missing-dir/notes.json")
    do {
        try Store.save([first], to: unwritableURL)
        check(false, "写入不存在的目录应当抛错")
    } catch {
        check(true, "写入失败时会抛错，供界面提示用户")
    }

    return failures == 0 ? 0 : 1
}

print("==> DeskNote 逻辑测试")
let status = runTests()
if status == 0 {
    print("==> 全部通过")
} else {
    print("==> \(failures) 项失败")
}
exit(status)

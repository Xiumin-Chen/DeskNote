import Foundation

// MARK: - 存储

enum Store {
    static let dir: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let d = base.appendingPathComponent("DeskNote", isDirectory: true)
        let fm = FileManager.default
        if !fm.fileExists(atPath: d.path) {
            try? fm.createDirectory(at: d, withIntermediateDirectories: true)
            let oldFile = base.appendingPathComponent("DesktopNote/notes.json")
            let newFile = d.appendingPathComponent("notes.json")
            if fm.fileExists(atPath: oldFile.path) && !fm.fileExists(atPath: newFile.path) {
                try? fm.copyItem(at: oldFile, to: newFile)
            }
        }
        return d
    }()
    static let file: URL = dir.appendingPathComponent("notes.json")
    private static let decoder = JSONDecoder()
    private static let encoder = JSONEncoder()

    /// 每个文件最近一次确认完好的内容（成功读出或写入过的），保存时留作备份。
    /// 只记确认完好的数据，所以磁盘上的文件即使被别的东西弄坏，备份也不会被坏数据覆盖。
    private static var lastGoodData: [URL: Data] = [:]

    // MARK: 读取

    /// 读取时发现的问题；nil 表示一切正常
    struct LoadIssue {
        var isUnreadableFile: Bool     // 整个文件读不出，或根本不是合法的便签列表
        var unreadableCount: Int       // 文件结构正常，但有多少张便签解析失败被跳过
        var recoveredFromBackup: Bool  // 一张都读不出时，是否已改用上一份自动备份
        var preservedURL: URL?         // 出问题的原文件被原样备份到了哪里
    }
    struct LoadResult {
        var notes: [Note]
        var issue: LoadIssue?
    }

    static func load(from file: URL = Store.file) -> LoadResult {
        guard FileManager.default.fileExists(atPath: file.path) else {
            return LoadResult(notes: [Note.new()], issue: nil)   // 首次启动：给一张空白便签
        }
        guard let data = try? Data(contentsOf: file) else {
            return LoadResult(notes: [Note.new()],
                              issue: LoadIssue(isUnreadableFile: true, unreadableCount: 0,
                                               recoveredFromBackup: false, preservedURL: nil))
        }
        if let notes = try? decoder.decode([Note].self, from: data) {
            lastGoodData[file] = data
            return LoadResult(notes: notes, issue: nil)
        }

        // 文件有问题：先把原内容原样另存一份，保证之后无论怎么保存都不会把它覆盖掉，再尽量往回捞。
        let preservedURL = preserve(data, nextTo: file)
        var notes = readableNotes(in: data)
        let unreadableCount = max(0, elementCount(in: data) - notes.count)
        var recoveredFromBackup = false
        if notes.isEmpty, let backup = try? Data(contentsOf: backupURL(for: file)),
           let fromBackup = try? decoder.decode([Note].self, from: backup) {
            notes = fromBackup
            lastGoodData[file] = backup
            recoveredFromBackup = true
        }
        if notes.isEmpty { notes = [Note.new()] }
        let issue = LoadIssue(isUnreadableFile: unreadableCount == 0, unreadableCount: unreadableCount,
                              recoveredFromBackup: recoveredFromBackup, preservedURL: preservedURL)
        return LoadResult(notes: notes, issue: issue)
    }

    /// 逐张解析：坏掉的元素跳过，其余照常读出
    private struct MaybeNote: Decodable {
        let note: Note?
        init(from decoder: Decoder) throws { note = try? Note(from: decoder) }
    }

    private static func readableNotes(in data: Data) -> [Note] {
        ((try? decoder.decode([MaybeNote].self, from: data)) ?? []).compactMap(\.note)
    }

    /// 文件最外层是多少个元素的数组；连数组都不是时返回 0
    private static func elementCount(in data: Data) -> Int {
        ((try? JSONSerialization.jsonObject(with: data)) as? [Any])?.count ?? 0
    }

    private static func preserve(_ data: Data, nextTo file: URL) -> URL? {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let dir = file.deletingLastPathComponent()
        let base = file.deletingPathExtension().lastPathComponent   // "notes"
        let stamp = formatter.string(from: Date())
        var candidate = dir.appendingPathComponent("\(base).corrupt-\(stamp).json")
        var n = 1
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = dir.appendingPathComponent("\(base).corrupt-\(stamp)-\(n).json")
            n += 1
        }
        do {
            try data.write(to: candidate, options: .atomic)
            return candidate
        } catch {
            return nil
        }
    }

    // MARK: 写入

    static func backupURL(for file: URL) -> URL {
        URL(fileURLWithPath: file.path + ".bak")
    }

    /// 写盘失败会抛错。调用方必须把失败告诉用户，否则修改只停留在内存里。
    static func save(_ notes: [Note], to file: URL = Store.file) throws {
        let data = try encoder.encode(notes)
        // 先写主文件，成功之后才动备份：notes.json 在任何时刻都保持完整
        try data.write(to: file, options: .atomic)
        if let previous = lastGoodData[file], previous != data {
            try? previous.write(to: backupURL(for: file), options: .atomic)
        }
        lastGoodData[file] = data
    }
}

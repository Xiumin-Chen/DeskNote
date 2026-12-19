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

    static func load() -> [Note] {
        guard let data = try? Data(contentsOf: file),
              let notes = try? decoder.decode([Note].self, from: data) else {
            return [Note.new()]
        }
        return notes
    }

    static func save(_ notes: [Note]) {
        guard let data = try? encoder.encode(notes) else { return }
        try? data.write(to: file, options: .atomic)
    }
}

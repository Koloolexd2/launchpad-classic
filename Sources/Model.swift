import Foundation
import SQLite3

/// Small two-language helper: Polish when the system runs in Polish, English otherwise.
func L(_ en: String, _ pl: String) -> String {
    (Locale.preferredLanguages.first ?? "en").hasPrefix("pl") ? pl : en
}

struct AppInfo: Hashable {
    let path: String
    let bundleID: String
    let name: String
    let fromAppStore: Bool
}

/// One thing on a page: an app, or a folder of apps.
final class Item {
    let app: AppInfo?
    var title: String
    var children: [Item]
    var isFolder: Bool { app == nil }

    init(app: AppInfo) { self.app = app; title = app.name; children = [] }
    init(folder title: String, children: [Item]) { app = nil; self.title = title; self.children = children }
}

struct StoredItem: Codable, Equatable {
    var path: String?
    var bundleID: String?
    var title: String?
    var children: [StoredItem]?
}

final class Library {
    static let columns = 7, rows = 5
    static let capacity = columns * rows

    var pages: [[Item]] = [[]]
    let directory: URL
    var layoutURL: URL { directory.appendingPathComponent("layout.json") }

    init(directory: URL) { self.directory = directory }

    static var defaultDirectory: URL {
        if let dir = ProcessInfo.processInfo.environment["LAUNCHPAD_DATA_DIR"] { return URL(fileURLWithPath: dir) }
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Launchpad Classic")
    }

    var allApps: [Item] { pages.flatMap { $0 }.flatMap { $0.isFolder ? $0.children : [$0] } }

    // MARK: Finding apps

    static func scan() -> [AppInfo] {
        let fm = FileManager.default
        let roots = ["/Applications", "/System/Applications", fm.homeDirectoryForCurrentUser.path + "/Applications"]
        let hidden: Set<String> = ["com.apple.apps.launcher", Bundle.main.bundleIdentifier ?? ""]
        var found: [AppInfo] = []

        func walk(_ dir: String, _ depth: Int) {
            for name in (try? fm.contentsOfDirectory(atPath: dir)) ?? [] where !name.hasPrefix(".") {
                let path = dir + "/" + name
                if name.hasSuffix(".app") {
                    guard let bundle = Bundle(path: path) else { continue }
                    let id = bundle.bundleIdentifier ?? ""
                    if hidden.contains(id) && !id.isEmpty { continue }
                    var title = fm.displayName(atPath: path)
                    if title.hasSuffix(".app") { title.removeLast(4) }
                    found.append(AppInfo(path: path, bundleID: id, name: title,
                                         fromAppStore: fm.fileExists(atPath: path + "/Contents/_MASReceipt/receipt")))
                } else if depth < 3 {
                    var isDir: ObjCBool = false
                    if fm.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue { walk(path, depth + 1) }
                }
            }
        }
        roots.forEach { walk($0, 0) }
        return found.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    // MARK: Load / save

    func load(apps: [AppInfo], legacyDatabase: URL? = Library.legacyDatabaseURL) {
        if let data = try? Data(contentsOf: layoutURL) {
            if let stored = try? JSONDecoder().decode([[StoredItem]].self, from: data) {
                pages = Library.resolve(stored, apps: apps)
                return
            }
            // Never overwrite a layout we could not read.
            let backup = directory.appendingPathComponent("layout-unreadable-\(Int(Date().timeIntervalSince1970)).json")
            try? FileManager.default.moveItem(at: layoutURL, to: backup)
        }
        let old = legacyDatabase.flatMap { Library.importLegacy($0) } ?? []
        pages = Library.resolve(old, apps: apps)
        save()
    }

    /// Applies installs and removals; returns true when something changed.
    func update(apps: [AppInfo]) -> Bool {
        let before = snapshot()
        let next = Library.resolve(before, apps: apps)
        guard Library.store(next) != before else { return false }
        pages = next
        save()
        return true
    }

    func snapshot() -> [[StoredItem]] { Library.store(pages) }

    static func store(_ pages: [[Item]]) -> [[StoredItem]] {
        func convert(_ item: Item) -> StoredItem {
            if let app = item.app { return StoredItem(path: app.path, bundleID: app.bundleID) }
            return StoredItem(title: item.title, children: item.children.map(convert))
        }
        return pages.map { $0.map(convert) }
    }

    func save() {
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]
            try encoder.encode(snapshot()).write(to: layoutURL, options: .atomic)
        } catch { NSLog("Launchpad: could not save layout: \(error)") }
    }

    /// Matches a saved layout to installed apps: by path, then by bundle ID. Unplaced apps go at the end.
    static func resolve(_ stored: [[StoredItem]], apps: [AppInfo]) -> [[Item]] {
        let byPath = Dictionary(apps.map { ($0.path, $0) }, uniquingKeysWith: { a, _ in a })
        let byID = Dictionary(grouping: apps.filter { !$0.bundleID.isEmpty }, by: \.bundleID)
        let flat = stored.flatMap { $0 }.flatMap { $0.children ?? [$0] }
        let reserved = Set(flat.compactMap(\.path).filter { byPath[$0] != nil })
        var used = Set<String>()

        func find(_ s: StoredItem) -> Item? {
            if let path = s.path, let app = byPath[path] {
                return used.insert(path).inserted ? Item(app: app) : nil
            }
            guard let id = s.bundleID,
                  let app = byID[id]?.first(where: { !used.contains($0.path) && !reserved.contains($0.path) })
            else { return nil }
            used.insert(app.path)
            return Item(app: app)
        }

        var pages: [[Item]] = stored.map { page in
            page.compactMap { s in
                guard let children = s.children else { return find(s) }
                let kids = children.compactMap(find)
                return kids.isEmpty ? nil : Item(folder: s.title ?? "", children: kids)
            }
        }
        // Split pages that hold more than fits.
        pages = pages.flatMap { page in
            stride(from: 0, to: page.count, by: capacity).map { Array(page[$0..<min($0 + capacity, page.count)]) }
        }
        for app in apps where !used.contains(app.path) {
            if pages.isEmpty || pages[pages.count - 1].count >= capacity { pages.append([]) }
            pages[pages.count - 1].append(Item(app: app))
        }
        return pages.isEmpty ? [[]] : pages
    }

    // MARK: Rearranging

    static func inserting(_ item: Item, into base: [[Item]], page: Int, slot: Int) -> [[Item]] {
        var pages = base
        while pages.count <= page { pages.append([]) }
        pages[page].insert(item, at: max(0, min(slot, pages[page].count)))
        var i = page
        while pages[i].count > capacity {
            let last = pages[i].removeLast()
            if i + 1 == pages.count { pages.append([]) }
            pages[i + 1].insert(last, at: 0)
            i += 1
        }
        return pages
    }

    static func removing(_ item: Item, from pages: [[Item]]) -> [[Item]] {
        pages.map { $0.filter { $0 !== item } }
    }

    /// Drops `item` on `target`: joins the folder, or makes a new one from the two apps.
    static func combining(_ item: Item, onto target: Item, in base: [[Item]]) -> [[Item]] {
        if target.isFolder { target.children.append(item); return base }
        let folder = Item(folder: L("New Folder", "Nowy folder"), children: [target, item])
        return base.map { $0.map { $0 === target ? folder : $0 } }
    }

    /// Drops empty pages and folders. A folder the user just took an app out of dissolves when one app is left.
    func tidy(shrunk: Item? = nil) {
        pages = pages.map { page in
            page.compactMap { item in
                guard item.isFolder else { return item }
                if item.children.isEmpty { return nil }
                if item === shrunk, item.children.count == 1 { return item.children[0] }
                return item
            }
        }.filter { !$0.isEmpty }
        if pages.isEmpty { pages = [[]] }
    }

    // MARK: Search

    func search(_ query: String) -> [Item] {
        let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return [] }
        func rank(_ item: Item) -> Int? {
            let file = ((item.app!.path as NSString).lastPathComponent as NSString).deletingPathExtension
            var best: Int?
            for name in [item.title, file] {
                guard let r = name.range(of: q, options: options) else { continue }
                let score = r.lowerBound == name.startIndex ? 0
                    : (name[name.index(before: r.lowerBound)].isLetter ? 2 : 1)
                best = min(best ?? score, score)
            }
            return best
        }
        var hits: [(item: Item, score: Int)] = []
        for item in allApps { if let score = rank(item) { hits.append((item, score)) } }
        hits.sort { a, b in
            if a.score != b.score { return a.score < b.score }
            return a.item.title.localizedStandardCompare(b.item.title) == .orderedAscending
        }
        return hits.prefix(Library.capacity).map { $0.item }
    }

    // MARK: Old Launchpad database (macOS 15 and earlier)

    static var legacyDatabaseURL: URL? {
        if let path = ProcessInfo.processInfo.environment["LAUNCHPAD_LEGACY_DB"] { return URL(fileURLWithPath: path) }
        var buffer = [CChar](repeating: 0, count: Int(PATH_MAX))
        guard confstr(_CS_DARWIN_USER_DIR, &buffer, buffer.count) > 0 else { return nil }
        let url = URL(fileURLWithPath: String(cString: buffer)).appendingPathComponent("com.apple.dock.launchpad/db/db")
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    /// Reads pages and folders from a private copy; the original is never opened for writing.
    static func importLegacy(_ url: URL) -> [[StoredItem]]? {
        let fm = FileManager.default
        let temp = fm.temporaryDirectory.appendingPathComponent("launchpad-import-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: temp) }
        do {
            try fm.createDirectory(at: temp, withIntermediateDirectories: true)
            try fm.copyItem(at: url, to: temp.appendingPathComponent("db"))
            let wal = url.path + "-wal"
            if fm.fileExists(atPath: wal) { try fm.copyItem(atPath: wal, toPath: temp.path + "/db-wal") }
        } catch { return nil }

        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        guard sqlite3_open(temp.path + "/db", &db) == SQLITE_OK else { return nil }

        struct Row { let id: Int, uuid: String, type: Int, folder: String?, bundleID: String? }
        var children: [Int: [Row]] = [:]
        let sql = """
            SELECT i.rowid, i.uuid, i.type, i.parent_id, g.title, a.bundleid FROM items i
            LEFT JOIN groups g ON g.item_id = i.rowid LEFT JOIN apps a ON a.item_id = i.rowid
            ORDER BY i.parent_id, i.ordering
            """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return nil }
        defer { sqlite3_finalize(stmt) }
        func text(_ column: Int32) -> String? { sqlite3_column_text(stmt, column).map { String(cString: $0) } }
        var rootID = 1
        while sqlite3_step(stmt) == SQLITE_ROW {
            let row = Row(id: Int(sqlite3_column_int64(stmt, 0)), uuid: text(1) ?? "",
                          type: Int(sqlite3_column_int(stmt, 2)), folder: text(4), bundleID: text(5))
            if row.uuid == "ROOTPAGE" { rootID = row.id }
            children[Int(sqlite3_column_int64(stmt, 3)), default: []].append(row)
        }

        // Types: 1 root, 2 folder, 3 page, 4 app.
        func apps(_ id: Int) -> [StoredItem] {
            (children[id] ?? []).flatMap { row -> [StoredItem] in
                if row.type == 4 { return [StoredItem(bundleID: row.bundleID)] }
                return row.type == 3 ? apps(row.id) : []
            }
        }
        let pages = (children[rootID] ?? []).filter { $0.type == 3 && !$0.uuid.hasPrefix("HOLDINGPAGE") }
        return pages.map { page in
            (children[page.id] ?? []).compactMap { row in
                switch row.type {
                case 4: return StoredItem(bundleID: row.bundleID)
                case 2: return StoredItem(title: row.folder ?? "", children: apps(row.id))
                default: return nil
                }
            }
        }
    }
}

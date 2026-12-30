import Foundation
import SQLite3
// Model tests. Usage: modeltests [old Launchpad db]
var failures = 0
func check(_ ok: Bool, _ what: String) { print(ok ? "ok   " : "FAIL ", what); if !ok { failures += 1 } }
func app(_ n: String, _ dir: String = "/A") -> AppInfo { AppInfo(path: "\(dir)/\(n).app", bundleID: "id.\(n)", name: n, fromAppStore: false) }
func names(_ p: [[Item]]) -> [[String]] { p.map { $0.map { $0.isFolder ? "\($0.title)[\($0.children.map(\.title).joined(separator: ","))]" : $0.title } } }

let few = ["a", "b", "c", "d"].map { app($0) }
var r = Library.resolve([[StoredItem(bundleID: "id.c"), StoredItem(title: "F", children: [StoredItem(bundleID: "id.a"), StoredItem(bundleID: "id.gone")])]], apps: few)
check(names(r) == [["c", "F[a]", "b", "d"]], "saved order kept, missing dropped, new appended")

let twins = [app("x", "/1"), app("x", "/2")]
r = Library.resolve([[StoredItem(bundleID: "id.x"), StoredItem(path: "/1/x.app", bundleID: "id.x")]], apps: twins)
check(r[0].map { $0.app!.path } == ["/2/x.app", "/1/x.app"], "two apps with one bundle ID both placed")

let many = (0..<71).map { app(String(format: "%02d", $0)) }
let full = Library.resolve([], apps: many)
check(full.map(\.count) == [35, 35, 1], "pages fill to 35")
let moved = full[2][0]
let after = Library.inserting(moved, into: Library.removing(moved, from: full), page: 0, slot: 0)
check(after.map(\.count) == [35, 35, 1] && after[0][0] === moved && after[1][0].title == "34" && after[2][0].title == "69", "overflow moves to next page")

let lib = Library(directory: FileManager.default.temporaryDirectory.appendingPathComponent("lp-\(UUID())"))
lib.pages = Library.resolve([], apps: few)
let a = lib.pages[0][0], b = lib.pages[0][1]
lib.pages = Library.combining(a, onto: b, in: Library.removing(a, from: lib.pages))
check(lib.pages[0].count == 3 && lib.pages[0][0].children.map(\.title) == ["b", "a"], "two apps make a folder")
lib.save()
let again = Library(directory: lib.directory)
again.load(apps: few, legacyDatabase: nil)
check(names(again.pages) == names(lib.pages), "layout survives save and load")
let f = lib.pages[0][0]; f.children.removeLast(); lib.tidy(shrunk: f)
check(names(lib.pages) == [["b", "c", "d"]], "folder with one app left dissolves")
check(!again.update(apps: few) && again.update(apps: Array(few.dropLast())) && again.allApps.count == 3, "removal detected")
check(again.search("B").first?.title == "b" && again.search("zzz").isEmpty, "search")
try! "junk".write(to: again.layoutURL, atomically: true, encoding: .utf8)
again.load(apps: few, legacyDatabase: nil)
check(try! FileManager.default.contentsOfDirectory(atPath: again.directory.path).contains { $0.hasPrefix("layout-unreadable") }, "unreadable layout is backed up")
try? FileManager.default.removeItem(at: lib.directory)

// A small made-up Launchpad database: one page with an app, a folder and another app, plus a holding page.
let old = FileManager.default.temporaryDirectory.appendingPathComponent("lp-\(UUID()).db")
var db: OpaquePointer?
sqlite3_open(old.path, &db)
sqlite3_exec(db, """
    CREATE TABLE items (rowid INTEGER PRIMARY KEY, uuid VARCHAR, flags INTEGER, type INTEGER, parent_id INTEGER, ordering INTEGER);
    CREATE TABLE apps (item_id INTEGER PRIMARY KEY, title VARCHAR, bundleid VARCHAR);
    CREATE TABLE groups (item_id INTEGER PRIMARY KEY, category_id INTEGER, title VARCHAR);
    INSERT INTO items VALUES (1,'ROOTPAGE',0,1,0,0),(2,'HOLDINGPAGE',0,3,1,0),(3,'P',0,3,1,1),(4,'F',0,2,3,1),(5,'FP',0,3,4,0),
        (6,'x',0,4,3,2),(7,'x',0,4,3,0),(8,'x',0,4,5,0),(9,'x',0,4,5,1),(10,'x',0,4,2,0);
    INSERT INTO apps VALUES (6,'','id.d'),(7,'','id.c'),(8,'','id.b'),(9,'','id.a'),(10,'','id.a');
    INSERT INTO groups VALUES (4,NULL,'Games');
    """, nil, nil, nil)
sqlite3_close(db)
let imported = Library.importLegacy(old).map { names(Library.resolve($0, apps: few)) }
check(imported == [["c", "Games[b,a]", "d"]], "old Launchpad pages and folders import in order")
try? FileManager.default.removeItem(at: old)

if CommandLine.arguments.count > 1 {
    let apps = Library.scan()
    let mine = Library.importLegacy(URL(fileURLWithPath: CommandLine.arguments[1]))!
    let real = Library.resolve(mine, apps: apps)
    check(Set(real.flatMap { $0 }.flatMap { $0.isFolder ? $0.children : [$0] }.map { $0.app!.path }) == Set(apps.map(\.path)), "every installed app placed (\(apps.count))")
    for (i, p) in names(real).enumerated() { print("page \(i + 1) (\(p.count)):", p.joined(separator: " | ")) }
}
exit(failures == 0 ? 0 : 1)

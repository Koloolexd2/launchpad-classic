import AppKit
// Drives the real RootView with synthetic events in an off-screen window.
// Usage: uitests <output dir> [--demo]    --demo only saves the README screenshots
let out = CommandLine.arguments[1]
let demo = CommandLine.arguments.contains("--demo")
var failures = 0
func check(_ ok: Bool, _ what: String) { print(ok ? "ok   " : "FAIL ", what); if !ok { failures += 1 } }
func spin(_ t: TimeInterval) { RunLoop.main.run(until: Date(timeIntervalSinceNow: t)) }
_ = NSApplication.shared
NSApp.setActivationPolicy(.prohibited)

// A harmless app to launch: it only writes a marker file.
let probe = out + "/Probe.app", marker = out + "/launched"
try? FileManager.default.removeItem(atPath: marker)
try! FileManager.default.createDirectory(atPath: probe + "/Contents/MacOS", withIntermediateDirectories: true)
try! "#!/bin/sh\ntouch '\(marker)'\n".write(toFile: probe + "/Contents/MacOS/Probe", atomically: true, encoding: .utf8)
try! FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: probe + "/Contents/MacOS/Probe")
NSDictionary(dictionary: ["CFBundleExecutable": "Probe", "CFBundleIdentifier": "test.probe", "CFBundlePackageType": "APPL", "LSUIElement": true])
    .write(toFile: probe + "/Contents/Info.plist", atomically: true)

let lib = Library(directory: URL(fileURLWithPath: out + "/uidata-\(ProcessInfo.processInfo.processIdentifier)"))
// Apple's own apps only, so results do not depend on what is installed.
let probeApp = AppInfo(path: probe, bundleID: "test.probe", name: "Zzprobe", fromAppStore: false)
let system = Library.scan().filter { $0.path.hasPrefix("/System/") }
let apps = demo ? system : system + [probeApp]
func stored(_ list: [AppInfo]) -> [StoredItem] { list.map { StoredItem(path: $0.path, bundleID: $0.bundleID) } }
let tools = system.filter { $0.path.contains("/Utilities/") }, main = system.filter { !$0.path.contains("/Utilities/") }
lib.pages = Library.resolve([stored(Array(main.prefix(20))) + [StoredItem(title: "Utilities", children: stored(tools))]], apps: apps)
lib.save()
let root = RootView(library: lib)
var closed = 0
root.close = { closed += 1 }
final class KeyWindow: NSWindow { override var canBecomeKey: Bool { true } }
let size = CGSize(width: 1920, height: 1080)
let window = KeyWindow(contentRect: CGRect(origin: CGPoint(x: -9000, y: -9000), size: size), styleMask: .borderless, backing: .buffered, defer: false)
window.appearance = NSAppearance(named: .darkAqua)
let host = NSView(frame: CGRect(origin: .zero, size: size))
host.wantsLayer = true
host.layer?.backgroundColor = NSColor(red: 0.18, green: 0.25, blue: 0.42, alpha: 1).cgColor
root.frame = host.bounds
host.addSubview(root)
window.contentView = host
root.safeRect = CGRect(x: 0, y: 25, width: 1920, height: 975)
window.orderBack(nil)
root.prepareToShow()
spin(2)

func shot(_ name: String) {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1920, pixelsHigh: 1080, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    host.displayIfNeeded()
    host.layer!.render(in: NSGraphicsContext(bitmapImageRep: rep)!.cgContext)
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(out)/\(name).png"))
}
func all(_ v: NSView) -> [IconView] { v.subviews.flatMap { ($0 as? IconView).map { [$0] } ?? all($0) } }
func icon(_ item: Item) -> IconView? { all(root).last { $0.item === item } }
func center(_ v: IconView) -> CGPoint { v.convert(CGPoint(x: v.artRect.midX, y: v.artRect.midY), to: root) }
func mouse(_ type: NSEvent.EventType, _ p: CGPoint) {
    let e = NSEvent.mouseEvent(with: type, location: root.convert(p, to: nil), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                               windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
    switch type { case .leftMouseDown: root.mouseDown(with: e); case .leftMouseUp: root.mouseUp(with: e); default: root.mouseDragged(with: e) }
}
func click(_ p: CGPoint) { mouse(.leftMouseDown, p); mouse(.leftMouseUp, p); spin(0.5) }
func drag(_ a: CGPoint, _ b: CGPoint, hold: TimeInterval = 0.4, release: Bool = true) {
    mouse(.leftMouseDown, a)
    for i in 1...10 { let t = CGFloat(i) / 10; mouse(.leftMouseDragged, CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)); spin(0.015) }
    spin(hold)
    if release { mouse(.leftMouseUp, b); spin(0.6) }
}
let search = root.subviews.compactMap { $0 as? NSSearchField }.first!
func type(_ s: String) { search.stringValue = s; root.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: search)); spin(0.4) }
func key(_ s: Selector) { _ = root.control(search, textView: NSTextView(), doCommandBy: s); spin(0.45) }
func total() -> Int { lib.allApps.count }

let count = total()
let folder = lib.pages[0].first { $0.title == "Utilities" }!
shot("1-page")
click(center(icon(folder)!)); shot("2-folder")
if demo { root.escape(); spin(0.5); type("ca"); shot("4-search"); try? FileManager.default.removeItem(at: lib.directory); exit(0) }
check(all(root).filter { $0.item === folder.children[0] }.count == 1, "clicking a folder opens it")
click(CGPoint(x: 5, y: 60))
check(!all(root).contains { $0.item === folder.children[0] } && closed == 0, "clicking outside closes only the folder")

let first = lib.pages[0][0], fourth = lib.pages[0][3]
let target = center(icon(fourth)!)
drag(center(icon(first)!), CGPoint(x: target.x + 95, y: target.y))
check(lib.pages[0].firstIndex { $0 === first } == 3 && total() == count, "dragging reorders icons")

let a = lib.pages[0][0], b = lib.pages[0][1]
drag(center(icon(a)!), center(icon(b)!), release: false); shot("3-make-folder"); mouse(.leftMouseUp, center(icon(b)!)); spin(0.6)
let made = lib.pages[0][0]
check(made.isFolder && made.children.count == 2 && total() == count, "dropping one app on another makes a folder")
let c = lib.pages[0][1]
drag(center(icon(c)!), center(icon(made)!))
check(made.children.count == 3 && total() == count, "dropping an app on a folder adds it")
click(center(icon(made)!))
let inside = made.children[0]
drag(center(icon(inside)!), CGPoint(x: 845, y: 850))   // between two icons
check(made.children.count == 2 && lib.pages[0].contains { $0 === inside } && total() == count, "dragging out of a folder")
let again = Library(directory: lib.directory); again.load(apps: apps, legacyDatabase: nil)
check(again.snapshot() == lib.snapshot(), "changes are saved")

let mover = lib.pages[0][2]
drag(center(icon(mover)!), CGPoint(x: 1910, y: 400), hold: 1.0)
check(root.page == 1 && lib.pages[1].contains { $0 === mover } && total() == count, "holding at the edge moves an icon to the next page")
drag(CGPoint(x: 300, y: 60), CGPoint(x: 900, y: 60), hold: 0)
check(root.page == 0, "swiping the background changes page")
let wheel = CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: -1, wheel2: 0, wheel3: 0)!
wheel.timestamp = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
root.scrollWheel(with: NSEvent(cgEvent: wheel)!); spin(0.5)
check(root.page == 1, "mouse wheel changes page")
root.wiggling = true; spin(0.2)
check(all(root).allSatisfy(\.wiggling), "Option makes icons wiggle"); root.wiggling = false

type("ter"); shot("4-search")
check(all(root).contains { $0.selected && $0.item.app!.path.hasSuffix("Terminal.app") }, "search selects the best match")
key(#selector(NSResponder.cancelOperation(_:))); check(search.stringValue.isEmpty && closed == 0, "Escape clears the search first")
type("zzprobe"); key(#selector(NSResponder.insertNewline(_:))); spin(3)
check(FileManager.default.fileExists(atPath: marker) && closed == 1, "Return launches the app and closes the launcher")
root.prepareToShow(); spin(0.3)
key(#selector(NSResponder.cancelOperation(_:))); check(closed == 2, "Escape closes the launcher")
click(CGPoint(x: 5, y: 60)); check(closed == 3, "clicking the background closes the launcher")
try? FileManager.default.removeItem(at: lib.directory)
exit(failures == 0 ? 0 : 1)

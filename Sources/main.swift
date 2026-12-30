import AppKit
import Carbon.HIToolbox

final class LauncherWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let library = Library(directory: Library.defaultDirectory)
    private lazy var root = RootView(library: library)
    private var window: LauncherWindow!
    private let wallpaper = CALayer()
    private let cover = MenuBarCover()
    private var visible = false
    private var hotKey: EventHotKeyRef?

    func applicationDidFinishLaunching(_ note: Notification) {
        let event = NSAppleEventManager.shared().currentAppleEvent
        let atLogin = event?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem

        library.load(apps: Library.scan())
        buildWindow()
        buildMenu()
        registerHotKey()
        NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            self?.root.wiggling = event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .option
            return event
        }
        if !atLogin { show() }
    }

    private func buildWindow() {
        window = LauncherWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: false)
        // Just under the Dock, so the Dock stays usable as it did with Launchpad.
        window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.dockWindow)) - 1)
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .ignoresCycle]
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.isReleasedWhenClosed = false
        window.animationBehavior = .none
        window.title = "Launchpad"
        window.appearance = NSAppearance(named: .darkAqua)

        let blur = NSVisualEffectView()
        blur.material = .fullScreenUI
        blur.blendingMode = .behindWindow
        blur.state = .active
        // The blur is only seen when the wallpaper cannot be read.
        let backdrop = NSView()
        backdrop.wantsLayer = true
        backdrop.autoresizingMask = [.width, .height]
        wallpaper.contentsGravity = .resize
        wallpaper.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
        backdrop.layer?.addSublayer(wallpaper)
        blur.addSubview(backdrop)
        cover.onClick = { [weak self] in self?.hide() }
        root.autoresizingMask = [.width, .height]
        blur.addSubview(root)
        window.contentView = blur
        root.close = { [weak self] in self?.hide() }
    }

    private func buildMenu() {
        let main = NSMenu(), app = NSMenu(), edit = NSMenu(title: L("Edit", "Edycja"))
        app.addItem(withTitle: L("Quit Launchpad", "Zakończ Launchpad"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        edit.addItem(withTitle: L("Cut", "Wytnij"), action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: L("Copy", "Kopiuj"), action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: L("Paste", "Wklej"), action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: L("Select All", "Zaznacz wszystko"), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        for menu in [app, edit] { main.addItem(NSMenuItem()); main.items.last!.submenu = menu }
        NSApp.mainMenu = main
    }

    /// Control-Option-L from anywhere. Carbon hot keys need no Accessibility permission.
    private func registerHotKey() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, context in
            Unmanaged<AppDelegate>.fromOpaque(context!).takeUnretainedValue().toggle()
            return noErr
        }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), nil)
        let status = RegisterEventHotKey(UInt32(kVK_ANSI_L), UInt32(controlKey | optionKey),
                                         EventHotKeyID(signature: 0x4C504144, id: 1), GetApplicationEventTarget(), 0, &hotKey)
        if status != noErr { NSLog("Launchpad: shortcut unavailable (\(status))") }
    }

    func applicationShouldHandleReopen(_ app: NSApplication, hasVisibleWindows: Bool) -> Bool { toggle(); return false }
    func applicationDidResignActive(_ note: Notification) { hide() }

    private func toggle() { visible ? hide() : show() }

    private func show() {
        guard !visible else { return }
        visible = true
        let mouse = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) ?? NSScreen.main else { return }
        window.setFrame(screen.frame, display: false)
        root.frame = window.contentView!.bounds
        IconView.still { wallpaper.frame = root.bounds }
        let v = screen.visibleFrame, f = screen.frame
        root.safeRect = CGRect(x: v.minX - f.minX, y: f.maxY - v.maxY, width: v.width, height: v.height)
        window.alphaValue = 0
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        root.prepareToShow()
        zoom(from: 1.12, to: 1)
        cover.alphaValue = 0
        Backdrop.load(for: screen) { [weak self] image in
            guard let self, self.visible else { return }
            IconView.still { self.wallpaper.contents = image }
            if screen.visibleFrame.maxY < screen.frame.maxY {
                self.cover.cover(screen, with: image)
                self.cover.orderFrontRegardless()
                NSAnimationContext.runAnimationGroup { $0.duration = 0.2; self.cover.animator().alphaValue = 1 }
            }
        }
        fade(to: 1)

        // Pick up installs and removals without delaying the opening.
        DispatchQueue.global(qos: .userInitiated).async {
            let apps = Library.scan()
            DispatchQueue.main.async {
                IconCache.shared.forget(except: Set(apps.map(\.path)))
                if self.library.update(apps: apps) { self.root.appsChanged() }
            }
        }
    }

    private func hide() {
        guard visible, window.attachedSheet == nil else { return }
        visible = false
        root.finishDrag()
        zoom(from: 1, to: 1.08)
        fade(to: 0) {
            guard !self.visible else { return }
            self.window.orderOut(nil)
            self.cover.orderOut(nil)
            if NSApp.isActive { NSApp.hide(nil) }   // hands focus back to the previous app
        }
    }

    private func fade(to alpha: CGFloat, then: (() -> Void)? = nil) {
        NSAnimationContext.runAnimationGroup({
            $0.duration = 0.2
            window.animator().alphaValue = alpha
            cover.animator().alphaValue = alpha
        }, completionHandler: then)
    }

    private func zoom(from: CGFloat, to: CGFloat) {
        guard let layer = root.layer, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        func matrix(_ s: CGFloat) -> CATransform3D {   // scale about the middle, wherever the anchor is
            let dx = root.bounds.width * (0.5 - layer.anchorPoint.x), dy = root.bounds.height * (0.5 - layer.anchorPoint.y)
            return CATransform3DTranslate(CATransform3DScale(CATransform3DMakeTranslation(dx, dy, 0), s, s, 1), -dx, -dy, 0)
        }
        let a = CABasicAnimation(keyPath: "transform")
        a.fromValue = matrix(from)
        a.toValue = matrix(to)
        a.duration = 0.22
        a.timingFunction = CAMediaTimingFunction(name: .easeOut)
        layer.add(a, forKey: "zoom")
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()

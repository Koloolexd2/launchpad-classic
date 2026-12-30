import AppKit
import ServiceManagement

/// The whole launcher surface. It handles every mouse event itself; only the text fields get their own.
final class RootView: NSView, NSSearchFieldDelegate {
    let library: Library
    var close: () -> Void = {}
    /// Part of the screen not covered by the menu bar or Dock, in this view's coordinates.
    var safeRect = CGRect.zero { didSet { needsLayout = true } }

    private let pagesView = FlippedView(), resultsView = FlippedView(), dots = DotsView()
    private let searchField = NSSearchField()
    private let emptyLabel = NSTextField(labelWithString: L("No Results", "Brak wyników"))
    private var views: [ObjectIdentifier: IconView] = [:]
    private var resultViews: [IconView] = []
    private(set) var page = 0
    private var selection: Int?

    private var folder: Item?
    private var folderPanel: FlippedView?
    private var folderTitle: NSTextField?
    private var folderViews: [IconView] = []

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    init(library: Library) {
        self.library = library
        super.init(frame: .zero)
        wantsLayer = true
        searchField.placeholderString = L("Search", "Szukaj")
        searchField.delegate = self
        searchField.focusRingType = .none
        searchField.controlSize = .large
        emptyLabel.font = .systemFont(ofSize: 24, weight: .light)
        emptyLabel.textColor = .white
        emptyLabel.alignment = .center
        emptyLabel.isHidden = true
        [pagesView, resultsView, dots, searchField, emptyLabel].forEach(addSubview)
    }
    required init?(coder: NSCoder) { fatalError() }

    // MARK: Layout

    private var searching: Bool { !searchField.stringValue.trimmingCharacters(in: .whitespaces).isEmpty }
    private var grid: CGRect {
        let side = safeRect.width * 0.08
        return CGRect(x: safeRect.minX + side, y: safeRect.minY + 72,
                      width: safeRect.width - side * 2, height: safeRect.height - 72 - 44)
    }
    private var cell: CGSize {
        CGSize(width: grid.width / CGFloat(Library.columns), height: grid.height / CGFloat(Library.rows))
    }
    private var iconSize: CGFloat { max(32, min(128, min(cell.width * 0.62, cell.height - 48))) }

    private func origin(_ index: Int) -> CGPoint {
        CGPoint(x: grid.minX + CGFloat(index % Library.columns) * cell.width,
                y: grid.minY + CGFloat(index / Library.columns) * cell.height)
    }

    override func layout() {
        super.layout()
        guard safeRect.width > 0 else { return }
        searchField.frame = CGRect(x: safeRect.midX - 130, y: safeRect.minY + 22, width: 260, height: 30)
        dots.frame = CGRect(x: safeRect.minX, y: safeRect.maxY - 36, width: safeRect.width, height: 24)
        emptyLabel.frame = CGRect(x: safeRect.minX, y: safeRect.midY - 20, width: safeRect.width, height: 40)
        resultsView.frame = bounds
        arrangePages(animated: false)
        for (i, v) in resultViews.enumerated() { v.size(to: cell, icon: iconSize); v.setFrameOrigin(origin(i)) }
        if folder != nil { layoutFolder(animated: false) }
    }

    private func animate(_ on: Bool, _ duration: TimeInterval = 0.25, _ body: () -> Void, then: (() -> Void)? = nil) {
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = on ? duration : 0
            context.allowsImplicitAnimation = on
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            body()
        }, completionHandler: then)
    }

    private func makeView(_ item: Item) -> IconView {
        let v = IconView(item: item)
        v.onPress = { [weak self, weak v] in if let v { self?.activate(v) } }
        v.wiggling = wiggling
        return v
    }

    /// Brings the icon views in line with the model.
    private func arrangePages(animated: Bool) {
        page = max(0, min(page, library.pages.count - 1))
        var live = Set<ObjectIdentifier>()
        animate(animated) {
            for (p, items) in library.pages.enumerated() {
                for (i, item) in items.enumerated() {
                    let key = ObjectIdentifier(item)
                    live.insert(key)
                    let o = origin(i), target = CGPoint(x: o.x + CGFloat(p) * bounds.width, y: o.y)
                    if let v = views[key] {
                        v.size(to: cell, icon: iconSize)
                        if animated { v.animator().setFrameOrigin(target) } else { v.setFrameOrigin(target) }
                    } else {
                        let v = makeView(item)
                        v.size(to: cell, icon: iconSize)
                        v.setFrameOrigin(target)
                        views[key] = v
                        pagesView.addSubview(v)
                    }
                    views[key]?.alphaValue = item === drag?.item ? 0 : 1
                }
            }
        }
        for (key, v) in views where !live.contains(key) { v.removeFromSuperview(); views[key] = nil }
        positionPages(offset: 0, animated: animated)
    }

    private func positionPages(offset: CGFloat, animated: Bool) {
        let frame = CGRect(x: -CGFloat(page) * bounds.width + offset, y: 0,
                           width: bounds.width * CGFloat(max(1, library.pages.count)), height: bounds.height)
        animate(animated, 0.35) {
            if animated { pagesView.animator().frame = frame } else { pagesView.frame = frame }
        }
        dots.count = library.pages.count
        dots.current = page
    }

    private func go(to p: Int) {
        page = max(0, min(p, library.pages.count - 1))
        select(nil)
        positionPages(offset: 0, animated: true)
    }

    // MARK: Open / refresh

    func prepareToShow() {
        dismissFolder(animated: false)
        searchField.stringValue = ""
        updateSearch()
        select(nil)
        wiggling = false
        views.values.forEach { $0.resetLaunch(); $0.pressed = false }
        layoutSubtreeIfNeeded()
        window?.makeFirstResponder(searchField)
    }

    func appsChanged() {
        guard drag == nil else { return }
        dismissFolder(animated: false)
        views.values.forEach { $0.removeFromSuperview() }
        views = [:]
        arrangePages(animated: false)
        if searching { updateSearch() }
    }

    // MARK: Selection and activation

    private var visibleViews: [IconView] {
        if folder != nil { return folderViews }
        if searching { return resultViews }
        guard library.pages.indices.contains(page) else { return [] }
        return library.pages[page].compactMap { views[ObjectIdentifier($0)] }
    }

    private func select(_ index: Int?) {
        (folderViews + resultViews + Array(views.values)).forEach { if $0.selected { $0.selected = false } }
        let list = visibleViews
        selection = index.flatMap { list.isEmpty ? nil : max(0, min($0, list.count - 1)) }
        if let selection { list[selection].selected = true }
    }

    private func activate(_ v: IconView) {
        if v.item.isFolder { open(folder: v.item); return }
        guard !wiggling, let app = v.item.app else { return }
        animate(true, 0.2) { v.playLaunch() }
        NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: app.path), configuration: .init()) { _, error in
            if let error { NSLog("Launchpad: could not open \(app.path): \(error.localizedDescription)") }
        }
        close()
    }

    // MARK: Search and keyboard

    private func updateSearch() {
        resultViews.forEach { $0.removeFromSuperview() }
        let on = searching
        if on { dismissFolder(animated: false) }
        resultViews = on ? library.search(searchField.stringValue).map(makeView) : []
        for (i, v) in resultViews.enumerated() {
            v.size(to: cell, icon: iconSize)
            v.setFrameOrigin(origin(i))
            resultsView.addSubview(v)
        }
        pagesView.isHidden = on
        dots.isHidden = on
        resultsView.isHidden = !on
        emptyLabel.isHidden = !(on && resultViews.isEmpty)
        select(on ? 0 : nil)
    }

    func controlTextDidChange(_ note: Notification) {
        if note.object as? NSTextField === searchField { updateSearch() }
    }

    func controlTextDidEndEditing(_ note: Notification) {
        guard let field = note.object as? NSTextField, field === folderTitle, let folder else { return }
        let name = field.stringValue.trimmingCharacters(in: .whitespaces)
        if !name.isEmpty, name != folder.title {
            folder.title = name
            library.save()
            views[ObjectIdentifier(folder)]?.refresh()
        }
        field.stringValue = folder.title
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
        if control === folderTitle {
            guard command == #selector(insertNewline(_:)) || command == #selector(cancelOperation(_:)) else { return false }
            window?.makeFirstResponder(searchField)
            return true
        }
        let cols = folder == nil ? Library.columns : folderColumns
        switch command {
        case #selector(cancelOperation(_:)): escape()
        case #selector(insertNewline(_:)):
            if let selection, visibleViews.indices.contains(selection) { activate(visibleViews[selection]) }
        case #selector(moveLeft(_:)): move(-1)
        case #selector(moveRight(_:)): move(1)
        case #selector(moveUp(_:)): move(-cols)
        case #selector(moveDown(_:)): move(cols)
        case #selector(moveToLeftEndOfLine(_:)), #selector(scrollPageUp(_:)): if !searching { go(to: page - 1) }
        case #selector(moveToRightEndOfLine(_:)), #selector(scrollPageDown(_:)): if !searching { go(to: page + 1) }
        default: return false
        }
        return true
    }

    private func move(_ step: Int) {
        guard let current = selection else { return select(0) }
        let next = current + step
        if folder == nil && !searching && abs(step) == 1 {
            if next >= visibleViews.count, page + 1 < library.pages.count { go(to: page + 1); return select(0) }
            if next < 0, page > 0 { go(to: page - 1); return select(visibleViews.count - 1) }
        }
        if visibleViews.indices.contains(next) { select(next) }
    }

    func escape() {
        if searching { searchField.stringValue = ""; updateSearch() }
        else if folder != nil { dismissFolder(animated: true) }
        else { close() }
    }

    /// Holding Option makes icons wiggle and shows the delete badge on App Store apps.
    var wiggling = false {
        didSet {
            guard wiggling != oldValue else { return }
            (Array(views.values) + folderViews + resultViews).forEach { $0.wiggling = wiggling }
        }
    }

    // MARK: Folders

    private var folderColumns: Int {
        let n = folder?.children.count ?? 0
        return n > Library.capacity ? 10 : max(4, min(Library.columns, n))
    }
    private var folderCell: CGSize {
        let rows = CGFloat((max(1, folder?.children.count ?? 1) + folderColumns - 1) / folderColumns)
        return CGSize(width: min(cell.width, grid.width / CGFloat(folderColumns)),
                      height: min(cell.height, (grid.height - 110) / rows))
    }

    private func open(folder item: Item) {
        dismissFolder(animated: false)
        select(nil)
        folder = item
        let panel = FlippedView()
        panel.wantsLayer = true
        panel.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.16).cgColor
        panel.layer?.cornerRadius = 32
        panel.layer?.borderWidth = 1
        panel.layer?.borderColor = NSColor.white.withAlphaComponent(0.18).cgColor

        let title = NSTextField(string: item.title)
        title.isBordered = false
        title.drawsBackground = false
        title.focusRingType = .none
        title.alignment = .center
        title.textColor = .white
        title.font = .systemFont(ofSize: 26, weight: .medium)
        title.delegate = self
        panel.addSubview(title)
        addSubview(panel)
        folderPanel = panel
        folderTitle = title
        folderViews = item.children.map(makeView)
        folderViews.forEach(panel.addSubview)
        layoutFolder(animated: false)
        panel.alphaValue = 0
        animate(true, 0.2) {
            panel.animator().alphaValue = 1
            pagesView.animator().alphaValue = 0
        }
        dots.isHidden = true
        window?.makeFirstResponder(searchField)
    }

    private func layoutFolder(animated: Bool) {
        guard let folder, let panel = folderPanel else { return }
        let c = folderCell, cols = folderColumns
        let rows = (max(1, folder.children.count) + cols - 1) / cols
        let size = CGSize(width: CGFloat(cols) * c.width + 40, height: CGFloat(rows) * c.height + 90)
        panel.frame = CGRect(x: safeRect.midX - size.width / 2, y: max(grid.minY, safeRect.midY - size.height / 2),
                             width: size.width, height: size.height)
        folderTitle?.frame = CGRect(x: 40, y: 18, width: size.width - 80, height: 36)
        let icon = max(32, min(iconSize, min(c.width * 0.62, c.height - 40)))
        animate(animated) {
            for (i, item) in folder.children.enumerated() {
                guard let v = folderViews.first(where: { $0.item === item }) else { continue }
                v.size(to: c, icon: icon)
                let o = CGPoint(x: 20 + CGFloat(i % cols) * c.width, y: 70 + CGFloat(i / cols) * c.height)
                if animated { v.animator().setFrameOrigin(o) } else { v.setFrameOrigin(o) }
                v.alphaValue = item === drag?.item ? 0 : 1
            }
        }
    }

    private func dismissFolder(animated: Bool) {
        guard let panel = folderPanel else { return }
        window?.makeFirstResponder(searchField)   // commits a title being edited
        folder = nil; folderPanel = nil; folderTitle = nil; folderViews = []; selection = nil
        dots.isHidden = searching
        animate(animated, 0.2, {
            if animated {
                panel.animator().alphaValue = 0
                pagesView.animator().alphaValue = 1
            } else { pagesView.alphaValue = 1 }
        }, then: { panel.removeFromSuperview() })
        if !animated { panel.removeFromSuperview() }
    }

    // MARK: Mouse

    override func hitTest(_ point: NSPoint) -> NSView? {
        let p = superview.map { convert(point, from: $0) } ?? point
        if searchField.frame.contains(p) { return super.hitTest(point) }
        if let title = folderTitle, title.convert(title.bounds, to: self).contains(p) { return super.hitTest(point) }
        return bounds.contains(p) ? self : nil
    }

    private func icon(at p: CGPoint) -> IconView? {
        visibleViews.first { $0.hotRect.contains($0.convert(p, from: self)) || $0.badgeRect.contains($0.convert(p, from: self)) }
    }

    private var downPoint = CGPoint.zero
    private var downView: IconView?
    private var moved = false

    override func mouseDown(with event: NSEvent) {
        if folderTitle?.currentEditor() != nil { window?.makeFirstResponder(searchField) }
        downPoint = convert(event.locationInWindow, from: nil)
        moved = false
        downView = icon(at: downPoint)
        downView?.pressed = true
    }

    override func mouseDragged(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        if !moved, hypot(p.x - downPoint.x, p.y - downPoint.y) > 5 {
            moved = true
            if let v = downView, !searching { v.pressed = false; beginDrag(v) }
        }
        guard moved else { return }
        if drag != nil { updateDrag(p) }
        else if downView == nil, folder == nil, !searching { swipe(p.x - downPoint.x, finished: false) }
    }

    override func mouseUp(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        let v = downView
        v?.pressed = false
        downView = nil
        if drag != nil { return endDrag() }
        if moved {
            if v == nil, folder == nil, !searching { swipe(p.x - downPoint.x, finished: true) }
            return
        }
        if let v {
            if v.badgeRect.contains(v.convert(p, from: self)) { confirmRemoval(of: v.item) } else { activate(v) }
        } else if let panel = folderPanel {
            if !panel.frame.contains(p) { dismissFolder(animated: true) }
        } else if !dots.isHidden, let dot = dots.index(at: dots.convert(p, from: self)) { go(to: dot) }
        else { close() }
    }

    override func rightMouseDown(with event: NSEvent) {
        let menu = NSMenu()
        func add(_ title: String, _ action: Selector, _ object: Any? = nil) {
            let entry = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
            entry.target = self
            entry.representedObject = object
        }
        if let v = icon(at: convert(event.locationInWindow, from: nil)) {
            guard let app = v.item.app else { return }
            add(L("Show in Finder", "Pokaż w Finderze"), #selector(reveal(_:)), app.path)
        } else {
            add(L("Open at Login", "Otwieraj podczas logowania"), #selector(toggleLogin))
            menu.items.last?.state = SMAppService.mainApp.status == .enabled ? .on : .off
            menu.addItem(.separator())
            menu.addItem(withTitle: L("Quit Launchpad", "Zakończ Launchpad"),
                         action: #selector(NSApplication.terminate(_:)), keyEquivalent: "")
        }
        NSMenu.popUpContextMenu(menu, with: event, for: self)
    }

    @objc private func reveal(_ sender: NSMenuItem) {
        guard let path = sender.representedObject as? String else { return }
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
        close()
    }

    @objc private func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() }
            else { try SMAppService.mainApp.register() }
        } catch { if let window { NSAlert(error: error).beginSheetModal(for: window) } }
    }

    private func confirmRemoval(of item: Item) {
        guard let app = item.app, let window else { return }
        let alert = NSAlert()
        alert.messageText = L("Move “\(app.name)” to the Trash?", "Przenieść „\(app.name)” do Kosza?")
        alert.addButton(withTitle: L("Move to Trash", "Przenieś do Kosza")).hasDestructiveAction = true
        alert.addButton(withTitle: L("Cancel", "Anuluj"))
        alert.beginSheetModal(for: window) { [weak self] answer in
            guard answer == .alertFirstButtonReturn else { return }
            NSWorkspace.shared.recycle([URL(fileURLWithPath: app.path)]) { _, error in
                DispatchQueue.main.async {
                    if let error { NSAlert(error: error).beginSheetModal(for: window); return }
                    if let self, self.library.update(apps: Library.scan()) { self.appsChanged() }
                }
            }
        }
    }

    // MARK: Paging gestures

    private func swipe(_ dx: CGFloat, finished: Bool) {
        if finished {
            let threshold = bounds.width * 0.12
            go(to: dx < -threshold ? page + 1 : dx > threshold ? page - 1 : page)
        } else {
            let atEnd = (dx > 0 && page == 0) || (dx < 0 && page == library.pages.count - 1)
            positionPages(offset: atEnd ? dx * 0.3 : dx, animated: false)
        }
    }

    private var scrolled: CGFloat = 0
    private var lastWheel: TimeInterval = 0

    override func scrollWheel(with event: NSEvent) {
        guard folder == nil, !searching, drag == nil else { return }
        guard event.momentumPhase.isEmpty else { return }
        if event.phase.isEmpty {   // mouse wheel: one page per notch, not per event
            let d = abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) ? event.scrollingDeltaX : event.scrollingDeltaY
            guard abs(d) > 0.1 else { return }
            if event.timestamp - lastWheel > 0.3 { go(to: d < 0 ? page + 1 : page - 1); lastWheel = event.timestamp }
            return
        }
        if event.phase.contains(.began) { scrolled = 0 }
        scrolled += event.scrollingDeltaX
        if event.phase.contains(.ended) || event.phase.contains(.cancelled) { swipe(scrolled, finished: true) }
        else if scrolled != 0 { swipe(scrolled, finished: false) }
    }

    // MARK: Dragging icons

    private struct Drag {
        let item: Item, ghost: IconView, grab: CGSize
        var source: Item?          // folder the item came from
        var inFolder: Bool
        var base: [[Item]]         // pages without the item
        var target: Target = .none
        var timer: Timer?
        var edgeTimer: Timer?
    }
    private enum Target: Equatable {
        case none, slot(Int, Int), onto(Item)
        static func == (a: Target, b: Target) -> Bool {
            switch (a, b) {
            case (.none, .none): return true
            case let (.slot(p, i), .slot(q, j)): return p == q && i == j
            case let (.onto(x), .onto(y)): return x === y
            default: return false
            }
        }
    }
    private var drag: Drag?

    private func beginDrag(_ v: IconView) {
        let frame = v.convert(v.bounds, to: self)
        let ghost = IconView(item: v.item)
        ghost.size(to: frame.size, icon: v.artRect.width)
        ghost.setFrameOrigin(frame.origin)
        ghost.alphaValue = 0.9
        select(nil)
        addSubview(ghost)
        v.alphaValue = 0
        drag = Drag(item: v.item, ghost: ghost,
                    grab: CGSize(width: downPoint.x - frame.minX, height: downPoint.y - frame.minY),
                    source: folder, inFolder: folder != nil,
                    base: Library.removing(v.item, from: library.pages))
    }

    private func updateDrag(_ p: CGPoint) {
        guard let d = drag else { return }
        d.ghost.setFrameOrigin(CGPoint(x: p.x - d.grab.width, y: p.y - d.grab.height))

        if d.inFolder, let folder, let panel = folderPanel {
            if panel.frame.contains(p) {
                let c = folderCell, q = convert(p, to: panel)
                let col = max(0, min(folderColumns - 1, Int((q.x - 20) / c.width)))
                let row = max(0, Int((q.y - 70) / c.height))
                let index = min(row * folderColumns + col, folder.children.count - 1)
                if folder.children.firstIndex(where: { $0 === d.item }) != index {
                    folder.children.removeAll { $0 === d.item }
                    folder.children.insert(d.item, at: index)
                    layoutFolder(animated: true)
                }
                return
            }
            // Pulled out of the folder: carry on over the page behind it.
            folder.children.removeAll { $0 === d.item }
            drag?.inFolder = false
            drag?.base = library.pages
            views[ObjectIdentifier(folder)]?.refresh()
            dismissFolder(animated: true)
            apply(.slot(page, library.pages[page].count))
        }

        flipAtEdge(p)
        let target = dropTarget(p)
        guard target != drag?.target else { return }
        setReceiving(nil)
        drag?.timer?.invalidate()
        drag?.target = target
        switch target {
        case .none: break
        case .onto(let item): setReceiving(item)
        case .slot:   // wait a moment, so icons do not run away from one aimed at them
            let timer = Timer(timeInterval: 0.15, repeats: false) { [weak self] _ in self?.apply(target) }
            RunLoop.main.add(timer, forMode: .common)
            drag?.timer = timer
        }
    }

    private func dropTarget(_ p: CGPoint) -> Target {
        guard let d = drag else { return .none }
        let items = library.pages[page]
        let fx = (p.x - grid.minX) / cell.width
        let col = max(0, min(Library.columns - 1, Int(floor(fx))))
        let row = max(0, min(Library.rows - 1, Int(floor((p.y - grid.minY) / cell.height))))
        let index = row * Library.columns + col
        let current = items.firstIndex { $0 === d.item }
        if index < items.count {
            if index == current { return .slot(page, index) }
            if !d.item.isFolder, let v = views[ObjectIdentifier(items[index])] {
                let q = v.convert(p, from: self)
                if v.artRect.insetBy(dx: v.artRect.width * 0.15, dy: v.artRect.height * 0.1).contains(q) {
                    return .onto(items[index])
                }
            }
        }
        var slot = index + (fx - CGFloat(col) > 0.5 ? 1 : 0)
        if let current, slot > current { slot -= 1 }
        return .slot(page, min(slot, items.count - (current == nil ? 0 : 1)))
    }

    private func apply(_ target: Target) {
        guard let d = drag, case let .slot(p, i) = target else { return }
        if library.pages.indices.contains(p), i < library.pages[p].count, library.pages[p][i] === d.item { return }
        library.pages = Library.inserting(d.item, into: d.base, page: p, slot: i)
        arrangePages(animated: true)
    }

    private func setReceiving(_ item: Item?) {
        for v in views.values { let on = v.item === item; if v.receiving != on { v.receiving = on } }
    }

    private func flipAtEdge(_ p: CGPoint) {
        let step = p.x < 40 ? -1 : p.x > bounds.width - 40 ? 1 : 0
        guard step != 0 else { drag?.edgeTimer?.invalidate(); drag?.edgeTimer = nil; return }
        guard let d = drag, d.edgeTimer == nil else { return }
        let timer = Timer(timeInterval: 0.7, repeats: true) { [weak self] _ in
            guard let self, let d = self.drag else { return }
            let next = self.page + step
            // One page past the end is allowed: that is how a new page is made.
            guard next >= 0, next < d.base.count || (next == d.base.count && !(d.base.last?.isEmpty ?? true)) else { return }
            self.page = next
            let count = next < d.base.count ? d.base[next].count : 0
            self.drag?.target = .slot(next, min(count, Library.capacity - 1))
            self.apply(self.drag!.target)
        }
        RunLoop.main.add(timer, forMode: .common)
        drag?.edgeTimer = timer
    }

    private func endDrag() {
        guard let d = drag else { return }
        d.timer?.invalidate()
        d.edgeTimer?.invalidate()
        setReceiving(nil)
        var landing: Item = d.item
        if !d.inFolder {
            if case .onto(let target) = d.target {
                library.pages = Library.combining(d.item, onto: target, in: d.base)
                landing = target.isFolder ? target
                    : library.pages.flatMap { $0 }.first { $0.children.contains { $0 === target } } ?? d.item
                views[ObjectIdentifier(landing)]?.refresh()
            } else { apply(d.target) }
            library.tidy(shrunk: d.source)
        } else if let folder { views[ObjectIdentifier(folder)]?.refresh() }
        library.save()
        arrangePages(animated: true)

        let dest = d.inFolder ? folderViews.first { $0.item === landing } : views[ObjectIdentifier(landing)]
        var frame = dest?.frame ?? d.ghost.frame
        if d.inFolder, let panel = folderPanel {
            layoutFolder(animated: false)
            dest?.alphaValue = 0
            frame = convert(dest?.frame ?? .zero, from: panel)
        } else { frame.origin.x -= CGFloat(page) * bounds.width }
        dest?.alphaValue = landing === d.item ? 0 : 1
        drag = nil
        animate(true, 0.2, {
            d.ghost.animator().setFrameOrigin(frame.origin)
            if landing !== d.item { d.ghost.animator().alphaValue = 0 }
        }, then: {
            dest?.alphaValue = 1
            d.ghost.removeFromSuperview()
        })
    }

    /// Puts everything down cleanly if the launcher closes mid-drag.
    func finishDrag() { if drag != nil { endDrag() } }
}

final class FlippedView: NSView { override var isFlipped: Bool { true } }

final class DotsView: NSView {
    var count = 1 { didSet { needsDisplay = true } }
    var current = 0 { didSet { needsDisplay = true } }
    private let spacing: CGFloat = 22, size: CGFloat = 8
    override var isFlipped: Bool { true }

    private func rect(_ i: Int) -> CGRect {
        CGRect(x: bounds.midX + (CGFloat(i) - CGFloat(count - 1) / 2) * spacing - size / 2,
               y: bounds.midY - size / 2, width: size, height: size)
    }
    func index(at p: CGPoint) -> Int? { count < 2 ? nil : (0..<count).first { rect($0).insetBy(dx: -7, dy: -8).contains(p) } }

    override func draw(_ dirtyRect: NSRect) {
        guard count > 1 else { return }
        for i in 0..<count {
            NSColor.white.withAlphaComponent(i == current ? 1 : 0.35).setFill()
            NSBezierPath(ovalIn: rect(i)).fill()
        }
    }
}

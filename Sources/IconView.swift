import AppKit

/// Loads app icons off the main thread and keeps them.
final class IconCache {
    static let shared = IconCache()
    private var images: [String: CGImage] = [:]
    private var waiting: [String: [(CGImage) -> Void]] = [:]
    private let queue = DispatchQueue(label: "icons", qos: .userInitiated, attributes: .concurrent)

    func load(_ path: String, _ done: @escaping (CGImage) -> Void) {
        if let image = images[path] { return done(image) }
        waiting[path, default: []].append(done)
        guard waiting[path]!.count == 1 else { return }
        queue.async {
            var rect = CGRect(x: 0, y: 0, width: 256, height: 256)
            // Safari and some others are links in /Applications; the real path has no alias arrow.
            let real = URL(fileURLWithPath: path).resolvingSymlinksInPath().path
            let image = NSWorkspace.shared.icon(forFile: real).cgImage(forProposedRect: &rect, context: nil, hints: nil)
            DispatchQueue.main.async {
                let callbacks = self.waiting.removeValue(forKey: path) ?? []
                guard let image else { return }
                self.images[path] = image
                callbacks.forEach { $0(image) }
            }
        }
    }

    func forget(except paths: Set<String>) { images = images.filter { paths.contains($0.key) } }
}

final class IconView: NSView {
    let item: Item
    var onPress: (() -> Void)?
    private let plate = CALayer()      // selection background
    private let art = CALayer()        // icon, or folder tile
    private var minis: [CALayer] = []
    private let badge = CALayer()
    private let label = NSTextField(labelWithString: "")
    private(set) var artRect = CGRect.zero

    override var isFlipped: Bool { true }

    init(item: Item) {
        self.item = item
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = false
        plate.backgroundColor = NSColor.white.withAlphaComponent(0.2).cgColor
        plate.cornerRadius = 16
        plate.isHidden = true
        art.contentsGravity = .resizeAspect
        badge.isHidden = true
        let config = NSImage.SymbolConfiguration(pointSize: 40, weight: .regular)
            .applying(.init(paletteColors: [.black, .white]))
        badge.contents = NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: nil)?
            .withSymbolConfiguration(config)
        badge.contentsGravity = .resizeAspect
        [plate, art, badge].forEach { layer?.addSublayer($0) }

        label.alignment = .center
        label.textColor = .white
        label.lineBreakMode = .byTruncatingTail
        label.maximumNumberOfLines = 1
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.6)
        shadow.shadowBlurRadius = 3
        shadow.shadowOffset = NSSize(width: 0, height: -1)
        label.shadow = shadow
        addSubview(label)

        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        refresh()
    }
    required init?(coder: NSCoder) { fatalError() }

    override func accessibilityPerformPress() -> Bool { onPress?(); return onPress != nil }

    /// Re-reads the item: folder contents and title.
    func refresh() {
        label.stringValue = item.title
        setAccessibilityLabel(item.title)
        if let app = item.app {
            IconCache.shared.load(app.path) { [weak self] image in Self.still { self?.art.contents = image } }
            return
        }
        minis.forEach { $0.removeFromSuperlayer() }
        art.backgroundColor = NSColor.white.withAlphaComponent(0.25).cgColor
        minis = item.children.prefix(9).map { child in
            let mini = CALayer()
            mini.contentsGravity = .resizeAspect
            if let path = child.app?.path {
                IconCache.shared.load(path) { image in Self.still { mini.contents = image } }
            }
            art.addSublayer(mini)
            return mini
        }
        arrange()
    }

    static func still(_ body: () -> Void) {
        CATransaction.begin(); CATransaction.setDisableActions(true); body(); CATransaction.commit()
    }

    func size(to size: CGSize, icon: CGFloat) {
        setFrameSize(size)
        let labelHeight: CGFloat = 20
        let top = (size.height - icon - labelHeight - 4) / 2
        artRect = CGRect(x: (size.width - icon) / 2, y: top, width: icon, height: icon)
        label.font = .systemFont(ofSize: icon > 80 ? 13 : 12, weight: .medium)
        label.frame = CGRect(x: 2, y: artRect.maxY + 4, width: size.width - 4, height: labelHeight)
        arrange()
    }

    private func arrange() {
        Self.still {
            // App icons have clear space around them; the folder tile is inset to match.
            let side = artRect.width * (item.isFolder ? 0.82 : 1)
            art.bounds = CGRect(x: 0, y: 0, width: side, height: side)
            art.position = CGPoint(x: artRect.midX, y: artRect.midY)
            plate.frame = CGRect(x: artRect.minX - 10, y: artRect.minY - 8,
                                 width: artRect.width + 20, height: artRect.height + 36)
            badge.frame = CGRect(x: artRect.minX - 6, y: artRect.minY - 6, width: 26, height: 26)
            if item.isFolder {
                art.cornerRadius = side * 0.24
                let gap = side * 0.05, mini3 = (side - gap * 5) / 3
                for (i, mini) in minis.enumerated() {
                    mini.frame = CGRect(x: gap * 1.5 + CGFloat(i % 3) * (mini3 + gap),
                                        y: gap * 1.5 + CGFloat(i / 3) * (mini3 + gap), width: mini3, height: mini3)
                }
            }
        }
    }

    /// The clickable part, in own coordinates.
    var hotRect: CGRect { CGRect(x: artRect.minX, y: artRect.minY, width: artRect.width, height: artRect.height + 24) }
    var badgeRect: CGRect { badge.isHidden ? .null : badge.frame.insetBy(dx: -4, dy: -4) }

    var selected = false { didSet { plate.isHidden = !selected } }
    var pressed = false { didSet { art.opacity = pressed ? 0.6 : 1 } }
    /// Grows while something is held over it to make a folder.
    var receiving = false {
        didSet { art.transform = receiving ? CATransform3DMakeScale(1.18, 1.18, 1) : CATransform3DIdentity }
    }

    var wiggling = false {
        didSet {
            guard wiggling != oldValue else { return }
            badge.isHidden = !(wiggling && item.app?.fromAppStore == true)
            if wiggling {
                let a = CAKeyframeAnimation(keyPath: "transform.rotation.z")
                a.values = [-0.03, 0.03, -0.03]
                a.duration = 0.26
                a.timeOffset = .random(in: 0..<0.26)
                a.repeatCount = .infinity
                art.add(a, forKey: "wiggle")
            } else { art.removeAnimation(forKey: "wiggle") }
        }
    }

    func playLaunch() {
        art.transform = CATransform3DMakeScale(1.6, 1.6, 1)
        art.opacity = 0
    }
    func resetLaunch() { art.transform = CATransform3DIdentity; art.opacity = 1 }
}

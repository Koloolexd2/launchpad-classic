import AppKit
import CoreImage
import ImageIO

/// The blurred wallpaper behind the icons. Drawn as a picture, so open windows do not show through.
enum Backdrop {
    private static var cached: (key: String, image: CGImage)?

    /// Hands over the backdrop: at once when it is ready, otherwise as soon as it has been drawn.
    static func load(for screen: NSScreen, _ done: @escaping (CGImage) -> Void) {
        guard let url = NSWorkspace.shared.desktopImageURL(for: screen) else { return }
        let changed = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
        let key = "\(url.path) \(changed?.timeIntervalSince1970 ?? 0) \(screen.frame.size)"
        if let cached, cached.key == key { return done(cached.image) }
        let aspect = screen.frame.width / screen.frame.height
        DispatchQueue.global(qos: .userInitiated).async {
            guard let image = render(url, aspect: aspect) else { return }
            DispatchQueue.main.async { cached = (key, image); done(image) }
        }
    }

    /// Fills the given shape with the picture, blurred and slightly darkened. Small, since blur hides detail.
    static func render(_ url: URL, aspect: CGFloat) -> CGImage? {
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                        kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceThumbnailMaxPixelSize: 960]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let picture = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let w = CGFloat(picture.width), h = CGFloat(picture.height)
        let size = w / h > aspect ? CGSize(width: h * aspect, height: h) : CGSize(width: w, height: w / aspect)
        let crop = CGRect(x: (w - size.width) / 2, y: (h - size.height) / 2, width: size.width, height: size.height).integral
        let blurred = CIImage(cgImage: picture).clampedToExtent()
            .applyingGaussianBlur(sigma: Double(size.width) / 60)
            .applyingFilter("CIColorControls", parameters: [kCIInputBrightnessKey: -0.08, kCIInputSaturationKey: 1.15])
        return CIContext().createCGImage(blurred, from: crop)
    }
}

/// Covers the menu bar with the matching slice of the backdrop.
final class MenuBarCover: NSWindow {
    var onClick: () -> Void = {}

    init() {
        super.init(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: false)
        level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
        collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        let view = NSView()
        view.wantsLayer = true
        view.layer?.contentsGravity = .resize
        contentView = view
    }

    func cover(_ screen: NSScreen, with image: CGImage) {
        let height = screen.frame.maxY - screen.visibleFrame.maxY
        setFrame(CGRect(x: screen.frame.minX, y: screen.frame.maxY - height, width: screen.frame.width, height: height), display: false)
        contentView?.layer?.contents = image
        let part = height / screen.frame.height
        contentView?.layer?.contentsRect = CGRect(x: 0, y: 1 - part, width: 1, height: part)
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown { onClick() } else { super.sendEvent(event) }
    }
}

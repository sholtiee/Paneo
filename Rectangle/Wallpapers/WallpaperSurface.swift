import AppKit

struct WallpaperDisplay: Identifiable, Equatable {
    let id: String, name: String
    let frame: CGRect
    let scale: CGFloat

    @MainActor static func connected() -> [Self] {
        NSScreen.screens.map { screen in
            let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
            let uuid = number.flatMap { CGDisplayCreateUUIDFromDisplayID($0.uint32Value)?.takeRetainedValue() }
            let id = uuid.map { CFUUIDCreateString(nil, $0) as String } ?? "name:" + screen.localizedName
            return Self(id: id, name: screen.localizedName, frame: screen.frame, scale: screen.backingScaleFactor)
        }
    }
}

struct WallpaperGeometry {
    let displays: [WallpaperDisplay]
    let mode: WallpaperMode

    var size: CGSize { displays.first?.frame.size ?? .zero }
    var scale: CGFloat { displays.map(\.scale).max() ?? 1 }

    /// AppKit points and layer positions use a bottom-left origin. Scene input uses top-left.
    func cursor(_ point: CGPoint) -> CGPoint? {
        guard let display = displays.first(where: { $0.frame.contains(point) }) else { return nil }
        return CGPoint(x: (point.x - display.frame.minX) * size.width / display.frame.width,
                       y: (display.frame.maxY - point.y) * size.height / display.frame.height)
    }

    func viewport(for display: WallpaperDisplay) -> CGRect {
        CGRect(origin: .zero, size: display.frame.size)
    }

    static func placed(_ image: CGSize, in size: CGSize, fit: WallpaperFit) -> CGRect {
        guard image.width > 0, image.height > 0 else { return .zero }
        if fit == .stretch { return CGRect(origin: .zero, size: size) }
        let x = size.width / image.width, y = size.height / image.height
        let ratio = fit == .fill ? max(x, y) : min(x, y)
        let w = image.width * ratio, h = image.height * ratio
        return CGRect(x: (size.width - w) / 2, y: (size.height - h) / 2, width: w, height: h)
    }
}

/// A CALayer holds the last good frame, including after a decoder or scene error.
final class WallpaperSurface: NSView {
    private let picture = CALayer()
    private var imageSize = CGSize.zero
    private var fit = WallpaperFit.fill

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
        layer?.masksToBounds = true
        layer?.addSublayer(picture)
    }

    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        positionImage()
    }

    private func positionImage() {
        let rect = WallpaperGeometry.placed(imageSize, in: bounds.size, fit: fit)
        guard rect != picture.frame else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        picture.frame = rect
        CATransaction.commit()
    }

    func reset() { picture.contents = nil }

    func show(_ image: CGImage, settings: WallpaperSettings, fade: Double = 0) {
        if fade > 0, picture.contents != nil, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            // Fade a frozen snapshot over the running stream. Replacing the next frame
            // must not cancel the transition or keep another player alive.
            let previous = CALayer()
            previous.contents = picture.contents
            previous.frame = picture.frame
            previous.opacity = picture.opacity
            layer?.addSublayer(previous)
            let animation = CABasicAnimation(keyPath: "opacity")
            animation.fromValue = previous.opacity
            animation.toValue = 0
            animation.duration = fade
            animation.fillMode = .forwards
            animation.isRemovedOnCompletion = false
            previous.add(animation, forKey: "fade")
            DispatchQueue.main.asyncAfter(deadline: .now() + fade) { previous.removeFromSuperlayer() }
        }
        fit = settings.fit
        imageSize = CGSize(width: image.width, height: image.height)
        positionImage()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        picture.contents = image
        picture.opacity = Float(1 - settings.dim)
        CATransaction.commit()
    }
}

final class WallpaperWindow: NSWindow {
    let surface = WallpaperSurface(frame: .zero)
    let display: WallpaperDisplay

    init(display: WallpaperDisplay) {
        self.display = display
        super.init(contentRect: display.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        hasShadow = false
        isOpaque = true
        backgroundColor = .black
        ignoresMouseEvents = true
        isExcludedFromWindowsMenu = true
        canHide = false
        hidesOnDeactivate = false
        level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)) + 1)
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        contentView = surface
        setFrame(display.frame, display: true)
        setAccessibilityElement(false)
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

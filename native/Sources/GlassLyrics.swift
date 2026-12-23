import AppKit
import Carbon
import QuartzCore

// MARK: - Helpers

private let overlayDefaults: UserDefaults = {
    let suite = ProcessInfo.processInfo.environment["GLASS_DEFAULTS_SUITE"] ?? "com.leiyu.glasslyrics"
    return UserDefaults(suiteName: suite) ?? .standard
}()

private func clamp<T: Comparable>(_ value: T, _ lower: T, _ upper: T) -> T {
    min(max(value, lower), upper)
}

private func number(_ value: Any?) -> Double? {
    if let n = value as? NSNumber { return n.doubleValue }
    if let s = value as? String { return Double(s) }
    return nil
}

private func trackKey(_ track: Any?) -> String? {
    guard let t = track as? [String: Any] else { return nil }
    let source = t["source"] as? String ?? ""
    if let id = t["id"] {
        return "\(source)|\(id)"
    }
    let name = t["name"] as? String ?? ""
    let artists = (t["artists"] as? [[String: Any]] ?? [])
        .compactMap { $0["name"] as? String }
        .joined(separator: ",")
    if name.isEmpty && artists.isEmpty { return nil }
    return "\(source)|\(name)|\(artists)"
}

private func parseHex(_ raw: String, fallback: NSColor = .white) -> NSColor {
    var hex = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    if hex.hasPrefix("#") { hex.removeFirst() }
    if hex.count == 3 {
        hex = hex.map { String(repeating: String($0), count: 2) }.joined()
    }
    guard hex.count == 6 || hex.count == 8, let value = UInt64(hex, radix: 16) else {
        return fallback
    }
    if hex.count == 6 {
        return NSColor(
            srgbRed: CGFloat((value >> 16) & 0xFF) / 255.0,
            green: CGFloat((value >> 8) & 0xFF) / 255.0,
            blue: CGFloat(value & 0xFF) / 255.0,
            alpha: 1.0
        )
    }
    return NSColor(
        srgbRed: CGFloat((value >> 24) & 0xFF) / 255.0,
        green: CGFloat((value >> 16) & 0xFF) / 255.0,
        blue: CGFloat((value >> 8) & 0xFF) / 255.0,
        alpha: CGFloat(value & 0xFF) / 255.0
    )
}

private func isLightColor(_ color: NSColor) -> Bool {
    guard let c = color.usingColorSpace(.sRGB) else { return true }
    func linear(_ channel: CGFloat) -> CGFloat {
        channel <= 0.04045 ? channel / 12.92 : pow((channel + 0.055) / 1.055, 2.4)
    }
    let luminance = 0.2126 * linear(c.redComponent)
        + 0.7152 * linear(c.greenComponent)
        + 0.0722 * linear(c.blueComponent)
    return luminance > 0.48
}

private func parseLrcFallback(_ text: String) -> [LyricLine] {
    var result: [LyricLine] = []
    let regex = try? NSRegularExpression(pattern: "\\[(\\d{1,3}):(\\d{1,2})(?:[.:](\\d{1,3}))?\\]")
    for rawLine in text.components(separatedBy: .newlines) {
        let ns = rawLine as NSString
        let matches = regex?.matches(in: rawLine, range: NSRange(location: 0, length: ns.length)) ?? []
        if matches.isEmpty { continue }
        var starts: [Double] = []
        for match in matches {
            let minutes = Double(ns.substring(with: match.range(at: 1))) ?? 0
            let seconds = Double(ns.substring(with: match.range(at: 2))) ?? 0
            var millis = 0.0
            if match.range(at: 3).location != NSNotFound {
                let fraction = ns.substring(with: match.range(at: 3))
                if fraction.count == 1, let v = Double(fraction) { millis = v * 100 }
                else if fraction.count == 2, let v = Double(fraction) { millis = v * 10 }
                else if let v = Double(fraction) { millis = v }
            }
            starts.append((minutes * 60 + seconds) * 1000 + millis)
        }
        let lyric = (regex?.stringByReplacingMatches(in: rawLine, range: NSRange(location: 0, length: ns.length), withTemplate: "") ?? rawLine)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        for start in starts { result.append(LyricLine(start: start, text: lyric)) }
    }
    result.sort { $0.start < $1.start }
    return result
}

// MARK: - Models

struct OverlayConfig: Equatable {
    var playedColor: String = "#FFFFFF"
    var unplayedColor: String = "#FFFFFFA6"
    var fontSize: CGFloat = 32
    var width: CGFloat = 720
    var locked: Bool = false
    var visible: Bool = true
    var marquee: Bool = true

    static func parse(_ object: [String: Any], fallback: OverlayConfig) -> OverlayConfig {
        var next = fallback
        if let raw = (object["playedColor"] as? String) ?? (object["textColor"] as? String) {
            var hex = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if hex.hasPrefix("#") { hex.removeFirst() }
            if [3, 6, 8].contains(hex.count), hex.allSatisfy({ $0.isHexDigit }) {
                if hex.count == 3 { hex = hex.map { String(repeating: String($0), count: 2) }.joined() }
                next.playedColor = "#" + hex.uppercased()
            }
        }
        if let raw = object["unplayedColor"] as? String {
            var hex = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if hex.hasPrefix("#") { hex.removeFirst() }
            if [3, 6, 8].contains(hex.count), hex.allSatisfy({ $0.isHexDigit }) {
                if hex.count == 3 { hex = hex.map { String(repeating: String($0), count: 2) }.joined() }
                next.unplayedColor = "#" + hex.uppercased()
            }
        }
        if let size = number(object["fontSize"]) {
            next.fontSize = clamp(CGFloat(size), 16, 96)
        }
        if let width = number(object["width"]) {
            next.width = clamp(CGFloat(width), 280, 2000)
        }
        if let locked = object["locked"] as? Bool {
            next.locked = locked
        } else if let lockedNumber = object["locked"] as? NSNumber {
            next.locked = lockedNumber.boolValue
        }
        if let visible = object["visible"] as? Bool {
            next.visible = visible
        } else if let visibleNumber = object["visible"] as? NSNumber {
            next.visible = visibleNumber.boolValue
        }
        if let marquee = object["marquee"] as? Bool {
            next.marquee = marquee
        } else if let marqueeNumber = object["marquee"] as? NSNumber {
            next.marquee = marqueeNumber.boolValue
        }
        return next
    }
}

struct LyricWord {
    let start: Double
    let end: Double?
    let text: String
}

struct LyricLine {
    let start: Double
    let text: String
    let end: Double?
    let words: [LyricWord]

    init(start: Double, text: String, end: Double? = nil, words: [LyricWord] = []) {
        self.start = start
        self.text = text
        self.end = end
        self.words = words
    }
}

struct PlaybackState {
    let trackKey: String?
    let playing: Bool
    let basePosition: Double
    let baseMono: Double
    let duration: Double

    func position(at now: Double) -> Double {
        let raw = playing ? basePosition + max(0, now - baseMono) * 1000.0 : basePosition
        if duration > 0 { return clamp(raw, 0, duration) }
        return max(0, raw)
    }
}

// MARK: - Single-line text view

final class LyricTextView: NSView {
    private var lyricText = ""
    private var playedColor = NSColor.white
    private var unplayedColor = NSColor.white.withAlphaComponent(0.65)
    private var lyricFontSize: CGFloat = 32
    private var dimmed = false
    private var subtleShadow = false
    private var progress: CGFloat = 0
    private var textWidth: CGFloat = 0
    private var measuredHeight: CGFloat = 0
    private var overflow = false
    private var truncated = false
    private var marqueeEnabled = true
    private var scrollStart = CACurrentMediaTime()

    // Reserve a generous line box: CJK fallback glyphs can extend above and
    // below the nominal size returned by NSAttributedString.size().
    var preferredHeight: CGFloat { max(1, ceil(lyricFontSize * 1.5)) }
    var fontSize: CGFloat { lyricFontSize }
    var measuredTextWidth: CGFloat { textWidth }

    override var isOpaque: Bool { false }
    override var acceptsFirstResponder: Bool { false }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = false
        layer?.backgroundColor = NSColor.clear.cgColor
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func makeShadow(fontSize: CGFloat, dimmed: Bool, subtle: Bool) -> NSShadow {
        let shadow = NSShadow()
        shadow.shadowBlurRadius = subtle ? max(2, fontSize * 0.06) : max(5, fontSize * 0.22)
        shadow.shadowOffset = NSSize(width: 0, height: -1)
        let alpha: CGFloat = subtle ? (dimmed ? 0.12 : 0.24) : (dimmed ? 0.30 : 0.50)
        shadow.shadowColor = NSColor.black.withAlphaComponent(alpha)
        return shadow
    }

    private func makeFont(fontSize: CGFloat, dimmed: Bool) -> NSFont {
        let base = NSFont.systemFont(ofSize: fontSize, weight: dimmed ? .medium : .semibold)
        if let descriptor = base.fontDescriptor.withDesign(.rounded), let rounded = NSFont(descriptor: descriptor, size: fontSize) {
            return rounded
        }
        return base
    }

    private func attributes(color: NSColor, font: NSFont, shadow: NSShadow) -> [NSAttributedString.Key: Any] {
        let alpha = color.alphaComponent * (dimmed ? 0.72 : 1.0)
        return [
            .font: font,
            .foregroundColor: color.withAlphaComponent(alpha),
            .shadow: shadow,
            .kern: 0.25,
        ]
    }

    func configure(
        text: String,
        playedColor: NSColor,
        unplayedColor: NSColor,
        fontSize: CGFloat,
        dimmed: Bool,
        progress: CGFloat,
        marqueeEnabled: Bool = true,
        subtleShadow: Bool = false
    ) {
        let nextProgress = clamp(progress, 0, 1)
        let changed = text != lyricText
            || fontSize != lyricFontSize
            || playedColor != self.playedColor
            || unplayedColor != self.unplayedColor
            || dimmed != self.dimmed
            || marqueeEnabled != self.marqueeEnabled
            || subtleShadow != self.subtleShadow
            || abs(nextProgress - self.progress) > 0.0008
        guard changed else { return }
        let textChanged = text != lyricText
        lyricText = text
        self.playedColor = playedColor
        self.unplayedColor = unplayedColor
        lyricFontSize = fontSize
        self.dimmed = dimmed
        self.marqueeEnabled = marqueeEnabled
        self.subtleShadow = subtleShadow
        self.progress = nextProgress

        let font = makeFont(fontSize: fontSize, dimmed: dimmed)
        let shadow = makeShadow(fontSize: fontSize, dimmed: dimmed, subtle: subtleShadow)
        let attrs = attributes(color: unplayedColor, font: font, shadow: shadow)
        let attributed = NSAttributedString(string: lyricText, attributes: attrs)
        let size = attributed.size()
        textWidth = ceil(size.width)
        measuredHeight = ceil(size.height)
        if textChanged { scrollStart = CACurrentMediaTime() }
        updateMask()
        needsDisplay = true
        if textChanged && window != nil {
            alphaValue = 0
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.16
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                self.animator().alphaValue = 1
            }
        } else if textChanged {
            alphaValue = 1
        }
    }

    override func layout() {
        super.layout()
        updateMask()
        needsDisplay = true
    }

    private func updateMask() {
        guard let hostLayer = layer else { return }
        let mask: CAGradientLayer
        if let existing = hostLayer.mask as? CAGradientLayer {
            mask = existing
        } else {
            mask = CAGradientLayer()
            hostLayer.mask = mask
        }
        mask.frame = bounds
        mask.startPoint = CGPoint(x: 0, y: 0.5)
        mask.endPoint = CGPoint(x: 1, y: 0.5)
        let tooWide = textWidth > bounds.width + 1 && bounds.width > 1
        overflow = tooWide && marqueeEnabled
        truncated = tooWide && !marqueeEnabled
        let fade = clamp(18.0 / max(bounds.width, 1), 0.03, 0.16)
        if overflow {
            mask.colors = [
                NSColor.clear.cgColor,
                NSColor.black.cgColor,
                NSColor.black.cgColor,
                NSColor.clear.cgColor,
            ]
            mask.locations = [0, NSNumber(value: Double(fade)), NSNumber(value: Double(1 - fade)), 1]
        } else if truncated {
            mask.colors = [
                NSColor.black.cgColor,
                NSColor.black.cgColor,
                NSColor.clear.cgColor,
            ]
            mask.locations = [0, NSNumber(value: Double(1 - fade * 1.8)), 1]
        } else {
            mask.colors = [NSColor.black.cgColor, NSColor.black.cgColor]
            mask.locations = [0, 1]
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard !lyricText.isEmpty, let context = NSGraphicsContext.current?.cgContext else { return }
        let font = makeFont(fontSize: lyricFontSize, dimmed: dimmed)
        let shadow = makeShadow(fontSize: lyricFontSize, dimmed: dimmed, subtle: subtleShadow)
        let unplayed = NSAttributedString(string: lyricText, attributes: attributes(color: unplayedColor, font: font, shadow: shadow))
        let played = NSAttributedString(string: lyricText, attributes: attributes(color: playedColor, font: font, shadow: shadow))
        let size = unplayed.size()
        let playedWidth = textWidth * clamp(progress, 0, 1)
        let y = floor((bounds.height - size.height) / 2)

        context.saveGState()
        context.clip(to: bounds)

        let drawCopy: (CGFloat) -> Void = { x in
            guard x < self.bounds.width + 2, x + self.textWidth > -2 else { return }
            unplayed.draw(at: NSPoint(x: x, y: y))
            if playedWidth > 0.5 {
                context.saveGState()
                context.clip(to: CGRect(x: x, y: 0, width: min(playedWidth, self.textWidth), height: self.bounds.height))
                played.draw(at: NSPoint(x: x, y: y))
                context.restoreGState()
            }
        }

        if overflow {
            // Seamless marquee carousel: copy A scrolls out while copy B follows
            // one text-width + gap behind it, then the cycle repeats without a jump.
            let gap: CGFloat = 78
            let speed: CGFloat = 38
            let pause: CGFloat = 1.1
            let cycle = max(1, textWidth + gap)
            let elapsed = CGFloat(max(0, CACurrentMediaTime() - scrollStart))
            let active = max(0, elapsed - pause)
            let offset = (active * speed).truncatingRemainder(dividingBy: cycle)
            drawCopy(-offset)
            drawCopy(cycle - offset)
        } else if truncated {
            drawCopy(0)
        } else {
            drawCopy(floor((bounds.width - size.width) / 2))
        }
        context.restoreGState()
    }
}
// MARK: - Glass container

final class GlassContainerView: NSView {
    private let fallbackEffect = NSVisualEffectView()
    private let fallbackTint = NSView()
    private let fallbackGloss = CAGradientLayer()
    private let contentView = NSView()
    private var glassSurface: NSView!
    private var liquidGlass: AnyObject?
    private var darkGlass = true
    private(set) var usesLiquidGlass = false
    let lyricView = LyricTextView(frame: .zero)

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = false
        layer?.shadowColor = NSColor.black.cgColor
        // Liquid Glass supplies its own edge highlight/refraction. An extra
        // capsule shadow reads as dirty dark corners, so keep the liquid path
        // shadow-free; only the legacy blur fallback uses a soft shadow.
        layer?.shadowOpacity = 0

        contentView.frame = NSRect(origin: .zero, size: frameRect.size)
        contentView.wantsLayer = true
        contentView.layer?.backgroundColor = NSColor.clear.cgColor
        contentView.layer?.masksToBounds = true

        if #available(macOS 26.0, *) {
            // Native Liquid Glass (macOS 26+): real refraction, edge highlights
            // and adaptive material instead of a flat translucent tint.
            let glass = NSGlassEffectView(frame: NSRect(origin: .zero, size: frameRect.size))
            glass.style = .clear
            glass.cornerRadius = frameRect.height / 2
            glass.tintColor = nil
            if #available(macOS 27.0, *) {
                glass.effectIsInteractive = false
            }
            // Keep the glass layer separate from the lyric text so we can
            // dial its translucency toward Dock-like clear glass without
            // also dimming the text.
            let glassContent = NSView(frame: NSRect(origin: .zero, size: frameRect.size))
            glass.contentView = glassContent
            // Clear material alone still reads as frosted in dark mode. Keep
            // the material layer at 76% so background colors and luminance
            // show through more like the Dock; the lyric layer above stays
            // fully opaque/crisp.
            glass.alphaValue = 0.76
            addSubview(glass)
            addSubview(contentView)
            glassSurface = glass
            liquidGlass = glass
            usesLiquidGlass = true
        } else {
            // Pre-macOS 26 fallback: light-touch blur, minimal tint and a thin
            // specular rim so the capsule still reads as glass rather than gray.
            fallbackEffect.blendingMode = .behindWindow
            fallbackEffect.state = .active
            fallbackEffect.material = .underWindowBackground
            fallbackEffect.appearance = NSAppearance(named: .darkAqua)
            fallbackEffect.wantsLayer = true
            fallbackEffect.layer?.masksToBounds = true
            fallbackEffect.layer?.borderWidth = 0.75
            fallbackEffect.layer?.borderColor = NSColor.white.withAlphaComponent(0.34).cgColor
            addSubview(fallbackEffect)
            glassSurface = fallbackEffect

            fallbackTint.wantsLayer = true
            fallbackTint.layer?.backgroundColor = NSColor(calibratedWhite: 0.04, alpha: 0.10).cgColor
            fallbackTint.layer?.masksToBounds = true
            fallbackEffect.addSubview(fallbackTint)

            fallbackGloss.colors = [
                NSColor.white.withAlphaComponent(0.16).cgColor,
                NSColor.white.withAlphaComponent(0.0).cgColor,
            ]
            fallbackGloss.startPoint = CGPoint(x: 0.5, y: 1)
            fallbackGloss.endPoint = CGPoint(x: 0.5, y: 0)
            fallbackTint.layer?.addSublayer(fallbackGloss)

            fallbackEffect.addSubview(contentView)
        }

        contentView.addSubview(lyricView)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func applyColor(_ color: NSColor) {
        let shouldBeDark = isLightColor(color)
        darkGlass = shouldBeDark
        if #available(macOS 26.0, *), let glass = liquidGlass as? NSGlassEffectView {
            // Match the Dock: clear, untinted glass with no outer halo.
            glass.style = .clear
            glass.tintColor = nil
            layer?.shadowOpacity = 0
            layer?.shadowPath = nil
            return
        }

        if darkGlass {
            fallbackEffect.material = .underWindowBackground
            fallbackEffect.appearance = NSAppearance(named: .darkAqua)
            fallbackTint.layer?.backgroundColor = NSColor(calibratedWhite: 0.04, alpha: 0.10).cgColor
            fallbackEffect.layer?.borderColor = NSColor.white.withAlphaComponent(0.34).cgColor
            layer?.shadowOpacity = 0.20
        } else {
            fallbackEffect.material = .popover
            fallbackEffect.appearance = NSAppearance(named: .aqua)
            fallbackTint.layer?.backgroundColor = NSColor(calibratedWhite: 1.0, alpha: 0.20).cgColor
            fallbackEffect.layer?.borderColor = NSColor.black.withAlphaComponent(0.08).cgColor
            layer?.shadowOpacity = 0.14
        }
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        glassSurface.frame = bounds
        let radius = bounds.height / 2
        if #available(macOS 26.0, *), let glass = liquidGlass as? NSGlassEffectView {
            glass.cornerRadius = radius
            glass.contentView?.frame = bounds
        } else {
            fallbackEffect.layer?.cornerRadius = radius
            fallbackTint.frame = fallbackEffect.bounds
            fallbackTint.layer?.cornerRadius = radius
            fallbackGloss.frame = CGRect(x: 0, y: bounds.height * 0.40, width: bounds.width, height: bounds.height * 0.60)
            fallbackGloss.cornerRadius = radius
        }
        contentView.frame = bounds
        contentView.layer?.cornerRadius = radius
        let padX: CGFloat = 8
        let textHeight = max(1, lyricView.preferredHeight)
        lyricView.frame = NSRect(
            x: padX,
            y: floor((bounds.height - textHeight) / 2),
            width: max(1, bounds.width - 2 * padX),
            height: textHeight
        )
        if #available(macOS 26.0, *), liquidGlass is NSGlassEffectView {
            layer?.shadowPath = nil
        } else {
            layer?.shadowRadius = 12
            layer?.shadowOffset = CGSize(width: 0, height: -4)
            layer?.shadowPath = CGPath(roundedRect: bounds, cornerWidth: radius, cornerHeight: radius, transform: nil)
        }
        CATransaction.commit()
    }
}

// MARK: - Panel

final class LyricsPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    // Keep the Liquid Glass material in its active, refracted state without
    // taking keyboard focus away from the user's current app.
    override var isKeyWindow: Bool { true }
}

// MARK: - App controller

final class AppController: NSObject, NSApplicationDelegate, NSMenuDelegate, NSWindowDelegate {
    private let panel: LyricsPanel
    private let glass: GlassContainerView
    private var config = OverlayConfig()
    private var configInitialized = false
    private var effectiveLocked = false
    private var lockOverride: Bool?
    private var state: PlaybackState?
    private var lyricsTrackKey: String?
    private var lyricLines: [LyricLine] = []
    private var lyricsLoading = false
    private var lyricsPresent = false
    private var displayText = ""
    private var displayDim = false
    private var displayProgress: CGFloat = 0
    private var tickTimer: Timer?
    private var inputBuffer = Data()
    private var statusItem: NSStatusItem?
    private var statusMenu: NSMenu?
    private var showMenuItem: NSMenuItem?
    private var lockMenuItem: NSMenuItem?
    private var hotKeyRef: EventHotKeyRef?
    private var hotKeyHandlerRef: EventHandlerRef?
    private var placed = false
    private var settingsPath: String?
    private var contextMenuMonitor: Any?

    private let widthPresets = [280, 360, 440, 520, 600, 720, 840, 960, 1120]
    private let fontSizePresets: [CGFloat] = [16, 20, 24, 28, 32, 36, 40, 48, 56, 64]
    private let playedColorOptions: [(title: String, value: String)] = [
        ("纯白", "#FFFFFF"),
        ("暖金", "#FFD166"),
        ("冰蓝", "#7FE7FF"),
        ("樱粉", "#FF9BC2"),
        ("薄荷", "#8CFFC1"),
        ("蜜桃橙", "#FFB36B"),
    ]
    private let unplayedColorOptions: [(title: String, value: String)] = [
        ("半透明白 · 65%", "#FFFFFFA6"),
        ("更淡的白 · 45%", "#FFFFFF73"),
        ("清晰白 · 80%", "#FFFFFFCC"),
        ("暖米色 · 65%", "#FFE8C7A6"),
        ("冰蓝 · 65%", "#BFE9FFA6"),
        ("樱粉 · 65%", "#FFC7DDA6"),
    ]

    override init() {
        let initial = NSRect(x: 0, y: 0, width: 720, height: 70)
        panel = LyricsPanel(contentRect: initial, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        glass = GlassContainerView(frame: NSRect(origin: .zero, size: initial.size))
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        let arguments = CommandLine.arguments
        if let index = arguments.firstIndex(of: "--settings"), index + 1 < arguments.count {
            settingsPath = arguments[index + 1]
        }
        setupPanel()
        display("桌面歌词 · 等待播放", dimmed: true, progress: 0)
        installContextMenuMonitor()
        startInput()
        startTimer()
        emit(["event": "ready", "version": "1.4.3", "pid": ProcessInfo.processInfo.processIdentifier])
    }

    func applicationWillTerminate(_ notification: Notification) {
        tickTimer?.invalidate()
        if let monitor = contextMenuMonitor { NSEvent.removeMonitor(monitor) }
        if let ref = hotKeyRef { UnregisterEventHotKey(ref) }
        if let handler = hotKeyHandlerRef { RemoveEventHandler(handler) }
    }

    private func setupPanel() {
        panel.contentView = glass
        panel.delegate = self
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.floatingWindow)) + 1)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.hidesOnDeactivate = false
        panel.isFloatingPanel = true
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        panel.isMovableByWindowBackground = true
        panel.ignoresMouseEvents = false
        layoutWindow(firstPlacement: true)
    }

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            let image = NSImage(systemSymbolName: "quote.bubble.fill", accessibilityDescription: "玻璃桌面歌词")
            let symbol = NSImage.SymbolConfiguration(pointSize: 14, weight: .medium)
            button.image = image?.withSymbolConfiguration(symbol)
            button.image?.isTemplate = true
            button.toolTip = "玻璃桌面歌词"
        }
        let menu = NSMenu(title: "玻璃桌面歌词")
        menu.autoenablesItems = false
        menu.delegate = self

        let show = NSMenuItem(title: "隐藏歌词", action: #selector(toggleVisible), keyEquivalent: "")
        show.target = self
        menu.addItem(show)
        showMenuItem = show

        let lock = NSMenuItem(title: "锁定歌词（鼠标穿透）", action: #selector(toggleLockFromMenu), keyEquivalent: "")
        lock.target = self
        menu.addItem(lock)
        lockMenuItem = lock

        menu.addItem(.separator())
        let hint = NSMenuItem(title: "颜色 / 字号 / 宽度：在 YesPlayMusic 插件设置中调整", action: nil, keyEquivalent: "")
        hint.isEnabled = false
        menu.addItem(hint)
        let shortcut = NSMenuItem(title: "⌥⌘L 锁定 / 解锁", action: nil, keyEquivalent: "")
        shortcut.isEnabled = false
        menu.addItem(shortcut)
        menu.addItem(.separator())
        let quit = NSMenuItem(title: "退出桌面歌词", action: #selector(quit), keyEquivalent: "")
        quit.target = self
        menu.addItem(quit)

        item.menu = menu
        statusItem = item
        statusMenu = menu
        refreshMenu()
    }

    func menuWillOpen(_ menu: NSMenu) {
        refreshMenu()
    }

    private func refreshMenu() {
        showMenuItem?.title = panel.isVisible ? "隐藏歌词" : "显示歌词"
        lockMenuItem?.title = effectiveLocked ? "解锁歌词（允许拖动）" : "锁定歌词（鼠标穿透）"
        lockMenuItem?.state = effectiveLocked ? .on : .off
    }

    @objc private func toggleVisible() {
        if panel.isVisible {
            panel.orderOut(nil)
        } else {
            panel.orderFrontRegardless()
        }
        refreshMenu()
    }

    @objc private func toggleLockFromMenu() {
        var next = config
        next.locked = !config.locked
        commitUserConfig(next, changes: ["locked": next.locked ? "true" : ""])
    }

    @objc private func toggleLock() {
        setEffectiveLocked(!effectiveLocked, source: "menu")
        lockOverride = effectiveLocked == config.locked ? nil : effectiveLocked
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }

    private func setEffectiveLocked(_ locked: Bool, source: String) {
        effectiveLocked = locked
        // Keep the window able to receive right-clicks so the context menu
        // can always unlock it. Lock only freezes dragging.
        panel.ignoresMouseEvents = false
        panel.isMovableByWindowBackground = !locked
        refreshMenu()
        emit(["event": "lockChanged", "locked": locked, "source": source])
    }

    // MARK: Right-click context menu

    private func normalizedHex(_ raw: String) -> String? {
        var hex = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if hex.hasPrefix("#") { hex.removeFirst() }
        if hex.count == 3 {
            hex = hex.map { String(repeating: String($0), count: 2) }.joined()
        }
        guard hex.count == 6 || hex.count == 8, hex.allSatisfy({ $0.isHexDigit }) else { return nil }
        return "#" + hex.uppercased()
    }

    private func installContextMenuMonitor() {
        contextMenuMonitor = NSEvent.addLocalMonitorForEvents(matching: [.rightMouseDown]) { [weak self] event in
            guard let self = self, event.window === self.panel else { return event }
            self.showContextMenu(with: event)
            return nil
        }
    }

    private func showContextMenu(with event: NSEvent) {
        guard let content = panel.contentView else { return }
        NSMenu.popUpContextMenu(makeContextMenu(), with: event, for: content)
    }

    private func makeChoice(title: String, action: Selector, value: Any, selected: Bool) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        item.representedObject = value
        item.state = selected ? .on : .off
        return item
    }

    private func makeSubmenu(title: String, items: [NSMenuItem]) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        let submenu = NSMenu(title: title)
        submenu.autoenablesItems = false
        for child in items { submenu.addItem(child) }
        item.submenu = submenu
        return item
    }

    private func makeContextMenu() -> NSMenu {
        let menu = NSMenu(title: "桌面歌词")
        menu.autoenablesItems = false

        let currentWidth = Int(round(config.width))
        let widthItems = widthPresets.map { preset in
            makeChoice(
                title: "\(preset) px",
                action: #selector(chooseWidth(_:)),
                value: NSNumber(value: preset),
                selected: currentWidth == preset
            )
        }
        menu.addItem(makeSubmenu(title: "宽度（最大 \(currentWidth) px）", items: widthItems))

        let currentFont = Int(round(config.fontSize))
        let fontItems = fontSizePresets.map { preset in
            makeChoice(
                title: "\(Int(preset)) px",
                action: #selector(chooseFontSize(_:)),
                value: NSNumber(value: Double(preset)),
                selected: currentFont == Int(preset)
            )
        }
        menu.addItem(makeSubmenu(title: "字体大小（\(currentFont) px）", items: fontItems))
        menu.addItem(.separator())

        let playedItems = playedColorOptions.map { option in
            makeChoice(
                title: option.title,
                action: #selector(choosePlayedColor(_:)),
                value: option.value,
                selected: config.playedColor == option.value
            )
        }
        menu.addItem(makeSubmenu(title: "已播放歌词颜色", items: playedItems))

        let unplayedItems = unplayedColorOptions.map { option in
            makeChoice(
                title: option.title,
                action: #selector(chooseUnplayedColor(_:)),
                value: option.value,
                selected: config.unplayedColor == option.value
            )
        }
        menu.addItem(makeSubmenu(title: "未播放歌词颜色", items: unplayedItems))
        menu.addItem(.separator())

        let lockItem = NSMenuItem(
            title: config.locked ? "解锁（允许拖动）" : "锁定位置（禁止拖动）",
            action: #selector(toggleLockFromMenu),
            keyEquivalent: ""
        )
        lockItem.target = self
        lockItem.state = config.locked ? .on : .off
        menu.addItem(lockItem)
        return menu
    }

    @objc private func chooseWidth(_ sender: NSMenuItem) {
        guard let value = sender.representedObject as? NSNumber else { return }
        var next = config
        next.width = clamp(CGFloat(value.doubleValue), 280, 2000)
        commitUserConfig(next, changes: ["width": "\(Int(next.width))"])
    }

    @objc private func chooseFontSize(_ sender: NSMenuItem) {
        guard let value = sender.representedObject as? NSNumber else { return }
        var next = config
        next.fontSize = clamp(CGFloat(value.doubleValue), 16, 96)
        commitUserConfig(next, changes: ["fontSize": "\(Int(next.fontSize))"])
    }

    @objc private func choosePlayedColor(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let hex = normalizedHex(raw) else { return }
        var next = config
        next.playedColor = hex
        commitUserConfig(next, changes: ["textColor": hex])
    }

    @objc private func chooseUnplayedColor(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let hex = normalizedHex(raw) else { return }
        var next = config
        next.unplayedColor = hex
        commitUserConfig(next, changes: ["unplayedColor": hex])
    }

    private func commitUserConfig(_ next: OverlayConfig, changes: [String: String]) {
        applyConfig(next)
        persistHostSettings(changes)
        emit(["event": "settingsChanged", "settings": changes])
    }

    private func persistHostSettings(_ changes: [String: String]) {
        guard let path = settingsPath else { return }
        let url = URL(fileURLWithPath: path)
        let directory = url.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var dictionary: [String: Any] = [:]
        if let data = try? Data(contentsOf: url),
           let existing = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            dictionary = existing
        }
        for (key, value) in changes { dictionary[key] = value }
        if let data = try? JSONSerialization.data(withJSONObject: dictionary, options: [.prettyPrinted, .sortedKeys]) {
            try? data.write(to: url, options: .atomic)
        }
    }

    // MARK: Config and window geometry

    private func windowHeight(for fontSize: CGFloat) -> CGFloat {
        // 5 px top + 5 px bottom around the single-line text box.
        ceil(fontSize * 1.5) + 10
    }

    /// Short lines shrink the capsule to hug the text. The configured width
    /// is the maximum width (and the width used once a line overflows).
    private func targetWindowWidth() -> CGFloat {
        let textWidth = glass.lyricView.measuredTextWidth
        guard textWidth > 1 else { return config.width }
        return min(config.width, max(120, ceil(textWidth) + 16))
    }

    private func layoutWindow(firstPlacement: Bool = false, anchorTopLeft: Bool = false) {
        let width = targetWindowWidth()
        let height = windowHeight(for: config.fontSize)
        var frame = panel.frame
        let oldFrame = frame
        frame.size = NSSize(width: width, height: height)

        if firstPlacement && !placed {
            if let sx = overlayDefaults.object(forKey: "windowX") as? Double,
               let sy = overlayDefaults.object(forKey: "windowY") as? Double {
                frame.origin = NSPoint(x: sx, y: sy)
                frame = recoverStartupFrame(frame)
            } else {
                frame.origin = defaultOrigin(width: width, height: height)
            }
            placed = true
        } else if anchorTopLeft && oldFrame.width > 0 && oldFrame.height > 0 {
            // Keep the left edge and top fixed when adaptive width or font size
            // changes, so moving to the next lyric line never shifts the window
            // sideways around its center.
            frame.origin = NSPoint(x: oldFrame.minX, y: oldFrame.maxY - height)
        } else if !placed {
            frame.origin = defaultOrigin(width: width, height: height)
            placed = true
        }
        panel.setFrame(frame, display: true)
        glass.layoutSubtreeIfNeeded()
    }

    private func defaultOrigin(width: CGFloat, height: CGFloat) -> NSPoint {
        // NSScreen.main is unreliable for an accessory app with no key window.
        // Prefer the display under the pointer, then the first available display.
        let pointer = NSEvent.mouseLocation
        let screen = NSScreen.screens.first(where: { $0.frame.contains(pointer) }) ?? NSScreen.screens.first
        guard let visible = screen?.visibleFrame else { return NSPoint(x: 100, y: 120) }
        return NSPoint(
            x: floor(visible.midX - width / 2),
            y: floor(visible.minY + max(72, visible.height * 0.10))
        )
    }

    /// Called only once at startup for a previously saved position. Positions
    /// that are already visible in the usable area are left untouched; a saved
    /// capsule completely hidden behind the Dock / off every display is nudged
    /// minimally back into view instead of being reset to the default spot.
    /// Never called while lyrics change.
    private func recoverStartupFrame(_ frame: NSRect) -> NSRect {
        for screen in NSScreen.screens {
            let intersection = frame.intersection(screen.visibleFrame)
            if intersection.width >= 40 && intersection.height >= 20 { return frame }
        }
        func area(_ a: NSRect, _ b: NSRect) -> CGFloat {
            let i = a.intersection(b)
            return i.isNull ? 0 : i.width * i.height
        }
        let screen = NSScreen.screens.max(by: { area($0.frame, frame) < area($1.frame, frame) })
            ?? NSScreen.screens.first
        guard let visible = screen?.visibleFrame else { return frame }
        var result = frame
        let margin: CGFloat = 10
        let minX = visible.minX + margin
        let maxX = max(minX, visible.maxX - margin - result.width)
        let minY = visible.minY + margin
        let maxY = max(minY, visible.maxY - margin - result.height)
        let usable = frame.intersection(visible)
        // Correct only the axis that is actually hidden. A wide capsule that
        // partially hangs over a side edge keeps its dragged x coordinate.
        if usable.width < 40 { result.origin.x = clamp(result.origin.x, minX, maxX) }
        if usable.height < 20 { result.origin.y = clamp(result.origin.y, minY, maxY) }
        return result
    }

    func windowDidMove(_ notification: Notification) {
        let frame = panel.frame
        overlayDefaults.set(Double(frame.origin.x), forKey: "windowX")
        overlayDefaults.set(Double(frame.origin.y), forKey: "windowY")
    }

    private func applyConfig(_ incoming: OverlayConfig) {
        let oldLocked = config.locked
        let wasInitialized = configInitialized
        config = incoming
        configInitialized = true
        let played = parseHex(config.playedColor)
        let unplayed = parseHex(config.unplayedColor, fallback: played.withAlphaComponent(0.65))
        glass.applyColor(played)
        glass.lyricView.configure(
            text: displayText,
            playedColor: played,
            unplayedColor: unplayed,
            fontSize: config.fontSize,
            dimmed: displayDim,
            progress: displayProgress,
            marqueeEnabled: config.marquee,
            subtleShadow: glass.usesLiquidGlass
        )
        layoutWindow(anchorTopLeft: !wasInitialized)
        if config.visible {
            if !panel.isVisible { panel.orderFrontRegardless() }
        } else if panel.isVisible {
            panel.orderOut(nil)
        }
        if !wasInitialized || incoming.locked != oldLocked {
            lockOverride = nil
            setEffectiveLocked(incoming.locked, source: "config")
        }
    }

    // MARK: Timers and rendering

    private func startTimer() {
        let timer = Timer(timeInterval: 1.0 / 60.0, target: self, selector: #selector(tick), userInfo: nil, repeats: true)
        RunLoop.main.add(timer, forMode: .common)
        tickTimer = timer
    }

    @objc private func tick() {
        let now = CACurrentMediaTime()
        guard let current = state, let key = current.trackKey else {
            display("桌面歌词 · 等待播放", dimmed: true, progress: 0)
            return
        }
        if lyricsTrackKey != key {
            display(lyricsLoading ? "歌词加载中…" : "正在加载歌词…", dimmed: true, progress: 0)
            return
        }
        if lyricLines.isEmpty {
            display(lyricsPresent ? "暂无歌词" : (lyricsLoading ? "歌词加载中…" : "暂无歌词"), dimmed: true, progress: 0)
            return
        }
        let position = current.position(at: now)
        let index = lineIndex(at: position)
        if index < 0 {
            let first = lyricLines[0].text.trimmingCharacters(in: .whitespacesAndNewlines)
            display(first.isEmpty ? "♪" : first, dimmed: true, progress: 0)
        } else {
            let text = lyricLines[index].text.trimmingCharacters(in: .whitespacesAndNewlines)
            let progress = progressForLine(index: index, position: position, duration: current.duration)
            display(text.isEmpty ? "♪" : text, dimmed: false, progress: progress)
        }
    }

    private func lineIndex(at position: Double) -> Int {
        var low = 0
        var high = lyricLines.count - 1
        var answer = -1
        while low <= high {
            let mid = (low + high) / 2
            if lyricLines[mid].start <= position {
                answer = mid
                low = mid + 1
            } else {
                high = mid - 1
            }
        }
        return answer
    }

    private func progressForLine(index: Int, position: Double, duration: Double) -> CGFloat {
        let line = lyricLines[index]
        if position <= line.start { return 0 }
        let nextStart = index + 1 < lyricLines.count ? lyricLines[index + 1].start : nil
        let end = line.end ?? nextStart ?? (duration > line.start ? duration : line.start + 8000)

        if !line.words.isEmpty {
            let totalChars = max(1, line.text.count)
            var playedChars = 0.0
            for (wordIndex, word) in line.words.enumerated() {
                let wordLength = Double(max(0, word.text.count))
                let wordEnd = word.end
                    ?? (wordIndex + 1 < line.words.count ? line.words[wordIndex + 1].start : end)
                if position >= wordEnd {
                    playedChars += wordLength
                } else if position > word.start && wordEnd > word.start {
                    playedChars += wordLength * clamp((position - word.start) / (wordEnd - word.start), 0, 1)
                    break
                } else {
                    break
                }
            }
            return CGFloat(clamp(playedChars / Double(totalChars), 0, 1))
        }

        guard end > line.start else { return position >= line.start ? 1 : 0 }
        return CGFloat(clamp((position - line.start) / (end - line.start), 0, 1))
    }

    private func display(_ text: String, dimmed: Bool, progress: CGFloat = 0) {
        let played = parseHex(config.playedColor)
        let unplayed = parseHex(config.unplayedColor, fallback: played.withAlphaComponent(0.65))
        displayText = text
        displayDim = dimmed
        displayProgress = clamp(progress, 0, 1)
        glass.lyricView.configure(
            text: text,
            playedColor: played,
            unplayedColor: unplayed,
            fontSize: config.fontSize,
            dimmed: dimmed,
            progress: displayProgress,
            marqueeEnabled: config.marquee,
            subtleShadow: glass.usesLiquidGlass
        )
        if abs(panel.frame.width - targetWindowWidth()) > 0.5 {
            layoutWindow(anchorTopLeft: true)
        }
    }

    // MARK: Input protocol

    private func startInput() {
        let handle = FileHandle.standardInput
        handle.readabilityHandler = { [weak self] input in
            let data = input.availableData
            if data.isEmpty {
                input.readabilityHandler = nil
                DispatchQueue.main.async { NSApp.terminate(nil) }
                return
            }
            self?.consumeInput(data)
        }
    }

    private func consumeInput(_ data: Data) {
        inputBuffer.append(data)
        while let newline = inputBuffer.firstIndex(of: 0x0A) {
            let lineData = inputBuffer.subdata(in: inputBuffer.startIndex..<newline)
            inputBuffer.removeSubrange(inputBuffer.startIndex...newline)
            guard !lineData.isEmpty, let string = String(data: lineData, encoding: .utf8),
                  let object = try? JSONSerialization.jsonObject(with: Data(string.utf8)) as? [String: Any] else {
                continue
            }
            DispatchQueue.main.async { [weak self] in
                self?.handle(object)
            }
        }
    }

    private func handle(_ message: [String: Any]) {
        switch message["type"] as? String {
        case "config":
            applyConfig(OverlayConfig.parse(message, fallback: config))
        case "state":
            handleState(message)
        case "lyrics":
            handleLyrics(message)
        case "testMove":
            guard ProcessInfo.processInfo.environment["GLASS_TEST_MODE"] == "1",
                  let x = number(message["x"]), let y = number(message["y"]) else { break }
            var frame = panel.frame
            frame.origin = NSPoint(x: x, y: y)
            panel.setFrame(frame, display: true)
        default:
            break
        }
    }

    private func handleState(_ message: [String: Any]) {
        let key = trackKey(message["track"])
        let requestedDuration = max(0, number(message["duration"]) ?? 0)
        var position = max(0, number(message["position"]) ?? 0)
        let playing = (message["playing"] as? Bool ?? false) && key != nil
        if playing, let updatedAt = number(message["updatedAt"]) {
            let delay = Date().timeIntervalSince1970 * 1000.0 - updatedAt
            if delay > 0 && delay < 5000 { position += delay }
        }
        if requestedDuration > 0 { position = clamp(position, 0, requestedDuration) }
        state = PlaybackState(
            trackKey: key,
            playing: playing,
            basePosition: position,
            baseMono: CACurrentMediaTime(),
            duration: requestedDuration
        )
    }

    private func handleLyrics(_ message: [String: Any]) {
        let key = trackKey(message["track"])
        let raw = message["lyrics"] as? [String: Any]
        var lines: [LyricLine] = []
        if let rawLines = raw?["lines"] as? [[String: Any]] {
            for rawLine in rawLines {
                guard let start = number(rawLine["start"]) else { continue }
                var words: [LyricWord] = []
                if let rawWords = rawLine["words"] as? [[String: Any]] {
                    for rawWord in rawWords {
                        guard let wordStart = number(rawWord["start"]) else { continue }
                        let wordEnd = number(rawWord["end"]).map { max(wordStart, $0) }
                        words.append(LyricWord(start: max(0, wordStart), end: wordEnd, text: rawWord["text"] as? String ?? ""))
                    }
                }
                let rawText = rawLine["text"] as? String ?? ""
                let text = rawText.isEmpty && !words.isEmpty ? words.map { $0.text }.joined() : rawText
                let rawEnd = number(rawLine["end"])
                let end = rawEnd.map { max(start, $0) }
                lines.append(LyricLine(start: max(0, start), text: text, end: end, words: words))
            }
        }
        if lines.isEmpty, let lrc = raw?["lrc"] as? String {
            lines = parseLrcFallback(lrc)
        }
        lines.sort { $0.start < $1.start }
        lyricLines = lines
        lyricsTrackKey = key
        lyricsPresent = raw != nil
        lyricsLoading = message["loading"] as? Bool ?? false
    }

    private func emit(_ object: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: object), var line = String(data: data, encoding: .utf8) else { return }
        line += "\n"
        FileHandle.standardOutput.write(Data(line.utf8))
    }

    // MARK: Global shortcut

    private func registerHotKey() {
        var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let callback: EventHandlerUPP = { _, _, userData in
            guard let userData else { return noErr }
            let controller = Unmanaged<AppController>.fromOpaque(userData).takeUnretainedValue()
            DispatchQueue.main.async { controller.toggleLock() }
            return noErr
        }
        InstallEventHandler(
            GetApplicationEventTarget(),
            callback,
            1,
            &eventType,
            Unmanaged.passUnretained(self).toOpaque(),
            &hotKeyHandlerRef
        )
        let hotKeyID = EventHotKeyID(signature: OSType(0x474C5953), id: 1)
        RegisterEventHotKey(
            UInt32(kVK_ANSI_L),
            UInt32(cmdKey | optionKey),
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &hotKeyRef
        )
    }
}

let application = NSApplication.shared
let controller = AppController()
application.delegate = controller
application.run()

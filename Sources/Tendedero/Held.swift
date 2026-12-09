import AppKit
import SwiftUI

// Private but long stable, like the calls in FullScreen.swift.
@_silgen_name("CGSMainConnectionID")
private func CGSMainConnectionID() -> Int32

@_silgen_name("CGSSetConnectionProperty")
private func CGSSetConnectionProperty(_ connection: Int32, _ target: Int32,
                                      _ key: CFString, _ value: CFTypeRef) -> Int32

/// A photo taken off the line to keep in front of you while you work: a
/// design to copy, numbers to type in, steps to follow. It is the photo
/// itself, not a copy: its clip waits empty on the line, and Hang back, or
/// Escape, sends it home.
///
/// It opens in the middle of the screen you are on, framed like a card.
/// Drag it anywhere; stretch it from an edge or a corner, or pinch or scroll
/// over it to zoom. Several can be held at
/// once. It never takes the app you are working in out of the front.
@MainActor
final class Held: NSObject {
    private static var open: [UUID: Held] = [:]

    let id: UUID
    let url: URL
    private let panel: HeldPanel
    private let view: HeldView
    /// Its size at 100%, in points.
    private let natural: NSSize
    /// Set for copied text, which reflows instead of keeping a shape.
    private let noteScale: NoteScale?
    /// Called with where it was on screen, to fly back to its clip from there.
    private let onHangBack: (UUID, CGRect) -> Void

    static var heldIDs: Set<UUID> { Set(open.keys) }

    /// No sharper than the screen it is on can show.
    private var maxPixels: Int {
        guard let screen = panel.screen ?? NSScreen.main else { return 2400 }
        return Int(max(screen.frame.width, screen.frame.height) * screen.backingScaleFactor)
    }

    static func show(_ id: UUID, url: URL, line: Line, onHangBack: @escaping (UUID, CGRect) -> Void) {
        guard open[id] == nil,
              let screen = LinePanel.screenUnderPointer() else { return }
        _ = cursorInBackground
        // No sharper than the screen can show, so a huge image stays light.
        let longest = max(screen.frame.width, screen.frame.height) * screen.backingScaleFactor
        guard let image = makeThumbnail(url, maxPixels: Int(longest), full: true), image.size.width > 0 else { return }
        open[id] = Held(id: id, url: url, image: image, on: screen, line: line, onHangBack: onHangBack)
    }

    static func hangBack(_ id: UUID) { open[id]?.hangBack() }

    /// A held photo shows the resize cursor itself, from an app that is not
    /// in front. Some apps in front, Finder among them, put their own cursor
    /// back at once unless the window server lets this one set it from the
    /// background. Asked once, the first time a photo is held.
    private static let cursorInBackground: Void = {
        let connection = CGSMainConnectionID()
        _ = CGSSetConnectionProperty(connection, connection, "SetsCursorInBackground" as CFString, kCFBooleanTrue)
    }()

    /// A held note whose file was edited shows the new words, and a held
    /// photo the new picture.
    static func reload(_ url: URL) {
        for held in open.values where held.url == url {
            if let note = Note.peek(url) {
                held.view.show(note)
            } else if !isRecording(url), let image = makeThumbnail(url, maxPixels: held.maxPixels, full: true) {
                held.view.show(image)
            }
        }
    }

    static func hangEverythingBack() {
        for held in open.values { held.hangBack() }
    }

    /// Its photo left the line some other way: the file moved, for example.
    static func forget(except live: Set<UUID>) {
        for (id, held) in open where !live.contains(id) {
            held.panel.close()
            open[id] = nil
        }
    }

    private init(id: UUID, url: URL, image: NSImage, on screen: NSScreen, line: Line,
                 onHangBack: @escaping (UUID, CGRect) -> Void) {
        self.id = id
        self.url = url
        self.onHangBack = onHangBack
        let scale = screen.backingScaleFactor
        natural = NSSize(width: image.size.width / scale + HeldView.border * 2,
                         height: image.size.height / scale + HeldView.border * 2)
        let note = isText(url) ? Note.cached(url) : nil
        noteScale = note == nil ? nil : NoteScale()
        view = HeldView(image: image, note: note, scale: noteScale)
        panel = HeldPanel(content: view)
        super.init()
        view.onHangBack = { [weak self] in self?.hangBack() }
        view.onZoom = { [weak self] factor, anchor in self?.zoom(by: factor, around: anchor) }
        view.onActualSize = { [weak self] in self?.actualSize() }
        view.onCopy = { line.copy(id) }
        panel.onCopy = { line.copy(id) }
        panel.onEscape = { [weak self] in self?.hangBack() }
        view.onMarkup = { line.markup(id) }
        view.onQuickLook = { line.quickLook(id) }
        // Stretched from an edge or a corner, a photo keeps its shape; a
        // note takes any shape and its text reflows.
        if noteScale == nil { panel.contentAspectRatio = natural }
        panel.minSize = NSSize(width: noteScale == nil ? 80 : 120, height: 80)
        panel.setFrame(startFrame(on: screen), display: false)
        panel.orderFrontRegardless()
    }

    /// In the middle of the screen, each new one a little lower and to the
    /// right so none hides another. Never bigger than most of the screen.
    private func startFrame(on screen: NSScreen) -> NSRect {
        let area = screen.visibleFrame
        let fit = min(1, area.width * 0.7 / natural.width, area.height * 0.7 / natural.height)
        let w = natural.width * fit, h = natural.height * fit
        let step = CGFloat((Self.open.count) % 8) * 24
        return NSRect(x: area.midX - w / 2 + step, y: area.midY - h / 2 - step, width: w, height: h)
    }

    /// Zooms keeping the point under the pointer where it is.
    private func zoom(by factor: CGFloat, around anchor: NSPoint) {
        let frame = panel.frame
        if let noteScale {
            // A note grows from the shape it has, words included.
            let u = min(max(noteScale.u * factor, 0.9), 8)
            let f = u / noteScale.u
            let w = frame.width * f, h = frame.height * f
            guard w >= 120, h >= 80 else { return }
            noteScale.u = u
            let fx = (anchor.x - frame.minX) / frame.width, fy = (anchor.y - frame.minY) / frame.height
            panel.setFrame(NSRect(x: anchor.x - w * fx, y: anchor.y - h * fy, width: w, height: h), display: true)
            return
        }
        let scale = min(max(frame.width * factor / natural.width, 0.1), 4)
        let w = natural.width * scale, h = natural.height * scale
        guard w >= 60, h >= 60 else { return }
        let fx = (anchor.x - frame.minX) / frame.width, fy = (anchor.y - frame.minY) / frame.height
        panel.setFrame(NSRect(x: anchor.x - w * fx, y: anchor.y - h * fy, width: w, height: h), display: true)
    }

    private func actualSize() {
        noteScale?.u = NoteScale.natural
        let frame = panel.frame
        panel.setFrame(NSRect(x: frame.midX - natural.width / 2, y: frame.midY - natural.height / 2,
                              width: natural.width, height: natural.height), display: true)
    }

    private func hangBack() {
        let frame = panel.frame
        panel.close()
        Self.open[id] = nil
        onHangBack(id, frame)
    }
}

/// Floats over every app and Space, under the line so it never covers it.
/// A click makes it key without bringing Tendedero to the front, so the app
/// you work in stays active; it then takes Escape and ⌘C.
private final class HeldPanel: NSPanel {
    /// ⌘C copies what is selected in a held note, else the whole item.
    var onCopy: () -> Void = {}
    var onEscape: () -> Void = {}

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard event.modifierFlags.contains(.command), let key = event.charactersIgnoringModifiers else {
            return super.performKeyEquivalent(with: event)
        }
        let text = firstResponder as? NSTextView
        switch key {
        case "c":
            if let text, text.selectedRange().length > 0 { text.copy(nil) } else { onCopy() }
            return true
        case "a":
            guard let text else { return super.performKeyEquivalent(with: event) }
            text.selectAll(nil)
            return true
        default:
            return super.performKeyEquivalent(with: event)
        }
    }

    /// Escape hangs it back, even while its text has the focus.
    override func cancelOperation(_ sender: Any?) { onEscape() }

    init(content: NSView) {
        // Resizable from its edges and corners, like any window.
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel, .resizable],
                   backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue - 1)
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        isMovableByWindowBackground = true
        becomesKeyOnlyIfNeeded = false
        // Set on purpose: by default clicks fall through the transparent
        // pixels outside the rounded corners, so the corners could not be
        // grabbed to resize.
        ignoresMouseEvents = false
        contentView = content
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

/// The photo in a glass frame like the cards on the line. Its only control
/// is the button in the corner, which hangs it back, shown on hover like the
/// cards' own; everything else is in its menu.
private final class HeldView: NSVisualEffectView {
    static let border: CGFloat = 6

    var onHangBack: () -> Void = {}
    var onZoom: (CGFloat, NSPoint) -> Void = { _, _ in }
    var onActualSize: () -> Void = {}
    var onCopy: () -> Void = {}
    var onMarkup: () -> Void = {}
    var onQuickLook: () -> Void = {}

    private let photo = CALayer()
    /// Copied text is held as real, selectable text instead of a picture.
    private var sheet: NSView?
    private var noteScale: NoteScale?
    private let hangBackButton = CornerButton(symbol: "arrow.up.to.line")

    init(image: NSImage, note: Note? = nil, scale: NoteScale? = nil) {
        super.init(frame: .zero)
        material = .popover
        blendingMode = .behindWindow
        state = .active
        wantsLayer = true
        layer?.cornerRadius = 12
        layer?.masksToBounds = true
        layer?.borderWidth = 0.5
        layer?.borderColor = NSColor.white.withAlphaComponent(0.45).cgColor
        if let note {
            let scale = scale ?? NoteScale()
            noteScale = scale
            let host = NSHostingView(rootView: HeldNote(note: note, scale: scale))
            host.wantsLayer = true
            host.layer?.cornerRadius = 7
            host.layer?.masksToBounds = true
            addSubview(host)
            sheet = host
        } else {
            photo.contents = image
            photo.contentsGravity = .resizeAspect
            photo.cornerRadius = 7
            photo.masksToBounds = true
            layer?.addSublayer(photo)
        }
        hangBackButton.alphaValue = 0
        hangBackButton.onPress = { [weak self] in self?.onHangBack() }
        hangBackButton.setAccessibilityLabel(L("Hang back"))
        addSubview(hangBackButton)
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
    }

    required init?(coder: NSCoder) { fatalError() }

    func show(_ image: NSImage) {
        guard sheet == nil else { return }
        photo.contents = image
    }

    func show(_ note: Note) {
        guard let host = sheet as? NSHostingView<HeldNote>, let noteScale else { return }
        host.rootView = HeldNote(note: note, scale: noteScale)
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        photo.frame = bounds.insetBy(dx: Self.border, dy: Self.border)
        sheet?.frame = bounds.insetBy(dx: Self.border, dy: Self.border)
        photo.contentsScale = window?.backingScaleFactor ?? 2
        CATransaction.commit()
        hangBackButton.frame = NSRect(x: 9, y: bounds.height - 29, width: 20, height: 20)
    }

    override func updateTrackingAreas() {
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect],
                                       owner: self))
        super.updateTrackingAreas()
    }

    override func mouseEntered(with event: NSEvent) {
        showButton(true)
        showEdgeCursor(event)
    }
    override func mouseExited(with event: NSEvent) {
        showButton(false)
        edgeCursor = nil
        NSCursor.arrow.set()
    }

    /// The resize cursor showing over an edge, if any.
    private var edgeCursor: NSCursor?

    /// macOS shows the resize cursor over the edges of the key window only,
    /// and a held photo is not key until clicked: it should not take the keys
    /// from the app you are in. So it shows that cursor itself, near an edge.
    override func mouseMoved(with event: NSEvent) { showEdgeCursor(event) }

    private func showEdgeCursor(_ event: NSEvent) {
        guard window?.isKeyWindow != true else { return }
        let p = convert(event.locationInWindow, from: nil)
        let edge: CGFloat = 6
        let left = p.x < edge, right = p.x > bounds.width - edge
        let bottom = p.y < edge, top = p.y > bounds.height - edge
        guard left || right || top || bottom else {
            edgeCursor = nil
            return NSCursor.arrow.set()
        }
        let cursor: NSCursor
        if #available(macOS 15.0, *) {
            let position: NSCursor.FrameResizePosition =
                top ? (left ? .topLeft : right ? .topRight : .top)
                    : bottom ? (left ? .bottomLeft : right ? .bottomRight : .bottom)
                    : left ? .left : .right
            cursor = NSCursor.frameResize(position: position, directions: .all)
        } else {
            cursor = (left || right) && !(top || bottom) ? NSCursor.resizeLeftRight : NSCursor.resizeUpDown
        }
        edgeCursor = cursor
        cursor.set()
        // The app in front may put its own cursor back just after, answering
        // the same move: set it again once that has passed.
        for delay in [0.05, 0.2] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self, self.edgeCursor === cursor, self.window?.isKeyWindow != true else { return }
                cursor.set()
            }
        }
    }

    private func showButton(_ on: Bool) {
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.18
            hangBackButton.animator().alphaValue = on ? 1 : 0
        }
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override var mouseDownCanMoveWindow: Bool { true }

    override func mouseDown(with event: NSEvent) {
        window?.makeKey()
        window?.makeFirstResponder(self)
        window?.performDrag(with: event)
    }

    override func magnify(with event: NSEvent) {
        guard let window else { return }
        onZoom(1 + event.magnification, NSEvent.mouseLocation.clamped(to: window.frame))
    }

    /// A mouse wheel zooms too: there is nothing to scroll in a photo.
    override func scrollWheel(with event: NSEvent) {
        guard let window, event.scrollingDeltaY != 0 else { return }
        let step = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY * 0.005 : event.scrollingDeltaY * 0.05
        onZoom(1 + step, NSEvent.mouseLocation.clamped(to: window.frame))
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 {
            onHangBack()
        } else if event.modifierFlags.contains(.command), event.charactersIgnoringModifiers == "c" {
            onCopy()
        } else {
            super.keyDown(with: event)
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        let menu = NSMenu()
        menu.addItem(ClosureMenuItem(L("Hang back")) { [weak self] in self?.onHangBack() })
        menu.addItem(.separator())
        menu.addItem(ClosureMenuItem(L("Copy")) { [weak self] in self?.onCopy() })
        menu.addItem(ClosureMenuItem(L("Quick Look")) { [weak self] in self?.onQuickLook() })
        if sheet == nil {
            menu.addItem(ClosureMenuItem(L("Markup")) { [weak self] in self?.onMarkup() })
        }
        menu.addItem(ClosureMenuItem(L("Actual Size")) { [weak self] in self?.onActualSize() })
        NSMenu.popUpContextMenu(menu, with: event, for: self)
    }
}

/// A small glass disc with a symbol, as on the line's cards.
private final class CornerButton: NSVisualEffectView {
    var onPress: () -> Void = {}

    init(symbol: String) {
        super.init(frame: .zero)
        material = .popover
        blendingMode = .withinWindow
        state = .active
        wantsLayer = true
        layer?.cornerRadius = 10
        layer?.masksToBounds = true
        layer?.borderWidth = 0.5
        layer?.borderColor = NSColor.white.withAlphaComponent(0.5).cgColor
        let icon = NSImageView(image: NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            ?? NSImage())
        icon.symbolConfiguration = .init(pointSize: 8, weight: .bold)
        icon.contentTintColor = .labelColor
        icon.frame = NSRect(x: 0, y: 0, width: 20, height: 20)
        icon.imageScaling = .scaleNone
        addSubview(icon)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    /// The whole disc takes the click, symbol included.
    override func hitTest(_ point: NSPoint) -> NSView? {
        frame.contains(point) ? self : nil
    }
    override func mouseDown(with event: NSEvent) {}
    override func mouseUp(with event: NSEvent) {
        if bounds.contains(convert(event.locationInWindow, from: nil)) { onPress() }
    }
}

private extension NSPoint {
    func clamped(to rect: NSRect) -> NSPoint {
        NSPoint(x: min(max(x, rect.minX), rect.maxX), y: min(max(y, rect.minY), rect.maxY))
    }
}

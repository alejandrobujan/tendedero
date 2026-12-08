import AppKit

/// Shows over the menu bar, on every screen, where resting the pointer brings
/// the line down: while an Area is highlighted in the menu, and while one is
/// drawn with Custom…. It never takes a click.
@MainActor
final class RevealPreview {
    static let shared = RevealPreview()

    /// The menu bar of a screen and the parts of it an area covers there,
    /// leaving the notch out or not; nil follows the setting.
    var geometry: (RevealArea, NSScreen, Bool?) -> (bar: NSRect, rects: [NSRect]) = { _, _, _ in (.zero, []) }

    private var windows: [NSWindow] = []

    func show(_ area: RevealArea, leavingOutNotch: Bool? = nil) {
        hide()
        for screen in NSScreen.screens {
            let (bar, rects) = geometry(area, screen, leavingOutNotch)
            guard bar.width > 0 else { continue }
            let window = Self.overlayWindow(frame: bar)
            let view = AreaView(frame: NSRect(origin: .zero, size: bar.size))
            view.zones = rects.map { $0.offsetBy(dx: -bar.minX, dy: -bar.minY) }
            window.contentView = view
            window.orderFrontRegardless()
            windows.append(window)
        }
    }

    func hide() {
        windows.forEach { $0.orderOut(nil) }
        windows = []
    }

    /// Above the menu bar and its icons, under the menu that is open.
    static func overlayWindow(frame: NSRect) -> NSPanel {
        let window = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                             backing: .buffered, defer: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        window.isReleasedWhenClosed = false
        // A panel hides when its app is in the background, which a menu bar
        // app nearly always is.
        window.hidesOnDeactivate = false
        return window
    }
}

/// Lights up each Area on the menu bar as it is highlighted in the menu,
/// and the one in use while the menu is open on something else.
@MainActor
final class AreaMenuPreview: NSObject, NSMenuDelegate {
    static let shared = AreaMenuPreview()

    /// An area, as a menu item's represented object, and for Leave out the
    /// notch, the notch left out whatever the setting says.
    final class Box: NSObject {
        let area: RevealArea
        let leavingOutNotch: Bool?
        init(_ area: RevealArea, leavingOutNotch: Bool? = nil) {
            self.area = area
            self.leavingOutNotch = leavingOutNotch
        }
    }

    /// Nowhere (shortcut only), which lights up nothing.
    static let nowhere = NSObject()

    func menuWillOpen(_ menu: NSMenu) { showCurrent() }

    func menu(_ menu: NSMenu, willHighlight item: NSMenuItem?) {
        if (item?.representedObject as? NSObject) === Self.nowhere { return RevealPreview.shared.hide() }
        guard let box = item?.representedObject as? Box else { return showCurrent() }
        RevealPreview.shared.show(box.area, leavingOutNotch: box.leavingOutNotch)
    }

    /// The area in use, or nothing when the pointer brings nothing down.
    private func showCurrent() {
        if AppDelegate.opensFromMenuBar { RevealPreview.shared.show(RevealArea.current) } else { RevealPreview.shared.hide() }
    }

    func menuDidClose(_ menu: NSMenu) { RevealPreview.shared.hide() }
}

/// The zones, tinted in the accent colour over the menu bar.
private class AreaView: NSView {
    var zones: [NSRect] = [] { didSet { needsDisplay = true } }

    override func draw(_ dirtyRect: NSRect) {
        for zone in zones {
            let path = NSBezierPath(roundedRect: zone.insetBy(dx: 1, dy: 1), xRadius: 5, yRadius: 5)
            NSColor.controlAccentColor.withAlphaComponent(0.32).setFill()
            path.fill()
            NSColor.controlAccentColor.withAlphaComponent(0.9).setStroke()
            path.lineWidth = 1.5
            path.stroke()
        }
    }
}

/// Custom…, drawing an area of your own: like taking a screenshot, every screen is covered and dims, so
/// nothing under it takes a click, not even a menu bar. Each menu bar goes dark
/// except for the area, made of as many stretches as you like, and can be drawn
/// on: what is drawn on one shows on all, since the area is the same
/// proportion of every bar. Dragging across an empty part of a bar adds a
/// stretch; dragging one moves it, dragging its ends resizes it; a click picks
/// one and Delete removes it. Return keeps the area, Escape leaves it as it was.
@MainActor
final class AreaEditor {
    static var isOpen: Bool { current != nil }
    private static var current: AreaEditor?
    /// Whether the stretches are shown cut by the notch, as they will count.
    static var leavesOutNotch = true

    /// One menu bar to draw on: its screen, the bar and the notch, if any.
    struct Bar {
        let screen: NSScreen
        let bar: NSRect
        let notch: NSRect?
    }

    private var panels: [EditorPanel] = []
    private var views: [EditorView] = []
    private var hint: NSPanel?
    private let onSave: ([Span]) -> Void
    /// The app in front before, which gets the keys back afterwards.
    private let previous = NSWorkspace.shared.frontmostApplication

    /// Opens over every screen, starting from `spans`, with the hint on the
    /// screen in use. The notch is only shown, for reference: a drawn area may cover it.
    static func open(bars: [Bar], on screen: NSScreen, spans: [Span], onSave: @escaping ([Span]) -> Void) {
        current?.close()
        current = AreaEditor(bars: bars, on: screen, spans: spans, onSave: onSave)
    }

    private init(bars: [Bar], on screen: NSScreen, spans: [Span], onSave: @escaping ([Span]) -> Void) {
        self.onSave = onSave
        for bar in bars {
            let frame = bar.screen.frame
            let panel = EditorPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                                    backing: .buffered, defer: false)
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = false
            // Where the screenshot tools work: over the menu bar and everything else.
            panel.level = .screenSaver
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
            panel.isReleasedWhenClosed = false
            // Set on purpose: by default clicks fall through the parts of a
            // window that are nearly transparent, which is most of this one,
            // and would reach the menu bar under it.
            panel.ignoresMouseEvents = false
            // And it would hide as soon as another app came forward, leaving
            // the editor open with no way to reach it.
            panel.hidesOnDeactivate = false
            let view = EditorView(frame: NSRect(origin: .zero, size: frame.size))
            view.bar = bar.bar.offsetBy(dx: -frame.minX, dy: -frame.minY)
            view.notch = bar.notch.map { $0.offsetBy(dx: -frame.minX, dy: -frame.minY) }
            view.spans = spans
            view.onChange = { [weak self, weak view] spans in
                // The same area on every bar.
                self?.views.forEach { if $0 !== view { $0.spans = spans } }
            }
            view.onSave = { [weak self] spans in self?.save(spans) }
            view.onCancel = { [weak self] in self?.close() }
            panel.contentView = view
            panels.append(panel)
            views.append(view)
        }
        if let main = bars.first(where: { $0.screen == screen }) ?? bars.first { hint = Self.hint(under: main.bar) }

        // Tendedero comes forward while you draw, as a screenshot tool does:
        // only the app in front gets the keys, Return and Escape included.
        NSApp.activate(ignoringOtherApps: true)
        hint?.orderFrontRegardless()
        panels.forEach { $0.orderFrontRegardless() }
        let home = panels.indices.first { bars[$0].screen == screen } ?? 0
        takeKeys(home)
        // Opened from a menu, the keys go back to another window as the menu
        // closes. Asking again a moment later wins them back.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            guard let self, Self.current === self else { return }
            self.takeKeys(home)
        }
    }

    private func takeKeys(_ index: Int) {
        guard panels.indices.contains(index) else { return }
        panels[index].makeKey()
        panels[index].makeFirstResponder(views[index])
    }

    /// What to do, just under the menu bar.
    private static func hint(under bar: NSRect) -> NSPanel {
        let label = NSTextField(labelWithString: L("Drag across the bar to add a part. Drag a part or its ends to change it, click it and press Delete to remove it. Return to save, Esc to cancel."))
        label.font = .systemFont(ofSize: 12, weight: .medium)
        label.textColor = .labelColor
        label.sizeToFit()
        let size = NSSize(width: label.frame.width + 28, height: label.frame.height + 14)
        let hint = RevealPreview.overlayWindow(frame: NSRect(x: bar.midX - size.width / 2, y: bar.minY - size.height - 10,
                                                             width: size.width, height: size.height))
        let glass = NSVisualEffectView(frame: NSRect(origin: .zero, size: size))
        glass.material = .popover
        glass.state = .active
        glass.wantsLayer = true
        glass.layer?.cornerRadius = size.height / 2
        glass.layer?.masksToBounds = true
        label.frame.origin = NSPoint(x: 14, y: 7)
        glass.addSubview(label)
        hint.contentView = glass
        hint.level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 1)
        return hint
    }

    private func save(_ spans: [Span]) {
        let kept = RevealArea.merged(spans)
        // Nothing drawn keeps the area as it was.
        if !kept.isEmpty { onSave(kept) }
        close()
    }

    private func close() {
        panels.forEach { $0.orderOut(nil) }
        hint?.orderOut(nil)
        if Self.current === self { Self.current = nil }
        if let previous, previous != NSRunningApplication.current { previous.activate() }
    }
}

/// Takes the keys without bringing Tendedero forward. It stays until Return
/// or Escape: it covers the screen, so a click on it takes the keys back.
private final class EditorPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

private final class EditorView: NSView {
    /// The menu bar, inside this view that covers the whole screen.
    var bar: NSRect = .zero
    var spans: [Span] = [] {
        didSet {
            needsDisplay = true
            window?.invalidateCursorRects(for: self)
        }
    }
    var notch: NSRect?
    /// Called with the area after each change made here.
    var onChange: ([Span]) -> Void = { _ in }
    var onSave: ([Span]) -> Void = { _ in }
    var onCancel: () -> Void = {}

    /// Shown cut by the notch when it is left out.
    var leavesOutNotch: Bool { AreaEditor.leavesOutNotch }

    /// The stretch picked by the last click, for Delete.
    private var picked: Int? { didSet { needsDisplay = true } }

    private enum Grip { case start, end, whole, new }
    private var grip: Grip?
    private var gripped: Int?
    private var pressX: CGFloat = 0
    private var pressSpan = Span(from: 0, to: 0)
    private var moved = false

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private func rect(_ span: Span) -> NSRect { RevealArea.span(in: bar, from: span.from, to: span.to) }

    override func draw(_ dirtyRect: NSRect) {
        // The screen dims, as while taking a screenshot, and the menu bar
        // more, all but the area.
        NSColor.black.withAlphaComponent(0.2).setFill()
        bounds.fill()
        NSGraphicsContext.current?.compositingOperation = .copy
        NSColor.black.withAlphaComponent(0.6).setFill()
        bar.fill()
        NSGraphicsContext.current?.compositingOperation = .sourceOver
        // The notch, outlined so it is clear where it is.
        if let notch {
            let path = NSBezierPath(roundedRect: notch.insetBy(dx: 1, dy: 1), xRadius: 5, yRadius: 5)
            path.setLineDash([3, 3], count: 2, phase: 0)
            NSColor.white.withAlphaComponent(0.5).setStroke()
            path.stroke()
        }
        for (i, span) in spans.enumerated() {
            let zone = rect(span)
            for part in RevealArea.cut(leavesOutNotch ? notch : nil, from: zone) {
                let path = NSBezierPath(roundedRect: part.insetBy(dx: 1, dy: 1), xRadius: 5, yRadius: 5)
                NSGraphicsContext.current?.compositingOperation = .copy
                NSColor.controlAccentColor.withAlphaComponent(i == picked ? 0.55 : 0.35).setFill()
                path.fill()
                NSGraphicsContext.current?.compositingOperation = .sourceOver
                NSColor.controlAccentColor.setStroke()
                path.lineWidth = i == picked ? 3 : 2
                path.stroke()
            }
            // The two ends, as grips.
            NSColor.white.setFill()
            for x in [zone.minX + 4, zone.maxX - 4] {
                NSBezierPath(roundedRect: NSRect(x: x - 2, y: bar.midY - 7, width: 4, height: 14),
                             xRadius: 2, yRadius: 2).fill()
            }
        }
    }

    /// A crosshair, as when taking a screenshot, except over a stretch: its
    /// ends resize it and its middle moves it. Only the position along the bar
    /// counts, so these run the full height of the screen.
    override func resetCursorRects() {
        var x: CGFloat = 0
        for span in spans.map(rect).sorted(by: { $0.minX < $1.minX }) {
            if span.minX - 4 > x { addCursorRect(NSRect(x: x, y: 0, width: span.minX - 4 - x, height: bounds.height), cursor: .crosshair) }
            addCursorRect(NSRect(x: span.minX - 4, y: 0, width: 12, height: bounds.height), cursor: .resizeLeftRight)
            addCursorRect(NSRect(x: span.minX + 8, y: 0, width: max(0, span.width - 16), height: bounds.height), cursor: .openHand)
            addCursorRect(NSRect(x: span.maxX - 8, y: 0, width: 12, height: bounds.height), cursor: .resizeLeftRight)
            x = max(x, span.maxX + 4)
        }
        if x < bounds.width { addCursorRect(NSRect(x: x, y: 0, width: bounds.width - x, height: bounds.height), cursor: .crosshair) }
    }

    override func mouseDown(with event: NSEvent) {
        // The bar drawn on takes the keys, so Return and Escape work on any screen.
        window?.makeKey()
        window?.makeFirstResponder(self)
        let x = convert(event.locationInWindow, from: nil).x
        pressX = x
        moved = false
        // The ends first, so a narrow stretch can still be resized.
        if let i = spans.indices.first(where: { abs(x - rect(spans[$0]).minX) <= 8 }) {
            grip = .start; gripped = i
        } else if let i = spans.indices.first(where: { abs(x - rect(spans[$0]).maxX) <= 8 }) {
            grip = .end; gripped = i
        } else if let i = spans.indices.first(where: { rect(spans[$0]).minX <= x && x <= rect(spans[$0]).maxX }) {
            grip = .whole; gripped = i
            NSCursor.closedHand.set()
        } else {
            grip = .new; gripped = nil
        }
        if let gripped { pressSpan = spans[gripped] }
    }

    override func mouseDragged(with event: NSEvent) {
        let x = convert(event.locationInWindow, from: nil).x
        if abs(x - pressX) > 2 { moved = true }
        guard moved else { return }
        // The stretch held may have gone, with Delete pressed mid-drag.
        if let i = gripped, !spans.indices.contains(i) { gripped = nil; grip = nil; return }
        let f = max(0, min(1, (x - bar.minX) / bar.width))
        let minimum = RevealArea.minimumWidth / bar.width
        switch grip {
        case .start: if let i = gripped { spans[i].from = min(f, spans[i].to - minimum) }
        case .end: if let i = gripped { spans[i].to = max(f, spans[i].from + minimum) }
        case .whole:
            if let i = gripped {
                let width = pressSpan.to - pressSpan.from
                let start = max(0, min(1 - width, pressSpan.from + (x - pressX) / bar.width))
                spans[i] = Span(from: start, to: start + width)
            }
        case .new:
            let p = max(0, min(1, (pressX - bar.minX) / bar.width))
            let span = Span(from: min(p, f), to: max(max(p, f), min(p, f) + minimum))
            if let i = gripped { spans[i] = span } else { spans.append(span); gripped = spans.count - 1 }
            picked = gripped
        case nil: break
        }
        onChange(spans)
    }

    override func mouseUp(with event: NSEvent) {
        if moved, let i = gripped, spans.indices.contains(i) {
            // Stretches that now touch or overlap become one, at once. The
            // one just dragged stays picked, inside whatever it joined.
            let dragged = spans[i]
            let joined = RevealArea.merged(spans)
            if joined != spans {
                spans = joined
                onChange(spans)
            }
            picked = spans.firstIndex { $0.from <= dragged.from + 0.0001 && dragged.to <= $0.to + 0.0001 }
        } else if !moved {
            // A click without a drag picks a stretch, or nothing.
            picked = grip == .new ? nil : gripped
        }
        grip = nil
        gripped = nil
        window?.invalidateCursorRects(for: self)
    }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 36, 76: onSave(spans)                         // Return, Enter
        case 53: onCancel()                                // Escape
        case 51, 117:                                      // Delete, Forward Delete
            if grip == nil, let i = picked, spans.indices.contains(i) {
                spans.remove(at: i)
                picked = nil
                onChange(spans)
            } else {
                NSSound.beep()
            }
        default: super.keyDown(with: event)
        }
    }

    override func cancelOperation(_ sender: Any?) { onCancel() }
}

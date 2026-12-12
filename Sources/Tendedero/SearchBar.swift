import AppKit
import SwiftUI

/// Searching the line: a small glass field under it. What does not match
/// leaves the line for as long as the search lasts; nothing is taken down.
@MainActor
final class SearchBar: NSObject, NSWindowDelegate {
    private let panel: SearchPanel
    private let line: Line
    /// Return: the newest match is copied and the search ends.
    var onReturn: () -> Void = {}
    /// Escape with nothing typed, or a click outside the line: the search
    /// ends and the line goes up. Clicking a photo on the line is not
    /// outside: the line never takes the keyboard from the field.
    var onEnd: () -> Void = {}
    /// Left and right arrows move along the matches, Command and a number
    /// copies one of the newest, as on a line brought down with the shortcut.
    var onArrow: (Int) -> Void = { _ in }
    var onNumber: (Int) -> Void = { _ in }

    var isShown: Bool { panel.isVisible }

    init(line: Line) {
        self.line = line
        panel = SearchPanel()
        super.init()
        panel.delegate = self
        panel.contentView = NSHostingView(rootView: SearchField(
            line: line,
            onSubmit: { [weak self] in self?.onReturn() },
            onEscape: { [weak self] in self?.escape() }))
        panel.onEscape = { [weak self] in self?.escape() }
        panel.onArrow = { [weak self] in self?.onArrow($0) }
        panel.onNumber = { [weak self] in self?.onNumber($0) }
        panel.onCommand = { [weak line] held in line?.showsNumbers = held }
    }

    /// Under the line, in the middle of its screen.
    func show(below lineFrame: NSRect) {
        let size = NSSize(width: 340, height: 40)
        panel.setFrame(NSRect(x: lineFrame.midX - size.width / 2, y: lineFrame.minY - size.height - 6,
                              width: size.width, height: size.height), display: true)
        panel.makeKeyAndOrderFront(nil)
    }

    func hide() {
        line.showsNumbers = false
        panel.orderOut(nil)
    }

    /// The first Escape clears what was typed; the next one ends the search.
    private func escape() {
        if line.query.isEmpty { onEnd() } else { line.query = "" }
    }

    func windowDidResignKey(_ notification: Notification) {
        guard panel.isVisible else { return }
        onEnd()
    }
}

/// Takes the keyboard without bringing Tendedero to the front, the way
/// Spotlight does, and floats over every app and Space.
private final class SearchPanel: NSPanel {
    var onEscape: () -> Void = {}
    var onArrow: (Int) -> Void = { _ in }
    var onNumber: (Int) -> Void = { _ in }
    var onCommand: (Bool) -> Void = { _ in }

    /// The number row from 1 to 9, as kVK_ANSI_1 to kVK_ANSI_9.
    static let digitKeys: [UInt16] = [18, 19, 20, 21, 23, 22, 26, 28, 25]

    /// Taken before the field sees them: what is typed is short, and moving
    /// the caret in it matters less than moving along the line.
    override func sendEvent(_ event: NSEvent) {
        let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting([.numericPad, .function, .capsLock])
        switch event.type {
        case .keyDown where mods.isEmpty && (event.keyCode == 123 || event.keyCode == 124):
            onArrow(event.keyCode == 123 ? -1 : 1)
            return
        case .keyDown where mods == .command:
            // By key, not character: on AZERTY the same keys type & é " …
            if let i = Self.digitKeys.firstIndex(of: event.keyCode) {
                onNumber(i + 1)
                return
            }
        case .flagsChanged:
            onCommand(mods == .command)
        default: break
        }
        super.sendEvent(event)
    }

    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func cancelOperation(_ sender: Any?) { onEscape() }
}

private struct SearchField: View {
    @ObservedObject var line: Line
    let onSubmit: () -> Void
    let onEscape: () -> Void
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.secondary)
            TextField(L("Search the line"), text: $line.query)
                .textFieldStyle(.plain)
                .font(.system(size: 14))
                .focused($focused)
                .onSubmit(onSubmit)
                .onExitCommand(perform: onEscape)
            if line.isSearching {
                Text(String(format: L("%d of %d"), line.shownCount, line.liveCount))
                    .font(.system(size: 11, weight: .medium).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .fixedSize()
            }
        }
        .padding(.horizontal, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .glassFrame(capsule: true)
        .padding(2)
        .onAppear { focused = true }
    }
}

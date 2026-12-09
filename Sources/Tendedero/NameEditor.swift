import AppKit

/// Edits a name beside its card while the line stays visible and the app in
/// front keeps its place.
@MainActor
final class NameEditor: NSObject, NSWindowDelegate, NSTextFieldDelegate {
    private let panel = NamePanel()
    private let field = NameField()
    private let save = NSButton(title: L("Save"), target: nil, action: nil)
    private let cancel = NSButton(title: L("Cancel"), target: nil, action: nil)
    private var editing = false

    var onSave: (String) -> Void = { _ in }
    /// Only an explicit cancel should return keyboard focus to an open search.
    var onCancel: (Bool) -> Void = { _ in }

    override init() {
        super.init()
        panel.delegate = self
        panel.setAccessibilityLabel(L("Annotation"))

        field.placeholderString = L("Annotation")
        field.setAccessibilityLabel(L("Annotation"))
        field.usesSingleLineMode = true
        field.delegate = self
        field.target = self
        field.action = #selector(saveName)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        save.target = self
        save.action = #selector(saveName)
        save.keyEquivalent = "\r"
        cancel.target = self
        cancel.action = #selector(cancelName)
        cancel.keyEquivalent = "\u{1b}"
        panel.onEscape = { [weak self] in self?.cancelName() }

        let material = NSVisualEffectView()
        material.material = .popover
        material.blendingMode = .behindWindow
        material.state = .active
        material.wantsLayer = true
        material.layer?.cornerRadius = 14
        material.layer?.masksToBounds = true

        let controls = NSStackView(views: [field, cancel, save])
        controls.alignment = .centerY
        controls.spacing = 8
        controls.translatesAutoresizingMaskIntoConstraints = false
        material.addSubview(controls)
        NSLayoutConstraint.activate([
            controls.leadingAnchor.constraint(equalTo: material.leadingAnchor, constant: 12),
            controls.trailingAnchor.constraint(equalTo: material.trailingAnchor, constant: -12),
            controls.centerYAnchor.constraint(equalTo: material.centerYAnchor),
        ])
        panel.contentView = material
        panel.initialFirstResponder = field
    }

    func show(name: String?, anchoredTo anchor: CGRect, in visible: CGRect) {
        field.stringValue = name ?? ""
        save.isEnabled = !trimmedName.isEmpty
        place(anchoredTo: anchor, in: visible)
        editing = true
        panel.makeKeyAndOrderFront(nil)
        field.selectText(nil)
        (field.currentEditor() as? NSTextView)?.allowsUndo = true
    }

    func place(anchoredTo anchor: CGRect, in visible: CGRect) {
        let width = min(max(320, save.intrinsicContentSize.width + cancel.intrinsicContentSize.width + 176),
                        visible.width - 20)
        let height: CGFloat = 46
        let x = min(max(anchor.midX - width / 2, visible.minX + 10), visible.maxX - width - 10)
        let y = max(visible.minY + 10, anchor.minY - height - 12)
        let frame = CGRect(x: x, y: y, width: width, height: height).integral
        if panel.frame != frame { panel.setFrame(frame, display: true) }
    }

    func hide() {
        editing = false
        panel.orderOut(nil)
    }

    private var trimmedName: String { field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines) }

    func controlTextDidChange(_ notification: Notification) {
        save.isEnabled = !trimmedName.isEmpty
    }

    func windowDidResignKey(_ notification: Notification) {
        if editing { onCancel(false) }
    }

    @objc private func saveName() {
        let name = trimmedName
        if editing && !name.isEmpty { onSave(name) }
    }

    @objc private func cancelName() {
        if editing { onCancel(true) }
    }
}

private final class NamePanel: NSPanel {
    var onEscape: () -> Void = {}

    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func cancelOperation(_ sender: Any?) { onEscape() }
}

/// A menu bar app has no Edit menu to route shortcuts to the field editor.
private final class NameField: NSTextField {
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection([.command, .control, .option, .shift])
        guard let editor = currentEditor() else { return super.performKeyEquivalent(with: event) }
        let key = event.charactersIgnoringModifiers?.lowercased()
        if modifiers == [.command, .shift], key == "z" {
            editor.undoManager?.redo()
            return true
        }
        guard modifiers == .command else { return super.performKeyEquivalent(with: event) }
        switch key {
        case "a": editor.selectAll(nil)
        case "c": editor.copy(nil)
        case "v": editor.paste(nil)
        case "x": editor.cut(nil)
        case "z": editor.undoManager?.undo()
        default: return super.performKeyEquivalent(with: event)
        }
        return true
    }
}

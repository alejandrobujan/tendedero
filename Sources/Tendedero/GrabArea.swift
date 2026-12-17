import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Bridges each photo to AppKit's drag and drop, so it can be dragged into
/// any app as a real file. Each destination means one thing:
///
/// - An app gets a copy, and the photo stays on the line.
/// - A folder or the Desktop keeps the file, and the photo leaves the line.
/// - The Trash discards it.
/// - Nowhere that accepts it: the photo flies back to the line.
///
/// Click copies, double click opens, press and hold opens Markup, the corner
/// cross discards.
struct GrabArea: NSViewRepresentable {
    let item: Pegged
    let line: Line

    func makeNSView(context: Context) -> GrabView {
        let view = GrabView()
        configure(view)
        return view
    }

    func updateNSView(_ view: GrabView, context: Context) {
        configure(view)
    }

    private func configure(_ view: GrabView) {
        let id = item.id
        let line = line
        let isRecording = item.isRecording
        view.url = item.url
        view.dragImage = item.thumb
        view.isHeld = item.held
        view.toolTip = L("Shift-click to select photos")
        view.onSelect = { line.toggleSelection(id) }
        // Pressing a selected photo keeps the selection, so it can be
        // dragged as a group; a plain click on it clears it when released.
        view.onPlainPress = { if !line.selectedIDs.contains(id) { line.clearSelection() } }
        view.onPlainClick = { line.clearSelection() }
        view.onHangBack = { line.onHangBack?(id) }
        view.onClick = { line.copy(id) }
        view.onDoubleClick = { line.open(id) }
        view.onDragStart = { line.draggingID = id }
        view.onDragEnd = {
            line.draggingID = nil
            // Moved into a folder: it is saved where you wanted it.
            line.prune()
        }
        // A photo selected with others drags them all, and they go to the
        // Trash together.
        let inGroup = { line.selectedIDs.contains(id) && line.selectedIDs.count > 1 }
        view.dragGroup = { inGroup() ? line.selectedItems.map { ($0.url, $0.thumb) } : [] }
        view.onTrash = {
            if inGroup() { line.trash(line.selectedItems.map(\.id)) } else { line.trash(id) }
        }
        view.onDiscard = { line.pressCorner(id) }
        view.onLongPress = { line.markup(id) }
        view.onForceClick = { line.quickLook(id) }
        view.onPressChange = { pressed in line.pressedID = pressed ? id : nil }
        // A hidden password only copies or leaves: no file to drag, open,
        // look at or keep.
        if item.isSecret {
            view.url = nil
            view.secret = { line.items.first { $0.id == id }?.secret }
            view.toolTip = nil
            view.onSelect = {}
            view.onDoubleClick = { line.copy(id) }
            view.onLongPress = {}
            view.onForceClick = {}
            view.dragGroup = { [] }
            view.onTrash = { line.discard(id) }
            view.menuProvider = {
                line.clearSelection()
                let menu = NSMenu()
                menu.autoenablesItems = false
                menu.addItem(ClosureMenuItem(L("Copy")) { line.copy(id) })
                menu.addItem(.separator())
                menu.addItem(ClosureMenuItem(L("Take down")) { line.discard(id) })
                let all = ClosureMenuItem(L("Take everything down")) { line.clear() }
                all.isEnabled = line.liveCount > 0
                menu.addItem(all)
                return menu
            }
            return
        }
        view.menuProvider = { [weak view] in
            if line.selectedIDs.contains(id) {
                return selectionMenu(line.selectedItems, from: view)
            }
            line.clearSelection()
            let menu = NSMenu()
            // Items say themselves whether they can be used.
            menu.autoenablesItems = false
            menu.addItem(ClosureMenuItem(L("Copy")) { line.copy(id) })
            menu.addItem(ClosureMenuItem(L("Copy Path")) { line.copyPath([id]) })
            menu.addItem(ClosureMenuItem(L("Open")) { line.openFile(id) })
            if let url = view?.url { menu.addItem(openWithItem(url, id: id)) }
            if isText(item.url), Note.cached(item.url)?.link != nil {
                menu.addItem(ClosureMenuItem(L("Open Link")) { line.openLink(id) })
            }
            menu.addItem(ClosureMenuItem(L("Quick Look")) { line.quickLook(id) })
            if !isRecording {
                menu.addItem(ClosureMenuItem(L("Hold")) { line.onHold?(id) })
            }
            if !isRecording && !isText(item.url) {
                menu.addItem(ClosureMenuItem(L("Markup")) { line.markup(id) })
            }
            menu.addItem(ClosureMenuItem(L("Show in Finder")) { line.reveal(id) })
            if let view, let url = view.url, let window = view.window {
                // Sending it away is a section of its own.
                menu.addItem(.separator())
                let card = window.convertToScreen(view.convert(view.bounds, to: nil))
                // Once the menu has closed, so the panel opens on its own.
                let share = ClosureMenuItem(L("Share…")) {
                    DispatchQueue.main.async { Share.shared.show(url, from: card) }
                }
                // The icon macOS uses for Share everywhere.
                share.image = NSImage(systemSymbolName: "square.and.arrow.up", accessibilityDescription: nil)
                menu.addItem(share)
                menu.addItem(.separator())
            }
            let item = line.items.first(where: { $0.id == id })
            let kept = item?.kept == true
            if !kept {
                menu.addItem(ClosureMenuItem(L("Pin")) { line.pin(id) })
            } else if item?.byHand == false {
                menu.addItem(ClosureMenuItem(L("Unpin")) { line.unpin(id) })
            }
            let inInbox = line.trashesWhenTakenDown(id)
            menu.addItem(saveToDesktopItem([id]))
            menu.addItem(.separator())
            if kept {
                // A pinned photo never goes to the Trash from here. One hung
                // by hand comes down; one pinned from the line is unpinned above.
                if item?.byHand == true {
                    menu.addItem(ClosureMenuItem(L("Take down")) { line.discard(id) })
                }
            } else if inInbox {
                menu.addItem(ClosureMenuItem(L("Discard")) { line.discard(id) })
            } else {
                menu.addItem(ClosureMenuItem(L("Take down")) { line.discard(id) })
                menu.addItem(ClosureMenuItem(L("Move to Trash")) { line.trash(id) })
            }
            let left = ClosureMenuItem(L("Take down everything to the left")) { line.takeDown(id, toTheLeft: true) }
            left.isEnabled = !line.neighbours(of: id, toTheLeft: true).isEmpty
            menu.addItem(left)
            let right = ClosureMenuItem(L("Take down everything to the right")) { line.takeDown(id, toTheLeft: false) }
            right.isEnabled = !line.neighbours(of: id, toTheLeft: false).isEmpty
            menu.addItem(right)
            // As in the menu bar, without going up there. Only here, for one
            // photo: a selection's menu acts on the selection alone.
            let all = ClosureMenuItem(L("Take everything down")) { line.clear() }
            all.isEnabled = line.liveCount > 0
            menu.addItem(all)
            return menu
        }
    }

    /// A menu captures the selection when it opens. New photos arriving
    /// while it is open cannot become part of an action by accident.
    private func selectionMenu(_ photos: [Pegged], from view: GrabView?) -> NSMenu {
        let ids = photos.map(\.id)
        let menu = NSMenu()
        menu.autoenablesItems = false
        let count = NSMenuItem(title: String(format: L("%d selected"), photos.count), action: nil, keyEquivalent: "")
        count.isEnabled = false
        menu.addItem(count)
        menu.addItem(.separator())
        menu.addItem(ClosureMenuItem(L("Copy")) { line.copy(ids) })
        menu.addItem(ClosureMenuItem(L("Copy Paths")) { line.copyPath(ids) })
        menu.addItem(ClosureMenuItem(L("Open")) { line.open(ids) })
        menu.addItem(ClosureMenuItem(L("Show in Finder")) { line.reveal(ids) })
        if let view, let window = view.window {
            let card = window.convertToScreen(view.convert(view.bounds, to: nil))
            menu.addItem(.separator())
            let share = ClosureMenuItem(L("Share…")) {
                DispatchQueue.main.async { Share.shared.show(photos.map(\.url), from: card) }
            }
            share.image = NSImage(systemSymbolName: "square.and.arrow.up", accessibilityDescription: nil)
            menu.addItem(share)
        }
        menu.addItem(.separator())
        if photos.contains(where: { !$0.kept }) {
            menu.addItem(ClosureMenuItem(L("Pin")) { line.pin(ids) })
        }
        if photos.contains(where: { $0.kept && !$0.byHand }) {
            menu.addItem(ClosureMenuItem(L("Unpin")) { line.unpin(ids) })
        }
        menu.addItem(saveToDesktopItem(ids))
        menu.addItem(.separator())
        let inInbox = photos.allSatisfy { !$0.kept && line.trashesWhenTakenDown($0.id) }
        let discard = ClosureMenuItem(inInbox ? L("Discard") : L("Take down")) { line.discard(ids) }
        discard.isEnabled = line.canDiscard(ids)
        menu.addItem(discard)
        return menu
    }

    /// Open With, as Finder has it: the default app first, then every other
    /// app that opens the file, by name, and Other… for any app at all.
    /// Double click keeps opening in the default one.
    private func openWithItem(_ url: URL, id: UUID) -> NSMenuItem {
        let item = NSMenuItem(title: L("Open With"), action: nil, keyEquivalent: "")
        let menu = NSMenu()
        let workspace = NSWorkspace.shared
        let standard = workspace.urlForApplication(toOpen: url)
        func entry(_ app: URL, isDefault: Bool) -> NSMenuItem {
            let name = FileManager.default.displayName(atPath: app.path).replacingOccurrences(of: ".app", with: "")
            let entry = ClosureMenuItem(isDefault ? String(format: L("%@ (default)"), name) : name) {
                line.open(id, with: app)
            }
            let icon = workspace.icon(forFile: app.path)
            icon.size = NSSize(width: 16, height: 16)
            entry.image = icon
            return entry
        }
        if let standard { menu.addItem(entry(standard, isDefault: true)) }
        let others = workspace.urlsForApplications(toOpen: url)
            .filter { $0.standardizedFileURL != standard?.standardizedFileURL }
            .reduce(into: [URL]()) { list, app in
                // The same app installed twice shows once.
                let id = Bundle(url: app)?.bundleIdentifier
                if !list.contains(where: { Bundle(url: $0)?.bundleIdentifier == id }) { list.append(app) }
            }
            .sorted { FileManager.default.displayName(atPath: $0.path).localizedStandardCompare(FileManager.default.displayName(atPath: $1.path)) == .orderedAscending }
        if !others.isEmpty {
            menu.addItem(.separator())
            others.forEach { menu.addItem(entry($0, isDefault: false)) }
        }
        menu.addItem(.separator())
        // Once the menu has closed, so the panel opens on its own.
        menu.addItem(ClosureMenuItem(L("Other…")) {
            DispatchQueue.main.async {
                let panel = NSOpenPanel()
                panel.allowedContentTypes = [.application]
                panel.directoryURL = URL(fileURLWithPath: "/Applications")
                panel.prompt = L("Open")
                NSApp.activate(ignoringOtherApps: true)
                if panel.runModal() == .OK, let app = panel.url { line.open(id, with: app) }
            }
        })
        item.submenu = menu
        return item
    }

    /// Keep the action discoverable for a single photo too, and explain
    /// why other source folders are not handled by this action.
    private func saveToDesktopItem(_ ids: [UUID]) -> NSMenuItem {
        // Preserve the single-photo action, including a photo held in hand.
        let single = ids.count == 1 ? ids.first : nil
        let enabled = single.map { line.canSaveToDesktop($0) } ?? line.canSaveToDesktop(ids)
        let title = enabled ? L("Save to Desktop") : L("Save to Desktop (inbox or Desktop only)")
        let item = ClosureMenuItem(title) {
            if let single { line.saveToDesktop(single) } else { line.saveToDesktop(ids) }
        }
        item.isEnabled = enabled
        return item
    }
}

final class GrabView: NSView, NSDraggingSource {
    static var isDragging = false
    /// A photo's menu is open. It reaches past the line, so the line waits.
    static var isShowingMenu = false

    var url: URL?
    /// A hidden password, which drags as its text into a field.
    var secret: (() -> String?)?
    private var draggingSecret = false
    var dragImage: NSImage?
    /// Every photo that drags along with this one, when it is selected with
    /// others. Empty for a drag of its own.
    var dragGroup: () -> [(URL, NSImage)] = { [] }
    /// Held in your hand: only its faded trace is on the line, and a click
    /// on it is all it answers, to bring the photo back.
    var isHeld = false
    var onHangBack: () -> Void = {}
    var onSelect: () -> Void = {}
    var onPlainPress: () -> Void = {}
    var onPlainClick: () -> Void = {}
    var onClick: () -> Void = {}
    var onDoubleClick: () -> Void = {}
    var onDragStart: () -> Void = {}
    var onDragEnd: () -> Void = {}
    var onTrash: () -> Void = {}
    var onDiscard: () -> Void = {}
    var onLongPress: () -> Void = {}
    var onForceClick: () -> Void = {}
    var onPressChange: (Bool) -> Void = { _ in }
    var menuProvider: () -> NSMenu = { NSMenu() }

    private var downPoint: NSPoint?
    private var startedDrag = false
    private var holdTimer: Timer?
    private var didLongPress = false
    private var pressedCross = false
    /// A click copies only once it is clear it is not the first half of a
    /// double click, which opens the photo and must leave the clipboard alone.
    private static var clickTimer: Timer?

    /// How long you hold before Markup opens. Long enough not to fire on a
    /// slow click, short enough to feel deliberate.
    private static let holdDuration: TimeInterval = 0.45

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// The discard cross drawn in the top left corner of the card. It is
    /// handled here because this view sits on top of the SwiftUI card.
    static let crossHitSize: CGFloat = 26

    private func isInCross(_ event: NSEvent) -> Bool {
        let p = convert(event.locationInWindow, from: nil)
        let corner = NSRect(x: 0, y: isFlipped ? 0 : bounds.height - Self.crossHitSize,
                            width: Self.crossHitSize, height: Self.crossHitSize)
        return corner.contains(p)
    }

    override func mouseDown(with event: NSEvent) {
        Self.clickTimer?.invalidate()
        Self.clickTimer = nil
        pressedCross = false
        if event.modifierFlags.contains(.shift) {
            downPoint = nil
            endPress()
            if !isHeld { onSelect() }
            return
        }
        onPlainPress()
        if isHeld {
            downPoint = nil
            onHangBack()
            return
        }
        if isInCross(event) {
            downPoint = nil
            pressedCross = true
            return
        }
        if event.clickCount == 2 {
            downPoint = nil
            onDoubleClick()
            return
        }
        downPoint = event.locationInWindow
        startedDrag = false
        didLongPress = false
        onPressChange(true)
        holdTimer?.invalidate()
        holdTimer = Timer.scheduledTimer(withTimeInterval: Self.holdDuration, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.downPoint != nil, !self.startedDrag else { return }
                self.didLongPress = true
                self.onPressChange(false)
                self.onLongPress()
            }
        }
    }

    /// A force click on a trackpad opens Quick Look, as it does in Finder.
    /// It counts instead of the click and of a long press.
    override func pressureChange(with event: NSEvent) {
        guard event.stage == 2, downPoint != nil, !startedDrag, !didLongPress else { return }
        didLongPress = true
        endPress()
        onForceClick()
    }

    private func endPress() {
        holdTimer?.invalidate()
        holdTimer = nil
        onPressChange(false)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start = downPoint, !startedDrag, url != nil || secret != nil else { return }
        let p = event.locationInWindow
        guard hypot(p.x - start.x, p.y - start.y) > 4, !didLongPress else { return }
        startedDrag = true
        endPress()
        if let secret, let text = secret() {
            dragSecret(text, event: event)
            return
        }
        guard let url else { return }

        let group = dragGroup()
        ShareableDragProvider.begin()
        let items: [NSDraggingItem]
        if group.count > 1 {
            // A small pile, each with its own picture, set off a little.
            let base = imageFrame()
            items = group.enumerated().map { n, member in
                let item = NSDraggingItem(pasteboardWriter: Self.dragWriter(for: member.0))
                item.setDraggingFrame(base.offsetBy(dx: CGFloat(n) * 6, dy: CGFloat(-n) * 6), contents: member.1)
                return item
            }
        } else {
            let item = NSDraggingItem(pasteboardWriter: Self.dragWriter(for: url))
            item.setDraggingFrame(imageFrame(), contents: dragImage)
            items = [item]
        }
        let session = beginDraggingSession(with: items, event: event, source: self)
        if items.count > 1 { session.draggingFormation = .pile }
        // Released where nothing accepts it: it flies back to the line.
        session.animatesToStartingPositionsOnCancelOrFail = true
        GrabView.isDragging = true
        onDragStart()
    }

    /// A password drags as its text, to drop straight into a password field.
    /// The text is handed over only when dropped, and never to Finder or the
    /// Desktop, which would keep it in a file. It stays on the line after.
    private func dragSecret(_ text: String, event: NSEvent) {
        let entry = NSPasteboardItem()
        let provider = SecretDragProvider(text)
        entry.setDataProvider(provider, forTypes: [.string])
        entry.setData(Data(), forType: .init("org.nspasteboard.ConcealedType"))
        entry.setData(Data(), forType: selfCopyType)
        let item = NSDraggingItem(pasteboardWriter: entry)
        item.setDraggingFrame(imageFrame(), contents: dragImage)
        draggingSecret = true
        let session = beginDraggingSession(with: [item], event: event, source: self)
        session.animatesToStartingPositionsOnCancelOrFail = true
        objc_setAssociatedObject(session, &SecretDragProvider.key, provider, .OBJC_ASSOCIATION_RETAIN)
        GrabView.isDragging = true
        onDragStart()
    }

    /// A photo drags as its file. A note drags as its words for apps, styled
    /// when it has a style, and as its file for Finder.
    private static func dragWriter(for url: URL) -> NSPasteboardWriting {
        guard isText(url) else { return ShareableDragProvider.writer(for: url) }
        let item = NSPasteboardItem()
        if url.pathExtension.lowercased() == "rtf", let data = try? Data(contentsOf: url),
           let rich = NSAttributedString(rtf: data, documentAttributes: nil) {
            item.setString(rich.string, forType: .string)
            item.setData(data, forType: .rtf)
        } else if let data = try? Data(contentsOf: url) {
            item.setString(String(decoding: data, as: UTF8.self), forType: .string)
        }
        item.setString(url.absoluteString, forType: .fileURL)
        return item
    }

    override func mouseUp(with event: NSEvent) {
        endPress()
        if pressedCross {
            pressedCross = false
            downPoint = nil
            if isInCross(event) { onDiscard() }
            return
        }
        if downPoint != nil && !startedDrag && !didLongPress && event.clickCount == 1 {
            onPlainClick()
            // Waits as long as the system lets a second click count as a double click.
            Self.clickTimer?.invalidate()
            // The copy goes ahead even if the line redraws this view meanwhile.
            let copy = onClick
            let timer = Timer(timeInterval: NSEvent.doubleClickInterval, repeats: false) { _ in
                MainActor.assumeIsolated {
                    Self.clickTimer = nil
                    copy()
                }
            }
            // Keeps time while a menu or a drag runs the loop in another mode.
            RunLoop.main.add(timer, forMode: .common)
            Self.clickTimer = timer
        }
        downPoint = nil
        didLongPress = false
    }

    override func rightMouseDown(with event: NSEvent) {
        guard !isHeld else { return }
        Self.clickTimer?.invalidate()
        Self.clickTimer = nil
        endPress()
        // The menu runs until it closes, and the line stays down meanwhile.
        GrabView.isShowingMenu = true
        NSMenu.popUpContextMenu(menuProvider(), with: event, for: self)
        GrabView.isShowingMenu = false
    }

    // MARK: NSDraggingSource

    func draggingSession(_ session: NSDraggingSession,
                         sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        // Apps pick copy. Finder picks move, so a folder or the Desktop keeps
        // the file. Delete is what lets the Dock's Trash accept it.
        // A password only ever copies: nothing to move, nothing to trash.
        if draggingSecret { return context == .outsideApplication ? .copy : [] }
        return context == .outsideApplication ? [.copy, .move, .delete] : []
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        GrabView.isDragging = false
        startedDrag = false
        downPoint = nil
        log.notice("Drag ended with operation \(operation.rawValue, privacy: .public)")
        if draggingSecret {
            draggingSecret = false
            onDragEnd()
            return
        }
        // Dropped on the Trash: macOS only tells us, we move the file.
        if operation.contains(.delete) {
            onDragEnd()
            onTrash()
            return
        }
        onDragEnd()
        // Finder finishes a move a moment later. Check again then, so a photo
        // saved into a folder leaves the line.
        if operation.contains(.move) {
            let done = onDragEnd
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { done() }
        }
    }

    /// The drag preview keeps the photo's aspect ratio inside the card.
    private func imageFrame() -> NSRect {
        guard let size = dragImage?.size, size.width > 0, size.height > 0 else { return bounds }
        let scale = min(bounds.width / size.width, bounds.height / size.height)
        let w = size.width * scale, h = size.height * scale
        return NSRect(x: (bounds.width - w) / 2, y: (bounds.height - h) / 2, width: w, height: h)
    }
}

/// A HEIC photo drags as the copy any app can open, as it copies, decided
/// only when it is dropped. Dropped on Finder or the Desktop it is the photo
/// itself, which moves there to be kept, as any other; on the Trash it is
/// Tendedero that trashes the photo.
final class ShareableDragProvider: NSObject, NSPasteboardItemDataProvider {
    private static var live: [ShareableDragProvider] = []
    private let url: URL
    private let place: URL

    private init(_ url: URL, place: URL) {
        self.url = url
        self.place = place
    }

    /// A new drag: the last one's copies go.
    @MainActor static func begin() {
        live = []
        try? FileManager.default.removeItem(at: Line.shareableCopies("Dragged"))
    }

    @MainActor static func writer(for url: URL) -> NSPasteboardWriting {
        guard ["heic", "heif"].contains(url.pathExtension.lowercased()) else { return url as NSURL }
        let place = Line.shareableCopies("Dragged").appendingPathComponent("\(live.count)", isDirectory: true)
        let provider = ShareableDragProvider(url, place: place)
        live.append(provider)
        let item = NSPasteboardItem()
        item.setDataProvider(provider, forTypes: [.fileURL])
        return item
    }

    func pasteboard(_ pasteboard: NSPasteboard?, item: NSPasteboardItem, provideDataForType type: NSPasteboard.PasteboardType) {
        guard type == .fileURL else { return }
        let file = SecretDragProvider.overFinder() ? url : Line.shareable(url, in: place)
        item.setString(file.absoluteString, forType: .fileURL)
    }
}

/// Hands a dragged password over when it is dropped, unless it is dropped
/// on Finder or the Desktop, where it would end up in a text clipping file.
final class SecretDragProvider: NSObject, NSPasteboardItemDataProvider {
    nonisolated(unsafe) static var key = 0
    private let text: String
    init(_ text: String) { self.text = text }

    func pasteboard(_ pasteboard: NSPasteboard?, item: NSPasteboardItem, provideDataForType type: NSPasteboard.PasteboardType) {
        guard type == .string, !Self.overFinder() else { return }
        item.setString(text, forType: .string)
    }

    /// Whether the topmost window under the pointer is Finder's: a folder's
    /// window or the Desktop. Owner names need no permission to read.
    static func overFinder() -> Bool {
        let mouse = NSEvent.mouseLocation
        let top = NSScreen.screens.map(\.frame.maxY).max() ?? 0
        let point = CGPoint(x: mouse.x, y: top - mouse.y)
        guard let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] else { return false }
        for window in windows {
            guard let bounds = window[kCGWindowBounds as String] as? [String: CGFloat],
                  CGRect(x: bounds["X"] ?? 0, y: bounds["Y"] ?? 0, width: bounds["Width"] ?? 0, height: bounds["Height"] ?? 0).contains(point),
                  (window[kCGWindowAlpha as String] as? CGFloat ?? 1) > 0,
                  let owner = window[kCGWindowOwnerName as String] as? String,
                  owner != "Tendedero" else { continue }
            // The drag image and the menu bar sit above everything; skip them.
            if owner == "Window Server" || owner == "Dock" && (window[kCGWindowLayer as String] as? Int ?? 0) > 0 { continue }
            return owner == "Finder"
        }
        return false
    }
}

final class ClosureMenuItem: NSMenuItem {
    private let handler: () -> Void

    init(_ title: String, key: String = "", handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(fire), keyEquivalent: key)
        target = self
    }

    required init(coder: NSCoder) { fatalError() }

    @objc private func fire() { handler() }
}

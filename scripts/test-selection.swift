import AppKit
import Quartz
import SwiftUI
import UniformTypeIdentifiers

// Compiled with the production views and model, without AppDelegate or
// Inbox's screenshot-settings code. All files and preferences are isolated;
// copying uses a private pasteboard. Nothing watches the user's screenshots.
enum Inbox {
    static var folder: URL!
    static func isTemporaryFile(_ url: URL) -> Bool {
        url.standardizedFileURL.path.hasPrefix(folder.standardizedFileURL.path + "/")
    }
}

struct CheckFailed: Error { let message: String }

@MainActor final class SelectionChecks {
    let root: URL
    let pasteboard = NSPasteboard.withUniqueName()
    var passed = 0
    var window: NSWindow!

    init(root: URL) { self.root = root }

    func check(_ condition: @autoclosure () throws -> Bool, _ message: String) throws {
        guard try condition() else { throw CheckFailed(message: message) }
        passed += 1
        print("PASS \(passed): \(message)")
    }

    func pump(_ seconds: TimeInterval = 0.1) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    }

    func png(_ name: String, in folder: URL? = nil, red: CGFloat = 0.3,
             width: Int = 240, height: Int = 140) throws -> URL {
        let url = (folder ?? root).appendingPathComponent(name)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(CGColor(red: red, green: 0.5, blue: 0.8, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let output = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(output, context.makeImage()!, nil)
        guard CGImageDestinationFinalize(output) else { throw CheckFailed(message: "Could not write fixture") }
        return url
    }

    func line() -> Line {
        UserDefaults.standard.removePersistentDomain(forName: Bundle.main.bundleIdentifier!)
        UserDefaults.standard.set(true, forKey: "soundOff")
        let desktop = root.appendingPathComponent("desktop", isDirectory: true)
        try! FileManager.default.createDirectory(at: desktop, withIntermediateDirectories: true)
        let line = Line(pasteboard: pasteboard, desktop: desktop)
        line.maxItems = 100
        line.visibleCount = 8
        line.revealed = true
        return line
    }

    func show(_ line: Line) {
        window?.orderOut(nil)
        window = NSWindow(contentRect: NSRect(x: 80, y: 200, width: 1100, height: 250),
                          styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.title = "Tendedero selection checks — synthetic images"
        window.contentView = NSHostingView(rootView: LineView(line: line))
        window.orderFront(nil)
        pump(0.7)
    }

    func grab(_ url: URL) throws -> GrabView {
        func all(_ view: NSView) -> [GrabView] {
            (view as? GrabView).map { [$0] } ?? view.subviews.flatMap(all)
        }
        guard let view = all(window.contentView!).first(where: { $0.url == url }) else {
            throw CheckFailed(message: "No native card for \(url.lastPathComponent)")
        }
        return view
    }

    func click(_ view: GrabView, at local: NSPoint? = nil, shift: Bool = false, count: Int = 1) {
        let point = view.convert(local ?? NSPoint(x: view.bounds.midX, y: view.bounds.midY), to: nil)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: shift ? [.shift] : [],
                                          timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: view.window?.windowNumber ?? 0,
                                          context: nil, eventNumber: 1, clickCount: count, pressure: 1)!
            if type == .leftMouseDown { view.mouseDown(with: event) } else { view.mouseUp(with: event) }
        }
    }

    func fire(_ title: String, in menu: NSMenu) throws {
        guard let item = menu.items.first(where: { $0.title == title }), item.isEnabled, let action = item.action else {
            throw CheckFailed(message: "Missing enabled menu action: \(title)")
        }
        NSApp.sendAction(action, to: item.target, from: item)
        pump()
    }

    var copiedURLs: [URL] {
        (pasteboard.pasteboardItems ?? []).compactMap { $0.string(forType: .fileURL).flatMap(URL.init(string:)) }
    }

    func run() throws {
        Inbox.folder = root.appendingPathComponent("inbox", isDirectory: true)
        try checkWindowReattachment()
        try checkNames()
        try checkPaperLayouts()
        try checkNameUndo()
        try checkCommandTap()
        let a = try png("A.png"), b = try png("B.png", red: 0.7), c = try png("C.png", red: 0.9)
        let line = line()
        let aID = line.hang(a, quietly: true)!, bID = line.hang(b, quietly: true)!, cID = line.hang(c, quietly: true)!
        show(line)
        pasteboard.clearContents()
        pasteboard.setString("untouched", forType: .string)
        let before = pasteboard.changeCount
        click(try grab(c), shift: true)
        click(try grab(a), shift: true)
        pump(0.65)
        try check(line.selectedItems.map(\.id) == [aID, cID], "Shift toggles individual photos in line order and survives release")
        try check(pasteboard.changeCount == before, "Shift selection does not copy or open a long-press editor")
        click(try grab(c), shift: true)
        try check(line.selectedIDs == [aID], "Shift-clicking a selected photo removes it")
        click(try grab(c), shift: true)

        let menu = try grab(a).menuProvider()
        let titles = menu.items.map(\.title)
        // b is not selected: its own menu, which takes everything down too.
        let single = try grab(b).menuProvider().items.map(\.title)
        try check(single.contains("Take everything down"), "A single photo's menu takes everything down")
        try check(titles.contains("2 selected"), "Selection menu states how many photos it affects")
        try check(["Copy", "Open", "Show in Finder", "Share…", "Pin", "Save to Desktop (inbox or Desktop only)", "Take down"].allSatisfy(titles.contains),
                  "Selection menu exposes the requested batch actions")
        try check(["Quick Look", "Hold", "Markup", "Move to Trash", "Take down everything to the left", "Take everything down"].allSatisfy { !titles.contains($0) },
                  "Single-photo editors and unrelated removal actions are absent from the selection menu")
        try check(menu.items.first { $0.title == "Save to Desktop (inbox or Desktop only)" }?.isEnabled == false, "External originals cannot be moved by Save to Desktop")
        line.clearSelection()
        line.toggleSelection(bID)
        try fire("Copy", in: menu)
        try check(copiedURLs == [a, c], "An open menu acts on its captured selection, not later changes")
        try check(pasteboard.pasteboardItems?.allSatisfy { $0.data(forType: .png) != nil } == true,
                  "Every copied photo has both PNG and file representations")
        try check(line.copiedIDs == [aID, cID], "Copy feedback covers every copied photo")
        pump(1.3)
        try check(line.copiedIDs.isEmpty, "Batch copy feedback expires")

        line.clearSelection()
        click(try grab(a))
        click(try grab(c), shift: true)
        let pending = pasteboard.changeCount
        pump(0.65)
        try check(pasteboard.changeCount == pending, "Starting selection cancels a pending copy on another card")
        click(try grab(b))
        pump(0.65)
        try check(line.selectedIDs.isEmpty && copiedURLs == [b], "An ordinary click clears selection and still copies one photo")

        let gestures = GrabView(frame: NSRect(x: 0, y: 0, width: 100, height: 80))
        var singles = 0, doubles = 0, holds = 0, toggles = 0
        gestures.onClick = { singles += 1 }
        gestures.onDoubleClick = { doubles += 1 }
        gestures.onLongPress = { holds += 1 }
        gestures.onSelect = { toggles += 1 }
        click(gestures, shift: true)
        click(gestures, shift: true, count: 2)
        pump(0.65)
        try check(toggles == 2 && singles == 0 && doubles == 0 && holds == 0, "Rapid Shift clicks never copy, open or mark up")
        click(gestures)
        click(gestures, count: 2)
        pump(0.65)
        try check(doubles == 1 && singles == 0, "Ordinary double-click still opens once without copying")

        line.toggleSelection(cID)
        line.toggleSelection(aID)
        try fire("Pin", in: try grab(a).menuProvider())
        try check(line.items.filter { !$0.falling }.map(\.id) == [aID, cID, bID], "Batch pin keeps the selected photos' relative order")
        try check(!line.canDiscard([aID, cID]), "Pinned screenshots are protected from batch discard")
        let pinnedMenu = try grab(a).menuProvider()
        try check(pinnedMenu.items.first { $0.title == "Take down" }?.isEnabled == false, "Pinned selection disables Take down")
        try fire("Unpin", in: pinnedMenu)
        try check(line.items.map(\.id) == [aID, cID, bID] && line.keptCount == 0, "Batch unpin preserves relative order")
        let d = try png("D.png")
        let savedMenu = try grab(a).menuProvider()
        let dID = line.hang(d, quietly: true)!
        try fire("Take down", in: savedMenu)
        try check(line.items.filter { !$0.falling }.map(\.id) == [bID, dID], "Batch removal does not include new arrivals")
        try check(FileManager.default.fileExists(atPath: a.path) && FileManager.default.fileExists(atPath: c.path), "Taking down external photos preserves both originals")
        try check(line.selectedIDs.isEmpty, "Removed photos leave the selection immediately")
        line.putBack()
        try check(line.items.filter { !$0.falling }.map(\.url) == [a, c, b, d], "One undo restores the whole batch in its original order")
        try check(line.canPutBack, "Undoing removal leaves the earlier pin actions available")

        let restored = Line(pasteboard: pasteboard)
        try check(restored.selectedIDs.isEmpty && restored.items.map(\.url) == [a, c, b, d], "Order persists but transient selection does not")
        line.putBack()
        try check(line.items.filter(\.kept).map(\.url) == [a, c], "One undo restores the whole batch's pinned state")
        line.putBack()
        try check(line.keptCount == 0 && line.items.filter { !$0.falling }.map(\.url) == [a, b, c, d],
                  "Undoing batch pin restores positions after a later discard and undo")
        try check(!line.canPutBack, "Each batch uses one undo step")
        line.clearSelection()
        line.toggleSelection(bID)
        _ = try grab(d).menuProvider()
        try check(line.selectedIDs.isEmpty, "Right-clicking an unselected photo returns to its single-photo menu")
        line.toggleSelection(bID)
        line.setHeld(bID, true)
        line.toggleSelection(bID)
        try check(line.selectedIDs.isEmpty, "Held photos cannot remain selected or be selected through their faded trace")
        line.copy(bID)
        try check(copiedURLs == [b], "Copy from a held photo still works")

        let trashLine = self.line()
        defer { if trashLine.canPutBack { trashLine.putBack() } }
        let i1 = try png("Inbox 1.png", in: Inbox.folder), i2 = try png("Inbox 2.png", in: Inbox.folder)
        let ids = [trashLine.hang(i1, quietly: true)!, trashLine.hang(i2, quietly: true)!, trashLine.hang(a, quietly: true)!]
        ids.forEach(trashLine.toggleSelection)
        trashLine.copy(ids)
        let originalData = [try Data(contentsOf: i1), try Data(contentsOf: i2)]
        var undoActions = 0
        trashLine.onUndoableAction = { undoActions += 1 }
        trashLine.discard(ids)
        try check(undoActions == 1, "A batch acquires the undo interaction once, not again for each file")
        try check(!FileManager.default.fileExists(atPath: i1.path) && !FileManager.default.fileExists(atPath: i2.path)
                  && FileManager.default.fileExists(atPath: a.path), "Mixed removal trashes inbox copies and preserves external originals")
        try check(copiedURLs.count == 3 && copiedURLs.allSatisfy { FileManager.default.fileExists(atPath: $0.path) },
                  "Moving copied photos to Trash keeps every clipboard file URL valid")
        trashLine.putBack()
        try check(try Data(contentsOf: i1) == originalData[0] && Data(contentsOf: i2) == originalData[1], "Undo restores both trashed files byte for byte")
        try check(copiedURLs == [i1, i2, a] && trashLine.items.filter { !$0.falling }.map(\.url) == [i1, i2, a], "Undo restores batch clipboard URLs and order")

        let saveLine = self.line()
        let s1 = try png("Save 1.png", in: Inbox.folder), s2 = try png("Save 2.png", in: Inbox.folder)
        let s1ID = saveLine.hang(s1, quietly: true)!, s2ID = saveLine.hang(s2, quietly: true)!
        _ = saveLine.hang(a, quietly: true)
        saveLine.pin(s1ID)
        let savedBytes = [try Data(contentsOf: s1), try Data(contentsOf: s2)]
        let desktop = root.appendingPathComponent("desktop", isDirectory: true)
        let saved1 = desktop.appendingPathComponent(s1.lastPathComponent)
        let saved2 = desktop.appendingPathComponent(s2.lastPathComponent)
        // An unrelated namesake on the Desktop must never be overwritten.
        let unrelated = Data("already on Desktop".utf8)
        try unrelated.write(to: saved1)
        let renamed1 = desktop.appendingPathComponent("Save 1 2.png")
        saveLine.copy([s1ID, s2ID])
        saveLine.saveToDesktop([s1ID, s2ID])
        try check(saveLine.liveCount == 1 && copiedURLs == [renamed1, saved2], "Batch save records the actual destinations and updates clipboard URLs")
        try check(try Data(contentsOf: saved1) == unrelated, "Saving never overwrites an existing Desktop file")
        // Simulate the Desktop watcher noticing the moved screenshot.
        _ = saveLine.hang(renamed1, quietly: true)
        saveLine.putBack()
        try check(try Data(contentsOf: s1) == savedBytes[0] && Data(contentsOf: s2) == savedBytes[1],
                  "One undo moves both saved files back byte for byte")
        try check(saveLine.items.filter { !$0.falling }.map(\.url) == [s1, s2, a] && saveLine.keptCount == 1,
                  "Undoing save restores pin state and order without a duplicate Desktop card")
        try check(copiedURLs == [s1, s2] && !FileManager.default.fileExists(atPath: renamed1.path)
                  && !FileManager.default.fileExists(atPath: saved2.path), "Undoing save removes only the moved copies and repairs clipboard URLs")
        saveLine.putBack()
        try check(!saveLine.canPutBack && saveLine.keptCount == 0, "Undo history continues to the pin action before saving")

        let singleID = saveLine.items.first { $0.url == s2 && !$0.falling }!.id
        saveLine.pin(singleID)
        saveLine.saveToDesktop(singleID)
        let replacement = try png("Save 2.png", in: Inbox.folder, red: 0.1)
        let replacementBytes = try Data(contentsOf: replacement)
        saveLine.putBack()
        let restored2 = Inbox.folder.appendingPathComponent("Save 2 2.png")
        try check(try Data(contentsOf: replacement) == replacementBytes && Data(contentsOf: restored2) == savedBytes[1],
                  "Undoing a single save preserves a newer file at the original path")
        try check(saveLine.canPutBack && saveLine.liveCount == 3, "Single save also creates exactly one undo step")
        saveLine.putBack()
        try check(!saveLine.canPutBack && saveLine.keptCount == 0,
                  "Earlier pin undo follows a restored file's new name without touching its namesake")

        let noChange = self.line()
        let noChangeID = noChange.hang(a, quietly: true)!
        noChange.unpin([noChangeID])
        noChange.saveToDesktop([noChangeID])
        try check(!noChange.canPutBack, "Disabled and no-op batch actions do not create undo records")

        let mixed = self.line()
        let m1 = try png("Mixed inbox 1.png", in: Inbox.folder)
        let m2 = try png("Mixed inbox 2.png", in: Inbox.folder)
        let alreadySaved = try png("Already on Desktop.png", in: desktop)
        let mixedURLs = [m1, alreadySaved, m2, b]
        let mixedBytes = try mixedURLs.map { try Data(contentsOf: $0) }
        let mixedIDs = mixedURLs.map { mixed.hang($0, quietly: true)! }
        mixedIDs.forEach(mixed.toggleSelection)
        show(mixed)
        let mixedMenu = try grab(m1).menuProvider()
        try check(mixedMenu.items.first { $0.title == "Save to Desktop" }?.isEnabled == true,
                  "Desktop and external photos do not disable saving selected inbox photos")
        mixed.copy(mixedIDs)
        try fire("Save to Desktop", in: mixedMenu)
        let moved1 = desktop.appendingPathComponent(m1.lastPathComponent)
        let moved2 = desktop.appendingPathComponent(m2.lastPathComponent)
        let desktopCopy = desktop.appendingPathComponent("Already on Desktop 2.png")
        try check(mixed.items.filter { !$0.falling }.map(\.url) == [b]
                  && copiedURLs == [moved1, alreadySaved, moved2, b],
                  "Mixed save moves inbox files, copies Desktop files, and keeps clipboard URLs on the Desktop originals")
        try check(try Data(contentsOf: alreadySaved) == mixedBytes[1] && Data(contentsOf: b) == mixedBytes[3]
                  && Data(contentsOf: desktopCopy) == mixedBytes[1],
                  "Mixed save creates a numbered Desktop copy without changing either external original")
        mixed.putBack()
        try check(try mixedURLs.map { try Data(contentsOf: $0) } == mixedBytes
                  && mixed.items.filter { !$0.falling }.map(\.url) == mixedURLs && !mixed.canPutBack
                  && !FileManager.default.fileExists(atPath: desktopCopy.path),
                  "One undo restores the moved files and order, removes the new copy, and preserves the Desktop original")
        mixed.clearSelection()
        show(mixed)
        let savedID = mixed.items.first { $0.url == alreadySaved && !$0.falling }!.id
        mixed.toggleSelection(savedID)
        mixed.toggleSelection(mixedIDs[3])
        let savedOnlyMenu = try grab(alreadySaved).menuProvider()
        try fire("Save to Desktop", in: savedOnlyMenu)
        try check(mixed.canPutBack && copiedURLs == mixedURLs
                  && FileManager.default.fileExists(atPath: desktopCopy.path),
                  "A selection containing Desktop files can save again even without any inbox files")
        mixed.putBack()
        mixed.clearSelection()
        // A fresh host avoids outgoing cards left by the synchronous runner.
        show(mixed)
        try check(try grab(alreadySaved).menuProvider().items.first { $0.title == "Save to Desktop" }?.isEnabled == true,
                  "A single Desktop photo offers an enabled Save to Desktop action")
        try check(try grab(b).menuProvider().items.first { $0.title == "Save to Desktop (inbox or Desktop only)" }?.isEnabled == false,
                  "A photo outside the inbox and Desktop keeps its original location rule")
        try check(try grab(m1).menuProvider().items.first { $0.title == "Save to Desktop" }?.isEnabled == true,
                  "A single inbox photo still offers Save to Desktop")
        mixed.toggleSelection(mixed.items.first { $0.url == alreadySaved && !$0.falling }!.id)
        try check(try grab(alreadySaved).menuProvider().items.first { $0.title == "Save to Desktop" }?.isEnabled == true,
                  "Single-photo and selection menus both allow another Desktop copy")
        mixed.clearSelection()
        let heldInboxID = mixed.items.first { $0.url == m1 && !$0.falling }!.id
        mixed.setHeld(heldInboxID, true)
        show(mixed)
        try fire("Save to Desktop", in: try grab(m1).menuProvider())
        try check(FileManager.default.fileExists(atPath: moved1.path) && !FileManager.default.fileExists(atPath: m1.path),
                  "The existing single-photo save still works for an inbox photo held in hand")
        mixed.putBack()

        let handLine = self.line()
        _ = handLine.hangKept(a)
        let hand = handLine.items[0].id
        handLine.toggleSelection(hand)
        handLine.unpin([hand])
        try check(handLine.items[0].kept, "Photos hung by hand remain pinned when unpinning a batch")
        handLine.discard([hand])
        try check(FileManager.default.fileExists(atPath: a.path) && handLine.liveCount == 0, "Taking down a manually hung photo preserves its file")
        handLine.putBack()

        let eviction = self.line()
        eviction.maxItems = 2
        let oldest = eviction.hang(a, quietly: true)!
        _ = eviction.hang(b, quietly: true)
        eviction.toggleSelection(oldest)
        _ = eviction.hang(c, quietly: true)
        try check(eviction.selectedIDs.isEmpty && FileManager.default.fileExists(atPath: a.path), "Capacity eviction clears stale selection without deleting an external file")

        // Keep on line reads what earlier versions saved the same way: 0 is as
        // many as fit, and 25, 50 and 100 stay themselves. Any number up to
        // 100 is a choice now; anything else falls back to as many as fit.
        let defaults = UserDefaults.standard
        let saved = defaults.object(forKey: "keepOnLine")
        var readings: [Int?] = []
        for stored in [0, 25, 50, 100, 1, 37, 101, -3] {
            defaults.set(stored, forKey: "keepOnLine")
            readings.append(Line.keepOnLine)
        }
        defaults.set(saved, forKey: "keepOnLine")
        try check(readings == [nil, 25, 50, 100, 1, 37, nil, nil], "Keep on line reads earlier settings unchanged and any number from 1 to 100")

        // A full line lets its oldest screenshot go, but out of the box the
        // file stays in Tendedero's folder.
        let overflow = self.line()
        overflow.maxItems = 2
        let first = try png("Overflow 1.png", in: Inbox.folder)
        let firstID = overflow.hang(first, quietly: true)!
        _ = overflow.hang(try png("Overflow 2.png", in: Inbox.folder), quietly: true)
        _ = overflow.hang(try png("Overflow 3.png", in: Inbox.folder), quietly: true)
        try check(!overflow.items.contains { $0.id == firstID && !$0.falling } && FileManager.default.fileExists(atPath: first.path),
                  "A full line keeps the file of the screenshot it lets go")

        // A copied image is private: off a full line, it goes to the Trash.
        let copies = self.line()
        copies.maxItems = 1
        let copied = try png("Clipboard 2026-12-08 at 00.00.00.png", in: Inbox.folder)
        _ = copies.hang(copied, quietly: true)
        _ = copies.hang(try png("Overflow 4.png", in: Inbox.folder), quietly: true)
        try check(!FileManager.default.fileExists(atPath: copied.path), "A full line sends a copied image it lets go to the Trash")

        // As many pinned as the line keeps: what comes next still hangs.
        let pinnedFull = self.line()
        pinnedFull.maxItems = 1
        let pinnedID = pinnedFull.hang(try png("Pinned 1.png"), quietly: true)!
        pinnedFull.pin(pinnedID, quietly: true)
        let newID = pinnedFull.hang(try png("New on a pinned line.png"), quietly: true)!
        try check(pinnedFull.items.contains { $0.id == newID && !$0.falling },
                  "A photo that just came never falls off a line full of pinned ones")
        try check(pinnedFull.hangKept(try png("Hung by hand.png")) && pinnedFull.items.filter { !$0.falling && $0.byHand }.count == 1,
                  "Hang on Tendedero pins a photo even on a full line")
        try checkDesktopCopies()
        try checkEditedElsewhere()
    }

    /// Preview saves over a file by writing a new one and renaming it into
    /// place. The card on the line has to show the new picture.
    func checkEditedElsewhere() throws {
        let fm = FileManager.default
        let original = try png("Edited.png")
        let line = self.line()
        let id = line.hang(original, quietly: true)!
        let before = line.items.first { $0.id == id }!.thumb
        line.refreshEdited(); pump(0.4)
        try check(line.items.first { $0.id == id }!.thumb === before, "An untouched photo keeps its card")
        let context = CGContext(data: nil, width: 140, height: 240, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(CGColor(red: 0.9, green: 0.1, blue: 0.1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 140, height: 240))
        let temporary = root.appendingPathComponent(".Edited.png.sb-temp")
        let output = CGImageDestinationCreateWithURL(temporary as CFURL, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(output, context.makeImage()!, nil)
        guard CGImageDestinationFinalize(output) else { throw CheckFailed(message: "Could not write fixture") }
        try fm.setAttributes([.modificationDate: Date().addingTimeInterval(5)], ofItemAtPath: temporary.path)
        _ = try fm.replaceItemAt(original, withItemAt: temporary)
        line.refreshEdited(); pump(0.4)
        let after = line.items.first { $0.id == id }!.thumb
        try check(after !== before && after.size.height > after.size.width, "A photo saved over in another app shows the new picture")
        line.refreshEdited(); pump(0.4)
        try check(line.items.first { $0.id == id }!.thumb === after, "A photo is read again only once per edit")
    }

    func checkDesktopCopies() throws {
        let fm = FileManager.default
        let desktop = root.appendingPathComponent("desktop", isDirectory: true)
        let original = try png("Repeat.png", in: desktop)
        let namesake = try png("Repeat 2.png", in: desktop, red: 0.9)
        let bytes = try Data(contentsOf: original)
        let namesakeBytes = try Data(contentsOf: namesake)
        let copy = desktop.appendingPathComponent("Repeat 3.png")
        let nextCopy = desktop.appendingPathComponent("Repeat 4.png")
        let line = self.line()
        let id = line.hang(original, quietly: true)!
        line.pin(id)
        line.copy(id)
        show(line)
        try fire("Save to Desktop", in: try grab(original).menuProvider())
        try check(try Data(contentsOf: copy) == bytes && Data(contentsOf: original) == bytes
                  && Data(contentsOf: namesake) == namesakeBytes,
                  "Single save creates the next available numbered copy without overwriting Desktop originals")
        try check(line.liveCount == 0 && line.isDesktopSave(copy) && copiedURLs == [original],
                  "A copied Desktop photo leaves the line, suppresses re-hang, and keeps the original clipboard URL")
        // A user may hang the copy by hand before undoing its creation.
        let copyID = line.hang(copy, quietly: true)!
        line.copy(copyID)
        line.putBack()
        try check(!fm.fileExists(atPath: copy.path) && line.liveCount == 1 && line.keptCount == 1
                  && line.items.first(where: { !$0.falling })?.url == original,
                  "Undo removes only the new copy and its card, restoring the original photo and pin state")
        try check(try copiedURLs.count == 1 && copiedURLs[0] != original && Data(contentsOf: copiedURLs[0]) == bytes,
                  "An undone copy remains recoverable in Trash and its copied file URL stays valid")
        line.putBack()
        try check(!line.canPutBack && line.keptCount == 0, "Undo continues to an earlier pin after undoing a Desktop copy")

        let firstID = line.items.first { !$0.falling }!.id
        line.saveToDesktop(firstID)
        let secondID = line.hang(original, quietly: true)!
        line.saveToDesktop(secondID)
        try check(try Data(contentsOf: copy) == bytes && Data(contentsOf: nextCopy) == bytes,
                  "Saving the same Desktop original again allocates another free numbered filename")
        line.putBack()
        try check(fm.fileExists(atPath: copy.path) && !fm.fileExists(atPath: nextCopy.path),
                  "One undo removes only the most recent copy")
        line.putBack()
        try check(!fm.fileExists(atPath: copy.path) && line.liveCount == 1 && !line.canPutBack,
                  "A second undo removes the earlier copy without duplicating an original already back on the line")

        line.saveToDesktop(line.items.first { !$0.falling }!.id)
        let parked = root.appendingPathComponent("Moved Desktop copy.png")
        try fm.moveItem(at: copy, to: parked)
        let replacement = try png(copy.lastPathComponent, in: desktop, red: 0.1)
        let replacementBytes = try Data(contentsOf: replacement)
        _ = line.hang(replacement, quietly: true)
        line.putBack()
        try check(try Data(contentsOf: replacement) == replacementBytes && Data(contentsOf: parked) == bytes
                  && Data(contentsOf: original) == bytes && line.liveCount == 2,
                  "Undo preserves a different file now using the copy's name and the copy moved elsewhere")

        line.saveToDesktop(line.items.first { $0.url == original && !$0.falling }!.id)
        let changedOriginal = try png(original.lastPathComponent, in: desktop, red: 0.6)
        let changedBytes = try Data(contentsOf: changedOriginal)
        line.putBack()
        try check(try Data(contentsOf: original) == changedBytes && !fm.fileExists(atPath: nextCopy.path)
                  && Data(contentsOf: replacement) == replacementBytes,
                  "Undo never overwrites later edits to the Desktop original or touches a namesake")
    }

    /// Exercise real directory events, delayed file checks, and overlapping
    /// watchers. The earlier menu-only checks could not catch a saved image
    /// being picked up again by the Desktop safety watcher.
    func checkDesktopWatchers() async throws {
        // Folder listings can use /private/var where the test root uses
        // /var. Compare standardized URLs, as the production gate does.
        func canonical(_ url: URL) -> URL { url.standardizedFileURL }
        let fm = FileManager.default
        let desktop = root.appendingPathComponent("watched-desktop", isDirectory: true)
        try fm.createDirectory(at: desktop, withIntermediateDirectories: true)
        UserDefaults.standard.removeObject(forKey: "pegged")
        let line = Line(pasteboard: pasteboard, desktop: desktop)
        line.maxItems = 100
        let first = try png("Watched 1.png", in: Inbox.folder)
        let second = try png("Watched 2.png", in: Inbox.folder)
        let bytes = try [first, second].map { try Data(contentsOf: $0) }
        let ids = [line.hang(first, quietly: true)!, line.hang(second, quietly: true)!]
        var reports: [URL] = []
        var changes = 0
        let watchers = (0..<2).map { _ in
            ScreenshotWatcher(folder: desktop, anyImage: true, onNew: { url in
                reports.append(url)
                // The same gate used by AppDelegate.hangCapture, before
                // either hanging the photo or starting its flight.
                guard !line.isDesktopSave(url) else { return }
                _ = line.hang(url, quietly: true)
            }, onChange: { changes += 1; line.prune() })
        }
        defer { watchers.forEach { $0.stop() } }
        watchers.forEach { $0.start() }
        try await Task.sleep(nanoseconds: 800_000_000)
        line.saveToDesktop(ids)
        let targets = [first, second].map { desktop.appendingPathComponent($0.lastPathComponent) }
        let deadline = Date().addingTimeInterval(5)
        while reports.count < 4 && Date() < deadline { try await Task.sleep(nanoseconds: 100_000_000) }
        try check(targets.allSatisfy { target in reports.filter { canonical($0) == canonical(target) }.count >= 2 },
                  "Both live folder watchers observe both exported screenshots")
        try check(line.liveCount == 0 && targets.allSatisfy(line.isDesktopSave),
                  "Saved screenshots stay off the line after asynchronous and overlapping watcher callbacks")
        try check(try targets.map { try Data(contentsOf: $0) } == bytes,
                  "Suppressing re-hang preserves both saved files byte for byte")

        let newCapture = try png("New capture.png", in: desktop)
        let newDeadline = Date().addingTimeInterval(5)
        while line.liveCount == 0 && Date() < newDeadline { try await Task.sleep(nanoseconds: 100_000_000) }
        try check(line.items.filter { !$0.falling }.map { canonical($0.url) } == [canonical(newCapture)],
                  "A genuine new image is still picked up exactly once by overlapping watchers")
        line.putBack()
        try await Task.sleep(nanoseconds: 800_000_000)
        try check(try [first, second].map { try Data(contentsOf: $0) } == bytes,
                  "Undo after watcher callbacks restores the exported files byte for byte")
        try check(line.items.filter { !$0.falling }.map { canonical($0.url) } == [first, second, newCapture].map(canonical)
                  && targets.allSatisfy { !line.isDesktopSave($0) },
                  "Undo clears export suppression and restores the original order beside new arrivals")

        let firstID = line.items.first { canonical($0.url) == canonical(first) && !$0.falling }!.id
        line.saveToDesktop(firstID)
        try await Task.sleep(nanoseconds: 800_000_000)
        let changeCount = changes
        let parked = root.appendingPathComponent("Previously exported.png")
        try fm.moveItem(at: targets[0], to: parked)
        let removedDeadline = Date().addingTimeInterval(5)
        while changes == changeCount && Date() < removedDeadline { try await Task.sleep(nanoseconds: 100_000_000) }
        try await Task.sleep(nanoseconds: 400_000_000)
        let replacement = try png(first.lastPathComponent, in: desktop, red: 0.9)
        let replacedDeadline = Date().addingTimeInterval(5)
        while !line.items.contains(where: { canonical($0.url) == canonical(replacement) && !$0.falling }) && Date() < replacedDeadline { try await Task.sleep(nanoseconds: 100_000_000) }
        try check(line.items.contains { canonical($0.url) == canonical(replacement) && !$0.falling } && !line.isDesktopSave(replacement),
                  "A different file reusing an exported filename is accepted as a new image")
        try check(try Data(contentsOf: parked) == bytes[0],
                  "A later namesake never changes the earlier exported file")

        let secondID = line.items.first { canonical($0.url) == canonical(second) && !$0.falling }!.id
        line.saveToDesktop(secondID)
        let newID = line.items.first { canonical($0.url) == canonical(newCapture) && !$0.falling }!.id
        for _ in 0..<11 { line.pin(newID); line.unpin(newID) }
        try await Task.sleep(nanoseconds: 800_000_000)
        try check(line.isDesktopSave(targets[1]) && !line.items.contains { canonical($0.url) == canonical(targets[1]) && !$0.falling },
                  "Saved files remain suppressed after their bounded undo history expires")

        let originalBytes = try Data(contentsOf: newCapture)
        let desktopCopy = desktop.appendingPathComponent("New capture 2.png")
        line.saveToDesktop(newID)
        let copiedDeadline = Date().addingTimeInterval(5)
        while reports.filter({ canonical($0) == canonical(desktopCopy) }).count < 2 && Date() < copiedDeadline {
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        try check(reports.filter { canonical($0) == canonical(desktopCopy) }.count >= 2
                  && !line.items.contains { canonical($0.url) == canonical(desktopCopy) && !$0.falling }
                  && line.isDesktopSave(desktopCopy),
                  "Both watchers observe a numbered Desktop copy without hanging it again")
        line.putBack()
        try await Task.sleep(nanoseconds: 600_000_000)
        try check(try Data(contentsOf: newCapture) == originalBytes && !fm.fileExists(atPath: desktopCopy.path)
                  && line.items.filter { canonical($0.url) == canonical(newCapture) && !$0.falling }.count == 1,
                  "Undo after copy watcher callbacks preserves the original and restores exactly one card")
    }

    func checkNames() throws {
        _ = line()
        let photo = try png("Named photo.png")
        try FileManager.default.createDirectory(at: NoteFolder.url, withIntermediateDirectories: true)
        let note = NoteFolder.url.appendingPathComponent("Named note.txt")
        let original = "Original text\nAnother line"
        try original.write(to: note, atomically: true, encoding: .utf8)
        UserDefaults.standard.set([photo.path, note.path], forKey: "pegged")
        UserDefaults.standard.set([photo.path], forKey: "kept")
        let line = Line(pasteboard: pasteboard)
        try check(line.items.map(\.kept) == [true, false] && line.items.allSatisfy { $0.customName == nil },
                  "Pinned and unpinned items from older preferences restore without names")
        let photoID = line.items[0].id, noteID = line.items[1].id
        line.revealed = true
        show(line)
        let addMenu = try grab(note).menuProvider()
        try check(addMenu.items.contains { $0.title == "Add Annotation…" && $0.isEnabled },
                  "An unpinned card's native menu offers Add Annotation")
        line.setName("Landscape", for: photoID)
        line.setName("  Répro steps  ", for: noteID)
        try check(!line.items[1].kept && line.items[1].customName == "Répro steps"
                  && line.items.map(\.visibleName) == ["Landscape", "Répro steps"],
                  "Naming pinned and unpinned cards shows the paper without changing their pin states")
        line.query = "REPRO original"
        try check(line.shown.map(\.id) == [noteID], "Search can find terms across a name and its original text")
        line.copy(noteID)
        let contentCopy = pasteboard.string(forType: .string)
        line.toggleNameFace(noteID)
        try check(line.items[0].visibleName == "Landscape" && line.items[1].visibleName == nil && line.shown.map(\.id) == [noteID],
                  "Pinned and unpinned cards face out independently and stay searchable on either face")
        line.copy(noteID)
        try check(contentCopy == original && pasteboard.string(forType: .string) == original,
                  "Copy commands read the same original text from both faces")
        line.copyName(noteID)
        try check(pasteboard.string(forType: .string) == "Répro steps" && copiedURLs.isEmpty
                  && pasteboard.data(forType: selfCopyType) != nil && line.copiedIDs == [noteID],
                  "Copying the annotation writes just the custom name and marks it as a Tendedero copy")

        line.query = ""
        line.toggleNameFace(photoID)
        pump(0.55)
        let rear = try grab(photo)
        let frameEdge = NSPoint(x: rear.cardBounds.maxX - Frame.inset / 2, y: rear.cardBounds.midY)
        click(rear, at: frameEdge)
        pump(NSEvent.doubleClickInterval + 0.15)
        try check(copiedURLs == [photo] && pasteboard.data(forType: .png) != nil,
                  "Clicking the original card's glass border copies the original image")
        guard let rearLayout = rear.clickLayout,
              let peekX = stride(from: rear.cardBounds.width + 0.5, to: rear.bounds.width, by: 0.5)
                .first(where: { rearLayout.copiesName(at: CGPoint(x: $0, y: rear.cardBounds.height / 2)) }) else {
            throw CheckFailed(message: "The paper edge extends past the photo's clickable bounds")
        }
        try check(!rearLayout.contains(CGPoint(x: peekX, y: 5)),
                  "The paper does not create a click target above its exposed edge")
        try check(!rearLayout.contains(CGPoint(x: rear.cardBounds.width + 7, y: rear.cardBounds.height / 2)),
                  "Only a narrow strip of paper extends beyond the glass frame")
        click(rear, at: NSPoint(x: peekX, y: rear.bounds.midY))
        pump(NSEvent.doubleClickInterval + 0.15)
        try check(pasteboard.string(forType: .string) == "Landscape" && copiedURLs.isEmpty,
                  "Clicking just the exposed rear paper copies its name")

        line.toggleNameFace(photoID)
        pump(0.57)
        let front = try grab(photo)
        click(front, at: NSPoint(x: front.cardBounds.midX, y: front.bounds.midY))
        pump(NSEvent.doubleClickInterval + 0.15)
        try check(pasteboard.string(forType: .string) == "Landscape" && copiedURLs.isEmpty,
                  "Clicking the paper face copies its name")
        let bottomY = front.isFlipped ? front.bounds.maxY - 5 : front.bounds.minY + 5
        click(front, at: NSPoint(x: front.cardBounds.midX, y: bottomY))
        pump(NSEvent.doubleClickInterval + 0.15)
        try check(copiedURLs == [photo] && pasteboard.data(forType: .png) != nil,
                  "Clicking the visible photo around the front paper copies the original image")
        line.toggleNameFace(photoID)

        line.setName("After change", for: noteID)
        try check(line.items[1].customName == "After change" && line.items[1].visibleName == nil,
                  "Editing a name while the original faces out keeps that face visible")
        let namedPreview: any QLPreviewItem = QuickLook.Item(url: note, name: line.items[1].customName)
        let originalPreview: any QLPreviewItem = QuickLook.Item(url: note, name: nil)
        try check(namedPreview.previewItemURL == note && (namedPreview.previewItemTitle ?? nil) == "After change"
                  && originalPreview.previewItemURL == note && (originalPreview.previewItemTitle ?? nil) == nil,
                  "Quick Look previews the original file with its custom name regardless of the displayed face")
        line.toggleNameFace(noteID)
        let restored = Line(pasteboard: pasteboard)
        try check(restored.items[0].customName == "Landscape" && restored.items[0].visibleName == nil
                  && !restored.items[1].kept && restored.items[1].visibleName == "After change",
                  "Reload restores the edited name and face of an unpinned card")
        let restoredID = restored.items[1].id
        restored.pin(restoredID)
        try check(restored.items[1].kept && restored.items[1].visibleName == "After change",
                  "Pinning preserves the named face")
        restored.unpin(restoredID)
        try check(!restored.items[1].kept && restored.items[1].visibleName == "After change",
                  "Unpinning preserves the name and visible face")
        restored.putBack()
        try check(restored.items[1].kept && restored.items[1].visibleName == "After change",
                  "Undoing unpin restores the pin and preserves the named face")
        restored.unpin(restoredID)
        restored.revealed = true
        show(restored)
        let editMenu = try grab(note).menuProvider()
        try check(editMenu.items.contains { $0.title == "Edit Annotation…" && $0.isEnabled },
                  "A named unpinned card's native menu offers Edit Annotation")
        let originalIDs = restored.items.map(\.id)
        var fallingPaper: [Pegged] = []
        var nameAtStartOfFall: String?
        var fallingPhotos: [UUID] = []
        restored.onNameWillFall = { [weak restored] paper in
            fallingPaper.append(paper)
            nameAtStartOfFall = restored?.items.first { $0.id == paper.id }?.customName
        }
        restored.onFall = { fallingPhotos.append($0.id) }
        try fire("Remove Annotation", in: editMenu)
        try check(fallingPaper.count == 1 && fallingPaper[0].id == restoredID
                  && fallingPaper[0].visibleName == "After change" && nameAtStartOfFall == "After change",
                  "Remove Annotation animates the paper once with its previous title and front face")
        try check(fallingPhotos.isEmpty && restored.items.map(\.id) == originalIDs
                  && restored.items.allSatisfy { !$0.falling } && restored.items[1].url == note,
                  "Removing a name leaves the original card and its neighbour hanging in their places")
        let afterRemoval = Line(pasteboard: pasteboard)
        afterRemoval.query = "After change"
        try check(afterRemoval.items[1].visibleName == nil && afterRemoval.items[1].customName == nil && afterRemoval.shown.isEmpty,
                  "Removing a name returns to the original face and clears the name from storage and search")
    }

    func checkPaperLayouts() throws {
        let wide = try png("Wide fixed paper.png", width: 320, height: 115)
        let narrow = try png("Narrow fixed paper.png", width: 70, height: 260)
        let line = line()
        let wideID = line.hang(wide, quietly: true)!, narrowID = line.hang(narrow, quietly: true)!
        line.pin(wideID, quietly: true)
        show(line)
        // Measure the resting card frames after the initial hanging spring.
        pump(2.8)

        func slots() -> [CGFloat] {
            let width = window.contentView!.bounds.width
            return line.shown.indices.map {
                Layout.x(index: $0, count: line.shown.count, width: width, visible: line.visibleCount,
                         scroll: line.scroll, pinned: line.pinnedLead)
            }
        }
        let ids = line.shown.map(\.id), positions = slots(), originalFrames = line.hitRects
        func preservesFrames(_ frames: [UUID: CGRect]) -> Bool {
            frames.count == 2 && frames.allSatisfy { id, before in
                guard let after = line.hitRects[id] else { return false }
                return abs(before.minX - after.minX) < 0.5 && abs(before.minY - after.minY) < 0.5
                    && abs(before.width - after.width) < 0.5 && abs(before.height - after.height) < 0.5
            }
        }

        line.setName("Panorama", for: wideID)
        line.setName("Portrait", for: narrowID)
        pump(0.6)
        guard let wideLayout = try grab(wide).clickLayout, let narrowLayout = try grab(narrow).clickLayout else {
            throw CheckFailed(message: "Named cards report their paper layouts")
        }
        try check(wideLayout.photoSize.width > narrowLayout.photoSize.width
                  && wideLayout.paperSize == Layout.namePaperSize && narrowLayout.paperSize == wideLayout.paperSize,
                  "Wide and narrow originals use the same paper size")
        try check(line.shown.map(\.id) == ids && slots() == positions,
                  "Adding names leaves the original rope slots and order unchanged")
        try check(narrowLayout.cardSize.width == narrowLayout.photoSize.width + Frame.inset * 2
                  && narrowLayout.cardSize.width < narrowLayout.paperSize.width
                  && wideLayout.cardSize.height == wideLayout.photoSize.height + Frame.inset * 2
                  && wideLayout.cardSize.height < wideLayout.paperSize.height,
                  "Narrow and shallow originals keep photo-sized frames beside their fixed-size papers")
        try check(preservesFrames(originalFrames), "Adding names leaves the original photo frames unchanged")
        let narrowY = narrowLayout.paperHitRect.midY
        let narrowLeft = CGPoint(x: -8, y: narrowY)
        let narrowRight = CGPoint(x: narrowLayout.cardSize.width + 8, y: narrowY)
        let narrowCenter = CGPoint(x: narrowLayout.cardSize.width / 2, y: narrowY)
        let wideBottom = CGPoint(x: wideLayout.cardSize.width / 2, y: wideLayout.cardSize.height + 6)
        try check(narrowLayout.copiesName(at: narrowLeft) && narrowLayout.copiesName(at: narrowRight)
                  && wideLayout.copiesName(at: wideBottom),
                  "The front paper can extend from both sides of a narrow image or below a shallow image")

        line.toggleNameFace(wideID)
        line.toggleNameFace(narrowID)
        pump(0.6)
        try check(line.shown.map(\.id) == ids && slots() == positions,
                  "Flipping the full-size papers leaves the original rope slots and order unchanged")
        try check(preservesFrames(originalFrames), "Flipping the full-size papers leaves the original photo frames unchanged")
        guard let narrowRear = try grab(narrow).clickLayout, let wideRear = try grab(wide).clickLayout else {
            throw CheckFailed(message: "Original faces report their paper layouts too")
        }
        try check(narrowRear.paperHitRect == narrowLayout.paperHitRect && narrowRear.inputBounds == narrowLayout.inputBounds
                  && wideRear.paperHitRect == wideLayout.paperHitRect && wideRear.inputBounds == wideLayout.inputBounds,
                  "Oversized papers have the same bounds on both faces")
        try check(narrowRear.copiesName(at: narrowLeft) && narrowRear.copiesName(at: narrowRight)
                  && wideRear.copiesName(at: wideBottom),
                  "The rear paper still has its own click target everywhere it extends past the original")
        try check(narrowRear.contains(narrowCenter) && !narrowRear.copiesName(at: narrowCenter)
                  && narrowLayout.copiesName(at: narrowCenter),
                  "The layer facing out receives clicks where the paper and photo overlap")

        // Copy feedback nudges the card, so click only after comparing resting frames.
        func clickAtCardPoint(_ point: CGPoint) throws {
            let card = try grab(narrow)
            let local = NSPoint(x: card.cardBounds.minX + point.x,
                                y: card.isFlipped ? card.cardBounds.minY + point.y : card.cardBounds.maxY - point.y)
            guard card.hitTest(card.convert(local, to: card.superview)) === card else {
                throw CheckFailed(message: "The native card must accept clicks on either visible layer")
            }
            click(card, at: local)
            pump(NSEvent.doubleClickInterval + 0.15)
        }
        try clickAtCardPoint(narrowCenter)
        try check(copiedURLs == [narrow] && pasteboard.data(forType: .png) != nil,
                  "Clicking the narrow image in front copies the original PNG")
        for point in [narrowLeft, narrowRight] {
            try clickAtCardPoint(point)
            try check(pasteboard.string(forType: .string) == "Portrait" && copiedURLs.isEmpty,
                      "Clicking an exposed side of the rear paper copies its name")
        }

        line.toggleNameFace(narrowID)
        pump(0.6)
        try clickAtCardPoint(narrowLeft)
        try check(pasteboard.string(forType: .string) == "Portrait" && copiedURLs.isEmpty,
                  "Clicking the portion of the front paper that extends past the narrow image copies its name")

        // The portrait's front paper sits under the corner control. Its
        // visible area outside the button must still copy the name.
        let paperBesideCorner = CGPoint(x: 2, y: 25)
        let cornerCenter = CGPoint(x: 13, y: 13)
        try check(narrowLayout.copiesName(at: paperBesideCorner) && narrowLayout.copiesName(at: cornerCenter),
                  "Both corner points overlap the front paper")
        pasteboard.clearContents()
        try clickAtCardPoint(paperBesideCorner)
        try check(pasteboard.string(forType: .string) == "Portrait" && line.items.contains { $0.id == narrowID && !$0.falling },
                  "Clicking front paper outside the corner button copies its name and keeps the card")

        pasteboard.clearContents()
        let beforeCorner = pasteboard.changeCount
        try clickAtCardPoint(cornerCenter)
        try check(line.items.contains { $0.id == narrowID && $0.falling } && pasteboard.changeCount == beforeCorner,
                  "Clicking the corner button over the front paper still takes the card down")

        let movingCard = GrabView(frame: CGRect(origin: .zero, size: narrowLayout.inputBounds.size))
        var originalCopies = 0
        var nameCopies = 0
        movingCard.onClick = { originalCopies += 1 }
        movingCard.onCopyName = { nameCopies += 1 }
        movingCard.updateClickLayout(narrowLayout, reduceMotion: true)
        click(movingCard)
        pump(NSEvent.doubleClickInterval + 0.15)
        try check(originalCopies == 0 && nameCopies == 0,
                  "A click while the reduced-motion paper attaches does not copy either face")

        movingCard.updateClickLayout(narrowRear, reduceMotion: true)
        // Wait for the reduced-motion crossfade, which ends sooner than the full turn.
        pump(0.22)
        click(movingCard)
        pump(NSEvent.doubleClickInterval + 0.15)
        try check(originalCopies == 1 && nameCopies == 0,
                  "A click after the reduced-motion crossfade copies the exposed original")
    }

    func checkNameUndo() throws {
        let line = line()
        let photo = try png("Undo name photo.png")
        let neighbour = try png("Undo name neighbour.png")
        let photoID = line.hang(photo, quietly: true)!
        let neighbourID = line.hang(neighbour, quietly: true)!
        var fallingPaper: [Pegged] = []
        line.onNameWillFall = { fallingPaper.append($0) }
        line.setName("  \n ", for: photoID)
        line.setName(nil, for: photoID)
        try check(!line.canPutBack && fallingPaper.isEmpty, "An empty or missing name neither falls nor creates an undo step")

        line.setName("Repro steps", for: photoID)
        line.pin(neighbourID, quietly: true)
        line.setName("Expected result", for: photoID)
        line.setName(" Expected result ", for: photoID)
        line.toggleNameFace(photoID)
        line.setName(nil, for: photoID)
        line.setName(nil, for: photoID)
        try check(fallingPaper.map(\.customName) == ["Expected result"] && fallingPaper.first?.visibleName == nil,
                  "Removing a rear paper animates it once and ignores further removal requests")
        line.query = "Expected result"
        try check(line.shown.isEmpty, "Removing the name immediately removes it from search")
        line.putBack()
        try check(line.shown.map(\.id) == [photoID] && line.shown.first?.customName == "Expected result"
                  && line.shown.first?.visibleName == nil,
                  "Undoing Remove Annotation restores the last name, original-facing card and search match")
        line.putBack()
        line.query = "Repro steps"
        try check(line.shown.map(\.id) == [photoID] && line.shown.first?.visibleName == "Repro steps",
                  "Undoing Edit Annotation restores the previous text and face without a step for a flip or unchanged name")
        try check(fallingPaper.map(\.customName) == ["Expected result"],
                  "Undo that restores an existing name does not trigger a falling paper")
        let reloaded = Line(pasteboard: pasteboard)
        try check(reloaded.items.first(where: { $0.url == photo })?.visibleName == "Repro steps",
                  "Undo writes the restored name and face to disk")

        line.putBack()
        try check(line.items.map(\.id) == [photoID, neighbourID] && line.items.allSatisfy { !$0.kept }
                  && line.shown.map(\.id) == [photoID],
                  "Undoing a pin between name edits restores the order and leaves the name intact")
        line.toggleNameFace(photoID)
        line.putBack()
        try check(line.items[0].customName == nil && line.items[0].visibleName == nil
                  && line.shown.isEmpty && !line.canPutBack,
                  "Undoing Add Annotation clears the name, restores the original face and exhausts the history")
        try check(fallingPaper.map(\.customName) == ["Expected result", "Repro steps"]
                  && fallingPaper.allSatisfy { $0.visibleName == nil },
                  "Undoing Add Annotation animates the paper from behind the original after it was flipped")
        line.copy(photoID)
        try check(copiedURLs == [photo] && pasteboard.data(forType: .png) != nil,
                  "Undoing a name keeps the original photo available to copy")

        line.setName("Restore this card", for: photoID)
        line.discard(photoID, quietly: true)
        line.putBack()
        let restored = line.items.first { !$0.falling && $0.url == photo }
        try check(restored?.visibleName == "Restore this card", "Undoing Take Down restores the card and its note")
        line.putBack()
        try check(line.items.contains { !$0.falling && $0.url == photo && $0.customName == nil }
                  && !line.canPutBack, "The restored card can still undo its earlier Add Annotation")

        let restoredID = restored!.id
        line.pin(neighbourID, quietly: true)
        line.setName("Expired name", for: restoredID)
        line.drop(restoredID, quietly: true)
        let replacementID = line.hang(photo, quietly: true)!
        line.putBack()
        try check(line.items.contains { $0.id == replacementID && $0.customName == nil }
                  && line.items.allSatisfy { !$0.kept } && !line.canPutBack,
                  "An expired name step skips a newly hung card at the same path and reaches the prior pin undo")
    }

    /// A replacement Space window attaches the hosting view before restoring
    /// its width. A pinned knot may then sit beyond the temporary right edge.
    func checkCommandTap() throws {
        let first = UUID()
        let second = UUID()
        var tap = PressAndRelease()
        let quiet: [UInt32] = [3, 8]
        let chord: [UInt32] = [4, 8]

        try check(CommandTap.Modifiers(.maskAlphaShift) == .none,
                  "Caps Lock alone does not start a Command tap")
        try check(CommandTap.Modifiers([.maskCommand, .maskAlphaShift]) == .command,
                  "Caps Lock can stay on during a bare Command tap")
        try check(CommandTap.Modifiers([.maskCommand, .maskShift]) == .other,
                  "Command with Shift is a chord")
        try check(tap.release(over: first, time: 1, activity: quiet) == nil,
                  "Command release cannot flip a card without a press")
        tap.press(over: first, time: 1, activity: quiet, alone: true)
        try check(tap.release(over: first, time: 1.08, activity: quiet) == first,
                  "bare Command flips on release over the same card")
        try check(tap.release(over: first, time: 1.09, activity: quiet) == nil,
                  "release uses the pending press only once")
        tap.press(over: second, time: 2, activity: quiet, alone: true)
        try check(tap.release(over: first, time: 2.08, activity: quiet) == nil,
                  "Command released over another card leaves both faces alone")
        tap.press(over: first, time: 3, activity: quiet, alone: true)
        try check(tap.release(over: nil, time: 3.08, activity: quiet) == nil,
                  "Command released off the card leaves its face alone")
        tap.press(over: first, time: 4, activity: quiet, alone: true)
        try check(tap.release(over: first, time: 4.40, activity: quiet) == nil,
                  "holding Command is not a tap")
        tap.press(over: first, time: 5, activity: quiet, alone: true)
        try check(tap.release(over: first, time: 5.08, activity: chord) == nil,
                  "another key or click cancels a pending flip")
        tap.press(over: first, time: 6, activity: quiet, alone: false)
        try check(tap.release(over: first, time: 6.08, activity: quiet) == nil,
                  "an already held key or mouse button prevents a Command tap")
    }

    func checkWindowReattachment() throws {
        let line = line()
        Line.keepOnLine = 100
        for i in 0..<9 {
            let id = line.hang(try png("Reattach-\(i).png"), quietly: true)!
            if i < 6 { line.pin(id, quietly: true) }
            line.setName("Annotation \(i)", for: id)
        }
        show(line)
        // Only cards on screen take clicks; those scrolled out of view have no
        // hit region, before or after.
        let onScreen = line.hitRects.count
        try check(Set(line.paperHitRects.keys) == Set(line.hitRects.keys),
                  "Clipped cards and their annotations do not intercept clicks")
        let content = window.contentView!
        window.contentView = NSView()
        let replacement = LinePanel(content: content)
        replacement.setFrame(window.frame, display: false)
        replacement.orderFrontRegardless()
        pump(0.3)
        try check(line.items.count == 9 && line.pinnedLead == 6,
                  "Reattaching a scrolling line preserves all photos and pins without crashing")
        try check(onScreen > 0 && onScreen < 9 && line.hitRects.count == onScreen,
                  "Cards on screen regain hit regions after the window width is restored")
        try check(Set(line.paperHitRects.keys) == Set(line.hitRects.keys),
                  "Only on-screen annotations regain hit regions after reattachment")
        replacement.orderOut(nil)
    }

    func cleanUp() {
        window?.orderOut(nil)
        pasteboard.releaseGlobally()
        UserDefaults.standard.removePersistentDomain(forName: Bundle.main.bundleIdentifier!)
    }
}

@main struct RunSelectionChecks {
    @MainActor static func main() {
        guard Bundle.main.bundleIdentifier == "local.tendedero.selection-checks", CommandLine.arguments.count == 2 else {
            fatalError("Run with scripts/test-selection.sh")
        }
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        let checks = SelectionChecks(root: URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true))
        defer { checks.cleanUp() }
        do { try checks.run() }
        catch {
            print("FAIL: \(error)")
            checks.cleanUp()
            exit(1)
        }
        // Watcher callbacks arrive on DispatchQueue.main. Yield between
        // checks inside the application loop so delivery does not depend
        // on reentrant RunLoop draining in a synchronous main-actor call.
        Task { @MainActor in
            do {
                try await checks.checkDesktopWatchers()
                print("\(checks.passed) selection checks passed")
                checks.cleanUp()
                exit(0)
            } catch {
                print("FAIL: \(error)")
                checks.cleanUp()
                exit(1)
            }
        }
        NSApp.run()
    }
}

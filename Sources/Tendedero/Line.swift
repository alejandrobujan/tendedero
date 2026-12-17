import AppKit
import AVFoundation
import Combine
import ImageIO
import os
import UniformTypeIdentifiers

let log = Logger(subsystem: "app.tendedero.Tendedero", category: "line")

/// One screenshot hanging on the line.
struct Pegged: Identifiable, Equatable {
    let id = UUID()
    let url: URL
    var thumb: NSImage
    /// Every photo hangs a little crooked, like on a real line.
    let tilt = Double.random(in: -2.5...2.5)
    var falling = false
    /// Still flying in from where it was captured; the card waits hidden.
    var flying = false
    /// Pinned, left of the knot: it stays until you take it down.
    var kept = false
    /// Taken off the line to hold in front of you. Its clip waits empty
    /// until it comes back.
    var held = false
    /// Hung from another app with Hang on Tendedero, rather than pinned
    /// from the photos that came and went. Always pinned.
    var byHand = false
    /// When it came onto the line, for Keep on line's For how long.
    var hungAt = Date()
    /// A password a password manager copied, hung hidden. It lives only in
    /// memory: its card shows dots, it has no file, and it can only be
    /// copied again or taken down.
    var secret: String?
    var isSecret: Bool { secret != nil }
    /// When the file was last written, as the card shows it. A newer date
    /// means it was edited in another app and the card is out of date.
    var modified: Date?
    /// A screen recording rather than a screenshot.
    var isRecording: Bool { Tendedero.isRecording(url) }

    init(url: URL, thumb: NSImage) {
        self.url = url
        self.thumb = thumb
        modified = Note.modificationDate(url)
    }

    static func == (a: Pegged, b: Pegged) -> Bool {
        a.id == b.id && a.falling == b.falling && a.flying == b.flying && a.kept == b.kept && a.byHand == b.byHand && a.held == b.held && a.thumb === b.thumb
    }
}

/// The line itself: what hangs on it and what you can do with each item.
/// The files never move. The line is only a view onto them.
@MainActor
final class Line: ObservableObject {
    @Published private(set) var items: [Pegged] = []
    @Published private(set) var gust = 0
    @Published private(set) var copiedIDs: Set<UUID> = []
    @Published private(set) var selectedIDs: Set<UUID> = []
    private var copyGeneration = 0
    @Published var draggingID: UUID?
    @Published var pressedID: UUID?
    /// Whether the line has slid down into view.
    @Published var revealed = false {
        didSet {
            guard revealed != oldValue else { return }
            gustWork?.cancel()
            gustWork = nil
            if revealed { revealedAt = Date(); scheduleGust(); refreshEdited() }
        }
    }
    /// When the line last came down. The breeze blows for a minute after;
    /// a line kept down then hangs still, so it costs nothing while you work.
    private var revealedAt = Date.distantPast

    /// Card frames in window coordinates, reported by the views. The panel
    /// uses them to only catch clicks over photos and let the rest through.
    var hitRects: [UUID: CGRect] = [:]

    var maxItems = 8
    /// How many photos fit across the screen. With Keep on line set, the
    /// line can hold more, and the rest are reached by scrolling.
    var visibleCount = 8
    /// How far the line is scrolled towards older photos, in points; 0 shows
    /// the newest.
    @Published var scroll: CGFloat = 0

    /// Keep on line, from the menu bar: how many photos the line keeps, from
    /// 1 to 100, or nil for as many as fit across the screen. Earlier versions
    /// offered only 25, 50 and 100, which read the same.
    nonisolated static let keepRange = 1...100
    nonisolated static var keepOnLine: Int? {
        get {
            let n = UserDefaults.standard.integer(forKey: "keepOnLine")
            return keepRange.contains(n) ? n : nil
        }
        set { UserDefaults.standard.set(newValue ?? 0, forKey: "keepOnLine") }
    }

    /// What a full line does with its oldest photo, from Keep on line. Out of
    /// the box it only leaves the line and the file stays in its folder, so
    /// taking screenshot after screenshot never sends the first ones to the
    /// Trash behind your back. On, a file from Tendedero's own folders goes
    /// to the Trash, as before.
    /// Keep on line, For how long: a photo leaves the line this many
    /// minutes after it came, as the oldest leaves a full one. Nil, the
    /// default, for always. Up to 30 days.
    nonisolated static let keepMinutesRange = 1...(30 * 24 * 60)
    nonisolated static var keepMinutes: Int? {
        get {
            let n = UserDefaults.standard.integer(forKey: "keepMinutes")
            return keepMinutesRange.contains(n) ? n : nil
        }
        set { UserDefaults.standard.set(newValue ?? 0, forKey: "keepMinutes") }
    }

    /// A short time in the app's language: "30 seconds", "90 seconds",
    /// "5 minutes".
    nonisolated static func duration(seconds: Int) -> String {
        let formatter = DateComponentsFormatter()
        formatter.allowedUnits = seconds > 90 && seconds % 60 == 0 ? [.minute] : [.second]
        formatter.unitsStyle = .full
        var calendar = Calendar.current
        calendar.locale = Locale(identifier: Bundle.main.preferredLocalizations.first ?? "en")
        formatter.calendar = calendar
        return formatter.string(from: TimeInterval(seconds)) ?? "\(seconds) s"
    }

    /// Minutes as days, hours and minutes, in the app's language: "1 day,
    /// 6 hours, 30 minutes".
    nonisolated static func duration(minutes: Int) -> String {
        let formatter = DateComponentsFormatter()
        formatter.allowedUnits = [.day, .hour, .minute]
        formatter.unitsStyle = .full
        var calendar = Calendar.current
        calendar.locale = Locale(identifier: Bundle.main.preferredLocalizations.first ?? "en")
        formatter.calendar = calendar
        return formatter.string(from: TimeInterval(minutes * 60)) ?? "\(minutes) min"
    }

    nonisolated static var trashesOverflow: Bool {
        get { UserDefaults.standard.bool(forKey: "overflowToTrash") }
        set { UserDefaults.standard.set(newValue, forKey: "overflowToTrash") }
    }


    var soundOn: Bool {
        get { !UserDefaults.standard.bool(forKey: "soundOff") }
        set { UserDefaults.standard.set(!newValue, forKey: "soundOff") }
    }

    var liveCount: Int { items.filter { !$0.falling }.count }

    // MARK: Searching

    /// The words of what hangs, read once per item.
    let search = SearchIndex()
    /// What is typed in the search field under the line.
    @Published var query = ""
    var isSearching: Bool { !SearchIndex.words(query).isEmpty }

    /// What hangs, narrowed by the search. A photo that is falling stays,
    /// so its fall is not cut short.
    var shown: [Pegged] {
        let words = SearchIndex.words(query)
        guard !words.isEmpty else { return items }
        return items.filter { $0.falling || search.matches($0.url, words) }
    }

    var shownCount: Int { shown.filter { !$0.falling }.count }

    /// Photos hung by hand. They hang together at the left end of the line,
    /// before the knot, and never fall to make room.
    var keptCount: Int { items.filter { !$0.falling && $0.kept }.count }

    /// How many photos at the start of the line are pinned, the empty
    /// places of pinned ones that just came down included.
    var pinnedLead: Int { items.prefix { $0.kept }.count }

    /// The oldest photo that can fall: the first one past the knot.
    private var oldestLoose: Pegged? { items.first { !$0.falling && !$0.kept && !$0.held } }

    private let storeKey = "pegged"
    private let pasteboard: NSPasteboard
    private let desktop: URL

    init(pasteboard: NSPasteboard = .general,
         desktop: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Desktop")) {
        self.pasteboard = pasteboard
        self.desktop = desktop
        restore()
        search.onChange = { [weak self] in self?.objectWillChange.send() }
        // What already hangs is read once, a moment after launch.
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in self?.indexForSearch() }
    }

    private func indexForSearch() {
        search.update(items.filter { !$0.falling && !$0.isSecret }.map(\.url))
    }

    // MARK: Hanging and dropping

    @discardableResult
    func hang(_ url: URL, quietly: Bool = false, flying: Bool = false, byHand: Bool = false) -> UUID? {
        guard !items.contains(where: { $0.url == url && !$0.falling }),
              let thumb = makeThumbnail(url) else { return nil }
        var item = Pegged(url: url, thumb: thumb)
        item.flying = flying
        // Hung by hand, it is pinned from the start, among the pinned ones.
        item.kept = byHand
        item.byHand = byHand
        // The line moves anyway for a new photo, so the gaps close with it.
        sweepFallen()
        if byHand { items.insert(item, at: keptCount) } else { items.append(item) }
        scroll = 0
        // A full line lets the oldest photo fall off the far end. Only one: a
        // line hung on a wider screen keeps its length here instead of losing
        // several photos to a single capture. Never the one that just came:
        // with as many pinned or held as the line keeps, it simply grows.
        if liveCount > maxItems, let oldest = items.first(where: { !$0.falling && !$0.kept && !$0.held && $0.id != item.id }) {
            letGo(oldest.id)
        }
        save()
        if !quietly { play("Tink", volume: 0.35) }
        return item.id
    }

    /// A password copied from a password manager hangs hidden for a while,
    /// then leaves the line by itself. One already hanging stays as it is,
    /// with its own time: copying it again does not keep it longer.
    @discardableResult
    func hangSecret(_ text: String, for seconds: TimeInterval) -> UUID? {
        if let hanging = items.first(where: { $0.secret == text && !$0.falling }) { return hanging.id }
        guard let thumb = secretCard() else { return nil }
        var item = Pegged(url: URL(fileURLWithPath: "/dev/null/password-\(UUID().uuidString)"), thumb: thumb)
        item.secret = text
        sweepFallen()
        items.append(item)
        scroll = 0
        if liveCount > maxItems, let oldest = items.first(where: { !$0.falling && !$0.kept && !$0.held && $0.id != item.id }) {
            letGo(oldest.id)
        }
        let id = item.id
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in
            self?.drop(id, quietly: true)
        }
        play("Tink", volume: 0.35)
        return id
    }

    /// Whether this is a hidden password, which only copies or leaves.
    func isSecret(_ id: UUID) -> Bool { items.first { $0.id == id }?.isSecret == true }

    /// The capture has reached the line: the real card takes over.
    func land(_ id: UUID) {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        items[i].flying = false
    }

    /// Called just before a photo starts falling, so the fall can be drawn
    /// over the whole screen.
    var onFall: ((Pegged) -> Void)?

    /// Hold, from a photo's menu: the app takes it off the line.
    var onHold: ((UUID) -> Void)?
    /// A click on a held photo's faded trace: it comes back.
    var onHangBack: ((UUID) -> Void)?

    func drop(_ id: UUID, quietly: Bool = false) {
        guard let i = items.firstIndex(where: { $0.id == id }), !items[i].falling else { return }
        selectedIDs.remove(id)
        onFall?(items[i])
        items[i].falling = true
        hitRects[id] = nil
        save()
        if !quietly { play("Pop", volume: 0.25) }
        lastFall = Date()
    }

    /// When the last photo started falling. A fallen photo keeps its empty
    /// place while the pointer stays on the line, so the next cross stays
    /// under it while discarding several in a row.
    private var lastFall = Date.distantPast

    /// The pointer left the line: the gaps close, once the last photo has
    /// finished falling.
    func closeGaps() {
        guard items.contains(where: { $0.falling }),
              Date().timeIntervalSince(lastFall) >= 0.6 else { return }
        sweepFallen()
    }

    /// The fallen photos leave their places and the rest close up.
    private func sweepFallen() {
        items.removeAll { $0.falling }
    }

    /// "Take everything down": every photo past the knot goes the way of its
    /// corner cross. What you hung by hand stays.
    func clear() {
        takeDown(items.filter { !$0.falling && !$0.kept && !$0.held })
    }

    /// The photos hung before (left) or after (right) this one.
    func neighbours(of id: UUID, toTheLeft: Bool) -> [Pegged] {
        let live = items.filter { !$0.falling }
        guard let i = live.firstIndex(where: { $0.id == id }) else { return [] }
        return (toTheLeft ? Array(live[..<i]) : Array(live[(i + 1)...])).filter { !$0.kept && !$0.held }
    }

    /// Takes down everything on one side of a photo. Each one goes the way
    /// of its own corner button: to the Trash from Tendedero's folder, and
    /// only off the line from anywhere else.
    func takeDown(_ id: UUID, toTheLeft: Bool) {
        takeDown(neighbours(of: id, toTheLeft: toTheLeft))
    }

    /// One after another, and only the first makes a sound. They are one
    /// step, so Put back brings them all back at once.
    private func takeDown(_ live: [Pegged]) {
        let step = UUID()
        for (n, item) in live.enumerated() {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.06 * Double(n)) { [weak self] in
                self?.discard(item.id, quietly: n > 0, step: step)
            }
        }
    }

    /// Photos whose file was deleted or moved away fall off by themselves.
    func prune() {
        for item in items where !item.falling && !item.isSecret && !FileManager.default.fileExists(atPath: item.url.path) {
            drop(item.id, quietly: true)
        }
    }

    // MARK: Choosing with the keyboard

    /// The photo the arrow keys rest on, while the line is down because you
    /// asked for it. Return copies it.
    @Published private(set) var keyboardID: UUID?
    /// Command is held while the keyboard has the line: each of the newest
    /// photos shows the number that copies it.
    @Published var showsNumbers = false

    /// What the arrows move through: everything on the line as it hangs,
    /// pinned photos included, left to right.
    private var keyboardOrder: [Pegged] { shown.filter { !$0.falling && !$0.held } }

    /// The highlighted photo, if it is still there to choose.
    var highlighted: UUID? {
        keyboardID.flatMap { id in keyboardOrder.contains { $0.id == id } ? id : nil }
    }

    /// The first press lands on the newest photo; the next ones move along,
    /// bringing older ones into view on a line that scrolls.
    func moveHighlight(by step: Int) {
        let order = keyboardOrder
        guard !order.isEmpty else { keyboardID = nil; NSSound.beep(); return }
        let next: Int
        if let id = highlighted, let i = order.firstIndex(where: { $0.id == id }) {
            next = i + step
            guard order.indices.contains(next) else { NSSound.beep(); return }
        } else {
            next = order.count - 1
        }
        keyboardID = order[next].id
        bringIntoView(order[next].id)
    }

    func clearHighlight() {
        keyboardID = nil
        showsNumbers = false
    }

    /// The photo Command and a number copies: 1 is the newest of the photos
    /// that come and go, 2 the one before, up to 9. Pinned ones always hang
    /// in the same place, at the left end, and are left to the arrows.
    func numbered(_ n: Int) -> UUID? {
        let loose = keyboardOrder.filter { !$0.kept }
        guard (1...9).contains(n), n <= loose.count else { return nil }
        return loose[loose.count - n].id
    }

    func number(of id: UUID) -> Int? {
        let loose = keyboardOrder.filter { !$0.kept }
        guard let i = loose.lastIndex(where: { $0.id == id }) else { return nil }
        let n = loose.count - i
        return n <= 9 ? n : nil
    }

    /// Scrolls just enough for a photo to hang whole in view.
    private func bringIntoView(_ id: UUID) {
        guard !isSearching, Line.keepOnLine != nil else { return }
        let all = shown
        guard all.count > visibleCount, let i = all.firstIndex(where: { $0.id == id }) else { return }
        let lead = Layout.anchorsPinned(pinnedLead, visible: visibleCount) ? pinnedLead : 0
        guard i >= lead else { return }
        // Measured from where the newest hangs: in view between there and
        // the first place past the pinned ones.
        let fromNewest = CGFloat(all.count - 1 - i) * Layout.spacing
        let room = CGFloat(visibleCount - 1 - lead) * Layout.spacing
        let most = CGFloat(max(0, items.count - visibleCount)) * Layout.spacing
        let next = min(most, max(0, fromNewest - room, min(scroll, fromNewest)))
        if next != scroll { scroll = next }
    }

    // MARK: Selecting photos

    /// A selection follows the line's order, not the order of the clicks.
    var selectedItems: [Pegged] { actionItems(Array(selectedIDs)) }

    private func actionItems(_ ids: [UUID]) -> [Pegged] {
        let ids = Set(ids)
        return items.filter { ids.contains($0.id) && !$0.falling && !$0.held && !$0.isSecret }
    }

    func toggleSelection(_ id: UUID) {
        guard !actionItems([id]).isEmpty else { return }
        if !selectedIDs.insert(id).inserted { selectedIDs.remove(id) }
    }

    func clearSelection() { selectedIDs.removeAll() }

    // MARK: Actions on photos

    func copy(_ id: UUID) {
        guard let item = items.first(where: { $0.id == id && !$0.falling }) else { return }
        copyPhotos([item])
    }

    func copy(_ ids: [UUID]) {
        copyPhotos(actionItems(ids))
    }

    private func copyPhotos(_ photos: [Pegged]) {
        guard !photos.isEmpty else { return }
        if photos.count == 1, let secret = photos[0].secret {
            copySecret(secret)
            flashCopied(photos)
            return
        }
        putOnClipboard(photos.map(\.url))
        flashCopied(photos)
    }

    /// Back on the clipboard marked private again, as the password manager
    /// put it there, so no clipboard history keeps it, and as Tendedero's
    /// own, so it does not hang a second time.
    private func copySecret(_ text: String) {
        let entry = NSPasteboardItem()
        entry.setString(text, forType: .string)
        entry.setData(Data(), forType: .init("org.nspasteboard.ConcealedType"))
        entry.setData(Data(), forType: selfCopyType)
        let pb = pasteboard
        pb.clearContents()
        pb.writeObjects([entry])
    }

    private func flashCopied(_ photos: [Pegged]) {
        copiedIDs = Set(photos.map(\.id))
        copyGeneration += 1
        let generation = copyGeneration
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
            if self?.copyGeneration == generation { self?.copiedIDs = [] }
        }
    }

    /// The path, written as a terminal writes a file dropped on it, so it
    /// pastes whole into a shell or a coding agent. Several go one after
    /// another, a space apart.
    func copyPath(_ ids: [UUID]) {
        let photos = actionItems(ids)
        guard !photos.isEmpty else { return }
        let entry = NSPasteboardItem()
        entry.setString(photos.map { shellEscaped($0.url.path) }.joined(separator: " "), forType: .string)
        // Tendedero's own, so the text is not hung as a note.
        entry.setData(Data(), forType: selfCopyType)
        let pb = pasteboard
        pb.clearContents()
        pb.writeObjects([entry])
        flashCopied(photos)
    }

    private func shellEscaped(_ path: String) -> String {
        let special = Set(" \t\n\\'\"`$&|;<>()[]{}*?!#~")
        return path.reduce(into: "") { out, c in
            if special.contains(c) { out.append("\\") }
            out.append(c)
        }
    }

    /// The files last put on the clipboard, and the clipboard's change count
    /// right after. While the count is the same, nothing else has been copied.
    private var onClipboard: (urls: [URL], change: Int)?

    private func putOnClipboard(_ urls: [URL]) {
        // Several notes paste as one text, a blank line apart: most apps
        // paste only the first item of a copy.
        if urls.count > 1, urls.allSatisfy(isText) {
            let entry = NSPasteboardItem()
            let words = urls.compactMap { Note.cached($0).map { [$0.title, $0.body].filter { !$0.isEmpty }.joined(separator: "\n") } }
            entry.setString(words.joined(separator: "\n\n"), forType: .string)
            entry.setData(Data(), forType: selfCopyType)
            let pb = pasteboard
            pb.clearContents()
            pb.writeObjects([entry])
            onClipboard = (urls, pb.changeCount)
            return
        }
        let files = clipboardFiles(urls)
        let entries = zip(urls, files).map { url, file in
            let entry = NSPasteboardItem()
            // A note is its words, styled and plain, marked as Tendedero's
            // own so it is not hung again.
            if isText(url) {
                if url.pathExtension.lowercased() == "rtf", let data = try? Data(contentsOf: url) {
                    let data = lightPageRTF(data)
                    entry.setData(data, forType: .rtf)
                    if let plain = NSAttributedString(rtf: data, documentAttributes: nil)?.string {
                        entry.setString(plain, forType: .string)
                    }
                } else if let text = try? String(contentsOf: url, encoding: .utf8) {
                    entry.setString(text, forType: .string)
                }
                entry.setData(Data(), forType: selfCopyType)
                return entry
            }
            // Each photo has its own image and file representation. Apps
            // that accept several files can paste the whole selection.
            if !isRecording(url), let png = pngData(url) { entry.setData(png, forType: .png) }
            entry.setString(file.absoluteString, forType: .fileURL)
            return entry
        }
        let pb = pasteboard
        pb.clearContents()
        pb.writeObjects(entries)
        onClipboard = (urls, pb.changeCount)
    }

    /// Apps like Finder or a chat window paste the copied file rather than the
    /// picture. When the file moves after a copy, to the Trash or the Desktop,
    /// the clipboard follows it, or those apps would find nothing to paste.
    private func clipboardFollows(_ url: URL, to moved: URL) {
        // A copied note is its words, which do not depend on the file: once
        // moved out of the notes folder it would go back as a bare file.
        guard !isText(url), let onClipboard, onClipboard.urls.contains(url),
              onClipboard.change == pasteboard.changeCount else { return }
        putOnClipboard(onClipboard.urls.map { $0 == url ? moved : $0 })
    }

    /// A double click: a copied link opens in the browser, anything else in
    /// its app.
    func open(_ id: UUID) {
        guard !isSecret(id) else { return }
        guard let item = items.first(where: { $0.id == id }) else { return }
        if isText(item.url), let link = Note.cached(item.url)?.link {
            NSWorkspace.shared.open(link)
        } else {
            NSWorkspace.shared.open(item.url)
        }
    }

    /// The file itself, in its app. This is how a note is edited, a link
    /// included, so one turned into a link by an edit can be edited back.
    func openFile(_ id: UUID) {
        guard !isSecret(id) else { return }
        guard let item = items.first(where: { $0.id == id }) else { return }
        NSWorkspace.shared.open(item.url)
    }

    /// Open With: in the app chosen from a photo's menu, this once.
    func open(_ id: UUID, with app: URL) {
        guard !isSecret(id), let item = items.first(where: { $0.id == id }) else { return }
        NSWorkspace.shared.open([item.url], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
    }

    func openLink(_ id: UUID) {
        guard let item = items.first(where: { $0.id == id }), isText(item.url),
              let link = Note.cached(item.url)?.link else { return }
        NSWorkspace.shared.open(link)
    }

    func open(_ ids: [UUID]) {
        for item in actionItems(ids) { open(item.id) }
    }

    /// Pinned screenshots must be unpinned first, just as in their own menu.
    func canDiscard(_ ids: [UUID]) -> Bool {
        let photos = actionItems(ids)
        return !photos.isEmpty && photos.allSatisfy { !$0.kept || $0.byHand }
    }

    /// Several dropped on the Dock's Trash together: one step puts them all
    /// back.
    func trash(_ ids: [UUID]) {
        let step = UUID()
        for (n, id) in ids.enumerated() { trash(id, quietly: n > 0, step: step) }
    }

    func discard(_ ids: [UUID]) {
        guard canDiscard(ids) else { NSSound.beep(); return }
        let photos = actionItems(ids)
        let step = UUID()
        // Finish the whole action before an undo can run. New arrivals are
        // not part of this snapshot, and failed removals stay selected.
        for (n, item) in photos.enumerated() {
            discard(item.id, quietly: n > 0, step: step)
        }
    }

    func pin(_ ids: [UUID]) {
        let step = UUID()
        for (n, item) in actionItems(ids).filter({ !$0.kept }).enumerated() {
            pin(item.id, quietly: n > 0, step: step)
        }
    }

    func unpin(_ ids: [UUID]) {
        let step = UUID()
        // Each photo joins the front of the loose ones, so work backwards.
        for item in actionItems(ids).reversed() { unpin(item.id, step: step) }
    }

    func canSaveToDesktop(_ ids: [UUID]) -> Bool {
        actionItems(ids).contains { canSaveToDesktop($0.id) }
    }

    func canSaveToDesktop(_ id: UUID) -> Bool {
        isInInbox(id) || isOnDesktop(id)
    }

    func saveToDesktop(_ ids: [UUID]) {
        // Inbox files move; files already on the Desktop get another copy.
        let photos = actionItems(ids).filter { canSaveToDesktop($0.id) }
        guard !photos.isEmpty else { return }
        let step = UUID()
        for item in photos { saveToDesktop(item.id, step: step) }
    }

    /// Moves the file to the Trash and takes the photo off the line. When a
    /// drag ends on the Dock's Trash, macOS only reports it: deleting the file
    /// is the source app's job, as Finder does.
    ///
    /// `step` is what Put back brings it back with. Nil when the line lets
    /// a photo go by itself, which is not undone.
    @discardableResult
    func trash(_ id: UUID, quietly: Bool = false, step: UUID? = UUID()) -> Bool {
        guard !isSecret(id) else { return false }
        guard let item = items.first(where: { $0.id == id }) else { return false }
        let index = liveIndex(of: id)
        do {
            var trashed: NSURL?
            try FileManager.default.trashItem(at: item.url, resultingItemURL: &trashed)
            if let trashed { clipboardFollows(item.url, to: trashed as URL) }
            log.notice("Trashed \(item.url.lastPathComponent, privacy: .public)")
            if soundOn && !quietly { Line.trashSound?.play() }
            drop(id, quietly: true)
            if let step, let index {
                remember(TakenDown(url: item.url, index: index, trashed: trashed as URL?, kept: item.kept, byHand: item.byHand), in: step)
            }
            return true
        } catch {
            log.error("Could not trash \(item.url.path, privacy: .public): \(error.localizedDescription, privacy: .public)")
            if !quietly { NSSound.beep() }
            return false
        }
    }

    private static let trashSound = NSSound(
        contentsOfFile: "/System/Library/Components/CoreAudio.component/Contents/SharedSupport/SystemSounds/dock/drag to trash.aif",
        byReference: true)

    /// Whether the file lives in Tendedero's own folder. Those are discarded
    /// to the Trash, or the folder would fill up with forgotten screenshots.
    /// Files anywhere else, like the Desktop, stay where they are.
    func isInInbox(_ id: UUID) -> Bool {
        guard let item = items.first(where: { $0.id == id }) else { return false }
        // Copied text and links are Tendedero's own files too.
        return Inbox.isTemporaryFile(item.url) || NoteFolder.contains(item.url)
    }

    /// Whether taking the photo down sends its file to the Trash: one in
    /// Tendedero's folder, or a screenshot that came by itself into the folder
    /// you chose for screenshots. That folder holds files of your own too, so
    /// there it is only ever your hand that does it: the cross, Take down,
    /// Take everything down. A full line or a photo's time running out leaves
    /// the file where it is, and so does anything hung by hand.
    func trashesWhenTakenDown(_ id: UUID) -> Bool {
        guard let item = items.first(where: { $0.id == id }), !item.isSecret else { return false }
        return isInInbox(id) || (!item.byHand && Inbox.isInCustomFolder(item.url))
    }

    func isOnDesktop(_ id: UUID) -> Bool {
        guard let item = items.first(where: { $0.id == id }) else { return false }
        return item.url.deletingLastPathComponent().standardizedFileURL == desktop.standardizedFileURL
    }

    /// What the button in a photo's corner does.
    enum Corner {
        /// A file in Tendedero's folder, or a screenshot in the one you chose: to the Trash.
        case trash
        /// A file anywhere else, or hung by hand: off the line, file untouched.
        case hide
        /// Pinned from the photos that come and go: back among them.
        case unpin
    }

    func corner(of id: UUID) -> Corner {
        guard let item = items.first(where: { $0.id == id }) else { return .hide }
        if item.kept { return item.byHand ? .hide : .unpin }
        return trashesWhenTakenDown(id) ? .trash : .hide
    }

    /// The button in the corner.
    func pressCorner(_ id: UUID) {
        if corner(of: id) == .unpin { unpin(id) } else { discard(id) }
    }

    /// The corner cross and "Take down" both end up here. A pinned photo is
    /// never sent to the Trash: it only leaves the line.
    func discard(_ id: UUID, quietly: Bool = false, step: UUID = UUID()) {
        if items.first(where: { $0.id == id })?.isSecret == true {
            drop(id, quietly: quietly)
        } else if trashesWhenTakenDown(id), items.first(where: { $0.id == id })?.kept == false {
            trash(id, quietly: quietly, step: step)
        } else if let item = items.first(where: { $0.id == id && !$0.falling }), let index = liveIndex(of: id) {
            drop(id, quietly: quietly)
            remember(TakenDown(url: item.url, index: index, trashed: nil, kept: item.kept, byHand: item.byHand), in: step)
        }
    }

    /// Moves along a line that holds more than fit, from a scroll gesture.
    func scroll(by delta: CGFloat) {
        let most = CGFloat(max(0, items.count - visibleCount)) * Layout.spacing
        let next = min(most, max(0, scroll + delta))
        if next != scroll { scroll = next }
    }

    /// After Keep on line is lowered, the oldest photos past it go the way
    /// of a full line.
    func trim() {
        while liveCount > maxItems, let oldest = oldestLoose {
            letGo(oldest.id)
        }
        scroll = 0
    }

    /// Keep on line, For how long: photos that have been on the line longer
    /// leave it, as the oldest leaves a full line. Pinned and held ones stay.
    func expire(now: Date = Date()) {
        guard let minutes = Self.keepMinutes else { return }
        let limit = TimeInterval(minutes) * 60
        let old = items.filter { !$0.falling && !$0.kept && !$0.held && now.timeIntervalSince($0.hungAt) >= limit }
        guard !old.isEmpty else { return }
        old.forEach { letGo($0.id) }
        scroll = 0
    }

    /// The oldest photo falling off a full line. A screenshot leaves the line
    /// and its file stays where it is, unless the line is set to send
    /// Tendedero's own files to the Trash. A copied image or note always goes
    /// to the Trash, as before: what you copy can be private, and it would
    /// otherwise pile up in a folder you never see. If the Trash refuses one,
    /// it still leaves the line.
    private func letGo(_ id: UUID) {
        let copy = items.first { $0.id == id }.map { isCopy($0.url) } ?? false
        if Self.trashesOverflow || copy, isInInbox(id), trash(id, quietly: true, step: nil) { return }
        drop(id, quietly: true)
    }

    /// Something Tendedero saved from the clipboard: a note, or a copied image
    /// in its own folder.
    private func isCopy(_ url: URL) -> Bool {
        NoteFolder.contains(url) || (url.lastPathComponent.hasPrefix("Clipboard ") && Inbox.isTemporaryFile(url))
    }

    /// An exported screenshot keeps its macOS tag. Desktop watchers must
    /// not mistake that saved file for a new capture, even after its undo expires.
    /// Identify the file too, so a later namesake is still picked up.
    private struct DesktopSave: Equatable {
        let volume: UInt64
        let file: UInt64
        let created: Date?

        init?(_ url: URL) {
            guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
                  let volume = attributes[.systemNumber] as? NSNumber,
                  let file = attributes[.systemFileNumber] as? NSNumber else { return nil }
            self.volume = volume.uint64Value
            self.file = file.uint64Value
            created = attributes[.creationDate] as? Date
        }
    }

    private var desktopSaves: [URL: DesktopSave] = [:]

    func isDesktopSave(_ url: URL) -> Bool {
        let url = url.standardizedFileURL
        guard let saved = desktopSaves[url] else { return false }
        guard DesktopSave(url) == saved else {
            desktopSaves[url] = nil
            return false
        }
        return true
    }

    /// Move an inbox screenshot to the Desktop, or save another copy of a
    /// file already there. Every destination gets a name that is still free.
    func saveToDesktop(_ id: UUID, step: UUID = UUID()) {
        guard !isSecret(id) else { return }
        guard canSaveToDesktop(id),
              let item = items.first(where: { $0.id == id && !$0.falling }),
              let index = liveIndex(of: id) else { return }
        let copying = !isInInbox(id)
        let target = uniqueURL(in: desktop, for: item.url.lastPathComponent)
        do {
            if copying {
                try FileManager.default.copyItem(at: item.url, to: target)
            } else {
                try FileManager.default.moveItem(at: item.url, to: target)
                clipboardFollows(item.url, to: target)
            }
            let identity = DesktopSave(target)
            desktopSaves[target.standardizedFileURL] = identity
            drop(id, quietly: true)
            remember(TakenDown(url: item.url, index: index, trashed: nil,
                               kept: item.kept, byHand: item.byHand,
                               moved: copying ? nil : target, copied: copying ? target : nil,
                               copyIdentity: copying ? identity : nil), in: step)
        } catch {
            log.error("Could not save to Desktop: \(error.localizedDescription, privacy: .public)")
            NSSound.beep()
        }
    }

    private func uniqueURL(in folder: URL, for name: String) -> URL {
        let base = (name as NSString).deletingPathExtension
        let ext = (name as NSString).pathExtension
        var candidate = folder.appendingPathComponent(name)
        var n = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = folder.appendingPathComponent("\(base) \(n)").appendingPathExtension(ext)
            n += 1
        }
        return candidate
    }

    /// Long press: open the photo in the system Markup editor. Markup does
    /// not edit video, so a recording opens in the trimming editor instead.
    func markup(_ id: UUID) {
        guard !isSecret(id) else { return }
        guard let item = items.first(where: { $0.id == id }) else { return }
        if isText(item.url) {
            // Holding a note opens it to edit, as holding a photo marks it up.
            NSWorkspace.shared.open(item.url)
        } else if item.isRecording {
            Trim.shared.edit(item.url, size: item.thumb.size)
        } else {
            Markup.shared.edit(item.url)
        }
    }

    /// After editing, the photo on the line shows the new version.
    func reloadThumbnail(for url: URL) {
        guard let i = items.firstIndex(where: { $0.url == url && !$0.falling }),
              let thumb = makeThumbnail(url) else { return }
        items[i].thumb = thumb
        items[i].modified = Note.modificationDate(url)
        indexForSearch()
    }

    /// Quick Look on this photo, with the rest of the line a key press away.
    func quickLook(_ id: UUID) {
        let live = items.filter { !$0.falling && !$0.isSecret }
        guard let index = live.firstIndex(where: { $0.id == id }) else { return }
        QuickLook.shared.show(live.map(\.url), at: index)
    }

    /// A file edited in another app shows the new version, on the line and
    /// held in front of you: a note its new words, a screenshot saved over
    /// in Preview its new picture.
    /// The dates are read off the main thread: a photo may live on a network
    /// drive that is slow to answer. Only what changed is redrawn.
    func refreshEdited() {
        // A note is compared with the words last read, a photo with its card.
        let known: [(URL, Date?, Bool)] = items.filter { !$0.falling }.map { item in
            let text = isText(item.url)
            return (item.url, text ? Note.peek(item.url)?.modified : item.modified, text)
        }
        guard !known.isEmpty else { return }
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let changed = known.compactMap { url, before, text -> URL? in
                guard let modified = Note.modificationDate(url) else { return nil }
                // A note not read yet has nothing to compare with.
                if text && before == nil { return nil }
                return modified != before ? url : nil
            }
            guard !changed.isEmpty else { return }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    for url in changed {
                        self?.reloadThumbnail(for: url)
                        Held.reload(url)
                    }
                }
            }
        }
    }

    /// After a change of size, every photo is redrawn sharp at the new one.
    func reloadThumbnails() {
        for i in items.indices where !items[i].falling {
            if let thumb = items[i].isSecret ? secretCard() : makeThumbnail(items[i].url) { items[i].thumb = thumb }
        }
    }

    func reveal(_ id: UUID) {
        guard !isSecret(id) else { return }
        guard let item = items.first(where: { $0.id == id }) else { return }
        NSWorkspace.shared.activateFileViewerSelecting([item.url])
    }

    func reveal(_ ids: [UUID]) {
        let urls = actionItems(ids).map(\.url)
        guard !urls.isEmpty else { return }
        NSWorkspace.shared.activateFileViewerSelecting(urls)
    }

    // MARK: Putting back

    /// A photo before an undoable action: its file, position, pin state,
    /// and where the file went if it was moved.
    private struct TakenDown {
        var url: URL
        let index: Int
        let trashed: URL?
        var kept = false
        var byHand = false
        var moved: URL?
        var copied: URL?
        var copyIdentity: DesktopSave?
        var pinChange = false
    }

    /// What was taken down, the latest last. A step holds everything one
    /// action took down. Only kept while the app runs.
    private var steps: [(id: UUID, photos: [TakenDown])] = []
    private static let maxSteps = 20

    var canPutBack: Bool { !steps.isEmpty }
    /// Keeps undo reachable where a menu action just finished, even below
    /// the photo band or after the last photo has been taken down.
    var onUndoableAction: (() -> Void)?

    private func remember(_ photo: TakenDown, in step: UUID) {
        if let i = steps.lastIndex(where: { $0.id == step }) {
            steps[i].photos.append(photo)
        } else {
            steps.append((step, [photo]))
            if steps.count > Self.maxSteps { steps.removeFirst() }
            onUndoableAction?()
        }
    }

    /// Put back, or ⌘Z: restore the previous positions and pin states, and
    /// bring files back from the Trash or Desktop if they were moved.
    func putBack() {
        guard let step = steps.popLast() else { return }
        var back: Set<UUID> = []
        // The last one taken down goes back first, so each finds its place.
        for photo in step.photos.reversed() {
            if photo.pinChange {
                guard let index = items.firstIndex(where: { $0.url == photo.url && !$0.falling }) else { continue }
                var item = items.remove(at: index)
                item.kept = photo.kept
                insert(item, atLiveIndex: photo.index)
                back.insert(item.id)
                continue
            }
            guard let url = restore(photo) else { continue }
            // A saved file may have been hung manually meanwhile. Remove
            // its card only if undo actually moved that file away.
            if let saved = photo.moved ?? photo.copied, !FileManager.default.fileExists(atPath: saved.path) {
                for item in items where item.url.standardizedFileURL == saved.standardizedFileURL && !item.falling {
                    drop(item.id, quietly: true)
                }
            }
            if let existing = items.first(where: { $0.url.standardizedFileURL == url.standardizedFileURL && !$0.falling }) {
                back.insert(existing.id)
                continue
            }
            guard let thumb = makeThumbnail(url) else { continue }
            var item = Pegged(url: url, thumb: thumb)
            item.kept = photo.kept
            item.byHand = photo.byHand
            if let gap = items.firstIndex(where: { $0.falling && $0.url == photo.url }) {
                // Its empty place is still on the line: it hangs back there.
                items[gap] = item
            } else {
                insert(item, atLiveIndex: photo.index)
            }
            back.insert(item.id)
        }
        guard !back.isEmpty else {
            NSSound.beep()
            return
        }
        // As when something new hangs, a full line lets its oldest photo go,
        // never one that just came back or one you are holding.
        while liveCount > maxItems, let oldest = items.first(where: { !$0.falling && !$0.kept && !$0.held && !back.contains($0.id) }) {
            letGo(oldest.id)
        }
        keepKeptFirst()
        save()
        play("Tink", volume: 0.35)
    }

    private func insert(_ item: Pegged, atLiveIndex index: Int) {
        let live = items.filter { !$0.falling }
        if index < live.count, let i = items.firstIndex(where: { $0.id == live[index].id }) {
            items.insert(item, at: i)
        } else {
            items.append(item)
        }
    }

    /// The photo's file, where it was before. Nil when it is gone: the Trash
    /// was emptied, or the file was moved or deleted since.
    private func restore(_ photo: TakenDown) -> URL? {
        if let copied = photo.copied {
            // The original never moved. Undo removes only the copy we
            // created, not a different file later using that destination.
            if let identity = photo.copyIdentity, DesktopSave(copied) == identity {
                do {
                    var trashed: NSURL?
                    try FileManager.default.trashItem(at: copied, resultingItemURL: &trashed)
                    if let trashed { clipboardFollows(copied, to: trashed as URL) }
                    desktopSaves[copied.standardizedFileURL] = nil
                } catch {
                    log.error("Could not undo Desktop copy: \(error.localizedDescription, privacy: .public)")
                    return nil
                }
            }
            return FileManager.default.fileExists(atPath: photo.url.path) ? photo.url : nil
        }
        guard let moved = photo.moved ?? photo.trashed else {
            return FileManager.default.fileExists(atPath: photo.url.path) ? photo.url : nil
        }
        let url = uniqueURL(in: photo.url.deletingLastPathComponent(), for: photo.url.lastPathComponent)
        do {
            try FileManager.default.moveItem(at: moved, to: url)
            desktopSaves[moved.standardizedFileURL] = nil
            clipboardFollows(moved, to: url)
            // A newer namesake may force a different filename. Earlier
            // actions, such as pinning this photo, must follow that name.
            if url != photo.url {
                for step in steps.indices {
                    for i in steps[step].photos.indices where steps[step].photos[i].url == photo.url {
                        steps[step].photos[i].url = url
                    }
                }
            }
            log.notice("Put back \(url.lastPathComponent, privacy: .public)")
            return url
        } catch {
            log.error("Could not put back \(moved.path, privacy: .public): \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    /// Where a photo hangs, counting only the photos still on the line.
    private func liveIndex(of id: UUID) -> Int? {
        items.filter { !$0.falling }.firstIndex { $0.id == id }
    }

    // MARK: Hanging by hand

    /// Kept photos hang left of the knot, the rest after it, each side in
    /// its own order.
    private func keepKeptFirst() {
        let kept = items.filter { $0.kept && !$0.falling }
        if items.prefix(kept.count).map(\.id) != kept.map(\.id) {
            items = kept + items.filter { !($0.kept && !$0.falling) }
        }
    }

    /// Pin: the photo joins the kept ones at the left end of the line.
    func pin(_ id: UUID, quietly: Bool = false, step: UUID = UUID()) {
        guard let i = items.firstIndex(where: { $0.id == id && !$0.falling && !$0.kept && !$0.isSecret }),
              let index = liveIndex(of: id) else { return }
        var item = items.remove(at: i)
        let before = TakenDown(url: item.url, index: index, trashed: nil,
                               kept: item.kept, byHand: item.byHand, pinChange: true)
        item.kept = true
        items.insert(item, at: keptCount)
        save()
        remember(before, in: step)
        if !quietly { play("Tink", volume: 0.35) }
    }

    /// Unpin: it hangs loose again, first past the kept ones, so it is the
    /// next to fall from a full line.
    func unpin(_ id: UUID, step: UUID = UUID()) {
        guard let i = items.firstIndex(where: { $0.id == id && !$0.falling && $0.kept && !$0.byHand }),
              let index = liveIndex(of: id) else { return }
        var item = items.remove(at: i)
        let before = TakenDown(url: item.url, index: index, trashed: nil,
                               kept: item.kept, byHand: item.byHand, pinChange: true)
        item.kept = false
        items.insert(item, at: keptCount)
        save()
        remember(before, in: step)
    }

    /// An image hung from another app, with Hang on Tendedero. Like a
    /// photo from a watched folder, the line only shows the file where it
    /// is: taking it down leaves the file alone. What you hang yourself is
    /// pinned.
    @discardableResult
    func hangKept(_ url: URL) -> Bool {
        // Already on the line: it is pinned where it is.
        if let hanging = items.first(where: { $0.url.standardizedFileURL == url.standardizedFileURL && !$0.falling }) {
            pin(hanging.id)
            return true
        }
        return hang(url, byHand: true) != nil
    }

    // MARK: Holding

    /// Off the line and into your hand, or back onto its clip.
    func setHeld(_ id: UUID, _ held: Bool) {
        guard let i = items.firstIndex(where: { $0.id == id && !$0.falling }) else { return }
        if held { selectedIDs.remove(id) }
        items[i].held = held
        if !held { items[i].flying = true }
    }

    // MARK: Breeze

    private var gustWork: DispatchWorkItem?

    /// Every so often a little wind moves the line. It is the detail that
    /// makes it feel like an object and not a widget. Tucked away, it rests:
    /// ordering the panel out does not stop SwiftUI's animation work.
    private func scheduleGust() {
        guard revealed, Date().timeIntervalSince(revealedAt) < 60 else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.revealed else { return }
            self.gustWork = nil
            if !self.items.isEmpty && self.draggingID == nil { self.gust += 1 }
            self.scheduleGust()
        }
        gustWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + .random(in: 7...16), execute: work)
    }

    // MARK: Persistence

    private let keptKey = "kept"
    private let byHandKey = "byHand"
    /// When each photo came onto the line, by path, for For how long.
    private let hungAtKey = "hungAt"

    private func save() {
        // A password is never written anywhere.
        let live = items.filter { !$0.falling && !$0.isSecret }
        search.update(live.map(\.url))
        UserDefaults.standard.set(live.map(\.url.path), forKey: storeKey)
        UserDefaults.standard.set(live.filter(\.kept).map(\.url.path), forKey: keptKey)
        UserDefaults.standard.set(live.filter(\.byHand).map(\.url.path), forKey: byHandKey)
        UserDefaults.standard.set(Dictionary(live.map { ($0.url.path, $0.hungAt) }, uniquingKeysWith: { a, _ in a }),
                                  forKey: hungAtKey)
    }

    /// Everything comes back as it was. This runs before the line knows its
    /// screen, so the capacity is still the default one: hanging through
    /// `hang` would let photos fall off a wide screen's line at every launch.
    private func restore() {
        let paths = UserDefaults.standard.stringArray(forKey: storeKey) ?? []
        let kept = Set(UserDefaults.standard.stringArray(forKey: keptKey) ?? [])
        let byHand = Set(UserDefaults.standard.stringArray(forKey: byHandKey) ?? [])
        // A photo from before For how long existed counts from now, so no
        // line empties all at once on updating.
        let hungAt = UserDefaults.standard.dictionary(forKey: hungAtKey) as? [String: Date] ?? [:]
        for path in paths where FileManager.default.fileExists(atPath: path) {
            let url = URL(fileURLWithPath: path)
            guard !items.contains(where: { $0.url == url }), let thumb = makeThumbnail(url) else { continue }
            var item = Pegged(url: url, thumb: thumb)
            item.byHand = byHand.contains(path)
            item.kept = kept.contains(path) || item.byHand
            if let date = hungAt[path] { item.hungAt = date }
            items.append(item)
        }
        keepKeptFirst()
    }

    // MARK: Helpers

    /// Starting a sound takes the audio system a frame or two, so it starts
    /// off the main thread, where it would hold up the photo it goes with.
    private static let sounds = DispatchQueue(label: "app.tendedero.sounds", qos: .userInitiated)

    private func play(_ name: String, volume: Float) {
        guard soundOn, let sound = NSSound(named: name)?.copy() as? NSSound else { return }
        sound.volume = volume
        Self.sounds.async { sound.play() }
    }

    /// Where the copies of HEIC photos wait, while they are on the
    /// clipboard or being dragged.
    nonisolated static func shareableCopies(_ kind: String) -> URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(Bundle.main.bundleIdentifier ?? "Tendedero", isDirectory: true)
            .appendingPathComponent(kind, isDirectory: true)
    }
    static var clipboardCopies: URL { shareableCopies("Copied") }

    /// The file a photo is handed to other apps as. Chrome, and the apps and
    /// web pages built on it, take the file over the picture and cannot show
    /// a HEIC, as the iPhone saves photos. So a HEIC photo goes as a JPEG
    /// with its own name, or as a PNG when it has see-through parts, as the
    /// iPhone itself shares one with what cannot open it. Any other photo
    /// goes as itself, and the photo on the line stays as it is.
    nonisolated static func shareable(_ url: URL, in place: URL) -> URL {
        guard ["heic", "heif"].contains(url.pathExtension.lowercased()),
              let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return url }
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let clear = properties?[kCGImagePropertyHasAlpha] as? Bool == true
        let copy = place.appendingPathComponent(url.deletingPathExtension().lastPathComponent)
            .appendingPathExtension(clear ? "png" : "jpg")
        guard (try? FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)) != nil,
              let target = CGImageDestinationCreateWithURL(copy as CFURL, (clear ? UTType.png : UTType.jpeg).identifier as CFString, 1, nil)
        else { return url }
        // From the source, so its orientation and the rest of what it says
        // about itself come along.
        CGImageDestinationAddImageFromSource(target, source, 0,
                                             clear ? nil : [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        return CGImageDestinationFinalize(target) ? copy : url
    }

    /// The last copies make way for the new ones, each in a folder of its
    /// own, so two photos with the same name both keep it.
    private func clipboardFiles(_ urls: [URL]) -> [URL] {
        let folder = Self.clipboardCopies
        try? FileManager.default.removeItem(at: folder)
        return urls.enumerated().map { i, url in
            Self.shareable(url, in: folder.appendingPathComponent("\(i)", isDirectory: true))
        }
    }

    private func pngData(_ url: URL) -> Data? {
        if url.pathExtension.lowercased() == "png" { return try? Data(contentsOf: url) }
        guard let tiff = NSImage(contentsOf: url)?.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff) else { return nil }
        return rep.representation(using: .png, properties: [:])
    }
}

/// Screen recordings, as macOS saves them.
func isRecording(_ url: URL) -> Bool {
    ["mov", "mp4"].contains(url.pathExtension.lowercased())
}

/// Copied text: plain text is saved as .txt, styled text as .rtf.
func isText(_ url: URL) -> Bool {
    ["txt", "rtf", "md"].contains(url.pathExtension.lowercased()) && NoteFolder.contains(url)
}

/// Text copied in dark mode carries dark backgrounds and light ink, which look
/// wrong on a white page. Dark backgrounds are dropped, light grey or white ink
/// goes back to the default, and light coloured ink is darkened to stay
/// readable. Bold, italic, fonts, links and light highlights are kept.
func lightPageStyled(_ source: NSAttributedString) -> NSAttributedString {
    lightPageEdits(source).map { lightPage(source, $0) } ?? source
}

private typealias LightPageEdit = (NSRange, NSAttributedString.Key, NSColor?)

/// The colours to change for a white page, or nil when there are none.
private func lightPageEdits(_ m: NSAttributedString) -> [LightPageEdit]? {
    let full = NSRange(location: 0, length: m.length)
    var edits: [LightPageEdit] = []
    m.enumerateAttribute(.backgroundColor, in: full) { v, r, _ in
        guard let c = v as? NSColor else { return }
        if let rgb = c.usingColorSpace(.deviceRGB), rgb.alphaComponent > 0.05, rgb.brightnessComponent >= 0.5 { return }
        edits.append((r, .backgroundColor, nil))
    }
    m.enumerateAttribute(.foregroundColor, in: full) { v, r, _ in
        guard let c = v as? NSColor else { return }
        guard let rgb = c.usingColorSpace(.deviceRGB) else { edits.append((r, .foregroundColor, nil)); return }
        if rgb.brightnessComponent <= 0.6 { return }
        if rgb.saturationComponent < 0.25 {
            edits.append((r, .foregroundColor, nil))
        } else {
            edits.append((r, .foregroundColor, NSColor(deviceHue: rgb.hueComponent, saturation: min(1, rgb.saturationComponent + 0.2),
                                                       brightness: 0.55, alpha: 1)))
        }
    }
    return edits.isEmpty ? nil : edits
}

private func lightPage(_ source: NSAttributedString, _ edits: [LightPageEdit]) -> NSAttributedString {
    let m = NSMutableAttributedString(attributedString: source)
    for (r, key, color) in edits {
        if let color { m.addAttribute(key, value: color, range: r) } else { m.removeAttribute(key, range: r) }
    }
    return m
}

/// RTF bytes, cleaned as above. Bytes with nothing to clean are kept as they
/// came: reading RTF into the text system drops what it does not know, such
/// as footnotes from InDesign or Word.
func lightPageRTF(_ data: Data) -> Data {
    guard let a = NSAttributedString(rtf: data, documentAttributes: nil),
          let edits = lightPageEdits(a) else { return data }
    let clean = lightPage(a, edits)
    return (try? clean.data(from: NSRange(location: 0, length: clean.length),
                            documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])) ?? data
}

/// Marks a pasteboard written by the line itself, so copying a note off the
/// line does not hang it again.
let selfCopyType = NSPasteboard.PasteboardType("app.tendedero.SelfCopy")

/// The default size covers a card at twice its size in points, as on a
/// Retina screen, and no more: every photo on the line keeps one in memory.
func makeThumbnail(_ url: URL, maxPixels: Int = Int(320 * Layout.size.scale), full: Bool = false) -> NSImage? {
    if isRecording(url) { return firstFrame(url, maxPixels: maxPixels) }
    if isText(url) { return MainActor.assumeIsolated { noteCard(url, maxPixels: maxPixels, full: full) } }
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
    let options: [CFString: Any] = [
        kCGImageSourceCreateThumbnailFromImageAlways: true,
        kCGImageSourceCreateThumbnailWithTransform: true,
        kCGImageSourceThumbnailMaxPixelSize: maxPixels,
    ]
    guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
    return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
}

/// A recording shows its first frame.
private func firstFrame(_ url: URL, maxPixels: Int) -> NSImage? {
    let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
    generator.appliesPreferredTrackTransform = true
    generator.maximumSize = CGSize(width: maxPixels, height: maxPixels)
    guard let cg = try? generator.copyCGImage(at: .zero, actualTime: nil) else { return nil }
    return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
}

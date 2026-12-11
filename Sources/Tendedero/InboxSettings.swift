import Foundation

/// Screenshot settings and folder selection, independent of AppKit and the
/// global preference domain so restoration can be checked with isolated data.
final class InboxSettings {
    /// Where screenshots go unless you choose a folder: Pictures/Tendedero.
    let defaultFolder: URL
    /// Tendedero's hidden folder in Application Support. Copied images are
    /// always saved here, because they can be private. Screenshots went here
    /// too before a folder could be chosen, and still do for those who had it.
    let privateFolder: URL
    private let defaults: UserDefaults
    private let read: (String) -> Any?
    private let write: (String, Any?) -> Void
    private let fm: FileManager

    private let savedKey = "inboxSavedSettings"
    private let folderKey = "inboxFolder"
    private let appliedKey = "inboxAppliedFolder"

    init(defaultFolder: URL, privateFolder: URL? = nil, defaults: UserDefaults,
         fileManager: FileManager = .default,
         read: @escaping (String) -> Any?, write: @escaping (String, Any?) -> Void) {
        self.defaultFolder = defaultFolder.standardizedFileURL
        self.privateFolder = (privateFolder ?? defaultFolder).standardizedFileURL
        self.defaults = defaults
        self.fm = fileManager
        self.read = read
        self.write = write
    }

    var isEnabled: Bool {
        get { defaults.bool(forKey: "inboxEnabled") }
        set { defaults.set(newValue, forKey: "inboxEnabled") }
    }

    var wasOffered: Bool {
        get { defaults.bool(forKey: "inboxOffered") }
        set { defaults.set(newValue, forKey: "inboxOffered") }
    }

    /// Decided once, on the first launch of a version that lets you choose.
    /// Someone who already used Tendedero keeps the hidden folder, so nothing
    /// moves under them; a new install starts in Pictures, where Preview can
    /// save over a screenshot. Written down for new installs too: copying an
    /// image creates the hidden folder, which must not count as an old install
    /// on the next launch.
    func settle() {
        guard defaults.string(forKey: folderKey) == nil else { return }
        let upgrading = defaults.object(forKey: "inboxOffered") != nil || fm.fileExists(atPath: privateFolder.path)
        defaults.set((upgrading ? privateFolder : defaultFolder).path, forKey: folderKey)
    }

    var folder: URL {
        defaults.string(forKey: folderKey).map { URL(fileURLWithPath: $0, isDirectory: true) } ?? defaultFolder
    }

    /// A folder you chose, whose files stay when they leave the line. Nil for
    /// Tendedero's own folders.
    var customFolder: URL? { isOwn(folder) ? nil : folder }

    /// Whether a file sits right in the folder you chose for screenshots.
    func isInCustomFolder(_ url: URL) -> Bool {
        guard let custom = customFolder else { return false }
        return Self.resolved(url.deletingLastPathComponent()) == Self.resolved(custom)
    }

    /// Whether this is one of Tendedero's own folders.
    func isOwn(_ url: URL) -> Bool {
        [defaultFolder, privateFolder].contains { Self.resolved($0) == Self.resolved(url) }
    }

    private static func resolved(_ url: URL) -> String {
        url.resolvingSymlinksInPath().standardizedFileURL.path
    }

    /// The macOS screenshot settings Tendedero changes, each with the key its
    /// original value is saved under and the value Tendedero writes there.
    /// macOS 26 and earlier read "location" and "target"; macOS 27 reads the
    /// split keys; all are written.
    private enum Written { case folder, file, noThumbnail }
    private static let settings: [(pref: String, saved: String, written: Written)] = [
        ("location", "location", .folder),
        ("location-screenshot", "locationScreenshot", .folder),
        ("location-screenrecording", "locationRecording", .folder),
        ("target", "target", .file),
        ("target-screenshot", "targetScreenshot", .file),
        ("target-screenrecording", "targetRecording", .file),
        ("show-thumbnail", "thumbnail", .noThumbnail),
    ]

    /// The folder last applied. Settings saved by an older release have no
    /// applied-folder key; it applied the hidden folder.
    private var appliedFolder: String {
        defaults.string(forKey: appliedKey) ?? privateFolder.path
    }

    /// Whether a setting still holds what Tendedero wrote: then it is Tendedero's
    /// to put back, and never the user's own. A setting changed since, from the
    /// Options of Cmd+Shift+5 or with defaults, is the user's and left alone.
    private func holdsWhatWeWrote(_ value: Any?, _ written: Written) -> Bool {
        switch written {
        case .folder:
            guard let path = value as? String else { return false }
            let url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath, isDirectory: true)
            return url.standardizedFileURL.path == URL(fileURLWithPath: appliedFolder).standardizedFileURL.path || isOwn(url)
        case .file: return value as? String == "file"
        case .noThumbnail: return value as? Bool == false
        }
    }

    func selectFolder(_ url: URL?) throws {
        let chosen = url?.standardizedFileURL
        let destination = chosen ?? defaultFolder
        // A custom folder inside one of Tendedero's own cannot promise retention.
        if !isOwn(destination), isTemporaryFile(destination, resolving: true) {
            throw CocoaError(.fileWriteInvalidFileName)
        }
        try prepare(destination)
        if isEnabled { try apply(to: destination) }
        defaults.set(destination.path, forKey: folderKey)
    }

    private func prepare(_ destination: URL) throws {
        guard destination.isFileURL else { throw CocoaError(.fileWriteUnsupportedScheme) }
        try fm.createDirectory(at: destination, withIntermediateDirectories: true)
        guard fm.isWritableFile(atPath: destination.path) else {
            throw CocoaError(.fileWriteNoPermission)
        }
    }

    func apply() throws { try apply(to: folder) }

    private func apply(to destination: URL) throws {
        // Validate before changing any preferences or the saved original values.
        try prepare(destination)
        // Setting by setting: what still holds Tendedero's value keeps the
        // original saved before; anything else is the user's and is saved now.
        // A folder of Tendedero's is never taken for the user's own, even with
        // nothing saved, after a crash for example. "file" and no thumbnail are
        // only Tendedero's while something was applied: they are also settings
        // people choose for themselves.
        let earlier = defaults.dictionary(forKey: savedKey)
        var saved: [String: Any] = [:]
        for setting in Self.settings {
            let current = read(setting.pref)
            let ours = setting.written == .folder || earlier != nil ? holdsWhatWeWrote(current, setting.written) : false
            if ours {
                if let original = earlier?[setting.saved] { saved[setting.saved] = original }
            } else if let current {
                saved[setting.saved] = current
            }
        }
        defaults.set(saved, forKey: savedKey)
        defaults.set(destination.path, forKey: appliedKey)
        for setting in Self.settings {
            switch setting.written {
            case .folder: write(setting.pref, destination.path)
            case .file: write(setting.pref, "file")
            case .noThumbnail: write(setting.pref, false)
            }
        }
    }

    func restore() {
        guard let saved = defaults.dictionary(forKey: savedKey) else { return }
        // Only what still holds Tendedero's value goes back: a destination
        // changed outside the app while it ran stays as the user left it.
        for setting in Self.settings where holdsWhatWeWrote(read(setting.pref), setting.written) {
            write(setting.pref, saved[setting.saved])
        }
        defaults.removeObject(forKey: savedKey)
        defaults.removeObject(forKey: appliedKey)
    }

    /// Inside one of Tendedero's own folders, whichever is chosen now: a
    /// screenshot taken before a switch still goes to the Trash. Asked each
    /// time a card is drawn, so it compares paths as written; `resolving`
    /// follows symbolic links, for a folder being chosen.
    func isTemporaryFile(_ url: URL, resolving: Bool = false) -> Bool {
        let path = resolving ? Self.resolved(url) : url.standardizedFileURL.path
        return ownPrefixes.contains { path.hasPrefix($0) }
    }

    /// Tendedero's own folders, as written and with links followed, worked
    /// out once.
    private lazy var ownPrefixes: [String] = [defaultFolder, privateFolder]
        .flatMap { [Self.resolved($0), $0.standardizedFileURL.path] }
        .map { $0 + "/" }
}

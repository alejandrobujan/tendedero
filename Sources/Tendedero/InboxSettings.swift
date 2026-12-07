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

    /// Whether this is one of Tendedero's own folders.
    func isOwn(_ url: URL) -> Bool {
        [defaultFolder, privateFolder].contains { Self.resolved($0) == Self.resolved(url) }
    }

    private static func resolved(_ url: URL) -> String {
        url.resolvingSymlinksInPath().standardizedFileURL.path
    }

    /// Track the last applied folder separately: switching destinations must
    /// not mistake the old destination for the user's original settings.
    private var isApplied: Bool {
        guard defaults.dictionary(forKey: savedKey) != nil else { return false }
        // Settings saved by an older release have no applied-folder key.
        let applied = defaults.string(forKey: appliedKey) ?? privateFolder.path
        let locations = ["location", "location-screenshot", "location-screenrecording"].compactMap { read($0) as? String }
        // Any destination can change outside the app, depending on macOS version
        // and whether the user changes it through Options or defaults.
        return !locations.isEmpty && locations.allSatisfy {
            URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath).standardizedFileURL
                == URL(fileURLWithPath: applied).standardizedFileURL
        }
    }

    func selectFolder(_ url: URL?) throws {
        let chosen = url?.standardizedFileURL
        let destination = chosen ?? defaultFolder
        // A custom folder inside one of Tendedero's own cannot promise retention.
        if !isOwn(destination), isTemporaryFile(destination) {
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
        var saved = defaults.dictionary(forKey: savedKey) ?? [:]
        if !isApplied {
            saved = [:]
            saved["location"] = read("location") as? String
            saved["locationScreenshot"] = read("location-screenshot") as? String
            saved["thumbnail"] = read("show-thumbnail") as? Bool
        }
        // Preserve the migration behavior for settings saved by older releases.
        if saved["recordingSaved"] == nil {
            saved["locationRecording"] = read("location-screenrecording") as? String
            saved["recordingSaved"] = true
        }
        if saved["targetSaved"] == nil {
            saved["target"] = read("target") as? String
            saved["targetScreenshot"] = read("target-screenshot") as? String
            saved["targetRecording"] = read("target-screenrecording") as? String
            saved["targetSaved"] = true
        }
        defaults.set(saved, forKey: savedKey)
        defaults.set(destination.path, forKey: appliedKey)
        // Both legacy and split keys are written, as in the original inbox.
        write("location", destination.path)
        write("location-screenshot", destination.path)
        write("location-screenrecording", destination.path)
        write("target", "file")
        write("target-screenshot", "file")
        write("target-screenrecording", "file")
        write("show-thumbnail", false)
    }

    func restore() {
        // Do not overwrite a destination changed by the user outside the app.
        guard isApplied else { return }
        let saved = defaults.dictionary(forKey: savedKey) ?? [:]
        write("location", saved["location"])
        write("location-screenshot", saved["locationScreenshot"])
        write("location-screenrecording", saved["locationRecording"])
        write("target", saved["target"])
        write("target-screenshot", saved["targetScreenshot"])
        write("target-screenrecording", saved["targetRecording"])
        write("show-thumbnail", saved["thumbnail"])
        defaults.removeObject(forKey: savedKey)
        defaults.removeObject(forKey: appliedKey)
    }

    /// Inside one of Tendedero's own folders, whichever is chosen now: a
    /// screenshot taken before a switch still goes to the Trash.
    func isTemporaryFile(_ url: URL) -> Bool {
        let path = Self.resolved(url)
        return [defaultFolder, privateFolder].contains { path.hasPrefix(Self.resolved($0) + "/") }
    }
}

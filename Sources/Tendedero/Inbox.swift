import Foundation

/// Inbox mode: Tendedero takes over where screenshots go.
///
/// It changes the macOS screenshot settings in the Options menu of
/// Cmd+Shift+5: the floating thumbnail is turned off, so the file is written
/// at once instead of five seconds later, and captures are saved as files in
/// the chosen folder, so the Desktop only gets what you keep. Saving to the
/// clipboard or Preview would leave nothing to hang, and a click on the line
/// copies anyway. Screen recordings go there too, and hang on the line like
/// screenshots.
///
/// The folder is Pictures/Tendedero unless you choose another, or unless you
/// used Tendedero before you could choose: then it stays the hidden folder in
/// Application Support. A screenshot you take off the line goes to the Trash
/// from either. In a folder you chose, a full line leaves the file there.
///
/// The previous values are saved first and put back when the mode is turned
/// off or the app quits, so macOS is never left pointing at a folder nobody
/// is watching.
enum Inbox {
    static let defaultFolder: URL = FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Tendedero", isDirectory: true)

    static let privateFolder: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("Tendedero/Screenshots", isDirectory: true)
    }()

    private static let domain = "com.apple.screencapture" as CFString
    private static let settings = InboxSettings(
        defaultFolder: defaultFolder, privateFolder: privateFolder, defaults: .standard,
        read: { CFPreferencesCopyAppValue($0 as CFString, domain) },
        write: { key, value in
            // Through cfprefsd, so the screenshot service sees it at once. A
            // nil value removes the key and returns it to the macOS default.
            CFPreferencesSetAppValue(key as CFString, value as CFPropertyList?, domain)
            CFPreferencesAppSynchronize(domain)
        })

    static var folder: URL { settings.folder }
    static var customFolder: URL? { settings.customFolder }

    static var isEnabled: Bool {
        get { settings.isEnabled }
        set { settings.isEnabled = newValue }
    }

    static var wasOffered: Bool {
        get { settings.wasOffered }
        set { settings.wasOffered = newValue }
    }

    static func settle() { settings.settle() }
    static func apply() throws { try settings.apply() }
    static func restore() { settings.restore() }
    static func selectFolder(_ url: URL?) throws { try settings.selectFolder(url) }

    /// In one of Tendedero's own folders, whichever is chosen now: a
    /// screenshot taken before a switch still goes to the Trash.
    static func isTemporaryFile(_ url: URL) -> Bool { settings.isTemporaryFile(url) }

    /// Right in the folder you chose for screenshots.
    static func isInCustomFolder(_ url: URL) -> Bool { settings.isInCustomFolder(url) }
}

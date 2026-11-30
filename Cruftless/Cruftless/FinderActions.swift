import AppKit
import CruftlessCore

/// Shows a folder in Finder or copies its path; Finder does the listing, never this process.
@MainActor
enum FinderActions {
    /// Selects the item in Finder, or its nearest existing folder when the item is gone.
    static func reveal(_ url: URL) {
        guard let target = RevealTarget.resolve(url) else {
            NSSound.beep()
            return
        }
        NSWorkspace.shared.activateFileViewerSelecting([target])
    }

    /// Puts the absolute path on the pasteboard and reports whether it landed.
    @discardableResult
    static func copyPath(_ url: URL) -> Bool {
        NSPasteboard.general.clearContents()
        return NSPasteboard.general.setString(RevealTarget.copyablePath(url), forType: .string)
    }

    /// The path as shown on screen, with the home folder abbreviated to `~`.
    static func displayPath(_ url: URL) -> String {
        (RevealTarget.copyablePath(url) as NSString).abbreviatingWithTildeInPath
    }
}

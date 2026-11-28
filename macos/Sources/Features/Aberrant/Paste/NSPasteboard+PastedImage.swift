import AberrantUI
import AppKit
import GhosttyKit

extension NSPasteboard {
    /// The text a paste inserts for an image-only clipboard: the escaped path of the image saved as a PNG.
    /// Other reads, such as OSC 52, get nil so that reading the clipboard never writes a file.
    func aberrantPastedImage(forMime mime: String, request: ghostty_clipboard_request_e) -> Data? {
        guard request == GHOSTTY_CLIPBOARD_REQUEST_PASTE, mime == "text/plain",
              let file = PastedImage.save(from: self) else { return nil }
        return Data(Ghostty.Shell.escape(file.path).utf8)
    }
}

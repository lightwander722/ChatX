import AppKit

let pasteboard = NSPasteboard(name: NSPasteboard.Name("ChatX.ClipboardPasteSmoke"))
pasteboard.clearContents()
pasteboard.setString("  sk-chatx-paste-check-123  \n", forType: .string)
guard ClipboardKeyPaste.read(from: pasteboard) == "sk-chatx-paste-check-123" else {
    fputs("Clipboard text was not read and trimmed correctly.\n", stderr)
    exit(1)
}
print("Clipboard paste smoke check passed.")

import AppKit

enum ClipboardKeyPaste {
    static func read(from pasteboard: NSPasteboard = .general) -> String? {
        let text = pasteboard.string(forType: .string)
            ?? (pasteboard.readObjects(forClasses: [NSString.self])?.first as? String)
        guard let text else { return nil }
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? nil : cleaned
    }
}

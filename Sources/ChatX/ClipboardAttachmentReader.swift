import AppKit
import UniformTypeIdentifiers

struct ClipboardAttachmentResult {
    var fileURLs: [URL] = []
    var images: [String] = []
}

enum ClipboardAttachmentReader {
    private static let maxImageBytes = 20_000_000
    private static let maxTextBytes = 28_000_000

    static func read(from pasteboard: NSPasteboard = .general) -> ClipboardAttachmentResult? {
        let fileURLs = (pasteboard.readObjects(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]
        ) as? [URL] ?? [])
            .filter { $0.isFileURL && !$0.hasDirectoryPath }
            .map(\.standardizedFileURL)

        // A copied Finder file may also publish a preview image and a filename.
        // The path-backed file is the authoritative clipboard payload.
        if !fileURLs.isEmpty {
            var unique = [URL]()
            for url in fileURLs where !unique.contains(url) { unique.append(url) }
            return ClipboardAttachmentResult(fileURLs: unique)
        }

        if let image = imageData(from: pasteboard) {
            return ClipboardAttachmentResult(images: [image])
        }

        if let text = pasteboard.string(forType: .string), let image = imageDataURI(from: text) {
            return ClipboardAttachmentResult(images: [image])
        }

        return nil
    }

    private static func imageData(from pasteboard: NSPasteboard) -> String? {
        for type in [UTType.png, .jpeg, .tiff, .heic] {
            guard let data = pasteboard.data(forType: NSPasteboard.PasteboardType(type.identifier)),
                  let image = normalizedPNG(from: data) else { continue }
            return image
        }

        guard let images = pasteboard.readObjects(forClasses: [NSImage.self], options: nil) as? [NSImage],
              let image = images.first else { return nil }
        return normalizedPNG(from: image)
    }

    private static func normalizedPNG(from data: Data) -> String? {
        guard data.count <= maxImageBytes, let image = NSImage(data: data) else { return nil }
        return normalizedPNG(from: image)
    }

    private static func normalizedPNG(from image: NSImage) -> String? {
        guard let tiff = image.tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiff),
              let png = bitmap.representation(using: .png, properties: [:]),
              png.count <= maxImageBytes else { return nil }
        return "data:image/png;base64,\(png.base64EncodedString())"
    }

    private static func imageDataURI(from text: String) -> String? {
        guard text.utf8.count <= maxTextBytes else { return nil }
        let encoded: String
        if let comma = text.firstIndex(of: ","),
           text[..<comma].range(
               of: #"^data:image/(png|jpeg|webp|gif|heic);base64$"#,
               options: .regularExpression
           ) != nil {
            encoded = String(text[text.index(after: comma)...]).filter { !$0.isWhitespace }
        } else {
            let candidate = text.filter { !$0.isWhitespace }
            guard candidate.count >= 1024,
                  candidate.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "+" || $0 == "/" || $0 == "=" ) }) else { return nil }
            encoded = candidate
        }

        guard let data = Data(base64Encoded: encoded) else { return nil }
        return normalizedPNG(from: data)
    }
}

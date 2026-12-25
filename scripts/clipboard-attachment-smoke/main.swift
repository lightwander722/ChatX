import AppKit

@main
struct ClipboardAttachmentSmoke {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)

        do {
            let png = try makePNG()
            try checkFileURLPaste()
            try checkImagePaste(png)
            try checkImageDataURIPaste(png)
            try checkImagePreviewDecode(png)
            try checkFileImagePreview(png)
            try checkPlainTextPaste()
            try checkTextViewInterception()
            print("Clipboard attachment smoke checks passed.")
            exit(0)
        } catch {
            fputs("Clipboard attachment smoke failed: \(error)\n", stderr)
            exit(1)
        }
    }

    private static func checkFileURLPaste() throws {
        let pasteboard = NSPasteboard.withUniqueName()
        pasteboard.clearContents()
        let item = NSPasteboardItem()
        item.setString("file:///tmp/chatx-paste-test.txt", forType: .fileURL)
        item.setString("chatx-paste-test.txt", forType: .string)
        pasteboard.writeObjects([item])

        guard let result = ClipboardAttachmentReader.read(from: pasteboard),
              result.fileURLs == [URL(fileURLWithPath: "/tmp/chatx-paste-test.txt").standardizedFileURL],
              result.images.isEmpty else { throw Failure("file URL was not preferred over filename text") }
    }

    private static func checkImagePaste(_ data: Data) throws {
        let pasteboard = NSPasteboard.withUniqueName()
        pasteboard.clearContents()
        pasteboard.setData(data, forType: .png)

        guard let result = ClipboardAttachmentReader.read(from: pasteboard),
              result.fileURLs.isEmpty,
              result.images.count == 1,
              result.images[0].hasPrefix("data:image/png;base64,") else { throw Failure("PNG clipboard data was not converted to an image attachment") }
    }

    private static func checkImageDataURIPaste(_ data: Data) throws {
        let pasteboard = NSPasteboard.withUniqueName()
        pasteboard.clearContents()
        pasteboard.setString("data:image/png;base64,\(data.base64EncodedString())", forType: .string)

        guard let result = ClipboardAttachmentReader.read(from: pasteboard), result.images.count == 1 else {
            throw Failure("image data URI was not converted to an image attachment")
        }
    }

    private static func checkImagePreviewDecode(_ data: Data) throws {
        let source = "data:image/png;base64,\(data.base64EncodedString())"
        guard let info = ComposerImageAttachmentInfo.decode(source),
              info.pixelWidth == 32,
              info.pixelHeight == 32,
              info.byteCount == data.count else {
            throw Failure("image preview metadata could not decode the image data URI")
        }
    }

    private static func checkFileImagePreview(_ data: Data) throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("chatx-preview-test.png")
        try data.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        guard let source = ComposerImageAttachmentInfo.source(for: url),
              let info = ComposerImageAttachmentInfo.decode(source),
              info.pixelWidth == 32,
              info.pixelHeight == 32 else {
            throw Failure("local image file could not be converted for preview")
        }
    }

    private static func checkPlainTextPaste() throws {
        let pasteboard = NSPasteboard.withUniqueName()
        pasteboard.clearContents()
        pasteboard.setString("普通文本应保留在输入框", forType: .string)
        guard ClipboardAttachmentReader.read(from: pasteboard) == nil else { throw Failure("plain text was mistaken for an attachment") }
    }

    private static func checkTextViewInterception() throws {
        let textView = ComposerNSTextView(frame: NSRect(x: 0, y: 0, width: 300, height: 100))
        var intercepted = false
        textView.onPasteAttachments = { intercepted = true; return true }
        textView.paste(nil)
        guard intercepted else { throw Failure("NSTextView paste did not invoke attachment interception") }
    }

    private static func makePNG() throws -> Data {
        guard let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: 32,
            pixelsHigh: 32,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bitmapFormat: [],
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else { throw Failure("could not create test bitmap") }
        guard let bytes = bitmap.bitmapData else { throw Failure("no bitmap storage") }
        for y in 0..<32 {
            for x in 0..<32 {
                let i = y * bitmap.bytesPerRow + x * 4
                bytes[i] = UInt8(x * 8)
                bytes[i + 1] = UInt8(y * 8)
                bytes[i + 2] = 102
                bytes[i + 3] = 255
            }
        }
        guard let data = bitmap.representation(using: .png, properties: [:]) else { throw Failure("could not encode test PNG") }
        return data
    }

    private struct Failure: Error, CustomStringConvertible {
        let description: String
        init(_ description: String) { self.description = description }
    }
}

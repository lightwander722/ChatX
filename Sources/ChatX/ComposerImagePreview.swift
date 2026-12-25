import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct ComposerImagePreviewItem: Identifiable {
    let id = UUID()
    let source: String
}

struct ComposerImageAttachment: Identifiable {
    let id: String
    let source: String
    let fileURL: URL?

    init(source: String) {
        self.id = "inline-\(source.hashValue)"
        self.source = source
        self.fileURL = nil
    }

    init?(fileURL: URL) {
        guard let source = ComposerImageAttachmentInfo.source(for: fileURL) else { return nil }
        self.id = "file-\(fileURL.standardizedFileURL.path)"
        self.source = source
        self.fileURL = fileURL.standardizedFileURL
    }
}

struct ComposerImageAttachmentInfo {
    let image: NSImage
    let data: Data
    let mimeType: String
    let pixelWidth: Int
    let pixelHeight: Int

    var fileType: String {
        mimeType
            .split(separator: "/")
            .last
            .map(String.init)
            .map { $0.uppercased() } ?? "IMAGE"
    }

    var byteCount: Int { data.count }

    var summary: String {
        "\(fileType) · \(pixelWidth) × \(pixelHeight) · \(Self.byteDescription(byteCount))"
    }

    static func decode(_ source: String) -> ComposerImageAttachmentInfo? {
        guard let comma = source.firstIndex(of: ","),
              source[..<comma].hasPrefix("data:image/"),
              source[..<comma].contains(";base64") else { return nil }

        let header = String(source[..<comma])
        let mimeType = header
            .dropFirst("data:".count)
            .split(separator: ";")
            .first
            .map(String.init) ?? "image/png"
        let encoded = source[source.index(after: comma)...].filter { !$0.isWhitespace }
        guard let data = Data(base64Encoded: String(encoded)),
              let image = NSImage(data: data) else { return nil }

        let bitmap = image.representations.first
        return ComposerImageAttachmentInfo(
            image: image,
            data: data,
            mimeType: mimeType,
            pixelWidth: bitmap?.pixelsWide ?? Int(image.size.width),
            pixelHeight: bitmap?.pixelsHigh ?? Int(image.size.height)
        )
    }

    static func source(for url: URL) -> String? {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        guard let type = UTType(filenameExtension: url.pathExtension), type.conforms(to: .image),
              let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
              values.isRegularFile == true, let size = values.fileSize, size > 0, size <= 20_000_000,
              let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: 20_000_001), data.count == size,
              NSImage(data: data) != nil else { return nil }
        let mimeType = UTType(filenameExtension: url.pathExtension)?.preferredMIMEType ?? "image/png"
        return "data:\(mimeType);base64,\(data.base64EncodedString())"
    }

    static func byteDescription(_ bytes: Int) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
    }
}

struct ComposerImageAttachmentStrip: View {
    let attachments: [ComposerImageAttachment]
    let onSelect: (String) -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 7) {
                ForEach(attachments) { attachment in
                    ComposerImageThumbnail(source: attachment.source) { onSelect(attachment.source) }
                }
            }
        }
        .frame(height: 72)
    }
}

private struct ComposerImageThumbnail: View {
    let source: String
    let onSelect: () -> Void
    @State private var hovering = false

    private var info: ComposerImageAttachmentInfo? { ComposerImageAttachmentInfo.decode(source) }

    var body: some View {
        Button(action: onSelect) {
            ZStack(alignment: .bottomLeading) {
                if let info {
                    Image(nsImage: info.image)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 72, height: 64)
                        .clipped()
                } else {
                    Image(systemName: "photo.badge.exclamationmark")
                        .font(.system(size: 20))
                        .foregroundStyle(.secondary)
                        .frame(width: 72, height: 64)
                }

                if hovering, let info {
                    Text(info.summary)
                        .font(.system(size: 9, weight: .medium))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 3)
                        .frame(maxWidth: 72, alignment: .leading)
                        .background(.black.opacity(0.72))
                }
            }
            .background(Color.primary.opacity(0.06))
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.primary.opacity(0.14), lineWidth: 1))
        }
        .buttonStyle(.plain)
        .contentShape(RoundedRectangle(cornerRadius: 8))
        .onHover { hovering = $0 }
        .help(info?.summary ?? "查看图片")
        .accessibilityLabel(info.map { "图片，\($0.summary)" } ?? "图片附件")
    }
}

struct ComposerImagePreviewSheet: View {
    let source: String
    @Environment(\.dismiss) private var dismiss

    private var info: ComposerImageAttachmentInfo? { ComposerImageAttachmentInfo.decode(source) }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "photo")
                    .foregroundStyle(Color.accentColor)
                Text("图片预览")
                    .font(.system(size: 16, weight: .semibold))
                Spacer()
                Button { dismiss() } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
                .help("关闭")
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)

            Divider()

            if let info {
                ZStack {
                    Color(nsColor: .controlBackgroundColor).opacity(0.45)
                    ScrollView([.horizontal, .vertical]) {
                        Image(nsImage: info.image)
                            .resizable()
                            .scaledToFit()
                            .frame(maxWidth: 760, maxHeight: 560)
                            .padding(24)
                    }
                }

                HStack(spacing: 12) {
                    Label(info.fileType, systemImage: "doc.richtext")
                    Text("\(info.pixelWidth) × \(info.pixelHeight)")
                    Text(ComposerImageAttachmentInfo.byteDescription(info.byteCount))
                    Spacer()
                    Button { copy(info.image) } label: {
                        Label("复制", systemImage: "doc.on.doc")
                    }
                    Button { save(info.image) } label: {
                        Label("保存", systemImage: "square.and.arrow.down")
                    }
                }
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 18)
                .padding(.vertical, 12)
            } else {
                ContentUnavailableView("无法预览图片", systemImage: "photo.badge.exclamationmark")
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .frame(minWidth: 620, minHeight: 480)
    }

    private func copy(_ image: NSImage) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([image])
    }

    private func save(_ image: NSImage) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = "ChatX-图片.png"
        guard panel.runModal() == .OK, let url = panel.url,
              let tiff = image.tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiff),
              let data = bitmap.representation(using: .png, properties: [:]) else { return }
        try? data.write(to: url)
    }
}

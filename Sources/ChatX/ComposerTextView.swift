import SwiftUI
import AppKit

struct ComposerTextView: NSViewRepresentable {
    @Binding var text: String
    @Binding var isFocused: Bool
    let onPasteAttachments: () -> Bool
    let onSubmit: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> HostView {
        let textView = ComposerNSTextView(frame: .zero)
        let host = HostView(textView: textView)
        textView.delegate = context.coordinator
        textView.onPasteAttachments = onPasteAttachments
        textView.onSubmit = onSubmit
        textView.font = .systemFont(ofSize: 14)
        textView.textColor = .labelColor
        textView.backgroundColor = .clear
        textView.drawsBackground = false
        textView.isRichText = false
        textView.importsGraphics = false
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainerInset = NSSize(width: 0, height: 0)
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.lineFragmentPadding = 0
        textView.string = text

        host.addSubview(textView)
        textView.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            textView.leadingAnchor.constraint(equalTo: host.leadingAnchor),
            textView.trailingAnchor.constraint(equalTo: host.trailingAnchor),
            textView.topAnchor.constraint(equalTo: host.topAnchor),
            textView.bottomAnchor.constraint(equalTo: host.bottomAnchor)
        ])
        return host
    }

    func updateNSView(_ host: HostView, context: Context) {
        let textView = host.textView
        context.coordinator.parent = self
        textView.onPasteAttachments = onPasteAttachments
        textView.onSubmit = onSubmit
        if !textView.hasMarkedText(), textView.string != text { textView.string = text }
        if isFocused, textView.window?.firstResponder !== textView {
            textView.window?.makeFirstResponder(textView)
        }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: ComposerTextView

        init(_ parent: ComposerTextView) { self.parent = parent }

        func textDidBeginEditing(_ notification: Notification) {
            parent.isFocused = true
        }

        func textDidEndEditing(_ notification: Notification) {
            parent.isFocused = false
        }

        func textDidChange(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView else { return }
            parent.text = textView.string
            (textView.superview as? HostView)?.invalidateIntrinsicContentSize()
        }
    }

    final class HostView: NSView {
        let textView: ComposerNSTextView

        init(textView: ComposerNSTextView) {
            self.textView = textView
            super.init(frame: .zero)
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
        override var isFlipped: Bool { true }

        override var intrinsicContentSize: NSSize {
            let usedHeight = textView.layoutManager.flatMap { layoutManager in
                textView.textContainer.map { layoutManager.usedRect(for: $0).height }
            } ?? 22
            return NSSize(width: NSView.noIntrinsicMetric, height: min(190, max(22, ceil(usedHeight))))
        }
    }
}

final class ComposerNSTextView: NSTextView {
    var onPasteAttachments: (() -> Bool)?
    var onSubmit: (() -> Void)?

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard string.isEmpty else { return }
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font ?? .systemFont(ofSize: 14),
            .foregroundColor: NSColor.secondaryLabelColor
        ]
        ("向 ChatX 发送消息…" as NSString).draw(at: NSPoint(x: 0, y: 0), withAttributes: attributes)
    }

    override func paste(_ sender: Any?) {
        if onPasteAttachments?() == true { return }
        super.paste(sender)
    }

    override func keyDown(with event: NSEvent) {
        if !hasMarkedText(), (event.keyCode == 36 || event.keyCode == 76) && !event.modifierFlags.contains(.shift) {
            onSubmit?()
            return
        }
        super.keyDown(with: event)
    }
}

import SwiftUI

struct ImageComposer: View {
    @EnvironmentObject private var store: LocalStore
    @Environment(\.dismiss) private var dismiss
    @State private var prompt = ""
    @State private var selectedProviderID = ""
    @State private var result: NSImage?
    @State private var isGenerating = false
    @State private var error = ""
    @State private var progress = ""
    private var provider: Provider? { store.enabledProvider(selectedProviderID) }
    private var imageModels: [ModelInfo] { imageModels(for: selectedProviderID) }
    private func imageModels(for providerID: String) -> [ModelInfo] {
        guard let models = store.enabledProvider(providerID)?.models else { return [] }
        let supported = models.filter { $0.image == true }
        return supported.isEmpty ? models : supported
    }
    private let sizes = ["1024x1024", "1536x1024", "1024x1536"]
    var body: some View {
        VStack(spacing: 0) {
            HStack { Image(systemName: "photo.badge.plus").foregroundStyle(Color.accentColor); Text("图片生成").font(.system(size: 16, weight: .semibold)); Spacer(); Button { dismiss() } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary) }.buttonStyle(.plain) }.padding(.horizontal, 20).padding(.vertical, 15)
            Divider()
            ScrollView {
                VStack(spacing: 16) {
                    if let result {
                        Image(nsImage: result).resizable().scaledToFit().frame(maxHeight: 380).clipShape(RoundedRectangle(cornerRadius: 12)).overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.primary.opacity(0.08)))
                        HStack { Button { NSPasteboard.general.clearContents(); NSPasteboard.general.writeObjects([result]) } label: { Label("复制图片", systemImage: "doc.on.doc") }; Button { save(result) } label: { Label("保存图片…", systemImage: "square.and.arrow.down") }; Spacer(); Button("重新生成") { generate() }.buttonStyle(.borderedProminent).disabled(isGenerating) }
                    } else {
                        ContentUnavailableView("描述你想生成的图片", systemImage: "sparkles.rectangle.stack", description: Text("选择支持图片生成的渠道和模型，ChatX 会显示生成结果。" )).padding(.top, 34)
                    }
                }.padding(20)
            }
            VStack(spacing: 10) {
                TextEditor(text: $prompt).font(.system(size: 13)).scrollContentBackground(.hidden).frame(height: 84).padding(8).background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 11)).overlay(RoundedRectangle(cornerRadius: 11).stroke(Color.primary.opacity(0.08)))
                HStack(spacing: 9) {
                    Picker("渠道", selection: $selectedProviderID) { Text("选择渠道").tag(""); ForEach(store.providers.filter(\.enabled)) { p in Text(p.name).tag(p.id) } }.frame(maxWidth: 185)
                    Picker("模型", selection: $store.imageSettings.model) {
                        Text(imageModels.isEmpty ? "先同步模型" : "选择模型").tag("")
                        ForEach(imageModels) { item in Text(item.displayName).tag(item.id) }
                    }.frame(maxWidth: 210).disabled(imageModels.isEmpty)
                    Picker("尺寸", selection: $store.imageSettings.size) { ForEach(sizes, id: \.self) { Text($0).tag($0) } }.frame(width: 126)
                    Spacer()
                    Button { generate() } label: { HStack(spacing: 6) { if isGenerating { ProgressView().controlSize(.small) }; Text(isGenerating ? "生成中…" : "生成图片"); Image(systemName: "arrow.up") }.font(.system(size: 12, weight: .medium)).padding(.horizontal, 13).padding(.vertical, 8) }.buttonStyle(.borderedProminent).disabled(isGenerating || prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                if provider != nil && !imageModels.isEmpty && !imageModels.contains(where: { $0.image == true }) {
                    Text("该渠道未提供图片能力标记，暂显示全部已同步模型。")
                        .font(.system(size: 10)).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
                }
                if !error.isEmpty { Text(error).font(.system(size: 11)).foregroundStyle(.red).frame(maxWidth: .infinity, alignment: .leading) }
                if !progress.isEmpty { Text(progress).font(.system(size: 10)).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading) }
            }.padding(.horizontal, 18).padding(.vertical, 14).background(Color(nsColor: .controlBackgroundColor).opacity(0.45))
        }.background(Color(nsColor: .windowBackgroundColor))
            .onAppear {
                let savedProviderID = store.imageSettings.providerID ?? store.selectedProviderID
                selectedProviderID = savedProviderID
                let models = imageModels(for: savedProviderID)
                if !models.contains(where: { $0.id == store.imageSettings.model }) {
                    store.imageSettings.model = models.first?.id ?? ""
                }
            }
            .onChange(of: selectedProviderID) { _, value in
                store.imageSettings.providerID = value
                let models = imageModels(for: value)
                if !models.contains(where: { $0.id == store.imageSettings.model }) {
                    store.imageSettings.model = models.first?.id ?? ""
                }
            }
    }
    private func generate() {
        guard let provider, !store.apiKey(for: provider).isEmpty else { error = "选择已配置 API Key 的渠道。"; return }
        guard imageModels.contains(where: { $0.id == store.imageSettings.model }) else { error = "请先同步该渠道模型并选择一个图片模型。"; return }
        let text = prompt.trimmingCharacters(in: .whitespacesAndNewlines); guard !text.isEmpty else { return }
        isGenerating = true; error = ""; result = nil; progress = "正在请求 \(provider.name) · \(store.imageSettings.model)…"
        let key = store.apiKey(for: provider), model = store.imageSettings.model, size = store.imageSettings.size
        Task {
            do { let data = try await AIClient.generateImage(provider: provider, key: key, model: model, prompt: text, size: size); result = NSImage(data: data); progress = result == nil ? "接口成功但图片无法解码" : "生成完成" }
            catch { self.error = error.localizedDescription; progress = "" }
            isGenerating = false
        }
    }
    private func save(_ image: NSImage) {
        let panel = NSSavePanel(); panel.allowedContentTypes = [.png]; panel.nameFieldStringValue = "ChatX-生成图片.png"
        if panel.runModal() == .OK, let url = panel.url, let tiff = image.tiffRepresentation, let bitmap = NSBitmapImageRep(data: tiff), let data = bitmap.representation(using: .png, properties: [:]) { do { try data.write(to: url, options: .atomic) } catch { self.error = error.localizedDescription } }
    }
}

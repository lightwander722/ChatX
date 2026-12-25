import SwiftUI
import UniformTypeIdentifiers
import PDFKit

struct ContentView: View {
    @EnvironmentObject private var store: LocalStore
    @State private var activeID: UUID?
    @State private var draft = ""
    @State private var searchText = ""
    @State private var searchMode: SearchMode = .off
    @State private var sending = false
    @State private var working = false
    @State private var status = ""
    @State private var promptPicker = false
    @State private var showImageComposer = false
    @State private var attachURLs: [URL] = []
    @State private var pastedImages: [String] = []
    @State private var selectedImagePreview: ComposerImagePreviewItem?
    @State private var task: Task<Void, Never>?
    @State private var preview: CodePreview?
    @State private var editing: ChatMessage?
    @State private var generation: (conversation: UUID, answer: UUID)?
    @State private var composerFocused = false
    @State private var temporaryDraft = false
    @State private var convertingID: UUID?
    @State private var generatingProviderID: String?

    private var provider: Provider? { store.enabledProvider(store.selectedProviderID) }
    private var model: ModelInfo? { provider?.models.first(where: { $0.id == store.selectedModelID }) }
    private var activeConversation: Conversation? { store.conversations.first(where: { $0.id == activeID }) }
    private var visibleConversations: [Conversation] {
        let all = store.conversations.sorted { $0.updatedAt > $1.updatedAt }
        return searchText.isEmpty ? all : all.filter { $0.title.localizedCaseInsensitiveContains(searchText) || $0.messages.contains(where: { $0.text.localizedCaseInsensitiveContains(searchText) }) }
    }

    var body: some View {
        HStack(spacing: 0) {
            if store.sidebarVisible { sidebar.transition(.move(edge: .leading)) }
            VStack(spacing: 0) {
                topBar
                if let notice = store.storageError {
                    Text(notice).font(.caption).foregroundStyle(.red).textSelection(.enabled).padding(8)
                }
                if let conversation = activeConversation, !conversation.messages.isEmpty {
                    ChatTranscript(conversation: conversation, sending: sending, onRetry: retry, onEdit: edit, onPreview: { preview = $0 })
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .sheet(item: $preview) { item in
                            VStack(spacing: 0) {
                                HStack { Text(item.isSVG ? "SVG 预览" : "HTML 预览"); Spacer(); Button("完成") { preview = nil }.keyboardShortcut(.cancelAction) }.padding(12)
                                item
                            }.frame(minWidth: 680, minHeight: 480)
                        }
                } else { welcome }
                composer
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(nsColor: .windowBackgroundColor))
        }
        .frame(minWidth: 980, minHeight: 680)
        .background(Color(nsColor: .windowBackgroundColor))
        .sheet(isPresented: Binding(get: { store.settingsTab != nil }, set: { if !$0 { store.settingsTab = nil } })) {
            SettingsView(initialTab: store.settingsTab ?? "模型与渠道") { store.settingsTab = nil }
                .environmentObject(store).frame(minWidth: 740, minHeight: 560)
        }
        .sheet(isPresented: $showImageComposer) { ImageComposer().environmentObject(store).frame(width: 760, height: 680) }
        .sheet(item: $selectedImagePreview) { item in
            ComposerImagePreviewSheet(source: item.source)
        }
        .onChange(of: store.selectedProviderID) { _, _ in syncModel() }
        .onChange(of: activeID) { _, _ in if editing != nil { cancelEdit() } }
        .onAppear { NSApp.activate(ignoringOtherApps: true); searchMode = store.searchMode; if activeID == nil { activeID = store.conversations.first?.id }; syncModel() }
        .onChange(of: store.providers) { _, _ in
            if let id = generatingProviderID, store.enabledProvider(id) == nil { stopGeneration() }
        }
        .onChange(of: store.conversations.map(\.id)) { _, ids in
            if let generation, !ids.contains(generation.conversation) { stopGeneration() }
            if let activeID, !ids.contains(activeID) { newChat() }
        }
        .onDisappear { stopGeneration() }
        .alert("转为临时聊天？", isPresented: Binding(get: { convertingID != nil }, set: { if !$0 { convertingID = nil } }), presenting: convertingID) { id in
            Button("取消", role: .cancel) {}
            Button("转为临时聊天", role: .destructive) { store.setTemporary(true, for: id) }
        } message: { _ in Text("本地历史中的这条记录会被移除。退出前可在同一菜单中恢复保存。") }
        .alert("ChatX", isPresented: Binding(get: { !status.isEmpty }, set: { if !$0 { status = "" } })) { Button("好", role: .cancel) { status = "" } } message: { Text(status) }
    }

    private var sidebar: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "sparkle").font(.system(size: 19, weight: .semibold)).foregroundStyle(.primary)
                Text("ChatX").font(.system(size: 18, weight: .semibold))
                Spacer()
                Button { store.sidebarVisible = false } label: { Image(systemName: "sidebar.left").font(.system(size: 15)) }.buttonStyle(.plain).foregroundStyle(.secondary).help("收起侧边栏")
            }.padding(.horizontal, 18).padding(.top, 20).padding(.bottom, 17)
            Button(action: newChat) {
                Label("新对话", systemImage: "square.and.pencil").font(.system(size: 13, weight: .medium))
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 12).padding(.vertical, 10)
                    .background(Color.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 10))
            }.buttonStyle(.plain).padding(.horizontal, 12)
            HStack(spacing: 8) { Image(systemName: "magnifyingglass"); TextField("搜索对话", text: $searchText).textFieldStyle(.plain) }
                .font(.system(size: 12)).foregroundStyle(.secondary).padding(.horizontal, 11).padding(.vertical, 9)
                .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 9)).padding(.horizontal, 12).padding(.top, 11)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 3) {
                    let pinned = visibleConversations.filter(\.pinned)
                    if !pinned.isEmpty { sectionLabel("已置顶"); ForEach(pinned) { conversationRow($0) } }
                    if !visibleConversations.filter({ !$0.pinned }).isEmpty { sectionLabel("最近"); ForEach(visibleConversations.filter { !$0.pinned }) { conversationRow($0) } }
                }.padding(.horizontal, 9).padding(.top, 18)
            }
            Spacer(minLength: 8)
            Button { store.settingsTab = "模型与渠道" } label: {
                HStack(spacing: 10) {
                    Circle().fill(provider == nil ? Color.orange.opacity(0.85) : Color.green.opacity(0.85)).frame(width: 8, height: 8)
                    VStack(alignment: .leading, spacing: 2) { Text(provider?.name ?? "设置模型渠道").font(.system(size: 12, weight: .medium)); Text(model?.displayName ?? "导入配置或添加渠道").font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1) }
                    Spacer(); Image(systemName: "chevron.up.chevron.down").font(.system(size: 10)).foregroundStyle(.tertiary)
                }.padding(11).background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 11))
            }.buttonStyle(.plain).padding(.horizontal, 12).padding(.bottom, 8)
            HStack(spacing: 3) {
                Menu {
                    ForEach(store.providers.filter(\.enabled)) { item in
                        Button {
                            store.selectedProviderID = item.id
                            store.selectedModelID = item.models.first?.id ?? ""
                        } label: {
                            if store.selectedProviderID == item.id { Label(item.name, systemImage: "checkmark") }
                            else { Text(item.name) }
                        }
                    }
                    Divider()
                    Button("管理模型与渠道…") { store.settingsTab = "模型与渠道" }
                } label: { Image(systemName: "cpu").frame(width: 35, height: 34) }
                    .menuStyle(.borderlessButton).help("切换渠道")
                Spacer()
                Button { store.settingsTab = "通用" } label: { Image(systemName: "gearshape").frame(width: 35, height: 34) }.buttonStyle(.plain).help("设置")
            }.font(.system(size: 14)).foregroundStyle(.secondary).padding(.horizontal, 13).padding(.bottom, 11)
        }
        .frame(width: 248).background(Color(nsColor: .controlBackgroundColor).opacity(0.7))
        .overlay(alignment: .trailing) { Rectangle().fill(Color.primary.opacity(0.065)).frame(width: 1) }
    }

    private func sectionLabel(_ text: String) -> some View { Text(text).font(.system(size: 11, weight: .medium)).foregroundStyle(.tertiary).padding(.horizontal, 9).padding(.top, 8).padding(.bottom, 4) }
    private func conversationRow(_ item: Conversation) -> some View {
        Button { if activeID != item.id { newChat(); activeID = item.id } } label: {
            HStack(spacing: 8) {
                if item.temporary { Image(systemName: "clock").help("临时聊天") }
                if item.pinned { Image(systemName: "pin.fill").font(.system(size: 9)).foregroundStyle(.secondary) }
                Text(item.title).font(.system(size: 12)).lineLimit(1).foregroundStyle(.primary)
                Spacer(minLength: 0)
            }.padding(.horizontal, 10).padding(.vertical, 9).frame(maxWidth: .infinity, alignment: .leading)
                .background(activeID == item.id ? Color.primary.opacity(0.075) : .clear, in: RoundedRectangle(cornerRadius: 8))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).contextMenu {
            Button(item.pinned ? "取消置顶" : "置顶对话", systemImage: item.pinned ? "pin.slash" : "pin") { mutate(item.id) { $0.pinned.toggle() } }
            Button("重命名", systemImage: "pencil") { rename(item) }
            Button("导出为 Markdown", systemImage: "square.and.arrow.up") { export(item) }
            Divider(); Button("删除对话", systemImage: "trash", role: .destructive) { delete(item) }
        }
    }

    private var topBar: some View {
        HStack(spacing: 12) {
            if !store.sidebarVisible { Button { withAnimation(.easeOut(duration: 0.18)) { store.sidebarVisible = true } } label: { Image(systemName: "sidebar.left") }.buttonStyle(.plain).foregroundStyle(.secondary) }
            Text(activeConversation?.title ?? "ChatX").font(.system(size: 14, weight: .semibold)).lineLimit(1)
            Spacer()
            if activeConversation?.temporary == true { Label("临时聊天", systemImage: "clock").font(.caption) }
            if activeConversation == nil {
                Toggle("临时聊天", isOn: $temporaryDraft).toggleStyle(.button).controlSize(.small).help("退出后不保留此次对话")
            }
            if let conversation = activeConversation, !conversation.messages.isEmpty {
                Button { export(conversation) } label: { Image(systemName: "square.and.arrow.up").font(.system(size: 14)) }.buttonStyle(.plain).foregroundStyle(.secondary).help("导出对话")
                Menu { Button(conversation.pinned ? "取消置顶" : "置顶对话") { mutate(conversation.id) { $0.pinned.toggle() } }; Button(conversation.temporary ? "保存到历史记录" : "转为临时聊天…") { if conversation.temporary { store.setTemporary(false, for: conversation.id) } else { convertingID = conversation.id } }; Divider(); Button("删除对话", role: .destructive) { delete(conversation) } } label: { Image(systemName: "ellipsis").font(.system(size: 15, weight: .medium)).frame(width: 30, height: 28) }.menuStyle(.borderlessButton)
            }
        }.padding(.horizontal, 24).frame(height: 54)
    }

    private var welcome: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 40)
            Image(systemName: "sparkle").font(.system(size: 31, weight: .light)).foregroundStyle(Color.primary.opacity(0.72)).padding(.bottom, 22)
            Text("有什么可以帮你？").font(.system(size: 28, weight: .medium, design: .rounded)).tracking(-0.7)
            if provider == nil { Text("导入 Cherry Studio 配置，或先添加一个模型渠道").font(.system(size: 13)).foregroundStyle(.secondary).padding(.top, 10) }
            Spacer()
            VStack(spacing: 9) {
                suggestion("帮我把复杂问题拆解成清晰步骤", icon: "list.number")
                suggestion("快速理解一段代码", icon: "chevron.left.forwardslash.chevron.right")
                suggestion("搜索并总结今天的重要科技新闻", icon: "globe")
            }.frame(maxWidth: 530).padding(.bottom, 18)
        }.padding(.horizontal, 30)
    }
    private func suggestion(_ text: String, icon: String) -> some View {
        Button { draft = text; if text.localizedCaseInsensitiveContains("搜索") { searchMode = .model }; composerFocused = true } label: {
            HStack(spacing: 10) { Image(systemName: icon).font(.system(size: 13)).foregroundStyle(.secondary).frame(width: 19); Text(text).font(.system(size: 12)).foregroundStyle(.primary); Spacer(); Image(systemName: "arrow.up.left").font(.system(size: 10)).foregroundStyle(.tertiary) }
                .padding(.horizontal, 13).padding(.vertical, 11).background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 11)).overlay(RoundedRectangle(cornerRadius: 11).stroke(Color.primary.opacity(0.045)))
        }.buttonStyle(.plain)
    }

    private var composer: some View {
        VStack(spacing: 0) {
            VStack(spacing: 0) {
                if let editing {
                    HStack {
                        Text("编辑消息 · 发送后将替换此后的回复")
                        let count = editing.images.count + (editing.files?.count ?? 0)
                        if count > 0 { Text("保留 \(count) 个原附件") }
                        Spacer()
                        Button("取消", action: cancelEdit).buttonStyle(.plain)
                    }.font(.system(size: 12)).foregroundStyle(.secondary).padding(.horizontal, 16).padding(.top, 11)
                }
                if !attachURLs.isEmpty || !pastedImages.isEmpty {
                    HStack(spacing: 6) {
                        if !composerImageAttachments.isEmpty {
                            ComposerImageAttachmentStrip(attachments: composerImageAttachments) { source in
                                selectedImagePreview = ComposerImagePreviewItem(source: source)
                            }
                        }
                        ForEach(composerDocumentURLs, id: \.self) { url in Label(url.lastPathComponent, systemImage: "doc").font(.system(size: 11)).padding(7).background(Color.primary.opacity(0.06), in: Capsule()) }
                        Spacer()
                        Button { attachURLs = []; pastedImages = [] } label: { Image(systemName: "xmark.circle.fill") }.buttonStyle(.plain).foregroundStyle(.secondary)
                    }.padding(.horizontal, 13).padding(.top, 10)
                }
                ComposerTextView(text: $draft, isFocused: $composerFocused, onPasteAttachments: pasteAttachmentsFromPasteboard, onSubmit: send)
                    .frame(height: composerTextViewHeight)
                    .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 10)
                    .contextMenu {
                        Button("粘贴") { composerFocused = true; NSApp.sendAction(#selector(NSText.paste(_:)), to: nil, from: nil) }.disabled(!pasteboardHasPasteableContent)
                        Button("全选") { composerFocused = true; NSApp.sendAction(#selector(NSText.selectAll(_:)), to: nil, from: nil) }
                    }
                HStack(spacing: 2) {
                    Menu {
                        ForEach(SearchMode.allCases) { mode in Button { searchMode = mode; store.searchMode = mode } label: { if mode == searchMode { Label(mode.label, systemImage: "checkmark") } else { Label(mode.label, systemImage: mode.icon) } } }
                        if searchMode == .exa && store.exa.apiKey.isEmpty { Divider(); Button("设置 Exa API Key…") { store.settingsTab = "搜索" } }
                        } label: {
                            HStack(spacing: 7) {
                                Image(systemName: searchMode.icon)
                                Text(searchMode.label)
                                Circle().fill(searchMode == .off ? Color.secondary.opacity(0.45) : Color.blue).frame(width: 6, height: 6)
                            }
                            .font(.system(size: 11, weight: searchMode == .off ? .medium : .semibold))
                            .foregroundColor(searchMode == .off ? .secondary : .blue)
                            .padding(.horizontal, 10).padding(.vertical, 7)
                            .background(searchMode == .off ? Color.primary.opacity(0.035) : Color.blue.opacity(0.15), in: Capsule())
                            .overlay(Capsule().stroke(searchMode == .off ? Color.primary.opacity(0.08) : Color.blue.opacity(0.45), lineWidth: 1))
                        }.menuStyle(.borderlessButton).buttonStyle(.plain).tint(searchMode == .off ? .secondary : .blue).fixedSize().help(searchMode.label)
                    Menu {
                        reasoningOption("default", "默认")
                        reasoningOption("low", "低")
                        reasoningOption("medium", "中")
                        reasoningOption("high", "高")
                    } label: {
                        Label("思考深度：\(reasoningLabel)", systemImage: "brain")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(store.reasoningEffort == "default" ? Color.secondary : Color.accentColor)
                            .padding(.horizontal, 8).padding(.vertical, 7)
                            .background(store.reasoningEffort == "default" ? Color.clear : Color.accentColor.opacity(0.09), in: Capsule())
                    }.menuStyle(.borderlessButton).fixedSize().help("思考深度")
                    Button { showImageComposer = true } label: { Label("生图", systemImage: "photo.badge.plus").font(.system(size: 11)).padding(.horizontal, 8).padding(.vertical, 7) }.buttonStyle(.plain).foregroundStyle(.secondary).help("生成图片")
                    Button(action: chooseFiles) { Image(systemName: "plus").font(.system(size: 13, weight: .medium)).frame(width: 30, height: 30).contentShape(Rectangle()) }.buttonStyle(.plain).foregroundStyle(.secondary).help("添加附件")
                    Button { promptPicker.toggle() } label: { Image(systemName: "wand.and.stars").font(.system(size: 13)).frame(width: 29, height: 29).contentShape(Rectangle()) }.buttonStyle(.plain).foregroundStyle(.secondary).help("魔法提示词")
                        .popover(isPresented: $promptPicker, arrowEdge: .bottom) {
                            VStack(alignment: .leading, spacing: 5) {
                                Text("提示词").font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary).padding(.horizontal, 9).padding(.bottom, 3)
                                ForEach(store.fragments) { fragment in
                                    Button {
                                        draft += (draft.isEmpty ? "" : "\n\n") + fragment.content
                                        promptPicker = false
                                        composerFocused = true
                                    } label: {
                                        VStack(alignment: .leading, spacing: 3) {
                                            Text(fragment.name).font(.system(size: 12, weight: .medium))
                                            Text(fragment.content).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(2)
                                        }.frame(maxWidth: .infinity, alignment: .leading).padding(8).contentShape(Rectangle())
                                    }.buttonStyle(.plain)
                                }
                                Divider()
                                Button("管理提示词…") { promptPicker = false; store.settingsTab = "提示词" }.font(.system(size: 11)).padding(.horizontal, 8)
                            }.padding(10).frame(width: 280)
                        }
                    Spacer()
                    modelPicker
                    if sending {
                        Button(action: stopGeneration) { Image(systemName: "stop.fill").font(.system(size: 12)).foregroundStyle(.white).frame(width: 31, height: 31).background(Color.primary.opacity(0.78), in: Circle()) }.buttonStyle(.plain).help("停止生成")
                    } else {
                        Button(action: send) { Image(systemName: "arrow.up").font(.system(size: 14, weight: .semibold)).foregroundStyle(.white).frame(width: 31, height: 31).background(canSendDraft ? Color.primary : Color.secondary.opacity(0.35), in: Circle()) }.buttonStyle(.plain).disabled(!canSendDraft).help("发送")
                    }
                }.padding(.horizontal, 9).padding(.bottom, 8)
            }
            .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 20))
            .overlay(RoundedRectangle(cornerRadius: 20).stroke(Color.primary.opacity(0.1), lineWidth: 0.8))
            .shadow(color: .black.opacity(0.035), radius: 12, y: 3)
            .frame(maxWidth: 720).padding(.horizontal, 25)
            Text("ChatX 也可能会出错，请核查重要信息。")
                .font(.system(size: 10)).foregroundStyle(.tertiary).padding(.top, 8).padding(.bottom, 9)
        }
    }

    private var modelPicker: some View {
        Menu {
            if let provider {
                ForEach(provider.models) { itemModel in
                    Button { store.selectedModelID = itemModel.id } label: {
                        if store.selectedModelID == itemModel.id { Label(itemModel.displayName, systemImage: "checkmark") }
                        else { Text(itemModel.displayName) }
                    }
                }
            } else {
                Button("请先在左下角选择渠道") { store.settingsTab = "模型与渠道" }
            }
        } label: {
            HStack(spacing: 5) {
                Text(model?.displayName ?? "选择模型").lineLimit(1)
            }
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(provider == nil ? Color.secondary : Color.primary.opacity(0.78))
            .padding(.horizontal, 9).padding(.vertical, 7)
            .background(Color.primary.opacity(0.055), in: Capsule())
        }.menuStyle(.borderlessButton).fixedSize().help(provider.map { "\($0.name) 模型" } ?? "选择模型")
    }

    private var canSendDraft: Bool {
        !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !attachURLs.isEmpty || !pastedImages.isEmpty || editing?.hasAttachments == true
    }

    private var composerImageAttachments: [ComposerImageAttachment] {
        pastedImages.map(ComposerImageAttachment.init(source:)) + attachURLs.compactMap(ComposerImageAttachment.init(fileURL:))
    }

    private var composerDocumentURLs: [URL] {
        let previewedFiles = Set(composerImageAttachments.compactMap(\.fileURL))
        return attachURLs.filter { !previewedFiles.contains($0.standardizedFileURL) }
    }

    private var composerTextViewHeight: CGFloat {
        let lines = draft.split(separator: "\n", omittingEmptySubsequences: false).reduce(0) { count, line in
            count + max(1, Int(ceil(Double(line.count) / 82)))
        }
        return min(190, max(22, CGFloat(max(1, lines)) * 20))
    }

    private var pasteboardHasPasteableContent: Bool {
        NSPasteboard.general.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])
            || NSPasteboard.general.canReadObject(forClasses: [NSImage.self], options: nil)
            || ClipboardKeyPaste.read() != nil
    }

    @discardableResult
    private func pasteAttachmentsFromPasteboard() -> Bool {
        guard let result = ClipboardAttachmentReader.read() else { return false }
        if !result.fileURLs.isEmpty {
            appendAttachments(result.fileURLs)
        } else {
            pastedImages.append(contentsOf: result.images)
        }
        composerFocused = true
        return true
    }

    private func send() { send(repeating: nil) }
    private func send(repeating previous: ChatMessage?) {
        let text = (previous?.text ?? draft).trimmingCharacters(in: .whitespacesAndNewlines)
        let canSend = previous?.canResend ?? canSendDraft
        guard canSend, !sending else { return }
        guard let provider, let model, let key = providerKey(provider) else { status = "请先导入渠道配置或添加 API Key 和模型。"; if store.providers.isEmpty { store.settingsTab = "模型与渠道" }; return }
        let original = previous ?? editing
        var documents = original?.files ?? []
        var images = original?.images ?? []
        if previous == nil {
            images += pastedImages
            for url in attachURLs {
                let access = url.startAccessingSecurityScopedResource()
                defer { if access { url.stopAccessingSecurityScopedResource() } }
                if let image = ComposerImageAttachmentInfo.source(for: url) {
                    images.append(image)
                } else if let file = readDocument(url) {
                    documents.append(file)
                } else {
                    status = "无法读取附件 \(url.lastPathComponent)。请检查格式和大小。图片、PDF 上限为 20 MB，文本需使用 UTF-8。"
                    return
                }
            }
        }
        let user = previous ?? ChatMessage(role: .user, text: text, images: images, files: documents.isEmpty ? nil : documents)
        let initialTitle = text.isEmpty ? "图片或文件" : String(text.prefix(38))
        var conversation = activeConversation ?? Conversation(title: initialTitle, temporary: temporaryDraft)
        if let original {
            guard let index = conversation.messages.firstIndex(where: { $0.id == original.id }) else { return }
            conversation.messages.removeSubrange(index...)
        }
        let conversationID = conversation.id
        let isFirstMessage = conversation.messages.isEmpty
        if isFirstMessage { conversation.title = initialTitle }
        let answer = ChatMessage(role: .assistant, text: "", isStreaming: true)
        conversation.messages += [user, answer]
        conversation.updatedAt = .now
        if let index = store.conversations.firstIndex(where: { $0.id == conversationID }) {
            store.conversations[index] = conversation
        } else {
            store.conversations.insert(conversation, at: 0)
            activeID = conversationID
        }
        if previous == nil { draft = ""; attachURLs = []; pastedImages = [] }
        editing = nil
        generatingProviderID = provider.id
        sending = true
        generation = (conversationID, answer.id)
        let history = conversation.messages.filter { $0.includeInRequest }.map { message in
            var m = message; m.isStreaming = false; m.text = message.requestText; return m
        }
        let exaKey = store.exa.apiKey, mode = searchMode
        let reasoningEffort = store.reasoningEffort
        let systemPrompt = store.systemPrompt
        let configuredTitleProvider = store.titleProviderID.isEmpty
            ? provider
            : store.enabledProvider(store.titleProviderID)
        let configuredTitleModel = configuredTitleProvider?.models.first(where: { $0.id == store.titleModelID })
            ?? (store.titleProviderID.isEmpty ? nil : configuredTitleProvider?.models.first)
        let usesTitleSelection = configuredTitleProvider != nil && configuredTitleModel != nil
            && (!store.titleProviderID.isEmpty || !store.titleModelID.isEmpty)
        let titleProvider = usesTitleSelection ? configuredTitleProvider! : provider
        let titleModel = usesTitleSelection ? configuredTitleModel!.id : model.id
        let titleKey = isFirstMessage && titleProvider.id != provider.id ? store.apiKey(for: titleProvider) : key
        task = Task {
            let startedAt = Date()
            do {
                let result = try await AIClient.complete(provider: provider, key: key, model: model.id, history: history, mode: mode, exaKey: exaKey, reasoningEffort: reasoningEffort, systemPrompt: systemPrompt) { update in
                    guard generation?.answer == answer.id else { return }
                    store.updateStreamingConversation {
                        guard let idx = store.conversations.firstIndex(where: { $0.id == conversationID }), let midx = store.conversations[idx].messages.firstIndex(where: { $0.id == answer.id }) else { return }
                        store.conversations[idx].messages[midx].text = update.text
                        store.conversations[idx].messages[midx].reasoning = update.reasoning
                        if let searches = update.searches { store.conversations[idx].messages[midx].searches = searches }
                    }
                }
                guard generation?.answer == answer.id else { return }
                mutate(conversationID) { c in guard let idx = c.messages.firstIndex(where: { $0.id == answer.id }) else { return }; c.messages[idx].text = result.text; c.messages[idx].reasoning = result.reasoning; c.messages[idx].sources = result.sources; c.messages[idx].searches = result.searches; c.messages[idx].isStreaming = false; c.messages[idx].requestFailed = false; c.messages[idx].metrics = ResponseMetrics(duration: Date().timeIntervalSince(startedAt), inputTokens: result.inputTokens, outputTokens: result.outputTokens); c.updatedAt = .now }
                if isFirstMessage, !text.isEmpty, !titleKey.isEmpty, store.enabledProvider(titleProvider.id) == titleProvider {
                    Task {
                        if let title = try? await AIClient.generateTitle(provider: titleProvider, key: titleKey, model: titleModel, userText: text), !title.isEmpty {
                            mutate(conversationID) { conversation in
                                if conversation.messages.first?.id == user.id, conversation.title == initialTitle {
                                    conversation.title = String(title.prefix(38))
                                }
                            }
                        }
                    }
                }
            } catch {
                guard !Task.isCancelled, generation?.answer == answer.id else { return }
                mutate(conversationID) { c in
                    guard let idx = c.messages.firstIndex(where: { $0.id == answer.id }) else { return }
                    let partial = c.messages[idx].text
                    c.messages[idx].text = (partial.isEmpty ? "" : partial + "\n\n") + "请求失败：\(error.localizedDescription)"
                    c.messages[idx].requestFailed = true
                    c.messages[idx].interrupt(.failed)
                }
            }
            if generation?.answer == answer.id { sending = false; generation = nil; generatingProviderID = nil }
        }
    }

    private func providerKey(_ provider: Provider) -> String? {
        let key = store.apiKey(for: provider)
        return key.isEmpty ? nil : key
    }
    private func retry(_ message: ChatMessage) {
        guard let conversation = activeConversation, let idx = conversation.messages.firstIndex(where: { $0.id == message.id }) else { return }
        let previous = conversation.messages.prefix(idx).last
        if let previous, previous.role == .user { send(repeating: previous) }
    }
    private func edit(_ message: ChatMessage) {
        editing = message; draft = message.text; composerFocused = true
    }
    private func cancelEdit() { editing = nil; draft = "" }
    private func stopGeneration() {
        task?.cancel()
        if let generation {
            mutate(generation.conversation) { conversation in
                guard let index = conversation.messages.firstIndex(where: { $0.id == generation.answer }) else { return }
                conversation.messages[index].requestFailed = true
                conversation.messages[index].interrupt(.cancelled)
            }
        }
        sending = false; generation = nil; generatingProviderID = nil
    }
    private func newChat() {
        activeID = nil; draft = ""; editing = nil; temporaryDraft = false
        attachURLs = []; pastedImages = []; selectedImagePreview = nil
        composerFocused = true
    }
    private func readDocument(_ url: URL) -> MessageFile? {
        guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
              values.isRegularFile == true, let size = values.fileSize, size > 0 else { return nil }
        let ext = url.pathExtension.lowercased()
        if UTType(filenameExtension: ext)?.conforms(to: .image) == true { return nil }
        let text: String
        if ext == "pdf" {
            guard size <= 20_000_000, let pdf = PDFDocument(url: url), !pdf.isLocked else { return nil }
            var result = ""
            for i in 0..<pdf.pageCount {
                guard result.count < 120_000 else { break }
                if let page = pdf.page(at: i)?.string { result += String((page + "\n").prefix(120_000 - result.count)) }
            }
            text = result
        } else {
            guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
            defer { try? handle.close() }
            guard let data = try? handle.read(upToCount: 700_000), !data.contains(0) else { return nil }
            let trim = size > data.count ? min(3, data.count) : 0
            guard let decoded = (0...trim).lazy.compactMap({ String(data: data.dropLast($0), encoding: .utf8) }).first else { return nil }
            text = decoded
        }
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return MessageFile(name: url.lastPathComponent, contents: text)
    }
    private func syncModel() { guard let provider else { return }; if !provider.models.contains(where: { $0.id == store.selectedModelID }) { store.selectedModelID = provider.models.first?.id ?? "" } }
    private var reasoningLabel: String { ["default": "默认", "low": "低", "medium": "中", "high": "高"][store.reasoningEffort] ?? "默认" }
    private func reasoningOption(_ value: String, _ title: String) -> some View {
        Button { store.reasoningEffort = value } label: {
            if store.reasoningEffort == value { Label(title, systemImage: "checkmark") }
            else { Text(title) }
        }
    }
    private func mutate(_ id: UUID, _ action: (inout Conversation) -> Void) { guard let idx = store.conversations.firstIndex(where: { $0.id == id }) else { return }; action(&store.conversations[idx]) }
    private func delete(_ conversation: Conversation) { store.conversations.removeAll { $0.id == conversation.id }; if activeID == conversation.id { newChat(); activeID = store.conversations.first?.id } }
    private func rename(_ conversation: Conversation) { let alert = NSAlert(); alert.messageText = "重命名对话"; let field = NSTextField(string: conversation.title); field.frame = NSRect(x: 0, y: 0, width: 280, height: 24); alert.accessoryView = field; alert.addButton(withTitle: "保存"); alert.addButton(withTitle: "取消"); if alert.runModal() == .alertFirstButtonReturn { mutate(conversation.id) { $0.title = field.stringValue } } }
    private func export(_ conversation: Conversation) {
        let panel = NSSavePanel(); panel.allowedContentTypes = [.plainText]; panel.nameFieldStringValue = conversation.title + ".md"
        if panel.runModal() == .OK, let url = panel.url { let text = conversation.messages.map { "## \($0.role == .user ? "你" : "ChatX")\n\n\($0.requestText)" }.joined(separator: "\n\n---\n\n"); do { try text.write(to: url, atomically: true, encoding: .utf8) } catch { status = error.localizedDescription } }
    }
    private func appendAttachments(_ urls: [URL]) {
        let existing = Set(attachURLs.map(\.standardizedFileURL))
        attachURLs.append(contentsOf: urls.map(\.standardizedFileURL).filter { !existing.contains($0) })
    }
    private func chooseFiles() { let panel = NSOpenPanel(); panel.allowsMultipleSelection = true; panel.canChooseDirectories = false; panel.allowedContentTypes = [.image, .pdf, .plainText, .sourceCode]; if panel.runModal() == .OK { appendAttachments(panel.urls) } }
}


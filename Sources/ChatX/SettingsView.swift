import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @EnvironmentObject private var store: LocalStore
    var initialTab: String
    var onClose: () -> Void
    @State private var tab: String
    @State private var providerDraft: Provider?
    @State private var feedback = ""
    @State private var searchProvider = ""
    @State private var providerSort = ProviderSort.name
    @State private var showEnabledProvidersOnly = false
    @State private var promptDraft: PromptFragment?
    @State private var showProviderImport = false
    @State private var confirmClear = false
    @State private var confirmImport = false
    private let tabs = ["模型与渠道", "搜索", "提示词", "通用"]

    private enum ProviderSort: String, CaseIterable, Identifiable {
        case name, modelCount, enabled
        var id: String { rawValue }
        var title: String {
            switch self {
            case .name: "名称"
            case .modelCount: "模型数量"
            case .enabled: "启用状态"
            }
        }
    }

    init(initialTab: String = "模型与渠道", onClose: @escaping () -> Void = {}) { self.initialTab = initialTab; self.onClose = onClose; _tab = State(initialValue: initialTab) }
    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 5) {
                Text("设置").font(.system(size: 19, weight: .semibold)).padding(.horizontal, 12).padding(.top, 14).padding(.bottom, 10)
                ForEach(tabs, id: \.self) { item in
                    Button { tab = item } label: {
                        Label(item, systemImage: icon(item))
                            .font(.system(size: 12, weight: tab == item ? .semibold : .regular))
                            .frame(maxWidth: .infinity, minHeight: 42, alignment: .leading)
                            .padding(.horizontal, 11)
                            .background(tab == item ? Color.primary.opacity(0.075) : .clear, in: RoundedRectangle(cornerRadius: 9))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).foregroundStyle(.primary)
                    .contentShape(Rectangle())
                    .accessibilityAddTraits(.isButton)
                }
                Spacer()
                Button(action: onClose) {
                    Label("关闭设置", systemImage: "xmark")
                        .font(.system(size: 12, weight: .medium))
                        .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
                        .padding(.horizontal, 11)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain).foregroundStyle(.secondary).keyboardShortcut(.cancelAction)
            }.padding(10).frame(width: 190).background(Color(nsColor: .controlBackgroundColor).opacity(0.6))
            Rectangle().fill(Color.primary.opacity(0.07)).frame(width: 1)
            Group { switch tab { case "模型与渠道": providersPage; case "搜索": searchPage; case "提示词": promptsPage; default: generalPage } }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }.background(Color(nsColor: .windowBackgroundColor))
            .sheet(item: $providerDraft) { draft in ProviderEditor(provider: draft) { updated in save(updated) }.environmentObject(store).frame(width: 520, height: 580) }
            .sheet(item: $promptDraft) { draft in PromptEditor(prompt: draft) { updated in if let i = store.fragments.firstIndex(where: { $0.id == updated.id }) { store.fragments[i] = updated } else { store.fragments.append(updated) } }.frame(width: 460, height: 390) }
            .alert("清除所有聊天记录？", isPresented: $confirmClear) {
                Button("取消", role: .cancel) {}
                Button("清除", role: .destructive) { store.clearHistory() }
            } message: { Text("所有对话及其附件都会移除，此操作无法撤销。") }
            .alert("替换现有渠道？", isPresented: $confirmImport) {
                Button("取消", role: .cancel) {}
                Button("选择文件并替换…", role: .destructive) { showProviderImport = true }
            } message: { Text("导入成功后将替换所有现有渠道和密钥。请先导出需要保留的配置。") }
            .safeAreaInset(edge: .bottom) {
                if let notice = store.storageError { Text(notice).foregroundStyle(.red).font(.caption).padding(8) }
            }
            .fileImporter(isPresented: $showProviderImport, allowedContentTypes: [.json], allowsMultipleSelection: false) { result in
                if case .success(let urls) = result, let url = urls.first {
                    let access = url.startAccessingSecurityScopedResource()
                    defer { if access { url.stopAccessingSecurityScopedResource() } }
                    do {
                        let count = try store.importProviders(from: url)
                        feedback = "已导入 \(count) 个渠道"
                    } catch {
                        feedback = "导入失败：\(error.localizedDescription)"
                    }
                }
            }
    }
    private func icon(_ name: String) -> String { switch name { case "模型与渠道": "cpu"; case "搜索": "globe"; case "提示词": "wand.and.stars"; default: "slider.horizontal.3" } }
    private var providersPage: some View {
        VStack(alignment: .leading, spacing: 0) {
            pageHeader("模型与渠道", "管理 API 渠道、模型列表和连通性") {
                Button { if store.providers.isEmpty { showProviderImport = true } else { confirmImport = true } } label: { Label("导入", systemImage: "square.and.arrow.down").font(.system(size: 12, weight: .medium)) }
                    .buttonStyle(.bordered)
                Button(action: exportProviders) { Label("导出", systemImage: "square.and.arrow.up").font(.system(size: 12, weight: .medium)) }
                    .buttonStyle(.bordered)
                Button { addProvider() } label: { Label("添加渠道", systemImage: "plus").font(.system(size: 12, weight: .medium)) }.buttonStyle(.borderedProminent)
            }
            HStack(spacing: 9) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("筛选渠道、地址或模型", text: $searchProvider).textFieldStyle(.plain).font(.system(size: 12))
                    if !searchProvider.isEmpty { Button { searchProvider = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary) }.buttonStyle(.plain) }
                }.padding(9).background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
                Picker("排序", selection: $providerSort) {
                    ForEach(ProviderSort.allCases) { sort in Text(sort.title).tag(sort) }
                }.frame(width: 115)
                Toggle("已启用", isOn: $showEnabledProvidersOnly).toggleStyle(.checkbox).font(.system(size: 11)).fixedSize()
            }.padding(.horizontal, 22).padding(.top, 3)
            ScrollView {
                LazyVStack(spacing: 9) {
                    ForEach(visibleProviders) { item in ProviderCard(provider: item, isSelected: store.selectedProviderID == item.id, onSelect: { guard item.enabled else { return }; store.selectedProviderID = item.id; store.selectedModelID = item.models.first?.id ?? "" }, onEdit: { providerDraft = item }, onDelete: { store.removeProvider(id: item.id) }) }
                    if store.providers.isEmpty { ContentUnavailableView("还没有模型渠道", systemImage: "externaldrive.connected.to.line.below", description: Text("导入 Cherry Studio 配置或手动添加渠道。")) }
                    else if visibleProviders.isEmpty { ContentUnavailableView("没有匹配的渠道", systemImage: "magnifyingglass", description: Text("试试其他名称、地址或模型关键词，或关闭“已启用”筛选。")) }
                }.padding(20)
            }
            if !feedback.isEmpty { Text(feedback).font(.system(size: 11)).foregroundStyle(.secondary).padding(.horizontal, 22).padding(.bottom, 10) }
        }
    }
    private var visibleProviders: [Provider] {
        let query = searchProvider.trimmingCharacters(in: .whitespacesAndNewlines)
        let filtered = store.providers.filter { provider in
            let matchesQuery = query.isEmpty || provider.name.localizedCaseInsensitiveContains(query) || provider.apiHost.localizedCaseInsensitiveContains(query) || provider.models.contains { $0.id.localizedCaseInsensitiveContains(query) || $0.displayName.localizedCaseInsensitiveContains(query) }
            return matchesQuery && (!showEnabledProvidersOnly || provider.enabled)
        }
        switch providerSort {
        case .name: return filtered.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        case .modelCount: return filtered.sorted { $0.models.count > $1.models.count }
        case .enabled: return filtered.sorted { ($0.enabled ? 0 : 1, $0.name) < ($1.enabled ? 0 : 1, $1.name) }
        }
    }
    private var titleModels: [ModelInfo] {
        let providerID = store.titleProviderID.isEmpty ? store.selectedProviderID : store.titleProviderID
        return store.enabledProvider(providerID)?.models ?? []
    }
    private var searchPage: some View {
        VStack(alignment: .leading, spacing: 0) {
            pageHeader("联网搜索", "按需选择模型内置搜索或 Exa")
            Form {
                Section("Exa") {
                    APIKeyInput(title: "Exa API Key", value: $store.exa.apiKey)
                    Text("使用 Exa 搜索 API 获取网页结果，再由所选模型整理内容。Key 保存在 ChatX 本机配置文件中。")
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                    Link("获取 Exa API Key", destination: URL(string: "https://exa.ai")!)
                }
                Section("模型搜索") { Text("Responses API 渠道使用 web_search。OpenAI 兼容渠道尝试发送 enable_search 标志；实际支持取决于服务商。") .font(.system(size: 11)).foregroundStyle(.secondary) }
            }.formStyle(.grouped).scrollContentBackground(.hidden)
            Spacer()
        }
    }
    private var promptsPage: some View {
        VStack(alignment: .leading, spacing: 0) {
            pageHeader("魔法提示词", "在输入框的 ✦ 菜单中快速插入") { Button { promptDraft = PromptFragment(name: "新提示词", content: "") } label: { Label("添加", systemImage: "plus") }.buttonStyle(.borderedProminent) }
            List {
                ForEach(store.fragments) { fragment in HStack(spacing: 10) { Image(systemName: "line.3.horizontal").foregroundStyle(.tertiary); VStack(alignment: .leading, spacing: 4) { HStack { Text(fragment.name).font(.system(size: 12, weight: .medium)); Text(fragment.category).font(.system(size: 10)).foregroundStyle(.secondary).padding(.horizontal, 6).padding(.vertical, 3).background(Color.primary.opacity(0.05), in: Capsule()) }; Text(fragment.content).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(2) }; Spacer(); Button { promptDraft = fragment } label: { Image(systemName: "pencil") }.buttonStyle(.plain); Button(role: .destructive) { store.fragments.removeAll { $0.id == fragment.id } } label: { Image(systemName: "trash") }.buttonStyle(.plain) }.padding(.vertical, 4) }.onMove { store.fragments.move(fromOffsets: $0, toOffset: $1) }
            }.listStyle(.inset).scrollContentBackground(.hidden)
            Spacer(minLength: 0)
        }
    }
    private var generalPage: some View {
        VStack(alignment: .leading, spacing: 0) {
            pageHeader("通用", "ChatX 将对话和偏好保存在本机")
            ScrollView {
                VStack(alignment: .leading, spacing: 17) {
                    settingsGroup("外观") {
                        Text("ChatX 使用系统浅色或深色外观。侧边栏和窗口尺寸会在当前会话中保留。")
                            .font(.system(size: 12)).foregroundStyle(.secondary)
                    }
                    settingsGroup("数据") {
                        VStack(alignment: .leading, spacing: 12) {
                            Text("聊天记录和渠道配置保存在 ~/Library/Application Support/ChatX。配置文件仅当前 macOS 用户可读写。")
                                .font(.system(size: 12)).foregroundStyle(.secondary)
                            Button("清除所有聊天记录", role: .destructive) { confirmClear = true }
                                .buttonStyle(.bordered).controlSize(.regular)
                        }
                    }
                    settingsGroup("标题生成") {
                        VStack(alignment: .leading, spacing: 11) {
                            Picker("标题厂商", selection: $store.titleProviderID) {
                                Text("跟随聊天厂商").tag("")
                                ForEach(store.providers.filter(\.enabled)) { provider in Text(provider.name).tag(provider.id) }
                            }
                            Picker("标题模型", selection: $store.titleModelID) {
                                Text(store.titleProviderID.isEmpty ? "跟随聊天模型" : "使用该厂商首个模型").tag("")
                                ForEach(titleModels) { model in
                                    Text(model.displayName).tag(model.id)
                                }
                            }.disabled(!store.titleProviderID.isEmpty && titleModels.isEmpty)
                            Text("思考深度和标题生成取决于渠道及模型支持情况。标题模型留空时使用当前聊天模型。")
                                .font(.system(size: 11)).foregroundStyle(.secondary)
                        }.onChange(of: store.titleProviderID) { _, providerID in
                            store.titleModelID = providerID.isEmpty ? "" : store.enabledProvider(providerID)?.models.first?.id ?? ""
                        }
                    }
                    settingsGroup("全局自定义提示词") {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("为每次对话提供稳定的背景、语气或工作规则。留空则不添加。")
                                .font(.system(size: 11)).foregroundStyle(.secondary)
                            TextEditor(text: $store.systemPrompt)
                                .font(.system(size: 12)).scrollContentBackground(.hidden).frame(minHeight: 120)
                                .padding(8).background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
                                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.primary.opacity(0.1)))
                            HStack {
                                Text("仅保存在本机；每次请求都会随消息发送给所选模型。")
                                    .font(.system(size: 10)).foregroundStyle(.tertiary)
                                Spacer()
                                Button("清空") { store.systemPrompt = "" }.disabled(store.systemPrompt.isEmpty)
                            }
                        }
                    }
                    settingsGroup("快捷键") {
                        VStack(spacing: 0) {
                            shortcutRow("新建对话", "⌘ N")
                            Divider()
                            shortcutRow("聚焦输入框", "⌘ L")
                            Divider()
                            shortcutRow("发送", "Return")
                            Divider()
                            shortcutRow("换行", "Shift Return")
                        }
                    }
                    settingsGroup("关于") {
                        VStack(alignment: .leading, spacing: 8) {
                            LabeledContent("版本", value: "0.1.0")
                            Text("轻量桌面 AI 聊天。无账号，无遥测。")
                                .font(.system(size: 12)).foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(.horizontal, 22).padding(.top, 7).padding(.bottom, 24)
            }
            Spacer()
        }
    }
    private func settingsGroup<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 10, content: content)
                .padding(13)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.primary.opacity(0.055)))
        }
    }
    private func shortcutRow(_ title: String, _ keys: String) -> some View {
        HStack { Text(title).font(.system(size: 12)); Spacer(); Text(keys).font(.system(size: 11, weight: .medium, design: .monospaced)).foregroundStyle(.secondary) }
            .padding(.vertical, 8)
    }
    private func pageHeader<Actions: View>(_ title: String, _ subtitle: String, @ViewBuilder actions: () -> Actions = { EmptyView() }) -> some View {
        HStack(alignment: .center) { VStack(alignment: .leading, spacing: 4) { Text(title).font(.system(size: 20, weight: .semibold)); Text(subtitle).font(.system(size: 11)).foregroundStyle(.secondary) }; Spacer(); actions() }.padding(.horizontal, 22).padding(.top, 23).padding(.bottom, 16)
    }
    private func addProvider() { providerDraft = Provider(name: "新渠道", apiHost: "https://api.example.com/v1") }
    private func exportProviders() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "ChatX-providers.json"
        panel.message = "导出文件包含渠道 API Key，请妥善保管。"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let formatter = ISO8601DateFormatter()
        let providers: [[String: Any]] = store.providers.map { provider in
            [
                "id": provider.id,
                "name": provider.name,
                "type": provider.type,
                "apiKey": store.apiKey(for: provider),
                "apiHost": provider.apiHost,
                "models": provider.models.map { model in
                    var item: [String: Any] = ["id": model.id]
                    if let name = model.name { item["name"] = name }
                    if let value = model.vision { item["vision"] = value }
                    if let value = model.reasoning { item["reasoning"] = value }
                    if let value = model.image { item["image"] = value }
                    if let value = model.webSearch { item["webSearch"] = value }
                    return item
                },
                "enabled": provider.enabled,
                "isSystem": provider.isSystem ?? false
            ]
        }
        let object: [String: Any] = ["exportedAt": formatter.string(from: .now), "providers": providers, "settings": [:]]
        do {
            let data = try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
            try data.write(to: url, options: .atomic)
            feedback = "已导出 \(store.providers.count) 个渠道：\(url.lastPathComponent)"
        } catch {
            feedback = "导出失败：\(error.localizedDescription)"
        }
    }
    private func save(_ updated: Provider) {
        let exists = store.providers.contains(where: { $0.id == updated.id })
        if exists {
            if let index = store.providers.firstIndex(where: { $0.id == updated.id }) {
                var saved = updated
                if saved.apiKey.isEmpty { saved.apiKey = store.providers[index].apiKey }
                store.providers[index] = saved
            }
        } else { store.addProvider(updated) }
        providerDraft = nil
    }
}

private struct ProviderCard: View {
    @EnvironmentObject private var store: LocalStore
    var provider: Provider; var isSelected: Bool
    var onSelect: () -> Void; var onEdit: () -> Void; var onDelete: () -> Void
    @State private var selectedProbeModelID = ""
    @State private var isFetching = false
    @State private var isProbing = false
    @State private var result = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 9) {
                Image(systemName: isSelected ? "largecircle.fill.circle" : "circle").foregroundStyle(isSelected ? Color.accentColor : Color.secondary.opacity(0.5))
                Button(action: onSelect) { VStack(alignment: .leading, spacing: 2) { Text(provider.name).font(.system(size: 13, weight: .semibold)); Text(provider.apiHost).font(.system(size: 10, design: .monospaced)).foregroundStyle(.secondary).lineLimit(1) } }.buttonStyle(.plain).disabled(!provider.enabled)
                Spacer()
                Toggle("", isOn: Binding(get: { provider.enabled }, set: { enabled in if let i = store.providers.firstIndex(where: { $0.id == provider.id }) { store.providers[i].enabled = enabled } })).labelsHidden().toggleStyle(.switch).controlSize(.mini)
                Menu { Button("编辑渠道", systemImage: "pencil", action: onEdit); Divider(); Button("删除", systemImage: "trash", role: .destructive, action: onDelete) } label: { Image(systemName: "ellipsis").frame(width: 25, height: 24) }.menuStyle(.borderlessButton)
            }
            HStack(spacing: 6) {
                Text("\(provider.models.count) 个模型").font(.system(size: 10)).foregroundStyle(.secondary)
                ForEach(provider.models.prefix(4)) { model in Text(model.displayName).font(.system(size: 9)).lineLimit(1).padding(.horizontal, 6).padding(.vertical, 4).background(Color.primary.opacity(0.04), in: Capsule()) }
                if provider.models.count > 4 { Text("+\(provider.models.count - 4)").font(.system(size: 9)).foregroundStyle(.secondary) }
                Spacer()
                Button { Task { await fetchModels() } } label: { Label(isFetching ? "获取中…" : "获取模型列表", systemImage: "arrow.clockwise").font(.system(size: 10)) }.buttonStyle(.bordered).controlSize(.mini).disabled(isFetching || !provider.enabled)
            }
            if !provider.models.isEmpty {
                HStack(spacing: 8) {
                    Picker("测活模型", selection: $selectedProbeModelID) {
                        ForEach(provider.models) { model in Text(model.displayName).tag(model.id) }
                    }.labelsHidden().frame(maxWidth: 240)
                    Button { Task { await probeSelectedModel() } } label: {
                        Label(isProbing ? "测活中…" : "测活", systemImage: "bolt.heart").font(.system(size: 10))
                    }.buttonStyle(.bordered).controlSize(.mini).disabled(isProbing || !provider.enabled)

                }
            }
            if !result.isEmpty { Text(result).font(.caption).foregroundStyle(.secondary) }
        }.padding(12).background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 11)).overlay(RoundedRectangle(cornerRadius: 11).stroke(isSelected ? Color.accentColor.opacity(0.38) : Color.primary.opacity(0.075)))
            .onAppear { if selectedProbeModelID.isEmpty { selectedProbeModelID = provider.models.first?.id ?? "" } }
            .onChange(of: provider.models) { _, models in
                if !models.contains(where: { $0.id == selectedProbeModelID }) { selectedProbeModelID = models.first?.id ?? "" }
            }
    }
    private func fetchModels() async {
        guard !isFetching else { return }
        let key = store.apiKey(for: provider)
        guard !key.isEmpty else { result = "请先配置 API Key"; return }
        isFetching = true; result = ""
        defer { isFetching = false }
        do {
            let models = try await AIClient.models(provider: provider, key: key)
            guard let index = store.providers.firstIndex(of: provider) else { return }
            guard !models.isEmpty else { result = "接口未返回模型，已保留现有列表"; return }
            store.providers[index].models = ModelInfo.merging(provider.models, with: models)
            result = "已获取 \(models.count) 个模型"
        } catch { result = "获取失败：\(error.localizedDescription)" }
    }
    private func probeSelectedModel() async {
        guard !isProbing, let model = provider.models.first(where: { $0.id == selectedProbeModelID }) else { return }
        let key = store.apiKey(for: provider)
        guard !key.isEmpty else { result = "请先配置 API Key"; return }
        isProbing = true; result = ""
        defer { isProbing = false }
        do {
            let elapsed = try await AIClient.probe(provider: provider, key: key, model: model.id)
            result = "\(model.displayName) 可用 · \(Int(elapsed * 1000)) ms"
        } catch { result = "测活失败：\(error.localizedDescription)" }
    }
}

private struct ProviderEditor: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var store: LocalStore
    @State var provider: Provider
    var onSave: (Provider) -> Void
    @State private var fetchedModels: [ModelInfo] = []
    @State private var selectedModelIDs: Set<String> = []
    @State private var isFetchingModels = false
    @State private var manualID = ""
    private var valid: Bool {
        !provider.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && provider.baseURL != nil && APIStyle(rawValue: provider.type) != nil
    }
    private func addModel() {
        let id = manualID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !id.isEmpty else { return }
        if !fetchedModels.contains(where: { $0.id == id }) { fetchedModels.append(ModelInfo(id: id)) }
        selectedModelIDs.insert(id)
        manualID = ""
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            Text("渠道设置").font(.system(size: 19, weight: .semibold))
            Form {
                TextField("名称", text: $provider.name)
                TextField("API 地址", text: $provider.apiHost)
                APIKeyInput(title: "API Key", value: $provider.apiKey)
                Picker("接口类型", selection: $provider.type) { ForEach(APIStyle.allCases) { style in Text(style.title).tag(style.rawValue) } }
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("已启用模型：\(selectedModelIDs.count)").font(.system(size: 11)).foregroundStyle(.secondary)
                        Spacer()
                        Button(isFetchingModels ? "获取中…" : "获取模型列表") { Task { await fetchModels() } }.disabled(!valid || !provider.enabled || isFetchingModels || provider.apiKey.isEmpty)
                    }
                    HStack {
                        TextField("手动输入模型 ID", text: $manualID).onSubmit { addModel() }
                        Button("添加", action: addModel).disabled(manualID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                    if !fetchedModels.isEmpty {
                        HStack {
                            Button("全选") { selectedModelIDs = Set(fetchedModels.map(\.id)) }
                            Button("全不选") { selectedModelIDs.removeAll() }
                            Text("已选 \(selectedModelIDs.count) 个").foregroundStyle(.secondary)
                        }.font(.system(size: 10))
                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: 4) {
                                ForEach(fetchedModels) { item in
                                    Toggle(item.displayName, isOn: Binding(get: { selectedModelIDs.contains(item.id) }, set: { enabled in
                                        if enabled { selectedModelIDs.insert(item.id) } else { selectedModelIDs.remove(item.id) }
                                    })).toggleStyle(.checkbox)
                                }
                            }
                        }.frame(height: 160)
                    } else {
                        Text("可直接输入模型 ID，或获取列表后勾选。")
                            .font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                }
            }.formStyle(.grouped).scrollContentBackground(.hidden)
            if !valid { Text("请填写名称、HTTP(S) 基础地址并选择接口类型。").font(.caption).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("取消") { dismiss() }
                Button("保存") {
                    addModel()
                    provider.models = fetchedModels.filter { selectedModelIDs.contains($0.id) }
                    onSave(provider)
                    dismiss()
                }.buttonStyle(.borderedProminent).disabled(!valid || isFetchingModels)
            }
        }.padding(18).onAppear {
            selectedModelIDs = Set(provider.models.map(\.id))
            fetchedModels = provider.models
        }
    }
    private func fetchModels() async {
        guard !isFetchingModels else { return }
        isFetchingModels = true
        defer { isFetchingModels = false }
        do {
            let initial = provider
            let list = try await AIClient.models(provider: initial, key: initial.apiKey)
            guard initial == provider else { return }
            guard !list.isEmpty else { throw AIClientError.empty }
            fetchedModels = ModelInfo.merging(fetchedModels, with: list)
        }
        catch { let alert = NSAlert(); alert.messageText = "无法获取模型列表"; alert.informativeText = error.localizedDescription; alert.runModal() }
    }
}

private struct PromptEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State var prompt: PromptFragment
    var onSave: (PromptFragment) -> Void
    var body: some View { VStack(alignment: .leading, spacing: 13) { Text("提示词片段").font(.system(size: 18, weight: .semibold)); TextField("名称", text: $prompt.name); TextField("分类", text: $prompt.category); TextEditor(text: $prompt.content).font(.system(size: 12)).overlay(RoundedRectangle(cornerRadius: 7).stroke(Color.primary.opacity(0.12))); HStack { Spacer(); Button("取消") { dismiss() }; Button("保存") { onSave(prompt); dismiss() }.buttonStyle(.borderedProminent) } }.padding(18) }
}

private struct APIKeyInput: View {
    var title: String
    @Binding var value: String
    @State private var isVisible = false
    @State private var didPaste = false
    @State private var didCopy = false

    var body: some View {
        HStack(spacing: 5) {
            Group {
                if isVisible {
                    TextField(title, text: $value).textContentType(.oneTimeCode)
                } else {
                    SecureField(title, text: $value).textContentType(.oneTimeCode)
                }
            }
            .textFieldStyle(.roundedBorder)
            .textSelection(.enabled)
            .frame(height: 25)

            Button(action: paste) {
                Image(systemName: didPaste ? "checkmark" : "doc.on.clipboard")
                    .frame(width: 28, height: 27).contentShape(Rectangle())
            }
            .buttonStyle(.borderless).help("从剪贴板粘贴").accessibilityLabel("粘贴 API Key")

            Button(action: copy) {
                Image(systemName: didCopy ? "checkmark" : "doc.on.doc")
                    .frame(width: 28, height: 27).contentShape(Rectangle())
            }
            .buttonStyle(.borderless).help("复制完整 API Key").accessibilityLabel("复制完整 API Key")
            .disabled(value.isEmpty)

            Button { isVisible.toggle() } label: {
                Image(systemName: isVisible ? "eye" : "eye.slash")
                    .frame(width: 28, height: 27).contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .help(isVisible ? "隐藏 API Key" : "显示 API Key")
            .accessibilityLabel(isVisible ? "隐藏 API Key" : "显示 API Key")
        }
    }

    private func paste() {
        let text = ClipboardKeyPaste.read()
        guard let text else { NSSound.beep(); return }
        value = text
        didPaste = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { didPaste = false }
    }
    private func copy() {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        guard pasteboard.setString(value, forType: .string) else { NSSound.beep(); return }
        didCopy = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { didCopy = false }
    }
}

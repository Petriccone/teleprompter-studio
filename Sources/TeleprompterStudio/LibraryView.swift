import AppKit
@preconcurrency import AVFoundation
import SwiftUI

struct RootView: View {
    @EnvironmentObject var nav: Navigator
    @EnvironmentObject var store: Store

    var body: some View {
        Group {
            switch nav.route {
            case .library:
                LibraryView()
            case .reader(let id):
                ReaderView(scriptID: id).id(id)
            case .recorder(let id):
                RecordView(scriptID: id).id(id)
            }
        }
        .tint(Brand.accent)
        .onAppear(perform: openFromArguments)
    }

    /// `--open reader|recorder|editor|recordings|settings` starts on that screen with the newest script.
    /// Used to check screens without clicking through.
    private func openFromArguments() {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: "--open"), i + 1 < args.count else { return }
        let first = store.scripts.first?.id
        switch args[i + 1] {
        case "reader": if let id = first { nav.route = .reader(id) }
        case "recorder": if let id = first { nav.route = .recorder(id) }
        case "editor": nav.editingID = first
        case "recordings": nav.section = .recordings
        case "settings": nav.section = .settings
        default: break
        }
    }
}

enum Brand {
    static let accent = Color(red: 0.38, green: 0.86, blue: 0.75)
    static let record = Color(red: 0.96, green: 0.27, blue: 0.27)
}

// MARK: - Library shell

struct LibraryView: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var nav: Navigator

    var body: some View {
        NavigationSplitView {
            List(selection: Binding(get: { nav.section }, set: { if let v = $0 { nav.section = v; nav.editingID = nil } })) {
                Section {
                    ForEach(SidebarSection.allCases) { sec in
                        Label(sec.label, systemImage: sec.icon).tag(sec)
                    }
                }
                let recents = store.recentIDs.compactMap { store.script($0) }
                if !recents.isEmpty {
                    Section("Recentes") {
                        ForEach(recents) { s in
                            Button {
                                nav.section = .scripts
                                nav.editingID = s.id
                            } label: {
                                Label(s.title, systemImage: "doc.plaintext")
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .navigationSplitViewColumnWidth(min: 200, ideal: 220, max: 280)
        } detail: {
            switch nav.section {
            case .scripts:
                if let id = nav.editingID, let binding = store.binding(for: id) {
                    EditorView(script: binding)
                } else {
                    ScriptsGrid()
                }
            case .recordings:
                RecordingsView()
            case .settings:
                SettingsView()
            }
        }
    }
}

// MARK: - Scripts grid

struct ScriptsGrid: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var nav: Navigator
    @State private var query = ""
    @State private var sort: SortOrder = .updated
    @State private var pendingDelete: Script?

    enum SortOrder: String, CaseIterable, Identifiable {
        case updated, title, created
        var id: String { rawValue }
        var label: String {
            switch self {
            case .updated: return "Editados recentemente"
            case .title: return "Nome"
            case .created: return "Criação"
            }
        }
    }

    private var visible: [Script] {
        let filtered = query.isEmpty ? store.scripts : store.scripts.filter {
            $0.title.localizedCaseInsensitiveContains(query) || $0.body.localizedCaseInsensitiveContains(query)
        }
        switch sort {
        case .updated: return filtered.sorted { $0.updated > $1.updated }
        case .title: return filtered.sorted { $0.title.localizedCompare($1.title) == .orderedAscending }
        case .created: return filtered.sorted { $0.created > $1.created }
        }
    }

    private let columns = [GridItem(.adaptive(minimum: 220, maximum: 280), spacing: 18)]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Roteiros").font(.system(size: 28, weight: .bold))
                    Text("\(store.scripts.count)").font(.system(size: 15, weight: .medium)).foregroundStyle(.secondary)
                    Spacer()
                }
                if visible.isEmpty {
                    ContentUnavailableView(query.isEmpty ? "Nenhum roteiro ainda" : "Nada encontrado",
                                           systemImage: "doc.text",
                                           description: Text(query.isEmpty ? "Crie um roteiro para começar." : "Tente outra busca."))
                        .frame(maxWidth: .infinity, minHeight: 300)
                } else {
                    LazyVGrid(columns: columns, alignment: .leading, spacing: 18) {
                        NewScriptCard { open(store.newScript().id) }
                        ForEach(visible) { s in
                            Button { open(s.id) } label: { ScriptCard(script: s) }
                                .buttonStyle(.plain)
                                .accessibilityLabel(s.title)
                                .contextMenu {
                                    Button("Abrir no editor") { open(s.id) }
                                    Button("Ler") { nav.route = .reader(s.id) }
                                    Button("Gravar") { nav.route = .recorder(s.id) }
                                    Divider()
                                    Button("Duplicar") { store.duplicate(s.id) }
                                    Button("Apagar…", role: .destructive) { pendingDelete = s }
                                }
                        }
                    }
                }
            }
            .padding(28)
        }
        .searchable(text: $query, placement: .toolbar, prompt: "Buscar roteiros")
        .toolbar {
            ToolbarItemGroup {
                Picker("Ordenar", selection: $sort) {
                    ForEach(SortOrder.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.menu)
                Button { open(store.newScript().id) } label: { Label("Novo roteiro", systemImage: "plus") }
                    .help("Novo roteiro (⌘N)")
            }
        }
        .confirmationDialog("Apagar \"\(pendingDelete?.title ?? "")\"?", isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } })) {
            Button("Apagar", role: .destructive) {
                if let s = pendingDelete { store.delete(s.id) }
                pendingDelete = nil
            }
        } message: {
            Text("Essa ação não pode ser desfeita.")
        }
    }

    private func open(_ id: UUID) {
        nav.editingID = id
        store.touch(id)
    }
}

struct NewScriptCard: View {
    let action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            VStack(spacing: 10) {
                Image(systemName: "plus").font(.system(size: 26, weight: .medium))
                Text("Novo roteiro").font(.system(size: 13, weight: .semibold))
            }
            .foregroundStyle(Brand.accent)
            .frame(maxWidth: .infinity, minHeight: 170)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Brand.accent.opacity(hover ? 0.8 : 0.4), style: StrokeStyle(lineWidth: 1.5, dash: [6, 5])))
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}

struct ScriptCard: View {
    let script: Script
    @State private var hover = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(script.body.isEmpty ? "Roteiro vazio" : script.body)
                .font(.system(size: 11.5))
                .foregroundStyle(.white.opacity(script.body.isEmpty ? 0.35 : 0.75))
                .lineLimit(5)
                .frame(maxWidth: .infinity, alignment: .topLeading)
                .frame(height: 78, alignment: .top)
                .padding(12)
                .background(RoundedRectangle(cornerRadius: 10).fill(.black.opacity(0.55)))
            Text(script.title).font(.system(size: 14, weight: .semibold)).lineLimit(1)
            HStack(spacing: 6) {
                Text("\(script.wordCount) palavras")
                Text("·")
                Text("~\(formatDuration(script.estimatedSeconds))")
                Spacer()
                Text(script.updated, format: .relative(presentation: .named))
            }
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(.white.opacity(hover ? 0.09 : 0.05)))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(.white.opacity(hover ? 0.18 : 0.08)))
        .contentShape(Rectangle())
        .onHover { hover = $0 }
        .animation(.easeOut(duration: 0.15), value: hover)
    }
}

// MARK: - Editor

struct EditorView: View {
    @Binding var script: Script
    @EnvironmentObject var store: Store
    @EnvironmentObject var nav: Navigator

    var body: some View {
        VStack(spacing: 0) {
            TextField("Título", text: $script.title)
                .textFieldStyle(.plain)
                .font(.system(size: 26, weight: .bold))
                .padding(.horizontal, 32)
                .padding(.top, 24)
                .padding(.bottom, 10)

            TextEditor(text: $script.body)
                .font(.system(size: 17))
                .lineSpacing(5)
                .scrollContentBackground(.hidden)
                .padding(.horizontal, 26)
                .padding(.vertical, 8)

            Divider()
            HStack(spacing: 14) {
                Label("\(script.wordCount) palavras", systemImage: "text.word.spacing")
                Label("~\(formatDuration(script.estimatedSeconds)) falando", systemImage: "clock")
                Text("Texto entre [colchetes] vira marcação e não conta como fala.")
                    .foregroundStyle(.tertiary)
                Spacer()
            }
            .font(.system(size: 12))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 24)
            .padding(.vertical, 10)
        }
        .toolbar {
            ToolbarItem(placement: .navigation) {
                Button { nav.editingID = nil } label: { Label("Roteiros", systemImage: "chevron.left") }
                    .help("Voltar aos roteiros")
            }
            ToolbarItemGroup {
                Button { nav.route = .reader(script.id) } label: { Label("Ler", systemImage: "play.rectangle.fill") }
                    .labelStyle(.titleAndIcon)
                    .help("Abrir no teleprompter")
                Button { nav.route = .recorder(script.id) } label: {
                    Label("Gravar", systemImage: "record.circle").foregroundStyle(Brand.record)
                }
                .labelStyle(.titleAndIcon)
                .help("Gravar com a câmera")
            }
        }
        .navigationTitle(script.title)
    }
}

// MARK: - Recordings

struct RecordingItem: Identifiable, Hashable {
    let url: URL
    let date: Date
    let size: Int64
    var id: URL { url }
}

@MainActor
final class RecordingsModel: ObservableObject {
    @Published var items: [RecordingItem] = []
    @Published var thumbs: [URL: NSImage] = [:]
    @Published var durations: [URL: Double] = [:]

    func reload(paths: [String]) {
        let fm = FileManager.default
        let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey]
        // videos the app recorded (wherever they were saved) plus the old Movies folder
        var urls = paths.map { URL(fileURLWithPath: $0) }.filter { fm.fileExists(atPath: $0.path) }
        let legacy = (try? fm.contentsOfDirectory(at: Store.recordingsDir, includingPropertiesForKeys: keys)) ?? []
        for u in legacy where !urls.contains(where: { $0.standardizedFileURL == u.standardizedFileURL }) { urls.append(u) }
        items = urls
            .filter { ["mov", "mp4", "m4v"].contains($0.pathExtension.lowercased()) }
            .map { u in
                let v = try? u.resourceValues(forKeys: Set(keys))
                return RecordingItem(url: u, date: v?.contentModificationDate ?? .distantPast, size: Int64(v?.fileSize ?? 0))
            }
            .sorted { $0.date > $1.date }
        for item in items where thumbs[item.url] == nil {
            Task { await loadMeta(item.url) }
        }
    }

    private func loadMeta(_ url: URL) async {
        let asset = AVURLAsset(url: url)
        if let d = try? await asset.load(.duration) { durations[url] = d.seconds }
        let gen = AVAssetImageGenerator(asset: asset)
        gen.appliesPreferredTrackTransform = true
        gen.maximumSize = CGSize(width: 480, height: 480)
        if let (cg, _) = try? await gen.image(at: CMTime(seconds: 0.5, preferredTimescale: 600)) {
            thumbs[url] = NSImage(cgImage: cg, size: .zero)
        }
    }

    func trash(_ item: RecordingItem, paths: [String]) {
        try? FileManager.default.trashItem(at: item.url, resultingItemURL: nil)
        reload(paths: paths)
    }
}

struct RecordingsView: View {
    @EnvironmentObject var store: Store
    @StateObject private var model = RecordingsModel()
    @State private var pendingTrash: RecordingItem?
    private let columns = [GridItem(.adaptive(minimum: 240, maximum: 320), spacing: 18)]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Gravações").font(.system(size: 28, weight: .bold))
                    Text("\(model.items.count)").font(.system(size: 15, weight: .medium)).foregroundStyle(.secondary)
                    Spacer()
                    Text("Salvando em \(store.saveFolderName)").font(.system(size: 12)).foregroundStyle(.secondary)
                    Button { NSWorkspace.shared.open(store.saveFolderURL) } label: {
                        Label("Abrir pasta", systemImage: "folder")
                    }
                }
                if model.items.isEmpty {
                    ContentUnavailableView("Nenhuma gravação ainda", systemImage: "video",
                                           description: Text("Abra um roteiro e aperte Gravar. Os vídeos vão direto para \(store.saveFolderName)."))
                        .frame(maxWidth: .infinity, minHeight: 300)
                } else {
                    LazyVGrid(columns: columns, alignment: .leading, spacing: 18) {
                        ForEach(model.items) { item in
                            RecordingCard(item: item, thumb: model.thumbs[item.url], duration: model.durations[item.url])
                                .onTapGesture(count: 2) { NSWorkspace.shared.open(item.url) }
                                .accessibilityAddTraits(.isButton)
                                .accessibilityAction { NSWorkspace.shared.open(item.url) }
                                .contextMenu {
                                    Button("Abrir") { NSWorkspace.shared.open(item.url) }
                                    Button("Mostrar no Finder") { NSWorkspace.shared.activateFileViewerSelecting([item.url]) }
                                    Divider()
                                    Button("Mover para o Lixo", role: .destructive) { pendingTrash = item }
                                }
                        }
                    }
                }
            }
            .padding(28)
        }
        .toolbar {
            Button { model.reload(paths: store.recordingPaths) } label: { Label("Atualizar", systemImage: "arrow.clockwise") }
        }
        .onAppear { model.reload(paths: store.recordingPaths) }
        .confirmationDialog("Mover \"\(pendingTrash?.url.lastPathComponent ?? "")\" para o Lixo?",
                            isPresented: Binding(get: { pendingTrash != nil }, set: { if !$0 { pendingTrash = nil } })) {
            Button("Mover para o Lixo", role: .destructive) {
                if let i = pendingTrash { model.trash(i, paths: store.recordingPaths) }
                pendingTrash = nil
            }
        }
    }
}

struct RecordingCard: View {
    let item: RecordingItem
    let thumb: NSImage?
    let duration: Double?
    @State private var hover = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack(alignment: .bottomTrailing) {
                Group {
                    if let t = thumb {
                        Image(nsImage: t).resizable().aspectRatio(contentMode: .fill)
                    } else {
                        Rectangle().fill(.black.opacity(0.5)).overlay(ProgressView().controlSize(.small))
                    }
                }
                .frame(height: 140)
                .frame(maxWidth: .infinity)
                .clipped()
                if let d = duration {
                    Text(formatDuration(Int(d.rounded())))
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .padding(.horizontal, 6).padding(.vertical, 3)
                        .background(Capsule().fill(.black.opacity(0.7)))
                        .padding(8)
                }
                if hover {
                    Image(systemName: "play.circle.fill").font(.system(size: 40))
                        .foregroundStyle(.white.opacity(0.9))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            Text(item.url.deletingPathExtension().lastPathComponent).font(.system(size: 13, weight: .semibold)).lineLimit(1)
            HStack {
                Text(item.date, format: .dateTime.day().month().hour().minute())
                Spacer()
                Text(ByteCountFormatter.string(fromByteCount: item.size, countStyle: .file))
            }
            .font(.system(size: 11)).foregroundStyle(.secondary)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(.white.opacity(hover ? 0.09 : 0.05)))
        .onHover { hover = $0 }
    }
}

// MARK: - Settings

struct SettingsView: View {
    @EnvironmentObject var store: Store

    var body: some View {
        Form {
            Section("Prévia") {
                let s = store.settings
                Text(PromptText.attributed("Assim fica o seu texto no teleprompter. [pausa] Marcações aparecem nesta cor.", settings: s))
                    .font(s.font.font(size: 26, weight: s.weight.weight))
                    .lineSpacing(26 * s.lineSpacing)
                    .padding(20)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 12).fill(s.background.color))
                    .scaleEffect(x: s.mirrorH ? -1 : 1, y: s.mirrorV ? -1 : 1)
            }
            Section("Texto") {
                Picker("Fonte", selection: $store.settings.font) {
                    ForEach(PromptFont.allCases) { Text($0.label).tag($0) }
                }
                Picker("Peso", selection: $store.settings.weight) {
                    ForEach(PromptWeight.allCases) { Text($0.label).tag($0) }
                }
                LabeledContent("Tamanho no leitor: \(Int(store.settings.fontSize)) pt") {
                    Slider(value: $store.settings.fontSize, in: 20...140)
                }
                LabeledContent("Tamanho na gravação: \(Int(store.settings.recordFontSize)) pt") {
                    Slider(value: $store.settings.recordFontSize, in: 16...80)
                }
                LabeledContent("Espaço entre linhas") { Slider(value: $store.settings.lineSpacing, in: 0...1.2) }
                LabeledContent("Largura do texto no leitor") {
                    Slider(value: Binding(get: { 1 - 2 * store.settings.margin },
                                          set: { store.settings.margin = (1 - $0) / 2 }), in: 0.2...1)
                }
                LabeledContent("Largura da caixa na gravação") {
                    Slider(value: Binding(get: { store.settings.overlayW }, set: { w in
                        let center = store.settings.overlayX + store.settings.overlayW / 2
                        store.settings.overlayW = w
                        store.settings.overlayX = min(max(0, center - w / 2), 1 - w)
                    }), in: 0.15...0.9)
                }
                Toggle("Tudo em maiúsculas", isOn: $store.settings.uppercase)
                Toggle("Espelhar na horizontal (vidro refletor)", isOn: $store.settings.mirrorH)
                Toggle("Espelhar na vertical", isOn: $store.settings.mirrorV)
                Toggle("Mostrar linha de leitura", isOn: $store.settings.showGuide)
                LabeledContent("Posição da linha de leitura") { Slider(value: $store.settings.guidePosition, in: 0.1...0.6) }
            }
            Section("Cores") {
                ThemeStrip()
                ColorPicker("Texto", selection: colorBinding(\.textColor))
                ColorPicker("Marcações [entre colchetes]", selection: colorBinding(\.cueColor))
                ColorPicker("Fundo", selection: colorBinding(\.background))
            }
            Section("Rolagem") {
                Picker("Modo", selection: $store.settings.scrollMode) {
                    ForEach(ScrollMode.allCases) { Text($0.label).tag($0) }
                }
                LabeledContent("Velocidade: \(Int(store.settings.speed))") { Slider(value: $store.settings.speed, in: 10...320) }
                LabeledContent("Duração no modo por tempo") { DurationPicker(seconds: $store.settings.targetSeconds).environment(\.colorScheme, .dark) }
                Picker("Contagem regressiva", selection: $store.settings.countdown) {
                    Text("Desligada").tag(0); Text("3 s").tag(3); Text("5 s").tag(5); Text("10 s").tag(10)
                }
                Toggle("Esconder controles enquanto rola", isOn: $store.settings.hideControlsWhileScrolling)
                Toggle("Mostrar progresso", isOn: $store.settings.showProgress)
                Toggle("Juntar linhas em branco repetidas", isOn: $store.settings.removeExtraBreaks)
            }
            Section("Gravação") {
                Toggle("Rolar o texto junto com a gravação", isOn: $store.settings.syncWithRecording)
                Toggle("Espelhar a prévia da câmera", isOn: $store.settings.mirrorPreview)
                Picker("Qualidade", selection: $store.settings.quality) {
                    ForEach(CaptureQuality.allCases) { Text($0.label).tag($0) }
                }
                LabeledContent("Salvar vídeos em") {
                    HStack {
                        Text(store.saveFolderName).foregroundStyle(.secondary)
                        Button("Escolher pasta…") { chooseFolder() }
                        if store.settings.saveFolder != nil {
                            Button("Usar a padrão") { store.settings.saveFolder = nil }
                                .help("~/Teleprompter Studio")
                        }
                        Button { NSWorkspace.shared.open(store.saveFolderURL) } label: { Image(systemName: "folder") }
                            .help("Abrir a pasta")
                    }
                }
            }
            Section("Janela") {
                Toggle("Manter o leitor acima das outras janelas", isOn: $store.settings.keepOnTop)
                LabeledContent("Fundo do leitor: \(Int(store.settings.backgroundOpacity * 100))%") {
                    Slider(value: $store.settings.backgroundOpacity, in: 0.2...1)
                }
                Text("Com o fundo transparente dá para ler por cima de outra janela, como uma chamada de vídeo.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Section("Atalhos no leitor e na gravação") {
                shortcut("Play / pausa", "Espaço")
                shortcut("Gravar / parar", "R")
                shortcut("Mais rápido / mais devagar", "↑  ↓")
                shortcut("Voltar / avançar um trecho", "←  →")
                shortcut("Voltar ao início", "Home")
                shortcut("Texto maior / menor", "+  −")
                shortcut("Coluna mais estreita / mais larga", "[  ]")
                shortcut("Espelhar", "M")
                shortcut("Tela cheia", "F")
                shortcut("Sair", "Esc")
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Ajustes")
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Salvar aqui"
        panel.directoryURL = store.saveFolderURL
        if panel.runModal() == .OK, let url = panel.url {
            store.settings.saveFolder = url.standardizedFileURL == Store.defaultSaveDir.standardizedFileURL ? nil : url.path
        }
    }

    private func shortcut(_ label: String, _ keys: String) -> some View {
        LabeledContent(label) {
            Text(keys).font(.system(size: 12, weight: .semibold, design: .monospaced))
                .padding(.horizontal, 8).padding(.vertical, 3)
                .background(RoundedRectangle(cornerRadius: 5).fill(.white.opacity(0.08)))
        }
    }

    private func colorBinding(_ key: WritableKeyPath<PrompterSettings, RGBA>) -> Binding<Color> {
        Binding(
            get: { store.settings[keyPath: key].color },
            set: { store.settings[keyPath: key] = RGBA(color: $0); store.settings.themeID = "custom" })
    }
}

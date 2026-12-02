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
                    Section("Recents") {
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
            case .updated: return "Recently edited"
            case .title: return "Name"
            case .created: return "Created"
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
                    Text("Scripts").font(.system(size: 28, weight: .bold))
                    Text("\(store.scripts.count)").font(.system(size: 15, weight: .medium)).foregroundStyle(.secondary)
                    Spacer()
                }
                if visible.isEmpty {
                    ContentUnavailableView(query.isEmpty ? "No scripts yet" : "No results",
                                           systemImage: "doc.text",
                                           description: Text(query.isEmpty ? "Create a script to get started." : "Try a different search."))
                        .frame(maxWidth: .infinity, minHeight: 300)
                } else {
                    LazyVGrid(columns: columns, alignment: .leading, spacing: 18) {
                        NewScriptCard { open(store.newScript().id) }
                        ForEach(visible) { s in
                            Button { open(s.id) } label: { ScriptCard(script: s) }
                                .buttonStyle(.plain)
                                .accessibilityLabel(s.title)
                                .contextMenu {
                                    Button("Open in editor") { open(s.id) }
                                    Button("Read") { nav.route = .reader(s.id) }
                                    Button("Record") { nav.route = .recorder(s.id) }
                                    Divider()
                                    Button("Duplicate") { store.duplicate(s.id) }
                                    Button("Delete…", role: .destructive) { pendingDelete = s }
                                }
                        }
                    }
                }
            }
            .padding(28)
        }
        .searchable(text: $query, placement: .toolbar, prompt: "Search scripts")
        .toolbar {
            ToolbarItemGroup {
                Picker("Sort", selection: $sort) {
                    ForEach(SortOrder.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.menu)
                Button { open(store.newScript().id) } label: { Label("New Script", systemImage: "plus") }
                    .help("New script (⌘N)")
            }
        }
        .confirmationDialog("Delete \"\(pendingDelete?.title ?? "")\"?", isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } })) {
            Button("Delete", role: .destructive) {
                if let s = pendingDelete { store.delete(s.id) }
                pendingDelete = nil
            }
        } message: {
            Text("This can't be undone.")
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
                Text("New Script").font(.system(size: 13, weight: .semibold))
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
            Text(script.body.isEmpty ? "Empty script" : script.body)
                .font(.system(size: 11.5))
                .foregroundStyle(.white.opacity(script.body.isEmpty ? 0.35 : 0.75))
                .lineLimit(5)
                .frame(maxWidth: .infinity, alignment: .topLeading)
                .frame(height: 78, alignment: .top)
                .padding(12)
                .background(RoundedRectangle(cornerRadius: 10).fill(.black.opacity(0.55)))
            Text(script.title).font(.system(size: 14, weight: .semibold)).lineLimit(1)
            HStack(spacing: 6) {
                Text("\(script.wordCount) words")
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
            TextField("Title", text: $script.title)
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
                Label("\(script.wordCount) words", systemImage: "text.word.spacing")
                Label("~\(formatDuration(script.estimatedSeconds)) spoken", systemImage: "clock")
                Text("Text in [brackets] is a note and isn't counted as speech.")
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
                Button { nav.editingID = nil } label: { Label("Scripts", systemImage: "chevron.left") }
                    .help("Back to scripts")
            }
            ToolbarItemGroup {
                Button { nav.route = .reader(script.id) } label: { Label("Read", systemImage: "play.rectangle.fill") }
                    .labelStyle(.titleAndIcon)
                    .help("Open in teleprompter")
                Button { nav.route = .recorder(script.id) } label: {
                    Label("Record", systemImage: "record.circle").foregroundStyle(Brand.record)
                }
                .labelStyle(.titleAndIcon)
                .help("Record with the camera")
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
                    Text("Recordings").font(.system(size: 28, weight: .bold))
                    Text("\(model.items.count)").font(.system(size: 15, weight: .medium)).foregroundStyle(.secondary)
                    Spacer()
                    Text("Saving to \(store.saveFolderName)").font(.system(size: 12)).foregroundStyle(.secondary)
                    Button { NSWorkspace.shared.open(store.saveFolderURL) } label: {
                        Label("Open folder", systemImage: "folder")
                    }
                }
                if model.items.isEmpty {
                    ContentUnavailableView("No recordings yet", systemImage: "video",
                                           description: Text("Open a script and press Record. Videos are saved to \(store.saveFolderName)."))
                        .frame(maxWidth: .infinity, minHeight: 300)
                } else {
                    LazyVGrid(columns: columns, alignment: .leading, spacing: 18) {
                        ForEach(model.items) { item in
                            RecordingCard(item: item, thumb: model.thumbs[item.url], duration: model.durations[item.url])
                                .onTapGesture(count: 2) { NSWorkspace.shared.open(item.url) }
                                .accessibilityAddTraits(.isButton)
                                .accessibilityAction { NSWorkspace.shared.open(item.url) }
                                .contextMenu {
                                    Button("Open") { NSWorkspace.shared.open(item.url) }
                                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([item.url]) }
                                    Divider()
                                    Button("Move to Trash", role: .destructive) { pendingTrash = item }
                                }
                        }
                    }
                }
            }
            .padding(28)
        }
        .toolbar {
            Button { model.reload(paths: store.recordingPaths) } label: { Label("Refresh", systemImage: "arrow.clockwise") }
        }
        .onAppear { model.reload(paths: store.recordingPaths) }
        .confirmationDialog("Move \"\(pendingTrash?.url.lastPathComponent ?? "")\" to the Trash?",
                            isPresented: Binding(get: { pendingTrash != nil }, set: { if !$0 { pendingTrash = nil } })) {
            Button("Move to Trash", role: .destructive) {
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
            Section("Preview") {
                let s = store.settings
                Text(PromptText.attributed("This is how your text looks in the teleprompter. [pause] Notes show in this color.", settings: s))
                    .font(s.font.font(size: 26, weight: s.weight.weight))
                    .lineSpacing(26 * s.lineSpacing)
                    .padding(20)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 12).fill(s.background.color))
                    .scaleEffect(x: s.mirrorH ? -1 : 1, y: s.mirrorV ? -1 : 1)
            }
            Section("Text") {
                Picker("Font", selection: $store.settings.font) {
                    ForEach(PromptFont.allCases) { Text($0.label).tag($0) }
                }
                Picker("Weight", selection: $store.settings.weight) {
                    ForEach(PromptWeight.allCases) { Text($0.label).tag($0) }
                }
                LabeledContent("Reader size: \(Int(store.settings.fontSize)) pt") {
                    Slider(value: $store.settings.fontSize, in: 20...140)
                }
                LabeledContent("Recording size: \(Int(store.settings.recordFontSize)) pt") {
                    Slider(value: $store.settings.recordFontSize, in: 16...80)
                }
                LabeledContent("Line spacing") { Slider(value: $store.settings.lineSpacing, in: 0...1.2) }
                LabeledContent("Reader text width") {
                    Slider(value: Binding(get: { 1 - 2 * store.settings.margin },
                                          set: { store.settings.margin = (1 - $0) / 2 }), in: 0.2...1)
                }
                LabeledContent("Recording box width") {
                    Slider(value: Binding(get: { store.settings.overlayW }, set: { w in
                        let center = store.settings.overlayX + store.settings.overlayW / 2
                        store.settings.overlayW = w
                        store.settings.overlayX = min(max(0, center - w / 2), 1 - w)
                    }), in: 0.15...0.9)
                }
                Toggle("All uppercase", isOn: $store.settings.uppercase)
                Toggle("Mirror horizontally (beam splitter glass)", isOn: $store.settings.mirrorH)
                Toggle("Mirror vertically", isOn: $store.settings.mirrorV)
                Toggle("Show reading line", isOn: $store.settings.showGuide)
                LabeledContent("Reading line position") { Slider(value: $store.settings.guidePosition, in: 0.1...0.6) }
            }
            Section("Colors") {
                ThemeStrip()
                ColorPicker("Text", selection: colorBinding(\.textColor))
                ColorPicker("Notes [in brackets]", selection: colorBinding(\.cueColor))
                ColorPicker("Background", selection: colorBinding(\.background))
            }
            Section("Scrolling") {
                Picker("Mode", selection: $store.settings.scrollMode) {
                    ForEach(ScrollMode.allCases) { Text($0.label).tag($0) }
                }
                LabeledContent("Speed: \(Int(store.settings.speed))") { Slider(value: $store.settings.speed, in: 10...320) }
                LabeledContent("Duration in timed mode") { DurationPicker(seconds: $store.settings.targetSeconds).environment(\.colorScheme, .dark) }
                Picker("Countdown", selection: $store.settings.countdown) {
                    Text("Off").tag(0); Text("3 s").tag(3); Text("5 s").tag(5); Text("10 s").tag(10)
                }
                Toggle("Hide controls while scrolling", isOn: $store.settings.hideControlsWhileScrolling)
                Toggle("Show progress", isOn: $store.settings.showProgress)
                Toggle("Merge repeated blank lines", isOn: $store.settings.removeExtraBreaks)
            }
            Section("Recording") {
                Toggle("Scroll the text along with the recording", isOn: $store.settings.syncWithRecording)
                Toggle("Mirror the camera preview", isOn: $store.settings.mirrorPreview)
                Picker("Quality", selection: $store.settings.quality) {
                    ForEach(CaptureQuality.allCases) { Text($0.label).tag($0) }
                }
                LabeledContent("Save videos to") {
                    HStack {
                        Text(store.saveFolderName).foregroundStyle(.secondary)
                        Button("Choose Folder…") { chooseFolder() }
                        if store.settings.saveFolder != nil {
                            Button("Use default") { store.settings.saveFolder = nil }
                                .help("~/Teleprompter Studio")
                        }
                        Button { NSWorkspace.shared.open(store.saveFolderURL) } label: { Image(systemName: "folder") }
                            .help("Open folder")
                    }
                }
            }
            Section("Window") {
                Toggle("Keep the reader above other windows", isOn: $store.settings.keepOnTop)
                LabeledContent("Reader background: \(Int(store.settings.backgroundOpacity * 100))%") {
                    Slider(value: $store.settings.backgroundOpacity, in: 0.2...1)
                }
                Text("With a transparent background you can read on top of another window, like a video call.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Section("Shortcuts in the reader and recorder") {
                shortcut("Play / pause", "Space")
                shortcut("Record / stop", "R")
                shortcut("Faster / slower", "↑  ↓")
                shortcut("Jump back / ahead", "←  →")
                shortcut("Back to start", "Home")
                shortcut("Larger / smaller text", "+  −")
                shortcut("Narrower / wider column", "[  ]")
                shortcut("Mirror", "M")
                shortcut("Full screen", "F")
                shortcut("Exit", "Esc")
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Settings")
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Save Here"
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

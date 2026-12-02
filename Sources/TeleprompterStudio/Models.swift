import AppKit
import SwiftUI

// MARK: - Script

struct Script: Identifiable, Codable, Hashable {
    var id = UUID()
    var title: String
    var body: String
    var created = Date()
    var updated = Date()

    var wordCount: Int {
        Script.readableText(body).split { $0.isWhitespace || $0.isNewline }.count
    }

    /// Spoken text only: drops [stage directions].
    static func readableText(_ text: String) -> String {
        text.replacingOccurrences(of: "\\[[^\\]]*\\]", with: " ", options: .regularExpression)
    }

    /// Estimated reading time at a natural pace (150 words per minute).
    var estimatedSeconds: Int { Int((Double(wordCount) / 150.0 * 60.0).rounded()) }
}

func formatDuration(_ seconds: Int) -> String {
    let s = max(0, seconds)
    return String(format: "%d:%02d", s / 60, s % 60)
}

// MARK: - Colors and themes

struct RGBA: Codable, Hashable {
    var r: Double, g: Double, b: Double, a: Double

    init(_ r: Double, _ g: Double, _ b: Double, _ a: Double = 1) {
        self.r = r; self.g = g; self.b = b; self.a = a
    }

    init(hex: UInt32) {
        self.init(Double((hex >> 16) & 0xFF) / 255, Double((hex >> 8) & 0xFF) / 255, Double(hex & 0xFF) / 255)
    }

    init(color: Color) {
        let ns = NSColor(color).usingColorSpace(.sRGB) ?? .white
        self.init(Double(ns.redComponent), Double(ns.greenComponent), Double(ns.blueComponent), Double(ns.alphaComponent))
    }

    var color: Color { Color(.sRGB, red: r, green: g, blue: b, opacity: a) }
}

struct PromptTheme: Identifiable, Hashable {
    let id: String
    let name: String
    let background: RGBA
    let text: RGBA
    let cue: RGBA

    static let all: [PromptTheme] = [
        PromptTheme(id: "studio", name: "Estúdio", background: RGBA(hex: 0x000000), text: RGBA(hex: 0xF5F5F2), cue: RGBA(hex: 0xF5A524)),
        PromptTheme(id: "night", name: "Noite", background: RGBA(hex: 0x111A33), text: RGBA(hex: 0xEEF2FF), cue: RGBA(hex: 0x5EEAD4)),
        PromptTheme(id: "paper", name: "Papel", background: RGBA(hex: 0xEDE7D3), text: RGBA(hex: 0x2F2A22), cue: RGBA(hex: 0xB4532A)),
        PromptTheme(id: "light", name: "Claro", background: RGBA(hex: 0xF4F4F5), text: RGBA(hex: 0x111113), cue: RGBA(hex: 0x2563EB)),
        PromptTheme(id: "amethyst", name: "Ametista", background: RGBA(hex: 0x23103A), text: RGBA(hex: 0xF3ECFF), cue: RGBA(hex: 0xF0ABFC)),
        PromptTheme(id: "matrix", name: "Terminal", background: RGBA(hex: 0x050A06), text: RGBA(hex: 0xB8F5C8), cue: RGBA(hex: 0xFDE68A)),
    ]
}

enum ScrollMode: String, Codable, CaseIterable, Identifiable {
    case voice, fixed, timed
    var id: String { rawValue }
    var label: String {
        switch self {
        case .voice: return "Voz"
        case .fixed: return "Velocidade"
        case .timed: return "Por tempo"
        }
    }
}

enum PromptFont: String, Codable, CaseIterable, Identifiable {
    case system, rounded, serif, mono, avenir, helvetica
    var id: String { rawValue }
    var label: String {
        switch self {
        case .system: return "SF Pro"
        case .rounded: return "SF Pro Rounded"
        case .serif: return "New York"
        case .mono: return "SF Mono"
        case .avenir: return "Avenir Next"
        case .helvetica: return "Helvetica Neue"
        }
    }
    func font(size: CGFloat, weight: Font.Weight) -> Font {
        switch self {
        case .system: return .system(size: size, weight: weight, design: .default)
        case .rounded: return .system(size: size, weight: weight, design: .rounded)
        case .serif: return .system(size: size, weight: weight, design: .serif)
        case .mono: return .system(size: size, weight: weight, design: .monospaced)
        case .avenir: return .custom("Avenir Next", size: size).weight(weight)
        case .helvetica: return .custom("Helvetica Neue", size: size).weight(weight)
        }
    }
}

enum PromptWeight: String, Codable, CaseIterable, Identifiable {
    case regular, medium, semibold, bold
    var id: String { rawValue }
    var label: String {
        switch self {
        case .regular: return "Normal"
        case .medium: return "Média"
        case .semibold: return "Seminegrito"
        case .bold: return "Negrito"
        }
    }
    var weight: Font.Weight {
        switch self {
        case .regular: return .regular
        case .medium: return .medium
        case .semibold: return .semibold
        case .bold: return .bold
        }
    }
}

enum CaptureQuality: String, Codable, CaseIterable, Identifiable {
    case uhd4K, hd1080, hd720
    var id: String { rawValue }
    var label: String {
        switch self {
        case .uhd4K: return "4K (se a câmera suportar)"
        case .hd1080: return "1080p"
        case .hd720: return "720p"
        }
    }
}

// MARK: - Settings

struct PrompterSettings: Codable, Equatable {
    // Text
    var fontSize: Double = 54
    var recordFontSize: Double = 30
    var lineSpacing: Double = 0.35
    var margin: Double = 0.1
    var font: PromptFont = .system
    var weight: PromptWeight = .semibold
    var uppercase = false
    var mirrorH = false
    var mirrorV = false
    var showGuide = true
    var guidePosition: Double = 0.14

    // Colors
    var themeID = "studio"
    var background = PromptTheme.all[0].background
    var textColor = PromptTheme.all[0].text
    var cueColor = PromptTheme.all[0].cue

    // Scrolling
    var speed: Double = 70
    var scrollMode: ScrollMode = .fixed
    var targetSeconds: Double = 120
    var countdown = 3
    var hideControlsWhileScrolling = true
    var syncWithRecording = true
    var showProgress = true
    var removeExtraBreaks = false
    var voiceLanguage = "pt-BR"

    // Window
    var keepOnTop = false
    var backgroundOpacity: Double = 1

    // Recording
    var overlayX: Double = 0.22
    var overlayY: Double = 0
    var overlayW: Double = 0.56
    var overlayH: Double = 0.3
    var overlayOpacity: Double = 0.6
    var mirrorPreview = true
    var quality: CaptureQuality = .hd1080
    var cameraID: String?
    /// Where new recordings are saved. nil = the Desktop.
    var saveFolder: String?
    var micID: String?

    mutating func apply(_ theme: PromptTheme) {
        themeID = theme.id
        background = theme.background
        textColor = theme.text
        cueColor = theme.cue
    }
}

// MARK: - Persistence

@MainActor
final class Store: ObservableObject {
    @Published var scripts: [Script] = [] { didSet { scheduleSave() } }
    @Published var settings = PrompterSettings() { didSet { scheduleSave() } }
    @Published var recentIDs: [UUID] = [] { didSet { scheduleSave() } }
    /// Every video recorded by the app, wherever it was saved (newest first).
    @Published var recordingPaths: [String] = [] { didSet { scheduleSave() } }

    static let desktopDir = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask)[0]

    /// Default home for recordings: ~/Teleprompter Studio, created on first use.
    static let defaultSaveDir = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Teleprompter Studio", isDirectory: true)

    private static func usable(_ url: URL) -> Bool {
        (try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)) != nil
    }

    /// Folder new recordings go to (~/Teleprompter Studio unless another was chosen).
    var saveFolderURL: URL {
        if let path = settings.saveFolder {
            let url = URL(fileURLWithPath: path, isDirectory: true)
            if Store.usable(url) { return url }
        }
        return Store.usable(Store.defaultSaveDir) ? Store.defaultSaveDir : Store.desktopDir
    }

    var saveFolderName: String {
        let url = saveFolderURL.standardizedFileURL
        if url == Store.desktopDir.standardizedFileURL { return "Mesa (Desktop)" }
        if url.deletingLastPathComponent() == FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL {
            return "~/" + url.lastPathComponent
        }
        return url.lastPathComponent
    }

    func addRecording(_ url: URL) {
        recordingPaths.removeAll { $0 == url.path }
        recordingPaths.insert(url.path, at: 0)
    }

    static let supportDir: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("Teleprompter Studio", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    static let recordingsDir: URL = {
        let base = FileManager.default.urls(for: .moviesDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("Teleprompter Studio", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    private var scriptsURL: URL { Store.supportDir.appendingPathComponent("scripts.json") }
    private var settingsURL: URL { Store.supportDir.appendingPathComponent("settings.json") }
    private var recentsURL: URL { Store.supportDir.appendingPathComponent("recents.json") }
    private var recordingsURL: URL { Store.supportDir.appendingPathComponent("recordings.json") }
    private var saveWork: DispatchWorkItem?
    private var loading = true

    init() {
        let dec = JSONDecoder()
        if let data = try? Data(contentsOf: scriptsURL) {
            if let list = try? dec.decode([Script].self, from: data) {
                scripts = list
            } else {
                // never overwrite a file we couldn't read: keep a copy before starting fresh
                Store.backup(scriptsURL)
                scripts = [Store.sample]
            }
        } else {
            scripts = [Store.sample]
        }
        if let data = try? Data(contentsOf: settingsURL) {
            if let s = Store.decodeMergingDefaults(PrompterSettings(), from: data) {
                settings = s
            } else {
                Store.backup(settingsURL)
            }
        }
        if let data = try? Data(contentsOf: recordingsURL), let r = try? dec.decode([String].self, from: data) {
            recordingPaths = r
        }
        if let data = try? Data(contentsOf: recentsURL), let r = try? dec.decode([UUID].self, from: data) {
            recentIDs = r
        }
        loading = false
    }

    private static func backup(_ url: URL) {
        let stamp = Int(Date().timeIntervalSince1970)
        let dest = url.deletingPathExtension().appendingPathExtension("unreadable-\(stamp).json")
        try? FileManager.default.copyItem(at: url, to: dest)
    }

    /// Decodes saved JSON on top of the defaults, so a new setting added later doesn't reset the rest.
    static func decodeMergingDefaults<T: Codable>(_ defaults: T, from data: Data) -> T? {
        guard let base = try? JSONSerialization.jsonObject(with: JSONEncoder().encode(defaults)) as? [String: Any],
              let saved = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        let merged = base.merging(saved) { _, new in new }
        guard let mergedData = try? JSONSerialization.data(withJSONObject: merged) else { return nil }
        return try? JSONDecoder().decode(T.self, from: mergedData)
    }

    private func scheduleSave() {
        guard !loading else { return }
        saveWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.saveNow() }
        saveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
    }

    func saveNow() {
        let enc = JSONEncoder()
        enc.outputFormatting = .prettyPrinted
        try? enc.encode(scripts).write(to: scriptsURL, options: .atomic)
        try? enc.encode(settings).write(to: settingsURL, options: .atomic)
        try? enc.encode(recentIDs).write(to: recentsURL, options: .atomic)
        try? enc.encode(recordingPaths).write(to: recordingsURL, options: .atomic)
    }

    func script(_ id: UUID) -> Script? { scripts.first { $0.id == id } }

    func binding(for id: UUID) -> Binding<Script>? {
        guard scripts.contains(where: { $0.id == id }) else { return nil }
        return Binding(
            get: { self.scripts.first { $0.id == id } ?? Script(title: "", body: "") },
            set: { new in
                if let i = self.scripts.firstIndex(where: { $0.id == id }) {
                    var s = new
                    s.updated = Date()
                    self.scripts[i] = s
                }
            })
    }

    @discardableResult
    func newScript() -> Script {
        let n = scripts.count + 1
        let s = Script(title: "Roteiro \(n)", body: "")
        scripts.insert(s, at: 0)
        return s
    }

    func duplicate(_ id: UUID) {
        guard let s = script(id) else { return }
        var copy = s
        copy.id = UUID()
        copy.title = s.title + " (cópia)"
        copy.created = Date()
        copy.updated = Date()
        scripts.insert(copy, at: 0)
    }

    func delete(_ id: UUID) {
        scripts.removeAll { $0.id == id }
        recentIDs.removeAll { $0 == id }
    }

    func touch(_ id: UUID) {
        recentIDs.removeAll { $0 == id }
        recentIDs.insert(id, at: 0)
        if recentIDs.count > 6 { recentIDs = Array(recentIDs.prefix(6)) }
    }

    static let sample = Script(
        title: "Bem-vindo",
        body: """
        Olá! Este é o seu teleprompter. [respire e sorria]

        Escreva ou cole o seu roteiro no editor. O texto entre colchetes aparece em outra cor e serve para marcações que você não lê em voz alta.

        Aperte Ler para ensaiar com o texto em tela cheia, ou Gravar para abrir a câmera com o roteiro rolando perto da lente.

        Use a barra de espaço para pausar, as setas para cima e para baixo para mudar a velocidade, e as setas laterais para voltar ou avançar um trecho. [pausa]

        Boa gravação!
        """)
}

// MARK: - Navigation

enum Route: Equatable {
    case library
    case reader(UUID)
    case recorder(UUID)
}

@MainActor
final class Navigator: ObservableObject {
    @Published var route: Route = .library
    @Published var section: SidebarSection = .scripts
    @Published var editingID: UUID?
}

enum SidebarSection: String, Hashable, CaseIterable, Identifiable {
    case scripts, recordings, settings
    var id: String { rawValue }
    var label: String {
        switch self {
        case .scripts: return "Roteiros"
        case .recordings: return "Gravações"
        case .settings: return "Ajustes"
        }
    }
    var icon: String {
        switch self {
        case .scripts: return "doc.text"
        case .recordings: return "video"
        case .settings: return "slider.horizontal.3"
        }
    }
}

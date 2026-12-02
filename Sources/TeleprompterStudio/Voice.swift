import AppKit
@preconcurrency import AVFoundation
@preconcurrency import Speech
import SwiftUI

/// Voice tracking diary at ~/Library/Application Support/Teleprompter Studio/voice.log.
enum VoiceLog {
    static let url: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Teleprompter Studio/voice.log")
    static func write(_ message: String) {
        let line = "\(ISO8601DateFormatter().string(from: Date())) \(message)\n"
        if let h = try? FileHandle(forWritingTo: url) {
            h.seekToEndOfFile(); h.write(Data(line.utf8)); try? h.close()
        } else {
            try? Data(line.utf8).write(to: url)
        }
    }
}

// MARK: - Script words

struct ScriptWord {
    let norm: String
    let range: NSRange
}

enum VoiceText {
    /// Lowercase, no accents, letters and digits only: "Você," -> "voce".
    static func normalize(_ s: String) -> String {
        s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .filter { $0.isLetter || $0.isNumber }
    }

    /// Spoken words of the displayed text, skipping [stage directions].
    static func words(in display: String) -> [ScriptWord] {
        let ns = display as NSString
        let full = NSRange(location: 0, length: ns.length)
        var cues: [NSRange] = []
        if let re = try? NSRegularExpression(pattern: "\\[[^\\]]*\\]?") {
            cues = re.matches(in: display, range: full).map(\.range)
        }
        var out: [ScriptWord] = []
        ns.enumerateSubstrings(in: full, options: .byWords) { sub, r, _, _ in
            guard let sub else { return }
            if cues.contains(where: { NSIntersectionRange($0, r).length > 0 }) { return }
            let n = normalize(sub)
            if !n.isEmpty { out.append(ScriptWord(norm: n, range: r)) }
        }
        return out
    }

    static func similar(_ a: String, _ b: String) -> Bool {
        if a == b { return true }
        let la = a.count, lb = b.count
        // partial results often cut the last word short
        if min(la, lb) >= 5 && abs(la - lb) <= 3 && (a.hasPrefix(b) || b.hasPrefix(a)) { return true }
        if la >= 4 && lb >= 4 && abs(la - lb) <= 1 { return levenshtein(a, b) <= (max(la, lb) >= 8 ? 2 : 1) }
        return false
    }

    static func levenshtein(_ a: String, _ b: String) -> Int {
        let x = Array(a), y = Array(b)
        if x.isEmpty { return y.count }
        if y.isEmpty { return x.count }
        var prev = Array(0...y.count)
        var cur = [Int](repeating: 0, count: y.count + 1)
        for i in 1...x.count {
            cur[0] = i
            for j in 1...y.count {
                cur[j] = min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + (x[i - 1] == y[j - 1] ? 0 : 1))
            }
            swap(&prev, &cur)
        }
        return prev[y.count]
    }
}

// MARK: - Matcher

/// Finds where in the script the speaker is, from the last words heard.
struct VoiceMatcher {
    var words: [ScriptWord] = []
    /// Index of the next word we expect to hear.
    var cursor = 0

    /// Returns the index of the script word that matches the end of `heard`, or nil.
    mutating func locate(heard: [String]) -> Int? {
        guard !words.isEmpty else { return nil }
        let tail = Array(heard.suffix(6))
        guard let last = tail.last else { return nil }

        // a single word only counts if it is distinctive and right where we expect it
        if tail.count == 1 {
            guard last.count >= 4 else { return nil }
            for i in cursor..<min(words.count, cursor + 3) where VoiceText.similar(words[i].norm, last) {
                cursor = i + 1
                return i
            }
            return nil
        }

        let lo = max(0, cursor - 12)
        let hi = min(words.count - 1, cursor + 45)
        guard lo <= hi else { return nil }
        var best: (score: Double, end: Int, lcs: Int, distinctive: Bool)?
        for end in lo...hi {
            // the candidate must end on one of the last two words heard
            let lastHits = VoiceText.similar(words[end].norm, last)
            let prevHits = tail.count >= 2 && VoiceText.similar(words[end].norm, tail[tail.count - 2])
            guard lastHits || prevHits else { continue }
            let start = max(0, end - tail.count - 4)
            let (aligned, lcs) = Self.align(tail, words[start...end].map(\.norm))
            let needed = Double(min(3, tail.count)) - 0.5
            guard aligned >= needed else { continue }
            // prefer tight matches, then positions close to (and just ahead of) where we were
            let distance = Double(end - cursor)
            let penalty = distance >= 0 ? distance * 0.06 : -distance * 0.1
            let score = aligned + (lastHits ? 0.5 : 0) - penalty
            let distinctive = words[end].norm.count >= 5 && lastHits
            if best == nil || score > best!.score { best = (score, end, lcs, distinctive) }
        }
        guard let found = best else { return nil }
        // going backwards needs strong evidence (the speaker re-read a sentence)
        if found.end < cursor - 1 && found.score < 3.5 { return nil }
        // a big jump ahead on two common words ("que o") is usually a false match
        if found.end > cursor + 5 && found.lcs < 3 && !found.distinctive { return nil }
        cursor = found.end + 1
        return found.end
    }

    /// Aligns what was heard (a) with the end of a script stretch (b), both ending on their last word.
    /// Matches score +1; a script word skipped costs 0.6 (people don't skip words when reading);
    /// a heard word with no script match costs 0.25 (the recognizer repeats or invents words).
    /// Returns the score and the number of matched words.
    static func align(_ a: [String], _ b: [String]) -> (Double, Int) {
        if a.isEmpty || b.isEmpty { return (0, 0) }
        let n = a.count, m = b.count
        var score = Array(repeating: Array(repeating: 0.0, count: m + 1), count: n + 1)
        var hits = Array(repeating: Array(repeating: 0, count: m + 1), count: n + 1)
        for i in 1...n {
            for j in 1...m {
                var best = 0.0, bestHits = 0 // local: an alignment may start anywhere
                if VoiceText.similar(a[i - 1], b[j - 1]), score[i - 1][j - 1] + 1 > best {
                    best = score[i - 1][j - 1] + 1; bestHits = hits[i - 1][j - 1] + 1
                }
                if score[i - 1][j] - 0.25 > best { best = score[i - 1][j] - 0.25; bestHits = hits[i - 1][j] }
                if score[i][j - 1] - 0.6 > best { best = score[i][j - 1] - 0.6; bestHits = hits[i][j - 1] }
                score[i][j] = best; hits[i][j] = bestHits
            }
        }
        return (score[n][m], hits[n][m])
    }

    static func lcs(_ a: [String], _ b: [String]) -> Int {
        if a.isEmpty || b.isEmpty { return 0 }
        var dp = Array(repeating: Array(repeating: 0, count: b.count + 1), count: a.count + 1)
        for i in 1...a.count {
            for j in 1...b.count {
                dp[i][j] = VoiceText.similar(a[i - 1], b[j - 1]) ? dp[i - 1][j - 1] + 1 : max(dp[i - 1][j], dp[i][j - 1])
            }
        }
        return dp[a.count][b.count]
    }
}

// MARK: - Layout

/// Lays the text out the way the prompter does, to find the height of a given word.
final class TextMeasure {
    private let storage: NSTextStorage
    private let layout = NSLayoutManager()
    private let container: NSTextContainer
    let key: String

    init(text: String, font: NSFont, width: CGFloat, lineSpacing: CGFloat, key: String) {
        self.key = key
        let style = NSMutableParagraphStyle()
        style.lineSpacing = lineSpacing
        storage = NSTextStorage(string: text, attributes: [.font: font, .paragraphStyle: style])
        container = NSTextContainer(size: NSSize(width: width, height: .greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        layout.addTextContainer(container)
        storage.addLayoutManager(layout)
        layout.ensureLayout(for: container)
    }

    func top(of range: NSRange) -> CGFloat { position(of: range).y }

    /// Where a word sits: its line's top plus how far along the line it is (so motion stays
    /// continuous inside a line), and that line's height.
    func position(of range: NSRange) -> (y: CGFloat, lineHeight: CGFloat) {
        let glyphs = layout.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
        guard glyphs.location != NSNotFound, glyphs.location < layout.numberOfGlyphs else { return (0, 40) }
        var lineRange = NSRange()
        let rect = layout.lineFragmentRect(forGlyphAt: glyphs.location, effectiveRange: &lineRange)
        let along = lineRange.length > 0 ? CGFloat(glyphs.location - lineRange.location) / CGFloat(lineRange.length) : 0
        return (rect.minY + rect.height * along * 0.6, rect.height)
    }

    /// Index of the first character whose line starts at or below `y`.
    func characterIndex(atY y: CGFloat) -> Int {
        let glyph = layout.glyphIndex(for: NSPoint(x: 0, y: max(0, y) + 1), in: container)
        return layout.characterIndexForGlyph(at: glyph)
    }

    static func nsFont(_ f: PromptFont, weight: PromptWeight, size: CGFloat) -> NSFont {
        let w: NSFont.Weight
        switch weight {
        case .regular: w = .regular
        case .medium: w = .medium
        case .semibold: w = .semibold
        case .bold: w = .bold
        }
        let base = NSFont.systemFont(ofSize: size, weight: w)
        func design(_ d: NSFontDescriptor.SystemDesign) -> NSFont {
            guard let desc = base.fontDescriptor.withDesign(d) else { return base }
            return NSFont(descriptor: desc, size: size) ?? base
        }
        switch f {
        case .system: return base
        case .rounded: return design(.rounded)
        case .serif: return design(.serif)
        case .mono: return design(.monospaced)
        case .avenir, .helvetica:
            let name = f == .avenir ? "Avenir Next" : "Helvetica Neue"
            let desc = NSFontDescriptor(fontAttributes: [.family: name, .traits: [NSFontDescriptor.TraitKey.weight: w]])
            return NSFont(descriptor: desc, size: size) ?? base
        }
    }
}

// MARK: - Languages

struct VoiceLanguage: Identifiable, Hashable {
    let id: String
    let name: String
    static let all: [VoiceLanguage] = [
        VoiceLanguage(id: "pt-BR", name: "Português (Brasil)"),
        VoiceLanguage(id: "pt-PT", name: "Português (Portugal)"),
        VoiceLanguage(id: "en-US", name: "English (US)"),
        VoiceLanguage(id: "en-GB", name: "English (UK)"),
        VoiceLanguage(id: "es-ES", name: "Español"),
        VoiceLanguage(id: "fr-FR", name: "Français"),
        VoiceLanguage(id: "it-IT", name: "Italiano"),
        VoiceLanguage(id: "de-DE", name: "Deutsch"),
    ]
}

// MARK: - Follower

/// Listens to the speaker and tells the scroll engine where to go.
@MainActor
final class VoiceFollower: ObservableObject {
    enum Status: Equatable {
        case idle
        case starting
        case listening
        case failed(String)
    }

    @Published private(set) var status: Status = .idle
    @Published private(set) var heard = ""

    /// Receives the offset (text height) that puts the current word on the reading line.
    var onTarget: ((_ y: CGFloat, _ lineHeight: CGFloat) -> Void)?
    /// The last word of the script was read.
    var onEnd: (() -> Void)?

    private var matcher = VoiceMatcher()
    private var measure: TextMeasure?
    private var recognizer: SFSpeechRecognizer?
    nonisolated(unsafe) private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var audioEngine: AVAudioEngine?
    private var usesExternalAudio = false
    private var active = false
    private var generation = 0
    private let lock = NSLock()
    /// Recognition tasks in a row that ended without hearing anything.
    private var failures = 0

    // MARK: Script

    /// Rebuilds word positions when the text or its layout changes. Cheap when nothing changed.
    func prepare(display: String, settings s: PrompterSettings, fontSize: CGFloat, width: CGFloat) {
        guard width > 10 else { return }
        let key = "\(display.hashValue)|\(s.font.rawValue)|\(s.weight.rawValue)|\(fontSize)|\(s.lineSpacing)|\(Int(width))"
        if measure?.key == key { return }
        let font = TextMeasure.nsFont(s.font, weight: s.weight, size: fontSize)
        measure = TextMeasure(text: display, font: font, width: width, lineSpacing: fontSize * s.lineSpacing, key: key)
        let words = VoiceText.words(in: display)
        matcher = VoiceMatcher(words: words, cursor: min(matcher.cursor, words.count))
        // the old target was measured in the old layout: re-aim at the last word heard
        if status == .listening, matcher.cursor > 0, let measure {
            let p = measure.position(of: words[matcher.cursor - 1].range)
            onTarget?(p.y, p.lineHeight)
        }
    }

    /// Puts the expected word back in step after a manual scroll or jump.
    func resync(toOffset offset: CGFloat) {
        guard let measure else { return }
        let index = measure.characterIndex(atY: offset)
        matcher.cursor = matcher.words.firstIndex { $0.range.location >= index } ?? matcher.words.count
    }

    // MARK: Listening

    /// `externalAudio`: the recorder feeds audio from its capture session through `feed(_:)`.
    func start(language: String, externalAudio: Bool) {
        VoiceLog.write("start language=\(language) external=\(externalAudio) active=\(active)")
        guard !active else { return }
        active = true
        usesExternalAudio = externalAudio
        status = .starting
        failures = 0
        generation += 1
        let startGeneration = generation
        Task {
            let speechOK = await Self.requestSpeechAccess()
            let micOK = await CameraController.requestAccess(.audio)
            VoiceLog.write("permissions speech=\(speechOK) mic=\(micOK) stillActive=\(active)")
            // a stop (or stop + start) while we waited makes this start stale
            guard active, startGeneration == generation else { return }
            guard speechOK else {
                fail("Sem permissão de reconhecimento de fala. Libere em Ajustes do Sistema › Privacidade e Segurança › Reconhecimento de Fala.")
                return
            }
            guard micOK else {
                fail("Sem acesso ao microfone. Libere em Ajustes do Sistema › Privacidade e Segurança › Microfone.")
                return
            }
            guard let rec = SFSpeechRecognizer(locale: Locale(identifier: language)), rec.isAvailable else {
                fail("O reconhecimento de fala em \(language) não está disponível neste Mac.")
                return
            }
            recognizer = rec
            VoiceLog.write("recognizer available onDevice=\(rec.supportsOnDeviceRecognition)")
            if !externalAudio {
                do { try startEngine() } catch {
                    fail("Não consegui abrir o microfone: \(error.localizedDescription)")
                    return
                }
            }
            beginTask()
            status = .listening
            VoiceLog.write("listening")
        }
    }

    func stop() {
        if active { VoiceLog.write("stop") }
        active = false
        generation += 1
        task?.cancel()
        task = nil
        clearRequest()
        if let engine = audioEngine {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
        }
        audioEngine = nil
        if case .failed = status {} else { status = .idle }
        heard = ""
    }

    /// Audio from the recorder's capture session (called on its queue).
    nonisolated func feed(_ buffer: CMSampleBuffer) {
        lock.withLock { request?.appendAudioSampleBuffer(buffer) }
    }

    private func clearRequest() {
        lock.withLock {
            request?.endAudio()
            request = nil
        }
    }

    private func fail(_ message: String) {
        VoiceLog.write("fail: \(message)")
        stop()
        status = .failed(message)
    }

    private func startEngine() throws {
        if let old = audioEngine {
            old.inputNode.removeTap(onBus: 0)
            old.stop()
            audioEngine = nil
        }
        let engine = AVAudioEngine()
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0 else { throw NSError(domain: "Voice", code: 1, userInfo: [NSLocalizedDescriptionKey: "nenhum microfone ativo"]) }
        VoiceLog.write("microphone \(Int(format.sampleRate)) Hz, \(format.channelCount) ch")
        input.installTap(onBus: 0, bufferSize: 2048, format: format) { [weak self] buffer, _ in
            guard let self else { return }
            self.lock.withLock { self.request?.append(buffer) }
        }
        engine.prepare()
        try engine.start()
        audioEngine = engine
    }

    private func beginTask() {
        guard active, let recognizer else { return }
        task?.cancel()
        task = nil
        generation += 1
        let gen = generation
        let req = SFSpeechAudioBufferRecognitionRequest()
        req.shouldReportPartialResults = true
        req.taskHint = .dictation
        if recognizer.supportsOnDeviceRecognition { req.requiresOnDeviceRecognition = true }
        lock.withLock { request = req }
        task = recognizer.recognitionTask(with: req) { [weak self] result, error in
            let text = result?.bestTranscription.formattedString
            let final = result?.isFinal ?? false
            let failed = error != nil
            if let e = error as NSError?, !(e.domain == "kAFAssistantErrorDomain" && [203, 1110].contains(e.code)) {
                VoiceLog.write("recognition error: \(e.domain) \(e.code) \(e.localizedDescription)")
            }
            Task { @MainActor in
                guard let self, self.active, gen == self.generation else { return }
                if let text, !text.isEmpty {
                    self.failures = 0
                    self.handle(text)
                }
                // tasks end after a pause or a time limit: keep listening with a fresh one,
                // backing off when they keep failing (offline, Dictation turned off…)
                if final || failed {
                    self.clearRequest()
                    self.task = nil
                    if failed && text == nil { self.failures += 1 }
                    if self.failures >= 8 {
                        self.fail("O reconhecimento de fala parou de responder. Confira a internet e se o Ditado está ligado em Ajustes do Sistema › Teclado.")
                        return
                    }
                    let delays: [Double] = [0.1, 0.1, 0.5, 1, 2, 5]
                    let delay = delays[min(self.failures, delays.count - 1)]
                    DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                        guard let self, self.active, gen == self.generation else { return }
                        self.beginTask()
                    }
                }
            }
        }
    }

    private func handle(_ text: String) {
        // split exactly like the script so hyphenated words line up
        let words = VoiceText.words(in: text).map(\.norm)
        heard = words.suffix(8).joined(separator: " ")
        guard let index = matcher.locate(heard: words), let measure else { return }
        if index >= matcher.words.count - 1 {
            onEnd?()
            return
        }
        let p = measure.position(of: matcher.words[index].range)
        onTarget?(p.y, p.lineHeight)
    }

    static func requestSpeechAccess() async -> Bool {
        switch SFSpeechRecognizer.authorizationStatus() {
        case .authorized: return true
        case .notDetermined:
            return await withCheckedContinuation { cont in
                SFSpeechRecognizer.requestAuthorization { cont.resume(returning: $0 == .authorized) }
            }
        default: return false
        }
    }
}

// MARK: - UI

struct VoiceStatusView: View {
    @ObservedObject var follower: VoiceFollower
    @Binding var language: String

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(color)
                .symbolEffect(.pulse, isActive: follower.status == .listening)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 11, weight: .semibold)).foregroundStyle(.white.opacity(0.9))
                Text(subtitle).font(.system(size: 10)).foregroundStyle(.white.opacity(0.55)).lineLimit(1)
                    .truncationMode(follower.status == .listening ? .head : .tail)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Picker("", selection: $language) {
                ForEach(VoiceLanguage.all) { Text($0.name).tag($0.id) }
            }
            .labelsHidden()
            .controlSize(.small)
            .frame(width: 92)
            .disabled(follower.status == .listening || follower.status == .starting)
            .help("Idioma do roteiro")
        }
        .help(helpText)
    }

    private var icon: String {
        switch follower.status {
        case .listening: return "waveform"
        case .failed: return "exclamationmark.triangle.fill"
        default: return "mic.fill"
        }
    }

    private var color: Color {
        switch follower.status {
        case .listening: return Brand.accent
        case .failed: return .orange
        default: return .white.opacity(0.6)
        }
    }

    private var title: String {
        switch follower.status {
        case .idle: return "Segue a sua voz"
        case .starting: return "Ligando o microfone…"
        case .listening: return "Ouvindo"
        case .failed: return "Voz indisponível"
        }
    }

    private var subtitle: String {
        switch follower.status {
        case .idle: return "Aperte play e comece a falar"
        case .starting: return "Se o macOS pedir, permita o microfone e o reconhecimento de fala"
        case .listening: return follower.heard.isEmpty ? "Comece a ler o roteiro" : follower.heard
        case .failed(let m): return m
        }
    }

    private var helpText: String {
        if case .failed(let m) = follower.status { return m }
        return "O texto acompanha o que você fala. Marcações entre [colchetes] são puladas."
    }
}

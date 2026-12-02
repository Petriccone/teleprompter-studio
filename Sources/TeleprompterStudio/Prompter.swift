import AppKit
import SwiftUI

// MARK: - Scroll engine

@MainActor
final class ScrollEngine: ObservableObject {
    @Published var offset: CGFloat = 0
    @Published private(set) var isPlaying = false
    @Published private(set) var countdownValue: Int?
    @Published private(set) var finished = false

    /// Height of the laid-out text. Scrolling ends when the last line reaches the guide.
    var contentHeight: CGFloat = 1
    var speed: Double = 70
    var mode: ScrollMode = .fixed
    var targetSeconds: Double = 120
    /// Called once each time the text reaches the end.
    var onFinish: (() -> Void)?
    /// Called when the text starts moving (after any countdown).
    var onStart: (() -> Void)?
    /// Called whenever scrolling stops (pause, reset, end of text).
    var onPause: (() -> Void)?
    /// Voice mode: where the speaker is. The text follows it with a spring.
    private(set) var voiceTarget: CGFloat?
    private var voiceVelocity: CGFloat = 0
    /// Estimated reading pace in points per second, used to keep moving between recognitions.
    private var voiceRate: CGFloat = 0
    private var voiceLineHeight: CGFloat = 40
    private var voiceTargetTime: CFTimeInterval = 0

    func setVoiceTarget(_ y: CGFloat, lineHeight: CGFloat) {
        let now = CACurrentMediaTime()
        voiceLineHeight = max(10, lineHeight)
        if let prev = voiceTarget, voiceTargetTime > 0 {
            if y > prev {
                let instant = (y - prev) / CGFloat(max(0.2, now - voiceTargetTime))
                voiceRate = min(400, voiceRate * 0.7 + instant * 0.3)
            } else if y < prev - voiceLineHeight {
                voiceRate = 0 // jumped back: re-learn the pace
            }
        }
        voiceTarget = y
        voiceTargetTime = now
    }

    /// Voice mode: the last word was read, run the text to the end.
    func finishVoice() {
        setVoiceTarget(contentHeight + 4, lineHeight: voiceLineHeight)
        voiceRate = 0
    }

    private func clearVoice() {
        voiceTarget = nil
        voiceVelocity = 0
        voiceRate = 0
        voiceTargetTime = 0
    }
    /// Width the text is laid out in, reported by the canvas.
    @Published var layoutWidth: CGFloat = 0

    private var timer: Timer?
    private var countdownTask: Task<Void, Never>?
    private var countdownToken: UUID?
    private var lastTick: CFTimeInterval = 0
    private var playedSeconds: Double = 0

    var progress: Double {
        guard contentHeight > 1 else { return 0 }
        return Double(min(1, max(0, offset / contentHeight)))
    }

    var isCountingDown: Bool { countdownValue != nil }

    func play(countdown: Int) {
        guard !isPlaying, countdownValue == nil else { return }
        if finished {
            offset = 0
            playedSeconds = 0
            finished = false
        }
        clearVoice()
        if countdown > 0 {
            countdownValue = countdown
            let token = UUID()
            countdownToken = token
            countdownTask = Task { [weak self] in
                for remaining in stride(from: countdown, to: 0, by: -1) {
                    await MainActor.run {
                        guard let self, self.countdownToken == token else { return }
                        self.countdownValue = remaining
                    }
                    try? await Task.sleep(nanoseconds: 1_000_000_000)
                    if Task.isCancelled { return }
                }
                await MainActor.run {
                    // a pause during the last second clears the token: don't start then
                    guard let self, self.countdownToken == token else { return }
                    self.countdownToken = nil
                    self.countdownValue = nil
                    self.startTicking()
                }
            }
        } else {
            startTicking()
        }
    }

    func pause() {
        countdownTask?.cancel()
        countdownTask = nil
        countdownToken = nil
        countdownValue = nil
        let wasActive = isPlaying || timer != nil
        isPlaying = false
        timer?.invalidate()
        timer = nil
        if wasActive { onPause?() }
    }

    func toggle(countdown: Int) {
        if isPlaying || countdownValue != nil { pause() } else { play(countdown: countdown) }
    }

    func reset() {
        pause()
        clearVoice()
        offset = 0
        playedSeconds = 0
        finished = false
    }

    func nudge(_ delta: CGFloat) {
        offset = min(max(0, offset + delta), contentHeight)
        if offset < contentHeight { finished = false }
        if voiceTarget != nil {
            voiceTarget = offset
            voiceVelocity = 0
            voiceRate = 0
        }
    }

    private func startTicking() {
        isPlaying = true
        lastTick = CACurrentMediaTime()
        let t = Timer(timeInterval: 1.0 / 120.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
        onStart?()
    }

    private func tick() {
        let now = CACurrentMediaTime()
        // clamp so a stalled frame doesn't jump the text ahead
        let dt = min(0.1, max(0, now - lastTick))
        lastTick = now
        playedSeconds += dt

        if mode == .voice {
            // stand still until something is heard, then follow with a critically damped spring.
            // Between recognitions keep drifting at the learned pace, at most most of a line ahead,
            // so the text glides instead of hopping word by word.
            if let target = voiceTarget {
                let since = CGFloat(now - voiceTargetTime)
                let lead = since < 2.5 ? min(voiceRate * min(since, 1.2), voiceLineHeight * 0.7) : voiceLineHeight * 0.7 * max(0, 1 - (since - 2.5))
                let desired = target + max(0, lead)
                let k: CGFloat = 10
                let c: CGFloat = 2 * sqrt(k)
                let accel = k * (desired - offset) - c * voiceVelocity
                voiceVelocity += accel * CGFloat(dt)
                offset = min(max(0, offset + voiceVelocity * CGFloat(dt)), contentHeight)
            }
            if offset >= contentHeight - 1 {
                offset = contentHeight
                pause()
                finished = true
                onFinish?()
            }
            return
        }

        let velocity: Double
        switch mode {
        case .voice:
            velocity = 0
        case .fixed:
            velocity = speed
        case .timed:
            let remainingDistance = Double(contentHeight - offset)
            let remainingTime = max(0.5, targetSeconds - playedSeconds)
            velocity = remainingDistance / remainingTime
        }
        offset += CGFloat(velocity * dt)
        // within a point of the end counts as the end (timed mode only approaches it)
        if offset >= contentHeight - 1 {
            offset = contentHeight
            pause()
            finished = true
            onFinish?()
        }
    }
}

// MARK: - Rich text

enum PromptText {
    /// The exact string the prompter shows (voice tracking measures positions in it).
    static func display(_ raw: String, settings s: PrompterSettings) -> String {
        var text = raw
        if s.removeExtraBreaks {
            text = text.replacingOccurrences(of: "\n{3,}", with: "\n\n", options: .regularExpression)
        }
        if s.uppercase { text = text.uppercased() }
        return text
    }

    static func attributed(_ raw: String, settings s: PrompterSettings) -> AttributedString {
        let text = display(raw, settings: s)

        var out = AttributedString()
        var buffer = ""
        var inCue = false
        func flush(cue: Bool) {
            guard !buffer.isEmpty else { return }
            var part = AttributedString(buffer)
            part.foregroundColor = cue ? s.cueColor.color : s.textColor.color
            out += part
            buffer = ""
        }
        for ch in text {
            if ch == "[" && !inCue {
                flush(cue: false)
                inCue = true
                buffer.append(ch)
            } else if ch == "]" && inCue {
                buffer.append(ch)
                flush(cue: true)
                inCue = false
            } else {
                buffer.append(ch)
            }
        }
        flush(cue: inCue)
        if out.characters.isEmpty {
            var empty = AttributedString("The script is empty. Write something in the editor.")
            empty.foregroundColor = s.textColor.color.opacity(0.4)
            out = empty
        }
        return out
    }
}

// MARK: - Canvas

private struct HeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

/// Scrolling text. The guide line sits at `guide` (fraction of the height); offset 0 puts the
/// first line on the guide.
struct PrompterCanvas: View {
    let text: AttributedString
    let settings: PrompterSettings
    let fontSize: CGFloat
    let guide: CGFloat
    let margin: CGFloat
    @ObservedObject var engine: ScrollEngine

    var body: some View {
        GeometryReader { geo in
            let width = max(80, geo.size.width * (1 - 2 * margin))
            let _ = reportWidth(width)
            Text(text)
                .font(settings.font.font(size: fontSize, weight: settings.weight.weight))
                .lineSpacing(fontSize * settings.lineSpacing)
                .multilineTextAlignment(.leading)
                .frame(width: width, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                .background(GeometryReader { g in
                    Color.clear.preference(key: HeightKey.self, value: g.size.height)
                })
                .offset(y: geo.size.height * guide - fontSize * 0.6 - engine.offset)
                .frame(width: geo.size.width, height: geo.size.height, alignment: .top)
                .transaction { $0.animation = nil }
        }
        .clipped()
        .scaleEffect(x: settings.mirrorH ? -1 : 1, y: settings.mirrorV ? -1 : 1)
        .onPreferenceChange(HeightKey.self) { h in
            engine.contentHeight = max(1, h - fontSize * 0.8)
        }
    }

    private func reportWidth(_ w: CGFloat) {
        if abs(engine.layoutWidth - w) > 0.5 {
            DispatchQueue.main.async { engine.layoutWidth = w }
        }
    }
}

/// Small arrows at the reading line.
struct GuideMarks: View {
    let color: Color
    let guide: CGFloat

    var body: some View {
        GeometryReader { geo in
            let y = geo.size.height * guide
            ZStack {
                Rectangle()
                    .fill(LinearGradient(colors: [color.opacity(0), color.opacity(0.10), color.opacity(0)],
                                         startPoint: .leading, endPoint: .trailing))
                    .frame(height: 2)
                    .position(x: geo.size.width / 2, y: y)
                Image(systemName: "arrowtriangle.right.fill")
                    .font(.system(size: 14))
                    .foregroundStyle(color.opacity(0.85))
                    .position(x: 14, y: y)
                Image(systemName: "arrowtriangle.left.fill")
                    .font(.system(size: 14))
                    .foregroundStyle(color.opacity(0.85))
                    .position(x: geo.size.width - 14, y: y)
            }
        }
        .allowsHitTesting(false)
    }
}

/// Fades text in from the top and out at the bottom.
struct EdgeFade: View {
    let color: Color
    var body: some View {
        VStack(spacing: 0) {
            LinearGradient(colors: [color, color.opacity(0)], startPoint: .top, endPoint: .bottom).frame(height: 36)
            Spacer()
            LinearGradient(colors: [color.opacity(0), color], startPoint: .top, endPoint: .bottom).frame(height: 90)
        }
        .allowsHitTesting(false)
    }
}

struct CountdownOverlay: View {
    let value: Int?
    var body: some View {
        if let v = value {
            Text("\(v)")
                .font(.system(size: 160, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.5), radius: 20)
                .frame(width: 260, height: 260)
                .background(.ultraThinMaterial, in: Circle())
                .transition(.scale.combined(with: .opacity))
                .id(v)
        }
    }
}

// MARK: - Input monitors

/// Keyboard and scroll-wheel handling for the prompter screens. Ignores keys while a text field is focused.
final class InputMonitor {
    private var monitors: [Any] = []

    func start(onKey: @escaping (NSEvent) -> Bool, onScroll: @escaping (NSEvent) -> Void) {
        stop()
        if let m = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { event in
            // only plain keys in the main window: leave ⌘/⌃/⌥ shortcuts, text fields and popovers alone
            guard InputMonitor.isMainWindowEvent(event) else { return event }
            if !event.modifierFlags.intersection([.command, .control, .option]).isEmpty { return event }
            if let responder = event.window?.firstResponder, responder is NSTextView { return event }
            return onKey(event) ? nil : event
        }) { monitors.append(m) }
        if let m = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel, handler: { event in
            if InputMonitor.isMainWindowEvent(event) { onScroll(event) }
            return event
        }) { monitors.append(m) }
    }

    /// Popovers and sheets live in their own windows and are never the main window.
    static func isMainWindowEvent(_ event: NSEvent) -> Bool {
        guard let w = event.window else { return false }
        return w === NSApp.mainWindow
    }

    func stop() {
        monitors.forEach { NSEvent.removeMonitor($0) }
        monitors.removeAll()
    }

    deinit { stop() }
}

enum KeyCode {
    static let space: UInt16 = 49
    static let escape: UInt16 = 53
    static let left: UInt16 = 123
    static let right: UInt16 = 124
    static let down: UInt16 = 125
    static let up: UInt16 = 126
    static let r: UInt16 = 15
    static let m: UInt16 = 46
    static let f: UInt16 = 3
    static let home: UInt16 = 115
    static let plus: UInt16 = 24
    static let minus: UInt16 = 27
}

// MARK: - Window helpers

struct WindowAccessor: NSViewRepresentable {
    let configure: (NSWindow) -> Void

    func makeNSView(context: Context) -> NSView {
        let v = NSView()
        DispatchQueue.main.async { if let w = v.window { configure(w) } }
        return v
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        DispatchQueue.main.async { if let w = nsView.window { configure(w) } }
    }
}

// MARK: - Shared controls

struct GlassButton: View {
    let icon: String
    var size: CGFloat = 15
    var active = false
    var help: String = ""
    let action: () -> Void

    @State private var hover = false

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: size, weight: .semibold))
                .frame(width: 34, height: 34)
                .foregroundStyle(active ? Color.accentColor : .white.opacity(0.92))
                .background(Circle().fill(.white.opacity(hover ? 0.16 : 0.07)))
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help(help)
    }
}

struct SpeedSlider: View {
    @Binding var speed: Double
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "tortoise.fill").font(.system(size: 12)).foregroundStyle(.white.opacity(0.6))
            Slider(value: $speed, in: 10...320)
                .controlSize(.small)
                .frame(width: 130)
            Image(systemName: "hare.fill").font(.system(size: 12)).foregroundStyle(.white.opacity(0.6))
            Text("\(Int(speed))")
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .foregroundStyle(.white.opacity(0.7))
                .frame(width: 28, alignment: .trailing)
        }
    }
}

struct DurationPicker: View {
    @Binding var seconds: Double
    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "timer").font(.system(size: 12)).foregroundStyle(.white.opacity(0.6))
            Stepper(value: $seconds, in: 10...3600, step: 10) {
                Text(formatDuration(Int(seconds)))
                    .font(.system(size: 13, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.white)
                    .frame(width: 52)
            }
            .controlSize(.small)
        }
    }
}

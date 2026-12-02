import AppKit
import SwiftUI

struct ReaderView: View {
    let scriptID: UUID
    @EnvironmentObject var store: Store
    @EnvironmentObject var nav: Navigator
    @StateObject private var engine = ScrollEngine()
    @StateObject private var follower = VoiceFollower()
    @State private var input = InputMonitor()
    @State private var controlsVisible = true
    @State private var hideWork: DispatchWorkItem?
    @State private var showSettings = false

    private var s: PrompterSettings { store.settings }

    var body: some View {
        let script = store.script(scriptID)
        ZStack {
            s.background.color.opacity(s.backgroundOpacity).ignoresSafeArea()

            PrompterCanvas(text: PromptText.attributed(script?.body ?? "", settings: s),
                           settings: s,
                           fontSize: CGFloat(s.fontSize),
                           guide: CGFloat(s.guidePosition),
                           margin: CGFloat(s.margin),
                           engine: engine)
                .contentShape(Rectangle())
                .onTapGesture(count: 2) { engine.toggle(countdown: s.countdown) }

            if s.backgroundOpacity > 0.95 { EdgeFade(color: s.background.color) }
            if s.showGuide { GuideMarks(color: s.cueColor.color, guide: CGFloat(s.guidePosition)) }

            VStack(spacing: 0) {
                topBar(title: script?.title ?? "")
                Spacer()
                if controlsVisible || !engine.isPlaying {
                    controlBar
                        .padding(.bottom, 22)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(.easeInOut(duration: 0.25), value: controlsVisible)

            CountdownOverlay(value: engine.countdownValue)
                .animation(.spring(duration: 0.3), value: engine.countdownValue)
        }
        .background(WindowAccessor { w in
            w.level = s.keepOnTop ? .floating : .normal
            let transparent = s.backgroundOpacity < 0.99
            w.isOpaque = !transparent
            w.backgroundColor = transparent ? .clear : .windowBackgroundColor
        })
        .onContinuousHover { phase in
            if case .active = phase { revealControls() }
        }
        .onAppear(perform: setUp)
        .onDisappear {
            input.stop()
            engine.pause()
            follower.stop()
            engine.onStart = nil; engine.onPause = nil; engine.onFinish = nil
            follower.onTarget = nil; follower.onEnd = nil
            hideWork?.cancel()
            if let w = NSApp.keyWindow {
                w.level = store.settings.keepOnTop ? .floating : .normal
                w.isOpaque = true
                w.backgroundColor = .windowBackgroundColor
            }
        }
        .onChange(of: store.settings) { old, new in
            syncEngine(new)
            voiceSettingsChanged(old: old, new: new)
        }
        .onChange(of: engine.layoutWidth) { _, _ in prepareVoice() }
        .onChange(of: engine.isPlaying) { _, playing in
            if playing { scheduleHide() } else { revealControls() }
        }
    }

    // MARK: Bars

    private func topBar(title: String) -> some View {
        HStack(spacing: 12) {
            GlassButton(icon: "chevron.left", help: "Voltar para a biblioteca (Esc)") { exit() }
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
                Text("Teleprompter").font(.system(size: 11)).foregroundStyle(.white.opacity(0.5))
            }
            Spacer()
            if s.showProgress {
                ProgressPill(progress: engine.progress)
            }
            Button {
                nav.route = .recorder(scriptID)
            } label: {
                Label("Gravar", systemImage: "video.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .padding(.horizontal, 12).padding(.vertical, 7)
                    .background(Capsule().fill(Color.red.opacity(0.85)))
                    .foregroundStyle(.white)
            }
            .buttonStyle(.plain)
            .help("Abrir a câmera com este roteiro")
        }
        .padding(.horizontal, 16)
        .frame(height: 54)
        .background(.black.opacity(s.backgroundOpacity > 0.95 ? 0.25 : 0))
        .opacity(controlsVisible || !engine.isPlaying ? 1 : 0)
    }

    private var controlBar: some View {
        HStack(spacing: 16) {
            Picker("", selection: $store.settings.scrollMode) {
                ForEach(ScrollMode.allCases) { Text($0.label).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 250)

            Group {
                if s.scrollMode == .voice {
                    VoiceStatusView(follower: follower, language: $store.settings.voiceLanguage).frame(width: 260)
                } else if s.scrollMode == .fixed {
                    SpeedSlider(speed: $store.settings.speed).frame(width: 220)
                } else {
                    DurationPicker(seconds: $store.settings.targetSeconds).frame(width: 220)
                }
            }

            Divider().frame(height: 22).overlay(.white.opacity(0.2))

            HStack(spacing: 6) {
                GlassButton(icon: "backward.end.fill", help: "Voltar ao início") { resetText() }
                GlassButton(icon: "gobackward.5", help: "Voltar um trecho (←)") { jump(-1) }
                Button { engine.toggle(countdown: s.countdown) } label: {
                    Image(systemName: engine.isPlaying || engine.isCountingDown ? "pause.fill" : "play.fill")
                        .font(.system(size: 18, weight: .bold))
                        .frame(width: 46, height: 46)
                        .foregroundStyle(.black)
                        .background(Circle().fill(.white))
                }
                .buttonStyle(.plain)
                .help("Play/pausa (espaço)")
                GlassButton(icon: "goforward.5", help: "Avançar um trecho (→)") { jump(1) }
            }

            Divider().frame(height: 22).overlay(.white.opacity(0.2))

            HStack(spacing: 6) {
                GlassButton(icon: "textformat.size.smaller", help: "Diminuir texto (−)") { store.settings.fontSize = max(20, s.fontSize - 4) }
                GlassButton(icon: "textformat.size.larger", help: "Aumentar texto (+)") { store.settings.fontSize = min(140, s.fontSize + 4) }
                GlassButton(icon: "arrow.left.and.right.righttriangle.left.righttriangle.right", active: s.mirrorH, help: "Espelhar (M)") { store.settings.mirrorH.toggle() }
                GlassButton(icon: "slider.horizontal.3", active: showSettings, help: "Ajustes rápidos") { showSettings.toggle() }
                    .popover(isPresented: $showSettings, arrowEdge: .top) {
                        QuickSettings().environmentObject(store).frame(width: 320)
                    }
                GlassButton(icon: "arrow.up.left.and.arrow.down.right", help: "Tela cheia (F)") { NSApp.keyWindow?.toggleFullScreen(nil) }
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(.white.opacity(0.12)))
        .shadow(color: .black.opacity(0.35), radius: 24, y: 10)
        .environment(\.colorScheme, .dark)
    }

    // MARK: Behaviour

    private func setUp() {
        store.touch(scriptID)
        syncEngine(store.settings)
        follower.onTarget = { [weak engine] y, h in engine?.setVoiceTarget(y, lineHeight: h) }
        follower.onEnd = { [weak engine] in engine?.finishVoice() }
        engine.onStart = { if store.settings.scrollMode == .voice { startVoice() } }
        engine.onPause = { [weak follower] in follower?.stop() }
        input.start(onKey: handleKey, onScroll: { e in
            let factor: CGFloat = e.hasPreciseScrollingDeltas ? 1 : 12
            engine.nudge(-e.scrollingDeltaY * factor)
            follower.resync(toOffset: engine.offset)
            revealControls()
        })
    }

    private func prepareVoice() {
        guard s.scrollMode == .voice else { return }
        follower.prepare(display: PromptText.display(store.script(scriptID)?.body ?? "", settings: s),
                         settings: s, fontSize: CGFloat(s.fontSize), width: engine.layoutWidth)
    }

    private func startVoice() {
        prepareVoice()
        follower.resync(toOffset: engine.offset)
        follower.start(language: s.voiceLanguage, externalAudio: false)
    }

    private func voiceSettingsChanged(old: PrompterSettings, new: PrompterSettings) {
        if old.scrollMode != new.scrollMode, engine.isPlaying {
            if new.scrollMode == .voice { startVoice() } else { follower.stop() }
        }
        prepareVoice()
    }

    private func resetText() {
        engine.reset()
        follower.resync(toOffset: 0)
    }

    private func syncEngine(_ new: PrompterSettings) {
        engine.speed = new.speed
        engine.mode = new.scrollMode
        engine.targetSeconds = new.targetSeconds
    }

    private func jump(_ direction: CGFloat) {
        engine.nudge(direction * CGFloat(s.fontSize * (1 + s.lineSpacing)) * 3)
        follower.resync(toOffset: engine.offset)
    }

    private func exit() {
        engine.pause()
        if let w = NSApp.keyWindow, w.styleMask.contains(.fullScreen) { w.toggleFullScreen(nil) }
        nav.route = .library
    }

    private func revealControls() {
        controlsVisible = true
        scheduleHide()
    }

    private func scheduleHide() {
        hideWork?.cancel()
        guard s.hideControlsWhileScrolling, engine.isPlaying else { return }
        let work = DispatchWorkItem { if engine.isPlaying { controlsVisible = false } }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5, execute: work)
    }

    private func handleKey(_ e: NSEvent) -> Bool {
        guard !e.isARepeat || [KeyCode.up, KeyCode.down, KeyCode.left, KeyCode.right].contains(e.keyCode) else { return true }
        // by character, so it works on any keyboard layout
        switch e.charactersIgnoringModifiers {
        case "[": store.settings.margin = min(0.4, s.margin + 0.025); revealControls(); return true
        case "]": store.settings.margin = max(0, s.margin - 0.025); revealControls(); return true
        default: break
        }
        switch e.keyCode {
        case KeyCode.space: engine.toggle(countdown: s.countdown)
        case KeyCode.up: store.settings.speed = min(320, s.speed + 5)
        case KeyCode.down: store.settings.speed = max(10, s.speed - 5)
        case KeyCode.left: jump(-1)
        case KeyCode.right: jump(1)
        case KeyCode.home: resetText()
        case KeyCode.m: store.settings.mirrorH.toggle()
        case KeyCode.f: NSApp.keyWindow?.toggleFullScreen(nil)
        case KeyCode.plus: store.settings.fontSize = min(140, s.fontSize + 4)
        case KeyCode.minus: store.settings.fontSize = max(20, s.fontSize - 4)
        case KeyCode.escape:
            if let w = NSApp.keyWindow, w.styleMask.contains(.fullScreen) { w.toggleFullScreen(nil) } else { exit() }
        default: return false
        }
        revealControls()
        return true
    }
}

struct ProgressPill: View {
    let progress: Double
    var body: some View {
        HStack(spacing: 8) {
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.15)).frame(width: 90, height: 4)
                Capsule().fill(.white.opacity(0.85)).frame(width: 90 * progress, height: 4)
            }
            Text("\(Int((progress * 100).rounded()))%")
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .foregroundStyle(.white.opacity(0.8))
                .frame(width: 34, alignment: .trailing)
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(Capsule().fill(.white.opacity(0.08)))
    }
}

/// Compact settings shown in a popover over the reader and recorder.
struct QuickSettings: View {
    @EnvironmentObject var store: Store
    var showRecordSize = false

    var body: some View {
        Form {
            Section("Texto") {
                LabeledContent("Tamanho") {
                    Slider(value: showRecordSize ? $store.settings.recordFontSize : $store.settings.fontSize, in: 16...140)
                }
                LabeledContent("Espaçamento") { Slider(value: $store.settings.lineSpacing, in: 0...1.2) }
                LabeledContent("Largura do texto") {
                    Slider(value: Binding(get: { 1 - 2 * store.settings.margin },
                                          set: { store.settings.margin = (1 - $0) / 2 }), in: 0.2...1)
                }
                Picker("Fonte", selection: $store.settings.font) {
                    ForEach(PromptFont.allCases) { Text($0.label).tag($0) }
                }
                Toggle("Maiúsculas", isOn: $store.settings.uppercase)
                Toggle("Espelhar na horizontal", isOn: $store.settings.mirrorH)
                Toggle("Espelhar na vertical", isOn: $store.settings.mirrorV)
                Toggle("Linha de leitura", isOn: $store.settings.showGuide)
            }
            Section("Tema") {
                ThemeStrip()
            }
            Section("Leitura") {
                Picker("Contagem regressiva", selection: $store.settings.countdown) {
                    Text("Desligada").tag(0); Text("3 s").tag(3); Text("5 s").tag(5); Text("10 s").tag(10)
                }
                Toggle("Esconder controles ao rolar", isOn: $store.settings.hideControlsWhileScrolling)
                Toggle("Manter janela acima das outras", isOn: $store.settings.keepOnTop)
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .frame(height: 520)
    }
}

struct ThemeStrip: View {
    @EnvironmentObject var store: Store
    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(PromptTheme.all) { t in
                    Button { store.settings.apply(t) } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Aa").font(.system(size: 18, weight: .semibold)).foregroundStyle(t.text.color)
                            Text(t.name).font(.system(size: 10, weight: .medium)).foregroundStyle(t.text.color.opacity(0.8))
                            Text("[nota]").font(.system(size: 9)).foregroundStyle(t.cue.color)
                        }
                        .padding(8)
                        .frame(width: 72, height: 62, alignment: .topLeading)
                        .background(RoundedRectangle(cornerRadius: 10).fill(t.background.color))
                        .overlay(RoundedRectangle(cornerRadius: 10)
                            .stroke(store.settings.themeID == t.id ? Color.accentColor : .white.opacity(0.15),
                                    lineWidth: store.settings.themeID == t.id ? 2 : 1))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Tema \(t.name)")
                }
            }
            .padding(.vertical, 2)
        }
    }
}

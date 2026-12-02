import AppKit
import Combine
import SwiftUI

struct RecordView: View {
    let scriptID: UUID
    @EnvironmentObject var store: Store
    @EnvironmentObject var nav: Navigator
    @StateObject private var camera = CameraController()
    @StateObject private var engine = ScrollEngine()
    @StateObject private var follower = VoiceFollower()
    @State private var input = InputMonitor()
    @State private var showSettings = false
    @State private var dragStart: CGRect?
    @State private var savedToast: URL?
    @State private var pendingRecord = false
    @State private var now = Date()
    private let clock = Timer.publish(every: 0.5, on: .main, in: .common).autoconnect()

    private var s: PrompterSettings { store.settings }

    var body: some View {
        let script = store.script(scriptID)
        GeometryReader { geo in
            ZStack {
                Color.black.ignoresSafeArea()
                if camera.running {
                    CameraPreview(camera: camera, mirrored: s.mirrorPreview)
                        .ignoresSafeArea()
                } else {
                    cameraPlaceholder
                }

                scriptBox(text: script?.body ?? "", in: geo.size)

                VStack {
                    topBar(title: script?.title ?? "")
                    Spacer()
                    HStack(alignment: .bottom) {
                        if let url = savedToast { savedCard(url) }
                        Spacer()
                        controlPanel
                    }
                    .padding(18)
                }

                CountdownOverlay(value: engine.countdownValue)
                    .animation(.spring(duration: 0.3), value: engine.countdownValue)
            }
        }
        .environment(\.colorScheme, .dark)
        .onAppear(perform: setUp)
        .onDisappear {
            input.stop()
            engine.pause()
            follower.stop()
            engine.onStart = nil; engine.onPause = nil; engine.onFinish = nil
            follower.onTarget = nil; follower.onEnd = nil
            camera.audioSink = nil
            camera.onRecordingFinished = nil
            camera.stop()
        }
        .onReceive(clock) { now = $0 }
        .onChange(of: store.settings) { old, new in
            engine.speed = new.speed
            engine.mode = new.scrollMode
            engine.targetSeconds = new.targetSeconds
            if old.scrollMode != new.scrollMode, engine.isPlaying {
                if new.scrollMode == .voice { startVoice() } else { follower.stop() }
            }
            prepareVoice()
        }
        .onChange(of: engine.layoutWidth) { _, _ in prepareVoice() }
        .onChange(of: engine.isCountingDown) { _, counting in
            if !counting && !engine.isPlaying { pendingRecord = false }
        }
    }

    // MARK: Script overlay

    private func scriptBox(text: String, in size: CGSize) -> some View {
        let rect = CGRect(x: s.overlayX * size.width, y: s.overlayY * size.height,
                          width: s.overlayW * size.width, height: s.overlayH * size.height)
        // reading line on the box's first line, as close to the camera as the box is
        let guide = min(0.5, (CGFloat(s.recordFontSize) * 0.6 + 16) / max(1, rect.height))
        return ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color.black.opacity(s.overlayOpacity))
            PrompterCanvas(text: PromptText.attributed(text, settings: s),
                           settings: s,
                           fontSize: CGFloat(s.recordFontSize),
                           guide: guide,
                           margin: 0.05,
                           engine: engine)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            if s.showGuide { GuideMarks(color: s.cueColor.color, guide: guide) }

            // move handle
            handle(icon: "arrow.up.and.down.and.arrow.left.and.right")
                .position(x: 16, y: rect.height - 16)
                .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .onChanged { g in
                        let start = dragStart ?? rect
                        dragStart = start
                        var nx = (start.minX + g.translation.width) / size.width
                        var ny = (start.minY + g.translation.height) / size.height
                        nx = min(max(0, nx), 1 - s.overlayW)
                        ny = min(max(0, ny), 1 - s.overlayH)
                        store.settings.overlayX = nx
                        store.settings.overlayY = ny
                    }
                    .onEnded { _ in dragStart = nil })
                .help("Arraste para mover")

            // resize handle
            handle(icon: "arrow.up.left.and.arrow.down.right")
                .position(x: rect.width - 16, y: rect.height - 16)
                .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .onChanged { g in
                        let start = dragStart ?? rect
                        dragStart = start
                        let w = min(max(140, start.width + g.translation.width), size.width - start.minX)
                        let h = min(max(120, start.height + g.translation.height), size.height - start.minY)
                        store.settings.overlayW = w / size.width
                        store.settings.overlayH = h / size.height
                    }
                    .onEnded { _ in dragStart = nil })
                .help("Arraste para redimensionar")

            // side edges: drag either one to change the width, the box stays centred
            edgeGrip(side: -1, rect: rect, in: size)
                .position(x: 0, y: rect.height / 2)
            edgeGrip(side: 1, rect: rect, in: size)
                .position(x: rect.width, y: rect.height / 2)
            // bottom edge: drag to show more or fewer lines; the top stays at the camera
            bottomGrip(rect: rect, in: size)
                .position(x: rect.width / 2, y: rect.height)
        }
        .frame(width: rect.width, height: rect.height)
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(.white.opacity(0.14)))
        .position(x: rect.midX, y: rect.midY)
    }

    /// A tall grab strip on the left (-1) or right (+1) edge of the script box.
    private func edgeGrip(side: CGFloat, rect: CGRect, in size: CGSize) -> some View {
        ZStack {
            Color.clear
            Capsule()
                .fill(.white.opacity(0.75))
                .frame(width: 5, height: min(54, rect.height * 0.4))
                .shadow(color: .black.opacity(0.5), radius: 3)
        }
        .frame(width: 22, height: rect.height)
        .contentShape(Rectangle())
        .onHover { inside in
            if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() }
        }
        .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
            .onChanged { g in
                let start = dragStart ?? rect
                dragStart = start
                // both edges move: dragging out by 10pt widens by 20pt
                let w = start.width + side * g.translation.width * 2
                setBoxWidth(Double(w / size.width))
            }
            .onEnded { _ in dragStart = nil })
        .help("Arraste para deixar o texto mais estreito ou mais largo")
    }

    private func bottomGrip(rect: CGRect, in size: CGSize) -> some View {
        ZStack {
            Color.clear
            Capsule()
                .fill(.white.opacity(0.75))
                .frame(width: min(54, rect.width * 0.3), height: 5)
                .shadow(color: .black.opacity(0.5), radius: 3)
        }
        .frame(width: max(60, rect.width - 80), height: 22)
        .contentShape(Rectangle())
        .onHover { inside in
            if inside { NSCursor.resizeUpDown.push() } else { NSCursor.pop() }
        }
        .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
            .onChanged { g in
                let start = dragStart ?? rect
                dragStart = start
                let h = min(max(80, start.height + g.translation.height), size.height - start.minY)
                store.settings.overlayH = Double(h / size.height)
            }
            .onEnded { _ in dragStart = nil })
        .help("Arraste para mostrar mais ou menos linhas")
    }

    private func handle(icon: String) -> some View {
        Image(systemName: icon)
            .font(.system(size: 10, weight: .bold))
            .foregroundStyle(.white.opacity(0.85))
            .frame(width: 24, height: 24)
            .background(Circle().fill(.black.opacity(0.55)))
            .contentShape(Circle())
    }

    // MARK: Bars and panels

    private func topBar(title: String) -> some View {
        HStack(spacing: 12) {
            GlassButton(icon: "chevron.left", help: "Voltar para a biblioteca") { exit() }
            Text(title).font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
                .shadow(color: .black.opacity(0.6), radius: 4)
            Spacer()
            if s.showProgress { ProgressPill(progress: engine.progress).background(Capsule().fill(.black.opacity(0.35))) }
            Button {
                nav.route = .reader(scriptID)
            } label: {
                Label("Só ler", systemImage: "text.alignleft")
                    .font(.system(size: 12, weight: .semibold))
                    .padding(.horizontal, 12).padding(.vertical, 7)
                    .background(Capsule().fill(.black.opacity(0.5)))
                    .foregroundStyle(.white)
            }
            .buttonStyle(.plain)
            .disabled(camera.isRecording)
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
        // out of the way while the text runs: the top of the screen belongs to the script
        .opacity(engine.isPlaying || engine.isCountingDown || camera.isRecording ? 0 : 1)
        .allowsHitTesting(!(engine.isPlaying || engine.isCountingDown || camera.isRecording))
        .animation(.easeInOut(duration: 0.25), value: engine.isPlaying)
    }

    @ViewBuilder private var recBadge: some View {
        if camera.isRecording, let start = camera.recordStart {
            HStack(spacing: 6) {
                Circle().fill(.red).frame(width: 8, height: 8)
                    .opacity(Int(now.timeIntervalSince1970 * 2) % 2 == 0 ? 1 : 0.3)
                Text("REC \(formatDuration(Int(now.timeIntervalSince(start))))")
                    .font(.system(size: 12, weight: .bold, design: .monospaced))
                Spacer()
                if s.showProgress {
                    Text("\(Int((engine.progress * 100).rounded()))%")
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.7))
                }
            }
            .foregroundStyle(.white)
        }
    }

    private var controlPanel: some View {
        VStack(spacing: 12) {
            recBadge
            Picker("", selection: $store.settings.scrollMode) {
                ForEach(ScrollMode.allCases) { Text($0.label).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            HStack(spacing: 8) {
                Image(systemName: "arrow.right.and.line.vertical.and.arrow.left")
                    .font(.system(size: 12)).foregroundStyle(.white.opacity(0.6))
                    .help("Largura do texto")
                Slider(value: Binding(get: { s.overlayW }, set: { setBoxWidth($0) }), in: 0.15...0.9)
                    .controlSize(.small)
                Image(systemName: "arrow.left.and.right")
                    .font(.system(size: 12)).foregroundStyle(.white.opacity(0.6))
                Text("\(Int((s.overlayW * 100).rounded()))%")
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.7))
                    .frame(width: 34, alignment: .trailing)
            }
            .help("Largura do texto: mais estreito, menos o olho se mexe ([ e ])")

            if s.scrollMode == .voice {
                VoiceStatusView(follower: follower, language: $store.settings.voiceLanguage)
            } else if s.scrollMode == .fixed {
                SpeedSlider(speed: $store.settings.speed)
            } else {
                DurationPicker(seconds: $store.settings.targetSeconds)
            }

            HStack(spacing: 10) {
                DevicePicker(icon: "camera.fill", title: "Câmera", options: camera.cameras, selected: camera.cameraID) { id in
                    camera.selectCamera(id); store.settings.cameraID = id
                }
                .disabled(camera.isRecording)

                DevicePicker(icon: "mic.fill", title: "Microfone", options: camera.microphones, selected: camera.micID) { id in
                    camera.selectMic(id); store.settings.micID = id
                }
                .disabled(camera.isRecording)

                GlassButton(icon: engine.isPlaying || engine.isCountingDown ? "pause.fill" : "play.fill", help: "Rolar o texto sem gravar (espaço)") {
                    engine.toggle(countdown: 0)
                }

                recordButton

                GlassButton(icon: "backward.end.fill", help: "Texto para o início") { engine.reset(); follower.resync(toOffset: 0) }
                GlassButton(icon: "arrow.up.left.and.arrow.down.right", help: "Tela cheia: o texto fica colado na câmera (F)") {
                    NSApp.keyWindow?.toggleFullScreen(nil)
                }
                GlassButton(icon: "slider.horizontal.3", active: showSettings, help: "Ajustes") { showSettings.toggle() }
                    .popover(isPresented: $showSettings, arrowEdge: .top) { recordSettings }
            }

            HStack(spacing: 8) {
                LevelMeter(level: camera.level)
                Text(camera.microphones.first { $0.id == camera.micID }?.name ?? "Sem microfone")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.white.opacity(0.65))
                    .lineLimit(1)
            }
            if let err = camera.errorMessage {
                Text(err).font(.system(size: 10)).foregroundStyle(.orange).frame(maxWidth: 300).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(14)
        .frame(width: 330)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(.white.opacity(0.12)))
        .shadow(color: .black.opacity(0.35), radius: 20, y: 8)
    }


    private var recordButton: some View {
        Button(action: toggleRecording) {
            ZStack {
                Circle().stroke(.white.opacity(0.9), lineWidth: 3).frame(width: 52, height: 52)
                if camera.isRecording {
                    RoundedRectangle(cornerRadius: 5).fill(.red).frame(width: 20, height: 20)
                } else {
                    Circle().fill(.red).frame(width: 42, height: 42)
                }
            }
            .animation(.spring(duration: 0.25), value: camera.isRecording)
        }
        .buttonStyle(.plain)
        .disabled(!camera.running)
        .help(camera.isRecording ? "Parar gravação (R)" : "Gravar (R)")
        .accessibilityLabel(camera.isRecording ? "Parar gravação" : "Gravar")
    }

    private var recordSettings: some View {
        Form {
            Section("Caixa do roteiro") {
                LabeledContent("Tamanho do texto") { Slider(value: $store.settings.recordFontSize, in: 16...80) }
                LabeledContent("Fundo da caixa") { Slider(value: $store.settings.overlayOpacity, in: 0...1) }
                LabeledContent("Espaçamento") { Slider(value: $store.settings.lineSpacing, in: 0...1.2) }
                Toggle("Linha de leitura", isOn: $store.settings.showGuide)
                Button("Recolocar no topo, perto da câmera") {
                    store.settings.overlayX = 0.22; store.settings.overlayY = 0
                    store.settings.overlayW = 0.56; store.settings.overlayH = 0.3
                }
            }
            Section("Gravação") {
                Toggle("Rolar o texto junto com a gravação", isOn: $store.settings.syncWithRecording)
                Picker("Contagem regressiva", selection: $store.settings.countdown) {
                    Text("Desligada").tag(0); Text("3 s").tag(3); Text("5 s").tag(5); Text("10 s").tag(10)
                }
                Toggle("Espelhar a prévia (como um espelho)", isOn: $store.settings.mirrorPreview)
                Picker("Qualidade", selection: $store.settings.quality) {
                    ForEach(CaptureQuality.allCases) { Text($0.label).tag($0) }
                }
                .onChange(of: store.settings.quality) { _, q in camera.setQuality(q) }
                .disabled(camera.isRecording)
            }
            Section("Tema") { ThemeStrip() }
        }
        .formStyle(.grouped)
        .frame(width: 340, height: 520)
    }

    private var cameraPlaceholder: some View {
        VStack(spacing: 12) {
            Image(systemName: camera.permissionDenied == nil ? "video" : "video.slash")
                .font(.system(size: 42, weight: .light))
                .foregroundStyle(.white.opacity(0.5))
            Text(camera.permissionDenied ?? "Ligando a câmera…")
                .font(.system(size: 14))
                .foregroundStyle(.white.opacity(0.7))
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)
            if camera.permissionDenied != nil {
                Button("Abrir Ajustes do Sistema") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera") {
                        NSWorkspace.shared.open(url)
                    }
                }
            }
        }
    }

    private func savedCard(_ url: URL) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
            VStack(alignment: .leading, spacing: 2) {
                Text("Salvo em \(store.saveFolderName)").font(.system(size: 12, weight: .semibold))
                Text(url.lastPathComponent).font(.system(size: 10)).foregroundStyle(.white.opacity(0.6)).lineLimit(1)
            }
            Button("Abrir") { NSWorkspace.shared.open(url) }.controlSize(.small)
            Button("Mostrar") { NSWorkspace.shared.activateFileViewerSelecting([url]) }.controlSize(.small)
            Button { savedToast = nil } label: { Image(systemName: "xmark") }.buttonStyle(.plain)
        }
        .padding(12)
        .frame(maxWidth: 440)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))
        .foregroundStyle(.white)
    }

    // MARK: Behaviour

    private func setUp() {
        store.touch(scriptID)
        engine.speed = s.speed
        engine.mode = s.scrollMode
        engine.targetSeconds = s.targetSeconds
        camera.onRecordingFinished = { url in
            store.addRecording(url)
            savedToast = url
        }
        follower.onTarget = { [weak engine] y, h in engine?.setVoiceTarget(y, lineHeight: h) }
        follower.onEnd = { [weak engine] in engine?.finishVoice() }
        engine.onPause = { [weak follower] in follower?.stop() }
        camera.audioSink = { [weak follower] buffer in follower?.feed(buffer) }
        // the countdown is shared: recording starts when the text starts moving
        engine.onStart = {
            if store.settings.scrollMode == .voice { startVoice() }
            if pendingRecord {
                pendingRecord = false
                camera.startRecording(named: store.script(scriptID)?.title ?? "Gravação", in: store.saveFolderURL)
            }
        }
        input.start(onKey: handleKey, onScroll: { e in
            let factor: CGFloat = e.hasPreciseScrollingDeltas ? 1 : 12
            engine.nudge(-e.scrollingDeltaY * factor)
            follower.resync(toOffset: engine.offset)
        })
        Task {
            await camera.start(preferredCamera: s.cameraID, preferredMic: s.micID, quality: s.quality)
        }
    }

    /// Changes the box width while keeping it centred on the same spot (under the camera).
    private func setBoxWidth(_ w: Double) {
        let width = min(0.9, max(0.15, w))
        let center = s.overlayX + s.overlayW / 2
        store.settings.overlayW = width
        store.settings.overlayX = min(max(0, center - width / 2), 1 - width)
    }

    private func prepareVoice() {
        guard s.scrollMode == .voice else { return }
        follower.prepare(display: PromptText.display(store.script(scriptID)?.body ?? "", settings: s),
                         settings: s, fontSize: CGFloat(s.recordFontSize), width: engine.layoutWidth)
    }

    private func startVoice() {
        prepareVoice()
        follower.resync(toOffset: engine.offset)
        // audio comes from the capture session's microphone
        follower.start(language: s.voiceLanguage, externalAudio: true)
    }

    private func toggleRecording() {
        if camera.isRecording {
            camera.stopRecording()
            engine.pause()
            return
        }
        if pendingRecord {
            // cancel a countdown in progress
            pendingRecord = false
            engine.pause()
            return
        }
        savedToast = nil
        if s.syncWithRecording {
            engine.pause()
            if engine.finished || engine.progress >= 0.999 { engine.reset() }
            pendingRecord = true
            engine.play(countdown: s.countdown)
        } else {
            camera.startRecording(named: store.script(scriptID)?.title ?? "Gravação", in: store.saveFolderURL)
        }
    }

    private func exit() {
        if camera.isRecording { camera.stopRecording() }
        engine.pause()
        nav.route = .library
    }

    private func handleKey(_ e: NSEvent) -> Bool {
        guard !e.isARepeat || [KeyCode.up, KeyCode.down, KeyCode.left, KeyCode.right].contains(e.keyCode) else { return true }
        let jumpSize = CGFloat(s.recordFontSize * (1 + s.lineSpacing)) * 3
        // by character, so it works on any keyboard layout
        switch e.charactersIgnoringModifiers {
        case "[": setBoxWidth(s.overlayW - 0.05); return true
        case "]": setBoxWidth(s.overlayW + 0.05); return true
        default: break
        }
        switch e.keyCode {
        case KeyCode.space: engine.toggle(countdown: 0)
        case KeyCode.r: toggleRecording()
        case KeyCode.up: store.settings.speed = min(320, s.speed + 5)
        case KeyCode.down: store.settings.speed = max(10, s.speed - 5)
        case KeyCode.left: engine.nudge(-jumpSize); follower.resync(toOffset: engine.offset)
        case KeyCode.right: engine.nudge(jumpSize); follower.resync(toOffset: engine.offset)
        case KeyCode.home: engine.reset(); follower.resync(toOffset: 0)
        case KeyCode.f: NSApp.keyWindow?.toggleFullScreen(nil)
        case KeyCode.escape:
            if camera.isRecording { camera.stopRecording(); engine.pause() } else { exit() }
        default: return false
        }
        return true
    }
}

struct DevicePicker: View {
    let icon: String
    let title: String
    let options: [DeviceOption]
    let selected: String?
    let onSelect: (String) -> Void
    @State private var open = false

    var body: some View {
        GlassButton(icon: icon, active: open, help: title) { open.toggle() }
            .popover(isPresented: $open, arrowEdge: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                        .padding(.horizontal, 10).padding(.top, 8).padding(.bottom, 4)
                    if options.isEmpty {
                        Text("Nenhum dispositivo encontrado").font(.system(size: 12)).padding(10)
                    }
                    ForEach(options) { o in
                        Button {
                            onSelect(o.id)
                            open = false
                        } label: {
                            HStack {
                                Image(systemName: "checkmark").opacity(o.id == selected ? 1 : 0)
                                Text(o.name).lineLimit(1)
                                Spacer()
                            }
                            .font(.system(size: 13))
                            .padding(.horizontal, 10).padding(.vertical, 6)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(6)
                .frame(minWidth: 240)
            }
    }
}

struct LevelMeter: View {
    let level: Double
    var body: some View {
        HStack(spacing: 2) {
            ForEach(0..<16, id: \.self) { i in
                let threshold = Double(i) / 16
                RoundedRectangle(cornerRadius: 1)
                    .fill(level > threshold ? color(for: i) : .white.opacity(0.15))
                    .frame(width: 3, height: 10)
            }
        }
    }
    private func color(for i: Int) -> Color {
        i < 11 ? .green : (i < 14 ? .yellow : .red)
    }
}

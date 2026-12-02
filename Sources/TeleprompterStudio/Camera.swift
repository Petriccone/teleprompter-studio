import AppKit
@preconcurrency import AVFoundation
import SwiftUI

struct DeviceOption: Identifiable, Hashable {
    let id: String
    let name: String
}

/// Camera + microphone capture with a movie file output.
@MainActor
final class CameraController: NSObject, ObservableObject {
    @Published var cameras: [DeviceOption] = []
    @Published var microphones: [DeviceOption] = []
    @Published var cameraID: String?
    @Published var micID: String?
    @Published var permissionDenied: String?
    @Published var running = false
    @Published var isRecording = false
    @Published var recordStart: Date?
    @Published var level: Double = 0
    @Published var lastSaved: URL?
    @Published var errorMessage: String?

    nonisolated(unsafe) let session = AVCaptureSession()
    nonisolated(unsafe) private let movieOutput = AVCaptureMovieFileOutput()
    nonisolated(unsafe) private let audioDataOutput = AVCaptureAudioDataOutput()
    private let audioQueue = DispatchQueue(label: "teleprompter.audio")
    /// Receives microphone audio while the session runs (used to follow the voice).
    nonisolated(unsafe) var audioSink: ((CMSampleBuffer) -> Void)?
    nonisolated(unsafe) private var videoInput: AVCaptureDeviceInput?
    nonisolated(unsafe) private var audioInput: AVCaptureDeviceInput?
    private let queue = DispatchQueue(label: "teleprompter.camera")
    private var levelTimer: Timer?
    var onRecordingFinished: ((URL) -> Void)?
    /// Set by stop(); checked by an in-flight start() so a camera opened late gets closed.
    nonisolated(unsafe) private var stopped = false
    private var stopAfterRecording = false
    /// True while start() configures the session on its queue.
    private var configuring = false
    /// Preview layers showing this session. They are detached on the main thread before the
    /// session stops: stopRunning waits for the main thread, and a preview layer released on the
    /// main thread at that moment waits for the session, which froze the app.
    private let previewLayers = NSHashTable<AVCaptureVideoPreviewLayer>.weakObjects()

    func attach(_ layer: AVCaptureVideoPreviewLayer) {
        guard !stopped else { return }
        layer.session = session
        previewLayers.add(layer)
    }

    private func detachPreviews() {
        for layer in previewLayers.allObjects { layer.session = nil }
        previewLayers.removeAllObjects()
    }
    private var terminateAfterRecording = false

    /// The controller on screen, so quitting can finish an open recording first.
    static weak var active: CameraController?

    // MARK: Setup

    func start(preferredCamera: String?, preferredMic: String?, quality: CaptureQuality) async {
        stopped = false
        CameraController.active = self
        let videoOK = await Self.requestAccess(.video)
        let audioOK = await Self.requestAccess(.audio)
        if stopped { return }
        if !videoOK {
            permissionDenied = "Sem acesso à câmera. Libere em Ajustes do Sistema › Privacidade e Segurança › Câmera."
            return
        }
        if !audioOK {
            errorMessage = "Sem acesso ao microfone: o vídeo vai ser gravado sem som."
        }
        refreshDevices()
        if !audioOK { microphones = [] }
        cameraID = cameras.first(where: { $0.id == preferredCamera })?.id ?? Self.defaultCameraID(in: cameras)
        micID = audioOK ? (microphones.first(where: { $0.id == preferredMic })?.id ?? AVCaptureDevice.default(for: .audio)?.uniqueID ?? microphones.first?.id) : nil

        let cam = cameraID, mic = micID
        configuring = true
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            queue.async { [self] in
                session.beginConfiguration()
                applyPreset(quality)
                if session.canAddOutput(movieOutput) { session.addOutput(movieOutput) }
                if session.canAddOutput(audioDataOutput) {
                    session.addOutput(audioDataOutput)
                    audioDataOutput.setSampleBufferDelegate(self, queue: audioQueue)
                }
                swapVideoInput(to: cam)
                swapAudioInput(to: mic)
                session.commitConfiguration()
                if !stopped { session.startRunning() }
                cont.resume()
            }
        }
        configuring = false
        if stopped {
            detachPreviews()
            queue.async { [session] in session.stopRunning() }
            return
        }
        running = session.isRunning
        if !running { errorMessage = "Não consegui ligar a câmera." }
        startLevelMeter()
    }

    func stop() {
        stopped = true
        levelTimer?.invalidate()
        levelTimer = nil
        // start() is still setting up: it sees `stopped` and shuts the session down itself
        if configuring { return }
        detachPreviews()
        running = false
        if movieOutput.isRecording {
            // keep the session up until the file is finished, or the end of the video is lost
            stopAfterRecording = true
            movieOutput.stopRecording()
        } else {
            queue.async { [session] in session.stopRunning() }
        }
    }

    /// Called when the app is quitting. Returns true if a recording has to finish first;
    /// the controller then replies to the termination request itself.
    func finishBeforeQuit() -> Bool {
        guard movieOutput.isRecording else { return false }
        terminateAfterRecording = true
        stop()
        return true
    }

    static func requestAccess(_ type: AVMediaType) async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: type) {
        case .authorized: return true
        case .notDetermined: return await AVCaptureDevice.requestAccess(for: type)
        default: return false
        }
    }

    func refreshDevices() {
        let videoTypes: [AVCaptureDevice.DeviceType] = [.builtInWideAngleCamera, .external, .continuityCamera, .deskViewCamera]
        let vids = AVCaptureDevice.DiscoverySession(deviceTypes: videoTypes, mediaType: .video, position: .unspecified).devices
        cameras = vids.filter { $0.deviceType != .deskViewCamera }.map { DeviceOption(id: $0.uniqueID, name: $0.localizedName) }
        let mics = AVCaptureDevice.DiscoverySession(deviceTypes: [.microphone, .external], mediaType: .audio, position: .unspecified).devices
        microphones = mics.map { DeviceOption(id: $0.uniqueID, name: $0.localizedName) }
    }

    private static func defaultCameraID(in list: [DeviceOption]) -> String? {
        if let builtIn = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .unspecified) {
            return builtIn.uniqueID
        }
        return AVCaptureDevice.default(for: .video)?.uniqueID ?? list.first?.id
    }

    func selectCamera(_ id: String) {
        guard !isRecording else { return }
        cameraID = id
        queue.async { [self] in
            session.beginConfiguration()
            swapVideoInput(to: id)
            session.commitConfiguration()
        }
    }

    func selectMic(_ id: String) {
        guard !isRecording else { return }
        micID = id
        queue.async { [self] in
            session.beginConfiguration()
            swapAudioInput(to: id)
            session.commitConfiguration()
        }
    }

    func setQuality(_ q: CaptureQuality) {
        guard !isRecording else { return }
        queue.async { [self] in
            session.beginConfiguration()
            applyPreset(q)
            session.commitConfiguration()
        }
    }

    nonisolated private func applyPreset(_ q: CaptureQuality) {
        let wanted: [AVCaptureSession.Preset]
        switch q {
        case .uhd4K: wanted = [.hd4K3840x2160, .hd1920x1080, .high]
        case .hd1080: wanted = [.hd1920x1080, .high]
        case .hd720: wanted = [.hd1280x720, .high]
        }
        for p in wanted where session.canSetSessionPreset(p) {
            session.sessionPreset = p
            return
        }
    }

    nonisolated private func swapVideoInput(to id: String?) {
        if let old = videoInput { session.removeInput(old); videoInput = nil }
        guard let id, let device = AVCaptureDevice(uniqueID: id),
              let input = try? AVCaptureDeviceInput(device: device), session.canAddInput(input) else { return }
        session.addInput(input)
        videoInput = input
    }

    nonisolated private func swapAudioInput(to id: String?) {
        if let old = audioInput { session.removeInput(old); audioInput = nil }
        guard let id, let device = AVCaptureDevice(uniqueID: id),
              let input = try? AVCaptureDeviceInput(device: device), session.canAddInput(input) else { return }
        session.addInput(input)
        audioInput = input
    }

    // MARK: Level meter

    private func startLevelMeter() {
        levelTimer?.invalidate()
        let t = Timer(timeInterval: 0.08, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.readLevel() }
        }
        RunLoop.main.add(t, forMode: .common)
        levelTimer = t
    }

    private func readLevel() {
        guard let conn = movieOutput.connection(with: .audio), let ch = conn.audioChannels.first else {
            level = 0
            return
        }
        let db = Double(ch.averagePowerLevel) // about -60 (silent) ... 0 (loud)
        let normalized = max(0, min(1, (db + 55) / 55))
        level = level * 0.6 + normalized * 0.4
    }

    // MARK: Recording

    func startRecording(named name: String, in folder: URL) {
        guard running, !movieOutput.isRecording else { return }
        let stamp = DateFormatter.fileStamp.string(from: Date())
        let safe = name.components(separatedBy: CharacterSet(charactersIn: "/:\\?%*|\"<>")).joined(separator: "-")
        let url = folder.appendingPathComponent("\(safe.isEmpty ? "Gravação" : safe) \(stamp).mov")
        if let conn = movieOutput.connection(with: .video), conn.isVideoMirroringSupported {
            conn.automaticallyAdjustsVideoMirroring = false
            conn.isVideoMirrored = false
        }
        movieOutput.startRecording(to: url, recordingDelegate: self)
        isRecording = true
        recordStart = Date()
    }

    func stopRecording() {
        guard movieOutput.isRecording else { return }
        movieOutput.stopRecording()
    }
}

extension CameraController: AVCaptureFileOutputRecordingDelegate {
    nonisolated func fileOutput(_ output: AVCaptureFileOutput, didFinishRecordingTo outputFileURL: URL,
                                from connections: [AVCaptureConnection], error: Error?) {
        // AVFoundation reports "finished successfully" through the error's userInfo on some stops.
        var ok = error == nil
        if let err = error as NSError?, let success = err.userInfo[AVErrorRecordingSuccessfullyFinishedKey] as? Bool {
            ok = success
        }
        let message = error?.localizedDescription
        Task { @MainActor in
            self.isRecording = false
            self.recordStart = nil
            if self.stopAfterRecording {
                self.stopAfterRecording = false
                self.queue.async { [session = self.session] in session.stopRunning() }
            }
            if self.terminateAfterRecording {
                NSApp.reply(toApplicationShouldTerminate: true)
                return
            }
            if ok {
                self.lastSaved = outputFileURL
                self.onRecordingFinished?(outputFileURL)
            } else {
                self.errorMessage = "A gravação falhou: \(message ?? "erro desconhecido")"
            }
        }
    }
}

extension CameraController: AVCaptureAudioDataOutputSampleBufferDelegate {
    nonisolated func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        audioSink?(sampleBuffer)
    }
}

extension DateFormatter {
    static let fileStamp: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd 'às' HH.mm.ss"
        return f
    }()
}

// MARK: - Preview

struct CameraPreview: NSViewRepresentable {
    let camera: CameraController
    let mirrored: Bool

    func makeNSView(context: Context) -> PreviewView {
        let v = PreviewView()
        camera.attach(v.previewLayer)
        v.previewLayer.videoGravity = .resizeAspectFill
        return v
    }

    func updateNSView(_ v: PreviewView, context: Context) {
        v.mirrored = mirrored
        v.applyMirroring()
    }

    final class PreviewView: NSView {
        let previewLayer = AVCaptureVideoPreviewLayer()
        var mirrored = true

        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            layer = CALayer()
            layer?.backgroundColor = NSColor.black.cgColor
            layer?.addSublayer(previewLayer)
        }

        required init?(coder: NSCoder) { fatalError() }

        override func layout() {
            super.layout()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            previewLayer.frame = bounds
            CATransaction.commit()
            applyMirroring()
        }

        func applyMirroring() {
            guard let conn = previewLayer.connection, conn.isVideoMirroringSupported else { return }
            conn.automaticallyAdjustsVideoMirroring = false
            conn.isVideoMirrored = mirrored
        }
    }
}

import Foundation
import AppKit
import AVFoundation
import CoreMedia
import CoreGraphics
import ScreenCaptureKit

/// Une appli qu'on peut choisir comme source.
struct AppChoice: Identifiable, Hashable {
    let bundleID: String
    let name: String
    var id: String { bundleID }
}

/// Capture le son du Mac (ou d'une seule appli) avec ScreenCaptureKit
/// et l'écrit dans un fichier WAV dans Téléchargements.
@MainActor
final class AudioRecorder: ObservableObject {
    enum State: Equatable { case idle, starting, recording, stopping }

    @Published private(set) var state: State = .idle
    @Published private(set) var level: Float = 0
    @Published private(set) var lastFile: URL?
    @Published var errorMessage: String?

    /// Applis ouvertes qu'on peut choisir comme source.
    @Published private(set) var apps: [AppChoice] = []
    /// "" = tout le Mac, sinon l'identifiant de l'appli à capter.
    @Published var selectedBundleID: String {
        didSet {
            UserDefaults.standard.set(selectedBundleID, forKey: Keys.sourceID)
            if let app = apps.first(where: { $0.bundleID == selectedBundleID }) {
                UserDefaults.standard.set(app.name, forKey: Keys.sourceName)
            }
        }
    }

    /// Nom du fichier lu dans l'app pendant l'enregistrement (prioritaire pour le nom).
    var playedFileName: String?

    private let history: HistoryStore
    private var stream: SCStream?
    private var output: CaptureOutput?
    private let writer = AudioFileWriter()
    private var startDate: Date?
    private var titleTimer: Timer?
    private var seenVideoTitle: String?
    private var workspaceObservers: [NSObjectProtocol] = []

    enum Keys {
        static let sourceID = "source.bundleID"
        static let sourceName = "source.name"
        static let trimSilence = "option.trimSilence"
        static let useVideoTitle = "option.useVideoTitle"
    }

    init(history: HistoryStore) {
        self.history = history
        self.selectedBundleID = UserDefaults.standard.string(forKey: Keys.sourceID) ?? ""
        refreshApps()

        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.refreshApps() }
            }
            workspaceObservers.append(token)
        }
    }

    var isRecording: Bool { state == .recording }
    var isBusy: Bool { state == .starting || state == .stopping }

    var elapsed: TimeInterval {
        guard let startDate else { return 0 }
        return Date().timeIntervalSince(startDate)
    }

    var sourceName: String {
        if selectedBundleID.isEmpty { return "Tout le Mac" }
        return apps.first(where: { $0.bundleID == selectedBundleID })?.name
            ?? UserDefaults.standard.string(forKey: Keys.sourceName)
            ?? selectedBundleID
    }

    var selectedAppIsRunning: Bool {
        selectedBundleID.isEmpty || apps.contains(where: { $0.bundleID == selectedBundleID })
    }

    func refreshApps() {
        let me = Bundle.main.bundleIdentifier
        var seen = Set<String>()
        apps = NSWorkspace.shared.runningApplications
            .compactMap { app -> AppChoice? in
                guard app.activationPolicy == .regular,
                      let id = app.bundleIdentifier, id != me,
                      seen.insert(id).inserted
                else { return nil }
                return AppChoice(bundleID: id, name: app.localizedName ?? id)
            }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    func toggle() {
        Task {
            if state == .recording { await stop() } else { await start() }
        }
    }

    // MARK: - Démarrer / arrêter

    func start() async {
        guard state == .idle else { return }
        state = .starting
        errorMessage = nil
        seenVideoTitle = nil

        do {
            // Déclenche la demande d'autorisation la première fois.
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
            guard let display = content.displays.first else { throw RecorderError.noDisplay }

            let filter: SCContentFilter
            if selectedBundleID.isEmpty {
                filter = SCContentFilter(display: display, excludingWindows: [])
            } else {
                // L'appli choisie + SonCapture (pour garder le son des fichiers lus ici).
                let myPID = ProcessInfo.processInfo.processIdentifier
                let targets = content.applications.filter {
                    $0.bundleIdentifier == selectedBundleID || $0.processID == myPID
                }
                guard targets.contains(where: { $0.bundleIdentifier == selectedBundleID }) else {
                    throw RecorderError.appNotRunning(sourceName)
                }
                filter = SCContentFilter(display: display, including: targets, exceptingWindows: [])
            }

            let config = SCStreamConfiguration()
            config.capturesAudio = true
            config.excludesCurrentProcessAudio = false
            config.sampleRate = 48_000
            config.channelCount = 2
            // On ne veut pas de vidéo : image minuscule, 1 image/seconde.
            config.width = 2
            config.height = 2
            config.minimumFrameInterval = CMTime(value: 1, timescale: 1)

            writer.prepare(url: Self.makeOutputURL()) { [weak self] peak in
                DispatchQueue.main.async { self?.level = peak }
            }

            let output = CaptureOutput(writer: writer)
            output.onStop = { [weak self] error in
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.errorMessage = "Capture interrompue : \(error.localizedDescription)"
                    Task { await self.finishRecording() }
                }
            }

            let stream = SCStream(filter: filter, configuration: config, delegate: output)
            try stream.addStreamOutput(output, type: .screen, sampleHandlerQueue: writer.queue)
            try stream.addStreamOutput(output, type: .audio, sampleHandlerQueue: writer.queue)
            try await stream.startCapture()

            self.stream = stream
            self.output = output
            self.startDate = Date()
            self.state = .recording
            startTitleTracking()
        } catch {
            _ = writer.finish()
            stream = nil
            output = nil
            playedFileName = nil
            state = .idle
            errorMessage = Self.describe(error)
        }
    }

    func stop() async {
        guard state == .recording else { return }
        state = .stopping
        try? await stream?.stopCapture()
        await finishRecording()
    }

    private func finishRecording() async {
        guard state != .idle else { return }
        state = .stopping
        pollVideoTitle()
        titleTimer?.invalidate()
        titleTimer = nil
        stream = nil
        output = nil
        startDate = nil
        level = 0

        let fileBase = playedFileName
        let videoTitle = seenVideoTitle
        playedFileName = nil
        seenVideoTitle = nil

        switch writer.finish() {
        case .saved(let url):
            let trim = Self.option(Keys.trimSilence)
            let baseName: String?
            if Self.option(Keys.useVideoTitle) {
                baseName = fileBase.map { "\($0) (capture)" } ?? videoTitle
            } else {
                baseName = nil
            }
            do {
                let finalURL = try await Task.detached(priority: .userInitiated) { () throws -> URL in
                    if trim { try SilenceTrimmer.trim(url: url) }
                    guard let baseName else { return url }
                    let destination = FileNaming.uniqueURL(in: url.deletingLastPathComponent(), baseName: baseName)
                    try FileManager.default.moveItem(at: url, to: destination)
                    return destination
                }.value
                lastFile = finalURL
                history.add(finalURL)
            } catch {
                lastFile = url
                history.add(url)
                errorMessage = "Enregistré, mais la finition a échoué : \(error.localizedDescription)"
            }
        case .empty:
            errorMessage = "Aucun son capté. Vérifie qu'un son était bien en lecture (et la source choisie)."
        case .failed(let error):
            errorMessage = "Erreur d'écriture : \(error.localizedDescription)"
        }
        state = .idle
    }

    // MARK: - Titre de la vidéo YouTube

    private func startTitleTracking() {
        pollVideoTitle()
        titleTimer?.invalidate()
        titleTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.pollVideoTitle() }
        }
    }

    /// Cherche une fenêtre de navigateur affichant YouTube (de l'appli choisie, ou n'importe laquelle).
    private func pollVideoTitle() {
        guard let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]
        else { return }

        var allowedPIDs: Set<pid_t>?
        if !selectedBundleID.isEmpty {
            allowedPIDs = Set(NSRunningApplication.runningApplications(withBundleIdentifier: selectedBundleID).map(\.processIdentifier))
        }

        // Les fenêtres sont rangées de la plus en avant à la plus en arrière.
        for window in windows {
            guard (window[kCGWindowLayer as String] as? Int) == 0,
                  let name = window[kCGWindowName as String] as? String,
                  let pid = window[kCGWindowOwnerPID as String] as? pid_t
            else { continue }
            if let allowedPIDs, !allowedPIDs.contains(pid) { continue }
            if let title = FileNaming.youTubeTitle(fromWindowTitle: name) {
                seenVideoTitle = title
                return
            }
        }
    }

    // MARK: - Utilitaires

    static func option(_ key: String) -> Bool {
        UserDefaults.standard.object(forKey: key) as? Bool ?? true
    }

    private static func makeOutputURL() -> URL {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd 'à' HH.mm.ss"
        return FileNaming.downloadsFolder.appendingPathComponent("Capture \(formatter.string(from: Date())).wav")
    }

    private static func describe(_ error: Error) -> String {
        let nsError = error as NSError
        if nsError.domain == SCStreamErrorDomain,
           nsError.code == SCStreamError.userDeclined.rawValue {
            return "SonCapture n'a pas l'autorisation d'enregistrer le son. Active-la dans les Réglages, puis relance l'app."
        }
        if let error = error as? RecorderError { return error.message }
        return "Impossible de démarrer : \(error.localizedDescription). Vérifie l'autorisation dans les Réglages, puis relance l'app."
    }
}

enum RecorderError: Error {
    case noDisplay
    case appNotRunning(String)

    var message: String {
        switch self {
        case .noDisplay: return "Aucun écran trouvé pour la capture."
        case .appNotRunning(let name): return "« \(name) » n'est pas ouverte. Ouvre-la ou choisis une autre source."
        }
    }
}

/// Reçoit les tampons de ScreenCaptureKit (sur la file du writer).
final class CaptureOutput: NSObject, SCStreamOutput, SCStreamDelegate {
    private let writer: AudioFileWriter
    var onStop: ((Error) -> Void)?

    init(writer: AudioFileWriter) {
        self.writer = writer
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .audio else { return } // on ignore les images vidéo
        writer.append(sampleBuffer)
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        onStop?(error)
    }
}

/// Écrit l'audio en WAV 24 bits. Tout se passe sur `queue`.
final class AudioFileWriter: @unchecked Sendable {
    enum Result {
        case saved(URL)
        case empty
        case failed(Error)
    }

    let queue = DispatchQueue(label: "soncapture.audio")

    private var url: URL?
    private var file: AVAudioFile?
    private var error: Error?
    private var onLevel: ((Float) -> Void)?
    private var peak: Float = 0
    private var framesSinceLevel: AVAudioFrameCount = 0

    func prepare(url: URL, onLevel: @escaping (Float) -> Void) {
        queue.sync {
            self.url = url
            self.file = nil
            self.error = nil
            self.onLevel = onLevel
            self.peak = 0
            self.framesSinceLevel = 0
        }
    }

    /// À appeler uniquement depuis `queue`.
    func append(_ sampleBuffer: CMSampleBuffer) {
        guard let url, error == nil,
              sampleBuffer.isValid, sampleBuffer.numSamples > 0,
              let description = sampleBuffer.formatDescription,
              let asbdPointer = CMAudioFormatDescriptionGetStreamBasicDescription(description)
        else { return }

        var asbd = asbdPointer.pointee
        guard let format = AVAudioFormat(streamDescription: &asbd) else { return }

        do {
            if file == nil {
                let settings: [String: Any] = [
                    AVFormatIDKey: kAudioFormatLinearPCM,
                    AVSampleRateKey: format.sampleRate,
                    AVNumberOfChannelsKey: format.channelCount,
                    AVLinearPCMBitDepthKey: 24,
                    AVLinearPCMIsFloatKey: false,
                    AVLinearPCMIsBigEndianKey: false,
                    AVLinearPCMIsNonInterleaved: false,
                ]
                file = try AVAudioFile(
                    forWriting: url,
                    settings: settings,
                    commonFormat: format.commonFormat,
                    interleaved: format.isInterleaved
                )
            }

            try sampleBuffer.withAudioBufferList { bufferList, _ in
                guard let pcm = AVAudioPCMBuffer(pcmFormat: format, bufferListNoCopy: bufferList.unsafePointer) else { return }
                try file?.write(from: pcm)
                measureLevel(pcm)
            }
        } catch {
            self.error = error
        }
    }

    private func measureLevel(_ buffer: AVAudioPCMBuffer) {
        guard let channels = buffer.floatChannelData else { return }
        let frames = Int(buffer.frameLength)
        let stride = buffer.stride
        for channel in 0..<Int(buffer.format.channelCount) {
            let samples = channels[channel]
            var index = 0
            while index < frames * stride {
                peak = max(peak, abs(samples[index]))
                index += stride
            }
        }
        framesSinceLevel += buffer.frameLength
        // Environ 20 mises à jour par seconde.
        if framesSinceLevel >= AVAudioFrameCount(buffer.format.sampleRate / 20) {
            onLevel?(min(peak, 1))
            peak = 0
            framesSinceLevel = 0
        }
    }

    func finish() -> Result {
        queue.sync {
            defer {
                file = nil // libérer le fichier finalise l'en-tête WAV
                url = nil
                onLevel = nil
                error = nil
            }
            if let error { return .failed(error) }
            guard file != nil, let url else { return .empty }
            return .saved(url)
        }
    }
}

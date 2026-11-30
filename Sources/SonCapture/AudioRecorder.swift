import Foundation
import AVFoundation
import CoreMedia
import ScreenCaptureKit

/// Capture le son de tout le Mac (YouTube, Music, fichiers lus dans l'app…)
/// avec ScreenCaptureKit et l'écrit dans un fichier WAV dans Téléchargements.
@MainActor
final class AudioRecorder: ObservableObject {
    enum State: Equatable { case idle, starting, recording, stopping }

    @Published private(set) var state: State = .idle
    @Published private(set) var level: Float = 0
    @Published private(set) var lastFile: URL?
    @Published var errorMessage: String?

    private var stream: SCStream?
    private var output: CaptureOutput?
    private let writer = AudioFileWriter()
    private var startDate: Date?

    var isRecording: Bool { state == .recording }
    var isBusy: Bool { state == .starting || state == .stopping }

    var elapsed: TimeInterval {
        guard let startDate else { return 0 }
        return Date().timeIntervalSince(startDate)
    }

    func toggle() {
        Task {
            if state == .recording { await stop() } else { await start() }
        }
    }

    func start() async {
        guard state == .idle else { return }
        state = .starting
        errorMessage = nil

        do {
            // Déclenche la demande d'autorisation la première fois.
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            guard let display = content.displays.first else { throw RecorderError.noDisplay }

            let filter = SCContentFilter(display: display, excludingWindows: [])
            let config = SCStreamConfiguration()
            config.capturesAudio = true
            config.excludesCurrentProcessAudio = false // on garde le son des fichiers lus dans l'app
            config.sampleRate = 48_000
            config.channelCount = 2
            // On ne veut pas de vidéo : image minuscule, 1 image/seconde.
            config.width = 2
            config.height = 2
            config.minimumFrameInterval = CMTime(value: 1, timescale: 1)

            let url = Self.makeOutputURL()
            writer.prepare(url: url) { [weak self] peak in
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
        } catch {
            _ = writer.finish()
            stream = nil
            output = nil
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
        stream = nil
        output = nil
        startDate = nil
        level = 0

        switch writer.finish() {
        case .saved(let url):
            lastFile = url
        case .empty:
            errorMessage = "Aucun son capté. Vérifie qu'un son était bien en lecture."
        case .failed(let error):
            errorMessage = "Erreur d'écriture : \(error.localizedDescription)"
        }
        state = .idle
    }

    private static func makeOutputURL() -> URL {
        let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Downloads")
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd 'à' HH.mm.ss"
        return downloads.appendingPathComponent("Capture \(formatter.string(from: Date())).wav")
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
    var message: String {
        switch self {
        case .noDisplay: return "Aucun écran trouvé pour la capture."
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

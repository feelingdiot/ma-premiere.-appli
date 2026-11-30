import Foundation
import AVFoundation

/// Lit un MP3 / WAV / AIFF / M4A dans l'app (le son est capté par l'enregistreur).
@MainActor
final class FilePlayer: NSObject, ObservableObject, AVAudioPlayerDelegate {
    @Published private(set) var fileName: String?
    @Published private(set) var isPlaying = false

    /// Si vrai, l'enregistrement s'arrête tout seul à la fin du fichier.
    var stopRecordingWhenDone = false
    var onFinish: (() -> Void)?

    private var player: AVAudioPlayer?

    func play(url: URL) throws {
        player?.stop()
        let player = try AVAudioPlayer(contentsOf: url)
        player.delegate = self
        player.prepareToPlay()
        player.play()
        self.player = player
        fileName = url.lastPathComponent
        isPlaying = true
    }

    func stop() {
        player?.stop()
        player = nil
        isPlaying = false
        onFinish?()
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in
            self.isPlaying = false
            self.player = nil
            self.onFinish?()
        }
    }
}

import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct ContentView: View {
    @ObservedObject var recorder: AudioRecorder
    @ObservedObject var player: FilePlayer
    @State private var isDropTargeted = false

    var body: some View {
        VStack(spacing: 18) {
            Text(statusText)
                .font(.headline)
                .foregroundStyle(recorder.isRecording ? .red : .primary)

            TimelineView(.periodic(from: .now, by: 0.1)) { _ in
                Text(formatTime(recorder.elapsed))
                    .font(.system(size: 40, weight: .medium, design: .monospaced))
            }

            LevelBar(level: recorder.level)
                .frame(height: 8)

            Button(action: recorder.toggle) {
                ZStack {
                    Circle()
                        .strokeBorder(Color.secondary.opacity(0.4), lineWidth: 4)
                        .frame(width: 84, height: 84)
                    if recorder.isRecording {
                        RoundedRectangle(cornerRadius: 6)
                            .fill(Color.red)
                            .frame(width: 32, height: 32)
                    } else {
                        Circle()
                            .fill(Color.red)
                            .frame(width: 64, height: 64)
                    }
                }
                .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.space, modifiers: [])
            .disabled(recorder.isBusy)
            .help(recorder.isRecording ? "Arrêter (espace)" : "Enregistrer le son du Mac (espace)")

            dropZone

            if let file = recorder.lastFile {
                HStack {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                    Text(file.lastPathComponent)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer()
                    Button("Afficher") {
                        NSWorkspace.shared.activateFileViewerSelecting([file])
                    }
                }
                .font(.callout)
            }

            if let message = recorder.errorMessage {
                VStack(spacing: 8) {
                    Text(message)
                        .font(.callout)
                        .foregroundStyle(.red)
                        .multilineTextAlignment(.center)
                    Button("Ouvrir les Réglages de confidentialité") {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                }
            }
        }
        .padding(24)
        .frame(width: 380)
        .onAppear {
            player.onFinish = { [recorder, player] in
                guard player.stopRecordingWhenDone else { return }
                player.stopRecordingWhenDone = false
                Task {
                    try? await Task.sleep(nanoseconds: 500_000_000) // petite marge en fin de fichier
                    await recorder.stop()
                }
            }
        }
    }

    private var dropZone: some View {
        VStack(spacing: 8) {
            Text("Dépose un MP3 / WAV ici")
                .foregroundStyle(.secondary)
            HStack {
                Button("Choisir un fichier…", action: chooseFile)
                if player.isPlaying {
                    Button("Arrêter la lecture") { player.stop() }
                }
            }
            if let name = player.fileName, player.isPlaying {
                Text("▶︎ \(name)")
                    .font(.caption)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        }
        .padding()
        .frame(maxWidth: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(style: StrokeStyle(lineWidth: 1.5, dash: [6]))
                .foregroundStyle(isDropTargeted ? Color.accentColor : Color.secondary.opacity(0.5))
        )
        .dropDestination(for: URL.self) { urls, _ in
            guard let url = urls.first else { return false }
            playAndRecord(url)
            return true
        } isTargeted: { isDropTargeted = $0 }
    }

    private var statusText: String {
        switch recorder.state {
        case .idle: return "Prêt"
        case .starting: return "Démarrage…"
        case .recording: return "● Enregistrement"
        case .stopping: return "Finalisation…"
        }
    }

    private func chooseFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.audio]
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            playAndRecord(url)
        }
    }

    /// Lance l'enregistrement (s'il ne tourne pas déjà), lit le fichier,
    /// et arrête l'enregistrement automatiquement à la fin.
    private func playAndRecord(_ url: URL) {
        Task {
            if !recorder.isRecording {
                await recorder.start()
                guard recorder.isRecording else { return }
                player.stopRecordingWhenDone = true
            }
            do {
                try player.play(url: url)
            } catch {
                recorder.errorMessage = "Impossible de lire « \(url.lastPathComponent) »."
            }
        }
    }

    private func formatTime(_ time: TimeInterval) -> String {
        let total = Int(time)
        let tenths = Int((time - Double(total)) * 10)
        return String(format: "%02d:%02d.%d", total / 60, total % 60, tenths)
    }
}

struct LevelBar: View {
    var level: Float

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.secondary.opacity(0.2))
                Capsule()
                    .fill(level > 0.9 ? Color.red : Color.green)
                    .frame(width: geometry.size.width * CGFloat(min(max(level, 0), 1)))
                    .animation(.linear(duration: 0.05), value: level)
            }
        }
    }
}

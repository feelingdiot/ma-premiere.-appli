import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct ContentView: View {
    @ObservedObject var recorder: AudioRecorder
    @ObservedObject var player: FilePlayer
    @ObservedObject var history: HistoryStore

    @AppStorage(AudioRecorder.Keys.trimSilence) private var trimSilence = true
    @AppStorage(AudioRecorder.Keys.useVideoTitle) private var useVideoTitle = true
    @State private var isDropTargeted = false

    var body: some View {
        VStack(spacing: 16) {
            sourcePicker

            Text(statusText)
                .font(.headline)
                .foregroundStyle(recorder.isRecording ? .red : .primary)

            TimelineView(.periodic(from: .now, by: 0.1)) { _ in
                Text(formatTime(recorder.elapsed, tenths: true))
                    .font(.system(size: 40, weight: .medium, design: .monospaced))
            }

            LevelBar(level: recorder.level)
                .frame(height: 8)

            recordButton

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
                    HStack {
                        Button("Ouvrir les Réglages") {
                            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
                                NSWorkspace.shared.open(url)
                            }
                        }
                        Button("Relancer SonCapture", action: relaunchApp)
                            .help("À faire après avoir activé l'autorisation : macOS ne l'applique qu'au redémarrage de l'app.")
                    }
                }
            }

            Divider()

            VStack(alignment: .leading, spacing: 6) {
                Toggle("Couper les silences au début et à la fin", isOn: $trimSilence)
                Toggle("Nommer le fichier avec le titre de la vidéo YouTube", isOn: $useVideoTitle)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .disabled(recorder.state != .idle)

            historySection
        }
        .padding(24)
        .frame(width: 420)
        .onAppear {
            history.refresh()
            recorder.refreshApps()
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

    // MARK: - Morceaux de l'interface

    private var sourcePicker: some View {
        Picker("Capter :", selection: $recorder.selectedBundleID) {
            Text("Tout le Mac").tag("")
            Divider()
            ForEach(recorder.apps) { app in
                Text(app.name).tag(app.bundleID)
            }
            if !recorder.selectedAppIsRunning {
                Text("\(recorder.sourceName) (fermée)").tag(recorder.selectedBundleID)
            }
        }
        .disabled(recorder.state != .idle)
        .help("Choisis une seule appli (ex. ton navigateur) pour ne pas enregistrer les notifications.")
    }

    private var recordButton: some View {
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
        .help(recorder.isRecording ? "Arrêter (espace)" : "Enregistrer (espace)")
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

    @ViewBuilder
    private var historySection: some View {
        if !history.items.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text("Dernières captures")
                    .font(.headline)
                Text("Glisse une capture vers Ableton, le Finder…")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                ScrollView {
                    VStack(spacing: 2) {
                        ForEach(history.items) { item in
                            HistoryRow(item: item, history: history)
                        }
                    }
                }
                .frame(maxHeight: 200)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: - Actions

    private var statusText: String {
        switch recorder.state {
        case .idle: return "Prêt"
        case .starting: return "Démarrage…"
        case .recording: return "● Enregistrement — \(recorder.sourceName)"
        case .stopping: return "Finalisation…"
        }
    }

    /// Quitte et rouvre l'app (nécessaire pour que macOS applique l'autorisation).
    private func relaunchApp() {
        let path = Bundle.main.bundleURL.path
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/sh")
        task.arguments = ["-c", "sleep 1; /usr/bin/open \"$0\"", path]
        try? task.run()
        NSApp.terminate(nil)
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
            recorder.playedFileName = url.deletingPathExtension().lastPathComponent
            do {
                try player.play(url: url)
            } catch {
                recorder.errorMessage = "Impossible de lire « \(url.lastPathComponent) »."
            }
        }
    }
}

struct HistoryRow: View {
    let item: HistoryStore.Item
    @ObservedObject var history: HistoryStore

    var body: some View {
        HStack(spacing: 8) {
            Button {
                history.togglePreview(item)
            } label: {
                Image(systemName: history.playingURL == item.url ? "stop.fill" : "play.fill")
                    .frame(width: 16)
            }
            .buttonStyle(.borderless)
            .help(history.playingURL == item.url ? "Arrêter l'écoute" : "Écouter")

            Image(systemName: "waveform")
                .foregroundStyle(.secondary)
            Text(item.name)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer()
            Text(formatTime(item.duration, tenths: false))
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
            Button {
                NSWorkspace.shared.activateFileViewerSelecting([item.url])
            } label: {
                Image(systemName: "folder")
            }
            .buttonStyle(.borderless)
            .help("Afficher dans le Finder")
        }
        .padding(.vertical, 4)
        .padding(.horizontal, 6)
        .background(RoundedRectangle(cornerRadius: 6).fill(Color.secondary.opacity(0.08)))
        .contentShape(Rectangle())
        .onDrag { NSItemProvider(contentsOf: item.url) ?? NSItemProvider() }
        .contextMenu {
            Button("Afficher dans le Finder") { NSWorkspace.shared.activateFileViewerSelecting([item.url]) }
            Button("Retirer de la liste") { history.remove(item) }
            Divider()
            Button("Mettre à la corbeille") { history.moveToTrash(item) }
        }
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

func formatTime(_ time: TimeInterval, tenths: Bool) -> String {
    let total = Int(time)
    if tenths {
        let tenth = Int((time - Double(total)) * 10)
        return String(format: "%02d:%02d.%d", total / 60, total % 60, tenth)
    }
    return String(format: "%d:%02d", total / 60, total % 60)
}

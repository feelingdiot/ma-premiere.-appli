import SwiftUI
import AppKit

@main
struct SonCaptureApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var history: HistoryStore
    @StateObject private var recorder: AudioRecorder
    @StateObject private var player = FilePlayer()

    init() {
        let history = HistoryStore()
        _history = StateObject(wrappedValue: history)
        _recorder = StateObject(wrappedValue: AudioRecorder(history: history))
    }

    var body: some Scene {
        Window("SonCapture", id: "main") {
            ContentView(recorder: recorder, player: player, history: history)
        }
        .windowResizability(.contentSize)

        MenuBarExtra {
            MenuBarContent(recorder: recorder, history: history)
        } label: {
            Image(systemName: recorder.isRecording ? "record.circle.fill" : "waveform")
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    // L'app reste disponible dans la barre des menus quand on ferme la fenêtre.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }
}

/// Menu de l'icône dans la barre des menus.
struct MenuBarContent: View {
    @ObservedObject var recorder: AudioRecorder
    @ObservedObject var history: HistoryStore
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button(recorder.isRecording ? "■ Arrêter l'enregistrement" : "● Enregistrer") {
            recorder.toggle()
        }
        .disabled(recorder.isBusy)

        Text("Source : \(recorder.sourceName)")

        if !history.items.isEmpty {
            Divider()
            Text("Dernières captures")
            ForEach(history.items.prefix(5)) { item in
                Button(item.name) {
                    NSWorkspace.shared.activateFileViewerSelecting([item.url])
                }
            }
        }

        Divider()
        Button("Ouvrir SonCapture") {
            openWindow(id: "main")
            NSApp.activate(ignoringOtherApps: true)
        }
        Button("Quitter SonCapture") {
            NSApp.terminate(nil)
        }
        .keyboardShortcut("q")
    }
}

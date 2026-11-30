import Foundation
import AppKit
import AVFoundation

/// Liste des dernières captures (gardée entre deux lancements) + pré-écoute.
@MainActor
final class HistoryStore: NSObject, ObservableObject, AVAudioPlayerDelegate {
    struct Item: Identifiable, Hashable {
        let url: URL
        let duration: TimeInterval
        var id: URL { url }
        var name: String { url.deletingPathExtension().lastPathComponent }
    }

    @Published private(set) var items: [Item] = []
    @Published private(set) var playingURL: URL?

    private var player: AVAudioPlayer?
    private let storageKey = "history.paths"
    private let maxItems = 20

    override init() {
        super.init()
        let paths = UserDefaults.standard.stringArray(forKey: storageKey) ?? []
        items = paths.compactMap { Self.makeItem(URL(fileURLWithPath: $0)) }
    }

    func add(_ url: URL) {
        guard let item = Self.makeItem(url) else { return }
        items.removeAll { $0.url == url }
        items.insert(item, at: 0)
        if items.count > maxItems { items.removeLast(items.count - maxItems) }
        save()
    }

    /// Retire de la liste les fichiers supprimés ou déplacés.
    func refresh() {
        let before = items.count
        items.removeAll { !FileManager.default.fileExists(atPath: $0.url.path) }
        if items.count != before { save() }
    }

    func remove(_ item: Item) {
        if playingURL == item.url { stopPreview() }
        items.removeAll { $0.url == item.url }
        save()
    }

    func moveToTrash(_ item: Item) {
        if playingURL == item.url { stopPreview() }
        try? FileManager.default.trashItem(at: item.url, resultingItemURL: nil)
        remove(item)
    }

    func togglePreview(_ item: Item) {
        if playingURL == item.url {
            stopPreview()
            return
        }
        stopPreview()
        guard let player = try? AVAudioPlayer(contentsOf: item.url) else { return }
        player.delegate = self
        player.play()
        self.player = player
        playingURL = item.url
    }

    func stopPreview() {
        player?.stop()
        player = nil
        playingURL = nil
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in
            self.player = nil
            self.playingURL = nil
        }
    }

    private func save() {
        UserDefaults.standard.set(items.map(\.url.path), forKey: storageKey)
    }

    private static func makeItem(_ url: URL) -> Item? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        var duration: TimeInterval = 0
        if let file = try? AVAudioFile(forReading: url), file.fileFormat.sampleRate > 0 {
            duration = Double(file.length) / file.fileFormat.sampleRate
        }
        return Item(url: url, duration: duration)
    }
}

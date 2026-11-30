import Foundation
import AVFoundation

/// Retire le silence au début et à la fin d'un fichier audio (en place).
enum SilenceTrimmer {
    /// Seuil : -60 dBFS.
    static let threshold: Float = 0.001
    /// Marge gardée avant le premier son et après le dernier.
    static let padBefore: Double = 0.05
    static let padAfter: Double = 0.3

    private static let chunkSize: AVAudioFrameCount = 65_536

    static func trim(url: URL) throws {
        guard let found = try findSound(in: url) else { return } // tout est silencieux : on ne touche à rien
        let (first, last, total, sampleRate) = found

        let start = max(0, first - AVAudioFramePosition(padBefore * sampleRate))
        let end = min(total, last + 1 + AVAudioFramePosition(padAfter * sampleRate))
        guard start > 0 || end < total else { return } // rien à couper

        let temporary = url.deletingLastPathComponent()
            .appendingPathComponent(".soncapture-\(UUID().uuidString).wav")
        do {
            try copyFrames(from: url, to: temporary, start: start, end: end)
            _ = try FileManager.default.replaceItemAt(url, withItemAt: temporary)
        } catch {
            try? FileManager.default.removeItem(at: temporary)
            throw error
        }
    }

    /// Renvoie la position du premier et du dernier échantillon non silencieux.
    private static func findSound(in url: URL) throws -> (AVAudioFramePosition, AVAudioFramePosition, AVAudioFramePosition, Double)? {
        let input = try AVAudioFile(forReading: url)
        let format = input.processingFormat
        let total = input.length
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunkSize) else { return nil }

        var first: AVAudioFramePosition?
        var last: AVAudioFramePosition = -1
        var position: AVAudioFramePosition = 0
        let channelCount = Int(format.channelCount)

        while position < total {
            let toRead = AVAudioFrameCount(min(AVAudioFramePosition(chunkSize), total - position))
            try input.read(into: buffer, frameCount: toRead)
            let frames = Int(buffer.frameLength)
            guard frames > 0, let data = buffer.floatChannelData else { break }

            for frame in 0..<frames {
                var loud = false
                for channel in 0..<channelCount where abs(data[channel][frame]) > threshold {
                    loud = true
                    break
                }
                if loud {
                    let absolute = position + AVAudioFramePosition(frame)
                    if first == nil { first = absolute }
                    last = absolute
                }
            }
            position += AVAudioFramePosition(frames)
        }

        guard let first, last >= first else { return nil }
        return (first, last, total, format.sampleRate)
    }

    private static func copyFrames(from source: URL, to destination: URL,
                                   start: AVAudioFramePosition, end: AVAudioFramePosition) throws {
        let input = try AVAudioFile(forReading: source)
        let format = input.processingFormat
        let output = try AVAudioFile(
            forWriting: destination,
            settings: input.fileFormat.settings,
            commonFormat: format.commonFormat,
            interleaved: format.isInterleaved
        )
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunkSize) else { return }

        input.framePosition = start
        var remaining = end - start
        while remaining > 0 {
            try input.read(into: buffer, frameCount: AVAudioFrameCount(min(AVAudioFramePosition(chunkSize), remaining)))
            guard buffer.frameLength > 0 else { break }
            try output.write(from: buffer)
            remaining -= AVAudioFramePosition(buffer.frameLength)
        }
        // `output` est libéré en sortant de la fonction : le fichier est finalisé.
    }
}

enum FileNaming {
    static var downloadsFolder: URL {
        FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Downloads")
    }

    /// "(3) Daft Punk - Around the World - YouTube - Google Chrome" -> "Daft Punk - Around the World"
    static func youTubeTitle(fromWindowTitle raw: String) -> String? {
        guard raw.range(of: "youtube", options: .caseInsensitive) != nil else { return nil }
        var title = raw
        // Compteur de notifications "(3) " au début.
        if let range = title.range(of: #"^\(\d+\)\s*"#, options: .regularExpression) {
            title.removeSubrange(range)
        }
        // " - YouTube", " - YouTube Music", " – YouTube - Google Chrome"…
        if let range = title.range(of: #"\s*[-–—|]\s*YouTube.*$"#, options: [.regularExpression, .caseInsensitive]) {
            title.removeSubrange(range)
        } else {
            return nil // une page YouTube sans titre de vidéo (accueil, recherche…)
        }
        let cleaned = sanitize(title)
        return cleaned.isEmpty ? nil : cleaned
    }

    static func sanitize(_ name: String) -> String {
        var result = name
        for character in ["/", ":", "\\"] {
            result = result.replacingOccurrences(of: character, with: "-")
        }
        result = result.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".")))
        return String(result.prefix(120))
    }

    static func uniqueURL(in folder: URL, baseName: String) -> URL {
        let base = sanitize(baseName)
        var candidate = folder.appendingPathComponent("\(base).wav")
        var index = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = folder.appendingPathComponent("\(base) \(index).wav")
            index += 1
        }
        return candidate
    }
}

import AppKit
import AVFoundation

/// Reads text aloud, preferring the gateway's TTS and falling back to the
/// system voice per sentence. Sentence-level fallback means one failed
/// request degrades one sentence, not the whole read.
@MainActor
final class SpeechService: NSObject {
    private var player: AVAudioPlayer?
    private var playbackContinuation: CheckedContinuation<Void, Never>?
    private let synthesizer = AVSpeechSynthesizer()
    private var task: Task<Void, Never>?

    var isSpeaking: Bool { player?.isPlaying == true || synthesizer.isSpeaking }

    func speak(_ text: String, settings: AppSettings, client: APIClient?) {
        stop()
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        let sentences = SentenceSplitter.split(trimmed)
        let language = settings.targetLang
        task = Task { [weak self] in
            guard let self else { return }
            var useServer = settings.useServerTTS && client != nil

            for sentence in sentences {
                if Task.isCancelled { return }
                if useServer, let client {
                    do {
                        let audio = try await client.speech(sentence)
                        if Task.isCancelled { return }
                        await self.play(audio)
                        continue
                    } catch {
                        Log.error("server TTS failed, using system voice: \(error.localizedDescription)")
                        useServer = false
                    }
                }
                self.speakLocally(sentence, language: language)
            }
        }
    }

    func stop() {
        task?.cancel()
        task = nil
        player?.stop()
        player = nil
        resolvePlayback()
        synthesizer.stopSpeaking(at: .immediate)
    }

    private func play(_ data: Data) async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            do {
                let audio = try AVAudioPlayer(data: data)
                audio.delegate = self
                player?.stop()
                player = audio
                playbackContinuation = continuation
                audio.play()
            } catch {
                Log.error("could not decode audio: \(error.localizedDescription)")
                continuation.resume()
            }
        }
    }

    private func resolvePlayback() {
        playbackContinuation?.resume()
        playbackContinuation = nil
    }

    private func speakLocally(_ text: String, language: String) {
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(language: Self.bcp47(language))
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate
        synthesizer.speak(utterance)
    }

    private static func bcp47(_ code: String) -> String {
        switch code {
        case "zh-Hans": "zh-CN"
        case "zh-Hant": "zh-TW"
        default: code
        }
    }
}

extension SpeechService: AVAudioPlayerDelegate {
    nonisolated func audioPlayerDidFinishPlaying(_: AVAudioPlayer, successfully _: Bool) {
        Task { @MainActor [weak self] in self?.resolvePlayback() }
    }

    nonisolated func audioPlayerDecodeErrorDidOccur(_: AVAudioPlayer, error: Error?) {
        Log.error("audio decode error: \(error?.localizedDescription ?? "unknown")")
        Task { @MainActor [weak self] in self?.resolvePlayback() }
    }
}

enum SentenceSplitter {
    private static let terminators: Set<Character> = [
        "。", "！", "？", "；", "…", "!", "?", ";", "\n"
    ]

    /// Sentence-ish chunks: long enough to sound natural, short enough that the
    /// first audio arrives fast and one TTS request stays cheap.
    static func split(_ text: String, limit: Int = 180) -> [String] {
        var chunks: [String] = []
        var current = ""

        func flush() {
            let trimmed = current.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { chunks.append(trimmed) }
            current.removeAll(keepingCapacity: true)
        }

        for character in text {
            current.append(character)
            if terminators.contains(character) || current.count >= limit {
                flush()
            }
        }
        flush()

        // Re-attach stray fragments ("Dr." / "3.") to the following sentence.
        var merged: [String] = []
        for chunk in chunks {
            if let last = merged.last, last.count < 4 {
                merged[merged.count - 1] = last + " " + chunk
            } else {
                merged.append(chunk)
            }
        }
        return merged
    }
}

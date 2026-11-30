import AppKit
import AVFoundation
import Observation

/// Reads text aloud, preferring the gateway's TTS and falling back to the
/// system voice per sentence. Sentence-level fallback means one failed
/// request degrades one sentence, not the whole read.
@MainActor
@Observable
final class SpeechService: NSObject {
    /// What the speak control shows. `preparing` is the gap between the click
    /// and the first sound — a network round trip on server TTS — so the
    /// button can acknowledge the press before audio exists. `speaking` starts
    /// only once audio is actually playing, never on the request alone.
    enum Phase: Equatable {
        case idle
        case preparing
        case speaking
    }

    private(set) var phase: Phase = .idle

    @ObservationIgnored private var player: AVAudioPlayer?
    @ObservationIgnored private var playbackContinuation: CheckedContinuation<Void, Never>?
    @ObservationIgnored private var localContinuation: CheckedContinuation<Void, Never>?
    /// The utterance the pending `localContinuation` belongs to. A cancel
    /// callback from a previous utterance must not resume the next one.
    @ObservationIgnored private var currentUtterance: AVSpeechUtterance?
    @ObservationIgnored private var task: Task<Void, Never>?
    private let synthesizer = AVSpeechSynthesizer()

    var isSpeaking: Bool { player?.isPlaying == true || synthesizer.isSpeaking }

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    func speak(_ text: String, settings: AppSettings, client: APIClient?) {
        stop()
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        let sentences = SentenceSplitter.split(trimmed)
        let language = settings.targetLang
        phase = .preparing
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
                await self.speakLocally(sentence, language: language)
            }
            // A cancelled task has already handed the phase to whoever
            // replaced it; setting idle here would stomp that.
            if !Task.isCancelled { self.phase = .idle }
        }
    }

    func stop() {
        task?.cancel()
        task = nil
        player?.stop()
        player = nil
        resolvePlayback()
        synthesizer.stopSpeaking(at: .immediate)
        currentUtterance = nil
        resolveLocal()
        phase = .idle
    }

    private func play(_ data: Data) async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            do {
                let audio = try AVAudioPlayer(data: data)
                audio.delegate = self
                player?.stop()
                player = audio
                playbackContinuation = continuation
                if audio.play() {
                    phase = .speaking
                } else {
                    Log.error("audio player refused to start")
                    player = nil
                    playbackContinuation = nil
                    continuation.resume()
                }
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

    /// Awaits the synthesizer per sentence so the caller knows when the last
    /// word has actually been spoken, not merely queued.
    private func speakLocally(_ text: String, language: String) async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            localContinuation = continuation
            let utterance = AVSpeechUtterance(string: text)
            utterance.voice = AVSpeechSynthesisVoice(language: Self.bcp47(language))
            utterance.rate = AVSpeechUtteranceDefaultSpeechRate
            currentUtterance = utterance
            synthesizer.speak(utterance)
        }
    }

    private func resolveLocal() {
        localContinuation?.resume()
        localContinuation = nil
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
    nonisolated func audioPlayerDidFinishPlaying(
        _ player: AVAudioPlayer, successfully _: Bool
    ) {
        Task { @MainActor [weak self] in
            guard let self, self.player === player else { return }
            self.player = nil
            self.resolvePlayback()
        }
    }

    nonisolated func audioPlayerDecodeErrorDidOccur(
        _ player: AVAudioPlayer, error: Error?
    ) {
        Log.error("audio decode error: \(error?.localizedDescription ?? "unknown")")
        Task { @MainActor [weak self] in
            guard let self, self.player === player else { return }
            self.player = nil
            self.resolvePlayback()
        }
    }
}

extension SpeechService: AVSpeechSynthesizerDelegate {
    nonisolated func speechSynthesizer(
        _ synthesizer: AVSpeechSynthesizer, didStart utterance: AVSpeechUtterance
    ) {
        Task { @MainActor [weak self] in
            guard let self, self.currentUtterance === utterance,
                  self.phase == .preparing else { return }
            self.phase = .speaking
        }
    }

    nonisolated func speechSynthesizer(
        _ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance
    ) {
        Task { @MainActor [weak self] in
            guard let self, self.currentUtterance === utterance else { return }
            self.currentUtterance = nil
            self.resolveLocal()
        }
    }

    nonisolated func speechSynthesizer(
        _ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance
    ) {
        Task { @MainActor [weak self] in
            guard let self, self.currentUtterance === utterance else { return }
            self.currentUtterance = nil
            self.resolveLocal()
        }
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

import Foundation
import CoreML
import WhisperKit

/// Result of transcribing one radio transmission.
struct ClipTranscription: Sendable {
    var text: String
    var avgLogprob: Float
    var noSpeechProb: Float
    /// Number pieces (e.g. "19", "niner") the model was less than 50% sure of.
    var uncertainNumberPieces: [String]
    var processingSeconds: Double
}

enum EngineError: LocalizedError {
    case notLoaded
    case modelMissing

    var errorDescription: String? {
        switch self {
        case .notLoaded: return "The speech model isn't loaded yet."
        case .modelMissing: return "The speech model isn't on this phone. Prepare it in Settings while on Wi-Fi."
        }
    }
}

/// Runs WhisperKit fully on the phone. One clip at a time; no network needed once the model is prepared.
actor TranscriptionEngine {
    private var whisper: WhisperKit?
    private var promptTokens: [Int]?
    private(set) var loadedModelID: String?

    var isLoaded: Bool { whisper != nil }

    /// Loads (and on first run, compiles for the Neural Engine) a model from a local folder.
    /// The first load of a new model can take a few minutes; later loads take seconds.
    func load(modelFolder: URL, modelID: String, vocabulary: String) async throws {
        if loadedModelID == modelID, whisper != nil {
            setVocabulary(vocabulary)
            return
        }
        if let old = whisper {
            await old.unloadModels()
        }
        whisper = nil
        loadedModelID = nil

        let compute = ModelComputeOptions(
            // CPU for the small mel step; GPU work is not allowed when the screen locks.
            melCompute: .cpuOnly,
            audioEncoderCompute: .cpuAndNeuralEngine,
            textDecoderCompute: .cpuAndNeuralEngine
        )
        let config = WhisperKitConfig(
            modelFolder: modelFolder.path,
            tokenizerFolder: AppPaths.tokenizers,
            computeOptions: compute,
            verbose: false,
            logLevel: .error,
            prewarm: true,
            load: true,
            download: false
        )
        let kit = try await WhisperKit(config)
        whisper = kit
        loadedModelID = modelID
        setVocabulary(vocabulary)
    }

    func unload() async {
        if let kit = whisper { await kit.unloadModels() }
        whisper = nil
        loadedModelID = nil
    }

    func setVocabulary(_ vocabulary: String) {
        guard let tokenizer = whisper?.tokenizer else { promptTokens = nil; return }
        let trimmed = vocabulary.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { promptTokens = nil; return }
        let begin = tokenizer.specialTokens.specialTokenBegin
        promptTokens = tokenizer.encode(text: " " + trimmed).filter { $0 < begin }
    }

    /// Transcribes one transmission (16 kHz mono samples). Returns nil when the clip holds no usable speech.
    func transcribe(_ samples: [Float]) async throws -> ClipTranscription? {
        guard let whisper else { throw EngineError.notLoaded }
        let started = Date()

        let options = DecodingOptions(
            verbose: false,
            task: .transcribe,
            language: "en",
            temperature: 0,
            temperatureFallbackCount: 2,
            usePrefillPrompt: true,
            skipSpecialTokens: true,
            withoutTimestamps: true,
            wordTimestamps: false,
            promptTokens: promptTokens,
            suppressBlank: true,
            compressionRatioThreshold: 2.4,
            logProbThreshold: -1.0,
            noSpeechThreshold: 0.6
        )

        let results = try await whisper.transcribe(audioArray: samples, decodeOptions: options)
        let segments = results.flatMap { $0.segments }
        guard !segments.isEmpty else { return nil }

        let text = TextCleanup.clean(segments.map(\.text).joined(separator: " "))
        let avgLogprob = segments.map(\.avgLogprob).reduce(0, +) / Float(segments.count)
        let noSpeech = segments.map(\.noSpeechProb).max() ?? 0

        if TextCleanup.isLikelyHallucination(text, noSpeechProb: noSpeech, avgLogprob: avgLogprob) {
            return nil
        }

        var uncertain: [String] = []
        if let tokenizer = whisper.tokenizer {
            let begin = tokenizer.specialTokens.specialTokenBegin
            let threshold = log(Float(0.5))
            for segment in segments {
                for (index, token) in segment.tokens.enumerated() where token < begin {
                    guard index < segment.tokenLogProbs.count,
                          let logProb = segment.tokenLogProbs[index][token],
                          logProb < threshold else { continue }
                    let piece = tokenizer.decode(tokens: [token]).trimmingCharacters(in: .whitespaces)
                    if ATCFormatter.isNumberPiece(piece) { uncertain.append(piece) }
                }
            }
        }

        return ClipTranscription(
            text: text,
            avgLogprob: avgLogprob,
            noSpeechProb: noSpeech,
            uncertainNumberPieces: uncertain,
            processingSeconds: Date().timeIntervalSince(started)
        )
    }
}

enum TextCleanup {
    /// Strips leftover special-token text and extra spaces.
    static func clean(_ raw: String) -> String {
        var s = raw
        if let regex = try? NSRegularExpression(pattern: "<\\|[^|]*\\|>") {
            s = regex.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: "")
        }
        s = s.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Whisper sometimes "hears" stock phrases in static. Drop those.
    static func isLikelyHallucination(_ text: String, noSpeechProb: Float, avgLogprob: Float) -> Bool {
        let t = text.lowercased().trimmingCharacters(in: CharacterSet.punctuationCharacters.union(.whitespaces))
        if t.isEmpty { return true }
        let stock: Set<String> = [
            "you", "thank you", "thanks for watching", "thank you for watching", "bye",
            "thank you very much", "please subscribe", "so", "okay"
        ]
        if stock.contains(t) { return true }
        if noSpeechProb > 0.6 && avgLogprob < -1.0 { return true }
        return false
    }
}

import Foundation

/// One radio transmission heard during a flight.
struct Transmission: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var index: Int
    /// Seconds from the start of the recording.
    var start: Double
    var end: Double
    /// Exactly what the model wrote.
    var rawText: String
    /// Spoken numbers turned into digits; what the screen shows.
    var displayText: String
    var avgLogprob: Float
    var noSpeechProb: Float
    var uncertainNumberPieces: [String]
    /// Mentions our callsign.
    var forUs: Bool
    /// File name of the saved 16 kHz WAV clip in the flight's clips folder.
    var clipFile: String
    /// How long the phone took to transcribe it.
    var processingSeconds: Double

    /// Model was unsure about the whole transmission.
    var isLowConfidence: Bool { avgLogprob < -0.8 }
}

/// Everything saved about one flight. Stored as flight.json in the flight's folder.
struct FlightRecord: Identifiable, Codable, Hashable {
    var id: String              // folder name, e.g. 2026-12-04_1432
    var startedAt: Date
    var endedAt: Date?
    var aircraft: String
    var callsign: String
    var modelID: String
    var audioFile: String = "audio.caf"   // CAF survives a crash better than M4A
    var transmissions: [Transmission] = []
    var notes: String = ""

    var duration: TimeInterval { (endedAt ?? Date()).timeIntervalSince(startedAt) }
}

import AVFoundation
import Foundation

/// Saves flights on the phone, one folder each, visible in Finder and the Files app:
///
///     Documents/Flights/2026-12-04_1432/
///         flight.json      transcript and details
///         transcript.txt   plain-text transcript
///         audio.caf        the whole recording (16 kHz mono AAC)
///         clips/0001.wav   each transmission, for review and model training
enum FlightStore {
    static func folder(for id: String) -> URL {
        AppPaths.flights.appendingPathComponent(id, isDirectory: true)
    }

    static func clipsFolder(for id: String) -> URL {
        folder(for: id).appendingPathComponent("clips", isDirectory: true)
    }

    static func newFlightID(date: Date = Date()) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd_HHmmss"
        return f.string(from: date)
    }

    static func create(_ record: FlightRecord) throws {
        try FileManager.default.createDirectory(at: clipsFolder(for: record.id), withIntermediateDirectories: true)
        try save(record)
    }

    static func save(_ record: FlightRecord) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(record)
        try data.write(to: folder(for: record.id).appendingPathComponent("flight.json"), options: .atomic)
        let text = transcriptText(record)
        try text.data(using: .utf8)?.write(to: folder(for: record.id).appendingPathComponent("transcript.txt"), options: .atomic)
    }

    static func load(id: String) -> FlightRecord? {
        let url = folder(for: id).appendingPathComponent("flight.json")
        guard let data = try? Data(contentsOf: url) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(FlightRecord.self, from: data)
    }

    static func all() -> [FlightRecord] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: AppPaths.flights.path)) ?? []
        return names.compactMap { load(id: $0) }.sorted { $0.startedAt > $1.startedAt }
    }

    static func delete(id: String) {
        try? FileManager.default.removeItem(at: folder(for: id))
    }

    /// Writes one transmission as a 16-bit, 16 kHz mono WAV.
    static func writeClip(_ samples: [Float], flightID: String, fileName: String) throws {
        let url = clipsFolder(for: flightID).appendingPathComponent(fileName)
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: Double(TransmissionDetector.sampleRate),
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
        ]
        let file = try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: AudioCapture.targetFormat, frameCapacity: AVAudioFrameCount(samples.count)),
              let channel = buffer.floatChannelData?[0] else { return }
        samples.withUnsafeBufferPointer { src in
            channel.update(from: src.baseAddress!, count: samples.count)
        }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        try file.write(from: buffer)
    }

    static func clipURL(flightID: String, fileName: String) -> URL {
        clipsFolder(for: flightID).appendingPathComponent(fileName)
    }

    static func transcriptText(_ record: FlightRecord) -> String {
        let df = DateFormatter()
        df.dateStyle = .medium
        df.timeStyle = .short
        var lines = [
            "Flight \(record.id) — \(record.aircraft)",
            "Started \(df.string(from: record.startedAt))",
            "Model \(record.modelID)",
            "",
        ]
        for t in record.transmissions {
            let mark = t.forUs ? "▶" : " "
            let flag = t.isLowConfidence ? " (?)" : ""
            lines.append("\(mark) [\(timestamp(t.start))] \(t.displayText)\(flag)")
        }
        return lines.joined(separator: "\n") + "\n"
    }

    static func timestamp(_ seconds: Double) -> String {
        let s = Int(seconds.rounded(.down))
        return String(format: "%02d:%02d:%02d", s / 3600, (s % 3600) / 60, s % 60)
    }
}

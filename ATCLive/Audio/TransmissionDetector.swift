import Foundation

/// One radio transmission cut out of the audio stream.
struct DetectedClip: Sendable {
    let samples: [Float]      // 16 kHz mono
    let startSample: Int      // position since recording started
    let endSample: Int

    var startSeconds: Double { Double(startSample) / Double(TransmissionDetector.sampleRate) }
    var endSeconds: Double { Double(endSample) / Double(TransmissionDetector.sampleRate) }
    var duration: Double { Double(samples.count) / Double(TransmissionDetector.sampleRate) }
}

/// Splits continuous radio audio into separate transmissions using loudness.
///
/// Radio traffic is mostly silence (squelch closed) broken by short transmissions, so each
/// transmission is cut out and transcribed on its own as soon as it ends. That keeps the
/// model idle most of the flight, which saves battery and heat.
///
/// Not thread-safe: call `process` from one serial queue.
final class TransmissionDetector {
    static let sampleRate = 16_000

    // Frame and timing constants (20 ms frames).
    let frameSize = 320
    let calibrationFrames = 50      // first 1 s learns the background level
    let startFrames = 3             // 60 ms loud to start a transmission
    let hangoverFrames = 35         // 700 ms quiet to end it
    let prerollFrames = 15          // keep 300 ms before the start
    let tailFrames = 10             // keep 200 ms after the end
    let minLoudFrames = 15          // ignore blips with less than 300 ms of signal
    let maxClipFrames = 1_400       // cut at 28 s (Whisper reads 30 s windows)

    /// dB above the background level that counts as a transmission. Higher = less sensitive.
    var sensitivityDB: Float
    /// Never treat anything quieter than this as speech, however quiet the background.
    var absoluteFloorDB: Float = -60

    /// Called when a transmission starts (sample position).
    var onStart: ((Int) -> Void)?
    /// Called with each finished transmission.
    var onClip: ((DetectedClip) -> Void)?
    /// Called when a started transmission turned out too short to keep.
    var onDiscard: (() -> Void)?

    private(set) var noiseFloorDB: Float = -70
    private(set) var lastFrameDB: Float = -100
    private(set) var isInTransmission = false

    private var pending: [Float] = []
    private var preroll: [Float] = []
    private var clip: [Float] = []
    private var framesSeen = 0
    private var calibrationSum: Float = 0
    private var loudRun = 0
    private var quietRun = 0
    private var loudFramesInClip = 0
    private var processedSamples = 0
    private var clipStart = 0

    init(sensitivityDB: Float = 10) {
        self.sensitivityDB = sensitivityDB
    }

    var thresholdDB: Float { max(noiseFloorDB + sensitivityDB, absoluteFloorDB) }

    func process(_ samples: [Float]) {
        pending.append(contentsOf: samples)
        var index = 0
        while pending.count - index >= frameSize {
            handle(frame: pending[index ..< index + frameSize])
            index += frameSize
        }
        if index > 0 { pending.removeFirst(index) }
    }

    /// Ends any transmission in progress (call when recording stops).
    func flush() {
        if isInTransmission { finish() }
    }

    static func rmsDB(_ frame: ArraySlice<Float>) -> Float {
        guard !frame.isEmpty else { return -100 }
        var sum: Float = 0
        for s in frame { sum += s * s }
        let rms = (sum / Float(frame.count)).squareRoot()
        return 20 * log10(max(rms, 1e-7))
    }

    private func handle(frame: ArraySlice<Float>) {
        let db = Self.rmsDB(frame)
        lastFrameDB = db
        framesSeen += 1
        processedSamples += frame.count

        // Learn the background level before detecting anything.
        if framesSeen <= calibrationFrames {
            calibrationSum += db
            if framesSeen == calibrationFrames {
                noiseFloorDB = calibrationSum / Float(calibrationFrames)
            }
            appendPreroll(frame)
            return
        }

        let loud = db > thresholdDB

        if !isInTransmission {
            // Background level follows quiet audio: falls quickly, rises slowly.
            if db < noiseFloorDB {
                noiseFloorDB = 0.7 * noiseFloorDB + 0.3 * db
            } else if !loud {
                noiseFloorDB = 0.995 * noiseFloorDB + 0.005 * db
            }
            appendPreroll(frame)
            loudRun = loud ? loudRun + 1 : 0
            if loudRun >= startFrames {
                isInTransmission = true
                clip = preroll
                clipStart = processedSamples - preroll.count
                preroll.removeAll(keepingCapacity: true)
                loudFramesInClip = loudRun
                loudRun = 0
                quietRun = 0
                onStart?(clipStart)
            }
        } else {
            clip.append(contentsOf: frame)
            quietRun = loud ? 0 : quietRun + 1
            if loud { loudFramesInClip += 1 }
            if quietRun >= hangoverFrames || clip.count >= maxClipFrames * frameSize {
                finish()
            }
        }
    }

    private func appendPreroll(_ frame: ArraySlice<Float>) {
        preroll.append(contentsOf: frame)
        let maxCount = prerollFrames * frameSize
        if preroll.count > maxCount { preroll.removeFirst(preroll.count - maxCount) }
    }

    private func finish() {
        let trailingQuiet = quietRun * frameSize
        let trim = max(0, trailingQuiet - tailFrames * frameSize)
        let samples = trim > 0 ? Array(clip.dropLast(trim)) : clip
        isInTransmission = false
        quietRun = 0
        loudRun = 0
        clip.removeAll(keepingCapacity: true)

        let enoughSignal = loudFramesInClip >= minLoudFrames
        loudFramesInClip = 0
        if enoughSignal {
            onClip?(DetectedClip(samples: samples, startSample: clipStart, endSample: clipStart + samples.count))
        } else {
            onDiscard?()
        }
    }
}

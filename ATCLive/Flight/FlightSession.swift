import Foundation
import Observation
import UIKit

/// Runs a flight: records the cable audio, cuts it into transmissions, transcribes each one
/// on the phone, and saves everything to the flight's folder.
@MainActor
@Observable
final class FlightSession {
    enum ModelState: Equatable {
        case notOnPhone          // needs a download in Settings (on Wi-Fi)
        case loading(String)
        case ready(String)       // model title
        case failed(String)
    }

    // What the screen shows
    private(set) var isRecording = false
    private(set) var record: FlightRecord?
    private(set) var transmissions: [Transmission] = []
    private(set) var isReceiving = false
    /// Transmissions heard but not transcribed yet.
    var pendingCount: Int { max(0, clipsDetected - clipsHandled) }
    private var clipsDetected = 0
    private var clipsHandled = 0
    private(set) var input = AudioCapture.InputInfo(name: "—", isCable: false)
    private(set) var levelDB: Float = -100
    private(set) var thresholdDB: Float = -60
    private(set) var modelState: ModelState = .notOnPhone
    private(set) var thermalState: ProcessInfo.ThermalState = ProcessInfo.processInfo.thermalState
    private(set) var batteryLevel: Float = -1
    var errorMessage: String?
    /// Transmissions already revealed in tap-to-reveal mode.
    var revealed: Set<UUID> = []

    let models: ModelManager

    @ObservationIgnored private let engine = TranscriptionEngine()
    @ObservationIgnored private let capture = AudioCapture()
    @ObservationIgnored private let detectorQueue = DispatchQueue(label: "atclive.detector", qos: .userInitiated)
    @ObservationIgnored private var detector: TransmissionDetector?
    @ObservationIgnored private var clipContinuation: AsyncStream<DetectedClip>.Continuation?
    @ObservationIgnored private var worker: Task<Void, Never>?
    @ObservationIgnored private var nextIndex = 1
    @ObservationIgnored private var lastLevelPost = Date.distantPast
    @ObservationIgnored private var observers: [NSObjectProtocol] = []

    init() {
        models = ModelManager()
        UIDevice.current.isBatteryMonitoringEnabled = true
        batteryLevel = UIDevice.current.batteryLevel
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: ProcessInfo.thermalStateDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.thermalState = ProcessInfo.processInfo.thermalState }
        })
        observers.append(center.addObserver(forName: UIDevice.batteryLevelDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.batteryLevel = UIDevice.current.batteryLevel }
        })
        capture.onInputChange = { [weak self] info in
            MainActor.assumeIsolated { self?.input = info }
        }
    }

    // MARK: Model

    var selectedModel: ModelEntry {
        ModelCatalog.entry(id: AppSettings.current.modelID) ?? ModelCatalog.defaultModel
    }

    /// Loads the selected model if it's on the phone. Safe to call repeatedly.
    func loadSelectedModel() async {
        if case .loading = modelState { return }
        let entry = selectedModel
        guard let folder = models.folder(for: entry) else {
            modelState = .notOnPhone
            return
        }
        if case .ready = modelState, await engine.loadedModelID == entry.id {
            await engine.setVocabulary(AppSettings.current.vocabulary)
            return
        }
        modelState = .loading("Loading \(entry.title)… The first load after a download can take a few minutes.")
        do {
            try await engine.load(modelFolder: folder, modelID: entry.id, vocabulary: AppSettings.current.vocabulary)
            modelState = .ready(entry.title)
        } catch {
            modelState = .failed(error.localizedDescription)
        }
    }

    func unloadModel() async {
        await engine.unload()
        modelState = .notOnPhone
    }

    /// Downloads (if needed) and loads the selected model. Do this on Wi-Fi before flying.
    func prepareSelectedModel() async {
        let entry = selectedModel
        if !models.isOnPhone(entry) {
            do {
                _ = try await models.download(entry)
            } catch {
                modelState = .failed("Download failed: \(error.localizedDescription)")
                return
            }
        }
        await loadSelectedModel()
    }

    // MARK: Flight

    func startFlight() async {
        guard !isRecording else { return }
        errorMessage = nil

        guard await AudioCapture.requestPermission() else {
            errorMessage = AudioCapture.CaptureError.permissionDenied.errorDescription
            return
        }

        let settings = AppSettings.current
        let id = FlightStore.newFlightID()
        let newRecord = FlightRecord(
            id: id,
            startedAt: Date(),
            aircraft: settings.aircraft,
            callsign: settings.callsign,
            modelID: settings.modelID
        )
        do {
            try FlightStore.create(newRecord)
        } catch {
            errorMessage = "Couldn't create the flight folder: \(error.localizedDescription)"
            return
        }

        record = newRecord
        transmissions = []
        revealed = []
        nextIndex = 1
        clipsDetected = 0
        clipsHandled = 0
        isReceiving = false

        // Transcription worker: one clip at a time, in order.
        let (stream, continuation) = AsyncStream<DetectedClip>.makeStream()
        clipContinuation = continuation
        worker = Task { [weak self] in
            for await clip in stream {
                await self?.handle(clip: clip)
            }
        }

        // Detector runs on its own queue; results hop to the main actor.
        let detector = TransmissionDetector(sensitivityDB: Float(settings.sensitivityDB))
        detector.onStart = { [weak self] _ in
            Task { @MainActor in self?.isReceiving = true }
        }
        detector.onDiscard = { [weak self] in
            Task { @MainActor in self?.isReceiving = false }
        }
        detector.onClip = { [weak self] clip in
            continuation.yield(clip)   // thread-safe; keeps clips in order
            Task { @MainActor in
                guard let self else { return }
                self.isReceiving = false
                self.clipsDetected += 1
            }
        }
        self.detector = detector

        let queue = detectorQueue
        capture.onSamples = { [detector] samples in
            queue.async {
                detector.process(samples)
            }
        }
        capture.onLevel = { [weak self, detector] level in
            Task { @MainActor in
                guard let self else { return }
                let now = Date()
                guard now.timeIntervalSince(self.lastLevelPost) > 0.1 else { return }
                self.lastLevelPost = now
                self.levelDB = level
                self.thresholdDB = detector.thresholdDB
            }
        }

        do {
            try capture.start(recordingTo: FlightStore.folder(for: id).appendingPathComponent(newRecord.audioFile))
            input = capture.currentInput()
            isRecording = true
            UIApplication.shared.isIdleTimerDisabled = settings.keepScreenOn
        } catch {
            errorMessage = "Couldn't start recording: \(error.localizedDescription)"
            clipContinuation?.finish()
            clipContinuation = nil
            record = nil
        }
    }

    func stopFlight() {
        guard isRecording else { return }
        capture.stop()
        capture.onSamples = nil
        capture.onLevel = nil
        isRecording = false
        isReceiving = false
        UIApplication.shared.isIdleTimerDisabled = false

        // Finish any transmission in progress, then let the worker drain the queue.
        let continuation = clipContinuation
        detectorQueue.async { [detector = self.detector] in
            detector?.flush()
            continuation?.finish()
        }
        clipContinuation = nil

        if var r = record {
            r.endedAt = Date()
            r.transmissions = transmissions
            record = r
            try? FlightStore.save(r)
        }
    }

    // MARK: Per transmission

    private func handle(clip: DetectedClip) async {
        guard let flightID = record?.id else { return }
        let index = nextIndex
        nextIndex += 1
        let fileName = String(format: "%04d.wav", index)
        let samples = clip.samples

        // Save the clip off the main thread.
        await Task.detached(priority: .utility) {
            try? FlightStore.writeClip(samples, flightID: flightID, fileName: fileName)
        }.value

        let settings = AppSettings.current
        var transmission = Transmission(
            index: index,
            start: clip.startSeconds,
            end: clip.endSeconds,
            rawText: "",
            displayText: "",
            avgLogprob: 0,
            noSpeechProb: 0,
            uncertainNumberPieces: [],
            forUs: false,
            clipFile: fileName,
            processingSeconds: 0
        )

        if await engine.isLoaded {
            do {
                guard let result = try await engine.transcribe(samples) else {
                    // Static or noise: drop it.
                    try? FileManager.default.removeItem(at: FlightStore.clipURL(flightID: flightID, fileName: fileName))
                    clipsHandled += 1
                    return
                }
                transmission.rawText = result.text
                transmission.displayText = ATCFormatter.normalize(result.text)
                transmission.avgLogprob = result.avgLogprob
                transmission.noSpeechProb = result.noSpeechProb
                transmission.uncertainNumberPieces = result.uncertainNumberPieces
                transmission.processingSeconds = result.processingSeconds
                transmission.forUs = ATCFormatter.mentions(callsign: settings.callsign, in: transmission.displayText)
            } catch {
                transmission.displayText = "(couldn't transcribe: \(error.localizedDescription))"
            }
        } else {
            transmission.displayText = "(recorded — no model loaded)"
            transmission.avgLogprob = -10
        }

        transmissions.append(transmission)
        clipsHandled += 1

        if var r = record {
            r.transmissions = transmissions
            record = r
            try? FlightStore.save(r)   // small file; saving in order keeps it consistent
        }
    }

    // MARK: Display helpers

    /// The call the big card shows: the newest one for us, or the newest of any if none is for us yet.
    var lastCall: Transmission? {
        transmissions.last(where: \.forUs) ?? transmissions.last
    }
}

import AVFoundation

/// Captures audio from the aircraft cable (USB input) — or the phone mic if no cable —
/// saves it to a file, and hands 16 kHz mono samples to the transmission detector.
final class AudioCapture {
    struct InputInfo: Equatable {
        var name: String
        var isCable: Bool
    }

    enum CaptureError: LocalizedError {
        case noInput
        case permissionDenied

        var errorDescription: String? {
            switch self {
            case .noInput: return "No audio input is available."
            case .permissionDenied: return "Microphone access is off. Turn it on in Settings > Privacy > Microphone."
            }
        }
    }

    /// 16 kHz mono samples, delivered on a background queue.
    var onSamples: (([Float]) -> Void)?
    /// Input level in dBFS, delivered on a background queue.
    var onLevel: ((Float) -> Void)?
    /// Input changed (cable plugged or unplugged), delivered on the main queue.
    var onInputChange: ((InputInfo) -> Void)?

    static let targetFormat = AVAudioFormat(
        commonFormat: .pcmFormatFloat32,
        sampleRate: Double(TransmissionDetector.sampleRate),
        channels: 1,
        interleaved: false
    )!

    private let engine = AVAudioEngine()
    private var converter: AVAudioConverter?
    private var converterInputFormat: AVAudioFormat?
    private var file: AVAudioFile?
    private let fileLock = NSLock()
    private var observers: [NSObjectProtocol] = []
    private(set) var isRunning = false

    // MARK: Session

    static func requestPermission() async -> Bool {
        await AVAudioApplication.requestRecordPermission()
    }

    /// Sets up the audio session and prefers the USB cable when present.
    @discardableResult
    func configureSession() throws -> InputInfo {
        let session = AVAudioSession.sharedInstance()
        // .measurement turns off the phone's voice processing and automatic gain, which suits line-level radio audio.
        try session.setCategory(.record, mode: .measurement, options: [])
        try session.setActive(true)
        preferCable()
        return currentInput()
    }

    func currentInput() -> InputInfo {
        let port = AVAudioSession.sharedInstance().currentRoute.inputs.first
        return InputInfo(name: port?.portName ?? "No input", isCable: port?.portType == .usbAudio)
    }

    private func preferCable() {
        let session = AVAudioSession.sharedInstance()
        if let usb = session.availableInputs?.first(where: { $0.portType == .usbAudio }) {
            try? session.setPreferredInput(usb)
        } else {
            try? session.setPreferredInput(nil)
        }
    }

    // MARK: Start / stop

    func start(recordingTo url: URL) throws {
        guard !isRunning else { return }
        try configureSession()

        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: Double(TransmissionDetector.sampleRate),
            AVNumberOfChannelsKey: 1,
            AVEncoderBitRateKey: 32_000,
        ]
        let newFile = try AVAudioFile(
            forWriting: url,
            settings: settings,
            commonFormat: .pcmFormatFloat32,
            interleaved: false
        )
        fileLock.lock(); file = newFile; fileLock.unlock()

        try startEngine()
        isRunning = true
        addObservers()
    }

    func stop() {
        guard isRunning else { return }
        isRunning = false
        removeObservers()
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        fileLock.lock(); file = nil; fileLock.unlock()   // closes and finalizes the file
        converter = nil
        converterInputFormat = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private func startEngine() throws {
        let input = engine.inputNode
        input.removeTap(onBus: 0)
        let inFormat = input.outputFormat(forBus: 0)
        guard inFormat.sampleRate > 0, inFormat.channelCount > 0 else { throw CaptureError.noInput }

        let newConverter = AVAudioConverter(from: inFormat, to: Self.targetFormat)
        newConverter?.downmix = true
        converter = newConverter
        converterInputFormat = inFormat

        input.installTap(onBus: 0, bufferSize: 4096, format: inFormat) { [weak self] buffer, _ in
            self?.handle(buffer)
        }
        engine.prepare()
        try engine.start()
    }

    /// Restarts after the input changes (for example the cable is plugged in mid-flight).
    private func restartEngine() {
        guard isRunning else { return }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        preferCable()
        do {
            try startEngine()
        } catch {
            // Try again shortly; the new route may not be ready yet.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                guard let self, self.isRunning, !self.engine.isRunning else { return }
                try? self.startEngine()
            }
        }
    }

    // MARK: Audio processing (tap thread)

    private func handle(_ buffer: AVAudioPCMBuffer) {
        guard let converter else { return }
        let ratio = Self.targetFormat.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 64
        guard let out = AVAudioPCMBuffer(pcmFormat: Self.targetFormat, frameCapacity: capacity) else { return }

        var supplied = false
        var error: NSError?
        let status = converter.convert(to: out, error: &error) { _, inputStatus in
            if supplied {
                inputStatus.pointee = .noDataNow
                return nil
            }
            supplied = true
            inputStatus.pointee = .haveData
            return buffer
        }
        guard status != .error, out.frameLength > 0, let channel = out.floatChannelData?[0] else { return }

        fileLock.lock()
        try? file?.write(from: out)
        fileLock.unlock()

        let samples = Array(UnsafeBufferPointer(start: channel, count: Int(out.frameLength)))
        onLevel?(TransmissionDetector.rmsDB(samples[...]))
        onSamples?(samples)
    }

    // MARK: Notifications

    private func addObservers() {
        let center = NotificationCenter.default
        observers.append(center.addObserver(
            forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            let before = self.currentInput()
            self.preferCable()
            let after = self.currentInput()
            if before != after || self.converterInputFormat != self.engine.inputNode.outputFormat(forBus: 0) {
                self.restartEngine()
            }
            self.onInputChange?(self.currentInput())
        })
        observers.append(center.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main
        ) { [weak self] _ in
            self?.restartEngine()
            if let self { self.onInputChange?(self.currentInput()) }
        })
        observers.append(center.addObserver(
            forName: AVAudioSession.interruptionNotification, object: nil, queue: .main
        ) { [weak self] note in
            guard let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  AVAudioSession.InterruptionType(rawValue: raw) == .ended else { return }
            try? AVAudioSession.sharedInstance().setActive(true)
            self?.restartEngine()
        })
    }

    private func removeObservers() {
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        observers.removeAll()
    }
}

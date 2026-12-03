import SwiftUI

/// The only screen used in the air: status strip, the last call in large type, history below,
/// and a start/stop button.
struct LiveView: View {
    @Environment(FlightSession.self) private var session
    @AppStorage(SettingKey.cardFontSize) private var cardFontSize = Defaults.cardFontSize
    @AppStorage(SettingKey.tapToReveal) private var tapToReveal = Defaults.tapToReveal
    @State private var confirmStop = false

    var body: some View {
        VStack(spacing: 10) {
            StatusStrip()

            if let message = session.errorMessage {
                Text(message)
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(Theme.danger)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            if session.isRecording || !session.transmissions.isEmpty {
                LastCallCard(fontSize: cardFontSize, tapToReveal: tapToReveal)
                HistoryList()
            } else {
                ReadyPanel()
                Spacer()
            }

            startStopButton
        }
        .padding(.horizontal, 12)
        .padding(.top, 6)
        .padding(.bottom, 8)
        .background(Theme.background)
    }

    @ViewBuilder
    private var startStopButton: some View {
        if session.isRecording {
            Button {
                confirmStop = true
            } label: {
                Label("Stop flight", systemImage: "stop.fill")
                    .font(.title3.weight(.bold))
                    .frame(maxWidth: .infinity, minHeight: 52)
            }
            .buttonStyle(.bordered)
            .tint(Theme.danger)
            .confirmationDialog("Stop recording this flight?", isPresented: $confirmStop, titleVisibility: .visible) {
                Button("Stop flight", role: .destructive) { session.stopFlight() }
                Button("Keep recording", role: .cancel) {}
            }
        } else {
            Button {
                Task { await session.startFlight() }
            } label: {
                Label("Start flight", systemImage: "record.circle")
                    .font(.title3.weight(.bold))
                    .frame(maxWidth: .infinity, minHeight: 52)
            }
            .buttonStyle(.borderedProminent)
            .tint(Theme.good)
        }
    }
}

// MARK: - Status strip

struct StatusStrip: View {
    @Environment(FlightSession.self) private var session

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 12) {
                if session.isRecording, let start = session.record?.startedAt {
                    HStack(spacing: 5) {
                        Circle().fill(Theme.danger).frame(width: 10, height: 10)
                        TimelineView(.periodic(from: .now, by: 1)) { context in
                            Text(FlightStore.timestamp(context.date.timeIntervalSince(start)))
                                .monospacedDigit()
                        }
                    }
                    .font(.subheadline.weight(.bold))
                } else {
                    Text("Not recording").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.quiet)
                }

                Spacer()

                inputBadge
                modelBadge
                batteryBadge
            }
            if session.isRecording {
                LevelMeter(level: session.levelDB, threshold: session.thresholdDB, receiving: session.isReceiving)
                    .frame(height: 8)
            }
        }
        .padding(10)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 12))
    }

    private var inputBadge: some View {
        let cable = session.input.isCable
        return Label(cable ? "Cable" : "Phone mic", systemImage: cable ? "cable.connector" : "mic.fill")
            .font(.caption.weight(.bold))
            .foregroundStyle(session.isRecording ? (cable ? Theme.good : Theme.warning) : Theme.quiet)
    }

    @ViewBuilder
    private var modelBadge: some View {
        switch session.modelState {
        case .ready:
            Image(systemName: "brain").foregroundStyle(Theme.good)
        case .loading:
            ProgressView().controlSize(.mini)
        case .notOnPhone, .failed:
            Image(systemName: "brain").foregroundStyle(Theme.danger)
        }
    }

    @ViewBuilder
    private var batteryBadge: some View {
        let hot = session.thermalState == .serious || session.thermalState == .critical
        HStack(spacing: 3) {
            if hot {
                Image(systemName: "thermometer.sun.fill").foregroundStyle(Theme.danger)
            }
            if session.batteryLevel >= 0 {
                Text("\(Int(session.batteryLevel * 100))%")
                    .monospacedDigit()
                    .foregroundStyle(session.batteryLevel < 0.2 ? Theme.danger : Theme.quiet)
            }
        }
        .font(.caption.weight(.semibold))
    }
}

struct LevelMeter: View {
    var level: Float
    var threshold: Float
    var receiving: Bool

    private func fraction(_ db: Float) -> CGFloat {
        CGFloat(min(1, max(0, (db + 80) / 80)))   // -80 dB … 0 dB
    }

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color(white: 0.2))
                Capsule()
                    .fill(receiving ? Theme.accent : Theme.quiet)
                    .frame(width: geo.size.width * fraction(level))
                Rectangle()
                    .fill(Theme.number)
                    .frame(width: 2)
                    .offset(x: geo.size.width * fraction(threshold))
            }
        }
        .accessibilityLabel("Input level")
    }
}

// MARK: - Last call

struct LastCallCard: View {
    @Environment(FlightSession.self) private var session
    var fontSize: Double
    var tapToReveal: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            header
            if let call = session.lastCall {
                let hidden = tapToReveal && !session.revealed.contains(call.id)
                ZStack {
                    Text(CallText.styled(call.displayText, uncertainPieces: call.uncertainNumberPieces, size: fontSize,
                                         baseColor: call.isLowConfidence ? Theme.quiet : Theme.text))
                        .lineSpacing(4)
                        .minimumScaleFactor(0.6)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .blur(radius: hidden ? 18 : 0)
                    if hidden {
                        Text("Tap to reveal")
                            .font(.title2.weight(.bold))
                            .foregroundStyle(Theme.accent)
                    }
                }
                .contentShape(Rectangle())
                .onTapGesture { session.revealed.insert(call.id) }

                if call.isLowConfidence {
                    Text("Low confidence — confirm by ear")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(Theme.warning)
                }
            } else {
                Text("Listening…")
                    .font(.system(size: fontSize * 0.7, weight: .semibold))
                    .foregroundStyle(Theme.quiet)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: 170, alignment: .topLeading)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 16))
        .overlay(
            RoundedRectangle(cornerRadius: 16)
                .stroke(session.lastCall?.forUs == true ? Theme.accent : .clear, lineWidth: 2)
        )
    }

    private var header: some View {
        HStack(spacing: 8) {
            if let call = session.lastCall {
                Text(call.forUs ? "FOR US" : "LATEST")
                    .font(.caption.weight(.black))
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(call.forUs ? Theme.accent : Color(white: 0.3), in: Capsule())
                    .foregroundStyle(.black)
                if let start = session.record?.startedAt {
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        let ago = max(0, context.date.timeIntervalSince(start) - call.end)
                        Text(ago < 60 ? "\(Int(ago)) s ago" : "\(Int(ago / 60)) min ago")
                            .monospacedDigit()
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Theme.quiet)
                }
            }
            Spacer()
            if session.isReceiving {
                Label("Receiving", systemImage: "dot.radiowaves.left.and.right")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(Theme.accent)
                    .symbolEffect(.pulse)
            } else if session.pendingCount > 0 {
                Label("Transcribing", systemImage: "ellipsis")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(Theme.quiet)
            }
        }
    }
}

// MARK: - History

struct HistoryList: View {
    @Environment(FlightSession.self) private var session

    var body: some View {
        let lastID = session.lastCall?.id
        let rows = session.transmissions.reversed().filter { $0.id != lastID }
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 10) {
                ForEach(rows) { t in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(FlightStore.timestamp(t.start))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(Theme.quiet)
                        Text(CallText.styled(t.displayText, uncertainPieces: t.uncertainNumberPieces, size: 17,
                                             baseColor: t.forUs ? Theme.text : Theme.quiet,
                                             emphasizeNumbers: t.forUs))
                    }
                    .padding(.leading, 8)
                    .overlay(alignment: .leading) {
                        if t.forUs { Rectangle().fill(Theme.accent).frame(width: 3) }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

// MARK: - Before the flight

struct ReadyPanel: View {
    @Environment(FlightSession.self) private var session

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Before you start")
                .font(.headline)
            checklistRow(ok: modelReady, text: modelText)
            checklistRow(ok: true, text: "Plug in the Nflightcam cable. The badge turns green when it's in use.")
            checklistRow(ok: true, text: "Turn Bluetooth off so the headset doesn't take over the audio.")
            checklistRow(ok: true, text: "Airplane mode is fine — everything runs on the phone.")
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 16))
    }

    private var modelReady: Bool {
        if case .ready = session.modelState { return true }
        return false
    }

    private var modelText: String {
        switch session.modelState {
        case .ready(let title): return "Model ready: \(title)."
        case .loading(let message): return message
        case .notOnPhone: return "No model on the phone yet. Go to Settings > Speech model and tap Prepare, on Wi-Fi."
        case .failed(let message): return "Model problem: \(message)"
        }
    }

    private func checklistRow(ok: Bool, text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(ok ? Theme.good : Theme.warning)
            Text(text).font(.subheadline)
        }
    }
}

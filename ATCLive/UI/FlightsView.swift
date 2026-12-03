import AVFoundation
import SwiftUI

struct FlightsView: View {
    @Environment(FlightSession.self) private var session
    @State private var flights: [FlightRecord] = []

    var body: some View {
        NavigationStack {
            List {
                if flights.isEmpty {
                    Text("No flights yet. Start one on the Live tab.")
                        .foregroundStyle(Theme.quiet)
                }
                ForEach(flights) { flight in
                    NavigationLink(value: flight.id) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(flight.startedAt.formatted(date: .abbreviated, time: .shortened))
                                .font(.headline)
                            Text("\(flight.aircraft) · \(FlightStore.timestamp(flight.duration)) · \(flight.transmissions.count) calls")
                                .font(.subheadline)
                                .foregroundStyle(Theme.quiet)
                        }
                    }
                }
                .onDelete { offsets in
                    for i in offsets where flights[i].id != session.record?.id || !session.isRecording {
                        FlightStore.delete(id: flights[i].id)
                    }
                    reload()
                }
            }
            .navigationTitle("Flights")
            .navigationDestination(for: String.self) { id in
                FlightDetailView(flightID: id)
            }
            .onAppear(perform: reload)
            .refreshable { reload() }
        }
    }

    private func reload() { flights = FlightStore.all() }
}

struct FlightDetailView: View {
    let flightID: String
    @Environment(FlightSession.self) private var session
    @State private var record: FlightRecord?
    @State private var player = ClipPlayer()

    var body: some View {
        List {
            if let record {
                Section {
                    LabeledContent("Aircraft", value: record.aircraft)
                    LabeledContent("Length", value: FlightStore.timestamp(record.duration))
                    LabeledContent("Calls", value: "\(record.transmissions.count)")
                    LabeledContent("Model", value: record.modelID.replacingOccurrences(of: "hub:", with: ""))
                }
                Section {
                    ForEach(record.transmissions) { t in
                        Button {
                            guard !session.isRecording else { return }
                            player.play(FlightStore.clipURL(flightID: flightID, fileName: t.clipFile), id: t.id)
                        } label: {
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Image(systemName: player.playingID == t.id ? "speaker.wave.2.fill" : "play.circle")
                                    .foregroundStyle(Theme.accent)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(FlightStore.timestamp(t.start))
                                        .font(.caption.monospacedDigit())
                                        .foregroundStyle(Theme.quiet)
                                    Text(CallText.styled(t.displayText, uncertainPieces: t.uncertainNumberPieces, size: 16,
                                                         baseColor: t.forUs ? Theme.text : Theme.quiet))
                                }
                            }
                        }
                        .buttonStyle(.plain)
                    }
                } header: {
                    Text("Transcript")
                } footer: {
                    Text(session.isRecording
                         ? "Playback is off while a flight is recording."
                         : "Tap a call to hear it. Files are in Files > On My iPhone > ATC Live > Flights.")
                }
            } else {
                Text("This flight couldn't be read.")
            }
        }
        .navigationTitle(record?.startedAt.formatted(date: .abbreviated, time: .shortened) ?? "Flight")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let record {
                ShareLink(item: FlightStore.transcriptText(record)) {
                    Image(systemName: "square.and.arrow.up")
                }
            }
        }
        .onAppear { record = FlightStore.load(id: flightID) }
        .onDisappear { player.stop() }
    }
}

/// Plays one saved clip at a time.
@MainActor
@Observable
final class ClipPlayer {
    private(set) var playingID: UUID?
    @ObservationIgnored private var player: AVAudioPlayer?
    @ObservationIgnored private let delegate = FinishDelegate()

    init() {
        delegate.onFinish = { [weak self] in
            Task { @MainActor in self?.stop() }
        }
    }

    func play(_ url: URL, id: UUID) {
        if playingID == id { stop(); return }
        stop()
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
        try? AVAudioSession.sharedInstance().setActive(true)
        guard let p = try? AVAudioPlayer(contentsOf: url) else { return }
        p.delegate = delegate
        p.play()
        player = p
        playingID = id
    }

    func stop() {
        player?.stop()
        player = nil
        playingID = nil
    }
}

private final class FinishDelegate: NSObject, AVAudioPlayerDelegate {
    var onFinish: (() -> Void)?

    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        onFinish?()
    }
}

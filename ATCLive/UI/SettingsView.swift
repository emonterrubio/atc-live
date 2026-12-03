import SwiftUI

struct SettingsView: View {
    @Environment(FlightSession.self) private var session

    @AppStorage(SettingKey.aircraft) private var aircraft = Defaults.aircraft
    @AppStorage(SettingKey.callsign) private var callsign = Defaults.callsign
    @AppStorage(SettingKey.cardFontSize) private var cardFontSize = Defaults.cardFontSize
    @AppStorage(SettingKey.tapToReveal) private var tapToReveal = Defaults.tapToReveal
    @AppStorage(SettingKey.keepScreenOn) private var keepScreenOn = Defaults.keepScreenOn
    @AppStorage(SettingKey.sensitivityDB) private var sensitivityDB = Defaults.sensitivityDB
    @AppStorage(SettingKey.vocabulary) private var vocabulary = Defaults.vocabulary
    @AppStorage(SettingKey.modelID) private var modelID = Defaults.modelID

    @State private var entries: [ModelEntry] = ModelCatalog.all()

    var body: some View {
        NavigationStack {
            Form {
                aircraftSection
                displaySection
                detectionSection
                modelSection
                vocabularySection
                aboutSection
            }
            .navigationTitle("Settings")
            .onAppear { entries = ModelCatalog.all() }
        }
    }

    // MARK: Sections

    private var aircraftSection: some View {
        Section {
            TextField("Aircraft", text: $aircraft)
                .textInputAutocapitalization(.characters)
                .autocorrectionDisabled()
            TextField("Callsign (tail number)", text: $callsign)
                .textInputAutocapitalization(.characters)
                .autocorrectionDisabled()
        } header: {
            Text("Aircraft")
        } footer: {
            Text("Calls that mention \(ATCFormatter.callsignForms(callsign).map { $0.uppercased() }.joined(separator: " or ")) are marked FOR US.")
        }
    }

    private var displaySection: some View {
        Section("In-flight display") {
            VStack(alignment: .leading) {
                Text("Last call text size: \(Int(cardFontSize)) pt")
                Slider(value: $cardFontSize, in: 22 ... 56, step: 2)
            }
            Text(CallText.styled("Sling 473VL, runway 19 right, cleared for takeoff", uncertainPieces: [], size: cardFontSize))
                .lineLimit(3)
                .minimumScaleFactor(0.5)
            Toggle("Tap to reveal", isOn: $tapToReveal)
            Toggle("Keep screen on while recording", isOn: $keepScreenOn)
        }
    }

    private var detectionSection: some View {
        Section {
            VStack(alignment: .leading) {
                Text("Sensitivity: \(Int(sensitivityDB)) dB above background")
                Slider(value: $sensitivityDB, in: 4 ... 20, step: 1)
            }
        } header: {
            Text("Transmission detection")
        } footer: {
            Text("Lower catches quiet calls but may pick up static. Higher ignores static but may miss quiet calls. Applies to the next flight.")
        }
    }

    private var modelSection: some View {
        Section {
            Picker("Model", selection: $modelID) {
                ForEach(entries) { entry in
                    Text(entry.title).tag(entry.id)
                }
            }
            .onChange(of: modelID) {
                Task { await session.loadSelectedModel() }
            }

            let entry = ModelCatalog.entry(id: modelID) ?? ModelCatalog.defaultModel
            Text(entry.detail).font(.footnote).foregroundStyle(Theme.quiet)

            HStack {
                Text("Status")
                Spacer()
                Text(statusText(for: entry))
                    .foregroundStyle(Theme.quiet)
                    .multilineTextAlignment(.trailing)
            }

            if let progress = session.models.downloadProgress {
                ProgressView(value: progress) {
                    Text("Downloading… \(Int(progress * 100))%")
                }
            }

            Button {
                Task { await session.prepareSelectedModel() }
            } label: {
                Label(session.models.isOnPhone(entry) ? "Load model" : "Prepare model (download on Wi-Fi)",
                      systemImage: "arrow.down.circle")
            }
            .disabled(session.models.isWorking || session.isRecording)

            if session.models.isOnPhone(entry), case .hub = entry.source {
                Button("Delete downloaded model", role: .destructive) {
                    Task {
                        await session.unloadModel()
                        session.models.delete(entry)
                    }
                }
                .disabled(session.isRecording)
            }
        } header: {
            Text("Speech model")
        } footer: {
            Text("Prepare the model before flying, on Wi-Fi. The first load after a download can take a few minutes while the phone optimizes it. To use a converted ATC model, copy its folder from your Mac into ATC Live > Models (Finder, with the phone connected), then pick it here.")
        }
    }

    private var vocabularySection: some View {
        Section {
            TextEditor(text: $vocabulary)
                .frame(minHeight: 110)
                .font(.callout)
            Button("Reset to default") { vocabulary = Defaults.vocabulary }
                .onChange(of: vocabulary) {
                    Task { await session.loadSelectedModel() }
                }
        } header: {
            Text("Local words")
        } footer: {
            Text("Names and phrasing that nudge the model toward what you'll hear. Keep it short. Applies when the model loads.")
        }
    }

    private var aboutSection: some View {
        Section {
            LabeledContent("Version", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—")
        } footer: {
            Text("ATC Live is a listening aid. The screen confirms what you heard; it never replaces it. If your ear and the screen disagree, ask ATC to say again.")
        }
    }

    private func statusText(for entry: ModelEntry) -> String {
        if session.models.isWorking { return session.models.status }
        switch session.modelState {
        case .ready(let title) where title == entry.title: return "Loaded"
        case .loading: return "Loading…"
        case .failed(let message): return message
        default: return session.models.isOnPhone(entry) ? "On phone" : "Not downloaded"
        }
    }
}

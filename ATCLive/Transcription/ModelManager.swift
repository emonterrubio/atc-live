import Foundation
import Observation
import WhisperKit

/// Downloads stock models (on Wi-Fi, on the ground) and finds model folders on the phone.
@MainActor
@Observable
final class ModelManager {
    var downloadProgress: Double?
    var isWorking = false
    var status: String = ""
    var lastError: String?

    private let pathKeyPrefix = "modelPath."

    /// The model folder on this phone, if the model is ready to use offline.
    func folder(for entry: ModelEntry) -> URL? {
        let fm = FileManager.default
        let candidate: URL
        switch entry.source {
        case .local(let name):
            candidate = AppPaths.importedModels.appendingPathComponent(name, isDirectory: true)
        case .hub:
            guard let relative = UserDefaults.standard.string(forKey: pathKeyPrefix + entry.id) else { return nil }
            candidate = AppPaths.appSupport.appendingPathComponent(relative, isDirectory: true)
        }
        let encoder = candidate.appendingPathComponent("AudioEncoder.mlmodelc")
        return fm.fileExists(atPath: encoder.path) ? candidate : nil
    }

    func isOnPhone(_ entry: ModelEntry) -> Bool { folder(for: entry) != nil }

    /// Downloads a Hugging Face model. Needs internet; do this before the flight.
    func download(_ entry: ModelEntry) async throws -> URL {
        guard case let .hub(repo, variant) = entry.source else {
            throw EngineError.modelMissing
        }
        isWorking = true
        lastError = nil
        downloadProgress = 0
        status = "Downloading \(entry.title)…"
        defer {
            isWorking = false
            downloadProgress = nil
        }
        do {
            let url = try await WhisperKit.download(
                variant: variant,
                downloadBase: AppPaths.hubModels,
                from: repo,
                progressCallback: { [weak self] progress in
                    let fraction = progress.fractionCompleted
                    Task { @MainActor in self?.downloadProgress = fraction }
                }
            )
            let base = AppPaths.appSupport.resolvingSymlinksInPath().path
            let full = url.resolvingSymlinksInPath().path
            let relative = full.hasPrefix(base + "/") ? String(full.dropFirst(base.count + 1)) : full
            UserDefaults.standard.set(relative, forKey: pathKeyPrefix + entry.id)
            status = "Downloaded \(entry.title)."
            return url
        } catch {
            lastError = error.localizedDescription
            status = "Download failed."
            throw error
        }
    }

    func delete(_ entry: ModelEntry) {
        guard let folder = folder(for: entry) else { return }
        try? FileManager.default.removeItem(at: folder)
        if case .hub = entry.source {
            UserDefaults.standard.removeObject(forKey: pathKeyPrefix + entry.id)
        }
    }
}

import Foundation

/// A speech model the app can run. Either one hosted on Hugging Face (downloaded once on Wi-Fi)
/// or a folder you copied into the app's Documents/Models folder from your Mac (for converted ATC models).
struct ModelEntry: Identifiable, Hashable {
    enum Source: Hashable {
        case hub(repo: String, variant: String)
        case local(folderName: String)
    }

    let id: String
    let title: String
    let detail: String
    let source: Source
}

enum ModelCatalog {
    static let stockRepo = "argmaxinc/whisperkit-coreml"

    /// Whisper large-v3 turbo (Sept 2024 release), compressed to about 626 MB. Best accuracy of the stock models.
    static let defaultModel = ModelEntry(
        id: "hub:openai_whisper-large-v3-v20240930_626MB",
        title: "Whisper large-v3 turbo",
        detail: "Stock model, about 630 MB. Best accuracy until an ATC model is installed.",
        source: .hub(repo: stockRepo, variant: "openai_whisper-large-v3-v20240930_626MB")
    )

    /// Much smaller and cooler-running; a fallback if the phone gets hot.
    static let smallModel = ModelEntry(
        id: "hub:openai_whisper-small.en",
        title: "Whisper small (English)",
        detail: "Stock model, about 250 MB. Faster and cooler, less accurate.",
        source: .hub(repo: stockRepo, variant: "openai_whisper-small.en")
    )

    static let hubModels = [defaultModel, smallModel]

    /// Folders in Documents/Models that look like WhisperKit model folders.
    static func localModels() -> [ModelEntry] {
        let fm = FileManager.default
        let dir = AppPaths.importedModels
        guard let names = try? fm.contentsOfDirectory(atPath: dir.path) else { return [] }
        return names.sorted().compactMap { name in
            let folder = dir.appendingPathComponent(name)
            let encoder = folder.appendingPathComponent("AudioEncoder.mlmodelc")
            guard fm.fileExists(atPath: encoder.path) else { return nil }
            return ModelEntry(
                id: "local:\(name)",
                title: name,
                detail: "Copied from your Mac (Documents/Models).",
                source: .local(folderName: name)
            )
        }
    }

    static func all() -> [ModelEntry] { hubModels + localModels() }

    static func entry(id: String) -> ModelEntry? { all().first { $0.id == id } }
}

enum AppPaths {
    static var documents: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    static var appSupport: URL {
        let url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// Where Hugging Face downloads go. Not visible in Files, excluded from iCloud backup.
    static var hubModels: URL { ensure(appSupport.appendingPathComponent("Models", isDirectory: true), noBackup: true) }

    /// Tokenizer cache, so the model loads with no internet connection.
    static var tokenizers: URL { ensure(appSupport.appendingPathComponent("Tokenizers", isDirectory: true), noBackup: true) }

    /// Visible in Finder / Files: drop converted model folders here.
    static var importedModels: URL { ensure(documents.appendingPathComponent("Models", isDirectory: true), noBackup: true) }

    /// Visible in Finder / Files: one folder per flight.
    static var flights: URL { ensure(documents.appendingPathComponent("Flights", isDirectory: true), noBackup: false) }

    private static func ensure(_ url: URL, noBackup: Bool) -> URL {
        let fm = FileManager.default
        if !fm.fileExists(atPath: url.path) {
            try? fm.createDirectory(at: url, withIntermediateDirectories: true)
        }
        if noBackup {
            var u = url
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try? u.setResourceValues(values)
        }
        return url
    }
}

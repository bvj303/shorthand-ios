import CryptoKit
import Foundation

/// What to download, pinned to one revision with a checksum for every file.
struct ModelManifest: Codable, Sendable {
    struct File: Codable, Sendable {
        let path: String
        let saveAs: String
        let bytes: Int64
        let sha256: String
    }

    let id: LocalModel
    let repository: String
    let revision: String
    let files: [File]

    var bytes: Int64 { files.reduce(0) { $0 + $1.bytes } }

    func url(for file: File) -> URL {
        URL(string: "https://huggingface.co")!.appendingPathComponent("\(repository)/resolve/\(revision)/\(file.path)")
    }

    static func bundled(_ model: LocalModel) throws -> ModelManifest {
        guard let url = Bundle.main.url(forResource: "SpeechModels", withExtension: "json"),
              let manifest = try JSONDecoder().decode([ModelManifest].self, from: Data(contentsOf: url))
                .first(where: { $0.id == model })
        else { throw ModelInstallError.noManifest }
        return manifest
    }
}

enum ModelInstallError: Error {
    case noManifest, wrongContents(String), badResponse(Int)
}

/// Downloads a model, checks every file, then moves it into place in one step.
/// Files that already arrived are kept, so a retry carries on.
struct ModelInstaller: Sendable {
    /// Downloads to a temporary file, reporting the bytes received so far.
    typealias Fetch = @Sendable (URL, @escaping @Sendable (Int64) -> Void) async throws -> URL

    let store: ModelStore
    var fetch: Fetch = ModelInstaller.download

    func install(_ manifest: ModelManifest, progress: @escaping @Sendable (Double) -> Void) async throws {
        let files = FileManager.default
        var staging = store.staging(for: manifest.id)
        try files.createDirectory(at: staging, withIntermediateDirectories: true)
        // They can be downloaded again, so they don't belong in a backup.
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try staging.setResourceValues(values)

        let total = Double(max(1, manifest.bytes))
        var done: Int64 = 0
        for file in manifest.files {
            try Task.checkCancellation()
            let destination = staging.appendingPathComponent(file.saveAs)
            if try !Self.matches(destination, file) {
                let base = done
                let temporary = try await fetch(manifest.url(for: file)) { progress(Double(base + $0) / total) }
                defer { try? files.removeItem(at: temporary) }
                guard try Self.matches(temporary, file) else { throw ModelInstallError.wrongContents(file.path) }
                try files.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? files.removeItem(at: destination)
                try files.moveItem(at: temporary, to: destination)
            }
            done += file.bytes
            progress(Double(done) / total)
        }
        let final = store.location(of: manifest.id)
        try? files.removeItem(at: final)
        try files.moveItem(at: staging, to: final)
    }

    private static func matches(_ url: URL, _ file: ModelManifest.File) throws -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        var hash = SHA256()
        while let chunk = try handle.read(upToCount: 4 << 20), !chunk.isEmpty { hash.update(data: chunk) }
        return hash.finalize().map { String(format: "%02x", $0) }.joined() == file.sha256
    }

    private static func download(_ url: URL, progress: @escaping @Sendable (Int64) -> Void) async throws -> URL {
        let watcher = ProgressWatcher(progress)
        let (file, response) = try await URLSession.shared.download(from: url, delegate: watcher)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else {
            try? FileManager.default.removeItem(at: file)
            throw ModelInstallError.badResponse(status)
        }
        return file
    }
}

private final class ProgressWatcher: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let report: @Sendable (Int64) -> Void
    private var observation: NSKeyValueObservation?

    init(_ report: @escaping @Sendable (Int64) -> Void) { self.report = report }

    func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) {
        observation = task.observe(\.countOfBytesReceived) { [report] task, _ in report(task.countOfBytesReceived) }
    }
}

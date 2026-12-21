import SwiftUI

/// Tracks each model's download for the settings screen.
@MainActor @Observable
final class ModelDownloads {
    enum State: Equatable { case missing, downloading(Double), installed, failed }

    private let store = ModelStore.shared
    private var active: [LocalModel: State] = [:]
    private var tasks: [LocalModel: Task<Void, Never>] = [:]

    func state(of model: LocalModel) -> State {
        active[model] ?? (store?.folder(for: model) != nil ? .installed : .missing)
    }

    func start(_ model: LocalModel) {
        guard tasks[model] == nil else { return }
        active[model] = .downloading(0)
        tasks[model] = Task {
            // The screen locking would pause the download.
            UIApplication.shared.isIdleTimerDisabled = true
            defer {
                tasks[model] = nil
                if tasks.isEmpty { UIApplication.shared.isIdleTimerDisabled = false }
            }
            do {
                guard let store else { throw CocoaError(.fileNoSuchFile) }
                try await ModelInstaller(store: store).install(.bundled(model)) { progress in
                    Task { @MainActor in
                        if case .downloading = self.active[model] { self.active[model] = .downloading(progress) }
                    }
                }
                active[model] = .installed
                Diagnostics.log("Downloaded \(model.rawValue)")
            } catch {
                Diagnostics.log("Downloading \(model.rawValue) failed: \(error)")
                active[model] = Task.isCancelled ? .missing : .failed
            }
        }
    }

    func cancel(_ model: LocalModel) { tasks[model]?.cancel() }

    func remove(_ model: LocalModel) {
        do { try store?.remove(model) } catch { Diagnostics.log("Removing \(model.rawValue) failed: \(error)") }
        active[model] = nil
    }
}

/// Download, progress and removal for one model.
struct ModelRow: View {
    let model: LocalModel
    let downloads: ModelDownloads

    private var size: String {
        guard let bytes = try? ModelManifest.bundled(model).bytes else { return "" }
        return bytes.formatted(.byteCount(style: .file))
    }

    var body: some View {
        switch downloads.state(of: model) {
        case .missing:
            Button("Download (\(size))") { downloads.start(model) }
        case .failed:
            LabeledContent("Download stopped") { Button("Try Again") { downloads.start(model) } }
        case .downloading(let progress):
            ProgressView(value: progress) {
                LabeledContent("Downloading \(size)") { Button("Cancel") { downloads.cancel(model) } }
            }
            Text("Keep Shorthand open until this finishes.").font(.footnote).foregroundStyle(.secondary)
        case .installed:
            LabeledContent("Downloaded") { Button("Remove", role: .destructive) { downloads.remove(model) } }
        }
    }
}

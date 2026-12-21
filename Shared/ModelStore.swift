import Foundation

/// Speech models the owner can download. They correct Apple's live text.
enum LocalModel: String, CaseIterable, Codable, Sendable {
    case fluid, cohere
}

/// Downloaded models, in the App Group so the keyboard can load what the app
/// downloaded. A model's folder exists only once all of it is verified.
struct ModelStore: Sendable {
    let root: URL

    static var shared: ModelStore? {
        AppGroup.container.map { ModelStore(root: $0.appendingPathComponent("Library/Application Support/Models")) }
    }

    func location(of model: LocalModel) -> URL { root.appendingPathComponent(model.rawValue) }
    func staging(for model: LocalModel) -> URL { root.appendingPathComponent("\(model.rawValue).partial") }

    func folder(for model: LocalModel) -> URL? {
        let url = location(of: model)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    func remove(_ model: LocalModel) throws {
        for url in [location(of: model), staging(for: model)] where FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.removeItem(at: url)
        }
    }
}

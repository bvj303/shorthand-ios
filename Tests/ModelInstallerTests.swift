import CryptoKit
import Foundation
import Testing
@testable import Shorthand

private final class FakeServer: @unchecked Sendable {
    var contents: [String: Data] = [:]
    var requests: [String] = []
    func fetch(_ url: URL, _ progress: @escaping @Sendable (Int64) -> Void) async throws -> URL {
        requests.append(url.absoluteString)
        guard let data = contents[url.lastPathComponent] else { throw URLError(.notConnectedToInternet) }
        progress(Int64(data.count))
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try data.write(to: file)
        return file
    }
}

struct ModelInstallerTests {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent("models-\(UUID().uuidString)")
    private let server = FakeServer()
    private let a = Data("first".utf8), b = Data("second".utf8)

    private var manifest: ModelManifest {
        func file(_ path: String, _ saveAs: String, _ data: Data) -> ModelManifest.File {
            .init(path: path, saveAs: saveAs, bytes: Int64(data.count),
                  sha256: SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined())
        }
        return ModelManifest(id: .fluid, repository: "maker/model", revision: "abc",
                             files: [file("q8/a.bin", "Encoder.mlmodelc/a.bin", a), file("b.json", "b.json", b)])
    }
    private var store: ModelStore { ModelStore(root: root) }
    private func install(_ progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws {
        try await ModelInstaller(store: store, fetch: server.fetch).install(manifest, progress: progress)
    }

    @Test func installsVerifiedFilesFromAPinnedRevision() async throws {
        server.contents = ["a.bin": a, "b.json": b]
        #expect(store.folder(for: .fluid) == nil)
        try await install()
        let folder = try #require(store.folder(for: .fluid))
        #expect(try Data(contentsOf: folder.appendingPathComponent("Encoder.mlmodelc/a.bin")) == a)
        #expect(server.requests.first == "https://huggingface.co/maker/model/resolve/abc/q8/a.bin")
    }

    @Test func aFileThatDoesNotMatchIsNeverInstalled() async {
        server.contents = ["a.bin": Data("wrong".utf8), "b.json": b]
        await #expect(throws: ModelInstallError.self) { try await install() }
        #expect(store.folder(for: .fluid) == nil)
    }

    @Test func aRetryKeepsFilesThatAlreadyArrived() async throws {
        server.contents = ["a.bin": a]
        await #expect(throws: URLError.self) { try await install() }
        #expect(store.folder(for: .fluid) == nil)
        server.contents["b.json"] = b
        try await install()
        #expect(store.folder(for: .fluid) != nil)
        #expect(server.requests.filter { $0.hasSuffix("a.bin") }.count == 1)
    }

    @Test func removingFreesTheFiles() async throws {
        server.contents = ["a.bin": a, "b.json": b]
        try await install()
        try store.remove(.fluid)
        #expect(store.folder(for: .fluid) == nil)
    }

    @Test func theBundledListCoversEveryModelSafely() throws {
        for model in LocalModel.allCases {
            let manifest = try ModelManifest.bundled(model)
            #expect(manifest.files.count > 5)
            #expect(manifest.revision.count == 40)
            #expect(manifest.files.allSatisfy { !$0.saveAs.contains("..") && !$0.saveAs.hasPrefix("/") && $0.sha256.count == 64 })
        }
    }
}

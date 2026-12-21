import Foundation
import Testing
@testable import Shorthand

private struct Broken: Error {}

@MainActor
private final class LiveEngine: SpeechEngine {
    final class Utterance: SpeechUtterance {
        var text = "cuba needs"
        var result: Result<String, Error> = .success("cuba needs")
        var sampleCount = 0, isCancelled = false
        func append(_ samples: [Float], sampleRate: Double) { sampleCount += samples.count }
        func finish() async throws -> String { try result.get() }
        func cancel() { isCancelled = true }
    }
    let utterance = Utterance()
    var fails = false
    func prepare() async throws { if fails { throw Broken() } }
    func makeUtterance(onPartial: @escaping @MainActor (String) -> Void) -> any SpeechUtterance { utterance }
}

private actor FakeCorrector: Corrector {
    var result: Result<String, Error>
    let loadFails: Bool
    private(set) var heard: [Float] = []
    init(_ result: Result<String, Error> = .success("Kubernetes"), loadFails: Bool = false) {
        self.result = result
        self.loadFails = loadFails
    }
    func load() async throws { if loadFails { throw Broken() } }
    func transcribe(_ samples: [Float]) async throws -> String { heard = samples; return try result.get() }
}

@MainActor
struct CorrectingEngineTests {
    private let live = LiveEngine()

    private func dictate(_ corrector: FakeCorrector, prepared: Bool = true, seconds: Int = 1) async throws -> String {
        let engine = CorrectingEngine(live: live, corrector: corrector)
        if prepared { try? await engine.prepare() }
        let utterance = engine.makeUtterance { _ in }
        #expect(utterance.text == "cuba needs")
        for _ in 0..<(seconds * 10) { utterance.append([Float](repeating: 0.1, count: 4800), sampleRate: 48_000) }
        return try await utterance.finish()
    }

    @Test func theCorrectorHasTheLastWord() async throws {
        #expect(try await dictate(FakeCorrector()) == "Kubernetes")
        #expect(live.utterance.sampleCount == 48_000)
    }

    @Test func theCorrectorHears16kHzAudioToTheEnd() async throws {
        let corrector = FakeCorrector()
        _ = try await dictate(corrector, seconds: 2)
        let heard = await corrector.heard
        #expect(abs(heard.count - 32_000) < 50)
        #expect(abs(heard[16_000] - 0.1) < 0.01)
    }

    @Test func aFailedCorrectionKeepsTheLiveText() async throws {
        #expect(try await dictate(FakeCorrector(.failure(Broken()))) == "cuba needs")
    }

    @Test func aModelThatIsNotLoadedKeepsTheLiveText() async throws {
        #expect(try await dictate(FakeCorrector(loadFails: true)) == "cuba needs")
        #expect(try await dictate(FakeCorrector(), prepared: false) == "cuba needs")
    }

    @Test func aFailedLiveEngineStillGetsCorrectedText() async throws {
        live.fails = true
        live.utterance.result = .failure(Broken())
        #expect(try await dictate(FakeCorrector()) == "Kubernetes")
    }

    @Test func prepareFailsOnlyWhenNeitherEngineWorks() async {
        live.fails = true
        await #expect(throws: Broken.self) {
            try await CorrectingEngine(live: live, corrector: FakeCorrector(loadFails: true)).prepare()
        }
    }

    @Test func silenceIsNotTurnedIntoPunctuation() async throws {
        live.utterance.result = .success("..")
        #expect(try await dictate(FakeCorrector(.success(""))) == "")
    }

    @Test func liveWordsSurviveAnEmptyCorrection() async throws {
        #expect(try await dictate(FakeCorrector(.success(""))) == "cuba needs")
    }

    @Test func cancellingStopsTheLiveEngine() {
        let engine = CorrectingEngine(live: live, corrector: FakeCorrector())
        engine.makeUtterance { _ in }.cancel()
        #expect(live.utterance.isCancelled)
    }
}

import Foundation
import Testing
import UIKit
@testable import Shorthand

@MainActor
private final class FakeMicrophone: Microphone {
    var onEvent: ((MicrophoneEvent) -> Void)?
    weak var host: UIView?
    var starts = 0, stops = 0, isTornDown = false
    init(host: UIView) { self.host = host }
    func isHosted(in host: UIView) -> Bool { self.host === host }
    func move(to host: UIView) { self.host = host }
    func start() { starts += 1 }
    var onStop: (() -> Void)?
    func stop() { stops += 1; onStop?() }
    func tearDown() { isTornDown = true; onEvent = nil }

    func open() {
        onEvent?(.started(sampleRate: 1000, getUserMediaMs: 1))
        onEvent?(.samples([0.1, 0.2]))
    }
}

private struct Broken: Error {}

@MainActor
private final class FakeUtterance: SpeechUtterance {
    var text = ""
    var result: Result<String, Error>? = .success("Um, hello.")
    var sampleCount = 0, isCancelled = false
    let onPartial: @MainActor (String) -> Void
    init(onPartial: @escaping @MainActor (String) -> Void) { self.onPartial = onPartial }
    func hear(_ text: String) { self.text = text; onPartial(text) }
    func append(_ samples: [Float], sampleRate: Double) { sampleCount += samples.count }
    func cancel() { isCancelled = true }
    func finish() async throws -> String {
        while result == nil { try await Task.sleep(for: .milliseconds(5)) }
        return try result!.get()
    }
}

@MainActor
private final class FakeEngine: SpeechEngine {
    var utterances: [FakeUtterance] = []
    func prepare() async throws {}
    func makeUtterance(onPartial: @escaping @MainActor (String) -> Void) -> any SpeechUtterance {
        utterances.append(FakeUtterance(onPartial: onPartial))
        return utterances.last!
    }
}

@MainActor
private final class FakeDisplay: DictationDisplay {
    var keeps = 0
    func dictationKeepTyped() { keeps += 1 }
    var phases: [DictationSession.Phase] = [], heard: [String] = [], finished: [String] = [], messages: [String] = []
    func dictationChanged(to phase: DictationSession.Phase) { phases.append(phase) }
    func dictationHeard(_ text: String) { heard.append(text) }
    func dictationLevel(_ level: Float) {}
    func dictationFinished(_ text: String) { finished.append(text) }
    func dictationMessage(_ message: String) { messages.append(message) }
}

@MainActor
struct DictationSessionTests {
    private let engine = FakeEngine()
    private let display = FakeDisplay()
    private let host = UIView()
    private let microphones = Box()
    private let store = UserDefaults(suiteName: "test-\(UUID().uuidString)")!

    @MainActor private final class Box { var all: [FakeMicrophone] = [] }
    private var mic: FakeMicrophone { microphones.all.last! }

    private func makeSession(_ change: (inout DictationSession.Limits) -> Void = { _ in }) -> DictationSession {
        // Long by default, so only the limit under test can fire.
        var limits = DictationSession.Limits(mic: .seconds(60), stop: .seconds(60), finish: .seconds(60), hidden: .seconds(60))
        change(&limits)
        let session = DictationSession(settings: Settings(store: store), limits: limits,
                                       makeEngine: { [engine] _ in engine }) { [microphones] host in
            microphones.all.append(FakeMicrophone(host: host))
            return microphones.all.last!
        }
        session.attach(display, host: host)
        return session
    }

    private func wait(until condition: () -> Bool) async {
        for _ in 0..<400 where !condition() { try? await Task.sleep(for: .milliseconds(5)) }
        #expect(condition(), "timed out waiting")
    }

    @Test func typesCleanedTextLiveAndSettlesItOnStop() async {
        let session = makeSession()
        session.start()
        mic.open()
        engine.utterances[0].hear("Um, hel")
        #expect(session.phase == .recording)
        #expect(display.heard == ["Hel"])
        #expect(display.finished.isEmpty)
        session.stop()
        mic.onEvent?(.samples([0.3]))
        mic.onEvent?(.stopped)
        await wait { !display.finished.isEmpty }
        #expect(display.finished == ["Hello."])
        #expect(engine.utterances[0].sampleCount == 3)
        #expect(session.phase == .idle)
    }

    @Test func cleanupCanBeTurnedOff() async {
        store.set(false, forKey: Settings.Key.removesFillers)
        let session = makeSession()
        session.start()
        mic.open()
        session.stop()
        mic.onEvent?(.stopped)
        await wait { !display.finished.isEmpty }
        #expect(display.finished == ["Um, hello."])
    }

    @Test func replacingTheMicrophoneUsesAFreshOneNextTime() {
        let session = makeSession()
        session.replaceMicrophone()
        #expect(microphones.all.count == 2 && microphones.all[0].isTornDown)
        session.start()
        #expect(microphones.all.map(\.starts) == [0, 1])
    }

    @Test func replacingTheMicrophoneWhileHiddenWaitsForTheNextKeyboard() {
        let session = makeSession()
        session.detach(display)
        session.replaceMicrophone()
        session.attach(display, host: host)
        session.start()
        #expect(microphones.all[0].isTornDown)
        #expect(microphones.all.map(\.starts) == [0, 1])
    }

    @Test func silentMicIsRetriedOnceThenReported() async {
        let session = makeSession { $0.mic = .milliseconds(20) }
        session.start()
        mic.onEvent?(.samples([0, 0, 0]))
        #expect(session.phase == .starting)
        await wait { session.phase == .idle }
        #expect(microphones.all.map(\.starts) == [1, 1])
        #expect(microphones.all[0].isTornDown)
        #expect(display.messages.count == 1)
        #expect(engine.utterances[0].isCancelled)
    }

    @Test func recoversWhenTheRetryWorks() {
        let session = makeSession()
        session.start()
        mic.onEvent?(.started(sampleRate: 0, getUserMediaMs: 1))
        #expect(microphones.all.count == 2)
        mic.open()
        #expect(session.phase == .recording)
    }

    @Test func missingStopConfirmationStillInserts() async {
        let session = makeSession { $0.stop = .milliseconds(20) }
        session.start()
        mic.open()
        session.stop()
        await wait { !display.finished.isEmpty }
        #expect(display.finished == ["Hello."])
    }

    @Test(arguments: [true, false]) func keepsWhatWasHeardWhenTheRecognizerBreaks(byHanging hangs: Bool) async {
        let session = makeSession { $0.finish = .milliseconds(hangs ? 20 : 60_000) }
        session.start()
        mic.open()
        engine.utterances[0].text = "Half a"
        engine.utterances[0].result = hangs ? nil : .failure(Broken())
        session.stop()
        mic.onEvent?(.stopped)
        await wait { !display.finished.isEmpty }
        engine.utterances[0].result = .success("late")
        #expect(display.finished == ["Half a"])
    }

    @Test func webKitCrashWhileRecordingKeepsTheText() async {
        let session = makeSession()
        session.start()
        mic.open()
        mic.onEvent?(.processTerminated)
        await wait { !display.finished.isEmpty }
        #expect(session.phase == .idle)
        session.start()
        #expect(microphones.all.count == 2)
    }

    @Test func stoppingBeforeTheMicOpensInsertsNothing() {
        let session = makeSession()
        session.start()
        session.stop()
        #expect(session.phase == .idle)
        #expect(mic.stops == 1)
        #expect(display.finished.isEmpty)
    }

    @Test func stopsAtTheTimeLimit() {
        let session = makeSession { $0.recording = 1 }
        session.start()
        mic.open()
        mic.onEvent?(.samples([Float](repeating: 0.1, count: 1000)))
        #expect(mic.stops == 1)
    }

    @Test func turnsTheMicOffSoonAfterTheKeyboardCloses() async {
        let session = makeSession { $0.hidden = .milliseconds(20) }
        session.start()
        mic.open()
        session.detach(display)
        await wait { session.phase == .idle }
        #expect(mic.stops == 1)
        #expect(display.finished.isEmpty)
    }

    @Test func foldingMidDictationKeepsGoing() async {
        let session = makeSession()
        session.start()
        mic.open()
        let newDisplay = FakeDisplay(), newHost = UIView()
        session.detach(display)
        session.attach(newDisplay, host: newHost)
        #expect(mic.host === newHost)
        session.stop()
        mic.onEvent?(.stopped)
        await wait { !newDisplay.finished.isEmpty }
        #expect(newDisplay.finished == ["Hello."])
        #expect(display.finished.isEmpty)
    }

    @Test func textFinishedMidFoldGoesToTheNewView() async {
        let session = makeSession()
        session.start()
        mic.open()
        session.stop()
        session.detach(display)
        mic.onEvent?(.stopped)
        await wait { session.phase == .idle }
        let newDisplay = FakeDisplay()
        session.attach(newDisplay, host: host)
        #expect(newDisplay.finished == ["Hello."])
    }

    @Test func foldingMidDictationNeverTypesWordsTwice() async {
        let session = makeSession()
        session.start()
        mic.open()
        engine.utterances[0].hear("One two")
        let newDisplay = FakeDisplay()
        session.attach(newDisplay, host: UIView())
        #expect(display.keeps == 1)
        #expect(newDisplay.keeps == 1)
        engine.utterances[0].hear("One, two three")
        #expect(newDisplay.heard == ["three"])
        engine.utterances[0].result = .success("One, two, three four.")
        session.stop()
        mic.onEvent?(.stopped)
        await wait { !newDisplay.finished.isEmpty }
        #expect(newDisplay.finished == ["three four."])
        #expect(display.finished.isEmpty)
    }

    @Test func wordsHeardWhileHiddenAreTypedWhenTheKeyboardReturns() {
        let session = makeSession()
        session.start()
        mic.open()
        engine.utterances[0].hear("One")
        session.detach(display)
        engine.utterances[0].hear("One two")
        #expect(display.heard == ["One"])
        let newDisplay = FakeDisplay()
        session.attach(newDisplay, host: host)
        #expect(newDisplay.heard == ["two"])
    }

    @Test func reappearingInTheSameViewKeepsTyping() {
        let session = makeSession()
        session.start()
        mic.open()
        engine.utterances[0].hear("One")
        session.attach(display, host: host)
        engine.utterances[0].hear("One two")
        #expect(display.keeps == 0)
        #expect(display.heard.last == "One two")
    }

    @Test func aMicErrorKeepsTheWordsAlreadyTyped() {
        let session = makeSession()
        session.start()
        mic.open()
        engine.utterances[0].hear("Half a")
        mic.onEvent?(.failed("gone"))
        #expect(display.keeps == 1)
        #expect(session.phase == .idle)
    }

    @Test func anEmptyFinalResultKeepsTheWordsAlreadyTyped() async {
        let session = makeSession()
        session.start()
        mic.open()
        engine.utterances[0].hear("Half a")
        engine.utterances[0].result = .success("")
        session.stop()
        mic.onEvent?(.stopped)
        await wait { session.phase == .idle }
        #expect(display.finished == ["Half a"])
        #expect(display.messages.isEmpty)
    }

    @Test func aMicThatStopsInstantlyStillFinishes() async {
        let session = makeSession()
        session.start()
        mic.open()
        mic.onStop = { [mic] in mic.onEvent?(.stopped) }
        session.stop()
        await wait { session.phase == .idle }
        #expect(display.finished == ["Hello."])
    }

    @Test func correctedWordsLineUpAfterAFold() async {
        let session = makeSession()
        session.start()
        mic.open()
        engine.utterances[0].hear("Deploy to cuba needs")
        let newDisplay = FakeDisplay()
        session.attach(newDisplay, host: UIView())
        engine.utterances[0].hear("Deploy to cuba needs right now")
        engine.utterances[0].result = .success("Deploy to Kubernetes right now.")
        session.stop()
        mic.onEvent?(.stopped)
        await wait { !newDisplay.finished.isEmpty }
        #expect(newDisplay.finished == ["right now."])
    }

    @Test func silenceTypesNothing() async {
        let session = makeSession()
        session.start()
        mic.open()
        engine.utterances[0].hear("..")
        engine.utterances[0].result = .success("..")
        session.stop()
        mic.onEvent?(.stopped)
        await wait { session.phase == .idle }
        #expect(display.heard.isEmpty)
        #expect(display.finished.isEmpty)
        #expect(display.messages == ["No speech heard"])
    }

    @Test func theNextDictationStartsFresh() async {
        let session = makeSession()
        for _ in 0..<2 {
            session.start()
            mic.open()
            engine.utterances.last!.hear("Hello")
            session.stop()
            mic.onEvent?(.stopped)
            await wait { session.phase == .idle }
        }
        #expect(display.heard == ["Hello", "Hello"])
        #expect(display.finished == ["Hello.", "Hello."])
    }
}

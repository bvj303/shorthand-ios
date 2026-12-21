import Testing
@testable import Shorthand

struct TranscriptTests {
    @Test func startsEmpty() {
        #expect(Transcript().text == "")
    }

    @Test func newGuessReplacesTheOldOne() {
        var transcript = Transcript()
        transcript.apply("I scream", isFinal: false)
        transcript.apply("Ice cream", isFinal: false)
        #expect(transcript.text == "Ice cream")
    }

    @Test func finalTextReplacesItsGuessAndLaterTextFollows() {
        var transcript = Transcript()
        transcript.apply("Helo", isFinal: false)
        transcript.apply("Hello.", isFinal: true)
        transcript.apply(" How", isFinal: false)
        transcript.apply(" How are you?", isFinal: true)
        #expect(transcript.text == "Hello. How are you?")
    }
}

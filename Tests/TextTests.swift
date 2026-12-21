import Testing
@testable import Shorthand

struct FillerRemovalTests {
    @Test(arguments: [
        // Start of a sentence
        ("Um, I think so.", "I think so."),
        ("Um, hello there.", "Hello there."),
        ("Um. Hello.", "Hello."),
        ("It works. Uh, mostly.", "It works. Mostly."),
        ("Um, iPhone sales rose.", "iPhone sales rose."),
        // Middle
        ("The uh dog barked.", "The dog barked."),
        ("I, um, think so.", "I think so."),
        ("There, um we ate.", "There, we ate."),
        ("So um... yeah.", "So... yeah."),
        ("I—um—think so.", "I—think so."),
        ("First line\num second line", "First line\nsecond line"),
        // End
        ("Hello, um", "Hello"),
        ("Hello, um.", "Hello."),
        ("Is it, uh?", "Is it?"),
        // Several, and stretched
        ("Um, uh, hello.", "Hello."),
        ("We ummm need uhh more.", "We need more."),
        ("Um", ""),
        ("Um, uh.", ""),
    ])
    func drops(input: String, expected: String) {
        #expect(DictatedText.removingFillers(from: input) == expected)
    }

    @Test(arguments: [
        "", "Hello.", "Uh-huh, that's right.", "Uh-oh.", "The umbrella is humming.",
        "She studied at UM and UH.", "Drum, hum, sum.", "Wait... what?", "Two  spaces stay.",
    ])
    func leavesOtherTextAlone(text: String) {
        #expect(DictatedText.removingFillers(from: text) == text)
    }
}

struct SpacingTests {
    @Test(arguments: [
        (nil, "Hi.", "Hi."), ("", "Hi.", "Hi."), ("Hello.", "Hi.", " Hi."), ("Hello ", "Hi.", "Hi."),
        ("Hello\n", "Hi.", "Hi."), ("(", "hi", "hi"), ("“", "Hi", "Hi"), ("Hello", ", hi", ", hi"),
        ("say \"", "Hi", "Hi"), ("said \"no\"", "Hi", " Hi"),
    ] as [(String?, String, String)])
    func joins(before: String?, text: String, expected: String) {
        #expect(DictatedText.spaced(text, after: before) == expected)
    }
}

struct RemainderTests {
    @Test(arguments: [
        ("one two three", "", "one two three"), ("one two three", "One, two", "three"),
        ("One, two.\nThree", "one two", "Three"), ("one", "one", ""), ("", "one", ""),
        // Another engine, or a later guess, can hear the kept words differently.
        ("The weather is nice", "The whether", "is nice"),
        ("25 people came today", "twenty five", "people came today"),
        ("Let's deploy to Kubernetes now please", "Let's deploy to cuba needs", "now please"),
        ("I went home and then slept", "I went a home", "and then slept"),
    ])
    func dropsWordsAlreadyKept(text: String, kept: String, expected: String) {
        #expect(DictatedText.remainder(of: text, after: kept) == expected)
    }

    @Test func staysAlignedInALongDictation() {
        let words = (0..<450).map { "word\($0)" }
        let text = (words + ["the", "end"]).joined(separator: " ")
        #expect(DictatedText.remainder(of: text, after: words.joined(separator: " ")) == "the end")
    }
}

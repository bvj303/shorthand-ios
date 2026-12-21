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

struct WordDroppingTests {
    @Test(arguments: [
        ("one two three", 0, "one two three"), ("one two three", 2, "three"),
        ("One, two.\nThree", 2, "Three"), ("one", 1, ""), ("one", 5, ""), ("", 1, ""),
    ])
    func dropsLeadingWords(text: String, count: Int, expected: String) {
        #expect(DictatedText.dropping(words: count, from: text) == expected)
    }
}

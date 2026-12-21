/// Joins a recognizer's settled text with its latest guess at what follows.
struct Transcript: Equatable {
    private var settled = ""
    private var guess = ""

    var text: String { settled + guess }

    mutating func apply(_ text: String, isFinal: Bool) {
        if isFinal {
            settled += text
            guess = ""
        } else {
            guess = text
        }
    }
}

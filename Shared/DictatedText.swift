import Foundation

/// Light touches to recognized text. Nothing here rewords what was said.
enum DictatedText {
    /// One or more of "um" and "uh", stretched or not. All-caps UM and UH are
    /// left alone as names, and so are "uh-huh" and "uh-oh".
    private static let fillers: NSRegularExpression = {
        let word = #"(?<![\p{L}\p{N}'’\-])[Uu](?:m+|h+|hm+)(?![\p{L}\p{N}'’]|-\p{L})"#
        return try! NSRegularExpression(pattern: "\(word)(?:[, ]+\(word))*")
    }()

    private static let sentenceEnds: Set<Character> = [".", "?", "!", "…"]
    private static let dashes: Set<Character> = ["—", "–"]
    private static let openers: Set<Character> = ["(", "[", "{", "“", "‘"]

    static func removingFillers(from text: String) -> String {
        var output = ""
        var rest = text
        while let match = fillers.firstMatch(in: rest, range: NSRange(rest.startIndex..., in: rest)),
              let range = Range(match.range, in: rest) {
            let wasCapitalized = rest[range.lowerBound].isUppercase
            output += rest[..<range.lowerBound]
            rest = String(rest[range.upperBound...])
            trimEnd(of: &output) { $0 == " " }
            closeGap(between: &output, and: &rest)
            if wasCapitalized { capitalizeFirstWord(of: &rest) }
        }
        return output + rest
    }

    /// Tidies the punctuation and spaces that surrounded a removed filler.
    private static func closeGap(between output: inout String, and rest: inout String) {
        let startsSentence = output.last.map { sentenceEnds.contains($0) || $0.isNewline } ?? true
        let next = rest.first
        if next == "," {
            rest.removeFirst()
            trimEnd(of: &output) { $0 == "," }
        } else if next == nil || sentenceEnds.contains(next!) {
            if startsSentence {
                rest.trimPrefix { sentenceEnds.contains($0) }
            } else {
                trimEnd(of: &output) { $0 == "," }
            }
        } else if let next, dashes.contains(next), output.last == next {
            rest.removeFirst()
        }
        rest.trimPrefix { $0 == " " }
        if let last = output.last, let first = rest.first,
           !last.isWhitespace, !dashes.contains(last), !openers.contains(last), first.isLetter || first.isNumber {
            output += " "
        }
    }

    /// Skips words like "iPhone" that already have a capital.
    private static func capitalizeFirstWord(of text: inout String) {
        let word = text.prefix { $0.isLetter }
        guard let first = word.first, !word.contains(where: \.isUppercase) else { return }
        text.replaceSubrange(text.startIndex...text.startIndex, with: first.uppercased())
    }

    private static func trimEnd(of text: inout String, while matches: (Character) -> Bool) {
        while let last = text.last, matches(last) { text.removeLast() }
    }

    static func wordCount(_ text: String) -> Int { text.split(whereSeparator: \.isWhitespace).count }

    /// Counts words instead of comparing them, because a recognizer can still
    /// change the punctuation and capitals of words it already reported.
    static func dropping(words count: Int, from text: String) -> String {
        guard count > 0 else { return text }
        let words = text.split(maxSplits: count, whereSeparator: \.isWhitespace)
        return words.count > count ? String(words[count].drop(while: \.isWhitespace)) : ""
    }

    /// Adds a leading space when the text would otherwise run into the word
    /// before the cursor.
    static func spaced(_ text: String, after before: String?) -> String {
        guard let before, let last = before.last, let first = text.first,
              !last.isWhitespace, !openers.contains(last), first.isLetter || first.isNumber || openers.contains(first)
        else { return text }
        // A straight quote opens a quotation only when a space or nothing precedes it.
        if last == "\"", before.dropLast().last?.isWhitespace ?? true { return text }
        return " " + text
    }
}

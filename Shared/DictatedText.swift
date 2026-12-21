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

    static func hasWords(_ text: String) -> Bool { text.contains { $0.isLetter || $0.isNumber } }

    /// What follows the words of `kept` in `text`. The two can differ, because a
    /// recognizer changes its mind and a second engine can hear other words, so
    /// this finds the cut where they line up best.
    static func remainder(of text: String, after kept: String) -> String {
        let old = kept.split(whereSeparator: \.isWhitespace).map(plain)
        guard !old.isEmpty else { return text }
        let words = text.split(whereSeparator: \.isWhitespace)
        let new = words.map(plain)
        // Edit distance over words, kept near the diagonal so that a long
        // dictation stays quick. row[j] compares all of `old` so far to new[..<j].
        // Two words can match one, as in "cuba needs" and "Kubernetes".
        let gap = 0.6, reach = 12
        var row = (0...new.count).map { Double($0) * gap }
        var earlier = row
        for (i, word) in old.enumerated() {
            var next = [Double](repeating: .infinity, count: new.count + 1)
            if i < reach { next[0] = Double(i + 1) * gap }
            for j in stride(from: max(1, i + 1 - reach), through: min(new.count, i + 1 + reach), by: 1) {
                next[j] = min(row[j] + gap, next[j - 1] + gap, row[j - 1] + difference(word, new[j - 1]))
                if i > 0 { next[j] = min(next[j], earlier[j - 1] + difference(old[i - 1] + word, new[j - 1])) }
                if j > 1 { next[j] = min(next[j], row[j - 2] + difference(word, new[j - 2] + new[j - 1])) }
            }
            earlier = row
            row = next
        }
        guard let best = row.min(), best.isFinite else { return dropFirst(old.count, of: words, in: text) }
        let cut = row.indices.filter { row[$0] - best < 1e-9 }.min { abs($0 - old.count) < abs($1 - old.count) }
        return dropFirst(cut ?? old.count, of: words, in: text)
    }

    private static func dropFirst(_ count: Int, of words: [Substring], in text: String) -> String {
        count < words.count ? String(text[words[count].startIndex...]) : ""
    }

    private static func plain(_ word: Substring) -> [Character] {
        Array(word.lowercased().filter { $0.isLetter || $0.isNumber })
    }

    /// 0 for the same word, up to 1 for words with nothing in common.
    private static func difference(_ a: [Character], _ b: [Character]) -> Double {
        if a == b { return 0 }
        guard !a.isEmpty, !b.isEmpty else { return 1 }
        var row = Array(0...b.count)
        for (i, x) in a.enumerated() {
            var diagonal = row[0]
            row[0] = i + 1
            for (j, y) in b.enumerated() {
                let next = min(row[j + 1] + 1, row[j] + 1, diagonal + (x == y ? 0 : 1))
                diagonal = row[j + 1]
                row[j + 1] = next
            }
        }
        return Double(row[b.count]) / Double(max(a.count, b.count))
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

import Foundation
import NaturalLanguage

/// Plain text is preserved; sentence boundaries and long phrases become repeatable cues.
enum AudioPromptScript {
    static let fontSizes = 12.0...72.0

    static func fontSize(_ value: Double) -> Double {
        guard value.isFinite else { return 16 }
        return min(fontSizes.upperBound, max(fontSizes.lowerBound, value))
    }

    // Some headsets expose only their model name, not the headphone data source.
    // Do not trust a whole brand: Soundcore and other brands also sell speakers.
    static func isHeadphoneName(_ name: String) -> Bool {
        let lower = name.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        let generic = ["headphone", "headset", "earbud", "earphone", "airpods", "beats fit",
                       "powerbeats", "beats studio buds"]
        return generic.contains { lower.contains($0) } ||
            lower.wholeMatch(of: #/soundcore r50i(?:[ -](?:nc|a))?/#) != nil
    }

    static let maxWords = 18
    static let maxCharacters = 160

    static func split(_ text: String) -> [String] {
        let paragraphs = text.components(separatedBy: .newlines)
        return paragraphs.flatMap { paragraph -> [String] in
            let line = paragraph.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty else { return [] }
            let tokenizer = NLTokenizer(unit: .sentence)
            tokenizer.string = line
            var sentences: [String] = []
            tokenizer.enumerateTokens(in: line.startIndex..<line.endIndex) { range, _ in
                sentences.append(String(line[range]))
                return true
            }
            return (sentences.isEmpty ? [line] : sentences).flatMap(shorten)
        }
    }

    /// An edited newline is a cue boundary. Long cues are still capped before speech.
    static func edited(_ text: String) -> [String] {
        text.components(separatedBy: .newlines).flatMap(shorten)
    }

    private static func shorten(_ line: String) -> [String] {
        var result: [String] = []
        var current: [String] = []
        var count = 0
        func flush() {
            if !current.isEmpty { result.append(current.joined(separator: " ")) }
            current = []
            count = 0
        }
        for word in line.split(whereSeparator: \.isWhitespace) {
            if word.count > maxCharacters {
                flush()
                var rest = word[...]
                while !rest.isEmpty {
                    result.append(String(rest.prefix(maxCharacters)))
                    rest = rest.dropFirst(min(maxCharacters, rest.count))
                }
                continue
            }
            if current.count >= maxWords || count + word.count + (current.isEmpty ? 0 : 1) > maxCharacters { flush() }
            count += word.count + (current.isEmpty ? 0 : 1)
            current.append(String(word))
        }
        flush()
        return result
    }

    static func repeatDelay(for line: String, multiplier: Double) -> TimeInterval {
        let words = max(1, line.split(whereSeparator: \.isWhitespace).count)
        let factor = multiplier.isFinite ? min(2.5, max(0.5, multiplier)) : 1
        return max(1.5, Double(words) * 60 / 130 + 0.6) * factor
    }
}

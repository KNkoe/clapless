import Foundation

/// A script as the teleprompter shows it: paragraphs of plain words.
///
/// A file written for filming marks what is spoken with `SAY:`. When there is such a line, only the
/// spoken text is shown: each `SAY:` line and what follows it, up to the next `SHOW:`, `VIEW:`,
/// `LINK:` or heading. Otherwise the whole file is shown. Markdown symbols are removed either way.
struct PrompterScript: Equatable {
    var full: [String]
    var cueCard: [String]?       // from a "## Cue card" section, when there is one
    var spokenOnly = false       // `full` holds only the `SAY:` parts

    var isEmpty: Bool { full.isEmpty && cueCard == nil }

    /// `keepLines` shows line breaks as written (plain text); Markdown joins wrapped lines.
    init(_ source: String, keepLines: Bool = false) {
        let lines = Self.prepare(source)
        let spoken = Self.spoken(lines, keepLines: keepLines)
        spokenOnly = spoken != nil
        full = spoken ?? Self.paragraphs(lines[...], keepLines: keepLines)
        cueCard = Self.cueCardLines(lines).map { Self.paragraphs($0, keepLines: keepLines) }
        if cueCard?.isEmpty == true { cueCard = nil }
    }

    /// Words to be read out, for the scroll speed. A list number on its own is not one.
    static func words(in paragraphs: [String]) -> Int {
        paragraphs.reduce(0) { total, paragraph in
            total + paragraph.split(whereSeparator: \.isWhitespace).enumerated().filter { index, word in
                if index == 0, word.wholeMatch(of: #/\d+[.)]/#) != nil { return false }
                return word.contains { $0.isLetter || $0.isNumber }
            }.count
        }
    }

    // MARK: - Lines

    private struct Line {
        var text: String
        var code = false         // inside a code fence: shown as written
    }

    /// Split into lines, without front matter, comments or code fences.
    private static func prepare(_ source: String) -> [Line] {
        var text = source.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        if text.hasPrefix("\u{FEFF}") { text.removeFirst() }
        var raw = text.components(separatedBy: "\n")
        if raw.first == "---", let end = raw.dropFirst().firstIndex(of: "---"),
           raw[1..<end].contains(where: { $0.firstMatch(of: #/^[A-Za-z_][\w-]*:/#) != nil }) {
            raw.removeSubrange(0...end)
        }
        var out: [Line] = []
        var fence: Character?
        var comment = false
        for var line in raw {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if let open = fence {
                if trimmed.hasPrefix(String(repeating: open, count: 3)) { fence = nil }
                else { out.append(Line(text: line, code: true)) }
                continue
            }
            if comment {
                guard let end = line.range(of: "-->") else { continue }
                line = String(line[end.upperBound...])
                comment = false
                if line.trimmingCharacters(in: .whitespaces).isEmpty { continue }
            }
            var removed = false
            while let start = line.range(of: "<!--") {
                removed = true
                if let end = line.range(of: "-->", range: start.upperBound..<line.endIndex) {
                    line.removeSubrange(start.lowerBound..<end.upperBound)
                } else {
                    line.removeSubrange(start.lowerBound...)
                    comment = true
                }
            }
            if removed, line.trimmingCharacters(in: .whitespaces).isEmpty { continue }
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                fence = trimmed.first
                out.append(Line(text: ""))
                continue
            }
            out.append(Line(text: line))
        }
        return out
    }

    /// The level of a `#` heading, or nil.
    private static func heading(_ line: Line) -> (level: Int, title: String)? {
        guard !line.code, let found = line.text.firstMatch(of: #/^ {0,3}(#{1,6})(?:\s+(.*))?$/#) else { return nil }
        var title = String(found.2 ?? "")
        title = title.replacing(#/\s+#+\s*$/#, with: "")
        return (found.1.count, title.trimmingCharacters(in: .whitespaces))
    }

    // MARK: - What is spoken

    private static func spoken(_ lines: [Line], keepLines: Bool) -> [String]? {
        // "SAY:", also when it is written in bold.
        let say = #/^\s*(?:\*\*|__)?SAY(?:\*\*|__)?:(?:\*\*|__)?/#
        let other = #/^\s*(?:\*\*|__)?(?:SHOW|VIEW|LINK)(?:\*\*|__)?:/#
        var found = false
        var speaking = false
        var block: [Line] = []
        var out: [String] = []
        func flush() {
            out += paragraphs(block[...], keepLines: keepLines)
            block = []
        }
        for line in lines {
            if !line.code, let start = line.text.firstMatch(of: say) {
                flush()
                found = true
                speaking = true
                block = [Line(text: String(line.text[start.range.upperBound...]).trimmingCharacters(in: .whitespaces))]
            } else if heading(line) != nil || (!line.code && line.text.firstMatch(of: other) != nil) {
                flush()
                speaking = false
            } else if speaking {
                block.append(line)
            }
        }
        flush()
        return found ? out : nil
    }

    /// The lines under "## Cue card", up to the next heading of that level or above.
    private static func cueCardLines(_ lines: [Line]) -> ArraySlice<Line>? {
        guard let start = lines.firstIndex(where: {
            guard let found = heading($0) else { return false }
            return found.level == 2 && found.title.lowercased().hasPrefix("cue card")
        }) else { return nil }
        let after = lines.index(after: start)
        let end = lines[after...].firstIndex { heading($0).map { $0.level <= 2 } ?? false } ?? lines.endIndex
        return lines[after..<end]
    }

    // MARK: - Markdown

    private static func paragraphs(_ lines: ArraySlice<Line>, keepLines: Bool) -> [String] {
        var out: [String] = []
        var open: [String] = []
        func flush() {
            let text = open.joined(separator: keepLines ? "\n" : " ")
            if !text.isEmpty { out.append(text) }
            open = []
        }
        /// A line that stands on its own.
        func alone(_ text: String) {
            flush()
            let clean = inline(text)
            if !clean.isEmpty { out.append(clean) }
        }
        for line in lines {
            if line.code {
                flush()
                if !line.text.trimmingCharacters(in: .whitespaces).isEmpty { out.append(line.text) }
                continue
            }
            var text = line.text.trimmingCharacters(in: .whitespaces)
            while text.hasPrefix(">") { text = String(text.dropFirst()).trimmingCharacters(in: .whitespaces) }
            if text.isEmpty {
                flush()
            } else if let title = heading(Line(text: text))?.title {
                alone(title)
            } else if text.wholeMatch(of: #/(?:-\s*){3,}|(?:\*\s*){3,}|(?:_\s*){3,}|=+|-+/#) != nil {
                flush()                                          // a rule, or the line under a heading
            } else if text.wholeMatch(of: #/\[[^\]]+\]:\s+\S+.*/#) != nil {
                continue                                         // where a reference link points
            } else if text.hasPrefix("|") {
                if text.wholeMatch(of: #/[|\s:-]+/#) != nil { continue }
                alone(text.split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }
                    .filter { !$0.isEmpty }.joined(separator: " · "))
            } else if let item = text.firstMatch(of: #/^[-*+]\s+(?:\[[ xX]\]\s+)?/#) {
                flush()
                open = [inline(String(text[item.range.upperBound...]))]
            } else if text.firstMatch(of: #/^\d+[.)]\s+/#) != nil {
                flush()
                open = [inline(text)]
            } else {
                let clean = inline(text)
                if !clean.isEmpty { open.append(clean) }
            }
        }
        flush()
        return out
    }

    /// Markdown inside a line: links keep their words, emphasis and code marks go.
    private static func inline(_ text: String) -> String {
        // Characters that must survive as written are set aside, then put back.
        var kept: [String] = []
        func keep(_ value: Substring) -> String {
            kept.append(String(value))
            return "\u{1}\(kept.count - 1)\u{2}"
        }
        var out = text.replacing(#/\\([\\`*_{}\[\]()#+\-.!|>~<])/#) { keep($0.1) }
        out = out.replacing(#/`+([^`]+)`+/#) { keep($0.1) }
        out = out.replacing(#/!\[([^\]]*)\]\([^)]*\)/#) { String($0.1) }
        out = out.replacing(#/\[([^\]]*)\]\((?:[^()]|\([^()]*\))*\)/#) { String($0.1) }
        out = out.replacing(#/\[([^\]]+)\]\[[^\]]*\]/#) { String($0.1) }
        out = out.replacing(#/<((?:https?|mailto):[^>\s]+)>/#) { keep($0.1) }
        out = out.replacing(#/<\/?[A-Za-z][^<>]*>/#, with: "")
        for _ in 0..<2 {                                          // twice, for bold inside italics
            out = out.replacing(#/\*\*\*(?=\S)(.*?\S)\*\*\*/#) { String($0.1) }
            out = out.replacing(#/\*\*(?=\S)(.*?\S)\*\*/#) { String($0.1) }
            out = out.replacing(#/~~(?=\S)(.*?\S)~~/#) { String($0.1) }
            out = out.replacing(#/\*(?=[^\s*])([^*]*[^\s*])\*/#) { String($0.1) }
            out = underscores(out)
        }
        for (index, value) in kept.enumerated().reversed() {
            out = out.replacingOccurrences(of: "\u{1}\(index)\u{2}", with: value)
        }
        return out.trimmingCharacters(in: .whitespaces)
    }

    /// `_emphasis_` and `__bold__`, but not the underscores inside a name such as `take_one`.
    private static func underscores(_ text: String) -> String {
        guard text.contains("_"),
              let pattern = try? NSRegularExpression(
                pattern: #"(?<![\p{L}\p{N}_])(_{1,3})(?=[^\s_])(.+?)(?<=[^\s_])\1(?![\p{L}\p{N}_])"#)
        else { return text }
        return pattern.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text),
                                                withTemplate: "$2")
    }
}

/// How fast the teleprompter scrolls, and the limits of its controls.
enum PrompterPace {
    static let speeds = 60...300          // words a minute
    static let speedStep = 10
    static let usualSpeed = 140
    static let sizes = 12.0...72.0        // points of text
    static let sizeStep = 4.0
    static let usualSize = 30.0

    static func speed(_ value: Int) -> Int { min(max(value, speeds.lowerBound), speeds.upperBound) }
    static func size(_ value: Double) -> Double { min(max(value, sizes.lowerBound), sizes.upperBound) }

    /// Points a second, so that text this tall with this many words goes past at the chosen speed.
    static func pointsPerSecond(textHeight: Double, words: Int, wordsPerMinute: Int) -> Double {
        guard textHeight > 0, words > 0, wordsPerMinute > 0 else { return 0 }
        return textHeight * Double(wordsPerMinute) / (Double(words) * 60)
    }

    /// Where the text is `seconds` later, and whether it has reached the end.
    static func advance(_ position: Double, seconds: Double, pointsPerSecond: Double,
                        end: Double) -> (position: Double, finished: Bool) {
        let next = max(0, position) + max(0, seconds) * max(0, pointsPerSecond)
        return next >= end ? (max(0, end), true) : (next, false)
    }
}

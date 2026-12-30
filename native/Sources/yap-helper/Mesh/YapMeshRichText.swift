import Foundation

/// A display-only subset. The wire message and the editor retain the original text.
public struct YapMeshRichText: Equatable, Sendable {
    public struct Style: OptionSet, Sendable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        public static let bold = Style(rawValue: 1)
        public static let italic = Style(rawValue: 2)
        public static let strike = Style(rawValue: 4)
        public static let code = Style(rawValue: 8)
    }

    public struct Run: Equatable, Sendable {
        public var text: String
        public var style: Style = []
        public var link: URL?
    }

    public enum Kind: Equatable, Sendable {
        /// An item keeps the mark it was written with, and how many steps it is set in.
        case paragraph, heading(Int), item(String, depth: Int = 0), quote, code(language: String?)
    }

    public struct Block: Equatable, Sendable {
        public let kind: Kind
        public let runs: [Run]
        public var text: String { runs.map(\.text).joined() }
    }

    public let blocks: [Block]
    public let isJumboEmoji: Bool
    public var plainText: String { blocks.map(\.text).joined(separator: "\n") }

    /// The addresses to open and the code to copy, for whoever has them read out instead of pressing them.
    public var links: [URL] { blocks.flatMap(\.runs).compactMap(\.link) }
    public var code: [String] { blocks.compactMap { if case .code = $0.kind { return $0.text } else { return nil } } }

    private final class Box: NSObject {
        let value: YapMeshRichText
        init(_ value: YapMeshRichText) { self.value = value }
    }

    private nonisolated(unsafe) static let parseCache: NSCache<NSString, Box> = {
        let cache = NSCache<NSString, Box>()
        cache.countLimit = 256
        return cache
    }()

    /// Returns a cached parsed value so repeated SwiftUI bubble/accessibility renders do not re-parse Markdown.
    public static func cached(_ source: String) -> YapMeshRichText {
        guard source.utf8.count <= 8_192 else { return YapMeshRichText(source) }
        let key = source as NSString
        if let hit = parseCache.object(forKey: key) { return hit.value }
        let parsed = YapMeshRichText(source)
        parseCache.setObject(Box(parsed), forKey: key)
        return parsed
    }

    /// Clears in-memory parsed text cache (e.g. when Privacy Lock activates).
    public static func clearCache() {
        parseCache.removeAllObjects()
    }

    public init(_ source: String) {
        isJumboEmoji = Self.isJumbo(source)
        let lines = source.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        var result: [Block] = [], paragraph: Range<String.Index>?, index = 0
        func flush() {
            // In one go: bold may begin on one line and end on the next.
            if let paragraph { result.append(Block(kind: .paragraph, runs: Self.inline(source[paragraph]))) }
            paragraph = nil
        }
        while index < lines.count {
            let line = lines[index], start = line.drop(while: \.isWhitespace)
            guard !start.isEmpty else {
                flush()
                index += 1
                continue
            }
            if let (code, next) = Self.fence(lines, at: index) {
                flush()
                result.append(code)
                index = next
            } else if let (kind, body) = Self.prefix(start, indent: line[..<start.startIndex]) {
                flush()
                index += 1
                var runs = Self.inline(body)
                // Lines of one quote stand beside one bar.
                while kind == .quote, index < lines.count,
                      case (.quote, let more)? = Self.prefix(lines[index].drop(while: \.isWhitespace), indent: "") {
                    runs += [Run(text: "\n")] + Self.inline(more)
                    index += 1
                }
                result.append(Block(kind: kind, runs: runs))
            } else {
                paragraph = (paragraph?.lowerBound ?? line.startIndex)..<line.endIndex
                index += 1
            }
        }
        flush()
        blocks = result
    }

    /// One to three emoji and nothing else. A digit is an emoji to Unicode, and is one here only as a keycap.
    private static func isJumbo(_ source: String) -> Bool {
        var count = 0
        for character in source where !character.isWhitespace {
            let scalars = character.unicodeScalars
            guard count < 3, let first = scalars.first, first.properties.isEmoji else { return false }
            guard first.isASCII ? scalars.contains("\u{20E3}") : scalars.contains(where: { $0 == "\u{FE0F}" || $0.properties.isEmojiPresentation })
            else { return false }
            count += 1
        }
        return count > 0
    }

    /// Code between fences, and the line after it. One that is not closed goes on to the end, as while it is being
    /// written. A fence with nothing in it is what somebody typed.
    private static func fence(_ lines: [Substring], at index: Int) -> (Block, Int)? {
        let line = lines[index], start = line.drop(while: \.isWhitespace), ticks = start.prefix(while: { $0 == "`" }).count
        guard ticks >= 3 else { return nil }
        let info = start.dropFirst(ticks).trimmingCharacters(in: .whitespaces)
        if info.contains("`") {
            // All of it on one line. With words after it, it is code in a sentence.
            let body = info.dropLast(ticks)
            guard info.hasSuffix(String(repeating: "`", count: ticks)), !body.isEmpty, !body.contains("`") else { return nil }
            return (Block(kind: .code(language: nil), runs: [Run(text: String(body))]), index + 1)
        }
        let mark = String(repeating: "`", count: ticks), rest = lines[(index + 1)...]
        var end = rest.firstIndex {
            let line = $0.trimmingCharacters(in: .whitespaces)
            return line.hasPrefix(mark) && line.allSatisfy { $0 == "`" }
        }
        var body = Array(rest[..<(end ?? lines.count)])
        if end == nil, let last = rest.firstIndex(where: { $0.hasSuffix(mark) }) {
            // Closed right behind the last word.
            body = rest[..<last] + [lines[last].dropLast(ticks)]
            end = last
        }
        if end == nil { while body.last?.allSatisfy(\.isWhitespace) == true { body.removeLast() } }
        guard body.contains(where: { !$0.allSatisfy(\.isWhitespace) }) else { return nil }
        // Set in as far as its fence is, in a list.
        let indent = line.distance(from: line.startIndex, to: start.startIndex)
        var text = body.map { row in row.dropFirst(min(indent, row.prefix(while: \.isWhitespace).count)) }.joined(separator: "\n")
        // More than one word is no language, and nothing that was sent is left out.
        let isLanguage = !info.contains(where: \.isWhitespace)
        if !isLanguage { text = info + "\n" + text }
        return (Block(kind: .code(language: isLanguage && !info.isEmpty ? info : nil), runs: [Run(text: text)]), end.map { $0 + 1 } ?? lines.count)
    }

    /// Keep the entire line for thread search and accessibility. The row controls truncation.
    public static func plainSnippet(_ source: String) -> String {
        Self.cached(source).blocks.map(\.text).joined(separator: " ").split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    private static func prefix(_ line: Substring, indent: Substring) -> (Kind, Substring)? {
        let token = line.prefix(while: { !$0.isWhitespace })
        let body = line[token.endIndex...].drop(while: \.isWhitespace)
        guard !body.isEmpty else { return nil }
        let depth = min(3, indent.reduce(0) { $0 + ($1 == "\t" ? 4 : 1) } / 2)
        switch token {
        case "#", "##", "###", "####", "#####", "######": return (.heading(min(3, token.count)), body)
        case ">": return (.quote, body)
        case "-", "*", "•": return (.item("•", depth: depth), body)
        default:
            if token.last == "." || token.last == ")", (2...10).contains(token.count), token.dropLast().allSatisfy({ $0.isASCII && $0.isNumber }) {
                return (.item(String(token), depth: depth), body)
            }
            return nil
        }
    }

    /// Marks are words until they are paired, and one that is paired only in part stays as it was typed. Few can wait
    /// at a time, which bounds the nesting and the work for whatever a peer sends.
    private static func inline(_ line: Substring) -> [Run] {
        var runs: [Run] = [], open: [(position: Int, character: Character)] = []
        /// By the place of a mark in `runs`: how long it is, and how much of it has no other end yet.
        var marks: [Int: (count: Int, left: Int)] = [:]
        var pairs: [(from: Int, to: Int, count: Int, style: Style)] = []
        var cursor = line.startIndex, plain = cursor
        func flush() {
            if plain < cursor { runs.append(Run(text: String(line[plain..<cursor]))) }
        }
        while cursor < line.endIndex {
            let rest = line[cursor...], c = line[cursor]
            let previous = cursor == line.startIndex ? nil : line[line.index(before: cursor)]
            if c.isNewline {
                flush()
                runs.append(Run(text: "\n"))
                // A single one is too often no mark at all to reach over lines.
                open.removeAll { marks[$0.position]?.left == 1 }
                cursor = line.index(after: cursor)
                plain = cursor
            } else if c == "`" {
                let ticks = rest.prefix(while: { $0 == "`" })
                guard let (body, end) = codeSpan(line[ticks.endIndex...], ticks: ticks.count) else {
                    cursor = ticks.endIndex
                    continue
                }
                flush()
                runs.append(Run(text: String(body), style: .code))
                cursor = end
                plain = cursor
            } else if c == "h" || c == "H", previous?.isLetter != true, let (text, url) = webLink(rest, open: open.map { ($0.character, marks[$0.position]?.left ?? 0) }) {
                // An address that is not one to open is passed over whole: nothing in it is a mark, and it is read once.
                if let url {
                    flush()
                    runs.append(Run(text: String(text), link: url))
                    plain = text.endIndex
                }
                cursor = text.endIndex
            } else if c == "*" || c == "_" || c == "~" {
                let marker = rest.prefix(while: { $0 == c }), count = marker.count, next = line[marker.endIndex...].first
                guard c == "*" ? count <= 3 : count == (c == "_" ? 1 : 2) else {
                    cursor = marker.endIndex
                    continue
                }
                let position = runs.count + (plain < cursor ? 1 : 0)
                var left = count
                if closes(c, count, previous, next) {
                    while left > 0 {
                        func waiting(_ fits: (Int) -> Bool) -> Int? { open.lastIndex { $0.character == c && fits(marks[$0.position]?.left ?? 0) } }
                        guard let match = waiting({ $0 == left }) ?? waiting({ $0 < left }) ?? waiting({ $0 > left }) else { break }
                        let from = open[match].position, used = min(left, marks[from]?.left ?? 0)
                        let words = runs[min(from + 1, runs.count)...].map(\.text).joined() + line[plain..<cursor]
                        guard used > 0, holdsWords(words, isSingle: used == 1) else {
                            open.remove(at: match)
                            break
                        }
                        pairs.append((from, position, used, c == "~" ? .strike : used == 1 ? .italic : used == 2 ? .bold : [.bold, .italic]))
                        marks[from]?.left -= used
                        left -= used
                        // What waited inside of it has no other end any more.
                        open.removeSubrange((marks[from]?.left == 0 ? match : match + 1)...)
                    }
                }
                let isOpener = left > 0 && opens(c, count, previous, next)
                guard left < count || isOpener else {
                    cursor = marker.endIndex
                    continue
                }
                flush()
                runs.append(Run(text: String(marker)))
                marks[position] = (count, left)
                if isOpener {
                    open.append((position, c))
                    if open.count > 8 { open.removeFirst() }
                }
                cursor = marker.endIndex
                plain = cursor
            } else {
                cursor = line.index(after: cursor)
            }
        }
        flush()
        for pair in pairs where marks[pair.from]?.left == 0 && marks[pair.to]?.left == 0 {
            for index in (pair.from + 1)..<pair.to { runs[index].style.formUnion(pair.style) }
            for end in [pair.from, pair.to] { runs[end].text = String(runs[end].text.dropLast(pair.count)) }
        }
        return runs.reduce(into: []) { result, run in
            guard !run.text.isEmpty else { return }
            if let last = result.last, last.style == run.style, last.link == nil, run.link == nil, !run.style.contains(.code) {
                result[result.count - 1].text += run.text
            } else { result.append(run) }
        }
    }

    private static func isWord(_ character: Character?) -> Bool { character?.isLetter == true || character?.isNumber == true }

    /// Not in the middle of a word: `2*3*4`, `snake_case`, `**/*.swift` and `¯\_(ツ)_/¯` are what they are. Words of a
    /// language without spaces may be bold in the middle of a line.
    private static func opens(_ mark: Character, _ count: Int, _ previous: Character?, _ next: Character?) -> Bool {
        guard let next, !next.isWhitespace else { return false }
        guard let previous, !previous.isWhitespace else { return next != "/" }
        if count == 1 { return "([{\"'“‘«*_~|—–:…「『（《【、。，！？：".contains(previous) || previous.unicodeScalars.contains(where: \.properties.isEmojiPresentation) }
        return previous.isLetter ? !previous.isASCII : !previous.isNumber && previous != "/" && previous != "\\"
    }

    private static func closes(_ mark: Character, _ count: Int, _ previous: Character?, _ next: Character?) -> Bool {
        guard let previous, !previous.isWhitespace, previous != "\\" else { return false }
        if mark == "_" { return !isWord(next) }
        if count == 1 { return next.map { !($0.isASCII && isWord($0)) } ?? true }
        return !(isWord(previous) && next?.isNumber == true)
    }

    /// A face such as `*_*` has nothing in it to set in italics.
    private static func holdsWords(_ text: String, isSingle: Bool) -> Bool {
        text.contains { character in
            isWord(character) || character.unicodeScalars.contains(where: \.properties.isEmojiPresentation)
                || !isSingle && !character.isWhitespace && !"*_~".contains(character)
        }
    }

    /// To as many ticks as it began with, on the same line.
    private static func codeSpan(_ rest: Substring, ticks: Int) -> (Substring, String.Index)? {
        var cursor = rest.startIndex
        while let next = rest[cursor...].firstIndex(where: { $0 == "`" || $0.isNewline }), rest[next] == "`" {
            let end = rest[next...].prefix(while: { $0 == "`" })
            cursor = end.endIndex
            guard end.count == ticks else { continue }
            let body = rest[..<next]
            // The space that keeps a tick apart from those around it.
            let isPadded = body.count > 2 && body.first == " " && body.last == " " && body.contains { $0 != " " }
            return (isPadded ? body.dropFirst().dropLast() : body, end.endIndex)
        }
        return nil
    }

    public static func canOpen(_ url: URL, isLocked: () -> Bool) -> Bool {
        isWebLink(url) && !isLocked()
    }

    public static func isWebLink(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else { return false }
        return url.host?.isEmpty == false && url.user == nil && url.password == nil
    }

    /// The address that begins here, and nil in the place of its link when it is none to open. It ends before a bracket
    /// that was opened in front of it, before the marks around it, and before what ends the sentence.
    private static func webLink(_ rest: Substring, open: [(character: Character, left: Int)]) -> (Substring, URL?)? {
        let scheme = rest.prefix(8).lowercased()
        guard scheme.hasPrefix("http://") || scheme == "https://" else { return nil }
        let pairs: [Character: Character] = ["(": ")", "[": "]", "{": "}"]
        func waits(_ mark: Character, _ count: Int) -> Bool { open.contains { $0.character == mark && $0.left >= count } }
        let isBold = waits("*", 2), isStruck = waits("~", 2)
        var balance = [Character: Int](), end = rest.startIndex
        while end < rest.endIndex {
            let c = rest[end]
            if c.isWhitespace || "<>\"“”‘’`。！？、，；：（）「」『』【】《》".contains(c) { break }
            if isBold && c == "*" || isStruck && c == "~", rest[rest.index(after: end)...].first == c { break }
            if let close = pairs[c] { balance[close, default: 0] += 1 } else if ")]}".contains(c) {
                guard balance[c, default: 0] > 0 else { break }
                balance[c, default: 0] -= 1
            }
            end = rest.index(after: end)
        }
        var text = rest[..<end]
        while let last = text.last, ".,!?;:'…([{".contains(last) || (last == "*" || last == "_") && waits(last, 1) { text = text.dropLast() }
        return (text, URL(string: String(text)).flatMap { isWebLink($0) ? $0 : nil })
    }
}

import Foundation

/// What a polish may not do to an instruction dictated into an editor, a terminal or a coding
/// agent: be polite on the speaker's behalf, or respell anything that has to be exact.
enum LiteralCodeGuard {
    private static let softeners = [
        "please", "kindly", "could you", "can you", "would you", "will you", "would like", "i'd like", "thanks",
        "thank you", "let's", "feel free", "perhaps", "if possible", "you should", "you can", "we should",
    ]
    private static let articles: Set<String> = ["a", "an", "the"]

    /// The rule `output` breaks, or nil. The name never carries a word that was said.
    static func violation(input: String, output: String) -> String? {
        let said = " " + words(in: input).joined(separator: " ") + " "
        let written = " " + words(in: output).joined(separator: " ") + " "
        for phrase in softeners where occurrences(of: phrase, in: written) > occurrences(of: phrase, in: said) {
            return "literal_softened"
        }
        if let opening = words(in: output).first, !articles.contains(opening), !mayOpen(opening, for: input) {
            return "literal_opening"
        }
        // In the order they were said: "rename fooBar to bazQux" is not "rename bazQux to fooBar".
        // Tokens the polish spelled out itself ("api" to "API") are new, and do not count.
        // A fused all-caps acronym ("UIUX") may also be cleanly separated with a slash ("UI/UX").
        let needed = exactTokens(in: input)
        let known = Set(needed)
        let matchedOutput = exactTokens(in: output).compactMap { token -> String? in
            if known.contains(token) { return token }
            if let fused = fusedAllCapsMatch(for: token, in: known) { return fused }
            return nil
        }
        guard matchedOutput == needed else { return "literal_token" }
        // Plain numbers may be written another way, but not trade places.
        let (saidNumbers, writtenNumbers) = (plainNumbers(in: input), plainNumbers(in: output))
        if saidNumbers != writtenNumbers, saidNumbers.sorted() == writtenNumbers.sorted() { return "literal_token" }
        return nil
    }

    /// One of the words that were said, or the same said another way: "It is broken" → "It's broken",
    /// "Is the tests passing" → "Are the tests passing".
    private static func mayOpen(_ opening: String, for input: String) -> Bool {
        let said = words(in: input)
        if said.contains(opening) { return true }
        if let first = said.first, agreements.contains(where: { $0.contains(first) && $0.contains(opening) }) { return true }
        return Set(DictationRewriter.canonicalWords(input)).isSuperset(of: DictationRewriter.canonicalWords(opening))
    }

    /// Forms that differ only by who or how many they are about.
    private static let agreements: [Set<String>] = [
        ["is", "are"], ["was", "were"], ["do", "does"], ["don't", "doesn't"], ["has", "have"], ["this", "these"], ["that", "those"],
    ]

    /// Flags, paths, file names, identifiers, operators and anything else whose spelling is its meaning.
    static func exactTokens(in text: String) -> [String] {
        text.split(whereSeparator: \.isWhitespace).compactMap { piece in
            var token = piece.trimmingCharacters(in: CharacterSet(charactersIn: "`\"“”"))
            while let last = token.last, ".,;:!?`\"”".contains(last), !isOperator(token) { token.removeLast() }
            return isExact(token) ? token : nil
        }
    }

    private static func plainNumbers(in text: String) -> [String] {
        text.split(whereSeparator: { !$0.isLetter && !$0.isNumber && !"._-".contains($0) }).map {
            $0.trimmingCharacters(in: CharacterSet(charactersIn: "._-"))
        }.filter { !$0.isEmpty && $0.allSatisfy { $0.isNumber || $0 == "." } }
    }

    private static func isOperator(_ token: String) -> Bool {
        !token.isEmpty && token.allSatisfy { "=<>!&|+*/%^~?:-".contains($0) } && token != "-" && token != "?"
            && token != "!" && token != ":"
    }

    private static func isExact(_ token: String) -> Bool {
        guard !token.isEmpty else { return false }
        if isOperator(token) { return true }
        if token.contains(where: { "_=<>{}[]$#@|&*\\~^/".contains($0) }) { return true }
        let letters = token.filter(\.isLetter)
        guard !letters.isEmpty else { return false }
        if token.hasPrefix("-") || token.hasPrefix(".") || token.contains("()") { return true }
        if token.contains(where: \.isNumber) { return true }
        // "Transcriber.swift", never the end of a sentence.
        if let dot = token.firstIndex(of: "."), dot != token.startIndex, token.index(after: dot) != token.endIndex {
            return true
        }
        if letters.count >= 2, letters.allSatisfy(\.isUppercase) { return true }
        return token.dropFirst().contains(where: \.isUppercase) && token.contains(where: \.isLowercase)
    }

    /// Matches a slash-separated all-caps acronym pair (e.g. `UI/UX`, `CI/CD`) back to a fused
    /// all-caps token (`UIUX`, `CICD`) present in the input so formatting `UIUX` -> `UI/UX` never
    /// rejects an entire technical polish.
    private static func fusedAllCapsMatch(for token: String, in known: Set<String>) -> String? {
        guard token.contains("/") else { return nil }
        let parts = token.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 2,
            parts.allSatisfy({ $0.count >= 2 && $0.allSatisfy { $0.isLetter && $0.isUppercase } })
        else { return nil }
        let fused = parts.joined()
        return known.contains(fused) ? fused : nil
    }

    private static func words(in text: String) -> [String] {
        text.lowercased().replacingOccurrences(of: "’", with: "'")
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber && $0 != "'" }).map(String.init)
    }

    private static func occurrences(of phrase: String, in padded: String) -> Int {
        padded.components(separatedBy: " \(phrase) ").count - 1
    }
}

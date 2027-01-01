import Foundation

/// What a word tends to be followed by, for telling apart words a swipe fits equally well:
/// after "looking" a path between "for" and "fir" is "for".
///
/// The language's own habits, counted once in a public collection of sentences. Nothing
/// here is learned from the user: that is `YapPersonalKeyboardModel`.
enum YapGlideContext {
    /// How much likelier than usual a word that `YapNextWordTable` predicts is taken to be.
    static let predictedWeight = YapGlideDecoder.followerBonus / YapGlideDecoder.Weight.context

    /// The words that `previous` makes likelier, lowercased, and by how much: the natural
    /// logarithm of how many times likelier each is than anywhere else, from 1 to 6.
    static func followers(of previous: String?) -> [String: Double] {
        guard let previous, !previous.isEmpty else { return [:] }
        let previousKey = key(previous)
        var found: [String: Double] = [:]
        for word in YapNextWordTable.predictions(after: previous) { found[key(word)] = predictedWeight }
        for piece in (table[previousKey] ?? "").utf8.split(separator: UInt8(ascii: " ")) {
            guard let digit = piece.last, digit >= UInt8(ascii: "1"), digit <= UInt8(ascii: "6"),
                  let word = String(piece.dropLast())
            else { continue }
            found[word] = max(found[word] ?? 0, Double(digit - UInt8(ascii: "0")))
        }
        if let pairBoosts = confusablePairFollowers[previousKey] {
            for (word, bonus) in pairBoosts {
                found[word] = max(found[word] ?? 0, bonus)
            }
        }
        return found
    }

    static func key(_ word: String) -> String {
        YapKeyboardEditDistance.normalized(word)
    }

    /// High-signal predecessor bigrams for confusable glide-neighbor pairs (e.g. `fine`/`find`,
    /// `mine`/`mind`, `wine`/`wind`) where a commoner neighbor otherwise settles close calls.
    private static let confusablePairFollowers: [String: [String: Double]] = [
        // `fine` vs `find`
        "i'm": ["fine": 4.5],
        "im": ["fine": 4.5],
        "it's": ["fine": 4.5],
        "its": ["fine": 3.5],
        "that's": ["fine": 4.5],
        "thats": ["fine": 4.5],
        "everything's": ["fine": 4.5],
        "everythings": ["fine": 4.5],
        "we're": ["fine": 4.0],
        "you're": ["fine": 4.0],
        "they're": ["fine": 4.0],
        "he's": ["fine": 4.0],
        "she's": ["fine": 4.0],
        "feel": ["fine": 4.0],
        "feeling": ["fine": 4.5],
        "felt": ["fine": 4.0],
        "looks": ["fine": 4.0],
        "look": ["fine": 3.0],
        "looking": ["fine": 3.5],
        "sounds": ["fine": 4.5],
        "sound": ["fine": 3.5],
        "doing": ["fine": 4.5],
        "totally": ["fine": 4.5],
        "completely": ["fine": 4.5],
        "perfectly": ["fine": 4.5],
        "actually": ["fine": 3.5],
        "pretty": ["fine": 3.5],
        "been": ["fine": 3.5],
        "be": ["fine": 3.5],
        "was": ["fine": 3.5, "mine": 3.0],
        "is": ["fine": 3.5, "mine": 3.5],
        "are": ["fine": 3.5, "mine": 3.0],
        "to": ["find": 4.0],
        "can": ["find": 4.0],
        "can't": ["find": 4.5],
        "cant": ["find": 4.5],
        "could": ["find": 4.0],
        "couldn't": ["find": 4.5],
        "couldnt": ["find": 4.5],
        "will": ["find": 3.5],
        "won't": ["find": 4.0],
        "wont": ["find": 4.0],
        "didn't": ["find": 4.5],
        "didnt": ["find": 4.5],
        "help": ["find": 4.0],
        "try": ["find": 3.5],
        "let's": ["find": 4.0],
        "lets": ["find": 4.0],
        // `mine` vs `mind`
        "my": ["mind": 4.5],
        "your": ["mind": 4.5],
        "his": ["mind": 4.0],
        "her": ["mind": 4.0],
        "their": ["mind": 4.0],
        "our": ["mind": 4.0],
        "never": ["mind": 4.5],
        "don't": ["mind": 4.0],
        "dont": ["mind": 4.0],
        "wouldn't": ["mind": 4.0],
        "wouldnt": ["mind": 4.0],
        "keep": ["mind": 3.5],
        "in": ["mind": 4.0],
        "of": ["mind": 3.0, "mine": 3.5],
        // `wine` vs `wind`
        "red": ["wine": 4.5],
        "white": ["wine": 4.5],
        "glass": ["wine": 4.0],
        "bottle": ["wine": 4.0],
        "some": ["wine": 3.5],
        "drink": ["wine": 4.0],
        "cold": ["wind": 4.0],
        "strong": ["wind": 4.0],
        "the": ["wind": 3.5],
    ]

    /// Each word with the rest of its line, which stays where it is in the binary until
    /// it is asked for: under 100 KB, made the first time a word is swiped after another.
    private static let table: [String: Substring] = {
        var table: [String: Substring] = [:]
        table.reserveCapacity(YapGlideContextPairs.wordCount)
        for line in YapGlideContextPairs.source.split(separator: "\n") {
            guard let space = line.utf8.firstIndex(of: UInt8(ascii: " ")) else { continue }
            table[String(line[..<space])] = line[line.utf8.index(after: space)...]
        }
        return table
    }()
}

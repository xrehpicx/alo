import Foundation

/// What a long press on a key offers on the US English deck.
public enum YapKeyAlternates {
    /// Accents, currencies, punctuation and quotes, keyed by the character the key types.
    /// The base character is not listed here; `alternates(for:symbol:)` puts it first, so a
    /// key that is only held a little long still types its own letter.
    ///
    /// A letter's digit or mark is not listed either: it is the one printed in the key's
    /// corner, `YapKeyboardAlphaLayout.flickSymbol(for:)`, which goes by where the key is
    /// and not by its letter. `a`, `e` and `o` give up one rare accent each for it: nine cells
    /// is all an iPhone has room for over them.
    public static let usEnglish: [String: [String]] = [
        "a": ["à", "á", "â", "ä", "æ", "ã", "å"],
        "c": ["ç", "ć", "č"],
        "e": ["è", "é", "ê", "ë", "ē", "ę"],
        "i": ["î", "ï", "í", "ī", "į", "ì"],
        "l": ["ł"],
        "n": ["ñ", "ń"],
        "o": ["ô", "ö", "ò", "ó", "œ", "ø", "õ"],
        "s": ["ß", "ś", "š"],
        "u": ["û", "ü", "ù", "ú", "ū"],
        "y": ["ÿ"],
        "z": ["ž", "ź", "ż"],
        "0": ["°"],
        "-": ["–", "—", "•"],
        "/": ["\\"],
        "$": ["₽", "¥", "€", "¢", "£", "₩"],
        "&": ["§"],
        "\"": ["«", "»", "„", "“", "”"],
        "'": ["`", "‘", "’"],
        ".": ["…"],
        "?": ["¿"],
        "!": ["¡"],
        "%": ["‰"],
        ",": [";"],
        ":": [";"],
        ";": [":"],
        "(": ["[", "{", "<"],
        ")": ["]", "}", ">"],
        "@": ["©", "®", "™"]
    ]

    /// The domains offered by `.com`, and by `.` in an email field.
    public static let domains: [String] = [".com", ".net", ".org", ".edu", ".us"]

    /// The long-press row for a key typing `output`, base character first. Empty when the
    /// key offers nothing.
    ///
    /// - Parameter symbol: the digit or mark printed in a letter key's corner. It comes
    ///   straight after the base, nearest the finger, so what the key shows is what a long
    ///   press offers.
    public static func alternates(for output: String, symbol: String? = nil) -> [String] {
        if output == ".com" { return domains }
        var extras = usEnglish[output] ?? []
        if let symbol, !symbol.isEmpty, symbol != output, !extras.contains(symbol) {
            extras.insert(symbol, at: 0)
        }
        return extras.isEmpty ? [] : [output] + extras
    }

    /// The row for the `.` beside `@` in an email field: the dot, then the domains.
    public static func emailDotAlternates() -> [String] {
        ["."] + domains
    }

    /// A domain cell is wider than a single-character cell.
    public static func isDomain(_ item: String) -> Bool {
        item.count > 2 && item.hasPrefix(".")
    }

    /// Uppercase for a keycap or an alternate. `ß` becomes `ẞ` rather than "SS", so one key
    /// still types one character.
    public static func uppercased(_ text: String) -> String {
        text == "ß" ? "ẞ" : text.uppercased()
    }
}

import Foundation

/// Turns spoken ATC numbers into digits, finds the numbers to emphasize, and spots our callsign.
enum ATCFormatter {
    static let digitWords: [String: String] = [
        "zero": "0", "one": "1", "two": "2", "three": "3", "tree": "3",
        "four": "4", "fower": "4", "five": "5", "fife": "5", "six": "6",
        "seven": "7", "eight": "8", "nine": "9", "niner": "9",
    ]

    static let phonetic: [String: String] = [
        "alpha": "a", "alfa": "a", "bravo": "b", "charlie": "c", "delta": "d", "echo": "e",
        "foxtrot": "f", "golf": "g", "hotel": "h", "india": "i", "juliet": "j", "juliett": "j",
        "kilo": "k", "lima": "l", "mike": "m", "november": "n", "oscar": "o", "papa": "p",
        "quebec": "q", "romeo": "r", "sierra": "s", "tango": "t", "uniform": "u", "victor": "v",
        "whiskey": "w", "whisky": "w", "xray": "x", "yankee": "y", "zulu": "z",
    ]

    /// True for a piece of text that is (part of) a number: "19", " 2", "niner".
    static func isNumberPiece(_ piece: String) -> Bool {
        let p = piece.lowercased().trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        if p.isEmpty { return false }
        if p.rangeOfCharacter(from: .decimalDigits) != nil { return true }
        return digitWords[p] != nil || p == "thousand" || p == "hundred"
    }

    // MARK: Tokens

    enum Token: Equatable {
        case word(String)
        case number(String)
        case gap(String)   // spaces and punctuation

        var text: String {
            switch self {
            case .word(let s), .number(let s), .gap(let s): return s
            }
        }
    }

    static func tokenize(_ text: String) -> [Token] {
        var tokens: [Token] = []
        var current = ""
        var kind = 0 // 1 word, 2 number, 3 gap
        func flush() {
            guard !current.isEmpty else { return }
            switch kind {
            case 1: tokens.append(.word(current))
            case 2: tokens.append(.number(current))
            default: tokens.append(.gap(current))
            }
            current = ""
        }
        for ch in text {
            let k: Int
            if ch.isLetter || ch == "'" { k = 1 } else if ch.isNumber { k = 2 } else { k = 3 }
            if k != kind { flush(); kind = k }
            current.append(ch)
        }
        flush()
        return tokens
    }

    // MARK: Normalize

    /// "runway one niner right, climb and maintain four thousand five hundred" →
    /// "runway 19 right, climb and maintain 4,500"
    static func normalize(_ text: String) -> String {
        let tokens = tokenize(text)
        var out = ""
        var i = 0
        while i < tokens.count {
            if case let .word(w) = tokens[i], digitWords[w.lowercased()] != nil {
                let (replacement, next) = readSpokenNumber(tokens, from: i)
                out += replacement
                i = next
            } else {
                out += tokens[i].text
                i += 1
            }
        }
        return out
    }

    /// Reads a run of spoken digits starting at `start`. Returns the digit text and the index after the run.
    private static func readSpokenNumber(_ tokens: [Token], from start: Int) -> (String, Int) {
        var digits = ""
        var i = start
        var lastConsumed = start
        var thousands: Int?
        var hundreds: Int?

        func isJoiner(_ t: Token) -> Bool {
            if case let .gap(g) = t {
                return g.allSatisfy { $0 == " " || $0 == "," || $0 == "-" }
            }
            return false
        }

        while i < tokens.count {
            guard case let .word(raw) = tokens[i] else { break }
            let w = raw.lowercased()
            if let d = digitWords[w] {
                digits += d
                lastConsumed = i
            } else if w == "thousand", !digits.isEmpty, thousands == nil, let n = Int(digits), n < 100 {
                thousands = n
                digits = ""
                lastConsumed = i
            } else if w == "hundred", !digits.isEmpty, hundreds == nil, let n = Int(digits), n < 10 {
                hundreds = n
                digits = ""
                lastConsumed = i
            } else if (w == "point" || w == "decimal"), !digits.isEmpty, !digits.contains("."),
                      i + 2 < tokens.count, isJoiner(tokens[i + 1]),
                      case let .word(nextWord) = tokens[i + 2], digitWords[nextWord.lowercased()] != nil {
                digits += "."
                lastConsumed = i
            } else {
                break
            }
            // Step over a joiner only if another number word follows it.
            if i + 2 < tokens.count, isJoiner(tokens[i + 1]), case let .word(nextRaw) = tokens[i + 2] {
                let n = nextRaw.lowercased()
                if digitWords[n] != nil || n == "thousand" || n == "hundred" || n == "point" || n == "decimal" {
                    i += 2
                    continue
                }
            }
            break
        }

        var result: String
        if thousands != nil || hundreds != nil {
            let value = (thousands ?? 0) * 1000 + (hundreds ?? 0) * 100 + (Int(digits) ?? 0)
            result = groupThousands(value)
            if thousands == nil, hundreds != nil, digits.isEmpty { result = String(value) }
        } else {
            result = digits
        }
        return (result, lastConsumed + 1)
    }

    private static func groupThousands(_ value: Int) -> String {
        guard value >= 1000 else { return String(value) }
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.locale = Locale(identifier: "en_US")
        return formatter.string(from: NSNumber(value: value)) ?? String(value)
    }

    // MARK: Numbers to emphasize

    /// Ranges of numbers in (normalized) text, e.g. "19", "4,500", "121.1", "0423".
    static func numberRanges(in text: String) -> [Range<String.Index>] {
        guard let regex = try? NSRegularExpression(pattern: "\\d+(?:[.,]\\d+)*") else { return [] }
        let ns = NSRange(text.startIndex..., in: text)
        return regex.matches(in: text, range: ns).compactMap { Range($0.range, in: text) }
    }

    /// True if a displayed number contains a piece the model was unsure of.
    static func isUncertain(number: String, uncertainPieces: [String]) -> Bool {
        let digitsOnly = number.filter(\.isNumber)
        for piece in uncertainPieces {
            let p = normalize(piece).filter(\.isNumber)
            if !p.isEmpty, digitsOnly.contains(p) { return true }
        }
        return false
    }

    // MARK: Callsign

    /// Squashes text to letters and digits, with spoken digits and phonetic letters converted:
    /// "Sling four seven three Victor Lima" → "sling473vl".
    static func compact(_ text: String) -> String {
        var out = ""
        for token in tokenize(normalize(text)) {
            switch token {
            case .word(let w):
                let lw = w.lowercased()
                out += phonetic[lw] ?? lw
            case .number(let n):
                out += n
            case .gap:
                continue
            }
        }
        return out.filter { $0.isLetter || $0.isNumber }
    }

    /// The forms of a tail number ATC may use: "N473VL" → ["473vl", "3vl"].
    static func callsignForms(_ callsign: String) -> [String] {
        var core = callsign.lowercased().filter { $0.isLetter || $0.isNumber }
        if core.hasPrefix("n"), core.dropFirst().first?.isNumber == true { core.removeFirst() }
        guard core.count >= 3 else { return core.isEmpty ? [] : [core] }
        let short = String(core.suffix(3))
        return short == core ? [core] : [core, short]
    }

    static func mentions(callsign: String, in text: String) -> Bool {
        let c = compact(text)
        return callsignForms(callsign).contains { c.contains($0) }
    }
}

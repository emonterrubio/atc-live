import SwiftUI

/// High-contrast colors for reading at a glance in a bright cockpit.
enum Theme {
    static let background = Color.black
    static let card = Color(white: 0.11)
    static let text = Color.white
    static let quiet = Color(white: 0.62)
    static let number = Color(red: 1.0, green: 0.84, blue: 0.25)   // amber
    static let accent = Color(red: 0.35, green: 0.85, blue: 1.0)   // cyan: "for us"
    static let warning = Color(red: 1.0, green: 0.55, blue: 0.2)   // orange
    static let danger = Color(red: 1.0, green: 0.3, blue: 0.3)
    static let good = Color(red: 0.4, green: 0.9, blue: 0.5)
}

enum CallText {
    /// Builds the transmission text with numbers emphasized and unsure numbers followed by "?".
    static func styled(
        _ text: String,
        uncertainPieces: [String],
        size: CGFloat,
        baseColor: Color = Theme.text,
        emphasizeNumbers: Bool = true
    ) -> AttributedString {
        var result = AttributedString()
        var cursor = text.startIndex

        func plain(_ s: Substring) {
            guard !s.isEmpty else { return }
            var piece = AttributedString(String(s))
            piece.font = .system(size: size, weight: .semibold)
            piece.foregroundColor = baseColor
            result += piece
        }

        for range in ATCFormatter.numberRanges(in: text) {
            plain(text[cursor ..< range.lowerBound])
            let number = String(text[range])
            var piece = AttributedString(number)
            piece.font = .system(size: size * (emphasizeNumbers ? 1.08 : 1), weight: .heavy).monospacedDigit()
            piece.foregroundColor = emphasizeNumbers ? Theme.number : baseColor
            result += piece
            if ATCFormatter.isUncertain(number: number, uncertainPieces: uncertainPieces) {
                var mark = AttributedString("?")
                mark.font = .system(size: size, weight: .black)
                mark.foregroundColor = Theme.warning
                result += mark
            }
            cursor = range.upperBound
        }
        plain(text[cursor...])
        return result
    }
}

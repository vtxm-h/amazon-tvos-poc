import Foundation
import NaturalLanguage

/// A local language estimate chooses which supplied description to show first.
/// `false` includes both foreign-language and inconclusive text; it does not
/// establish that Amazon has no German description for the title.
struct LibrarySynopsis: Equatable, Sendable {
    let text: String
    let isGerman: Bool

    static func preferred(detail: String?, fallback: String?) -> LibrarySynopsis? {
        let candidates = [detail, fallback].compactMap { value -> String? in
            guard let text = value?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
            return text
        }
        for text in candidates where confidentlyGerman(text) {
            return LibrarySynopsis(text: text, isGerman: true)
        }
        return candidates.first.map { LibrarySynopsis(text: $0, isGerman: false) }
    }

    private static func confidentlyGerman(_ text: String) -> Bool {
        let letters = text.unicodeScalars.filter { CharacterSet.letters.contains($0) }.count
        let words = text.split(whereSeparator: \.isWhitespace).filter { $0.contains(where: \.isLetter) }.count
        guard letters >= 80, words >= 10 else { return false }
        // Never constrain the recognizer to German or share its mutable state
        // between concurrent title views.
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(text)
        let confidence = recognizer.languageHypotheses(withMaximum: 3)[.german] ?? 0
        return recognizer.dominantLanguage == .german && confidence >= 0.8
    }
}

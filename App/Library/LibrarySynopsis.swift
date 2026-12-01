import Foundation
import NaturalLanguage

/// A local language estimate prefers an English description supplied by Amazon.
/// `false` includes both non-English and inconclusive text; it does not
/// establish that Amazon has no English description for the title.
struct LibrarySynopsis: Equatable, Sendable {
    let text: String
    let isEnglish: Bool

    static func preferred(detail: String?, fallback: String?) -> LibrarySynopsis? {
        let candidates = [detail, fallback].compactMap { value -> String? in
            guard let text = value?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
            return text
        }
        for text in candidates where confidentlyEnglish(text) {
            return LibrarySynopsis(text: text, isEnglish: true)
        }
        // Keep the detail description ahead of the library fallback when neither
        // can be identified as English. Preserve the supplied text, never translate it.
        return candidates.first.map { LibrarySynopsis(text: $0, isEnglish: false) }
    }

    private static func confidentlyEnglish(_ text: String) -> Bool {
        let letters = text.unicodeScalars.filter { CharacterSet.letters.contains($0) }.count
        let words = text.split(whereSeparator: \.isWhitespace).filter { $0.contains(where: \.isLetter) }.count
        guard letters >= 80, words >= 10 else { return false }
        // Never constrain the recognizer to English or share its mutable state
        // between concurrent title views.
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(text)
        let confidence = recognizer.languageHypotheses(withMaximum: 3)[.english] ?? 0
        return recognizer.dominantLanguage == .english && confidence >= 0.8
    }
}

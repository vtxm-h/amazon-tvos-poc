import Foundation

enum LibrarySynopsisChecks {
    private struct Failure: Error { let message: String }
    private static let german = """
    Eine junge Historikerin kehrt in ihre Heimatstadt zurück, um das verlassene Haus ihrer Großmutter zu verkaufen.
    In einem alten Schrank entdeckt sie Briefe, die ihre Familie mit einem lange vergessenen Geheimnis verbinden.
    Gemeinsam mit ihrem Bruder sucht sie nach den Menschen, die sich noch an die damaligen Ereignisse erinnern.
    """
    private static let english = """
    A young historian returns to her hometown to sell the house she inherited from her grandmother.
    Inside an old cupboard, she discovers letters that connect her family to a long forgotten secret.
    Together with her brother, she searches for the people who still remember what happened many years ago.
    """
    private static let french = """
    Une jeune historienne retourne dans sa ville natale pour vendre la maison de sa grand-mère.
    Dans une vieille armoire, elle découvre des lettres qui relient sa famille à un secret oublié.
    Avec son frère, elle cherche les personnes qui se souviennent encore des événements de cette époque.
    """

    static func run() throws {
        try englishDescriptionsArePreferred()
        try detailPrecedesFallbackInSameLanguage()
        try nonEnglishOriginalIsPreserved()
        try emptyAndShortDescriptions()
        print("PASS 4 lokale Prüfungen der Beschreibungssprache")
    }

    private static func englishDescriptionsArePreferred() throws {
        let detail = LibrarySynopsis.preferred(detail: english, fallback: german)
        try require(detail?.isEnglish == true && detail?.text == english, "English detail is not preferred")
        let fallback = LibrarySynopsis.preferred(detail: german, fallback: english)
        try require(fallback?.isEnglish == true && fallback?.text == english,
                    "German detail replaced an available English library description")
    }

    private static func detailPrecedesFallbackInSameLanguage() throws {
        let fallback = english + " Her brother soon discovers that their grandmother had been keeping another secret."
        let result = LibrarySynopsis.preferred(detail: english, fallback: fallback)
        try require(result?.isEnglish == true && result?.text == english,
                    "English library description replaced an available English detail")
    }

    private static func nonEnglishOriginalIsPreserved() throws {
        let result = LibrarySynopsis.preferred(detail: german, fallback: "Eine weitere Originalbeschreibung.")
        try require(result?.isEnglish == false && result?.text == german,
                    "non-English original was discarded, translated or classified as English")
        let fallback = LibrarySynopsis.preferred(detail: nil, fallback: german)
        try require(fallback?.isEnglish == false && fallback?.text == german,
                    "non-English library text is not retained when details are missing")
        let otherLanguage = LibrarySynopsis.preferred(detail: french, fallback: german)
        try require(otherLanguage?.isEnglish == false && otherLanguage?.text == french,
                    "a non-German description was assumed to be English or lost its source precedence")
    }

    private static func emptyAndShortDescriptions() throws {
        try require(LibrarySynopsis.preferred(detail: " \n\t ", fallback: nil) == nil,
                    "empty text became a description")
        let short = LibrarySynopsis.preferred(detail: "  A mysterious film.  ", fallback: nil)
        try require(short?.text == "A mysterious film." && short?.isEnglish == false,
                    "short text received an unsupported language claim")
        let recovered = LibrarySynopsis.preferred(detail: " \n ", fallback: english)
        try require(recovered?.isEnglish == true && recovered?.text == english,
                    "blank detail hid a usable English fallback")
    }

    private static func require(_ condition: Bool, _ message: String) throws {
        if !condition { throw Failure(message: message) }
    }
}

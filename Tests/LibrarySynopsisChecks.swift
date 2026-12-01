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

    static func run() throws {
        try germanDescriptionsArePreferred()
        try foreignOriginalIsPreserved()
        try emptyAndShortDescriptions()
        print("PASS 3 lokale Prüfungen der Beschreibungssprache")
    }

    private static func germanDescriptionsArePreferred() throws {
        let detail = LibrarySynopsis.preferred(detail: german, fallback: english)
        try require(detail?.isGerman == true && detail?.text == german, "German detail is not preferred")
        let fallback = LibrarySynopsis.preferred(detail: english, fallback: german)
        try require(fallback?.isGerman == true && fallback?.text == german,
                    "English detail replaced an available German library description")
    }

    private static func foreignOriginalIsPreserved() throws {
        let result = LibrarySynopsis.preferred(detail: english, fallback: "Another original description.")
        try require(result?.isGerman == false && result?.text == english,
                    "foreign original was discarded, translated or classified as German")
        let fallback = LibrarySynopsis.preferred(detail: nil, fallback: english)
        try require(fallback?.isGerman == false && fallback?.text == english,
                    "foreign library text is not retained when details are missing")
    }

    private static func emptyAndShortDescriptions() throws {
        try require(LibrarySynopsis.preferred(detail: " \n\t ", fallback: nil) == nil,
                    "empty text became a description")
        let short = LibrarySynopsis.preferred(detail: "  Ein rätselhafter Film.  ", fallback: nil)
        try require(short?.text == "Ein rätselhafter Film." && short?.isGerman == false,
                    "short text received an unsupported language claim")
        let recovered = LibrarySynopsis.preferred(detail: " \n ", fallback: german)
        try require(recovered?.isGerman == true && recovered?.text == german,
                    "blank detail hid a usable German fallback")
    }

    private static func require(_ condition: Bool, _ message: String) throws {
        if !condition { throw Failure(message: message) }
    }
}

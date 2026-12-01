import Foundation

@main
struct LibraryCatalogChecks {
    private struct Failure: Error { let message: String }

    static func main() async {
        do {
            let demoURL = URL(fileURLWithPath: "App/Library/Resources/DemoLibrary.json")
            let catalog = try await LocalLibraryRepository(fileURL: demoURL).load()
            let checks: [(String, () throws -> Void)] = [
                ("demo JSON, provenance and stable local identifiers", { try demo(catalog) }),
                ("schema version and malformed JSON", schema),
                ("duplicate identifiers and installment positions", duplicates),
                ("invalid movie, season and episode relationships", relationships),
                ("season and episode mapping; exact playback selection", { try installments(catalog) }),
                ("missing metadata and namespaced editions", editions),
                ("purchases, episode rights and playback availability remain separate", { try rights(catalog) }),
                ("deterministic sorting, filtering and empty library", { try ordering(catalog) }),
                ("generated 400-record workload", scale),
                ("only explicit public Prime Video title links can be opened", primeVideoLinks),
            ]
            for (name, check) in checks {
                try check()
                print("PASS \(name)")
            }
            try await localOnly()
            print("PASS local repository refuses non-file inputs")
            print("\(checks.count + 1)/\(checks.count + 1) library checks passed")
        } catch let error as Failure {
            print("FAIL \(error.message)")
            exit(1)
        } catch {
            print("FAIL \(error)")
            exit(1)
        }
    }

    private static func demo(_ catalog: LibraryCatalog) throws {
        let root = catalog.browse(filter: .all, sort: .title)
        let id = LibraryID("film-gezeiten")
        try require(catalog.source.kind == .demonstration && catalog.source.id == LibraryID("demo-katalog-v1"), "demo provenance")
        try require(catalog.titles.count == 28 && root.count == 13, "fixture coverage")
        try require(root.first?.id == id && catalog[id]?.originalTitle == "The Edge of the Tide", "stable lookup")
        let roundTrip = try JSONDecoder().decode(LibraryID.self, from: JSONEncoder().encode(id))
        try require(roundTrip == id, "stable serialized ID")
    }

    private static func schema() throws {
        try rejects(.unsupportedVersion, data: document([], version: 2))
        try rejects(.malformedJSON, data: Data("not JSON".utf8))
        try rejects(.malformedJSON, data: document([title("id with space")]))
        try rejects(.malformedJSON, data: document([title("poster", extra: ["poster": "https://example.invalid/image"])]))
        try rejects(.invalidMetadata, data: document([title("blank", name: " \n")]))
        try rejects(.invalidMetadata, data: document([title("invalid-year", extra: ["releaseYear": -1])]))
        try rejects(.invalidAcquisition, data: document([title("m")], purchases: [
            ["id": "p", "kind": "purchase", "titleID": "m", "date": "2025-02-29"]
        ]))
    }

    private static func duplicates() throws {
        try rejects(.duplicateTitle, data: document([title("m"), title("m")]))
        try rejects(.duplicateInstallment, data: document([
            title("s", kind: "series"), title("s1", kind: "season", parent: "s", number: 1),
            title("s1b", kind: "season", parent: "s", number: 1)
        ]))
        let p: [String: Any] = ["id": "p", "kind": "purchase", "titleID": "m"]
        try rejects(.duplicateAcquisition, data: document([title("m")], purchases: [p, p]))
        let asin: [String: Any] = ["namespace": "asin", "value": "a", "marketplace": "DE"]
        try rejects(.invalidMetadata, data: document([title("m", extra: ["providerIDs": [asin, asin]])]))
    }

    private static func relationships() throws {
        try rejects(.invalidRelationship, data: document([title("m", parent: "s"), title("s", kind: "series")]))
        try rejects(.invalidRelationship, data: document([
            title("m"), title("s1", kind: "season", parent: "m", number: 1)
        ]))
        try rejects(.invalidRelationship, data: document([
            title("s", kind: "series"), title("e", kind: "episode", parent: "s", number: 1)
        ]))
        try rejects(.invalidRelationship, data: document([title("s1", kind: "season", parent: "missing", number: 1)]))
        try rejects(.invalidRelationship, data: document([title("s", kind: "series"), title("s1", kind: "season", parent: "s")]))
        try rejects(.invalidAcquisition, data: document([title("m")], purchases: [
            ["id": "p", "kind": "purchase", "titleID": "missing"]
        ]))
    }

    private static func installments(_ catalog: LibraryCatalog) throws {
        let series = LibraryID("serie-insel")
        let season = LibraryID("insel-s1")
        let episode = LibraryID("insel-s1-e2")
        let selection = catalog.playbackSelection(for: episode)
        try require(catalog.children(of: series).map(\.number) == [1, 2], "series seasons")
        try require(catalog.children(of: season).map(\.number) == [1, 2, 3], "season episodes")
        try require(selection?.media == .episode(seriesID: series, seasonID: season) && selection?.titleID == episode,
                    "resolved episode selection")
        try require(catalog.playbackSelection(for: series) == nil && catalog.playbackSelection(for: season) == nil,
                    "containers cannot be selected for playback")
    }

    private static func editions() throws {
        let editions = [
            title("original", name: "Gleicher Titel", extra: [
                "edition": ["id": "original", "name": "Original"],
                "providerIDs": [["namespace": "asin", "value": "same-id", "marketplace": "DE"]]
            ]),
            title("long", name: "Gleicher Titel", extra: [
                "edition": ["id": "long", "name": "Langfassung"],
                "providerIDs": [["namespace": "gti", "value": "same-id", "marketplace": "DE"]]
            ]),
        ]
        let library = try LocalLibraryRepository.decode(document(editions))
        let original = library.playbackSelection(for: LibraryID("original"))
        let long = library.playbackSelection(for: LibraryID("long"))
        try require(library.titles.count == 2 && original != long, "editions must be preserved")
        try require(original?.editionID == LibraryID("original") && long?.editionID == LibraryID("long"), "exact edition")
        try require(original?.providerIDs.first != long?.providerIDs.first, "namespace is identity")
        try require(library.titles.allSatisfy { $0.releaseYear == nil && $0.poster == nil && $0.durationMinutes == nil },
                    "omitted metadata")
    }

    private static func rights(_ catalog: LibraryCatalog) throws {
        let movie = LibraryID("film-gezeiten")
        let season = LibraryID("insel-s1")
        let series = LibraryID("serie-insel")
        let episode = LibraryID("insel-s1-e1")
        try require(catalog.purchases(for: movie).count == 1 && catalog[movie]?.entitlement == .unknown, "purchase is distinct")
        try require(catalog.purchases(for: season).count == 1 && catalog.purchases(for: series).isEmpty, "purchase stays on season")
        try require(catalog.purchases(for: episode).isEmpty && catalog[episode]?.entitlement == .unknown
                    && catalog[episode]?.playbackAvailability == .unknown, "episode never inherits rights or availability")
        let denied = title("m", extra: ["entitlement": "denied", "playbackAvailability": "unavailable"])
        let imported = try LocalLibraryRepository.decode(document([denied]))
        try require(imported[LibraryID("m")]?.entitlement == .denied
                    && imported[LibraryID("m")]?.playbackAvailability == .unavailable, "explicit negative vs unknown")
        try rejects(.invalidMetadata, data: document([denied], source: "demonstration"))
    }

    private static func primeVideoLinks() throws {
        let id = LibraryID("link")
        let gti = "amzn1.dv.gti.00000000-0000-0000-0000-000000000001"
        let approved: [(input: String, web: String, app: String?)] = [
            ("https://www.primevideo.com/detail/B000000001", "https://www.primevideo.com/detail/B000000001",
             "aiv://aiv/detail?asin=B000000001"),
            ("https://www.primevideo.com/region/eu/detail/Beispielfilm/0NW4P371MNSJ4Q6JS5KVBIDW8Q?ref_=test#fragment",
             "https://www.primevideo.com/region/eu/detail/0NW4P371MNSJ4Q6JS5KVBIDW8Q", nil),
            ("https://www.primevideo.com/-/de/detail/0NW4P371MNSJ4Q6JS5KVBIDW8Q",
             "https://www.primevideo.com/-/de/detail/0NW4P371MNSJ4Q6JS5KVBIDW8Q", nil),
            ("https://www.primevideo.com/detail/\(gti)",
             "https://www.primevideo.com/detail/\(gti)", "aiv://aiv/detail?gti=\(gti)"),
            ("https://app.primevideo.com/detail?gti=\(gti)&action=watch&ref_=test",
             "https://app.primevideo.com/detail?gti=\(gti)", "aiv://aiv/detail?gti=\(gti)")
        ]
        for (input, web, app) in approved {
            let item = title("link", extra: ["primeVideoURL": input])
            let imported = try LocalLibraryRepository.decode(document([item]))
            let link = imported.primeVideoLink(for: id)
            try require(link?.webURL.absoluteString == web && link?.appURL?.absoluteString == app,
                        "validated detail routes preserve the exact title identity")
            let demo = try LocalLibraryRepository.decode(document([item], source: "demonstration"))
            try require(demo.primeVideoLink(for: id) == nil, "demo must never launch a provider")
        }
        let rejected = [
            "http://www.primevideo.com/detail/B000000001",
            "https://www.primevideo.com.example.invalid/detail/B000000001",
            "https://user@www.primevideo.com/detail/B000000001",
            "https://www.primevideo.com:8443/detail/B000000001",
            "aiv://aiv/play?gti=\(gti)",
            "https://www.primevideo.com/watch/B000000001",
            "https://www.primevideo.com/detail/B000000001%2Fexample",
            "https://www.primevideo.com/region/eu/detail/",
            "https://app.primevideo.com/watch?gti=\(gti)",
            "https://app.primevideo.com/detail?gti=\(gti)&gti=B000000001",
            "https://app.primevideo.com/detail?gti=0NW4P371MNSJ4Q6JS5KVBIDW8Q"
        ]
        for input in rejected {
            let catalog = try LocalLibraryRepository.decode(document([title("link", extra: ["primeVideoURL": input])]))
            try require(catalog.primeVideoLink(for: id) == nil, "invalid target must be unavailable")
        }
        let noLink = try LocalLibraryRepository.decode(document([title("link", extra: [
            "providerIDs": [["namespace": "asin", "value": "B000000001", "marketplace": "DE"]]
        ])]))
        try require(noLink.primeVideoLink(for: id) == nil, "provider identifiers alone must not create links")
    }

    private static func ordering(_ catalog: LibraryCatalog) throws {
        let movies = catalog.browse(filter: .movies, sort: .title)
        let series = catalog.browse(filter: .series, sort: .title)
        try require(movies.count == 10 && movies.allSatisfy { $0.kind == .movie }, "movie filter")
        try require(series.count == 3 && series.allSatisfy { $0.kind == .series }, "series filter")
        try require(movies.prefix(3).map(\.id.rawValue) == ["film-gezeiten", "film-archiv-kino", "film-archiv-studio"], "alphabetical and tie-break")
        try require(catalog.browse(filter: .movies, sort: .year).first?.id == LibraryID("film-stern"), "latest release first")
        try require(catalog.browse(filter: .movies, sort: .year).last?.id == LibraryID("film-morgen"), "missing years last")
        try require(catalog.browse(filter: .all, sort: .acquired).prefix(3).map(\.id.rawValue) == [
            "film-stern", "serie-insel", "film-archiv-studio"
        ], "newest purchase first, with explicit descendant dates rolled up for series sorting")
        let empty = try LocalLibraryRepository.decode(document([]))
        try require(empty.browse(filter: .all, sort: .title).isEmpty, "empty library supported")
        let onlyMovies = try LocalLibraryRepository.decode(document([title("m")]))
        try require(onlyMovies.browse(filter: .series, sort: .year).isEmpty, "empty filtered result supported")
    }

    private static func scale() throws {
        var records = (1...360).map { title("film-\($0)", name: "Fiktiver Film \($0)", extra: ["releaseYear": 1980 + $0 % 45]) }
        var purchasedIDs = (1...360).map { "film-\($0)" }
        for number in 1...10 {
            let series = "series-\(number)"
            let season = "season-\(number)"
            purchasedIDs.append(season)
            records += [
                title(series, kind: "series"), title(season, kind: "season", parent: series, number: 1),
                title("episode-\(number)-1", kind: "episode", parent: season, number: 1),
                title("episode-\(number)-2", kind: "episode", parent: season, number: 2)
            ]
        }
        let purchases = purchasedIDs.enumerated().map { index, id in
            ["id": "purchase-\(index)", "kind": "purchase", "titleID": id,
             "date": String(format: "%04d-%02d-%02d", 2010 + index % 15, 1 + index % 12, 1 + index % 28)]
        }
        let data = try document(records.reversed(), purchases: purchases)
        let clock = ContinuousClock()
        let started = clock.now
        let library = try LocalLibraryRepository.decode(data)
        let decoded = clock.now
        for filter in LibraryFilter.allCases {
            for sort in LibrarySort.allCases {
                let first = library.browse(filter: filter, sort: sort).map(\.id)
                try require(first == library.browse(filter: filter, sort: sort).map(\.id), "stable sorting at scale")
            }
        }
        let finished = clock.now
        try require(library.titles.count == 400 && library.browse(filter: .all, sort: .title).count == 370, "400-record dataset")
        try require(library.browse(filter: .movies, sort: .title).prefix(2).map(\.id.rawValue) == ["film-1", "film-2"],
                    "natural number sorting")
        print("400 records: decode + validation \(started.duration(to: decoded)); 18 filters/sorts \(decoded.duration(to: finished))")
    }

    private static func localOnly() async throws {
        for url in [nil, URL(string: "https://example.invalid/library.json"), URL(fileURLWithPath: "/missing-library.json")] {
            do {
                _ = try await LocalLibraryRepository(fileURL: url).load()
                throw Failure(message: "repository accepted unavailable source")
            } catch LibraryLoadError.fileUnavailable {}
        }
    }

    private static func title(_ id: String, kind: String = "movie", name: String = "Fiktiver Titel",
                              parent: String? = nil, number: Int? = nil, extra: [String: Any] = [:]) -> [String: Any] {
        var record: [String: Any] = ["id": id, "kind": kind, "title": name, "entitlement": "unknown", "playbackAvailability": "unknown"]
        record["parentID"] = parent
        record["number"] = number
        record.merge(extra) { _, override in override }
        return record
    }

    private static func document(_ titles: [[String: Any]], version: Int = 1, purchases: [[String: Any]] = [],
                                 source: String = "localImport") throws -> Data {
        try JSONSerialization.data(withJSONObject: [
            "schemaVersion": version, "source": ["kind": source, "id": "test-source"], "titles": titles, "acquisitions": purchases
        ])
    }

    private static func rejects(_ expected: LibraryLoadError, data: Data) throws {
        do {
            _ = try LocalLibraryRepository.decode(data)
            throw Failure(message: "accepted invalid document, expected \(expected)")
        } catch let error as LibraryLoadError {
            try require(error == expected, "received \(error), expected \(expected)")
        }
    }

    private static func require(_ condition: Bool, _ message: String) throws {
        if !condition { throw Failure(message: message) }
    }
}

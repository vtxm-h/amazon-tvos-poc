import Foundation

@main @MainActor
struct PrimeLibraryChecks {
    private struct Failure: Error { let message: String }
    private static let provider = DemoPrimeCatalogSource.provider
    private static let market = DemoPrimeCatalogSource.marketplace

    static func main() async {
        let tests: [(String, () async throws -> Void)] = [
            ("four-tab classification, independent purchase and base Prime", tabs),
            ("namespaced identities, editions and marketplace separation", identities),
            ("bookmarks add, deduplicate, remove and reload", bookmarks),
            ("bookmarks survive disappearance and return", disappearance),
            ("partial, complete, explicitly excluded and stale availability", evidence),
            ("favorite metadata refresh preserves absent entries", metadata),
            ("favorites version, corruption and failed writes preserve bytes", protection),
            ("150 favorites stay within the preferences limit", preferenceSize),
            ("source pagination keeps order and merges duplicate identities", pagination),
            ("recoverable page error, bounded request and retry", retry),
            ("tab switch cancels and ignores a delayed result", cancellation),
            ("large synthetic catalog loads in bounded pages", scale)
        ]
        do {
            for (label, check) in tests {
                try await check()
                print("PASS \(label)")
            }
            print("\(tests.count)/\(tests.count) Prime library checks passed")
        } catch let error as Failure {
            print("FAIL \(error.message)")
            exit(1)
        } catch {
            print("FAIL unexpected Prime library test error: \(error)")
            exit(1)
        }
    }

    private static func tabs() async throws {
        let purchased = try await repository("DemoLibrary").load()
        let source = DemoPrimeCatalogSource(repository: repository("DemoPrimeLibrary"), generatedMovies: 0,
                                            generatedSeries: 0, simulateFailure: false)
        let model = pager(source)
        try check(LibraryTab.allCases.map(\.label) == ["Filme", "Serien", "Prime Filme", "Prime Serien"], "exact tabs")
        try check(LibraryTab.movies.purchasedFilter == .movies && LibraryTab.series.purchasedFilter == .series, "purchased filters")
        let purchasedMovies = purchased.browse(filter: .movies, sort: .title, purchasedOnly: true).map(\.id.rawValue)
        let purchasedSeries = purchased.browse(filter: .series, sort: .title, purchasedOnly: true).map(\.id.rawValue)
        try check(purchasedMovies.contains("film-archiv-kino") && purchasedMovies.contains("film-archiv-studio")
                    && !purchasedMovies.contains("film-gegend"), "purchased editions require their own evidence")
        try check(purchasedSeries == ["serie-insel", "serie-linie"], "season and individual episode purchases surface their series")
        try check(purchased.purchases(for: LibraryID("serie-linie")).isEmpty
                    && purchased.purchases(for: LibraryID("linie-s1-e1")).isEmpty, "series presentation does not propagate purchases")
        model.select(.movie)
        try await settle(model, .movie)
        let films = model.feed(.movie).items
        let ids = films.map(\.title.id.rawValue)
        try check(ids.contains("film-gezeiten") && purchasedMovies.contains("film-gezeiten"), "title can be in both")
        try check(ids.contains("film-prime-kompass") && !purchasedMovies.contains("film-prime-kompass"), "Prime-only title")
        try check(!ids.contains("prime-demo-rental") && !ids.contains("prime-demo-channel"), "excludes rental and paid channel")
        try check(films.allSatisfy { $0.title.kind == .movie && $0.title.entitlement == .unknown
                                    && $0.title.playbackAvailability == .unknown }, "Prime inclusion grants no playback")
        model.select(.series)
        try await settle(model, .series)
        let series = model.feed(.series).items
        try check(series.count == 2 && series.allSatisfy { $0.title.kind == .series }, "series separated")
        if let first = series.first {
            let seasons = first.catalog.children(of: first.title.id)
            try check(seasons.count == 2 && first.catalog.children(of: seasons[0].id).count == 2, "Prime series hierarchy")
        }
    }

    private static func identities() async throws {
        let flat = try item("x").id
        let gti = try item("x", namespace: .gti).id
        let asin = try item("x", namespace: .asin).id
        let edition = try item("x", edition: "extended").id
        let otherMarket = try item("x", marketplace: "AT-demo").id
        let series = try item("x", kind: .series).id
        try check(Set([flat, gti, asin, edition, otherMarket, series]).count == 6, "qualified identities")
        try check(PrimeCatalogQuery(provider: provider, marketplace: market, kind: .movie).contains(flat), "same market")
        try check(!PrimeCatalogQuery(provider: provider, marketplace: market, kind: .movie).contains(otherMarket), "other market")
        let roundTrip = try JSONDecoder().decode(PrimeContentID.self, from: JSONEncoder().encode(edition))
        try check(roundTrip == edition, "stable edition")
    }

    private static func bookmarks() async throws {
        let preferences = MemoryFavorites()
        let store = PrimeFavoritesStore(preferences: preferences)
        let one = PrimeFavorite(item: try item("a"))
        let two = PrimeFavorite(item: try item("b", kind: .series))
        _ = try await store.set(two, enabled: true)
        let stored = try await store.set(one, enabled: true)
        try check(stored.count == 2, "two independent bookmarks")
        let same = try await store.set(one, enabled: true)
        try check(same == stored && preferences.writeCount == 2, "idempotent set")
        let reopened = PrimeFavoritesStore(preferences: preferences)
        try check(try await reopened.load() == stored, "local reload")
        let removed = try await reopened.set(one, enabled: false)
        try check(removed == [two], "remove selected bookmark only")
    }

    private static func disappearance() async throws {
        let preferences = MemoryFavorites()
        let store = PrimeFavoritesStore(preferences: preferences)
        let compass = try item("compass")
        let wind = try item("wind")
        _ = try await store.set(PrimeFavorite(item: compass), enabled: true)
        _ = try await store.set(PrimeFavorite(item: wind), enabled: true)
        let source = ScriptedSource([
            .success(page([compass, wind])),
            .success(page([], excluded: [compass.id], version: "missing")),
            .success(page([compass, wind], version: "returned"))
        ])
        let model = pager(source)
        model.select(.movie)
        try await settle(model, .movie)
        model.refresh(.movie)
        try await settle(model, .movie)
        let missing = model.feed(.movie)
        let query = model.query(.movie)
        try check(missing[compass.id] == nil && missing.availability(of: compass.id, in: query) == .notIncluded, "explicit exclusion")
        try check(missing.availability(of: wind.id, in: query) == .stale, "remembered observation is stale after partial refresh")
        let retained = try await store.load()
        try check(retained.count == 2 && retained.allSatisfy { $0.displayItem() != nil }, "missing bookmarks stay displayable")
        model.refresh(.movie)
        try await settle(model, .movie)
        try check(model.feed(.movie)[compass.id] != nil && model.feed(.movie).availability(of: compass.id, in: query) == .included,
                  "return by exact identity")
        try check(try await store.load() == retained, "no store writes caused by availability")
    }

    private static func evidence() async throws {
        let observed = try item("observed")
        let absent = try item("absent")
        let external = try item("observed", marketplace: "FR-demo")
        let source = ScriptedSource([
            .success(page([observed], next: "next")),
            .failure(.offline),
            .success(page([], complete: true, version: "complete"))
        ])
        let model = pager(source)
        let query = model.query(.movie)
        model.select(.movie)
        try await settle(model, .movie)
        try check(model.feed(.movie).availability(of: absent.id, in: query) == .unknown, "partial absence does not prove exclusion")
        try check(model.feed(.movie).availability(of: observed.id, in: query, now: .now.addingTimeInterval(90_000)) == .stale,
                  "old observation identified")
        model.refresh(.movie)
        try await settle(model, .movie)
        try check(model.feed(.movie).items.count == 1 && model.feed(.movie).availability(of: observed.id, in: query) == .stale,
                  "failed refresh preserves visible records, status stale")
        model.retry(.movie)
        try await settle(model, .movie)
        try check(model.feed(.movie).availability(of: absent.id, in: query) == .notIncluded, "complete snapshot proves exclusion")
        try check(model.feed(.movie).availability(of: external.id, in: query) == .unknown, "complete only for matching market")
    }

    private static func metadata() async throws {
        let memory = MemoryFavorites()
        let store = PrimeFavoritesStore(preferences: memory)
        _ = try await store.set(PrimeFavorite(item: item("a", name: "Alter Titel")), enabled: true)
        _ = try await store.set(PrimeFavorite(item: item("b")), enabled: true)
        let result = try await store.updateKnown([PrimeFavorite(item: item("a", name: "Neuer Titel")), PrimeFavorite(item: item("c"))])
        try check(result.count == 2 && result.first?.title == "Neuer Titel" && result.last?.id.value == LibraryID("b"),
                  "refresh changes only saved metadata")
    }

    private static func protection() async throws {
        let memory = MemoryFavorites()
        let store = PrimeFavoritesStore(preferences: memory)
        let one = PrimeFavorite(item: try item("a"))
        for (payload, error) in [(Data("malformed".utf8), PrimeFavoriteError.malformed),
                                 (Data(#"{"version":2}"#.utf8), .unsupportedVersion)] {
            memory.seed(payload)
            do {
                _ = try await store.set(one, enabled: true)
                throw Failure(message: "invalid storage overwritten")
            } catch let actual as PrimeFavoriteError {
                try check(actual == error && memory.bytes == payload, "invalid bytes preserved")
            }
        }
        memory.seed(nil)
        _ = try await store.set(one, enabled: true)
        let original = memory.bytes
        memory.rejectWrite()
        do {
            _ = try await store.set(one, enabled: false)
            throw Failure(message: "write failure ignored")
        } catch PrimeFavoriteError.writeFailed {}
        let retained = try await store.load()
        try check(memory.bytes == original && retained == [one], "old state after rejection")
    }

    private static func preferenceSize() async throws {
        let memory = MemoryFavorites()
        let store = PrimeFavoritesStore(preferences: memory)
        for index in 0..<150 {
            _ = try await store.set(PrimeFavorite(item: item("bookmark-\(index)", name: "Fiktiver Titel Nummer \(index)")), enabled: true)
        }
        let bytes = memory.bytes?.count ?? 0
        let loaded = try await store.load()
        try check(loaded.count == 150 && bytes > 0 && bytes < PrimeFavoritesStore.maximumBytes, "150 ordinary favorites fit")
        do {
            _ = try await store.set(PrimeFavorite(item: item("too-many")), enabled: true)
            throw Failure(message: "capacity bound ignored")
        } catch PrimeFavoriteError.limitReached {}
        print("150 favorites: \(bytes) bytes")
    }

    private static func pagination() async throws {
        let a = try item("a")
        let b = try item("b")
        let source = ScriptedSource([.success(page([b, a], next: "next")), .success(page([a], complete: true))])
        let model = pager(source)
        model.select(.movie)
        try await settle(model, .movie)
        try check(model.feed(.movie).items.map(\.id) == [b.id, a.id], "source-defined order")
        model.loadNext(.movie)
        try await settle(model, .movie)
        try check(model.feed(.movie).items.count == 2 && model.feed(.movie).isComplete && model.feed(.movie).isExhausted,
                  "dedup and finish")
        model.loadNext(.movie)
        try check(await source.calls.count == 2, "no requests past end")
        let loop = ScriptedSource([.success(page([a], next: "same")), .success(page([b], next: "same"))])
        let looping = pager(loop)
        looping.select(.movie)
        try await settle(looping, .movie)
        looping.loadNext(.movie)
        try await settle(looping, .movie)
        try check(looping.feed(.movie).phase == .failed(.invalidPage) && looping.feed(.movie).items.count == 1, "repeated cursor rejected")
    }

    private static func retry() async throws {
        let a = try item("a")
        let b = try item("b")
        let source = ScriptedSource([.success(page([a], next: "next")), .failure(.temporarilyUnavailable), .success(page([b]))])
        let model = pager(source)
        model.select(.movie)
        try await settle(model, .movie)
        model.loadNext(.movie)
        for _ in 0..<10 { model.loadNext(.movie) }
        try await settle(model, .movie)
        try check(model.feed(.movie).items.count == 1 && model.feed(.movie).phase == .failed(.temporarilyUnavailable),
                  "failed page did not erase prior page")
        model.retry(.movie)
        try await settle(model, .movie)
        try check(await source.calls.map(\.cursor) == [nil, "next", "next"], "retries same cursor once")
        try check(model.feed(.movie).items.count == 2 && !model.feed(.movie).isComplete, "terminal partial page stays partial")
    }

    private static func cancellation() async throws {
        let a = try item("a")
        let s = try item("s", kind: .series)
        let source = ScriptedSource([.delayed(page([a])), .success(page([s]))])
        let model = pager(source)
        model.select(.movie)
        for _ in 0..<60 {
            if await source.calls.count == 1 { break }
            try await Task.sleep(for: .milliseconds(5))
        }
        model.select(.series)
        try await settle(model, .series)
        try check(await source.cancellations == 1, "in-flight source cancelled")
        try check(model.feed(.movie).items.isEmpty && model.feed(.series).items.map(\.id) == [s.id], "discard late movie result")
    }

    private static func scale() async throws {
        let source = DemoPrimeCatalogSource(repository: repository("DemoPrimeLibrary"), generatedMovies: 1_200,
                                            generatedSeries: 350, simulateFailure: false)
        let model = pager(source)
        let clock = ContinuousClock()
        let start = clock.now
        model.select(.movie)
        try await settle(model, .movie)
        let first = clock.now
        let firstSize = model.feed(.movie).items.count
        try check(firstSize > 0 && firstSize <= 12, "bounded first page")
        var pages = 1
        while model.feed(.movie).next != nil && pages <= 110 {
            model.loadNext(.movie)
            try await settle(model, .movie)
            pages += 1
        }
        let finished = clock.now
        let titles = model.feed(.movie).items
        try check(titles.count > 1_200 && Set(titles.map(\.id)).count == titles.count && model.feed(.movie).isComplete,
                  "complete larger traversal with no duplicated identities")
        print("Prime fixture: first \(firstSize) items in \(start.duration(to: first)); \(titles.count) items, \(pages) pages in \(start.duration(to: finished)) (includes polling)")
    }

    private static func repository(_ name: String) -> LocalLibraryRepository {
        LocalLibraryRepository(fileURL: URL(fileURLWithPath: "App/Library/Resources/\(name).json"))
    }

    private static func pager(_ source: any PrimeCatalogSource) -> PrimeCatalogPager {
        PrimeCatalogPager(source: source, provider: provider, marketplace: market)
    }

    private static func item(_ value: String, kind: PrimeMediaKind = .movie, namespace: LibraryProviderID.Namespace = .synthetic,
                             marketplace: String = "DE-demo", edition: String? = nil, name: String? = nil) throws -> PrimeCatalogItem {
        let id = PrimeContentID(provider: provider, namespace: namespace, value: LibraryID(value),
                                marketplace: LibraryID(marketplace), kind: kind, edition: edition.map(LibraryID.init))
        let title = LibraryTitle(id: id.value, kind: kind.libraryKind, title: name ?? "Fiktiver Titel \(value)",
                                 originalTitle: nil, releaseYear: 2020,
                                 edition: id.edition.map { LibraryTitle.Edition(id: $0, name: "Fassung") },
                                 synopsis: nil, durationMinutes: nil, poster: nil, providerIDs: nil, parentID: nil, number: nil,
                                 entitlement: .unknown, playbackAvailability: .unknown)
        let catalog = try LibraryCatalog(source: LibrarySource(kind: .demonstration, id: provider), titles: [title], acquisitions: [])
        return PrimeCatalogItem(id: id, title: title, catalog: catalog)
    }

    private static func page(_ items: [PrimeCatalogItem], excluded: Set<PrimeContentID> = [], next: String? = nil,
                             complete: Bool = false, version: String = "snapshot") -> PrimeCatalogPage {
        PrimeCatalogPage(offers: items.map { .init(content: $0, access: .includedWithPrime) }, confirmedExcluded: excluded,
                         next: next.map(PrimeCursor.init), snapshot: LibraryID(version), observedAt: .now, completesCatalog: complete)
    }

    private static func settle(_ model: PrimeCatalogPager, _ kind: PrimeMediaKind) async throws {
        for _ in 0..<200 {
            if model.feed(kind).phase != .loading { return }
            try await Task.sleep(for: .milliseconds(5))
        }
        throw Failure(message: "catalog request did not settle")
    }

    private static func check(_ predicate: Bool, _ message: String) throws {
        if !predicate { throw Failure(message: message) }
    }
}

private actor ScriptedSource: PrimeCatalogSource {
    enum Step: Sendable {
        case success(PrimeCatalogPage), failure(PrimePageFailure), delayed(PrimeCatalogPage)
    }

    struct Call: Sendable {
        let kind: PrimeMediaKind
        let cursor: String?
    }

    private var steps: [Step]
    private(set) var calls: [Call] = []
    private(set) var cancellations = 0

    init(_ steps: [Step]) { self.steps = steps }

    func page(for query: PrimeCatalogQuery, after cursor: PrimeCursor?, refreshing: Bool) async throws -> PrimeCatalogPage {
        calls.append(.init(kind: query.kind, cursor: cursor?.value))
        guard !steps.isEmpty else { throw PrimePageFailure.invalidPage }
        switch steps.removeFirst() {
        case let .success(page): return page
        case let .failure(error): throw error
        case let .delayed(page):
            do { try await Task.sleep(for: .seconds(2)) }
            catch { cancellations += 1 }
            return page
        }
    }
}

private final class MemoryFavorites: PrimeFavoritePreferences, @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Data?
    private var count = 0
    private var rejected = false
    var writeCount: Int { lock.withLock { count } }
    var bytes: Data? { lock.withLock { stored } }

    func read() throws -> Data? { bytes }
    func write(_ data: Data) throws {
        try lock.withLock {
            if rejected {
                rejected = false
                throw PrimeFavoriteError.writeFailed
            }
            stored = data
            count += 1
        }
    }

    func seed(_ bytes: Data?) { lock.withLock { stored = bytes } }
    func rejectWrite() { lock.withLock { rejected = true } }
}

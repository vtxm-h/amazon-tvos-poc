import Foundation

actor DemoPrimeCatalogSource: PrimeCatalogSource {
    static let provider = LibraryID("demo-video")
    static let marketplace = LibraryID("DE-demo")
    private static let pageSize = 12
    private let repository: any LibraryRepository
    private let generatedMovies: Int
    private let generatedSeries: Int
    private let simulateFailure: Bool
    private var seed: LibraryCatalog?
    private var phases: [PrimeMediaKind: Int] = [:]
    private var failedSecondPage = false

    init(repository: any LibraryRepository, generatedMovies: Int = 720,
         generatedSeries: Int = 240, simulateFailure: Bool = true) {
        self.repository = repository
        self.generatedMovies = generatedMovies
        self.generatedSeries = generatedSeries
        self.simulateFailure = simulateFailure
    }

    func page(for query: PrimeCatalogQuery, after cursor: PrimeCursor?, refreshing: Bool) async throws -> PrimeCatalogPage {
        guard query.provider == Self.provider && query.marketplace == Self.marketplace else {
            throw PrimePageFailure.invalidPage
        }
        let offset: Int
        if let cursor {
            guard let value = Int(cursor.value), value >= 0 else { throw PrimePageFailure.invalidPage }
            offset = value
        } else {
            offset = 0
        }
        let catalog: LibraryCatalog
        if let seed {
            catalog = seed
        } else {
            catalog = try await repository.load()
            seed = catalog
        }
        try Task.checkCancellation()
        if simulateFailure, query.kind == .movie, offset == Self.pageSize, !failedSecondPage {
            failedSecondPage = true
            throw PrimePageFailure.temporarilyUnavailable
        }
        if refreshing && cursor == nil {
            phases[query.kind, default: 0] += 1
        }
        let phase = phases[query.kind, default: 0]
        let absent = query.kind == .movie && phase % 2 == 1
        let curated = catalog.titles.filter {
            $0.kind == query.kind.libraryKind && (!absent || !["film-prime-kompass", "film-prime-wind"].contains($0.id.rawValue))
        }
        let generated = query.kind == .movie ? generatedMovies : generatedSeries
        let end = curated.count + generated
        guard offset <= end else { throw PrimePageFailure.invalidPage }
        let upperBound = min(offset + Self.pageSize, end)
        let offers = try (offset..<upperBound).map { index in
            let title = index < curated.count ? curated[index] : Self.generated(query.kind, index: index - curated.count + 1)
            let id = Self.identity(for: title, kind: query.kind)
            let seasons = catalog.children(of: title.id)
            let details = try LibraryCatalog(source: catalog.source, titles: [title] + seasons + seasons.flatMap {
                catalog.children(of: $0.id)
            }, acquisitions: [])
            return PrimeCatalogOffer(content: PrimeCatalogItem(id: id, title: title, catalog: details),
                                     access: Self.access(for: title.id))
        }
        let excludedID = catalog[LibraryID("film-prime-kompass")].map { Self.identity(for: $0, kind: .movie) }
        return PrimeCatalogPage(
            offers: offers, confirmedExcluded: absent && offset == 0 ? Set([excludedID].compactMap { $0 }) : [],
            next: upperBound < end ? PrimeCursor(value: String(upperBound)) : nil,
            snapshot: LibraryID("demo-\(query.kind.rawValue)-\(phase)"), observedAt: .now,
            completesCatalog: upperBound == end && !absent
        )
    }

    private static func identity(for title: LibraryTitle, kind: PrimeMediaKind) -> PrimeContentID {
        PrimeContentID(provider: provider, namespace: .synthetic,
                       value: title.providerIDs?.first.map { LibraryID($0.value) } ?? title.id,
                       marketplace: marketplace, kind: kind, edition: title.edition?.id)
    }

    private static func access(for id: LibraryID) -> PrimeOfferAccess {
        switch id.rawValue {
        case "prime-demo-rental": return .rental
        case "prime-demo-channel": return .paidChannel
        case "prime-demo-storefront": return .storefront
        case "prime-demo-purchase": return .purchase
        default: return .includedWithPrime
        }
    }

    private static func generated(_ kind: PrimeMediaKind, index: Int) -> LibraryTitle {
        let palettes: [LibraryTitle.Poster] = [.dusk, .ember, .tide, .moss, .violet, .frost]
        return LibraryTitle(
            id: LibraryID("prime-\(kind.rawValue)-\(index)"), kind: kind.libraryKind,
            title: (kind == .movie ? "Fiktiver Prime-Film" : "Fiktive Prime-Serie") + " \(index)",
            originalTitle: nil, releaseYear: 1980 + index % 45, edition: nil, synopsis: nil, durationMinutes: nil,
            poster: index % 9 == 0 ? nil : palettes[index % palettes.count], providerIDs: nil, parentID: nil, number: nil,
            entitlement: .unknown, playbackAvailability: .unknown
        )
    }
}

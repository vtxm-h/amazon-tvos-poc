import Foundation
import Combine

enum LibraryTab: String, CaseIterable, Identifiable {
    case movies, series, primeMovies, primeSeries

    var id: Self { self }

    var label: String {
        switch self {
        case .movies: return "Filme"
        case .series: return "Serien"
        case .primeMovies: return "Prime Filme"
        case .primeSeries: return "Prime Serien"
        }
    }

    var purchasedFilter: LibraryFilter? {
        switch self {
        case .movies: return .movies
        case .series: return .series
        case .primeMovies, .primeSeries: return nil
        }
    }

    var primeKind: PrimeMediaKind? {
        switch self {
        case .primeMovies: return .movie
        case .primeSeries: return .series
        case .movies, .series: return nil
        }
    }
}

enum PrimeMediaKind: String, Codable, Hashable, Sendable {
    case movie, series

    var libraryKind: LibraryTitle.Kind { self == .movie ? .movie : .series }
}

struct PrimeContentID: Codable, Hashable, Comparable, Sendable {
    let provider: LibraryID
    let namespace: LibraryProviderID.Namespace
    let value: LibraryID
    let marketplace: LibraryID
    let kind: PrimeMediaKind
    let edition: LibraryID?

    static func < (lhs: Self, rhs: Self) -> Bool {
        lhs.parts.lexicographicallyPrecedes(rhs.parts)
    }

    private var parts: [String] {
        [provider.rawValue, marketplace.rawValue, kind.rawValue, namespace.rawValue, value.rawValue, edition?.rawValue ?? ""]
    }
}

struct PrimeCatalogQuery: Equatable, Sendable {
    let provider: LibraryID
    let marketplace: LibraryID
    let kind: PrimeMediaKind

    func contains(_ id: PrimeContentID) -> Bool {
        provider == id.provider && marketplace == id.marketplace && kind == id.kind
    }
}

struct PrimeCatalogItem: Identifiable, Sendable {
    let id: PrimeContentID
    let title: LibraryTitle
    let catalog: LibraryCatalog
}

enum PrimeOfferAccess: Sendable {
    case includedWithPrime, purchase, rental, paidChannel, storefront
}

struct PrimeCatalogOffer: Sendable {
    let content: PrimeCatalogItem
    let access: PrimeOfferAccess
}

struct PrimeCursor: Hashable, Sendable {
    let value: String
}

struct PrimeCatalogPage: Sendable {
    let offers: [PrimeCatalogOffer]
    // A source may report exclusion even when the browse result is incomplete.
    let confirmedExcluded: Set<PrimeContentID>
    let next: PrimeCursor?
    let snapshot: LibraryID
    let observedAt: Date
    // Only an authoritative, exhausted traversal for this query may set this.
    let completesCatalog: Bool
}

enum PrimePageFailure: Error, Equatable, Sendable {
    case offline, temporarilyUnavailable, invalidPage
}

protocol PrimeCatalogSource: Sendable {
    func page(for query: PrimeCatalogQuery, after cursor: PrimeCursor?, refreshing: Bool) async throws -> PrimeCatalogPage
}

enum PrimeAvailability: Equatable, Sendable {
    case included, notIncluded, unknown, stale

    var label: String {
        switch self {
        case .included: return "In Prime enthalten"
        case .notIncluded: return "Derzeit nicht in Prime enthalten"
        case .unknown: return "Prime-Verfügbarkeit ungeprüft"
        case .stale: return "Prime-Verfügbarkeit nicht aktuell"
        }
    }
}

struct PrimeFeed {
    enum Phase: Equatable {
        case idle, loading, failed(PrimePageFailure)

        var hasFailure: Bool {
            if case .failed = self { return true }
            return false
        }
    }

    fileprivate struct Request: Equatable {
        let cursor: PrimeCursor?
        let refreshing: Bool
    }

    fileprivate(set) var items: [PrimeCatalogItem] = []
    fileprivate var byID: [PrimeContentID: PrimeCatalogItem] = [:]
    fileprivate var exclusions: [PrimeContentID: Date] = [:]
    fileprivate var positive: [PrimeContentID: Date] = [:]
    fileprivate var priorObservation: Set<PrimeContentID> = []
    fileprivate var hadCompleteObservation = false
    fileprivate var visited: Set<PrimeCursor> = []
    fileprivate var snapshot: LibraryID?
    fileprivate var failedRequest: Request?
    fileprivate(set) var next: PrimeCursor?
    fileprivate(set) var observedAt: Date?
    fileprivate(set) var isComplete = false
    fileprivate(set) var phase = Phase.idle

    var hasLoaded: Bool { snapshot != nil }
    var isExhausted: Bool { hasLoaded && next == nil }

    subscript(id: PrimeContentID) -> PrimeCatalogItem? { byID[id] }

    func availability(of id: PrimeContentID, in query: PrimeCatalogQuery, now: Date = .now) -> PrimeAvailability {
        guard query.contains(id) else { return .unknown }
        let isRefreshFailure = failedRequest?.cursor == nil && failedRequest != nil
        if let date = positive[id] ?? exclusions[id] ?? (isComplete ? observedAt : nil) {
            if isRefreshFailure || now.timeIntervalSince(date) > 24 * 60 * 60 { return .stale }
            return positive[id] == nil ? .notIncluded : .included
        }
        return hadCompleteObservation || priorObservation.contains(id) ? .stale : .unknown
    }

    fileprivate mutating func accept(_ page: PrimeCatalogPage, request: Request, query: PrimeCatalogQuery) throws {
        let ids = page.offers.map(\.content.id)
        let included = page.offers.filter { $0.access == .includedWithPrime }
        guard page.offers.count <= 24, page.confirmedExcluded.count <= 24,
              ids.allSatisfy(query.contains), page.confirmedExcluded.allSatisfy(query.contains),
              page.offers.allSatisfy({ $0.content.title.kind == query.kind.libraryKind }),
              Set(included.map(\.content.id)).isDisjoint(with: page.confirmedExcluded),
              !page.completesCatalog || page.next == nil else { throw PrimePageFailure.invalidPage }
        if let cursor = request.cursor {
            guard snapshot == page.snapshot, cursor != page.next,
                  page.next.map({ !visited.contains($0) }) ?? true,
                  Set(included.map(\.content.id)).isDisjoint(with: exclusions.keys),
                  page.confirmedExcluded.isDisjoint(with: positive.keys) else { throw PrimePageFailure.invalidPage }
            visited.insert(cursor)
        } else {
            hadCompleteObservation = hadCompleteObservation || isComplete
            priorObservation.formUnion(positive.keys)
            priorObservation.formUnion(exclusions.keys)
            items.removeAll()
            byID.removeAll()
            exclusions.removeAll()
            positive.removeAll()
            visited.removeAll()
        }
        for offer in included {
            let item = offer.content
            if byID[item.id] == nil { items.append(item); byID[item.id] = item }
            positive[item.id] = page.observedAt
        }
        for id in page.confirmedExcluded { exclusions[id] = page.observedAt }
        snapshot = page.snapshot
        observedAt = request.cursor == nil ? page.observedAt : min(observedAt ?? page.observedAt, page.observedAt)
        next = page.next
        isComplete = page.completesCatalog
        failedRequest = nil
        phase = .idle
    }
}

@MainActor
final class PrimeCatalogPager: ObservableObject {
    private let source: any PrimeCatalogSource
    private let provider: LibraryID
    private let marketplace: LibraryID
    @Published private var feeds: [PrimeMediaKind: PrimeFeed] = [:]
    private var activeKind: PrimeMediaKind?
    private var request: Task<Void, Never>?
    private var ticket = 0
    @Published private(set) var pageRevision = 0

    init(source: any PrimeCatalogSource, provider: LibraryID, marketplace: LibraryID) {
        self.source = source
        self.provider = provider
        self.marketplace = marketplace
    }

    func query(_ kind: PrimeMediaKind) -> PrimeCatalogQuery {
        PrimeCatalogQuery(provider: provider, marketplace: marketplace, kind: kind)
    }

    func feed(_ kind: PrimeMediaKind) -> PrimeFeed { feeds[kind] ?? PrimeFeed() }

    func select(_ kind: PrimeMediaKind?) {
        guard activeKind != kind else { return }
        if let activeKind, feed(activeKind).phase == .loading {
            feeds[activeKind, default: PrimeFeed()].phase = .idle
        }
        ticket += 1
        request?.cancel()
        request = nil
        activeKind = kind
        if let kind, !feed(kind).hasLoaded, feed(kind).failedRequest == nil {
            start(kind, .init(cursor: nil, refreshing: false))
        }
    }

    func loadNext(_ kind: PrimeMediaKind) {
        let current = feed(kind)
        guard current.failedRequest == nil, let cursor = current.next else { return }
        start(kind, .init(cursor: cursor, refreshing: false))
    }

    func refresh(_ kind: PrimeMediaKind) {
        start(kind, .init(cursor: nil, refreshing: true))
    }

    func retry(_ kind: PrimeMediaKind) {
        guard let failed = feed(kind).failedRequest else { return }
        start(kind, failed)
    }

    private func start(_ kind: PrimeMediaKind, _ action: PrimeFeed.Request) {
        guard activeKind == kind, request == nil else { return }
        ticket += 1
        let expectedTicket = ticket
        let query = query(kind)
        feeds[kind, default: PrimeFeed()].phase = .loading
        request = Task { [weak self, source] in
            do {
                let page = try await source.page(for: query, after: action.cursor, refreshing: action.refreshing)
                guard let self, !Task.isCancelled, self.ticket == expectedTicket else { return }
                try self.feeds[kind, default: PrimeFeed()].accept(page, request: action, query: query)
                self.pageRevision += 1
                self.request = nil
            } catch {
                guard let self, !Task.isCancelled, self.ticket == expectedTicket else { return }
                self.feeds[kind, default: PrimeFeed()].failedRequest = action
                self.feeds[kind, default: PrimeFeed()].phase = .failed(error as? PrimePageFailure ?? .temporarilyUnavailable)
                self.request = nil
            }
        }
    }
}

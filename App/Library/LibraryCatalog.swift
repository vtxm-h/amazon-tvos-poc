import Foundation

struct LibraryID: Codable, Hashable, Comparable, Sendable {
    let rawValue: String

    init(_ rawValue: String) { self.rawValue = rawValue }

    init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        let value = try container.decode(String.self)
        guard Self.isIdentifier(value) else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Invalid local identifier")
        }
        self.init(value)
    }

    static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }

    static func isIdentifier(_ value: String) -> Bool {
        (1...128).contains(value.utf8.count) && value.utf8.allSatisfy {
            (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || [45, 46, 95].contains($0)
        }
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
}

struct LibrarySource: Decodable, Equatable, Sendable {
    enum Kind: String, Decodable, Sendable {
        case demonstration, localImport
    }

    let kind: Kind
    let id: LibraryID
}

struct LibraryProviderID: Decodable, Hashable, Sendable {
    enum Namespace: String, Codable, Sendable {
        case synthetic, asin, gti
    }

    let namespace: Namespace
    let value: String
    let marketplace: String
}

struct LibraryTitle: Decodable, Identifiable, Sendable {
    enum Kind: String, Decodable, Hashable, Sendable {
        case movie, series, season, episode
    }

    enum Poster: String, Codable, Sendable {
        case dusk, ember, tide, moss, violet, frost
    }

    enum Entitlement: String, Decodable, Sendable {
        case unknown, confirmed, denied
    }

    enum PlaybackAvailability: String, Decodable, Sendable {
        case unknown, unavailable
    }

    struct Edition: Decodable, Hashable, Sendable {
        let id: LibraryID
        let name: String
    }

    let id: LibraryID
    let kind: Kind
    let title: String
    let originalTitle: String?
    let releaseYear: Int?
    let edition: Edition?
    let synopsis: String?
    let durationMinutes: Int?
    let poster: Poster?
    let providerIDs: [LibraryProviderID]?
    let parentID: LibraryID?
    let number: Int?
    let entitlement: Entitlement
    let playbackAvailability: PlaybackAvailability
    var primeVideoURL: URL?
}

struct LibraryAcquisition: Decodable, Sendable {
    enum Kind: String, Decodable, Sendable {
        case purchase
    }

    let id: LibraryID
    let titleID: LibraryID
    let kind: Kind
    let date: String?
}

struct LibraryPlaybackSelection: Equatable, Sendable {
    enum Media: Equatable, Sendable {
        case movie
        case episode(seriesID: LibraryID, seasonID: LibraryID)
    }

    let titleID: LibraryID
    let media: Media
    let editionID: LibraryID?
    let providerIDs: [LibraryProviderID]
    let source: LibrarySource
}

struct PrimeVideoTitleLink: Equatable, Sendable {
    let webURL: URL
    let appURL: URL?

    init?(_ url: URL) {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.scheme?.lowercased() == "https",
              parts.user == nil, parts.password == nil, parts.port == nil else { return nil }

        if parts.host?.lowercased() == "app.primevideo.com" {
            let identifiers = parts.queryItems?.filter { $0.name == "gti" } ?? []
            guard parts.percentEncodedPath == "/detail", identifiers.count == 1,
                  let id = identifiers[0].value, let app = Self.applicationURL(for: id),
                  let web = Self.shareURL(for: id) else { return nil }
            webURL = web
            appURL = app
            return
        }

        guard parts.host?.lowercased() == "www.primevideo.com" else { return nil }
        let segments = parts.percentEncodedPath.split(separator: "/")
        let detailPaths: [[Substring]] = [["detail"], ["region", "eu", "detail"], ["-", "de", "detail"]]
        guard let prefix = detailPaths.first(where: { segments.starts(with: $0) }),
              (1...2).contains(segments.count - prefix.count), let id = segments.last,
              id.range(of: #"^[A-Za-z0-9][A-Za-z0-9.-]{9,127}$"#, options: .regularExpression) != nil,
              let web = URL(string: "https://www.primevideo.com/\((prefix + [id]).joined(separator: "/"))") else { return nil }
        webURL = web
        appURL = Self.applicationURL(for: String(id))
    }

    private static func shareURL(for id: String) -> URL? {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "app.primevideo.com"
        components.path = "/detail"
        components.queryItems = [URLQueryItem(name: "gti", value: id)]
        return components.url
    }

    private static func applicationURL(for id: String) -> URL? {
        let options: String.CompareOptions = [.regularExpression, .caseInsensitive]
        let parameter: String
        if id.range(of: #"^amzn1\.dv\.gti\.[a-f0-9]{8}-(?:[a-f0-9]{4}-){3}[a-f0-9]{12}$"#, options: options) != nil {
            parameter = "gti"
        } else if id.range(of: #"^[A-Z0-9]{10}$"#, options: options) != nil {
            parameter = "asin"
        } else {
            return nil
        }
        var components = URLComponents()
        components.scheme = "aiv"
        components.host = "aiv"
        components.path = "/detail"
        components.queryItems = [URLQueryItem(name: parameter, value: id)]
        return components.url
    }
}

enum LibraryFilter: String, CaseIterable, Identifiable {
    case all, movies, series

    var id: Self { self }
}

enum LibrarySort: String, CaseIterable, Identifiable {
    case title, year, acquired

    var id: Self { self }
}

struct LibraryCatalog: Sendable {
    let source: LibrarySource
    let titles: [LibraryTitle]
    private let titlesByID: [LibraryID: LibraryTitle]
    private let childrenByID: [LibraryID: [LibraryTitle]]
    private let purchasesByTitle: [LibraryID: [LibraryAcquisition]]
    private let latestAcquisition: [LibraryID: String]

    init(source: LibrarySource, titles: [LibraryTitle], acquisitions: [LibraryAcquisition]) throws {
        self.source = source
        self.titles = titles

        var byID: [LibraryID: LibraryTitle] = [:]
        for title in titles {
            try Self.validateMetadata(title, source: source)
            guard byID.updateValue(title, forKey: title.id) == nil else {
                throw LibraryLoadError.duplicateTitle
            }
        }
        titlesByID = byID

        var children: [LibraryID: [LibraryTitle]] = [:]
        var installments: Set<Installment> = []
        for title in titles {
            let parentKind: LibraryTitle.Kind
            switch title.kind {
            case .movie, .series:
                guard title.parentID == nil, title.number == nil else { throw LibraryLoadError.invalidRelationship }
                continue
            case .season: parentKind = .series
            case .episode: parentKind = .season
            }
            guard let parentID = title.parentID, byID[parentID]?.kind == parentKind,
                  let number = title.number, (0...9_999).contains(number) else {
                throw LibraryLoadError.invalidRelationship
            }
            guard installments.insert(Installment(parentID: parentID, number: number, editionID: title.edition?.id)).inserted else {
                throw LibraryLoadError.duplicateInstallment
            }
            children[parentID, default: []].append(title)
        }
        childrenByID = children.mapValues { titles in
            titles.sorted { ($0.number ?? 0, $0.id) < ($1.number ?? 0, $1.id) }
        }

        var acquisitionIDs: Set<LibraryID> = []
        var purchases: [LibraryID: [LibraryAcquisition]] = [:]
        var latest: [LibraryID: String] = [:]
        for acquisition in acquisitions {
            guard acquisitionIDs.insert(acquisition.id).inserted else { throw LibraryLoadError.duplicateAcquisition }
            guard let item = byID[acquisition.titleID] else { throw LibraryLoadError.invalidAcquisition }
            purchases[item.id, default: []].append(acquisition)

            if let date = acquisition.date {
                guard Self.isCalendarDate(date) else { throw LibraryLoadError.invalidAcquisition }
                latest[item.id] = max(latest[item.id] ?? date, date)
                // Roll up explicitly recorded dates only for presentation sorting.
                // Purchase, entitlement and playback status remain on the original records.
                let seriesID = item.kind == .episode
                    ? item.parentID.flatMap { byID[$0]?.parentID }
                    : item.kind == .season ? item.parentID : nil
                if let seriesID {
                    latest[seriesID] = max(latest[seriesID] ?? date, date)
                }
            }
        }
        purchasesByTitle = purchases.mapValues { purchases in
            purchases.sorted { first, second in
                if first.date != second.date { return (first.date ?? "") > (second.date ?? "") }
                return first.id < second.id
            }
        }
        latestAcquisition = latest
    }

    subscript(id: LibraryID) -> LibraryTitle? { titlesByID[id] }

    func children(of id: LibraryID) -> [LibraryTitle] { childrenByID[id] ?? [] }

    func purchases(for id: LibraryID) -> [LibraryAcquisition] { purchasesByTitle[id] ?? [] }

    func browse(filter: LibraryFilter, sort: LibrarySort, purchasedOnly: Bool = false) -> [LibraryTitle] {
        let locale = Locale(identifier: "de_DE")
        return titles.filter { title in
            if purchasedOnly && !hasPurchaseEvidence(for: title) { return false }
            switch filter {
            case .all: return title.kind == .movie || title.kind == .series
            case .movies: return title.kind == .movie
            case .series: return title.kind == .series
            }
        }.sorted { first, second in
            if sort == .year, first.releaseYear != second.releaseYear {
                return (first.releaseYear ?? 0) > (second.releaseYear ?? 0)
            }
            let firstDate = latestAcquisition[first.id]
            let secondDate = latestAcquisition[second.id]
            if sort == .acquired, firstDate != secondDate {
                return (firstDate ?? "") > (secondDate ?? "")
            }
            let comparison = first.title.compare(
                second.title, options: [.caseInsensitive, .diacriticInsensitive, .numeric], locale: locale
            )
            return comparison == .orderedSame ? first.id < second.id : comparison == .orderedAscending
        }
    }

    private func hasPurchaseEvidence(for title: LibraryTitle) -> Bool {
        if !purchases(for: title.id).isEmpty { return true }
        guard title.kind == .series else { return false }
        return children(of: title.id).contains { season in
            !purchases(for: season.id).isEmpty || children(of: season.id).contains { !purchases(for: $0.id).isEmpty }
        }
    }

    func primeVideoLink(for id: LibraryID) -> PrimeVideoTitleLink? {
        guard source.kind == .localImport,
              let title = titlesByID[id], title.kind == .movie || title.kind == .episode,
              let url = title.primeVideoURL else { return nil }
        return PrimeVideoTitleLink(url)
    }

    func playbackSelection(for id: LibraryID) -> LibraryPlaybackSelection? {
        guard let title = titlesByID[id] else { return nil }
        let media: LibraryPlaybackSelection.Media
        switch title.kind {
        case .movie: media = .movie
        case .episode:
            guard let seasonID = title.parentID, let seriesID = titlesByID[seasonID]?.parentID else { return nil }
            media = .episode(seriesID: seriesID, seasonID: seasonID)
        case .season, .series: return nil
        }
        return LibraryPlaybackSelection(
            titleID: id, media: media, editionID: title.edition?.id,
            providerIDs: title.providerIDs ?? [], source: source
        )
    }

    private struct Installment: Hashable {
        let parentID: LibraryID
        let number: Int
        let editionID: LibraryID?
    }

    private static func validateMetadata(_ title: LibraryTitle, source: LibrarySource) throws {
        let identifiers = title.providerIDs ?? []
        guard !title.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              title.releaseYear.map({ (1800...2200).contains($0) }) ?? true,
              title.durationMinutes.map({ (1...10_000).contains($0) }) ?? true,
              title.edition.map({ !$0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) ?? true,
              Set(identifiers).count == identifiers.count,
              identifiers.allSatisfy({ identifier in
                  LibraryID.isIdentifier(identifier.value) && LibraryID.isIdentifier(identifier.marketplace)
                      && (source.kind != .demonstration || identifier.namespace == .synthetic)
              }),
              source.kind != .demonstration || title.entitlement == .unknown else {
            throw LibraryLoadError.invalidMetadata
        }
    }

    private static func isCalendarDate(_ value: String) -> Bool {
        let digits = Array(value.utf8)
        guard digits.count == 10, digits[4] == 45, digits[7] == 45,
              digits.indices.allSatisfy({ $0 == 4 || $0 == 7 || (48...57).contains(digits[$0]) }) else { return false }
        let parts = value.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3, parts[0] > 0 else { return false }
        let date = DateComponents(year: parts[0], month: parts[1], day: parts[2])
        return date.isValidDate(in: Calendar(identifier: .gregorian))
    }
}

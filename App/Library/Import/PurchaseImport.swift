import Foundation

enum PurchaseImportError: Error, Equatable {
    case inputUnavailable, inputTooLarge, malformedDocument, unsupportedVersion
    case tooManyRecords, unknownField, invalidRecord, invalidDate, invalidIdentifiers, inconsistentMedia
    case wrongScope, stalePreview, invalidAssociation, storageLimit, storageUnavailable, damagedStorage
    case workingCopyMissing, migrationFailed, storageConflict
}

struct PurchaseSource: Codable, Hashable, Sendable {
    enum Kind: String, Codable, Sendable { case demonstration, localFile }

    let kind: Kind
    let id: LibraryID
}

struct PurchaseRecordID: Codable, Hashable, Sendable {
    let source: PurchaseSource
    let recordID: LibraryID
}

struct SourcePurchase: Codable, Equatable, Sendable {
    enum Acquisition: String, Codable, Sendable { case purchase, rental, subscription, unknown }
    enum Status: String, Codable, Sendable { case completed, refunded, cancelled, pending, unknown }

    let id: LibraryID
    let title: String
    let originalTitle: String?
    let kind: LibraryTitle.Kind?
    let year: Int?
    let edition: String?
    let providerIDs: [LibraryProviderID]?
    let marketplace: String?
    let acquisitionDate: String?
    let referenceID: LibraryID?
    let seriesTitle: String?
    let seasonNumber: Int?
    let episodeNumber: Int?
    let acquisition: Acquisition
    let status: Status?

    func validate(for source: PurchaseSource) throws {
        guard Self.validText(title),
              [originalTitle, edition, seriesTitle].compactMap({ $0 }).allSatisfy(Self.validText),
              year.map({ (1800...2200).contains($0) }) ?? true else { throw PurchaseImportError.invalidRecord }
        if let acquisitionDate, !LibraryCatalog.isCalendarDate(acquisitionDate) {
            throw PurchaseImportError.invalidDate
        }
        let ids = providerIDs ?? []
        guard marketplace.map(LibraryID.isIdentifier) ?? true, ids.count <= 16, Set(ids).count == ids.count,
              ids.allSatisfy({
                  LibraryID.isIdentifier($0.value) && LibraryID.isIdentifier($0.marketplace)
                      && (marketplace == nil || marketplace == $0.marketplace)
                      && (source.kind != .demonstration || $0.namespace == .synthetic)
              }) else { throw PurchaseImportError.invalidIdentifiers }
        guard [seasonNumber, episodeNumber].compactMap({ $0 }).allSatisfy({ (0...9_999).contains($0) }),
              (kind != .movie && kind != .series) || (seasonNumber == nil && episodeNumber == nil && seriesTitle == nil),
              kind != .season || episodeNumber == nil else { throw PurchaseImportError.inconsistentMedia }
    }

    private static func validText(_ value: String) -> Bool {
        value.utf8.count <= 512 && !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && value.unicodeScalars.allSatisfy { !CharacterSet.controlCharacters.contains($0) }
    }

    // These are sets of reported identities. Ordering does not create a source revision.
    func hasSameEvidence(as other: Self) -> Bool {
        if self == other { return true }
        guard Set(providerIDs ?? []) == Set(other.providerIDs ?? []) else { return false }
        return id == other.id && title == other.title && originalTitle == other.originalTitle && kind == other.kind
            && year == other.year && edition == other.edition && marketplace == other.marketplace
            && acquisitionDate == other.acquisitionDate && referenceID == other.referenceID && seriesTitle == other.seriesTitle
            && seasonNumber == other.seasonNumber && episodeNumber == other.episodeNumber && acquisition == other.acquisition
            && status == other.status
    }
}

struct PurchaseImportBatch: Sendable {
    let source: PurchaseSource
    let batchID: LibraryID
    let rows: [Result<SourcePurchase, PurchaseImportError>]

    private struct Key: CodingKey {
        let stringValue: String
        var intValue: Int? { nil }
        init(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { return nil }
    }

    static let maximumInputBytes = 512 * 1024

    static func decode(_ data: Data) throws -> Self {
        guard data.count <= maximumInputBytes else { throw PurchaseImportError.inputTooLarge }
        do {
            let decoded = try JSONDecoder().decode(Input.self, from: data)
            return Self(source: decoded.source, batchID: decoded.batchID, rows: decoded.rows)
        } catch let error as PurchaseImportError {
            throw error
        } catch {
            throw PurchaseImportError.malformedDocument
        }
    }

    private static func checked(_ decoder: any Decoder, keys: Set<String>) throws -> KeyedDecodingContainer<Key> {
        let container = try decoder.container(keyedBy: Key.self)
        guard container.allKeys.allSatisfy({ keys.contains($0.stringValue) }) else { throw PurchaseImportError.unknownField }
        return container
    }

    private struct Input: Decodable {
        let source: PurchaseSource
        let batchID: LibraryID
        let rows: [Result<SourcePurchase, PurchaseImportError>]

        init(from decoder: any Decoder) throws {
            let header = try decoder.container(keyedBy: Key.self)
            guard try header.decode(Int.self, forKey: Key(stringValue: "schemaVersion")) == 1 else {
                throw PurchaseImportError.unsupportedVersion
            }
            let input = try checked(decoder, keys: ["schemaVersion", "source", "batchID", "records"])
            let sourceDecoder = try input.superDecoder(forKey: Key(stringValue: "source"))
            _ = try checked(sourceDecoder, keys: ["kind", "id"])
            source = try PurchaseSource(from: sourceDecoder)
            batchID = try input.decode(LibraryID.self, forKey: Key(stringValue: "batchID"))
            var records = try input.nestedUnkeyedContainer(forKey: Key(stringValue: "records"))
            guard let count = records.count, count <= 1_000 else { throw PurchaseImportError.tooManyRecords }
            var decoded: [Result<SourcePurchase, PurchaseImportError>] = []
            while !records.isAtEnd {
                let row = try records.superDecoder()
                do {
                    let values = try checked(row, keys: [
                        "id", "title", "originalTitle", "kind", "year", "edition", "providerIDs", "marketplace",
                        "acquisitionDate", "referenceID", "seriesTitle", "seasonNumber", "episodeNumber", "acquisition", "status"
                    ])
                    let idsKey = Key(stringValue: "providerIDs")
                    if values.contains(idsKey), try !values.decodeNil(forKey: idsKey) {
                        var identifiers = try values.nestedUnkeyedContainer(forKey: idsKey)
                        guard let count = identifiers.count, count <= 16 else { throw PurchaseImportError.invalidIdentifiers }
                        while !identifiers.isAtEnd {
                            _ = try checked(identifiers.superDecoder(), keys: ["namespace", "value", "marketplace"])
                        }
                    }
                    let record = try SourcePurchase(from: row)
                    try record.validate(for: source)
                    decoded.append(.success(record))
                } catch let error as PurchaseImportError {
                    decoded.append(.failure(error))
                } catch {
                    decoded.append(.failure(.invalidRecord))
                }
            }
            rows = decoded
        }
    }
}

struct PurchaseCandidate: Identifiable, Equatable, Sendable {
    enum Basis: String, Sendable { case providerID, title }
    let id: LibraryID
    let basis: Basis
}

struct PurchaseMatcher: Sendable {
    private struct Entry: Sendable {
        let title: LibraryTitle
        let names: Set<String>
        let editions: Set<String>
        let providerIDs: Set<LibraryProviderID>
        let markets: Set<String>
        let seriesNames: Set<String>
        let season: Int?
    }

    private let entries: [Entry]

    init(catalog: LibraryCatalog) {
        entries = catalog.titles.map { title in
            let parent = title.parentID.flatMap { catalog[$0] }
            let series = title.kind == .episode ? parent?.parentID.flatMap { catalog[$0] } : parent
            let providerIDs = Set(title.providerIDs ?? [])
            return Entry(
                title: title, names: Self.names(title.title, title.originalTitle),
                editions: Self.names(title.edition?.id.rawValue, title.edition?.name),
                providerIDs: providerIDs, markets: Set(providerIDs.map(\.marketplace)),
                seriesNames: Self.names(series?.title, series?.originalTitle),
                season: title.kind == .season ? title.number : parent?.number
            )
        }
    }

    func candidates(for record: SourcePurchase) -> [PurchaseCandidate] {
        let names = Self.names(record.title, record.originalTitle)
        let edition = record.edition.map(Self.normalized)
        let series = record.seriesTitle.map(Self.normalized)
        let ids = Set(record.providerIDs ?? [])
        let markets = record.marketplace.map { Set([$0]) } ?? Set(ids.map(\.marketplace))
        return entries.compactMap { entry in
            let strong = !ids.isDisjoint(with: entry.providerIDs)
            let namesMatch = !names.isDisjoint(with: entry.names)
            let seasonBySeries = entry.title.kind == .season && record.seasonNumber != nil
                && !names.isDisjoint(with: entry.seriesNames)
            guard strong || namesMatch || seasonBySeries else { return nil }
            if let kind = record.kind, kind != entry.title.kind { return nil }
            if let year = record.year, let targetYear = entry.title.releaseYear, year != targetYear { return nil }
            if let season = record.seasonNumber, season != entry.season { return nil }
            if let episode = record.episodeNumber, entry.title.kind != .episode || episode != entry.title.number { return nil }
            if let series, !entry.seriesNames.contains(series) { return nil }
            if let edition, !entry.editions.isEmpty, !entry.editions.contains(edition) { return nil }
            if !markets.isEmpty, !entry.markets.isEmpty, markets.isDisjoint(with: entry.markets) { return nil }
            if !strong, ids.contains(where: { source in
                entry.providerIDs.contains { $0.namespace == source.namespace && $0.marketplace == source.marketplace }
            }) { return nil }
            return PurchaseCandidate(id: entry.title.id, basis: strong ? .providerID : .title)
        }.sorted {
            if $0.basis != $1.basis { return $0.basis == .providerID }
            return $0.id < $1.id
        }
    }

    private static func names(_ first: String?, _ second: String?) -> Set<String> {
        Set([first, second].compactMap { $0.map(normalized) }.filter { !$0.isEmpty })
    }

    private static func normalized(_ value: String) -> String {
        value.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "de_DE"))
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }.joined(separator: " ")
    }
}

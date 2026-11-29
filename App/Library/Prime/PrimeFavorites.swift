import CoreFoundation
import Foundation

struct PrimeFavorite: Codable, Equatable, Identifiable, Sendable {
    let id: PrimeContentID
    let title: String
    let year: Int?
    let poster: LibraryTitle.Poster?
    let editionName: String?

    init(item: PrimeCatalogItem) {
        id = item.id
        title = item.title.title
        year = item.title.releaseYear
        poster = item.title.poster
        editionName = item.title.edition?.name
    }

    var valid: Bool {
        !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && title.utf8.count <= 320
            && (year.map { (1800...2200).contains($0) } ?? true)
            && (editionName.map { !$0.isEmpty && $0.utf8.count <= 120 && id.edition != nil } ?? true)
    }

    func displayItem() -> PrimeCatalogItem? {
        let edition = id.edition.flatMap { editionID in editionName.map { LibraryTitle.Edition(id: editionID, name: $0) } }
        let metadata = LibraryTitle(
            id: id.value, kind: id.kind.libraryKind, title: title, originalTitle: nil, releaseYear: year, edition: edition,
            synopsis: nil, durationMinutes: nil, poster: poster, providerIDs: nil, parentID: nil, number: nil,
            entitlement: .unknown, playbackAvailability: .unknown
        )
        let source = LibrarySource(kind: .demonstration, id: id.provider)
        guard let catalog = try? LibraryCatalog(source: source, titles: [metadata], acquisitions: []) else { return nil }
        return PrimeCatalogItem(id: id, title: metadata, catalog: catalog)
    }
}

enum PrimeFavoriteError: Error, Equatable, Sendable {
    case unsupportedVersion, malformed, limitReached, writeFailed
}

protocol PrimeFavoritePreferences: Sendable {
    func read() throws -> Data?
    func write(_ data: Data) throws
}

struct AppPrimeFavoritePreferences: PrimeFavoritePreferences {
    private var key: CFString { "primeFavorites.bookmarks" as CFString }

    func read() throws -> Data? {
        guard let value = CFPreferencesCopyAppValue(key, kCFPreferencesCurrentApplication) else { return nil }
        guard let data = value as? Data else { throw PrimeFavoriteError.malformed }
        return data
    }

    func write(_ data: Data) throws {
        let previous = try read()
        let app = kCFPreferencesCurrentApplication
        CFPreferencesSetAppValue(key, data as CFData, app)
        guard CFPreferencesAppSynchronize(app), (try? read()) == data else {
            CFPreferencesSetAppValue(key, previous as CFData?, app)
            _ = CFPreferencesAppSynchronize(app)
            throw PrimeFavoriteError.writeFailed
        }
    }
}

actor PrimeFavoritesStore {
    private struct Document: Codable {
        let version: Int
        let bookmarks: [PrimeFavorite]
    }

    static let maximumCount = 150
    static let maximumBytes = 48 * 1024
    private let preferences: any PrimeFavoritePreferences

    init(preferences: any PrimeFavoritePreferences = AppPrimeFavoritePreferences()) {
        self.preferences = preferences
    }

    func load() throws -> [PrimeFavorite] {
        guard let bytes = try preferences.read() else { return [] }
        guard bytes.count <= Self.maximumBytes else { throw PrimeFavoriteError.malformed }
        struct Header: Decodable { let version: Int }
        let decoder = JSONDecoder()
        guard let header = try? decoder.decode(Header.self, from: bytes) else { throw PrimeFavoriteError.malformed }
        guard header.version == 1 else { throw PrimeFavoriteError.unsupportedVersion }
        guard let doc = try? decoder.decode(Document.self, from: bytes), doc.bookmarks.count <= Self.maximumCount,
              doc.bookmarks.allSatisfy(\.valid) else { throw PrimeFavoriteError.malformed }
        var seen: Set<PrimeContentID> = []
        return doc.bookmarks.filter { seen.insert($0.id).inserted }.sorted { $0.id < $1.id }
    }

    func set(_ bookmark: PrimeFavorite, enabled: Bool) throws -> [PrimeFavorite] {
        let before = try load()
        var next = before.filter { $0.id != bookmark.id }
        if enabled {
            guard bookmark.valid else { throw PrimeFavoriteError.malformed }
            next.append(bookmark)
        }
        return try save(next, replacing: before)
    }

    func updateKnown(_ observations: [PrimeFavorite]) throws -> [PrimeFavorite] {
        let before = try load()
        let updates = Dictionary(observations.filter(\.valid).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return try save(before.map { updates[$0.id] ?? $0 }, replacing: before)
    }

    private func save(_ next: [PrimeFavorite], replacing before: [PrimeFavorite]) throws -> [PrimeFavorite] {
        let sorted = next.sorted { $0.id < $1.id }
        guard sorted != before else { return before }
        guard sorted.count <= Self.maximumCount else { throw PrimeFavoriteError.limitReached }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let bytes = try encoder.encode(Document(version: 1, bookmarks: sorted))
        guard bytes.count <= Self.maximumBytes else { throw PrimeFavoriteError.limitReached }
        try preferences.write(bytes)
        return sorted
    }
}

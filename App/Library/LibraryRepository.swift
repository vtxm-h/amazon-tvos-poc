import Foundation

enum LibraryLoadError: Error, Equatable {
    case fileUnavailable
    case malformedJSON
    case unsupportedVersion
    case invalidMetadata
    case duplicateTitle
    case invalidRelationship
    case duplicateInstallment
    case duplicateAcquisition
    case invalidAcquisition
}

protocol LibraryRepository: Sendable {
    func load() async throws -> LibraryCatalog
}

struct PagedPurchaseLibraryRepository: LibraryRepository {
    enum Failure: Error, Equatable {
        case incompleteResult
        case invalidContinuation
    }

    struct Page: Sendable {
        enum Continuation: Sendable {
            case next(String)
            case complete
            case incomplete
        }

        let titles: [LibraryTitle]
        let purchases: [LibraryAcquisition]
        let continuation: Continuation
    }

    let source: LibrarySource
    // The supplier binds the whole traversal to one authorized account and marketplace.
    let loadPage: @Sendable (String?) async throws -> Page

    func load() async throws -> LibraryCatalog {
        var cursor: String?
        var visited: Set<String> = []
        var titles: [LibraryID: LibraryTitle] = [:]
        var purchases: [LibraryID: LibraryAcquisition] = [:]

        for _ in 0..<1_000 {
            try Task.checkCancellation()
            let page = try await loadPage(cursor)
            try Task.checkCancellation()

            for title in page.titles {
                if let previous = titles[title.id], previous != title { throw LibraryLoadError.duplicateTitle }
                titles[title.id] = title
            }
            for purchase in page.purchases {
                if let previous = purchases[purchase.id], previous != purchase { throw LibraryLoadError.duplicateAcquisition }
                purchases[purchase.id] = purchase
            }

            switch page.continuation {
            case let .next(next):
                guard !next.isEmpty, visited.insert(next).inserted else { throw Failure.invalidContinuation }
                cursor = next
            case .complete:
                return try LibraryCatalog(
                    source: source,
                    titles: titles.values.sorted { $0.id < $1.id },
                    acquisitions: purchases.values.sorted { $0.id < $1.id }
                )
            case .incomplete:
                throw Failure.incompleteResult
            }
        }
        throw Failure.incompleteResult
    }
}

struct LocalLibraryRepository: LibraryRepository {
    let fileURL: URL?

    func load() async throws -> LibraryCatalog {
        try Task.checkCancellation()
        guard let fileURL, fileURL.isFileURL, fileURL.host == nil || fileURL.host == "" else {
            throw LibraryLoadError.fileUnavailable
        }
        guard let data = try? Data(contentsOf: fileURL) else { throw LibraryLoadError.fileUnavailable }
        try Task.checkCancellation()
        return try Self.decode(data)
    }

    static func decode(_ data: Data) throws -> LibraryCatalog {
        let document: Document
        do {
            document = try JSONDecoder().decode(Document.self, from: data)
        } catch let error as LibraryLoadError {
            throw error
        } catch {
            throw LibraryLoadError.malformedJSON
        }
        return try LibraryCatalog(source: document.source, titles: document.titles, acquisitions: document.acquisitions)
    }

    private struct Document: Decodable {
        let source: LibrarySource
        let titles: [LibraryTitle]
        let acquisitions: [LibraryAcquisition]

        private enum CodingKeys: String, CodingKey {
            case schemaVersion, source, titles, acquisitions
        }

        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            guard try container.decode(Int.self, forKey: .schemaVersion) == 1 else {
                throw LibraryLoadError.unsupportedVersion
            }
            source = try container.decode(LibrarySource.self, forKey: .source)
            titles = try container.decode([LibraryTitle].self, forKey: .titles)
            acquisitions = try container.decode([LibraryAcquisition].self, forKey: .acquisitions)
        }
    }
}

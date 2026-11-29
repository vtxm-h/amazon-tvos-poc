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

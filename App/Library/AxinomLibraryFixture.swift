import Foundation

#if DEBUG || os(macOS)
/// Two bundled demonstration titles exercise the library's real selection and player.
struct AxinomLibraryFixture: LibraryRepository {
    static var isEnabled: Bool {
        if Bundle.main.bundleIdentifier == "org.playbacklab.AxinomLibraryTest" { return true }
        #if targetEnvironment(simulator)
        return ProcessInfo.processInfo.arguments.contains("--ui-test-library-axinom")
        #else
        return false
        #endif
    }
    static let protectedTitle = LibraryID("film-gezeiten")
    static let secondTitle = LibraryID("film-archiv-kino")
    let repository: LocalLibraryRepository

    func load() async throws -> LibraryCatalog {
        let catalog = try await repository.load()
        guard catalog.source.kind == .demonstration,
              let protected = catalog[Self.protectedTitle],
              let second = catalog[Self.secondTitle] else { throw LibraryLoadError.invalidMetadata }
        let titles = [protected, second]
        return try LibraryCatalog(source: catalog.source, titles: titles,
                                  acquisitions: titles.flatMap { catalog.purchases(for: $0.id) })
    }

    @MainActor
    static func playbackSession() -> TitlePlaybackSession<LibraryPlaybackSelection> {
        TitlePlaybackSession { request in
            let selection = request.title
            guard selection.source.kind == .demonstration, selection.media == .movie else {
                throw PlaybackInputError.mismatchedContext
            }
            let variant: AxinomTestContext
            switch (selection.titleID, selection.editionID) {
            case (protectedTitle, nil): variant = .fairPlay
            case (secondTitle, LibraryID("kino")):
                #if targetEnvironment(simulator)
                variant = .clear
                #else
                variant = .fairPlayTransportStream
                #endif
            default: throw PlaybackInputError.mismatchedContext
            }
            return .init(request: request, context: try await variant.playbackContext())
        }
    }
}
#endif

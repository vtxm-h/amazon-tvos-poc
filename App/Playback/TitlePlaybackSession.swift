import Foundation

@MainActor
final class TitlePlaybackSession<Title: Equatable & Sendable> {
    struct Request: Equatable, Sendable {
        let id: UUID
        let title: Title
    }

    // The source binds its authorized result to this request before handing it to the player.
    struct IssuedContext: Sendable {
        let request: Request
        let context: PlaybackContext
    }

    struct Provider: PlaybackContextProvider {
        fileprivate let session: TitlePlaybackSession
        fileprivate let request: Request

        func playbackContext() async throws -> PlaybackContext {
            try await session.context(for: request)
        }

        @MainActor
        func close() {
            if session.active == request { session.close() }
        }
    }

    private struct ScopedLicense: LicenseTransport {
        let session: TitlePlaybackSession
        let request: Request
        let transport: any LicenseTransport

        func license(for spc: Data, contentIdentifier: Data) async throws -> LicenseResponse {
            try await session.whileCurrent(request) {
                try await transport.license(for: spc, contentIdentifier: contentIdentifier)
            }
        }
    }

    let accepts: @Sendable (Title) -> Bool
    private let acquire: @Sendable (Request) async throws -> IssuedContext
    private var active: Request?
    private var didRequestContext = false

    init(accepts: @escaping @Sendable (Title) -> Bool = { _ in true },
         acquire: @escaping @Sendable (Request) async throws -> IssuedContext) {
        self.accepts = accepts
        self.acquire = acquire
    }

    func select(_ title: Title) -> Provider {
        let request = Request(id: UUID(), title: title)
        active = request
        didRequestContext = false
        return Provider(session: self, request: request)
    }

    func close() {
        active = nil
    }

    private func context(for request: Request) async throws -> PlaybackContext {
        try checkCurrent(request)
        guard accepts(request.title) else { throw PlaybackInputError.mismatchedContext }
        guard !didRequestContext else { throw PlaybackInputError.contextAlreadyRequested }
        didRequestContext = true
        let issued = try await whileCurrent(request) { [acquire] in try await acquire(request) }
        guard issued.request == request else { throw PlaybackInputError.mismatchedContext }

        let context = issued.context
        guard let fairPlay = context.fairPlay else { return context }
        return PlaybackContext(
            manifestURL: context.manifestURL,
            fairPlay: FairPlayConfiguration(
                certificate: fairPlay.certificate,
                contentIdentifier: fairPlay.contentIdentifier,
                licenseTransport: ScopedLicense(session: self, request: request, transport: fairPlay.licenseTransport)
            ),
            probeManifestBeforePlayback: context.probeManifestBeforePlayback,
            validateForPlayback: {
                try await self.whileCurrent(request) {
                    if let validate = context.validateForPlayback { try await validate() }
                }
            }
        )
    }

    private func whileCurrent<Value: Sendable>(
        _ request: Request, operation: @Sendable () async throws -> Value
    ) async throws -> Value {
        try checkCurrent(request)
        let result: Result<Value, any Error>
        do {
            result = .success(try await operation())
        } catch {
            result = .failure(error)
        }
        try checkCurrent(request)
        return try result.get()
    }

    private func checkCurrent(_ request: Request) throws {
        try Task.checkCancellation()
        guard active == request else { throw CancellationError() }
    }
}

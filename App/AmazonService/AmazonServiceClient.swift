import Foundation

struct AmazonMarket: Equatable, Sendable {
    static let germany = Self(id: LibraryID("DE"), locale: "de-DE")
    static let provider = LibraryID("amazon-prime-video")

    let id: LibraryID
    let locale: String
}

enum AmazonServiceError: Error, Equatable, Sendable {
    case credentialStorage, sessionExpired, authorizationRejected
    case serviceUnavailable, invalidResponse, noPlaybackIdentifier
}

enum AmazonAccountStatus: Equatable, Sendable {
    case signedOut
    case authenticating(LWAConsentPrompt?)
    case accountAuthenticated
    case authorizingService
    case serviceAuthorized
    case sessionExpired
    case authorizationRejected
    case failed(AmazonServiceError)

    var busy: Bool {
        switch self {
        case .authenticating, .authorizingService: return true
        default: return false
        }
    }
}

// Implemented by an approved Prime Video integration. Session tokens and any
// service-specific registration stay inside that integration.
protocol AuthorizedPrimeVideoSession: Sendable {
    var customerID: String { get }
    var market: AmazonMarket { get }
    var profileID: String? { get }
    var expiresAt: Date { get }

    func purchases(after cursor: String?) async throws -> PagedPurchaseLibraryRepository.Page
    func catalog(for query: PrimeCatalogQuery, after cursor: PrimeCursor?, refreshing: Bool) async throws -> PrimeCatalogPage
    func details(for id: PrimeContentID) async throws -> PrimeCatalogItem
    func playback(for selection: AmazonPlaybackSelection) async throws -> AmazonIssuedVOD
}

actor AmazonServiceClient: LibraryRepository, PrimeCatalogSource {
    // The Prime grant has its own authorization contract. The profile bearer
    // stays in LoginWithAmazon and is never passed to this integration.
    typealias OpenPrimeSession = @Sendable (String, AmazonMarket) async throws -> any AuthorizedPrimeVideoSession

    let market: AmazonMarket
    nonisolated let canSignIn: Bool
    private let clientID: String?
    private let login: LoginWithAmazon
    private let credentials: AmazonCredentialStore?
    private let openPrimeSession: OpenPrimeSession?
    private var account: LWAAccountSession?
    private var prime: (id: UUID, session: any AuthorizedPrimeVideoSession)?
    private var operation = UUID()
    private var expiryTask: Task<Void, Never>?
    private var observers: [UUID: AsyncStream<AmazonAccountStatus>.Continuation] = [:]
    private(set) var status = AmazonAccountStatus.signedOut

    init(clientID: String?, market: AmazonMarket = .germany, login: LoginWithAmazon = .live(),
         credentials: AmazonCredentialStore? = nil, openPrimeSession: OpenPrimeSession? = nil) {
        let ownClientID = clientID.flatMap { LoginWithAmazon.validClientID($0) ? $0 : nil }
        self.market = market
        self.clientID = ownClientID
        self.login = login
        self.credentials = credentials ?? ownClientID.map(AmazonCredentialStore.keychain)
        self.openPrimeSession = openPrimeSession
        canSignIn = ownClientID != nil
    }

    func observations() -> AsyncStream<AmazonAccountStatus> {
        let id = UUID()
        let (stream, continuation) = AsyncStream.makeStream(of: AmazonAccountStatus.self, bufferingPolicy: .bufferingNewest(1))
        observers[id] = continuation
        continuation.onTermination = { [weak self] _ in
            Task { await self?.removeObserver(id) }
        }
        continuation.yield(status)
        return stream
    }

    private func removeObserver(_ id: UUID) { observers.removeValue(forKey: id) }

    private func update(_ status: AmazonAccountStatus) {
        self.status = status
        for observer in observers.values { observer.yield(status) }
    }

    func signIn() async {
        guard !status.busy, prime == nil, let clientID else { return }
        let id = beginAuthentication()
        do {
            let session = try await login.signIn(clientID: clientID, continuePolling: { [weak self] in
                guard let self else { throw CancellationError() }
                try await self.checkOperation(id)
            }) { [weak self] prompt in
                guard let self else { throw CancellationError() }
                try await self.publish(prompt, for: id)
            }
            try await activate(session, operation: id)
        } catch { authenticationFailed(error, operation: id) }
    }

    func restore() async {
        guard !status.busy, prime == nil, let clientID else { return }
        if let account, account.expiresAt > .now {
            await connect(account, operation: operation)
            return
        }
        let token: String?
        do { token = try credentials?.read() }
        catch { update(.failed(.credentialStorage)); return }
        guard let token else { return }

        let id = beginAuthentication()
        do {
            let session = try await login.refresh(clientID: clientID, refreshToken: token)
            try await activate(session, operation: id)
        } catch { authenticationFailed(error, operation: id) }
    }

    func signOut() {
        invalidate()
        account = nil
        do {
            try credentials?.remove()
            update(.signedOut)
        } catch { update(.failed(.credentialStorage)) }
    }

    private func invalidate() {
        operation = UUID()
        expiryTask?.cancel()
        expiryTask = nil
        prime = nil
    }

    private func beginAuthentication() -> UUID {
        invalidate()
        account = nil
        update(.authenticating(nil))
        return operation
    }

    private func publish(_ prompt: LWAConsentPrompt, for id: UUID) throws {
        try checkOperation(id)
        update(.authenticating(prompt))
    }

    private func checkOperation(_ id: UUID) throws {
        try Task.checkCancellation()
        guard operation == id else { throw CancellationError() }
    }

    private func activate(_ session: LWAAccountSession, operation id: UUID) async throws {
        try checkOperation(id)
        if let token = session.refreshToken { try credentials?.save(token) }
        else { try credentials?.remove() }
        account = session
        await connect(session, operation: id)
    }

    private func connect(_ account: LWAAccountSession, operation id: UUID) async {
        update(.accountAuthenticated)
        scheduleExpiry(account.expiresAt, operation: id)
        guard let openPrimeSession else { return }
        update(.authorizingService)
        do {
            let session = try await openPrimeSession(account.customerID, market)
            try checkOperation(id)
            guard session.expiresAt > .now else { throw AmazonServiceError.sessionExpired }
            guard session.customerID == account.customerID, session.market == market, session.profileID != "" else {
                throw AmazonServiceError.invalidResponse
            }
            prime = (UUID(), session)
            update(.serviceAuthorized)
            scheduleExpiry(session.expiresAt, operation: id)
        } catch {
            guard operation == id else { return }
            switch error {
            case is CancellationError: update(.accountAuthenticated)
            case AmazonServiceError.sessionExpired: update(.sessionExpired)
            case AmazonServiceError.authorizationRejected: update(.authorizationRejected)
            case AmazonServiceError.invalidResponse: update(.failed(.invalidResponse))
            default: update(.failed(.serviceUnavailable))
            }
        }
    }

    private func authenticationFailed(_ error: any Error, operation id: UUID) {
        guard operation == id else { return }
        switch error {
        case is CancellationError: update(.signedOut)
        case LWAResult.accessDenied, LWAResult.unauthorizedClient, LWAResult.invalidClient, LWAResult.invalidScope:
            update(.authorizationRejected)
        case LWAResult.invalidGrant, LWAResult.invalidToken, LWAResult.expiredToken:
            do {
                try credentials?.remove()
                update(.sessionExpired)
            } catch { update(.failed(.credentialStorage)) }
        case LWAResult.grantExpired, LWAResult.accessTokenExpired: update(.sessionExpired)
        case AmazonServiceError.credentialStorage: update(.failed(.credentialStorage))
        case LWAResult.malformedResponse: update(.failed(.invalidResponse))
        default: update(.failed(.serviceUnavailable))
        }
    }

    private func scheduleExpiry(_ date: Date, operation id: UUID) {
        expiryTask?.cancel()
        expiryTask = Task { [weak self] in
            do {
                try await Task.sleep(for: .seconds(max(0, date.timeIntervalSinceNow)))
                await self?.expire(operation: id)
            } catch {}
        }
    }

    private func expire(operation id: UUID) {
        guard operation == id else { return }
        if let prime, prime.session.expiresAt > .now { return }
        self.prime = nil
        if let account, account.expiresAt <= .now { self.account = nil }
        if !status.busy { update(.sessionExpired) }
    }

    private func activePrime() throws -> (id: UUID, session: any AuthorizedPrimeVideoSession) {
        guard let prime else { throw AmazonServiceError.serviceUnavailable }
        try checkPrime(prime.id)
        return prime
    }

    private func checkPrime(_ id: UUID) throws {
        try Task.checkCancellation()
        guard let prime, prime.id == id else { throw CancellationError() }
        guard prime.session.expiresAt > .now else {
            expire(operation: operation)
            throw AmazonServiceError.sessionExpired
        }
    }

    private func perform<Value: Sendable>(_ id: UUID, _ work: @Sendable () async throws -> Value) async throws -> Value {
        try checkPrime(id)
        let response: Value
        do {
            response = try await work()
        } catch {
            try checkPrime(id)
            switch error {
            case AmazonServiceError.authorizationRejected, AmazonServiceError.sessionExpired:
                prime = nil
                expiryTask?.cancel()
                update((error as? AmazonServiceError) == .sessionExpired ? .sessionExpired : .authorizationRejected)
            default: break
            }
            throw error
        }
        try checkPrime(id)
        return response
    }

    func load() async throws -> LibraryCatalog {
        let (id, session) = try activePrime()
        let repo = PagedPurchaseLibraryRepository(
            source: LibrarySource(kind: .amazonService, id: LibraryID("amazon-\(market.id.rawValue)"))
        ) { cursor in
            try await self.perform(id) { try await session.purchases(after: cursor) }
        }
        let catalog = try await repo.load()
        try checkPrime(id)
        return catalog
    }

    func page(for query: PrimeCatalogQuery, after cursor: PrimeCursor?, refreshing: Bool) async throws -> PrimeCatalogPage {
        guard query.provider == AmazonMarket.provider, query.marketplace == market.id else {
            throw PrimePageFailure.invalidPage
        }
        let (id, session) = try activePrime()
        let page = try await perform(id) { try await session.catalog(for: query, after: cursor, refreshing: refreshing) }
        guard page.offers.allSatisfy({ query.contains($0.content.id) && validCatalogItem($0.content) }),
              page.confirmedExcluded.allSatisfy(query.contains) else { throw PrimePageFailure.invalidPage }
        return page
    }

    func details(for content: PrimeContentID) async throws -> PrimeCatalogItem {
        guard content.provider == AmazonMarket.provider, content.marketplace == market.id else {
            throw AmazonServiceError.invalidResponse
        }
        let (id, session) = try activePrime()
        let details = try await perform(id) { try await session.details(for: content) }
        guard details.id == content, validCatalogItem(details) else { throw AmazonServiceError.invalidResponse }
        return details
    }

    private func validCatalogItem(_ item: PrimeCatalogItem) -> Bool {
        item.catalog.source.kind == .amazonService && item.catalog[item.title.id] == item.title
            && item.title.kind == item.id.kind.libraryKind && item.id.namespace != .synthetic
            && item.title.edition?.id == item.id.edition
            && item.title.providerIDs?.contains(where: {
                $0.namespace == item.id.namespace && $0.value == item.id.value.rawValue
                    && $0.marketplace == market.id.rawValue
            }) == true
    }

    struct PurchasedFeatureSelection: Sendable {
        let selection: LibraryPlaybackSelection
        fileprivate let sessionID: UUID
    }

    func bindPurchasedFeature(_ selection: LibraryPlaybackSelection) throws -> PurchasedFeatureSelection {
        let (id, _) = try activePrime()
        guard selection.source.kind == .amazonService, selection.media == .movie else {
            throw AmazonServiceError.noPlaybackIdentifier
        }
        return PurchasedFeatureSelection(selection: selection, sessionID: id)
    }

    @MainActor
    func purchasedPlaybackSessions(for feature: PurchasedFeatureSelection) -> TitlePlaybackSession<LibraryPlaybackSelection> {
        TitlePlaybackSession(accepts: { $0 == feature.selection }) { [self] request in
            let context = try await playbackContext(for: feature)
            return .init(request: request, context: context)
        }
    }

    func playbackContext(for title: LibraryPlaybackSelection) async throws -> PlaybackContext {
        try await playbackContext(for: title, allowsPrimeOffers: true, boundSession: nil)
    }

    func playbackContext(for feature: PurchasedFeatureSelection) async throws -> PlaybackContext {
        try await playbackContext(for: feature.selection, allowsPrimeOffers: false, boundSession: feature.sessionID)
    }

    private func playbackContext(
        for title: LibraryPlaybackSelection, allowsPrimeOffers: Bool, boundSession: UUID?
    ) async throws -> PlaybackContext {
        do {
            let (id, session) = try activePrime()
            if let boundSession, id != boundSession { throw CancellationError() }
            guard title.source.kind == .amazonService else { throw AmazonServiceError.noPlaybackIdentifier }
            let candidates = title.providerIDs.filter { $0.marketplace == market.id.rawValue }
            let gtis = Set(candidates.filter { $0.namespace == .gti }.map(\.value))
            let asins = Set(candidates.filter { $0.namespace == .asin }.map(\.value))
            let identifier: AmazonTitleIdentifier
            if gtis.count == 1, let value = gtis.first {
                identifier = .gti(value)
            } else if gtis.isEmpty, asins.count == 1, let value = asins.first {
                identifier = .asin(value)
            } else { throw AmazonServiceError.noPlaybackIdentifier }

            let select = AmazonPlaybackSelection(title: identifier, marketplaceID: market.id.rawValue,
                                                 profileID: session.profileID)
            let context = try await AmazonPlaybackContextProvider(
                selection: select, allowsPrimeOffers: allowsPrimeOffers
            ) { choice in
                try await self.perform(id) {
                    let issued = try await session.playback(for: choice)
                    guard let expiry = issued.expiresAt, expiry > .now else { throw AmazonContextError.expired }
                    return issued
                }
            }.playbackContext()
            try checkPrime(id)
            guard let fairPlay = context.fairPlay else { throw AmazonServiceError.invalidResponse }
            return PlaybackContext(
                manifestURL: context.manifestURL,
                fairPlay: FairPlayConfiguration(
                    certificate: fairPlay.certificate, contentIdentifier: fairPlay.contentIdentifier,
                    licenseTransport: SessionLicense(client: self, id: id, underlying: fairPlay.licenseTransport)
                ),
                probeManifestBeforePlayback: context.probeManifestBeforePlayback,
                validateForPlayback: {
                    try await self.perform(id) {
                        if let validate = context.validateForPlayback { try await validate() }
                    }
                }
            )
        } catch AmazonServiceError.serviceUnavailable {
            throw PlaybackPreparationError(stage: .amazonAccount, cause: AmazonContextError.authorizationRequired)
        } catch AmazonServiceError.sessionExpired {
            throw PlaybackPreparationError(stage: .amazonAccount, cause: AmazonContextError.authorizationRequired)
        } catch AmazonServiceError.noPlaybackIdentifier {
            throw PlaybackPreparationError(stage: .context, cause: AmazonContextError.selectionMismatch)
        }
    }

    private struct SessionLicense: LicenseTransport {
        let client: AmazonServiceClient
        let id: UUID
        let underlying: any LicenseTransport

        func license(for spc: Data, contentIdentifier: Data) async throws -> LicenseResponse {
            try await client.perform(id) { try await underlying.license(for: spc, contentIdentifier: contentIdentifier) }
        }
    }
}

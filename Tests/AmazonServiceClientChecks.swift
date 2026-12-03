import Foundation

enum AmazonServiceClientChecks {
    static func run() async throws {
        try await restoreAccountWithoutServiceGrant()
        try await invalidRefreshExpires()
        try await cancelNativeSignIn()
        try await onlyAnAuthorizedBoundSessionLoads()
        try await libraryDetailAndPlaybackShareSession()
        try await purchasedFeatureStaysBoundToTitleSessionAndIdentifier()
        print("PASS 6 integrierte Amazon-Client-Prüfungen mit isolierten Testdaten")
    }

    private static let clientID = "fixture-own-client"
    private static let accountID = "fixture-account"
    private static let oldRefresh = "fixture-old"
    private static let newRefresh = "fixture-rotated"

    private static func restoreAccountWithoutServiceGrant() async throws {
        let wire = FixtureLogin(allowRefresh: true)
        let store = CredentialFixture(oldRefresh)
        let client = AmazonServiceClient(clientID: clientID, login: login(wire), credentials: store.clientStore)
        await client.restore()
        guard await client.status == .accountAuthenticated, store.read() == newRefresh,
              await wire.calls == [.token, .profile] else { throw Failure(code: 1) }
        do {
            _ = try await client.load()
            throw Failure(code: 2)
        } catch AmazonServiceError.serviceUnavailable {}
        await client.signOut()
        guard await client.status == .signedOut, store.read() == nil else { throw Failure(code: 3) }
    }

    private static func invalidRefreshExpires() async throws {
        let wire = FixtureLogin(allowRefresh: false)
        let store = CredentialFixture(oldRefresh)
        let client = AmazonServiceClient(clientID: clientID, login: login(wire), credentials: store.clientStore)
        await client.restore()
        guard await client.status == .sessionExpired, store.read() == nil,
              await wire.calls == [.token] else { throw Failure(code: 4) }
    }

    private static func cancelNativeSignIn() async throws {
        let wire = FixtureLogin(allowRefresh: true)
        let store = CredentialFixture(nil)
        let client = AmazonServiceClient(clientID: clientID, login: login(wire), credentials: store.clientStore)
        let states = await client.observations()
        let login = Task { await client.signIn() }
        var receivedPrompt = false
        for await state in states {
            if case let .authenticating(.some(prompt)) = state {
                receivedPrompt = prompt.verificationURI.host == "www.amazon.de"
                await client.signOut()
                break
            }
            if case .failed = state { break }
            if state == .sessionExpired { break }
        }
        await login.value
        guard receivedPrompt, store.read() == nil, await client.status == .signedOut,
              await wire.calls == [.grant] else { throw Failure(code: 21) }
    }

    private static func onlyAnAuthorizedBoundSessionLoads() async throws {
        for rejected in [true, false] {
            let client = AmazonServiceClient(clientID: clientID, login: login(FixtureLogin(allowRefresh: true)),
                                             credentials: CredentialFixture(oldRefresh).clientStore) { _, market in
                if rejected { throw AmazonServiceError.authorizationRejected }
                return FixturePrime(customerID: "different-account", market: market)
            }
            await client.restore()
            let expected: AmazonAccountStatus = rejected ? .authorizationRejected : .failed(.invalidResponse)
            guard await client.status == expected else { throw Failure(code: 5) }
            do {
                _ = try await client.load()
                throw Failure(code: 6)
            } catch AmazonServiceError.serviceUnavailable {}
        }
    }

    private static func libraryDetailAndPlaybackShareSession() async throws {
        let prime = FixturePrime(customerID: accountID, market: .germany)
        let client = AmazonServiceClient(clientID: clientID, login: login(FixtureLogin(allowRefresh: true)),
                                         credentials: CredentialFixture(oldRefresh).clientStore) { account, market in
            guard account == accountID, market == .germany else { throw Failure(code: 7) }
            return prime
        }
        await client.restore()
        guard await client.status == .serviceAuthorized else { throw Failure(code: 8) }

        let library = try await client.load()
        let first = LibraryID("a")
        let second = LibraryID("b")
        guard await prime.calls == ["purchases:start", "purchases:next"],
              library.titles.map(\.id) == [first, second],
              library.purchases(for: first).count == 1,
              let selectedA = library.playbackSelection(for: first),
              let selectedB = library.playbackSelection(for: second) else { throw Failure(code: 9) }

        let query = PrimeCatalogQuery(provider: AmazonMarket.provider, marketplace: AmazonMarket.germany.id, kind: .movie)
        let page = try await client.page(for: query, after: nil, refreshing: false)
        guard let id = page.offers.first?.content.id, page.completesCatalog,
              case .includedWithPrime = page.offers.first?.access else { throw Failure(code: 10) }
        let details = try await client.details(for: id)
        guard details.id == id, details.title.id == second else { throw Failure(code: 11) }

        let contextA = try await client.playbackContext(for: selectedA)
        let contextB = try await client.playbackContext(for: selectedB)
        guard contextA.manifestURL != contextB.manifestURL,
              let fairPlay = contextB.fairPlay,
              await prime.calls.suffix(4) == ["catalog", "details", "playback:a", "playback:b"]
        else { throw Failure(code: 12) }
        let license = fairPlay.licenseTransport
        let identifier = try fairPlay.contentIdentifier("skd://fixture-key-b:opaque")
        do {
            _ = try await license.license(for: Data([1]), contentIdentifier: Data([2]))
            throw Failure(code: 21)
        } catch let error as PlaybackInputError where error.errorCode == PlaybackInputError.invalidKeyIdentifier.errorCode {}

        let response = try await license.license(for: Data([1]), contentIdentifier: identifier)
        guard response.httpStatus == 200 else { throw Failure(code: 13) }

        await client.signOut()
        do {
            try await contextB.validateForPlayback?()
            throw Failure(code: 22)
        } catch is CancellationError {}
        do {
            _ = try await license.license(for: Data([1]), contentIdentifier: identifier)
            throw Failure(code: 14)
        } catch is CancellationError {}
        guard await prime.calls.filter({ $0 == "license" }).count == 1 else { throw Failure(code: 15) }
    }

    @MainActor
    private static func purchasedFeatureStaysBoundToTitleSessionAndIdentifier() async throws {
        let prime = FixturePrime(customerID: accountID, market: .germany)
        let store = CredentialFixture(oldRefresh)
        let client = AmazonServiceClient(clientID: clientID, login: login(FixtureLogin(allowRefresh: true)),
                                         credentials: store.clientStore) { _, _ in prime }
        await client.restore()
        let library = try await client.load()
        // A is the synthetic purchase under test; B is a different Prime offer.
        guard let purchased = library.playbackSelection(for: LibraryID("a")),
              let other = library.playbackSelection(for: LibraryID("b")) else { throw Failure(code: 23) }
        let feature = try await client.bindPurchasedFeature(purchased)
        let sessions = client.purchasedPlaybackSessions(for: feature)
        guard sessions.accepts(purchased), !sessions.accepts(other) else { throw Failure(code: 24) }
        do {
            _ = try await sessions.select(other).playbackContext()
            throw Failure(code: 25)
        } catch let error as PlaybackInputError where error.errorCode == PlaybackInputError.mismatchedContext.errorCode {}
        guard await prime.calls == ["purchases:start", "purchases:next"] else { throw Failure(code: 26) }

        let context = try await sessions.select(purchased).playbackContext()
        let otherContext = try await client.playbackContext(for: other)
        guard let fairPlay = context.fairPlay, let otherFairPlay = otherContext.fairPlay,
              let validate = context.validateForPlayback else { throw Failure(code: 27) }
        try await validate()
        let identifier = try fairPlay.contentIdentifier("skd://fixture-key-a:opaque")
        let otherIdentifier = try otherFairPlay.contentIdentifier("skd://fixture-key-b:opaque")
        do {
            _ = try await fairPlay.licenseTransport.license(for: Data([1]), contentIdentifier: otherIdentifier)
            throw Failure(code: 28)
        } catch let error as PlaybackInputError where error.errorCode == PlaybackInputError.invalidKeyIdentifier.errorCode {}
        _ = try await fairPlay.licenseTransport.license(for: Data([1]), contentIdentifier: identifier)
        guard await prime.calls.filter({ $0 == "license" }).count == 1 else { throw Failure(code: 29) }

        let otherFeature = try await client.bindPurchasedFeature(other)
        do {
            _ = try await client.playbackContext(for: otherFeature)
            throw Failure(code: 30)
        } catch let error as PlaybackPreparationError {
            guard error.cause as? AmazonContextError == .purchaseNotConfirmed else { throw error }
        }

        await client.signOut()
        try store.clientStore.save(oldRefresh)
        await client.restore()
        guard await client.status == .serviceAuthorized else { throw Failure(code: 31) }
        let calls = await prime.calls
        do {
            _ = try await client.playbackContext(for: feature)
            throw Failure(code: 32)
        } catch is CancellationError {}
        do {
            try await validate()
            throw Failure(code: 33)
        } catch is CancellationError {}
        do {
            _ = try await fairPlay.licenseTransport.license(for: Data([1]), contentIdentifier: identifier)
            throw Failure(code: 34)
        } catch is CancellationError {}
        guard await prime.calls == calls else { throw Failure(code: 35) }
    }

    private static func login(_ wire: FixtureLogin) -> LoginWithAmazon {
        LoginWithAmazon(send: { request in try await wire.send(request) }, report: { _ in })
    }

    private actor FixtureLogin {
        enum Call: Equatable { case grant, token, profile }
        let allowRefresh: Bool
        private(set) var calls: [Call] = []
        init(allowRefresh: Bool) { self.allowRefresh = allowRefresh }

        func send(_ request: URLRequest) throws -> (Data, Int) {
            guard request.url?.host == "api.amazon.com", request.url?.query == nil else { throw Failure(code: 16) }
            switch request.url?.path {
            case "/auth/o2/create/codepair":
                calls.append(.grant)
                return (Data(#"{"verification_uri":"https://www.amazon.de/code","user_code":"TEST","device_code":"test","expires_in":10,"interval":1}"#.utf8), 200)
            case "/auth/o2/token":
                calls.append(.token)
                guard request.httpMethod == "POST", let data = request.httpBody, let form = String(data: data, encoding: .utf8),
                      form.contains("grant_type=refresh_token"), form.contains("client_id=\(clientID)"),
                      form.contains("refresh_token=\(oldRefresh)") else { throw Failure(code: 17) }
                if !allowRefresh { return (Data(#"{"error":"invalid_grant"}"#.utf8), 400) }
                return (Data(#"{"access_token":"fixture-access","refresh_token":"fixture-rotated","token_type":"bearer","expires_in":3600}"#.utf8), 200)
            case "/user/profile":
                calls.append(.profile)
                guard request.value(forHTTPHeaderField: "Authorization") == "Bearer fixture-access" else { throw Failure(code: 18) }
                return (Data(#"{"user_id":"fixture-account"}"#.utf8), 200)
            default:
                throw Failure(code: 19)
            }
        }
    }

    private final class CredentialFixture: @unchecked Sendable {
        private let lock = NSLock()
        private var value: String?
        init(_ value: String?) { self.value = value }
        func read() -> String? { lock.withLock { value } }

        var clientStore: AmazonCredentialStore {
            AmazonCredentialStore(read: { self.read() },
                                  save: { next in self.lock.withLock { self.value = next } },
                                  remove: { self.lock.withLock { self.value = nil } })
        }
    }

    private actor FixturePrime: AuthorizedPrimeVideoSession {
        let customerID: String
        let market: AmazonMarket
        let profileID: String? = "fixture-profile"
        let expiresAt = Date.now.addingTimeInterval(60)
        private(set) var calls: [String] = []

        init(customerID: String, market: AmazonMarket) {
            self.customerID = customerID
            self.market = market
        }

        func purchases(after cursor: String?) async throws -> PagedPurchaseLibraryRepository.Page {
            calls.append("purchases:" + (cursor ?? "start"))
            let a = title("a")
            let b = title("b")
            let aPurchase = LibraryAcquisition(id: LibraryID("order-a"), titleID: a.id, kind: .purchase, date: nil)
            return .init(titles: cursor == nil ? [a] : [a, b], purchases: [aPurchase],
                         continuation: cursor == nil ? .next("next") : .complete)
        }

        func catalog(for query: PrimeCatalogQuery, after cursor: PrimeCursor?, refreshing: Bool) async throws -> PrimeCatalogPage {
            calls.append("catalog")
            let item = try catalogItem()
            return .init(offers: [.init(content: item, access: .includedWithPrime)], confirmedExcluded: [], next: nil,
                         snapshot: LibraryID("fixture"), observedAt: .now, completesCatalog: true)
        }

        func details(for id: PrimeContentID) async throws -> PrimeCatalogItem {
            calls.append("details")
            return try catalogItem()
        }

        func playback(for selection: AmazonPlaybackSelection) async throws -> AmazonIssuedVOD {
            guard case let .gti(value) = selection.title, selection.marketplaceID == market.id.rawValue,
                  selection.profileID == profileID else { throw Failure(code: 20) }
            calls.append("playback:" + value)
            return .init(selection: selection, entitlement: value == "a" ? .purchased : .includedWithPrime,
                         isFeature: true, expiresAt: expiresAt,
                         resources: try AmazonContextChecks.fixture(manifest: "https://example.invalid/\(value).m3u8",
                                                                    key: "skd://fixture-key-\(value):opaque"),
                         contentIdentifier: { Data($0.utf8) }, licenseTransport: TestLicense(owner: self))
        }

        private func title(_ value: String) -> LibraryTitle {
            LibraryTitle(id: LibraryID(value), kind: .movie, title: value, originalTitle: nil,
                         releaseYear: nil, edition: nil, synopsis: nil, durationMinutes: nil, poster: nil,
                         providerIDs: [.init(namespace: .gti, value: value, marketplace: market.id.rawValue)],
                         parentID: nil, number: nil, entitlement: .confirmed, playbackAvailability: .unknown)
        }

        private func catalogItem() throws -> PrimeCatalogItem {
            let item = title("b")
            let id = PrimeContentID(provider: AmazonMarket.provider, namespace: .gti, value: item.id,
                                    marketplace: market.id, kind: .movie, edition: nil)
            let catalog = try LibraryCatalog(source: .init(kind: .amazonService, id: LibraryID("fixture")),
                                             titles: [item], acquisitions: [])
            return PrimeCatalogItem(id: id, title: item, catalog: catalog)
        }

        private func didRequestLicense() { calls.append("license") }

        private struct TestLicense: LicenseTransport {
            let owner: FixturePrime
            func license(for spc: Data, contentIdentifier: Data) async throws -> LicenseResponse {
                await owner.didRequestLicense()
                return LicenseResponse(ckc: Data([3]), httpStatus: 200)
            }
        }
    }

    private struct Failure: CustomNSError {
        let code: Int
        var errorCode: Int { code }
    }
}

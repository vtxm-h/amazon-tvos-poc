import Foundation

enum PrimeDeviceClientChecks {
    private struct Failure: Error { let message: String }
    private static let startup = #"{"territoryConfig":{"avMarketplace":"A1PA6795UKMFR9"}}"#
    private static let renewed = #"{"access_token":"renewed-access","refresh_token":"rotated-refresh","expires_in":3600}"#
    private static let library = #"{"resource":{"collectionItemList":[{"id":"fixture-movie","title":"Synthetic movie","contentType":"MOVIE"}],"paginationModel":null}}"#
    private static let detail = #"{"resource":{"title":"Synthetic movie","catalogId":"fixture-movie","synopsis":"Deutsche Testbeschreibung","releaseDate":1577836800000,"runtimeSeconds":7200}}"#
    private static let playback = #"{"playbackUrls":{"defaultUrlSetId":"fixture","urlSets":{"fixture":{"urls":{"manifest":{"url":"https://media.example.invalid/fixture.mpd?signature=synthetic"}}}}}}"#

    static func run() async throws {
        try await emptyStore()
        try await expiredSessionRestoresAndPersistsRotation()
        try await rejectedBearerRetriesWithRenewedSession()
        try await refreshAfterLogoutCannotRestoreSession()
        try await libraryAfterLogoutCannotReturnAccountData()
        try await startupFailurePreservesRegistration()
        try await cancellingCallerEndsOTPWait()
        try await detailsReuseRegisteredSessionAndCache()
        try await refreshedCatalogKeepsOffersWithTheirGTI(overlapping: false)
        try await refreshedCatalogKeepsOffersWithTheirGTI(overlapping: true)
        try await detailsAfterLogoutCannotReturnAccountData()
        try await playbackProbeUsesSessionAndRenewsRejectedBearer()
        try await playbackProbeAfterLogoutCannotReturnResources()
        try await trailerContextUsesSessionAndRejectsLateResult()
        try await spcDiagnosticCannotReturnAfterLogout()
        print("PASS 15 native Prime-Sitzungsprüfungen mit isolierten Antworten")
    }

    private static func session(expired: Bool = false) -> PrimeDeviceSession {
        PrimeDeviceSession(accessToken: "fixture-access", refreshToken: "fixture-refresh",
            deviceID: String(repeating: "a", count: 32), expiresAt: Date().addingTimeInterval(expired ? -60 : 3600),
            marketplace: PrimeDeviceProfile.marketplaceDE, signinDomain: "amazon.de")
    }

    private static func emptyStore() async throws {
        let memory = Memory(nil)
        let wire = Wire([])
        let client = makeClient(memory, wire)
        await client.restore()
        let status = await client.status
        let requests = await wire.requests
        try require(status == .signedOut && requests.isEmpty, "empty store starts signed out without network")
    }

    private static func expiredSessionRestoresAndPersistsRotation() async throws {
        let original = session(expired: true)
        let memory = Memory(original)
        let wire = Wire([Reply(200, renewed), Reply(200, startup), Reply(200, library)])
        let client = makeClient(memory, wire)
        await client.restore()
        let status = await client.status
        let catalog = try await client.load()
        let requests = await wire.requests
        let saved = memory.value
        try require(status == .signedIn && catalog.titles.count == 1, "restore and purchase load")
        try require(saved?.refreshToken == "rotated-refresh" && saved?.deviceID == original.deviceID,
                    "refresh rotation persists with original device")
        try require(requests.count == 3 && requests[0].url?.path == "/auth/token", "expired session refreshes once")
        try require(requests[1].value(forHTTPHeaderField: "Authorization") == "Bearer renewed-access"
                    && requests[2].value(forHTTPHeaderField: "Authorization") == "Bearer renewed-access", "renewed bearer used")
        await client.signOut()
        let final = await client.status
        try require(memory.value == nil && final == .signedOut, "logout removes registered credentials")
    }

    private static func rejectedBearerRetriesWithRenewedSession() async throws {
        let memory = Memory(session())
        let wire = Wire([Reply(200, startup), Reply(401, "{}"), Reply(200, renewed), Reply(200, library)])
        let client = makeClient(memory, wire)
        await client.restore()
        let catalog = try await client.load()
        let requests = await wire.requests
        try require(catalog.titles.count == 1 && requests.count == 4, "401 refreshes and retries once")
        try require(requests[1].url == requests[3].url, "retry retains exact pagination request")
        try require(requests[1].value(forHTTPHeaderField: "Authorization") == "Bearer fixture-access"
                    && requests[3].value(forHTTPHeaderField: "Authorization") == "Bearer renewed-access", "retry uses new bearer")
    }

    private static func refreshAfterLogoutCannotRestoreSession() async throws {
        let pause = Pause()
        let memory = Memory(session(expired: true))
        let wire = Wire([Reply(200, renewed, pause: pause)])
        let client = makeClient(memory, wire)
        let restore = Task { await client.restore() }
        await pause.waitUntilEntered()
        await client.signOut()
        await pause.release()
        await restore.value
        let status = await client.status
        let requests = await wire.requests
        try require(status == .signedOut && memory.value == nil, "late refresh cannot resurrect logged-out account")
        try require(requests.count == 1, "logout prevents follow-up startup")
    }

    private static func libraryAfterLogoutCannotReturnAccountData() async throws {
        let pause = Pause()
        let memory = Memory(session())
        let wire = Wire([Reply(200, startup), Reply(200, library, pause: pause)])
        let client = makeClient(memory, wire)
        await client.restore()
        let load = Task { try await client.load() }
        await pause.waitUntilEntered()
        await client.signOut()
        await pause.release()
        do {
            _ = try await load.value
            throw Failure(message: "late account data was returned after logout")
        } catch is CancellationError {}
        try require(memory.value == nil, "late library response cannot persist session")
    }

    private static func startupFailurePreservesRegistration() async throws {
        let original = session()
        let memory = Memory(original)
        let wire = Wire([Reply(503, "{}"), Reply(200, startup)])
        let client = makeClient(memory, wire)
        await client.restore()
        try require(memory.value == original, "temporary startup failure preserves device registration")
        await client.restore()
        let status = await client.status
        try require(status == .signedIn, "saved registration can resume after temporary failure")
    }

    private static func makeClient(_ memory: Memory, _ wire: Wire,
                                   spcCheck: PrimeDevicePlayback.SPCCheck? = nil) -> PrimeDeviceClient {
        PrimeDeviceClient(transport: PrimeDeviceHTTPTransport { try await wire.send($0) },
                          credentials: memory.store, spcCheck: spcCheck)
    }

    private static func cancellingCallerEndsOTPWait() async throws {
        let credentials = "<form name='signIn' method='post' action='/ap/signin'><input name='email'><input name='password' type='password'></form>"
        let mfa = "<form id='auth-mfa-form' method='post' action='/ap/signin'><input name='otpCode' type='tel'></form>"
        let memory = Memory(nil)
        let wire = Wire([Reply(200, credentials), Reply(200, mfa)])
        let client = makeClient(memory, wire)
        let events = await client.observations()
        let login = Task { await client.signIn(email: "ben@example.test", password: "synthetic-password") }
        for await event in events {
            if case .awaitingOTP = event { break }
            if case .failed = event { throw Failure(message: "synthetic MFA flow failed before OTP") }
        }
        login.cancel()
        await login.value
        let status = await client.status
        let requests = await wire.requests
        try require(status == .signedOut && memory.value == nil && requests.count == 2,
                    "caller cancellation ends OTP wait without registration")
    }

    private static func require(_ condition: Bool, _ message: String) throws {
        if !condition { throw Failure(message: message) }
    }

    private static func detailsReuseRegisteredSessionAndCache() async throws {
        let memory = Memory(session())
        let wire = Wire([Reply(200, startup), Reply(200, detail)])
        let client = makeClient(memory, wire)
        let title = detailTitle()
        await client.restore()
        let first = try await client.details(for: title)
        let second = try await client.details(for: title)
        let requests = await wire.requests
        try require(first == second && first.titleID == title.id, "same title reuses cached detail result")
        try require(first.releaseYear == 2020 && first.durationMinutes == 120
                    && first.synopsis == "Deutsche Testbeschreibung", "detail fields reach the client")
        try require(requests.count == 2, "second detail opening must not make another HTTP request")
        let request = requests[1]
        let item = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems?
            .first(where: { $0.name == "itemId" })?.value
        try require(request.url?.path.hasSuffix("android/atf/v3.jstl") == true && item == "fixture-movie",
                    "detail request preserves the selected Amazon title ID")
        try require(request.value(forHTTPHeaderField: "Authorization") == "Bearer fixture-access",
                    "detail request uses the existing registered session")
    }

    private static func refreshedCatalogKeepsOffersWithTheirGTI(overlapping: Bool) async throws {
        let link = "B000000001"
        let first = "amzn1.dv.gti.00000000-0000-0000-0000-000000000001"
        let second = "amzn1.dv.gti.00000000-0000-0000-0000-000000000002"
        func catalog(_ gti: String) -> String {
            #"{"resource":{"collectionItemList":[{"title":"Fixture","contentType":"MOVIE","id":"\#(gti)","linkAction":{"titleId":"\#(link)"}}],"paginationModel":null}}"#
        }
        func offer(_ gti: String, _ type: String) -> String {
            #"{"resource":{"title":"Fixture","titleId":"\#(gti)","playbackActions":[{"videoMaterialType":"Feature","userEntitlementMetadata":{"entitlementType":"\#(type)"}}]}}"#
        }
        let pause = Pause()
        let wire = Wire([Reply(200, startup), Reply(200, catalog(first)),
                         Reply(200, offer(first, "PURCHASE"), pause: overlapping ? pause : nil),
                         Reply(200, catalog(second)), Reply(200, offer(second, "RENTAL"))])
        let client = makeClient(Memory(session()), wire)
        await client.restore()
        let a = try await client.load().titles[0]
        let old = Task { try await client.details(for: a) }
        if overlapping { await pause.waitUntilEntered() } else { _ = try await old.value }
        let duplicate = Task { try await client.details(for: a) }
        let b = try await client.load().titles[0]
        let current = Task { try await client.details(for: b) }
        if overlapping {
            // Release A even if a regression makes B wait on A's task.
            for _ in 0..<200 {
                if await wire.requests.count >= 5 { break }
                try await Task.sleep(for: .milliseconds(5))
            }
            let independentRequest = await wire.requests.count == 5
            if independentRequest { _ = try await current.value }
            await pause.release()
            try require(independentRequest, "a different GTI must start its own request while A is pending")
        }
        let purchase = try await old.value
        let alsoPurchase = try await duplicate.value
        let rental = try await current.value
        let cachedRental = try await client.details(for: b)
        let calls = await wire.requests.count
        try require(a.id == b.id && a.amazonCatalogID == b.amazonCatalogID && a.detailIdentity != b.detailIdentity,
                    "same navigation ID, two concrete title identities")
        try require(purchase.playbackOffers?.actions.first?.entitlementType == "PURCHASE" && purchase == alsoPurchase,
                    "repeated original selection retains its own offer")
        try require(rental.playbackOffers?.actions.first?.entitlementType == "RENTAL" && rental == cachedRental && calls == 5,
                    "late purchase does not overwrite rental; identical selections reuse the result")
    }

    private static func detailsAfterLogoutCannotReturnAccountData() async throws {
        let pause = Pause()
        let memory = Memory(session())
        let wire = Wire([Reply(200, startup), Reply(200, detail, pause: pause)])
        let client = makeClient(memory, wire)
        await client.restore()
        let title = detailTitle()
        let load = Task { try await client.details(for: title) }
        await pause.waitUntilEntered()
        await client.signOut()
        await pause.release()
        do {
            _ = try await load.value
            throw Failure(message: "late detail data was returned after logout")
        } catch is CancellationError {}
        let status = await client.status
        let requests = await wire.requests
        try require(status == .signedOut && memory.value == nil && requests.count == 2,
                    "late detail response cannot restore session or send follow-up requests")
    }

    private static func playbackProbeUsesSessionAndRenewsRejectedBearer() async throws {
        let original = session()
        let memory = Memory(original)
        let wire = Wire([
            Reply(200, startup), Reply(401, "{}"), Reply(200, renewed),
            Reply(200, playback), Reply(200, playback)
        ])
        let client = makeClient(memory, wire)
        await client.restore()
        let title = detailTitle()
        let feature = try await client.probePlayback(for: title, material: .feature)
        let trailer = try await client.probePlayback(for: title, material: .trailer)
        let requests = await wire.requests
        try require(requests.count == 5 && requests[2].url?.path == "/auth/token",
                    "rejected playback bearer must renew once, preserving later trailer request")
        try require(feature.material == .feature && trailer.material == .trailer
                    && feature.requestedProfile == .appleHLSCertificateExperiment
                    && trailer.requestedProfile == .appleHLSExperiment
                    && feature.outcome == .resourcesReturned && trailer.outcome == .resourcesReturned
                    && feature.manifestFormat == .dash && trailer.manifestFormat == .dash,
                    "feature and trailer receive their own diagnostic results")
        try require(requests[1].url == requests[3].url && requests[1].httpBody == requests[3].httpBody,
                    "401 replay must preserve the exact selected resource request")
        try require(requests[1].value(forHTTPHeaderField: "Authorization") == "Bearer fixture-access"
                    && requests[3].value(forHTTPHeaderField: "Authorization") == "Bearer renewed-access"
                    && requests[4].value(forHTTPHeaderField: "Authorization") == "Bearer renewed-access",
                    "resource retry and later trailer both use the renewed registered bearer")
        for (index, material) in [(1, "Feature"), (3, "Feature"), (4, "Trailer")] {
            let request = requests[index]
            let values = Dictionary(uniqueKeysWithValues: URLComponents(url: request.url!, resolvingAgainstBaseURL: false)!
                .queryItems!.map { ($0.name, $0.value ?? "") })
            try require(request.httpMethod == "POST" && request.httpBody == Data()
                        && request.url?.host == "atv-ps-eu.amazon.de"
                        && request.url?.path == "/cdp/catalog/GetPlaybackResources",
                        "client authorizes only the concrete resource POST")
            try require(values["deviceID"] == original.deviceID && values["asin"] == title.amazonCatalogID
                        && values["videoMaterialType"] == material, "material and registered device survive refresh")
            try require(values["deviceDrmOverride"] == "FAIRPLAY" && values["deviceStreamingTechnologyOverride"] == "HLS"
                        && values["deviceTypeID"] == PrimeDeviceProfile.deviceType,
                        "native format attempt uses the current device identity, including after refresh")
            try require(values["desiredResources"]?.contains("FairPlayApplicationCertificate") == (material == "Feature"),
                        "only the feature requests the experimental certificate resource")
        }
        try require(memory.value?.refreshToken == "rotated-refresh" && memory.value?.deviceID == original.deviceID,
                    "playback renewal persists rotation with its existing device registration")
    }

    private static func playbackProbeAfterLogoutCannotReturnResources() async throws {
        let pause = Pause()
        let memory = Memory(session())
        let wire = Wire([Reply(200, startup), Reply(200, playback, pause: pause)])
        let client = makeClient(memory, wire)
        await client.restore()
        let title = detailTitle()
        let probe = Task { try await client.probePlayback(for: title, material: .trailer) }
        await pause.waitUntilEntered()
        await client.signOut()
        await pause.release()
        do {
            _ = try await probe.value
            throw Failure(message: "late playback resources were returned after logout")
        } catch is CancellationError {}
        do {
            _ = try await client.probePlayback(for: title, material: .feature)
            throw Failure(message: "new playback request was accepted while signed out")
        } catch PrimeDeviceError.sessionExpired {}
        let status = await client.status
        let requests = await wire.requests
        try require(status == .signedOut && memory.value == nil && requests.count == 2,
                    "late resource response cannot restore session or authorize a new request")
    }

    private static func trailerContextUsesSessionAndRejectsLateResult() async throws {
        let body = #"{"returnedTitleRendition":{"titleId":"fixture-movie","videoMaterialType":"Trailer"},"playbackUrls":{"defaultUrlSetId":"preview","urlSets":{"preview":{"urls":{"manifest":{"url":"https://fixture.pv-cdn.net/trailer.m3u8?signature=synthetic"}}}}}}"#
        let memory = Memory(session())
        let pause = Pause()
        let wire = Wire([Reply(200, startup), Reply(200, body), Reply(200, body, pause: pause)])
        let client = makeClient(memory, wire)
        await client.restore()
        let title = detailTitle()
        let url = try await client.trailerURL(for: title)
        try require(url.pathExtension == "m3u8", "current signed-in session provides the preview")
        let pending = Task { try await client.trailerURL(for: title) }
        await pause.waitUntilEntered()
        await client.signOut()
        await pause.release()
        do {
            _ = try await pending.value
            throw Failure(message: "late signed preview URL returned after logout")
        } catch is CancellationError {}
        do {
            _ = try await client.trailerURL(for: title)
            throw Failure(message: "signed-out trailer request accepted")
        } catch PrimeDeviceError.sessionExpired {}
        let requests = await wire.requests
        try require(requests.count == 3 && requests[1].value(forHTTPHeaderField: "Authorization") == "Bearer fixture-access",
                    "preview uses current account and no new request is sent after logout")
        let query = URLComponents(url: requests[1].url!, resolvingAgainstBaseURL: false)?.queryItems
        try require(query?.first(where: { $0.name == "videoMaterialType" })?.value == "Trailer",
                    "the native preview path cannot request the feature")
    }

    private static func spcDiagnosticCannotReturnAfterLogout() async throws {
        let certificate = "MIIBOjCB4AIJAMwtEq1Pap29MAoGCCqGSM49BAMCMCUxIzAhBgNVBAMMGkZhaXJQbGF5UE9DIFBhcnNlciBGaXh0dXJlMB4XDTI2MTEyNzIxMjE1OFoXDTI2MTIwNzIxMjE1OFowJTEjMCEGA1UEAwwaRmFpclBsYXlQT0MgUGFyc2VyIEZpeHR1cmUwWTATBgcqhkjOPQIBBggqhkjOPQMBBwNCAARFTkys+fb1hUCUWYxPLET/1UvxCnn8B6BASAFcRw8CfwXdO7cKWvtZoGOfcl2VwHTnKlASWQzyj+EaIYHaOcL1MAoGCCqGSM49BAMCA0kAMEYCIQCxuiQy0LSQRPskgkM3kdgokUikRMJx6k41xa8FmiBXFwIhAKGuNrzvbTg6iSlbrC4xoOq6aS7wr+cpBr4V+2+X6Mav"
        let body: [String: Any] = [
            "returnedTitleRendition": ["titleId": "fixture-movie", "videoMaterialType": "Feature"],
            "fairPlayApplicationCertificate": ["encodedApplicationCertificate": certificate],
            "playbackUrls": ["defaultUrlSetId": "selected", "urlSets": [
                "selected": ["urls": ["manifest": [
                    "url": "https://fixture.pv-cdn.net/feature.m3u8",
                    "fairplayKeyIds": ["skd://synthetic-feature"]
                ]]]
            ]]
        ]
        let json = String(decoding: try JSONSerialization.data(withJSONObject: body), as: UTF8.self)
        let memory = Memory(session())
        let pause = Pause()
        let wire = Wire([Reply(200, startup), Reply(200, json)])
        let client = makeClient(memory, wire, spcCheck: { _ in
            await pause.enter()
            return .generated
        })
        await client.restore()
        let title = detailTitle()
        let pending = Task { try await client.probePlayback(for: title, material: .feature) }
        await pause.waitUntilEntered()
        await client.signOut()
        await pause.release()
        do {
            _ = try await pending.value
            throw Failure(message: "late SPC diagnostic returned after logout")
        } catch is CancellationError {}
        let requests = await wire.requests
        try require(requests.count == 2, "the local diagnostic must not add an authenticated network request")
    }

    private static func detailTitle() -> LibraryTitle {
        LibraryTitle(id: LibraryID("fixture-local-movie"), kind: .movie, title: "Synthetic movie",
            originalTitle: nil, releaseYear: nil, edition: nil, synopsis: nil, durationMinutes: nil,
            poster: nil, providerIDs: nil, parentID: nil, number: nil,
            entitlement: .unknown, playbackAvailability: .unknown, inCustomerLibrary: true,
            amazonCatalogID: "fixture-movie", amazonIdentifiers: ["catalogId": "fixture-movie"])
    }

    private final class Memory: @unchecked Sendable {
        private let lock = NSLock()
        private var stored: PrimeDeviceSession?
        init(_ value: PrimeDeviceSession?) { stored = value }
        var value: PrimeDeviceSession? {
            get { lock.lock(); defer { lock.unlock() }; return stored }
            set { lock.lock(); defer { lock.unlock() }; stored = newValue }
        }
        var store: PrimeDeviceCredentialStore {
            PrimeDeviceCredentialStore(read: { self.value }, save: { self.value = $0 }, remove: { self.value = nil })
        }
    }

    private struct Reply: Sendable {
        let status: Int
        let body: String
        let pause: Pause?
        init(_ status: Int, _ body: String, pause: Pause? = nil) {
            self.status = status; self.body = body; self.pause = pause
        }
    }

    private actor Wire {
        private let replies: [Reply]
        private(set) var requests: [URLRequest] = []
        init(_ replies: [Reply]) { self.replies = replies }
        func send(_ request: URLRequest) async throws -> PrimeDeviceHTTPResponse {
            let index = requests.count
            requests.append(request)
            guard index < replies.count, let url = request.url else { throw Failure(message: "unexpected request") }
            let reply = replies[index]
            if let pause = reply.pause { await pause.enter() }
            // Deliberately deliver even after task cancellation: the client must
            // independently reject callbacks from an invalidated account operation.
            return PrimeDeviceHTTPResponse(data: Data(reply.body.utf8), status: reply.status, url: url)
        }
    }

    private actor Pause {
        private var entered = false
        private var waiters: [CheckedContinuation<Void, Never>] = []
        private var blocked: CheckedContinuation<Void, Never>?
        func enter() async {
            entered = true
            let pending = waiters
            waiters.removeAll()
            for waiter in pending { waiter.resume() }
            await withCheckedContinuation { blocked = $0 }
        }
        func waitUntilEntered() async {
            if entered { return }
            await withCheckedContinuation { waiters.append($0) }
        }
        func release() { blocked?.resume(); blocked = nil }
    }
}

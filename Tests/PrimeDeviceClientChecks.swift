import Foundation

enum PrimeDeviceClientChecks {
    private struct Failure: Error { let message: String }
    private static let startup = #"{"territoryConfig":{"avMarketplace":"A1PA6795UKMFR9"}}"#
    private static let renewed = #"{"access_token":"renewed-access","refresh_token":"rotated-refresh","expires_in":3600}"#
    private static let library = #"{"resource":{"collectionItemList":[{"id":"fixture-movie","title":"Synthetic movie","contentType":"MOVIE"}],"paginationModel":null}}"#

    static func run() async throws {
        try await emptyStore()
        try await expiredSessionRestoresAndPersistsRotation()
        try await rejectedBearerRetriesWithRenewedSession()
        try await refreshAfterLogoutCannotRestoreSession()
        try await libraryAfterLogoutCannotReturnAccountData()
        try await startupFailurePreservesRegistration()
        try await cancellingCallerEndsOTPWait()
        print("PASS 7 native Prime-Sitzungsprüfungen mit isolierten Antworten")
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

    private static func makeClient(_ memory: Memory, _ wire: Wire) -> PrimeDeviceClient {
        PrimeDeviceClient(transport: PrimeDeviceHTTPTransport { try await wire.send($0) }, credentials: memory.store)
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

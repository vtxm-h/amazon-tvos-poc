import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

enum PrimeDeviceAccountStatus: Equatable, Sendable {
    case signedOut, signingIn, awaitingOTP(String?), restoring, signedIn, sessionExpired
    case failed(PrimeDeviceError)

    var busy: Bool {
        switch self {
        case .signingIn, .awaitingOTP, .restoring: return true
        default: return false
        }
    }
}

/// Native account/session owner for the measured device protocol and purchase library.
actor PrimeDeviceClient: LibraryRepository {
    nonisolated let canSignIn = true
    private let transport: PrimeDeviceHTTPTransport
    private let authentication: PrimeDeviceAuthentication
    private let credentials: PrimeDeviceCredentialStore
    private let spcCheck: PrimeDevicePlayback.SPCCheck?
    private var session: PrimeDeviceSession?
    private var operation = UUID()
    private var authenticationTask: Task<PrimeDeviceSession, Error>?
    private var refreshTask: (id: UUID, operation: UUID, work: Task<PrimeDeviceSession, Error>)?
    private var detailCache: [LibraryTitle.DetailIdentity: (value: LibraryTitleDetails, savedAt: Date)] = [:]
    private var detailTasks: [LibraryTitle.DetailIdentity: (id: UUID, work: Task<LibraryTitleDetails, Error>)] = [:]
    private var otp: (operation: UUID, continuation: CheckedContinuation<String, Error>)?
    private var observers: [UUID: AsyncStream<PrimeDeviceAccountStatus>.Continuation] = [:]
    private(set) var status = PrimeDeviceAccountStatus.signedOut

    init(transport: PrimeDeviceHTTPTransport, credentials: PrimeDeviceCredentialStore,
         spcCheck: PrimeDevicePlayback.SPCCheck? = nil) {
        self.transport = transport
        authentication = PrimeDeviceAuthentication(transport: transport)
        self.credentials = credentials
        self.spcCheck = spcCheck
    }

    static func live() -> PrimeDeviceClient {
        PrimeDeviceClient(transport: .live(), credentials: .keychain(), spcCheck: { input in
            try await PrimeDevicePlayback.nativeSPCCheck(input)
        })
    }

    func observations() -> AsyncStream<PrimeDeviceAccountStatus> {
        let id = UUID()
        let (stream, continuation) = AsyncStream.makeStream(
            of: PrimeDeviceAccountStatus.self, bufferingPolicy: .bufferingNewest(1)
        )
        observers[id] = continuation
        continuation.yield(status)
        continuation.onTermination = { [weak self] _ in Task { await self?.removeObserver(id) } }
        return stream
    }

    private func removeObserver(_ id: UUID) { observers.removeValue(forKey: id) }

    private func update(_ value: PrimeDeviceAccountStatus) {
        status = value
        for observer in observers.values { observer.yield(value) }
    }

    func signIn(email: String, password: String) async {
        guard !status.busy, status != .signedIn else { return }
        let email = email.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !email.isEmpty, !password.isEmpty else { update(.failed(.loginRejected)); return }
        let id = begin(.signingIn)
        let authentication = self.authentication
        let task = Task { [weak self] in
            guard let owner = self else { throw CancellationError() }
            return try await authentication.signIn(email: email, password: password) { message in
                return try await owner.requestOTP(message: message, operation: id)
            }
        }
        authenticationTask = task
        do {
            let registered = try await withTaskCancellationHandler {
                try await task.value
            } onCancel: { [weak self] in
                Task { await self?.cancelSignIn(operation: id) }
            }
            try check(id)
            try persist(registered)
            session = registered
            // Persist registration before startup so a transient startup failure
            // can be resumed without creating another registered device.
            try await finishStartup(operation: id)
        } catch { failed(error, operation: id) }
        if operation == id { authenticationTask = nil }
    }

    func restore() async {
        guard !status.busy, status != .signedIn else { return }
        let id = begin(.restoring)
        do {
            guard let saved = try credentials.read() else { update(.signedOut); return }
            try saved.validate()
            session = saved
            try await finishStartup(operation: id)
        } catch { failed(error, operation: id) }
    }

    private func finishStartup(operation id: UUID) async throws {
        let ready = try await currentSession(operation: id)
        let prepared: PrimeDeviceSession
        do { prepared = try await authentication.startup(ready) }
        catch PrimeDeviceError.sessionExpired {
            let renewed = try await currentSession(operation: id, rejecting: ready.accessToken)
            prepared = try await authentication.startup(renewed)
        }
        try check(id)
        guard prepared.marketplace == PrimeDeviceProfile.marketplaceDE else { throw PrimeDeviceError.unsupportedMarketplace }
        try persist(prepared)
        session = prepared
        update(.signedIn)
    }

    func submitOTP(_ code: String) {
        guard let pending = otp, pending.operation == operation else { return }
        let value = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return }
        otp = nil
        update(.signingIn)
        pending.continuation.resume(returning: value)
    }

    private func requestOTP(message: String?, operation id: UUID) async throws -> String {
        try check(id)
        return try await withCheckedThrowingContinuation { continuation in
            otp = (id, continuation)
            update(.awaitingOTP(message))
        }
    }

    func cancelSignIn() {
        guard status.busy else { return }
        invalidate()
        session = nil
        update(.signedOut)
    }

    private func cancelSignIn(operation id: UUID) {
        guard operation == id else { return }
        cancelSignIn()
    }

    func signOut() {
        invalidate()
        session = nil
        do { try credentials.remove(); update(.signedOut) }
        catch { update(.failed(.credentialStorage)) }
    }

    private func begin(_ value: PrimeDeviceAccountStatus) -> UUID {
        invalidate()
        session = nil
        update(value)
        return operation
    }

    private func invalidate() {
        operation = UUID()
        authenticationTask?.cancel()
        authenticationTask = nil
        refreshTask?.work.cancel()
        refreshTask = nil
        for pending in detailTasks.values { pending.work.cancel() }
        detailTasks.removeAll()
        detailCache.removeAll()
        if let pending = otp {
            otp = nil
            pending.continuation.resume(throwing: CancellationError())
        }
    }

    private func check(_ id: UUID) throws {
        try Task.checkCancellation()
        guard operation == id else { throw CancellationError() }
    }

    private func persist(_ value: PrimeDeviceSession) throws {
        do { try credentials.save(value) }
        catch { throw PrimeDeviceError.credentialStorage }
    }

    private func currentSession(operation id: UUID, rejecting token: String? = nil) async throws -> PrimeDeviceSession {
        try check(id)
        guard let current = session else { throw PrimeDeviceError.sessionExpired }
        // A concurrent request may already have renewed this rejected token.
        if let token, token != current.accessToken { return current }
        if token == nil, current.expiresAt.timeIntervalSinceNow > 60 { return current }
        let pending: (id: UUID, operation: UUID, work: Task<PrimeDeviceSession, Error>)
        if let existing = refreshTask, existing.operation == id {
            pending = existing
        } else {
            let authentication = self.authentication
            pending = (UUID(), id, Task { [weak self] in
                let renewed = try await authentication.refresh(current)
                guard let self else { throw CancellationError() }
                try await self.acceptRenewed(renewed, deviceID: current.deviceID, operation: id)
                return renewed
            })
            refreshTask = pending
        }
        do {
            _ = try await pending.work.value
            try check(id)
            if refreshTask?.id == pending.id { refreshTask = nil }
            guard let session else { throw PrimeDeviceError.sessionExpired }
            return session
        } catch {
            if refreshTask?.id == pending.id { refreshTask = nil }
            throw error
        }
    }

    private func acceptRenewed(_ renewed: PrimeDeviceSession, deviceID: String, operation id: UUID) async throws {
        try check(id)
        guard renewed.deviceID == deviceID else { throw PrimeDeviceError.invalidResponse }
        try persist(renewed)
        session = renewed
    }

    func load() async throws -> LibraryCatalog {
        let id = operation
        guard status == .signedIn, let session,
              session.marketplace == PrimeDeviceProfile.marketplaceDE else { throw PrimeDeviceError.sessionExpired }
        let deviceID = session.deviceID
        do {
            let catalog = try await PrimeDeviceLibrary().load(deviceID: deviceID) { [weak self] request in
                guard let self else { throw CancellationError() }
                return try await self.authorizedGET(request, deviceID: deviceID, operation: id)
            }
            try check(id)
            return catalog
        } catch {
            try check(id)
            if error is CancellationError { throw error }
            if let error = error as? PrimeDeviceError {
                if error == .sessionExpired { failed(error, operation: id) }
                throw error
            }
            throw PrimeDeviceError.partialLibrary
        }
    }

    func details(for title: LibraryTitle) async throws -> LibraryTitleDetails {
        let id = operation
        try check(id)
        guard status == .signedIn, let session,
              session.marketplace == PrimeDeviceProfile.marketplaceDE else { throw PrimeDeviceError.sessionExpired }
        let selection = title.detailIdentity
        if let cached = detailCache[selection], Date().timeIntervalSince(cached.savedAt) < 15 * 60 {
            print("prime_library operation=detail_cache source=memory")
            return cached.value
        }
        let pending: (id: UUID, work: Task<LibraryTitleDetails, Error>)
        if let existing = detailTasks[selection] {
            pending = existing
        } else {
            let deviceID = session.deviceID
            pending = (UUID(), Task { [weak self] in
                guard let self else { throw CancellationError() }
                let result = try await PrimeDeviceDetails().load(for: title, deviceID: deviceID) { [weak self] request in
                    guard let self else { throw CancellationError() }
                    return try await self.authorizedGET(request, deviceID: deviceID, operation: id)
                }
                try await self.acceptDetails(result, for: selection, operation: id)
                return result
            })
            detailTasks[selection] = pending
        }
        do {
            let result = try await pending.work.value
            if detailTasks[selection]?.id == pending.id { detailTasks[selection] = nil }
            try check(id)
            return result
        } catch {
            if detailTasks[selection]?.id == pending.id { detailTasks[selection] = nil }
            try check(id)
            if let error = error as? PrimeDeviceError, error == .sessionExpired { failed(error, operation: id) }
            throw error
        }
    }

    private func acceptDetails(_ details: LibraryTitleDetails, for selection: LibraryTitle.DetailIdentity, operation id: UUID) throws {
        try check(id)
        detailCache[selection] = (details, Date())
    }

    func probePlayback(for title: LibraryTitle, material: PrimeDevicePlayback.Material) async throws -> PrimeDevicePlayback.Report {
        let id = operation
        try check(id)
        guard status == .signedIn, let session,
              session.marketplace == PrimeDeviceProfile.marketplaceDE else { throw PrimeDeviceError.sessionExpired }
        let deviceID = session.deviceID
        do {
            let result = try await PrimeDevicePlayback().probe(
                for: title, material: material, deviceID: deviceID,
                profile: material == .feature ? .appleHLSCertificateExperiment : .appleHLSExperiment,
                checkSPC: spcCheck
            ) { [weak self] request in
                guard let self else { throw CancellationError() }
                return try await self.authorizedRequest(request, deviceID: deviceID, operation: id)
            }
            try check(id)
            print(result.diagnostic)
            return result
        } catch {
            try check(id)
            if let error = error as? PrimeDeviceError, error == .sessionExpired { failed(error, operation: id) }
            throw error
        }
    }

    /// A preview is acquired afresh through the current account.
    /// Never return a signed URL after this account operation ended.
    func trailerURL(for title: LibraryTitle) async throws -> URL {
        let id = operation
        try check(id)
        guard status == .signedIn, let session,
              session.marketplace == PrimeDeviceProfile.marketplaceDE else { throw PrimeDeviceError.sessionExpired }
        let deviceID = session.deviceID
        do {
            let url = try await PrimeDevicePlayback().trailerURL(for: title, deviceID: deviceID) { [weak self] request in
                guard let self else { throw CancellationError() }
                return try await self.authorizedRequest(request, deviceID: deviceID, operation: id)
            }
            try check(id)
            print("prime_playback material=Trailer result=preview_context_available")
            return url
        } catch {
            try check(id)
            if let error = error as? PrimeDeviceError, error == .sessionExpired { failed(error, operation: id) }
            throw error
        }
    }

    private func authorizedGET(_ request: URLRequest, deviceID: String, operation id: UUID) async throws -> PrimeDeviceHTTPResponse {
        guard request.httpMethod == "GET" else { throw PrimeDeviceError.unexpectedDestination }
        return try await authorizedRequest(request, deviceID: deviceID, operation: id)
    }

    private func authorizedRequest(_ request: URLRequest, deviceID: String, operation id: UUID) async throws -> PrimeDeviceHTTPResponse {
        try check(id)
        guard let url = request.url,
              url.host?.lowercased() == "atv-ps-eu.amazon.de" else { throw PrimeDeviceError.unexpectedDestination }
        let isResourceProbe = request.httpMethod == "POST" && url.path == PrimeDevicePlayback.endpoint.path
            && request.httpBody == Data() && request.httpBodyStream == nil
        guard request.httpMethod == "GET" || isResourceProbe else { throw PrimeDeviceError.unexpectedDestination }
        _ = try PrimeDeviceProfile.checkedURL(url, hosts: ["atv-ps-eu.amazon.de"])
        guard URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?
            .filter({ $0.name == "deviceID" }).map(\.value) == [deviceID] else { throw PrimeDeviceError.invalidResponse }
        var current = try await currentSession(operation: id)
        guard current.deviceID == deviceID else { throw CancellationError() }
        for attempt in 0..<2 {
            var authorized = request
            authorized.setValue("Bearer " + current.accessToken, forHTTPHeaderField: "Authorization")
            let response = try await transport.send(authorized)
            try check(id)
            if response.status != 401 { return response }
            guard attempt == 0 else { throw PrimeDeviceError.sessionExpired }
            current = try await currentSession(operation: id, rejecting: current.accessToken)
        }
        throw PrimeDeviceError.sessionExpired
    }

    private func failed(_ error: Error, operation id: UUID) {
        guard operation == id else { return }
        if error is CancellationError { update(.signedOut); return }
        let fixed = (error as? PrimeDeviceError) ?? .transport
        if fixed == .sessionExpired {
            invalidate()
            session = nil
            do { try credentials.remove(); update(.sessionExpired) }
            catch { update(.failed(.credentialStorage)) }
        } else {
            update(.failed(fixed))
        }
    }
}

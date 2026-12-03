import Foundation

@MainActor
enum TitlePlaybackSessionChecks {
    private typealias Session = TitlePlaybackSession<String>

    static func run() async throws {
        try await lateContextIsDiscarded()
        try await lateLicenseIsDiscarded()
        try await mismatchedResponseIsRejected()
        try await eachSelectionIsSingleUse()
        try await repeatedTitleDuringAcquisition()
        print("PASS 5 Prüfungen für titelgebundene Wiedergabesitzungen")
    }

    private static func lateContextIsDiscarded() async throws {
        let gate = Gate()
        let session = Session { request in
            if request.title == "a" { await gate.pause() }
            return .init(request: request, context: context(for: request.title))
        }

        let first = session.select("a")
        let pending = Task { try await first.playbackContext() }
        await gate.waitUntilPaused()
        let second = session.select("b")
        first.close()
        await gate.resume()
        try await expectCancellation({ try await pending.value }, code: 21)
        let current = try await second.playbackContext()
        guard current.manifestURL == context(for: "b").manifestURL else { throw Failure(code: 22) }
    }

    private static func lateLicenseIsDiscarded() async throws {
        let gate = Gate()
        let session = Session { request in
            let transport = TestLicense(gate: request.title == "a" ? gate : nil)
            return .init(request: request, context: context(for: request.title, transport: transport))
        }

        let first = try await session.select("a").playbackContext()
        guard let oldLicense = first.fairPlay?.licenseTransport else { throw Failure(code: 23) }
        let pending = Task { try await getLicense(oldLicense) }
        await gate.waitUntilPaused()
        let provider = session.select("b")
        await gate.resume()
        try await expectCancellation({ try await pending.value }, code: 24)
        try await expectCancellation({ try await getLicense(oldLicense) }, code: 25)

        let second = try await provider.playbackContext()
        guard let newLicense = second.fairPlay?.licenseTransport else { throw Failure(code: 26) }
        let reply = try await getLicense(newLicense)
        guard reply.httpStatus == 200, reply.ckc == Data([2]) else { throw Failure(code: 27) }
        provider.close()
        try await expectCancellation({ try await getLicense(newLicense) }, code: 28)
    }

    private static func mismatchedResponseIsRejected() async throws {
        for wrongTitle in [true, false] {
            let session = Session { request in
                let wrong = wrongTitle
                    ? Session.Request(id: request.id, title: "other")
                    : Session.Request(id: UUID(), title: request.title)
                return .init(request: wrong, context: context(for: wrong.title))
            }
            do {
                _ = try await session.select("a").playbackContext()
                throw Failure(code: 29)
            } catch let error as PlaybackInputError where error.errorCode == PlaybackInputError.mismatchedContext.errorCode {}
        }
    }

    private static func eachSelectionIsSingleUse() async throws {
        let session = Session { request in
            .init(request: request, context: context(for: request.title))
        }
        let old = session.select("a")
        _ = try await old.playbackContext()
        do {
            _ = try await old.playbackContext()
            throw Failure(code: 30)
        } catch let error as PlaybackInputError where error.errorCode == PlaybackInputError.contextAlreadyRequested.errorCode {}
        let retry = session.select("a")
        try await expectCancellation({ try await old.playbackContext() }, code: 31)
        _ = try await retry.playbackContext()
    }

    private static func repeatedTitleDuringAcquisition() async throws {
        let gate = Gate()
        let session = Session { request in
            await gate.pause()
            return .init(request: request, context: context(for: request.title, transport: TestLicense(gate: nil)))
        }
        let first = session.select("a")
        let pending = Task { try await first.playbackContext() }
        await gate.waitUntilPaused()
        do {
            _ = try await first.playbackContext()
            throw Failure(code: 32)
        } catch let error as PlaybackInputError where error.errorCode == PlaybackInputError.contextAlreadyRequested.errorCode {}

        let skipped = session.select("b")
        let newest = session.select("a")
        let context = try await newest.playbackContext()
        guard let transport = context.fairPlay?.licenseTransport else { throw Failure(code: 33) }
        first.close()
        await gate.resume()
        try await expectCancellation({ try await pending.value }, code: 34)
        try await expectCancellation({ try await skipped.playbackContext() }, code: 35)
        _ = try await getLicense(transport)
        newest.close()
        try await expectCancellation({ try await getLicense(transport) }, code: 36)
    }

    private nonisolated static func context(for title: String, transport: TestLicense? = nil) -> PlaybackContext {
        let fairPlay = transport.map {
            FairPlayConfiguration(certificate: Data([1]), contentIdentifier: { Data($0.utf8) }, licenseTransport: $0)
        }
        return PlaybackContext(manifestURL: URL(string: "https://example.invalid/\(title).m3u8")!, fairPlay: fairPlay)
    }

    private nonisolated static func getLicense(_ transport: any LicenseTransport) async throws -> LicenseResponse {
        try await transport.license(for: Data([1]), contentIdentifier: Data([1]))
    }

    private static func expectCancellation<Value>(
        _ operation: () async throws -> Value, code: Int
    ) async throws {
        do {
            _ = try await operation()
            throw Failure(code: code)
        } catch is CancellationError {}
    }

    private struct TestLicense: LicenseTransport {
        let gate: Gate?

        func license(for spc: Data, contentIdentifier: Data) async throws -> LicenseResponse {
            if let gate { await gate.pause() }
            return LicenseResponse(ckc: Data([2]), httpStatus: 200)
        }
    }

    private actor Gate {
        private var hasPaused = false
        private var blocked: CheckedContinuation<Void, Never>?
        private var observer: CheckedContinuation<Void, Never>?

        func pause() async {
            guard !hasPaused else { return }
            hasPaused = true
            await withCheckedContinuation { continuation in
                blocked = continuation
                observer?.resume()
                observer = nil
            }
        }

        func waitUntilPaused() async {
            if blocked != nil { return }
            await withCheckedContinuation { observer = $0 }
        }

        func resume() {
            blocked?.resume()
            blocked = nil
        }
    }

    private struct Failure: CustomNSError {
        let code: Int
        var errorCode: Int { code }
    }
}

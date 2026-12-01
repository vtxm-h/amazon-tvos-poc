import AVFoundation
import Foundation

final class FairPlayKeyHandler: NSObject, AVContentKeySessionDelegate, @unchecked Sendable {
    let queue = DispatchQueue(label: "org.playbacklab.fairplay")
    private let configuration: FairPlayConfiguration
    private let diagnostics: PlaybackDiagnostics
    // Mutated only on the delegate queue.
    private var active = true
    private var transactions: [ObjectIdentifier: Task<Void, Never>] = [:]
    private var awaitingKeyAcceptance: Set<ObjectIdentifier> = []

    init(configuration: FairPlayConfiguration, diagnostics: PlaybackDiagnostics) {
        self.configuration = configuration
        self.diagnostics = diagnostics
    }

    func close() {
        queue.sync {
            active = false
            for transaction in transactions.values { transaction.cancel() }
            transactions.removeAll()
            awaitingKeyAcceptance.removeAll()
        }
    }

    func contentKeySession(_ session: AVContentKeySession, didProvide keyRequest: AVContentKeyRequest) {
        start(keyRequest, event: .keyRequested)
    }

    func contentKeySession(
        _ session: AVContentKeySession, didProvideRenewingContentKeyRequest keyRequest: AVContentKeyRequest
    ) {
        start(keyRequest, event: .keyRenewalRequested)
    }

    private func start(_ request: AVContentKeyRequest, event: PlaybackEvent) {
        let id = ObjectIdentifier(request)
        guard active, transactions[id] == nil else { return }
        diagnostics.record(event)
        transactions[id] = Task { [configuration, weak self] in
            var stage = PlaybackStage.keyIdentifier
            do {
                let rawIdentifier = request.identifier
                if let self {
                    let kind = Self.identifierKind(rawIdentifier)
                    let initializationDataPresent = request.initializationData?.isEmpty == false
                    self.diagnostics.record(.keyIdentifierObserved, stage: .keyIdentifier, kind, initializationDataPresent ? 1 : 0)
                }
                let uri = try Self.keyURI(from: rawIdentifier)
                let identifier = try configuration.contentIdentifier(uri)
                stage = .spc
                let spc = try await request.makeStreamingContentKeyRequestData(
                    forApp: configuration.certificate, contentIdentifier: identifier, options: nil
                )
                guard !spc.isEmpty else { throw PlaybackInputError.emptySPC }
                try Task.checkCancellation()
                guard self?.generatedSPC() == true else { return }
                stage = .license
                let response = try await configuration.licenseTransport.license(for: spc, contentIdentifier: identifier)
                guard !response.ckc.isEmpty else { throw PlaybackInputError.emptyLicense }
                self?.queue.async { [weak self] in
                    guard let self, self.active, self.transactions.removeValue(forKey: id) != nil else { return }
                    self.diagnostics.record(.licenseRequestCompleted, stage: .license, response.httpStatus)
                    self.awaitingKeyAcceptance.insert(id)
                    request.processContentKeyResponse(AVContentKeyResponse(fairPlayStreamingKeyResponseData: response.ckc))
                }
            } catch {
                let failedStage = stage
                self?.queue.async { [weak self] in
                    guard let self, self.active, self.transactions.removeValue(forKey: id) != nil else { return }
                    self.diagnostics.failure(error, at: failedStage)
                    request.processContentKeyResponseError(PlaybackInputError.keyTransactionFailed)
                }
            }
        }
    }

    private func generatedSPC() -> Bool {
        queue.sync {
            guard active else { return false }
            diagnostics.record(.keyRequestGenerated, stage: .spc)
            return true
        }
    }

    func contentKeySession(_ session: AVContentKeySession, contentKeyRequestDidSucceed keyRequest: AVContentKeyRequest) {
        guard active, awaitingKeyAcceptance.remove(ObjectIdentifier(keyRequest)) != nil else { return }
        diagnostics.record(.contentKeyAccepted, stage: .ckc)
    }

    func contentKeySession(
        _ session: AVContentKeySession, contentKeyRequest keyRequest: AVContentKeyRequest, didFailWithError error: Error
    ) {
        guard active else { return }
        let id = ObjectIdentifier(keyRequest)
        if awaitingKeyAcceptance.remove(id) != nil {
            diagnostics.failure(error, at: .ckc)
        } else if let transaction = transactions.removeValue(forKey: id) {
            transaction.cancel()
            diagnostics.failure(error, at: .spc)
        }
    }

    static func keyURI(from identifier: Any?) throws -> String {
        // SKD identifiers are opaque; converting "skd://key:iv" to URL can fail or change bytes.
        let uri = identifier as? String ?? (identifier as? URL)?.absoluteString
        guard let uri, uri.prefix(6).lowercased() == "skd://", uri.count > 6 else {
            throw PlaybackInputError.invalidKeyIdentifier
        }
        return uri
    }

    private static func identifierKind(_ identifier: Any?) -> Int {
        switch identifier {
        case nil: 0
        case is URL: 1
        case is String: 2
        case is Data: 3
        default: 4
        }
    }
}

import Foundation

actor TVRelaySession {
    private let expires: Date
    private var descriptor: TrialDescriptor?
    private var provider: (any LicenseTransport)?
    private var owner: UUID?
    private var usedChallenges: Set<Data> = []
    private var closed = false

    init(expires: Date) { self.expires = expires }

    func publish(_ descriptor: TrialDescriptor, provider: any LicenseTransport) -> Bool {
        guard !closed, Date() < expires, self.descriptor == nil else { return false }
        self.descriptor = descriptor
        self.provider = provider
        return true
    }

    func close() {
        closed = true
        descriptor = nil
        provider = nil
        owner = nil
        usedChallenges.removeAll()
    }

    func respond(_ request: TrialRequest) async -> TrialReply {
        guard !closed, Date() < expires else { return TrialReply(status: .expired) }
        switch request.operation {
        case .health:
            return TrialReply(status: .ready)
        case .context:
            guard owner == nil || owner == request.client else { return TrialReply(status: .denied) }
            guard let descriptor else { return TrialReply(status: .pending) }
            owner = request.client
            return TrialReply(status: .ready, descriptor: descriptor)
        case .license:
            guard owner == request.client, descriptor?.id == request.title,
                  let provider, let spc = request.spc, (1...24_000).contains(spc.count),
                  usedChallenges.count < 6, usedChallenges.insert(spc).inserted else {
                return TrialReply(status: .denied, licenseIssue: .wrongRequest)
            }
            do {
                let result = try await provider.license(for: spc, contentIdentifier: Data())
                guard !closed, Date() < expires else { return TrialReply(status: .expired) }
                return TrialReply(status: .ready, ckc: result.ckc, httpStatus: result.httpStatus)
            } catch let failure as TrialLicenseFailure {
                return TrialReply(status: .failed, httpStatus: failure.httpStatus, licenseIssue: failure.issue)
            } catch let error as PlaybackInputError where (100...599).contains(error.errorCode) {
                return TrialReply(status: .failed, httpStatus: error.errorCode)
            } catch {
                return TrialReply(status: .failed)
            }
        }
    }
}

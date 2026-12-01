import Foundation
import Security

private struct TVLicenseTransport: LicenseTransport {
    let pairing: TrialPairing
    let client: UUID
    let title: UUID

    func license(for spc: Data, contentIdentifier: Data) async throws -> LicenseResponse {
        let reply = try await pairing.request(.license, client: client, title: title, spc: spc)
        if let status = reply.httpStatus, (100...599).contains(status) {
            print("TV_TRIAL relay_license_http \(status)")
        }
        if let issue = reply.licenseIssue {
            print("TV_TRIAL relay_license_issue \(issue.rawValue)")
        }
        if let status = reply.httpStatus, !(200..<300).contains(status) {
            throw PlaybackInputError.httpStatus(status)
        }
        guard reply.status == .ready, let ckc = reply.ckc, !ckc.isEmpty else {
            throw PlaybackInputError.emptyLicense
        }
        return LicenseResponse(ckc: ckc, httpStatus: reply.httpStatus)
    }
}

struct TVContextProvider: PlaybackContextProvider {
    let pairing: TrialPairing
    let client: UUID
    let catalogASIN: String

    func playbackContext() async throws -> PlaybackContext {
        for _ in 0..<90 {
            try Task.checkCancellation()
            let reply = try await pairing.request(.context, client: client)
            if reply.status == .pending {
                try await Task.sleep(for: .milliseconds(500))
                continue
            }
            guard reply.status == .ready, let movie = reply.descriptor, movie.catalogASIN == catalogASIN,
                  PlaybackHTTP.isHTTPS(movie.manifest), movie.manifest.port == nil,
                  movie.manifest.pathExtension.lowercased() == "m3u8", movie.manifest.fragment == nil,
                  let host = movie.manifest.host?.lowercased(),
                  [".pv-cdn.net", ".akamaized.net", ".akamaihd.net", ".fastly-edge.com"].contains(where: host.hasSuffix),
                  !movie.keys.isEmpty, movie.keys.count <= 12,
                  movie.keys.allSatisfy({ (try? FairPlayKeyHandler.keyURI(from: $0)) != nil }),
                  SecCertificateCreateWithData(nil, movie.certificate as CFData) != nil else {
                throw TrialRelayError.wrongResponse
            }
            let keys = Set(movie.keys)
            return PlaybackContext(manifestURL: movie.manifest, fairPlay: FairPlayConfiguration(
                certificate: movie.certificate,
                contentIdentifier: { identifier in
                    guard keys.contains(identifier) else { throw PlaybackInputError.invalidKeyIdentifier }
                    return Data(identifier.utf8)
                },
                licenseTransport: TVLicenseTransport(pairing: pairing, client: client, title: movie.id)
            ))
        }
        throw TrialRelayError.timeout
    }
}

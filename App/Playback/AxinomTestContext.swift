import Foundation

enum AxinomTestContext: String, PlaybackContextProvider {
    case clear
    case fairPlay = "fps"

    private static let root = "https://media.axprod.net/TestVectors/Cmaf"
    private static let certificateURL = URL(string: "https://tools.axinom.com/FPScert/fairplay.cer")!
    private static let tokenURL = URL(string:
        "https://raw.githubusercontent.com/Axinom/public-test-vectors/master/ContentKeys/Axinom-Encoding-Cmaf-H264-protected-SingleKey.txt"
    )!
    private static let licenseURL = URL(string: "https://drm-fairplay-licensing.axprod.net/AcquireLicense")!

    func playbackContext() async throws -> PlaybackContext {
        let path = self == .clear ? "clear_1080p_h264" : "protected_1080p_h264_cbcs"
        let manifest = URL(string: "\(Self.root)/\(path)/manifest.m3u8")!
        guard self == .fairPlay else {
            return PlaybackContext(manifestURL: manifest, fairPlay: nil, probeManifestBeforePlayback: true)
        }

        async let certificate = Self.loadCertificate()
        async let tokenFile = PlaybackHTTP.fetch(URLRequest(url: Self.tokenURL))
        let der = try await certificate
        let (material, _) = try await tokenFile
        let transport = AxinomTestLicenseTransport(url: Self.licenseURL, token: try Self.token(in: material))
        return PlaybackContext(
            manifestURL: manifest,
            fairPlay: FairPlayConfiguration(certificate: der, contentIdentifier: Self.identifier, licenseTransport: transport),
            probeManifestBeforePlayback: true
        )
    }

    private static func loadCertificate() async throws -> Data {
        do {
            let (der, _) = try await PlaybackHTTP.fetch(URLRequest(url: certificateURL))
            guard (2...65_536).contains(der.count), der.first == 0x30 else {
                throw PlaybackInputError.invalidCertificate
            }
            return der
        } catch {
            throw PlaybackPreparationError(stage: .certificate, cause: error)
        }
    }

    static func token(in material: Data) throws -> String {
        let prefix = "X-AxDRM-Message header: "
        guard material.count < 16_384,
              let text = String(data: material, encoding: .utf8),
              let line = text.split(whereSeparator: \.isNewline).first(where: { $0.hasPrefix(prefix) })
        else { throw PlaybackInputError.missingTestToken }
        let token = line.dropFirst(prefix.count).trimmingCharacters(in: .whitespaces)
        guard token.range(of: #"^[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+$"#, options: .regularExpression) != nil
        else { throw PlaybackInputError.missingTestToken }
        return token
    }

    static let identifier: @Sendable (String) throws -> Data = { uri in
        return Data(uri.dropFirst(6).utf8)
    }
}

private struct AxinomTestLicenseTransport: LicenseTransport {
    let url: URL
    let token: String

    func license(for spc: Data, contentIdentifier: Data) async throws -> LicenseResponse {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        request.setValue(token, forHTTPHeaderField: "X-AxDRM-Message")
        request.httpBody = spc
        let (ckc, status) = try await PlaybackHTTP.fetch(request)
        return LicenseResponse(ckc: ckc, httpStatus: status)
    }
}

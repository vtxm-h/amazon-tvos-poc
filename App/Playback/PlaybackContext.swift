import Foundation

struct PlaybackContext: Sendable {
    let manifestURL: URL
    let fairPlay: FairPlayConfiguration?
    let probeManifestBeforePlayback: Bool
    let validateForPlayback: (@Sendable () async throws -> Void)?

    init(manifestURL: URL, fairPlay: FairPlayConfiguration?, probeManifestBeforePlayback: Bool = false,
         validateForPlayback: (@Sendable () async throws -> Void)? = nil) {
        self.manifestURL = manifestURL
        self.fairPlay = fairPlay
        self.probeManifestBeforePlayback = probeManifestBeforePlayback
        self.validateForPlayback = validateForPlayback
    }
}

struct FairPlayConfiguration: Sendable {
    let certificate: Data
    let contentIdentifier: @Sendable (String) throws -> Data
    let licenseTransport: any LicenseTransport
}

protocol PlaybackContextProvider: Sendable {
    func playbackContext() async throws -> PlaybackContext
}

struct LicenseResponse: Sendable {
    let ckc: Data
    let httpStatus: Int?
}

protocol LicenseTransport: Sendable {
    func license(for spc: Data, contentIdentifier: Data) async throws -> LicenseResponse
}

struct PlaybackPreparationError: Error {
    let stage: PlaybackStage
    let cause: any Error
}

struct PlaybackInputError: CustomNSError {
    static let errorDomain = "org.playbacklab.input"
    let errorCode: Int

    static let invalidURL = Self(errorCode: 1)
    static let invalidManifest = Self(errorCode: 2)
    static let missingTestToken = Self(errorCode: 3)
    static let invalidCertificate = Self(errorCode: 4)
    static let invalidKeyIdentifier = Self(errorCode: 5)
    static let emptyLicense = Self(errorCode: 6)
    static let mediaFailed = Self(errorCode: 7)
    static let emptySPC = Self(errorCode: 8)
    static let keyTransactionFailed = Self(errorCode: 9)
    static let mismatchedContext = Self(errorCode: 10)
    static let contextAlreadyRequested = Self(errorCode: 11)
    static func httpStatus(_ status: Int) -> Self { Self(errorCode: status) }
}

final class PlaybackHTTP: NSObject, URLSessionTaskDelegate, Sendable {
    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
        configuration.timeoutIntervalForRequest = 12
        configuration.timeoutIntervalForResource = 25
        return URLSession(configuration: configuration, delegate: PlaybackHTTP(), delegateQueue: nil)
    }()

    static func fetch(_ request: URLRequest) async throws -> (Data, Int) {
        guard let url = request.url, isHTTPS(url) else { throw PlaybackInputError.invalidURL }
        let (data, response) = try await session.data(for: request)
        guard let response = response as? HTTPURLResponse else {
            throw URLError(.badServerResponse)
        }
        guard (200..<300).contains(response.statusCode) else {
            throw PlaybackInputError.httpStatus(response.statusCode)
        }
        return (data, response.statusCode)
    }

    static func isHTTPS(_ url: URL) -> Bool {
        url.scheme?.lowercased() == "https" && url.host != nil && url.user == nil && url.password == nil
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        // The provider supplies final URLs so outbound headers and SPC never follow redirects.
        completionHandler(nil)
    }
}

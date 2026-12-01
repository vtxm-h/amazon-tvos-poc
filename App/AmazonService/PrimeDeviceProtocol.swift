import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Fixed diagnostics only. Credentials and server response bodies never become error text.
enum PrimeDeviceError: String, Error, Equatable, Sendable {
    case loginRejected = "login_rejected"
    case invalidResponse = "invalid_response"
    case sessionExpired = "session_expired"
    case unsupportedMarketplace = "unsupported_marketplace"
    case transport
    case credentialStorage = "credential_storage"
    case challengeRequired = "challenge_required"
    case unexpectedDestination = "unexpected_destination"
    case partialLibrary = "partial_library"
    case invalidContinuation = "invalid_continuation"
}

/// One device registration. Its serial must travel with both its access and refresh tokens.
struct PrimeDeviceSession: Codable, Equatable, Sendable {
    var accessToken: String
    var refreshToken: String
    var deviceID: String
    var expiresAt: Date
    var marketplace: String?
    var signinDomain: String

    init(
        accessToken: String, refreshToken: String, deviceID: String, expiresAt: Date,
        marketplace: String? = nil, signinDomain: String = "amazon.com"
    ) {
        self.accessToken = accessToken
        self.refreshToken = refreshToken
        self.deviceID = deviceID
        self.expiresAt = expiresAt
        self.marketplace = marketplace
        self.signinDomain = signinDomain
    }

    func validate() throws {
        guard PrimeDeviceProfile.validToken(accessToken), PrimeDeviceProfile.validToken(refreshToken),
              deviceID.utf8.count == 32,
              deviceID.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }),
              expiresAt.timeIntervalSince1970.isFinite,
              ["amazon.com", "amazon.de"].contains(signinDomain)
        else { throw PrimeDeviceError.invalidResponse }
    }
}

struct PrimeDeviceHTTPResponse: Sendable {
    let data: Data
    let status: Int
    let headers: [String: String]
    let url: URL

    init(data: Data, status: Int, headers: [String: String] = [:], url: URL) {
        self.data = data
        self.status = status
        self.headers = headers
        self.url = url
    }

    func header(_ name: String) -> String? {
        headers.first { $0.key.caseInsensitiveCompare(name) == .orderedSame }?.value
    }
}

struct PrimeDeviceHTTPTransport: Sendable {
    let send: @Sendable (URLRequest) async throws -> PrimeDeviceHTTPResponse

    init(send: @escaping @Sendable (URLRequest) async throws -> PrimeDeviceHTTPResponse) {
        self.send = send
    }

    static func live() -> Self {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.timeoutIntervalForRequest = 30
        configuration.timeoutIntervalForResource = 45
        let session = URLSession(configuration: configuration, delegate: PrimeDeviceRedirectPolicy(), delegateQueue: nil)
        return Self { request in
            try Task.checkCancellation()
            guard let url = request.url else { throw PrimeDeviceError.unexpectedDestination }
            _ = try PrimeDeviceProfile.checkedURL(url)
            do {
                let (data, response) = try await session.data(for: request)
                try Task.checkCancellation()
                guard let http = response as? HTTPURLResponse, let responseURL = http.url,
                      data.count <= 4 * 1_024 * 1_024 else { throw PrimeDeviceError.invalidResponse }
                _ = try PrimeDeviceProfile.checkedURL(responseURL)
                print("prime_device operation=\(diagnosticOperation(url)) http=\(http.statusCode)")
                let headers = http.allHeaderFields.reduce(into: [String: String]()) { result, field in
                    guard let key = field.key as? String else { return }
                    result[key] = String(describing: field.value)
                }
                return PrimeDeviceHTTPResponse(data: data, status: http.statusCode, headers: headers, url: responseURL)
            } catch {
                if Task.isCancelled || error is CancellationError || (error as? URLError)?.code == .cancelled {
                    throw CancellationError()
                }
                print("prime_device operation=\(diagnosticOperation(url)) result=transport_or_response_error")
                if let fixed = error as? PrimeDeviceError { throw fixed }
                throw PrimeDeviceError.transport
            }
        }
    }

    private static func diagnosticOperation(_ url: URL) -> String {
        switch url.path {
        case "/auth/register": return "register"
        case "/auth/token": return "refresh"
        case "/cdp/usage/v3/GetAppStartupConfig": return "startup"
        case let path where path.hasSuffix("libraryInitial/v2.js"): return "library_initial"
        case let path where path.hasSuffix("libraryNext/v2.js"): return "library_next"
        case let path where path.hasSuffix("android/atf/v3.jstl"): return "detail"
        case "/cdp/catalog/GetPlaybackResources": return "playback_resources"
        case let path where path.hasPrefix("/ap/"): return "signin"
        default: return "service"
        }
    }
}

private final class PrimeDeviceRedirectPolicy: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        // Login redirects are followed explicitly so the one-time authorization code is captured first.
        completionHandler(nil)
    }
}

/// Public reference constants from ScriptGod 01d93d5 (MIT; Tools/PrimeDeviceLogin/SCRIPTGOD_LICENSE.txt).
enum PrimeDeviceProfile {
    static let deviceType = "A43PXU4ZN2AL1"
    static let clientSuffix = "#A1MPSLFC7L5AFK"
    static let appName = "com.amazon.avod.thirdpartyclient"
    static let appVersion = "296016847"
    static let deviceModel = "mdarcy/nvidia/SHIELD Android TV"
    static let osVersion = "NVIDIA/mdarcy/mdarcy:11/RQ1A.210105.003/7094531_2971.7725:user/release-keys"
    static let userAgent = "Dalvik/2.1.0 (Linux; U; Android 11; SHIELD Android TV RQ1A.210105.003)"
    static let marketplaceDE = "A1PA6795UKMFR9"
    static let supportedLocales = "da_DK,de_DE,en_US,en_GB,es_ES,fr_FR,it_IT,ja_JP,ko_KR,nl_NL,pl_PL,pt_BR,pt_PT,ru_RU,sv_SE,tr_TR,zh_CN,zh_TW"
    static let loginHosts: Set<String> = ["www.amazon.com", "amazon.com", "www.amazon.de", "amazon.de"]
    static let apiHosts: Set<String> = ["api.amazon.com", "api.amazon.de", "atv-ps.amazon.com", "atv-ps-eu.amazon.de"]
    static var baseHeaders: [String: String] { ["User-Agent": userAgent, "Accept-Charset": "utf-8"] }
    static var loginHeaders: [String: String] {
        baseHeaders.merging([
            "X-Requested-With": appName, "x-gasc-enabled": "true",
            "Accept": "text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8",
            "Accept-Language": "en-US,en;q=0.9", "Upgrade-Insecure-Requests": "1"
        ]) { _, new in new }
    }

    static func deviceData(_ deviceID: String) -> [String: String] {
        ["domain": "DeviceLegacy", "device_type": deviceType, "device_serial": deviceID,
         "app_name": appName, "app_version": appVersion, "device_model": deviceModel, "os_version": osVersion]
    }

    static func checkedURL(_ url: URL, hosts: Set<String>? = nil) throws -> URL {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: true), parts.scheme == "https",
              let host = parts.host?.lowercased(), (hosts ?? loginHosts.union(apiHosts)).contains(host),
              parts.port == nil || parts.port == 443, parts.user == nil, parts.password == nil,
              !url.absoluteString.unicodeScalars.contains(where: { $0.value < 33 })
        else { throw PrimeDeviceError.unexpectedDestination }
        return url.absoluteURL
    }

    static func validToken(_ value: String) -> Bool {
        !value.isEmpty && value.utf8.allSatisfy { (33...126).contains($0) }
    }

    static func formBody(_ fields: [String: String]) -> Data {
        let safe = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        return Data(fields.keys.sorted().map { key in
            let name = key.addingPercentEncoding(withAllowedCharacters: safe) ?? ""
            let value = fields[key]!.addingPercentEncoding(withAllowedCharacters: safe) ?? ""
            return name + "=" + value
        }.joined(separator: "&").utf8)
    }
}

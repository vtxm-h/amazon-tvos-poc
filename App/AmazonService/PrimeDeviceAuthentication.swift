import Foundation
import CryptoKit
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Native port of the device flow verified by Tools/PrimeDeviceLogin.
/// ScriptGod reference: 01d93d5 (MIT; Tools/PrimeDeviceLogin/SCRIPTGOD_LICENSE.txt).
/// There is deliberately no LWA profile grant in this separate device-registration transaction.
struct PrimeDeviceAuthentication: Sendable {
    let transport: PrimeDeviceHTTPTransport

    init(transport: PrimeDeviceHTTPTransport) { self.transport = transport }

    func signIn(
        email: String, password: String,
        otp: @escaping @Sendable (String?) async throws -> String
    ) async throws -> PrimeDeviceSession {
        try Task.checkCancellation()
        let email = email.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !email.isEmpty, !password.isEmpty else { throw PrimeDeviceError.loginRejected }
        let identity = PrimeDeviceIdentity.fresh()
        var cookies = try PrimeDeviceCookies.seeded()
        var request = makeRequest(try signInURL(identity), headers: PrimeDeviceProfile.loginHeaders)
        var emailSent = false
        var passwordSent = false
        var mfaCount = 0

        for _ in 0..<24 {
            try Task.checkCancellation()
            guard let url = request.url else { throw PrimeDeviceError.invalidResponse }
            if let code = try authorizationCode(url) {
                return try await register(code: code, identity: identity, cookies: cookies)
            }
            cookies.attach(to: &request)
            let response = try await send(request)
            cookies.receive(response)
            if [301, 302, 303, 307, 308].contains(response.status), let location = response.header("Location") {
                let nextURL = try resolveLoginURL(location, relativeTo: url)
                if [307, 308].contains(response.status), request.httpMethod == "POST" {
                    guard sameOrigin(nextURL, url) else { throw PrimeDeviceError.unexpectedDestination }
                    request.url = nextURL
                    request.setValue(nil, forHTTPHeaderField: "Cookie")
                } else {
                    request = makeRequest(nextURL, headers: PrimeDeviceProfile.loginHeaders)
                }
                continue
            }
            guard response.status == 200 else { throw PrimeDeviceError.loginRejected }
            let page = PrimeDeviceHTMLPage(data: response.data)
            if page.authorizationCodes.count == 1, let code = page.authorizationCodes.first {
                return try await register(code: code, identity: identity, cookies: cookies)
            }
            guard page.authorizationCodes.isEmpty else { throw PrimeDeviceError.invalidResponse }
            guard !page.hasCaptcha else { throw PrimeDeviceError.challengeRequired }

            let otpForm = page.forms.first { !$0.hidden && $0.hasInput("otpCode") }
            let candidates = page.forms.filter { !$0.hidden && ($0.hasInput("email") || $0.hasInput("password")) }
            let signInForm = candidates.first { $0.attributes["name"] == "signIn" }
                ?? candidates.first { $0.controls["customerName"] == nil && $0.controls["passwordCheck"] == nil }
            let firstCredentialForm = signInForm != nil && !emailSent && !passwordSent
            // First GET pages contain client-side validation templates. Their text cannot reject
            // credentials that have not yet been submitted. An active OTP form has precedence.
            if page.hasServerError && !firstCredentialForm && otpForm == nil {
                throw PrimeDeviceError.loginRejected
            }

            let form: PrimeDeviceHTMLForm
            var fields: [String: String]
            if let challenge = otpForm {
                mfaCount += 1
                guard mfaCount <= 3 else { throw PrimeDeviceError.challengeRequired }
                form = challenge
                fields = challenge.values
                let message = mfaCount > 1
                    ? "Gib einen neuen Bestätigungscode von Amazon oder deiner Authenticator-App ein."
                    : "Gib den Bestätigungscode von Amazon oder deiner Authenticator-App ein."
                let code = try await otp(message).trimmingCharacters(in: .whitespacesAndNewlines)
                try Task.checkCancellation()
                guard !code.isEmpty else { throw PrimeDeviceError.challengeRequired }
                fields["otpCode"] = code
                fields["rememberDevice"] = ""
            } else if let signInForm {
                form = signInForm
                fields = signInForm.values
                if signInForm.hasInput("password") {
                    guard !passwordSent else { throw PrimeDeviceError.loginRejected }
                    fields["password"] = password
                    passwordSent = true
                } else if emailSent {
                    throw PrimeDeviceError.loginRejected
                }
                fields["email"] = email
                if fields["create"] == nil { fields["create"] = "0" }
                if fields["metadata1"] == nil { fields["metadata1"] = "" }
                emailSent = true
            } else {
                throw PrimeDeviceError.challengeRequired
            }
            guard form.attributes["method"]?.lowercased() == "post" else { throw PrimeDeviceError.invalidResponse }
            let target = try resolveLoginURL(form.attributes["action"] ?? url.absoluteString, relativeTo: url)
            var headers = PrimeDeviceProfile.loginHeaders
            headers["Content-Type"] = "application/x-www-form-urlencoded"
            headers["Origin"] = origin(target)
            headers["Referer"] = url.absoluteString
            request = makeRequest(target, method: "POST", headers: headers, body: PrimeDeviceProfile.formBody(fields))
        }
        throw PrimeDeviceError.challengeRequired
    }

    /// Returns the renewed same-device session. Orchestration persists it before its next operation.
    func refresh(_ session: PrimeDeviceSession) async throws -> PrimeDeviceSession {
        try session.validate()
        try Task.checkCancellation()
        let domain = "api." + session.signinDomain
        guard let url = URL(string: "https://" + domain + "/auth/token") else { throw PrimeDeviceError.invalidResponse }
        var headers = PrimeDeviceProfile.baseHeaders
        headers["Accept-Language"] = "en-US"
        headers["Content-Type"] = "application/x-www-form-urlencoded"
        headers["x-amzn-identity-auth-domain"] = domain
        headers["x-amzn-requestid"] = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        var fields = PrimeDeviceProfile.deviceData(session.deviceID)
        fields["source_token_type"] = "refresh_token"
        fields["requested_token_type"] = "access_token"
        fields["source_token"] = session.refreshToken
        let started = Date()
        let response = try await send(makeRequest(url, method: "POST", headers: headers, body: PrimeDeviceProfile.formBody(fields)))
        if reportsExpiredSession(response) { throw PrimeDeviceError.sessionExpired }
        let token: PrimeDeviceRefreshToken = try decode(response)
        guard PrimeDeviceProfile.validToken(token.accessToken),
              token.refreshToken.map(PrimeDeviceProfile.validToken) ?? true else { throw PrimeDeviceError.invalidResponse }
        var renewed = session
        renewed.accessToken = token.accessToken
        renewed.refreshToken = token.refreshToken ?? session.refreshToken
        renewed.expiresAt = started.addingTimeInterval(token.expiresIn.seconds)
        guard renewed.expiresAt > Date() else { throw PrimeDeviceError.sessionExpired }
        return renewed
    }

    /// Resolves the session's territory after registration, separately from persistence.
    func startup(_ session: PrimeDeviceSession) async throws -> PrimeDeviceSession {
        try session.validate()
        try Task.checkCancellation()
        guard session.expiresAt > Date() else { throw PrimeDeviceError.sessionExpired }
        var components = URLComponents(string: "https://atv-ps.amazon.com/cdp/usage/v3/GetAppStartupConfig")!
        components.percentEncodedQuery = String(data: PrimeDeviceProfile.formBody([
            "deviceTypeID": PrimeDeviceProfile.deviceType, "deviceID": session.deviceID,
            "firmware": "1", "version": "1", "format": "json", "supportedLocales": PrimeDeviceProfile.supportedLocales
        ]), encoding: .utf8)
        guard let url = components.url else { throw PrimeDeviceError.invalidResponse }
        var headers = PrimeDeviceProfile.baseHeaders
        headers["X-Requested-With"] = PrimeDeviceProfile.appName
        headers["Accept"] = "application/json"
        headers["Authorization"] = "Bearer " + session.accessToken
        let response = try await send(makeRequest(url, headers: headers))
        if reportsExpiredSession(response) { throw PrimeDeviceError.sessionExpired }
        let configuration: PrimeDeviceStartup = try decode(response)
        let marketplace = configuration.territoryConfig.avMarketplace
        guard (6...32).contains(marketplace.utf8.count),
              marketplace.utf8.allSatisfy({ (65...90).contains($0) || (48...57).contains($0) })
        else { throw PrimeDeviceError.invalidResponse }
        var resolved = session
        resolved.marketplace = marketplace
        if marketplace == PrimeDeviceProfile.marketplaceDE { resolved.signinDomain = "amazon.de" }
        return resolved
    }

    private func register(code: String, identity: PrimeDeviceIdentity, cookies: PrimeDeviceCookies) async throws -> PrimeDeviceSession {
        try Task.checkCancellation()
        let payload: [String: Any] = [
            "auth_data": ["client_id": identity.clientID, "authorization_code": code,
                          "code_verifier": identity.verifier, "code_algorithm": "SHA-256", "client_domain": "DeviceLegacy"],
            "registration_data": PrimeDeviceProfile.deviceData(identity.deviceID),
            "requested_token_type": ["bearer", "website_cookies"],
            "requested_extensions": ["device_info", "customer_info"],
            "cookies": ["domain": ".amazon.com", "website_cookies": [String]()]
        ]
        var headers = PrimeDeviceProfile.loginHeaders
        headers["Accept"] = "application/json"
        headers["Content-Type"] = "application/json"
        headers["x-amzn-identity-auth-domain"] = "api.amazon.com"
        headers["x-amzn-requestid"] = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        let data = try JSONSerialization.data(withJSONObject: payload)
        var request = makeRequest(URL(string: "https://api.amazon.com/auth/register")!, method: "POST", headers: headers, body: data)
        cookies.attach(to: &request)
        let started = Date()
        let response = try await send(request)
        guard (200..<300).contains(response.status) else { throw PrimeDeviceError.loginRejected }
        let envelope: PrimeDeviceRegistrationEnvelope = try decode(response)
        let token = envelope.response.success.tokens.bearer
        guard PrimeDeviceProfile.validToken(token.accessToken), PrimeDeviceProfile.validToken(token.refreshToken)
        else { throw PrimeDeviceError.invalidResponse }
        let result = PrimeDeviceSession(accessToken: token.accessToken, refreshToken: token.refreshToken,
                                        deviceID: identity.deviceID, expiresAt: started.addingTimeInterval(token.expiresIn.seconds))
        guard result.expiresAt > Date() else { throw PrimeDeviceError.sessionExpired }
        // Do not call startup here: the caller must be able to save this registration first.
        return result
    }

    private func signInURL(_ identity: PrimeDeviceIdentity) throws -> URL {
        let fields = [
            "openid.assoc_handle": "amzn_piv_android_v2_us", "openid.return_to": "https://www.amazon.com/ap/maplanding",
            "openid.oa2.response_type": "code", "openid.oa2.code_challenge_method": "S256",
            "openid.oa2.code_challenge": identity.challenge, "pageId": "amzn_dv_ios_blue",
            "openid.ns.oa2": "http://www.amazon.com/ap/ext/oauth/2", "openid.oa2.client_id": "device:" + identity.clientID,
            "openid.ns.pape": "http://specs.openid.net/extensions/pape/1.0", "openid.oa2.scope": "device_auth_access",
            "openid.mode": "checkid_setup", "openid.identity": "http://specs.openid.net/auth/2.0/identifier_select",
            "openid.ns": "http://specs.openid.net/auth/2.0", "accountStatusPolicy": "P1",
            "openid.claimed_id": "http://specs.openid.net/auth/2.0/identifier_select", "language": "en_US",
            "disableLoginPrepopulate": "0", "openid.pape.max_auth_age": "0"
        ]
        var components = URLComponents(string: "https://www.amazon.com/ap/signin")!
        components.percentEncodedQuery = String(data: PrimeDeviceProfile.formBody(fields), encoding: .utf8)
        guard let url = components.url else { throw PrimeDeviceError.invalidResponse }
        return url
    }

    private func authorizationCode(_ url: URL) throws -> String? {
        _ = try PrimeDeviceProfile.checkedURL(url, hosts: PrimeDeviceProfile.loginHosts)
        guard url.path == "/ap/maplanding" else { return nil }
        let codes = URLComponents(url: url, resolvingAgainstBaseURL: true)?.queryItems?
            .filter { $0.name == "openid.oa2.authorization_code" }.compactMap(\.value) ?? []
        guard codes.count <= 1 else { throw PrimeDeviceError.invalidResponse }
        return codes.first.flatMap { $0.isEmpty ? nil : $0 }
    }

    private func resolveLoginURL(_ value: String, relativeTo url: URL) throws -> URL {
        guard let target = URL(string: value, relativeTo: url)?.absoluteURL else { throw PrimeDeviceError.unexpectedDestination }
        return try PrimeDeviceProfile.checkedURL(target, hosts: PrimeDeviceProfile.loginHosts)
    }

    private func origin(_ url: URL) -> String {
        "https://" + (url.host ?? "") + (url.port.map { ":" + String($0) } ?? "")
    }

    private func sameOrigin(_ first: URL, _ second: URL) -> Bool {
        first.scheme == second.scheme && first.host == second.host && (first.port ?? 443) == (second.port ?? 443)
    }

    private func makeRequest(_ url: URL, method: String = "GET", headers: [String: String], body: Data? = nil) -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.httpBody = body
        request.allHTTPHeaderFields = headers
        return request
    }

    private func send(_ request: URLRequest) async throws -> PrimeDeviceHTTPResponse {
        try Task.checkCancellation()
        guard let url = request.url else { throw PrimeDeviceError.unexpectedDestination }
        _ = try PrimeDeviceProfile.checkedURL(url)
        do {
            let response = try await transport.send(request)
            try Task.checkCancellation()
            _ = try PrimeDeviceProfile.checkedURL(response.url)
            guard sameOrigin(url, response.url), response.data.count <= 4 * 1_024 * 1_024 else {
                throw PrimeDeviceError.invalidResponse
            }
            return response
        } catch {
            if Task.isCancelled || error is CancellationError || (error as? URLError)?.code == .cancelled { throw CancellationError() }
            if let fixed = error as? PrimeDeviceError { throw fixed }
            throw PrimeDeviceError.transport
        }
    }

    private func decode<T: Decodable>(_ response: PrimeDeviceHTTPResponse) throws -> T {
        guard (200..<300).contains(response.status) else { throw PrimeDeviceError.invalidResponse }
        do { return try JSONDecoder().decode(T.self, from: response.data) }
        catch { throw PrimeDeviceError.invalidResponse }
    }

    private func reportsExpiredSession(_ response: PrimeDeviceHTTPResponse) -> Bool {
        if response.status == 401 { return true }
        guard let object = (try? JSONSerialization.jsonObject(with: response.data)) as? [String: Any] else { return false }
        let envelope = (object["response"] as? [String: Any]) ?? object
        let error = envelope["error"]
        let codes: [String]
        if let text = error as? String { codes = [text] }
        else if let fields = error as? [String: Any] { codes = [fields["code"] as? String, fields["type"] as? String].compactMap { $0 } }
        else { codes = [] }
        return codes.contains { ["invalid_grant", "invalid_token", "expired_token"].contains($0.lowercased()) }
    }
}

struct PrimeDeviceIdentity {
    let deviceID: String
    let verifier: String
    var clientID: String { (deviceID + PrimeDeviceProfile.clientSuffix).utf8.map { String(format: "%02x", $0) }.joined() }
    var challenge: String { Self.base64URL(Data(SHA256.hash(data: Data(verifier.utf8)))) }

    static func fresh() -> Self {
        Self(deviceID: UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased(),
             verifier: base64URL(randomBytes(32)))
    }

    static func randomBytes(_ count: Int) -> Data {
        var random = SystemRandomNumberGenerator()
        return Data((0..<count).map { _ in UInt8.random(in: 0...255, using: &random) })
    }

    private static func base64URL(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
}

private struct PrimeDeviceExpiry: Decodable {
    let seconds: TimeInterval
    init(from decoder: Decoder) throws {
        let value = try decoder.singleValueContainer()
        let number: Int64
        if let integer = try? value.decode(Int64.self) { number = integer }
        else if let text = try? value.decode(String.self), !text.isEmpty,
                text.utf8.allSatisfy({ (48...57).contains($0) }), let integer = Int64(text) { number = integer }
        else { throw PrimeDeviceError.invalidResponse }
        guard number > 0 else { throw PrimeDeviceError.invalidResponse }
        seconds = TimeInterval(number)
    }
}

private struct PrimeDeviceRegistrationEnvelope: Decodable {
    let response: Reply
    struct Reply: Decodable { let success: Success }
    struct Success: Decodable { let tokens: Tokens }
    struct Tokens: Decodable { let bearer: Bearer }
    struct Bearer: Decodable {
        let accessToken: String
        let refreshToken: String
        let expiresIn: PrimeDeviceExpiry
        enum CodingKeys: String, CodingKey {
            case accessToken = "access_token", refreshToken = "refresh_token", expiresIn = "expires_in"
        }
    }
}

private struct PrimeDeviceRefreshToken: Decodable {
    let accessToken: String
    let refreshToken: String?
    let expiresIn: PrimeDeviceExpiry
    enum CodingKeys: String, CodingKey {
        case accessToken = "access_token", refreshToken = "refresh_token", expiresIn = "expires_in"
    }
}

private struct PrimeDeviceStartup: Decodable {
    let territoryConfig: Territory
    struct Territory: Decodable { let avMarketplace: String }
}

/// Isolated, in-memory cookies for a single login. Service operations use the resulting bearer.
private struct PrimeDeviceCookies {
    private var values: [String: HTTPCookie] = [:]

    static func seeded() throws -> Self {
        let metadata: [String: Any] = [
            "device_registration_data": ["software_version": "130050002"],
            "app_identifier": [
                "package": PrimeDeviceProfile.appName,
                "SHA-256": ["2f19adeb284eb36f7f07786152b9a1d14b21653203ad0b04ebbf9c73ab6d7625"],
                "app_version": "351003955", "app_version_name": "3.0.351.3955",
                "app_sms_hash": "e0kK4QFSWp0", "map_version": "MAPAndroidLib-1.3.14913.0"
            ],
            "app_info": ["auto_pv": 0, "auto_pv_with_smsretriever": 0, "smartlock_supported": 0, "permission_runtime_grant": 0]
        ]
        let seed = ["frc": PrimeDeviceIdentity.randomBytes(313).base64EncodedString(),
                    "map-md": try JSONSerialization.data(withJSONObject: metadata).base64EncodedString(), "sid": ""]
        var jar = Self()
        for (name, value) in seed {
            guard let cookie = HTTPCookie(properties: [
                .name: name, .value: value, .domain: ".amazon.com", .path: "/", .secure: "TRUE",
                .expires: Date().addingTimeInterval(86_400)
            ]) else { throw PrimeDeviceError.invalidResponse }
            jar.values[jar.key(cookie)] = cookie
        }
        return jar
    }

    func attach(to request: inout URLRequest) {
        guard let url = request.url, let host = url.host?.lowercased() else { return }
        let path = url.path.isEmpty ? "/" : url.path
        let cookies = values.values.filter { cookie in
            let domain = cookie.domain.lowercased()
            let parent = domain.hasPrefix(".") ? String(domain.dropFirst()) : domain
            let hostMatches = host == parent || (domain.hasPrefix(".") && host.hasSuffix("." + parent))
            let pathMatches = path == cookie.path || (path.hasPrefix(cookie.path)
                && (cookie.path.hasSuffix("/") || path.dropFirst(cookie.path.count).first == "/"))
            return hostMatches && pathMatches && (cookie.expiresDate == nil || cookie.expiresDate! > Date())
                && (!cookie.isSecure || url.scheme == "https")
        }.sorted { $0.path.count > $1.path.count }
        request.setValue(nil, forHTTPHeaderField: "Cookie")
        for (name, value) in HTTPCookie.requestHeaderFields(with: cookies) { request.setValue(value, forHTTPHeaderField: name) }
    }

    mutating func receive(_ response: PrimeDeviceHTTPResponse) {
        guard let host = response.url.host?.lowercased() else { return }
        for cookie in HTTPCookie.cookies(withResponseHeaderFields: response.headers, for: response.url) {
            let domain = cookie.domain.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
            guard host == domain || host.hasSuffix("." + domain) else { continue }
            if let expiry = cookie.expiresDate, expiry <= Date() { values.removeValue(forKey: key(cookie)) }
            else { values[key(cookie)] = cookie }
        }
    }

    private func key(_ cookie: HTTPCookie) -> String { cookie.domain.lowercased() + "|" + cookie.path + "|" + cookie.name }
}

struct PrimeDeviceHTMLForm {
    let attributes: [String: String]
    let hidden: Bool
    var values: [String: String] = [:]
    var controls: [String: String] = [:]
    func hasInput(_ name: String) -> Bool { controls[name].map { $0 != "hidden" } ?? false }
}

/// A small HTML tokenizer, not an XML parser. Quotes, attribute order, boolean attributes,
/// comments, unquoted values and entity-encoded hidden fields are handled independently.
struct PrimeDeviceHTMLPage {
    private(set) var forms: [PrimeDeviceHTMLForm] = []
    private(set) var authorizationCodes: Set<String> = []
    private(set) var hasCaptcha = false
    private(set) var hasServerError = false
    private var stack: [Element] = []
    private static let voidTags: Set<String> = ["area", "base", "br", "col", "embed", "hr", "img", "input", "link", "meta", "param", "source", "track", "wbr"]
    private struct Element { let tag: String; let hidden: Bool; let error: Bool; let form: Int? }

    init(data: Data) {
        let bytes = [UInt8](data)
        var index = 0
        while index < bytes.count {
            if bytes[index] != 60 {
                let start = index
                while index < bytes.count && bytes[index] != 60 { index += 1 }
                if let element = stack.last, element.error && !element.hidden,
                   !String(decoding: bytes[start..<index], as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    hasServerError = true
                }
                continue
            }
            if index + 3 < bytes.count && bytes[index..<(index + 4)].elementsEqual([60, 33, 45, 45]) {
                index += 4
                while index + 2 < bytes.count && !bytes[index..<(index + 3)].elementsEqual([45, 45, 62]) { index += 1 }
                index = min(bytes.count, index + 3)
                continue
            }
            let start = index + 1
            index = start
            var quote: UInt8?
            while index < bytes.count {
                let byte = bytes[index]
                if let current = quote { if byte == current { quote = nil } }
                else if byte == 34 || byte == 39 { quote = byte }
                else if byte == 62 { break }
                index += 1
            }
            guard index < bytes.count else { break }
            let token = Array(bytes[start..<index])
            index += 1
            let info = Self.tag(token)
            guard !info.name.isEmpty else { continue }
            if info.closing {
                if let match = stack.lastIndex(where: { $0.tag == info.name }) { stack.removeSubrange(match...) }
                continue
            }
            startElement(info.name, attributes: info.attributes, selfClosing: info.selfClosing)
            if ["script", "style"].contains(info.name), !info.selfClosing {
                // Raw-text elements may contain apparent HTML inside JavaScript/CSS strings.
                let closing = Array(("</" + info.name).utf8)
                while index + closing.count <= bytes.count {
                    let candidate = bytes[index..<(index + closing.count)].map { (65...90).contains($0) ? $0 + 32 : $0 }
                    if candidate == closing { break }
                    index += 1
                }
                if index + closing.count > bytes.count { index = bytes.count }
            }
        }
    }

    private mutating func startElement(_ tag: String, attributes: [String: String], selfClosing: Bool) {
        let classes = Set((attributes["class"] ?? "").split(whereSeparator: \.isWhitespace).map(String.init))
        let style = (attributes["style"] ?? "").filter { !$0.isWhitespace }.lowercased()
        let hidden = (stack.last?.hidden ?? false) || attributes["hidden"] != nil
            || attributes["aria-hidden"]?.lowercased() == "true"
            || !classes.isDisjoint(with: ["aok-hidden", "a-hidden", "aok-invisible"])
            || style.contains("display:none") || style.contains("visibility:hidden")
            || ["script", "style", "template", "noscript"].contains(tag)
        let error = (stack.last?.error ?? false) || ["auth-error-message-box", "auth-error-message-id", "ap_error_page_message"].contains(attributes["id"] ?? "")
        var form = stack.last?.form
        if tag == "form" {
            form = forms.count
            forms.append(PrimeDeviceHTMLForm(attributes: attributes, hidden: hidden))
        }
        if !hidden && ["input", "img", "form"].contains(tag) {
            let marker = ["id", "name", "src", "action"].compactMap { attributes[$0] }.joined(separator: " ").lowercased()
            if marker.contains("captcha") { hasCaptcha = true }
        }
        if tag == "input" {
            let type = (attributes["type"] ?? "text").lowercased()
            if !hidden, type == "hidden", ["openid.oa2.authorization_code", "authorization_code"].contains(attributes["name"] ?? ""),
               let value = attributes["value"], !value.isEmpty { authorizationCodes.insert(value) }
            if let form, let name = attributes["name"], !name.isEmpty {
                if !hidden && attributes["disabled"] == nil { forms[form].controls[name] = type }
                if attributes["disabled"] == nil && !["submit", "button", "image", "file", "reset"].contains(type)
                    && (!["checkbox", "radio"].contains(type) || attributes["checked"] != nil) {
                    forms[form].values[name] = attributes["value"] ?? ""
                }
            }
        }
        if !Self.voidTags.contains(tag) && !selfClosing { stack.append(Element(tag: tag, hidden: hidden, error: error, form: form)) }
    }

    private static func tag(_ bytes: [UInt8]) -> (name: String, closing: Bool, selfClosing: Bool, attributes: [String: String]) {
        var index = 0
        func space(_ value: UInt8) -> Bool { [9, 10, 12, 13, 32].contains(value) }
        while index < bytes.count && space(bytes[index]) { index += 1 }
        let closing = index < bytes.count && bytes[index] == 47
        if closing { index += 1 }
        while index < bytes.count && space(bytes[index]) { index += 1 }
        let start = index
        while index < bytes.count && ((65...90).contains(bytes[index]) || (97...122).contains(bytes[index])
            || (48...57).contains(bytes[index]) || [45, 58].contains(bytes[index])) { index += 1 }
        guard index > start else { return ("", false, false, [:]) }
        let name = String(decoding: bytes[start..<index], as: UTF8.self).lowercased()
        var attributes: [String: String] = [:]
        var selfClosing = false
        while index < bytes.count {
            while index < bytes.count && space(bytes[index]) { index += 1 }
            guard index < bytes.count else { break }
            if bytes[index] == 47 { selfClosing = true; index += 1; continue }
            let nameStart = index
            while index < bytes.count && !space(bytes[index]) && ![61, 47].contains(bytes[index]) { index += 1 }
            guard index > nameStart else { index += 1; continue }
            let attribute = String(decoding: bytes[nameStart..<index], as: UTF8.self).lowercased()
            while index < bytes.count && space(bytes[index]) { index += 1 }
            var value = ""
            if index < bytes.count && bytes[index] == 61 {
                index += 1
                while index < bytes.count && space(bytes[index]) { index += 1 }
                if index < bytes.count && (bytes[index] == 34 || bytes[index] == 39) {
                    let quote = bytes[index]
                    index += 1
                    let valueStart = index
                    while index < bytes.count && bytes[index] != quote { index += 1 }
                    value = String(decoding: bytes[valueStart..<index], as: UTF8.self)
                    if index < bytes.count { index += 1 }
                } else {
                    let valueStart = index
                    while index < bytes.count && !space(bytes[index]) { index += 1 }
                    value = String(decoding: bytes[valueStart..<index], as: UTF8.self)
                }
            }
            if attributes[attribute] == nil { attributes[attribute] = decodeEntities(value) }
        }
        return (name, closing, selfClosing, attributes)
    }

    private static func decodeEntities(_ text: String) -> String {
        let pattern = "&(#(?:[xX][0-9a-fA-F]+|[0-9]+)|[A-Za-z][A-Za-z0-9]+);"
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return text }
        let source = text as NSString
        let result = NSMutableString(string: text)
        let names = ["amp": "&", "quot": "\"", "apos": "'", "lt": "<", "gt": ">", "nbsp": "\u{00a0}"]
        for match in regex.matches(in: text, range: NSRange(location: 0, length: source.length)).reversed() {
            let entity = source.substring(with: match.range(at: 1))
            var replacement = names[entity]
            if entity.hasPrefix("#x") || entity.hasPrefix("#X") {
                if let number = UInt32(entity.dropFirst(2), radix: 16), let scalar = UnicodeScalar(number) { replacement = String(scalar) }
            } else if entity.hasPrefix("#") {
                if let number = UInt32(entity.dropFirst()), let scalar = UnicodeScalar(number) { replacement = String(scalar) }
            }
            if let replacement { result.replaceCharacters(in: match.range, with: replacement) }
        }
        return result as String
    }
}

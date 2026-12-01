import AVFoundation
import Foundation
import Security

private struct BrowserMessage: Decodable {
    let type: String
    let run: UUID
    let attempt: UUID?
    let id: UUID?
    let marker: String?
    let manifest: URL?
    let certificate: Data?
    let keys: [String]?
    let duration: Double?
    let ckc: String?
    let httpStatus: Int?
}

enum TrialFailure: Error {
    case expired, rejected, timeout
}

actor SafariLicenseChannel: LicenseTransport {
    private struct Ticket {
        let spc: Data
        let created: Date
        var delivered = false
    }

    private var tickets: [UUID: Ticket] = [:]
    private var answers: [UUID: (Int, Data?)] = [:]
    private let expires: Date

    init(expires: Date) { self.expires = expires }

    func license(for spc: Data, contentIdentifier: Data) async throws -> LicenseResponse {
        guard expires > Date(), !spc.isEmpty, spc.count <= 24_000, tickets.count < 6 else {
            throw TrialFailure.expired
        }
        let id = UUID()
        tickets[id] = Ticket(spc: spc, created: Date())
        defer { tickets.removeValue(forKey: id); answers.removeValue(forKey: id) }
        for _ in 0..<90 {
            if let (status, data) = answers.removeValue(forKey: id) {
                guard status != 0 else { throw TrialLicenseFailure(issue: .browserTransport) }
                guard (200..<300).contains(status) else {
                    throw TrialLicenseFailure(issue: .providerHTTP, httpStatus: status)
                }
                guard let data, !data.isEmpty else {
                    throw TrialLicenseFailure(issue: .missingCKC, httpStatus: status)
                }
                return LicenseResponse(ckc: data, httpStatus: status)
            }
            guard expires > Date() else { throw TrialLicenseFailure(issue: .expired) }
            try await Task.sleep(for: .milliseconds(200))
        }
        throw TrialLicenseFailure(issue: .replyDeadline)
    }

    func next() -> [String: String] {
        guard let (id, ticket) = tickets.filter({ !$0.value.delivered })
            .min(by: { $0.value.created < $1.value.created }) else { return ["status": "idle"] }
        tickets[id]?.delivered = true
        return ["status": "challenge", "id": id.uuidString, "spc": ticket.spc.base64EncodedString()]
    }

    func accept(id: UUID, status: Int, data: Data?) -> Bool {
        guard tickets[id]?.delivered == true, answers[id] == nil,
              data?.count ?? 0 <= 24_000, status == 0 || (100...599).contains(status) else { return false }
        answers[id] = (status, data)
        return true
    }
}

@MainActor
final class PrimeBridge {
    private struct Attempt {
        let id: UUID
        let transport: SafariLicenseChannel
    }

    private static let markers = Set([
        "armed", "main_clicked", "main_click_untrusted", "resource_http_200", "original_license_http_200",
        "explicit_preview", "material_unconfirmed", "duration_below_window", "duration_above_window",
        "title_unconfirmed", "manifest_unconfirmed",
        "certificate_unconfirmed", "keys_unconfirmed", "session_unconfirmed", "ambiguous_context",
        "observation_unavailable", "request_body_unavailable", "injection_failed",
    ])
    private let expire: Date
    private let tvSession: TVRelaySession
    private var tvServer: TrialRelayServer?
    private var listener: BridgeListener?
    private var run: UUID?
    private var attempt: Attempt?
    private var mainClicked = false
    private var liveMarkers: Set<String> = []
    private let report: @MainActor (String) -> Void

    init(report: @escaping @MainActor (String) -> Void) {
        let expire = Date().addingTimeInterval(145)
        self.expire = expire
        self.tvSession = TVRelaySession(expires: expire)
        self.report = report
    }

    func start() throws {
        guard let directory = Bundle.main.resourceURL else { throw TrialRelayError.invalidPairing }
        let pairing = try TrialPairing.load(from: directory)
        let session = tvSession
        let server = try TrialRelayServer(pairing: pairing, directory: directory) { request in
            await session.respond(request)
        }
        let listener = try BridgeListener(path: BridgeSocket.groupPath()) { [weak self] data in
            guard let self else { return Data() }
            return await self.respond(to: data)
        }
        self.listener = listener
        self.tvServer = server
        let report = self.report
        listener.start {} onFailure: {
            Task { @MainActor in report("Der lokale App-Gruppen-Kanal konnte nicht starten.") }
        }
        server.start {
            Task { @MainActor in report("Bereit. Apple TV verbinden und Safari-Erweiterung am Filmtab starten.") }
        } onError: {
            Task { @MainActor in report("Der verschlüsselte Apple-TV-Kanal konnte nicht starten.") }
        }
    }

    func stop() {
        listener = nil
        tvServer = nil
        attempt = nil
        let tvSession = self.tvSession
        Task { await tvSession.close() }
    }

    private func respond(to data: Data) async -> Data {
        let response = await responseFields(to: data)
        return (try? JSONSerialization.data(withJSONObject: response)) ?? Data()
    }

    private func responseFields(to data: Data) async -> [String: String] {
        let denied = ["status": "denied"]
        guard Date() < expire, data.count < BridgeSocket.maxBytes,
              let message = try? JSONDecoder().decode(BrowserMessage.self, from: data) else { return denied }
        if message.type == "arm", run == nil {
            run = message.run
            report("Filmtab verbunden. Hauptfilm in Safari starten.")
            return ["status": "armed"]
        }
        guard run == message.run else { return denied }
        switch message.type {
        case "marker":
            guard let marker = message.marker, Self.markers.contains(marker) else { return denied }
            if marker == "main_clicked" { mainClicked = true }
            if liveMarkers.insert(marker).inserted {
                report(liveMarkers.sorted().joined(separator: " · "))
            }
            return ["status": "accepted"]
        case "feature":
            guard mainClicked, attempt == nil, let id = message.attempt,
                  let manifest = message.manifest, Self.isMediaURL(manifest),
                  let certificate = message.certificate, certificate.count <= 15_000,
                  SecCertificateCreateWithData(nil, certificate as CFData) != nil,
                  let keys = message.keys, (1...12).contains(keys.count),
                  keys.allSatisfy({ $0.count <= 1_006 && (try? FairPlayKeyHandler.keyURI(from: $0)) != nil }),
                  let duration = message.duration, (6_284_000...6_464_000).contains(duration) else {
                report("Hauptfilm-Kontext verworfen.")
                return denied
            }
            let transport = SafariLicenseChannel(expires: expire)
            attempt = Attempt(id: id, transport: transport)
            let descriptor = TrialDescriptor(id: id, manifest: manifest, certificate: certificate,
                                             keys: keys, catalogASIN: "B0C9W51YD9")
            guard await tvSession.publish(descriptor, provider: transport) else { return denied }
            report("Hauptfilm-Kontext liegt für das Apple TV bereit.")
            return ["status": "accepted"]
        case "poll":
            guard let attempt, attempt.id == message.attempt else { return denied }
            return await attempt.transport.next()
        case "license":
            guard let attempt, attempt.id == message.attempt, let id = message.id, let status = message.httpStatus else {
                return denied
            }
            let ckc = message.ckc.flatMap { Data(base64Encoded: $0) }
            guard await attempt.transport.accept(id: id, status: status, data: ckc) else {
                report("Safari-Lizenzantwort ließ sich keinem offenen TV-Abruf zuordnen.")
                return denied
            }
            if status == 0 { report("TV-Lizenzanfrage im Browser gescheitert.") }
            else if (200..<300).contains(status), ckc == nil {
                report("TV-Lizenzanfrage: HTTP \(status), Lizenzdaten fehlen oder sind ungültig.")
            } else { report("TV-Lizenzanfrage: HTTP \(status).") }
            return ["status": "accepted"]
        default:
            return denied
        }
    }

    private static func isMediaURL(_ url: URL) -> Bool {
        guard PlaybackHTTP.isHTTPS(url), url.port == nil, url.fragment == nil,
              url.pathExtension.lowercased() == "m3u8", url.absoluteString.utf8.count <= 8192,
              let host = url.host?.lowercased() else { return false }
        return [".pv-cdn.net", ".akamaized.net", ".akamaihd.net", ".fastly-edge.com"].contains { host.hasSuffix($0) }
    }
}

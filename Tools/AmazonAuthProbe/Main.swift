import Foundation

@main
struct AmazonAuthProbeMain {
    static func main() async {
        let arguments = Array(CommandLine.arguments.dropFirst())
        if arguments == ["--gate-status"] {
            print("gate_1a=NOT_TESTED")
            print(PrimeServiceGate.current.line)
            return
        }
        guard arguments == ["--login"] || arguments == ["--public-checks"] else {
            print("Aufruf: amazon-auth-probe --gate-status | --public-checks | --login")
            exit(2)
        }
        let session = LWAHTTPSession.create()
        let probe = LWADeviceProbe(send: { request in
            let (body, response) = try await session.data(for: request)
            guard let response = response as? HTTPURLResponse else { throw LWAResult.transportFailed }
            return (body, response.statusCode)
        }, report: { print($0.line) })
        do {
            if arguments == ["--public-checks"] {
                try await probe.publicChecks()
                print("gate_1a=NOT_TESTED")
                print(PrimeServiceGate.current.line)
            } else {
                let evidence = try await login(using: probe)
                print("gate_1a=PASS evidence=authenticated_lwa_profile requested_scope=\(LWADeviceProbe.scope)")
                print(evidence.line)
                print(PrimeServiceGate.current.line)
                print("local_session=ended")
            }
            session.finishTasksAndInvalidate()
        } catch {
            session.invalidateAndCancel()
            let result = (error as? LWAResult) ?? (error is CancellationError ? .cancelled : .transportFailed)
            print("probe_result=\(result.rawValue)")
            if arguments == ["--login"], result == .missingClient || result == .displayUnavailable {
                print("gate_1a=BLOCKED")
            }
            print(PrimeServiceGate.current.line)
            exit(1)
        }
    }

    private static func login(using probe: LWADeviceProbe) async throws -> LWAIdentityEvidence {
        guard let clientID = ProcessInfo.processInfo.environment["FAIRPLAYPOC_LWA_DEVICE_CLIENT_ID"],
              !clientID.isEmpty else { throw LWAResult.missingClient }
        // Amazon's one-time user pairing code belongs on the interactive display.
        // Standard output contains only the sanitized protocol report.
        guard let terminal = FileHandle(forWritingAtPath: "/dev/tty") else { throw LWAResult.displayUnavailable }
        defer { try? terminal.close() }
        return try await probe.run(clientID: clientID) { prompt in
            let message = """
            Öffne auf deinem zweiten Gerät: \(prompt.verificationURI.absoluteString)
            Kopplungscode: \(prompt.userCode)
            Melde dich dort bei Amazon an und bestätige die Freigabe für deine App.
            Abbruch hier mit Ctrl-C.

            """
            do { try terminal.write(contentsOf: Data(message.utf8)) }
            catch { throw LWAResult.displayUnavailable }
        }
    }
}

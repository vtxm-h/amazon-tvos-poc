import SwiftUI

@MainActor
struct AmazonAccountView: View {
    let client: AmazonServiceClient
    let status: AmazonAccountStatus
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 28) {
            Text("Amazon-Konto").font(.largeTitle).accessibilityAddTraits(.isHeader)
            Text(message).accessibilityIdentifier("amazon-account-status")
            if case let .authenticating(.some(prompt)) = status {
                Text("Öffne \(prompt.verificationURI.absoluteString) auf deinem Handy oder Computer.")
                Text(prompt.userCode).font(.system(.title, design: .monospaced))
                    .accessibilityIdentifier("amazon-verification-code")
            }
            HStack(spacing: 24) {
                switch status {
                case .signedOut, .sessionExpired, .authorizationRejected, .failed:
                    if client.canSignIn {
                        Button("Mit Amazon anmelden") { Task { await client.signIn() } }
                        if status != .signedOut {
                            Button("Sitzung wiederherstellen") { Task { await client.restore() } }
                            Button("Abmelden") { Task { await client.signOut() } }
                        }
                    }
                case .authenticating, .authorizingService:
                    Button("Abbrechen") { Task { await client.signOut() } }
                case .accountAuthenticated, .serviceAuthorized:
                    Button("Abmelden") { Task { await client.signOut() } }
                }
                Button("Zurück") { dismiss() }
            }
        }
        .padding(64)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    private var message: String {
        switch status {
        case .signedOut:
            return client.canSignIn ? "Du bist abgemeldet." : "Die App hat noch keine eigene Login-with-Amazon-Gerätekennung."
        case .authenticating(nil): return "Amazon-Anmeldung wird vorbereitet."
        case .authenticating(.some): return "Bestätige die Kontoanmeldung bei Amazon."
        case .accountAuthenticated: return "Amazon-Konto bestätigt. Prime-Video-Dienstzugriff ist noch nicht eingerichtet."
        case .authorizingService: return "Prime-Video-Dienstzugriff wird geprüft."
        case .serviceAuthorized: return "Prime-Video-Dienstzugriff für Amazon.de ist aktiv."
        case .sessionExpired: return "Die Sitzung ist abgelaufen."
        case .authorizationRejected: return "Die Anmeldung oder Dienstfreigabe wurde abgelehnt."
        case .failed(.credentialStorage): return "Die Sitzung konnte im Schlüsselbund nicht verarbeitet werden."
        case .failed(.invalidResponse): return "Die Antwort konnte der App oder dem Konto nicht zugeordnet werden."
        case .failed: return "Der Amazon-Zugriff ist zurzeit nicht verfügbar."
        }
    }
}

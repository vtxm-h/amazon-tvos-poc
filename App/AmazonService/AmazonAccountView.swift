import SwiftUI

@MainActor
struct AmazonAccountView: View {
    let client: PrimeDeviceClient
    let status: PrimeDeviceAccountStatus
    @Environment(\.dismiss) private var dismiss
    @State private var email = ""
    @State private var password = ""
    @State private var otp = ""
    @State private var submittingCredentials = false
    @State private var submittingOTP = false

    var body: some View {
        VStack(alignment: .leading, spacing: 28) {
            Text("Amazon-Konto").font(.largeTitle).accessibilityAddTraits(.isHeader)
            Text(message)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("amazon-account-status")

            if acceptsCredentials {
                VStack(alignment: .leading, spacing: 18) {
                    TextField("Amazon-E-Mail", text: $email)
                        .textContentType(.username)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .accessibilityIdentifier("amazon-email")
                    SecureField("Amazon-Passwort", text: $password)
                        .textContentType(.password)
                        .onSubmit { signIn() }
                        .accessibilityIdentifier("amazon-password")
                }
                .frame(maxWidth: 1000)
            }
            if case let .awaitingOTP(hint) = status {
                if let hint, !hint.isEmpty {
                    Text(hint).font(.callout).fixedSize(horizontal: false, vertical: true)
                }
                SecureField("Amazon-Bestätigungscode", text: $otp)
                    .textContentType(.oneTimeCode)
                    .onSubmit { submitOTP() }
                    .frame(maxWidth: 1000)
                    .accessibilityIdentifier("amazon-otp")
            }
            if status == .signingIn || status == .restoring {
                ProgressView()
            }

            HStack(spacing: 24) {
                if acceptsCredentials {
                    Button("Mit Amazon anmelden", action: signIn)
                        .disabled(email.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                  || password.isEmpty || submittingCredentials)
                        .accessibilityIdentifier("amazon-sign-in")
                    if status != .signedOut {
                        Button("Sitzung wiederherstellen") { Task { await client.restore() } }
                    }
                }
                switch status {
                case .awaitingOTP:
                    Button("Code bestätigen", action: submitOTP)
                        .disabled(otp.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || submittingOTP)
                        .accessibilityIdentifier("amazon-submit-otp")
                    Button("Abbrechen") { Task { await client.cancelSignIn() } }
                case .signingIn:
                    Button("Abbrechen") { Task { await client.cancelSignIn() } }
                case .signedIn, .sessionExpired, .failed:
                    Button("Abmelden") { Task { await client.signOut() } }
                case .signedOut, .restoring:
                    EmptyView()
                }
                Button("Zurück") { dismiss() }
            }
        }
        .padding(64)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .onChange(of: status) { _, value in
            submittingOTP = false
            if value == .signedIn {
                email = ""
                password = ""
                otp = ""
            }
        }
        .onDisappear {
            password = ""
            otp = ""
            switch status {
            case .signingIn, .awaitingOTP:
                Task { await client.cancelSignIn() }
            default:
                break
            }
        }
    }

    private var acceptsCredentials: Bool {
        switch status {
        case .signedOut, .sessionExpired, .failed: return true
        default: return false
        }
    }

    private func signIn() {
        let address = email.trimmingCharacters(in: .whitespacesAndNewlines)
        guard acceptsCredentials, !address.isEmpty, !password.isEmpty, !submittingCredentials else { return }
        let enteredPassword = password
        password = ""
        submittingCredentials = true
        Task {
            await client.signIn(email: address, password: enteredPassword)
            submittingCredentials = false
        }
    }

    private func submitOTP() {
        guard case .awaitingOTP = status, !submittingOTP else { return }
        let code = otp.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !code.isEmpty else { return }
        otp = ""
        submittingOTP = true
        Task {
            await client.submitOTP(code)
            submittingOTP = false
        }
    }

    private var message: String {
        switch status {
        case .signedOut: return "Du bist abgemeldet. Melde dich mit deinem Amazon-Konto an."
        case .signingIn: return "Die Amazon-Anmeldung wird verarbeitet."
        case .awaitingOTP: return "Gib den aktuellen Bestätigungscode aus deiner Authenticator-App oder von Amazon ein."
        case .restoring: return "Deine gespeicherte Amazon-Sitzung wird wiederhergestellt."
        case .signedIn: return "Du bist bei Amazon.de angemeldet."
        case .sessionExpired: return "Die gespeicherte Sitzung ist abgelaufen. Melde dich erneut an."
        case .failed(.loginRejected): return "Amazon hat die Anmeldung nicht akzeptiert. Bitte prüfe deine Anmeldedaten."
        case .failed(.credentialStorage): return "Die Gerätesitzung konnte im Schlüsselbund nicht verarbeitet werden."
        case .failed(.unsupportedMarketplace): return "Dieses Konto wurde keinem deutschen Prime-Video-Marktplatz zugeordnet."
        case .failed(.challengeRequired): return "Amazon verlangt einen zusätzlichen Bestätigungsschritt, den diese App noch nicht anzeigen kann."
        case .failed(.partialLibrary), .failed(.invalidContinuation): return "Die Amazon-Bibliothek konnte nicht vollständig geladen werden. Bitte erneut versuchen."
        case .failed: return "Der Amazon-Zugriff ist zurzeit nicht verfügbar. Bitte erneut versuchen."
        }
    }
}

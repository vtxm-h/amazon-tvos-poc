import AVFoundation
import AVKit
import SwiftUI

@main
@MainActor
struct FairPlayPOCApp: App {
    @State private var client: PrimeDeviceClient
    @State private var accountStatus = PrimeDeviceAccountStatus.signedOut
    @State private var showsAccount = false
    #if DEBUG
    @State private var axinomLibrarySession = AxinomLibraryFixture.playbackSession()
    #endif

    init() {
        #if DEBUG
        if Self.metadataASIN != nil {
            // Use this installation's normal rotation path; a diagnostic failure must
            // never delete its stored registration. This run has no SPC callback.
            let store = PrimeDeviceCredentialStore.keychain()
            _client = State(initialValue: PrimeDeviceClient(transport: .live(),
                credentials: PrimeDeviceCredentialStore(read: store.read, save: store.save, remove: {})))
            return
        }
        #endif
        _client = State(initialValue: PrimeDeviceClient.live())
    }

    var body: some Scene {
        WindowGroup {
            ZStack {
                #if DEBUG
                if let asin = Self.metadataASIN {
                    DeviceMetadataCheck(client: client, asin: asin, catalogGTI: Self.metadataGTI)
                } else if usesAxinomLibrary {
                    LibraryView(
                        repository: AxinomLibraryFixture(repository: LocalLibraryRepository(fileURL:
                            Bundle.main.url(forResource: "DemoLibrary", withExtension: "json"))),
                        primeSource: UnavailablePrimeDeviceCatalog(),
                        provider: DemoPrimeCatalogSource.provider, marketplace: DemoPrimeCatalogSource.marketplace,
                        playbackSessions: axinomLibrarySession,
                        repositoryLabel: "Axinom · FairPlay und HLS-Testmaterial",
                        primeUnavailableMessage: "Diese Testbibliothek enthält zwei lokale Filmauswahlen."
                    )
                } else if usesLibraryDetailFixture {
                    libraryDetailFixture
                } else {
                    library
                }
                #else
                library
                #endif
            }
                .sheet(isPresented: $showsAccount) {
                    AmazonAccountView(client: client, status: accountStatus)
                }
                .task {
                    guard !usesLibraryDetailFixture, !usesAxinomLibrary, Self.metadataASIN == nil else { return }
                    for await status in await client.observations() {
                        accountStatus = status
                    }
                }
                .task {
                    guard !usesLibraryDetailFixture, !usesAxinomLibrary, Self.metadataASIN == nil else { return }
                    await client.restore()
                }
        }
    }

    private static var metadataASIN: String? {
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        if Bundle.main.bundleIdentifier == "org.playbacklab.FairPlayPOC",
           let index = args.firstIndex(of: "--inspect-rendition"), index + 1 < args.count {
            let value = args[index + 1]
            if value.range(of: #"^[A-Z0-9]{10}$"#, options: .regularExpression) != nil { return value }
        }
        #endif
        return nil
    }

    #if DEBUG
    private static var metadataGTI: String? {
        let args = ProcessInfo.processInfo.arguments
        guard let index = args.firstIndex(of: "--inspect-rendition"), index + 2 < args.count else { return nil }
        let value = args[index + 2]
        return value.range(of: #"^amzn1[.]dv[.]gti[.][0-9A-Fa-f-]{36}$"#, options: .regularExpression) == nil ? nil : value
    }
    #endif

    private var usesAxinomLibrary: Bool {
        #if DEBUG
        AxinomLibraryFixture.isEnabled
        #else
        false
        #endif
    }

    private var usesLibraryDetailFixture: Bool {
        #if DEBUG
        ProcessInfo.processInfo.arguments.contains("--ui-test-library-details")
        #else
        false
        #endif
    }

    #if DEBUG
    private var libraryDetailFixture: some View {
        LibraryView(
            repository: LocalLibraryRepository(fileURL: Bundle.main.url(forResource: "DemoLibrary", withExtension: "json")),
            primeSource: UnavailablePrimeDeviceCatalog(),
            provider: DemoPrimeCatalogSource.provider, marketplace: DemoPrimeCatalogSource.marketplace,
            loadTitleDetails: { title in LibraryDetailUITestFixture.details(for: title) },
            checkPlayback: { _, material in try await LibraryDetailUITestFixture.playbackReport(for: material) },
            loadTrailerURL: { _ in throw PrimeDevicePlayback.Failure.invalidTrailer },
            repositoryLabel: "UI-Testfixture · Lokale Filmdetails",
            primeUnavailableMessage: "Der Prime-Katalog ist in dieser lokalen Testfixture nicht verfügbar."
        )
        .id("library-detail-ui-fixture")
    }
    #endif

    @ViewBuilder
    private var library: some View {
        if accountStatus == .signedIn {
            LibraryView(
                repository: client,
                primeSource: UnavailablePrimeDeviceCatalog(),
                provider: AmazonMarket.provider,
                marketplace: AmazonMarket.germany.id,
                loadTitleDetails: { [client] title in try await client.details(for: title) },
                checkPlayback: { [client] title, material in try await client.probePlayback(for: title, material: material) },
                loadTrailerURL: { [client] title in try await client.trailerURL(for: title) },
                repositoryLabel: "Amazon.de · Kaufbibliothek",
                primeUnavailableMessage: "Der Prime-Katalog ist noch nicht angebunden. Deine gekauften Filme und Staffeln findest du unter Filme und Serien.",
                loadFailureMessage: "Die Amazon-Bibliothek konnte nicht vollständig geladen werden. Bitte erneut versuchen.",
                accountAction: { showsAccount = true }
            )
            .id("amazon-device-library")
        } else if accountStatus == .restoring {
            ProgressView("Amazon-Sitzung wird wiederhergestellt …")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .libraryBackdrop()
                .accessibilityIdentifier("amazon-session-restore")
        } else {
            LibraryView(
                repository: LocalLibraryRepository(fileURL: Bundle.main.url(forResource: "DemoLibrary", withExtension: "json")),
                primeSource: DemoPrimeCatalogSource(repository: LocalLibraryRepository(fileURL: Bundle.main.url(
                    forResource: "DemoPrimeLibrary", withExtension: "json"
                ))),
                provider: DemoPrimeCatalogSource.provider, marketplace: DemoPrimeCatalogSource.marketplace,
                accountAction: { showsAccount = true }
            )
            .id("demonstration-library")
        }
    }
}

#if DEBUG
/// One selection in the installed app, using only the ordinary details and Feature metadata operations.
private struct DeviceMetadataCheck: View {
    let client: PrimeDeviceClient
    let asin: String
    let catalogGTI: String?
    @State private var started = false
    @State private var result = "Titelmetadaten werden geprüft …"

    var body: some View {
        Text(result).task {
            guard !started else { return }
            started = true
            await client.restore()
            guard await client.status == .signedIn else { finish("session_unavailable"); return }
            var identifiers = ["linkAction.titleId": asin]
            identifiers["id"] = catalogGTI
            let title = LibraryTitle(id: LibraryID(asin), kind: .movie, title: "", originalTitle: nil,
                releaseYear: nil, edition: nil, synopsis: nil, durationMinutes: nil, poster: nil,
                providerIDs: nil, parentID: nil, number: nil, entitlement: .unknown, playbackAvailability: .unknown,
                amazonCatalogID: asin, amazonIdentifiers: identifiers)
            do {
                let detail = try await client.details(for: title)
                let offers = detail.playbackOffers
                let features = offers?.actions.filter { $0.material == "Feature" } ?? []
                let purchase = features.count == 1 && features.first?.entitlementType == "PURCHASE"
                let consumable = features.count == 1 ? features[0].consumable : nil
                let consumption = consumable.map { $0 ? "true" : "false" } ?? "unknown"
                print("device_context detail_bound=\(offers?.catalogItemID == asin) features=\(features.count) single_purchase=\(purchase) consumable=\(consumption)")
            } catch {
                print("device_context detail_error=\(Self.failure(error))")
            }
            guard !Task.isCancelled, await client.status == .signedIn else { finish("session_unavailable"); return }
            do {
                let report = try await client.probePlayback(for: title, material: .feature)
                finish(report.diagnostic)
            } catch {
                finish("resource_error=\(Self.failure(error))")
            }
        }
    }

    private static func failure(_ error: Error) -> String {
        if let status = error as? PrimeDeviceError { return status.rawValue }
        if let failure = error as? PrimeDeviceDetails.Failure {
            switch failure {
            case .invalidSelection: return "invalid_selection"
            case .invalidResponse: return "invalid_response"
            case .mismatchedTitle: return "title_mismatch"
            case .serviceError: return "service_error"
            case .httpStatus(let code): return "http_\(code)"
            }
        }
        return error is CancellationError ? "cancelled" : "unclassified"
    }

    private func finish(_ summary: String) {
        result = summary
        print("device_context final=\(summary)")
    }
}
#endif

private struct UnavailablePrimeDeviceCatalog: PrimeCatalogSource {
    func page(for query: PrimeCatalogQuery, after cursor: PrimeCursor?, refreshing: Bool) async throws -> PrimeCatalogPage {
        throw PrimePageFailure.temporarilyUnavailable
    }
}

#if DEBUG
/// Synthetic UI data only. This fixture neither restores an account nor requests Amazon resources.
private enum LibraryDetailUITestFixture {
    static func details(for title: LibraryTitle) -> LibraryTitleDetails {
        var details = LibraryTitleDetails(titleID: title.id)
        details.synopsis = title.id.rawValue == "film-archiv-kino" ? englishSynopsis : germanSynopsis
        details.isTrailerAvailable = true
        return details
    }

    static func playbackReport(for material: PrimeDevicePlayback.Material) async throws -> PrimeDevicePlayback.Report {
        // Keep the request asynchronous so UI tests cover focus after its loading state.
        try await Task.sleep(nanoseconds: 250_000_000)
        return PrimeDevicePlayback.Report(
            material: material, requestedProfile: .appleHLSExperiment, httpStatus: 200,
            outcome: material == .trailer ? .resourcesReturned : .noRights,
            manifestFormat: material == .trailer ? .hls : .none,
            hasFairPlayCertificate: false, hasFairPlayKeyIDs: false, hasSessionHandoff: false
        )
    }

    private static let germanSynopsis = """
    Diese deutsche Beschreibung stammt ausschließlich aus der lokalen UI-Testfixture.
    Eine Kartografin kehrt nach einem schweren Wintersturm in das Küstendorf ihrer Kindheit zurück.
    Die alten Wege sind verschwunden, vertraute Häuser stehen plötzlich am Wasser und niemand weiß,
    welche Karten noch verlässlich sind. Gemeinsam mit einer Bootsbauerin vermisst sie jeden Morgen
    die veränderten Ufer. Dabei entdeckt sie Spuren eines Hafens, an den sich nur die ältesten Bewohner erinnern.

    Während die Menschen ihre beschädigten Häuser reparieren, sammelt die Kartografin ihre Erinnerungen.
    Manche erzählen von einem versunkenen Schiff, andere von einem Streit zwischen zwei Familien,
    über den seit Jahrzehnten niemand mehr gesprochen hat. Die Berichte widersprechen einander,
    doch auf einer alten Aufnahme findet sich ein gemeinsames Detail: eine kleine Brücke aus hellem Stein.
    Die Suche führt die beiden Frauen zu einer verlassenen Insel, die nur bei niedrigem Wasser erreichbar ist.

    Mit jeder neuen Vermessung verändert sich das Bild der Vergangenheit. Die Kartografin muss entscheiden,
    welche Geschichten auf ihrer Karte Platz finden und welche Fragen offenbleiben. Als ein weiterer Sturm
    angekündigt wird, arbeitet das ganze Dorf zusammen, um den sicheren Weg zurück zur Küste zu markieren.
    Die lange Beschreibung prüft, dass die Aktionen auch bei umfangreichem Text mit der Fernbedienung
    erreichbar bleiben. Sämtliche Personen, Ereignisse und Prüfergebnisse dieser Testfixture sind erfunden.
    """

    private static let englishSynopsis = """
    This English description comes from the local UI test fixture.
    A film restorer discovers a collection of forgotten recordings in an abandoned city archive.
    As she studies the images, she finds that several familiar places have disappeared from public memory.
    With the help of a retired projectionist, she follows the recordings through the city and uncovers
    the story of the people who preserved them. All characters, events and playback results in this fixture are fictional.
    """
}
#endif

@MainActor
struct PlaybackTestView: View {
    @StateObject private var engine = NativeVideoPlayer()
    @State private var sessions = AxinomTestContext.titlePlaybackSession()

    var body: some View {
        VStack(alignment: .leading, spacing: 32) {
            Text("FairPlay-Wiedergabetest")
                .font(.largeTitle)
            HStack(spacing: 40) {
                Button("HLS ohne DRM") { play(.clear) }
                Button("FairPlay-Testvideo") { play(.fairPlay) }
                Button("FairPlay-Testvideo (TS)") { play(.fairPlayTransportStream) }
                Button("Stopp") {
                    sessions.close()
                    engine.stop()
                }
            }
            TimelineView(.periodic(from: .now, by: 0.5)) { _ in
                let entries = engine.diagnostics.snapshot
                VStack(alignment: .leading, spacing: 8) {
                    if let issue = engine.issue {
                        Text(issueMessage(issue))
                    } else if let stage = engine.startupStage {
                        ProgressView("Video wird vorbereitet: \(stageLabel(stage))")
                    } else if entries.last?.event == .fairPlayUnavailable {
                        Text("Der FairPlay-Test benötigt ein physisches Apple TV.")
                    }
                    let visibleEntries = entries.filter {
                        switch $0.event {
                        case .itemStatusChanged, .timeControlStatusChanged, .playbackRateChanged,
                             .cleanupStarted, .cleanupCompleted, .presentationRequested: return false
                        default: return true
                        }
                    }
                    ForEach(Array(visibleEntries.suffix(11))) { entry in
                        Text(entry.line).font(.callout.monospaced())
                    }
                }
                .frame(height: 400, alignment: .topLeading)
            }
        }
        .padding(72)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .modifier(NativePlaybackPresentation(engine: engine) { sessions.close() })
    }

    private func play(_ variant: AxinomTestContext) {
        engine.start(using: sessions.select(variant), requiresPresentation: true)
    }

    private func issueMessage(_ issue: PlaybackIssue) -> String {
        let phase = stageLabel(issue.stage)
        return issue.timedOut
            ? "Zeitlimit bei \(phase) erreicht. Bitte erneut auswählen."
            : "Fehler bei \(phase). Bitte erneut auswählen."
    }

    private func stageLabel(_ stage: PlaybackStage) -> String {
        switch stage {
        case .amazonAccount: return "Prime-Video-Kontoautorisierung"
        case .amazonPurchase: return "Amazon-Kaufberechtigung"
        case .context: return "Testkontext"
        case .certificate: return "FairPlay-Zertifikat"
        case .manifest: return "HLS-Manifest"
        case .keySession, .keyIdentifier, .spc: return "FairPlay-Schlüsselanfrage"
        case .license: return "FairPlay-Lizenz"
        case .ckc: return "FairPlay-Schlüsselannahme"
        case .item: return "Medienvorbereitung"
        case .presentation: return "Player-Anzeige"
        case .autoplay: return "Wiedergabestart"
        case .player: return "Wiedergabe"
        }
    }
}

@MainActor
struct NativePlaybackPresentation: ViewModifier {
    @ObservedObject var engine: NativeVideoPlayer
    @State private var presentedPlayback: PlaybackPresentation?
    let onClose: () -> Void

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .bottomTrailing) { testMilestones("library-detail-milestones") }
            .onReceive(engine.$issue) { issue in
                if issue != nil { onClose() }
            }
            .onChange(of: engine.presentation) { _, presentation in
                presentedPlayback = presentation
            }
            .fullScreenCover(item: $presentedPlayback) { presentation in
                NativePlayerView(engine: engine, presentation: presentation)
                    .ignoresSafeArea()
                    .overlay(alignment: .bottomTrailing) { testMilestones("library-player-milestones") }
                    .onDisappear {
                        guard engine.presentation?.id == presentation.id else { return }
                        engine.presentationDidDisappear(id: presentation.id)
                        onClose()
                    }
            }
            .onDisappear {
                guard presentedPlayback == nil else { return }
                engine.stop()
                onClose()
            }
    }

    // The test reads the same per-run events on the detail page and the native player.
    @ViewBuilder private func testMilestones(_ identifier: String) -> some View {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--ui-test-playback-milestones") {
            TimelineView(.periodic(from: .now, by: 0.5)) { _ in
                let events = engine.diagnostics.snapshot.map(\.event)
                let milestones: [PlaybackEvent] = [.playbackContextAvailable, .manifestLoaded, .fairPlayUnavailable,
                    .contentKeyAccepted, .playerPresented, .firstFrameDisplayable, .playbackProgressing,
                    .cleanupCompleted, .playbackStopped, .playbackFailed]
                Text(milestones.filter(events.contains).map(\.rawValue).joined(separator: " "))
                    .font(.caption2)
                    .accessibilityIdentifier(identifier)
            }
        }
        #endif
    }
}

@MainActor
private struct NativePlayerView: UIViewControllerRepresentable {
    let engine: NativeVideoPlayer
    let presentation: PlaybackPresentation

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIViewController(context: Context) -> PlayerHostController {
        let id = presentation.id
        let host = PlayerHostController { [weak engine] in engine?.presentationDidAppear(id: id) }
        let controller = host.playerController
        controller.player = engine.player
        controller.showsPlaybackControls = true
        let item = engine.player.currentItem
        context.coordinator.observation = controller.observe(\.isReadyForDisplay, options: [.initial, .new]) {
            [weak engine, weak item] _, change in
            guard change.newValue == true else { return }
            Task { @MainActor in
                if let item { engine?.frameBecameDisplayable(for: item) }
            }
        }
        return host
    }

    func updateUIViewController(_ host: PlayerHostController, context: Context) {}

    static func dismantleUIViewController(_ host: PlayerHostController, coordinator: Coordinator) {
        coordinator.observation = nil
        host.playerController.player = nil
    }

    final class Coordinator {
        var observation: NSKeyValueObservation?
    }
}

@MainActor
private final class PlayerHostController: UIViewController {
    let playerController = AVPlayerViewController()
    private let didAppear: () -> Void

    init(didAppear: @escaping () -> Void) {
        self.didAppear = didAppear
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    override func viewDidLoad() {
        super.viewDidLoad()
        addChild(playerController)
        let playerView = playerController.view!
        view.addSubview(playerView)
        playerView.frame = view.bounds
        playerView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        playerController.didMove(toParent: self)
    }

    override var preferredFocusEnvironments: [UIFocusEnvironment] { [playerController] }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        // The native controller has finished appearing before the one-shot play command.
        didAppear()
    }
}

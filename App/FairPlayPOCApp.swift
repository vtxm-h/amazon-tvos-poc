import AVFoundation
import AVKit
import SwiftUI

@main
@MainActor
struct FairPlayPOCApp: App {
    @State private var client: PrimeDeviceClient
    @State private var accountStatus = PrimeDeviceAccountStatus.signedOut
    @State private var showsAccount = false

    init() {
        _client = State(initialValue: PrimeDeviceClient.live())
    }

    var body: some Scene {
        WindowGroup {
            ZStack {
                library
            }
                .sheet(isPresented: $showsAccount) {
                    AmazonAccountView(client: client, status: accountStatus)
                }
                .task {
                    for await status in await client.observations() {
                        accountStatus = status
                    }
                }
                .task { await client.restore() }
        }
    }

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

private struct UnavailablePrimeDeviceCatalog: PrimeCatalogSource {
    func page(for query: PrimeCatalogQuery, after cursor: PrimeCursor?, refreshing: Bool) async throws -> PrimeCatalogPage {
        throw PrimePageFailure.temporarilyUnavailable
    }
}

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
            .onReceive(engine.$issue) { issue in
                if issue != nil { onClose() }
            }
            .onChange(of: engine.presentation) { _, presentation in
                presentedPlayback = presentation
            }
            .fullScreenCover(item: $presentedPlayback) { presentation in
                NativePlayerView(engine: engine, presentation: presentation)
                    .ignoresSafeArea()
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

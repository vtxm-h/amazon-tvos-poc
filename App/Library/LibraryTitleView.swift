import SwiftUI

struct PrimeDetailPresentation {
    let availability: PrimeAvailability
    var isFavorite: Bool?
    var favoriteError: String?
    var toggle: (() -> Void)?
}

@MainActor
struct LibraryTitleView: View {
    let title: LibraryTitle
    let catalog: LibraryCatalog
    var playbackSessions: TitlePlaybackSession<LibraryPlaybackSelection>?
    var loadDetails: (@Sendable (LibraryTitle) async throws -> LibraryTitleDetails)?
    var checkPlayback: (@Sendable (LibraryTitle, PrimeDevicePlayback.Material) async throws -> PrimeDevicePlayback.Report)?
    var loadTrailerURL: (@Sendable (LibraryTitle) async throws -> URL)?
    var prime: PrimeDetailPresentation?
    var childRoute: (LibraryID) -> LibraryRoute = { .title($0) }
    @Environment(\.dismiss) private var dismiss
    @StateObject private var engine = NativeVideoPlayer()
    @State private var activePlayback: TitlePlaybackSession<LibraryPlaybackSelection>.Provider?
    @State private var activeTrailer: TitlePlaybackSession<LibraryTitle>.Provider?
    @State private var trailerAttempted = false
    @State private var details: LibraryTitleDetails?
    @State private var detailLoading = false
    @State private var detailFailed = false
    @State private var detailRetry = 0
    @State private var synopsisState: (request: SynopsisRequest, value: LibrarySynopsis?)?
    @State private var resourceRequest: ResourceRequest?
    @State private var resourceReport: PrimeDevicePlayback.Report?
    @State private var checkingResources = false
    @State private var resourceCheckFailed = false
    @FocusState private var playFocused: Bool
    @FocusState private var backFocused: Bool
    @FocusState private var favoriteFocused: Bool
    @FocusState private var detailRetryFocused: Bool
    @FocusState private var featureCheckFocused: Bool
    @FocusState private var trailerCheckFocused: Bool
    @FocusState private var trailerPlayFocused: Bool

    private struct ResourceRequest: Hashable {
        let id = UUID()
        let title: LibraryID
        let material: PrimeDevicePlayback.Material
    }

    private struct DetailRequest: Hashable {
        let title: LibraryID
        let retry: Int
    }

    private struct SynopsisRequest: Hashable {
        let title: LibraryID
        let detail: String?
        let fallback: String?
    }

    private var currentDetails: LibraryTitleDetails? { details?.titleID == title.id ? details : nil }
    private var synopsisRequest: SynopsisRequest {
        SynopsisRequest(title: title.id, detail: currentDetails?.synopsis, fallback: title.synopsis)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 30) {
                HStack(spacing: 24) {
                    Button {
                        dismiss()
                    } label: {
                        Label("Zurück", systemImage: "chevron.left")
                    }
                    .buttonStyle(LibraryControlStyle(focused: backFocused))
                    .focused($backFocused)
                    .accessibilityIdentifier("library-detail-back")
                    if let prime, let isFavorite = prime.isFavorite, let toggle = prime.toggle {
                        Button(action: toggle) {
                            Label(isFavorite ? "Vormerkung entfernen" : "Merken", systemImage: isFavorite ? "bookmark.fill" : "bookmark")
                        }
                        .buttonStyle(LibraryControlStyle(focused: favoriteFocused))
                        .focused($favoriteFocused)
                        .accessibilityIdentifier("library-prime-favorite-action")
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .focusSection()

                if checkPlayback != nil {
                    // Keep the remote's next focus target aligned with Back and
                    // above descriptions of arbitrary length.
                    VStack(alignment: .leading, spacing: 12) {
                        resourceChecks
                    }
                    .font(.system(size: 24))
                    .foregroundStyle(LibraryStyle.muted)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .focusSection()
                }

                HStack(alignment: .top, spacing: 54) {
                    VStack(spacing: 10) {
                        LibraryPoster(title: title)
                        if title.poster == nil && title.publicPosterURL == nil {
                            Text("Kein Poster hinterlegt")
                                .font(.system(size: 21))
                                .foregroundStyle(LibraryStyle.muted)
                        }
                    }
                    .frame(width: 282)
                    metadata
                }
                .focusSection()
                installments
            }
            .padding(.horizontal, 40)
            .padding(.top, 14)
            .padding(.bottom, 40)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .libraryBackdrop()
        .toolbar(.hidden, for: .navigationBar)
        .modifier(NativePlaybackPresentation(engine: engine) {
            activePlayback?.close()
            activePlayback = nil
            activeTrailer?.close()
            activeTrailer = nil
        })
        .task(id: DetailRequest(title: title.id, retry: detailRetry)) {
            guard let loadDetails else { return }
            if currentDetails != nil && detailRetry == 0 { return }
            detailLoading = true
            detailFailed = false
            do {
                let result = try await loadDetails(title)
                try Task.checkCancellation()
                guard result.titleID == title.id else { throw PrimeDeviceError.invalidResponse }
                details = result
            } catch is CancellationError {
                return
            } catch {
                if Task.isCancelled { return }
                detailFailed = true
            }
            detailLoading = false
        }
        .task(id: synopsisRequest) {
            let request = synopsisRequest
            let presentation = LibrarySynopsis.preferred(detail: request.detail, fallback: request.fallback)
            guard !Task.isCancelled else { return }
            synopsisState = (request, presentation)
        }
        .task(id: resourceRequest) {
            guard let request = resourceRequest, request.title == title.id, let checkPlayback else { return }
            checkingResources = true
            resourceReport = nil
            resourceCheckFailed = false
            defer {
                if resourceRequest == request {
                    checkingResources = false
                    resourceRequest = nil
                }
            }
            do {
                let report = try await checkPlayback(title, request.material)
                try Task.checkCancellation()
                guard resourceRequest == request else { return }
                resourceReport = report
            } catch {
                if !Task.isCancelled, resourceRequest == request { resourceCheckFailed = true }
            }
        }
        .onChange(of: title.id, initial: true) {
            activePlayback?.close()
            activePlayback = nil
            activeTrailer?.close()
            activeTrailer = nil
            trailerAttempted = false
            engine.stop()
            resourceRequest = nil
            resourceReport = nil
            resourceCheckFailed = false
            checkingResources = false
            if let playbackSessions, let selection = catalog.playbackSelection(for: title.id),
               playbackSessions.accepts(selection) {
                let provider = playbackSessions.select(selection)
                activePlayback = provider
                engine.prepare(using: provider)
            }
        }
    }

    private var metadata: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(sourceLabel)
                .font(.system(size: 25, weight: .medium))
                .foregroundStyle(LibraryStyle.accent)
            Text(title.title)
                .font(.system(size: 59, weight: .semibold))
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("library-detail-title")
            if let originalTitle = title.originalTitle {
                Text(originalTitle)
                    .font(.system(size: 28))
                    .foregroundStyle(LibraryStyle.muted)
            }
            Text([title.installmentLabel, (currentDetails?.releaseYear ?? title.releaseYear).map(String.init),
                  (currentDetails?.durationMinutes ?? title.durationMinutes).map { "\($0) Min." }, title.edition?.name]
                .compactMap { $0 }.joined(separator: " · "))
                .font(.system(size: 25, weight: .medium))
                .foregroundStyle(LibraryStyle.muted)
                .accessibilityIdentifier("library-detail-metadata")
            if let details = currentDetails {
                extendedMetadata(details)
            }
            synopsis
            if detailLoading {
                ProgressView("Weitere Filmdaten werden geladen …")
                    .font(.system(size: 22))
            } else if detailFailed {
                Text("Weitere Filmdaten sind gerade nicht erreichbar.")
                    .font(.system(size: 22))
                    .foregroundStyle(LibraryStyle.muted)
                Button("Details erneut laden") { detailRetry += 1 }
                    .buttonStyle(LibraryControlStyle(focused: detailRetryFocused))
                    .focused($detailRetryFocused)
            }
            VStack(alignment: .leading, spacing: 7) {
                let purchases = catalog.purchases(for: title.id)
                if let prime {
                    Text(prime.availability.label)
                        .accessibilityIdentifier("library-prime-availability")
                } else if catalog.source.kind == .amazonService && title.inCustomerLibrary == true {
                    Text("In deiner Amazon-Bibliothek")
                        .accessibilityIdentifier("library-customer-membership")
                } else if purchases.isEmpty {
                    Text("Kein Kauf für diesen Eintrag hinterlegt.")
                } else {
                    let label = purchaseLabel
                    ForEach(purchases, id: \.id) { purchase in
                        Text("\(label) · \(purchase.date ?? "Datum unbekannt")")
                    }
                }
                if catalog.source.kind != .amazonService || title.inCustomerLibrary != true {
                    Text(title.entitlement.label)
                        .accessibilityIdentifier("library-entitlement")
                }
                if let playbackSessions, let selection = catalog.playbackSelection(for: title.id),
                   playbackSessions.accepts(selection) {
                    Button {
                        guard activeTrailer == nil, resourceRequest == nil else { return }
                        trailerAttempted = false
                        if activePlayback != nil, engine.playPrepared() { return }
                        activePlayback?.close()
                        let provider = playbackSessions.select(selection)
                        activePlayback = provider
                        engine.start(using: provider, requiresPresentation: true)
                    } label: {
                        Label("Abspielen", systemImage: "play.fill")
                    }
                    .buttonStyle(LibraryControlStyle(focused: playFocused))
                    .focused($playFocused)
                    .accessibilityIdentifier("library-playback-start")
                    if engine.startupStage != nil {
                        ProgressView("Wiedergabe wird vorbereitet …")
                    } else if let issue = engine.issue {
                        Text(playbackFailure(issue))
                    }
                } else if prime != nil || catalog.playbackSelection(for: title.id) != nil
                            || (title.inCustomerLibrary == true && (title.kind == .movie || title.kind == .episode)) {
                    Label("Filmstart noch nicht angebunden", systemImage: "play.slash")
                        .accessibilityIdentifier("library-playback-unavailable")
                }
            }
            .font(.system(size: 24))
            .foregroundStyle(LibraryStyle.muted)
            .padding(.top, 8)
            if let problem = prime?.favoriteError {
                Text(problem).foregroundStyle(LibraryStyle.accent)
            }
        }
        .frame(maxWidth: 1060, alignment: .leading)
    }

    @ViewBuilder
    private var synopsis: some View {
        if synopsisState?.request == synopsisRequest, let presentation = synopsisState?.value {
            Text(presentation.text)
                .font(.system(size: 27))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("library-detail-synopsis")
        }
    }

    @ViewBuilder
    private var resourceChecks: some View {
        if checkPlayback != nil {
            HStack(spacing: 20) {
                if title.kind == .movie || title.kind == .episode {
                    Button {
                        requestResources(.feature)
                    } label: {
                        Label("Apple-Wiedergabe prüfen", systemImage: "play.circle")
                    }
                    .buttonStyle(LibraryControlStyle(focused: featureCheckFocused))
                    .focused($featureCheckFocused)
                    .accessibilityIdentifier("library-feature-check")
                }
                if currentDetails?.isTrailerAvailable == true && (title.kind == .movie || title.kind == .season) {
                    Button {
                        requestResources(.trailer)
                    } label: {
                        Label("Apple-Trailer prüfen", systemImage: "film")
                    }
                    .buttonStyle(LibraryControlStyle(focused: trailerCheckFocused))
                    .focused($trailerCheckFocused)
                    .accessibilityIdentifier("library-trailer-check")
                    if loadTrailerURL != nil {
                        Button {
                            startTrailer()
                        } label: {
                            Label("Trailer abspielen", systemImage: "play.fill")
                        }
                        .buttonStyle(LibraryControlStyle(focused: trailerPlayFocused))
                        .focused($trailerPlayFocused)
                        .accessibilityIdentifier("library-trailer-play")
                    }
                }
            }
            if checkingResources {
                ProgressView("Amazon-Anfrage läuft …")
            } else if let report = resourceReport {
                Text(report.summary)
                    .accessibilityIdentifier("library-resource-result")
                Text(report.details)
                    .font(.system(size: 21))
                    .accessibilityIdentifier("library-resource-details")
            } else if resourceCheckFailed {
                Text("Die Wiedergabeprüfung konnte nicht abgeschlossen werden.")
                    .accessibilityIdentifier("library-resource-result")
            }
            if trailerAttempted {
                if engine.startupStage != nil {
                    ProgressView("Trailer wird vorbereitet …")
                } else if let issue = engine.issue {
                    Text("Trailer: " + playbackFailure(issue))
                        .accessibilityIdentifier("library-trailer-playback-issue")
                }
            }
        }
    }

    private func startTrailer() {
        guard let loadTrailerURL, resourceRequest == nil, activeTrailer == nil,
              engine.startupStage == nil || engine.isPreparingBeforePlay,
              engine.presentation == nil,
              currentDetails?.isTrailerAvailable == true else { return }
        resourceReport = nil
        resourceCheckFailed = false
        trailerAttempted = true
        activePlayback?.close()
        activePlayback = nil
        let sessions = TitlePlaybackSession<LibraryTitle> { request in
            let url = try await loadTrailerURL(request.title)
            return .init(request: request, context: PlaybackContext(manifestURL: url, fairPlay: nil))
        }
        let provider = sessions.select(title)
        activeTrailer = provider
        engine.start(using: provider, requiresPresentation: true)
    }

    private func requestResources(_ material: PrimeDevicePlayback.Material) {
        // Keep both controls focusable during the request. Disabling the focused
        // button would send focus away; the pending request rejects repeat input.
        guard resourceRequest == nil, activeTrailer == nil, engine.startupStage == nil else { return }
        trailerAttempted = false
        resourceRequest = ResourceRequest(title: title.id, material: material)
    }

    private func extendedMetadata(_ details: LibraryTitleDetails) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if let rating = details.imdbRating {
                HStack(spacing: 16) {
                    Label("IMDb \(rating.formatted(.number.precision(.fractionLength(1)).locale(Locale(identifier: "de_DE")))) / 10",
                          systemImage: "star.fill")
                        .foregroundStyle(LibraryStyle.accent)
                    if let count = details.imdbRatingCount, count > 0 {
                        Text("\(count.formatted(.number.locale(Locale(identifier: "de_DE")))) Bewertungen")
                            .foregroundStyle(LibraryStyle.muted)
                    }
                }
                .accessibilityIdentifier("library-detail-imdb")
            }
            if let ageRating = details.ageRating { Text("Altersfreigabe: \(ageRating)") }
            if !details.genres.isEmpty { Text(details.genres.joined(separator: " · ")) }
            if !details.directors.isEmpty { Text("Regie: \(details.directors.joined(separator: ", "))") }
        }
        .font(.system(size: 24))
        .foregroundStyle(LibraryStyle.muted)
    }

    private var purchaseLabel: String {
        switch catalog.source.kind {
        case .demonstration: return "Simulierter Kauf"
        case .localImport: return "Kaufhistorie aus lokalem Import"
        case .amazonService: return "Kaufhistorie"
        }
    }

    private var sourceLabel: String {
        switch catalog.source.kind {
        case .demonstration: return "Fiktiver Titel · Demobibliothek"
        case .localImport: return "Lokaler Import"
        case .amazonService: return "Amazon.de"
        }
    }

    private func playbackFailure(_ issue: PlaybackIssue) -> String {
        if issue.timedOut { return "Zeitlimit beim Wiedergabestart erreicht." }
        switch issue.stage {
        case .amazonAccount: return "Prime-Video-Zugriff für diese App fehlt."
        case .amazonPurchase: return "Die Wiedergabeberechtigung konnte nicht bestätigt werden."
        case .context: return "Für diesen Titel ist kein Wiedergabekontext verfügbar."
        case .license, .ckc: return "Die FairPlay-Lizenz konnte nicht verarbeitet werden."
        default: return "Die Wiedergabe konnte nicht gestartet werden."
        }
    }

    @ViewBuilder
    private var installments: some View {
        if title.kind == .series || title.kind == .season {
            let children = catalog.children(of: title.id)
            VStack(alignment: .leading, spacing: 14) {
                Text(title.kind == .series ? "Staffeln" : "Episoden")
                    .font(.system(size: 35, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                if children.isEmpty {
                    Text(catalog.source.kind == .amazonService && title.inCustomerLibrary == true
                         ? (title.kind == .series ? "Die Staffeln dieser Serie wurden noch nicht geladen."
                            : "Die Folgen dieser Staffel wurden noch nicht geladen.")
                         : "Keine Einträge hinterlegt.")
                        .foregroundStyle(LibraryStyle.muted)
                }
                ForEach(children) { child in
                    NavigationLink(value: childRoute(child.id)) {
                        installmentLabel(child)
                    }
                    .accessibilityIdentifier("library-item-\(child.id.rawValue)")
                }
            }
            .frame(maxWidth: 1060, alignment: .leading)
        }
    }

    private func installmentLabel(_ title: LibraryTitle) -> some View {
        HStack(spacing: 22) {
            Text(title.installmentLabel)
                .font(.system(size: 25, weight: .semibold).monospacedDigit())
                .frame(width: 160, alignment: .leading)
            Text(title.title)
                .font(.system(size: 26, weight: .medium))
            Spacer()
            if title.kind == .season {
                let count = catalog.children(of: title.id).count
                Text(count == 1 ? "1 Episode" : "\(count) Episoden")
                    .font(.system(size: 22))
            } else if let minutes = title.durationMinutes {
                Text("\(minutes) Min.")
                    .font(.system(size: 22))
            }
            if !catalog.purchases(for: title.id).isEmpty {
                Text(catalog.source.kind == .demonstration ? "Simulierter Kauf" : "Kaufhistorie")
                    .font(.system(size: 21))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension LibraryTitle.Kind {
    var label: String {
        switch self {
        case .movie: return "Film"
        case .series: return "Serie"
        case .season: return "Staffel"
        case .episode: return "Episode"
        }
    }
}

private extension LibraryTitle {
    var installmentLabel: String {
        guard let number else { return kind.label }
        return "\(kind.label) \(number)"
    }
}

private extension LibraryTitle.Entitlement {
    var label: String {
        switch self {
        case .unknown: return "Aktuelle Berechtigung: unbekannt"
        case .confirmed: return "Aktuelle Berechtigung: im Import als bestätigt erfasst"
        case .denied: return "Aktuelle Berechtigung: im Import als verweigert erfasst"
        }
    }
}


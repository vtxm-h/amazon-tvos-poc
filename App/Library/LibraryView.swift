import SwiftUI

@MainActor
struct AuthorizedDoloresLibrary: View {
    private let client: AmazonServiceClient
    @State private var playbackSessions: TitlePlaybackSession<LibraryPlaybackSelection>

    // The authorized integration supplies the exact purchase selection from this client's catalog.
    init(client: AmazonServiceClient, feature: AmazonServiceClient.PurchasedFeatureSelection) {
        self.client = client
        _playbackSessions = State(initialValue: client.purchasedPlaybackSessions(for: feature))
    }

    var body: some View {
        LibraryView(
            repository: client, primeSource: client,
            provider: AmazonMarket.provider, marketplace: client.market.id,
            playbackSessions: playbackSessions,
            repositoryLabel: "Amazon.de · Kaufbibliothek"
        )
    }
}

enum LibraryRoute: Hashable {
    case title(LibraryID)
    case prime(PrimeContentID, child: LibraryID? = nil)
    case playbackTests
}

@MainActor
struct LibraryView: View {
    let repository: any LibraryRepository
    private let favoritesStore: PrimeFavoritesStore
    private let playbackSessions: TitlePlaybackSession<LibraryPlaybackSelection>?
    private let loadTitleDetails: (@Sendable (LibraryTitle) async throws -> LibraryTitleDetails)?
    private let checkPlayback: (@Sendable (LibraryTitle, PrimeDevicePlayback.Material) async throws -> PrimeDevicePlayback.Report)?
    private let loadTrailerURL: (@Sendable (LibraryTitle) async throws -> URL)?
    private let loadPrimeDetails: (@Sendable (PrimeContentID) async throws -> PrimeCatalogItem)?
    private let accountAction: (() -> Void)?
    private let repositoryLabel: String
    private let primeUnavailableMessage: String?
    private let loadFailureMessage: String?

    private enum LoadState {
        case loading
        case ready(LibraryCatalog)
        case failed(String)
    }

    private enum Focus: Hashable {
        case poster(LibraryRoute), tab(LibraryTab), sort, playbackTests, retry
        case favorites, refresh, nextPage, account
    }

    private struct Tile: Identifiable {
        let title: LibraryTitle
        let id: LibraryRoute
        var primeItem: PrimeCatalogItem?
        var availability: PrimeAvailability?
        var bookmarked = false
    }

    @StateObject private var pager: PrimeCatalogPager
    @State private var state = LoadState.loading
    @State private var path: [LibraryRoute] = []
    @State private var purchased: [Tile] = []
    @State private var tab = LibraryTab.movies
    @State private var sort = LibrarySort.title
    @State private var favoriteTabs: Set<PrimeMediaKind> = []
    @State private var bookmarks: [PrimeFavorite] = []
    @State private var bookmarkError: PrimeFavoriteError?
    @State private var changingBookmark = false
    @State private var selectedPrime: PrimeCatalogItem?
    @State private var lastPoster: [LibraryTab: LibraryRoute] = [:]
    @State private var retry = 0
    @State private var didPlaceInitialFocus = false
    @State private var returningFrom: Focus?
    @FocusState private var focus: Focus?

    init(repository: any LibraryRepository, primeSource: any PrimeCatalogSource, provider: LibraryID, marketplace: LibraryID,
         favoritesStore: PrimeFavoritesStore = PrimeFavoritesStore(),
         playbackSessions: TitlePlaybackSession<LibraryPlaybackSelection>? = nil,
         loadTitleDetails: (@Sendable (LibraryTitle) async throws -> LibraryTitleDetails)? = nil,
         checkPlayback: (@Sendable (LibraryTitle, PrimeDevicePlayback.Material) async throws -> PrimeDevicePlayback.Report)? = nil,
         loadTrailerURL: (@Sendable (LibraryTitle) async throws -> URL)? = nil,
         loadPrimeDetails: (@Sendable (PrimeContentID) async throws -> PrimeCatalogItem)? = nil,
         repositoryLabel: String = "Demobibliothek · Fiktive Titel",
         primeUnavailableMessage: String? = nil,
         loadFailureMessage: String? = nil,
         accountAction: (() -> Void)? = nil) {
        self.repository = repository
        self.favoritesStore = favoritesStore
        self.playbackSessions = playbackSessions
        self.loadTitleDetails = loadTitleDetails
        self.checkPlayback = checkPlayback
        self.loadTrailerURL = loadTrailerURL
        self.loadPrimeDetails = loadPrimeDetails
        self.accountAction = accountAction
        self.repositoryLabel = repositoryLabel
        self.primeUnavailableMessage = primeUnavailableMessage
        self.loadFailureMessage = loadFailureMessage
        _pager = StateObject(wrappedValue: PrimeCatalogPager(source: primeSource, provider: provider, marketplace: marketplace))
    }

    var body: some View {
        NavigationStack(path: $path) {
            GeometryReader { geometry in
                let width = max(1, geometry.size.width - 2 * 34)
                let columns = max(1, min(5, Int((width + 26) / (235 + 26))))
                VStack(alignment: .leading, spacing: 22) {
                    header
                    tabs.focusSection()
                    if let kind = tab.primeKind {
                        if let primeUnavailableMessage {
                            ContentUnavailableView("Prime-Katalog", systemImage: "rectangle.stack",
                                                   description: Text(primeUnavailableMessage))
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                                .accessibilityIdentifier("library-prime-unavailable")
                        } else {
                            library(primeTiles(kind), columns: columns)
                        }
                    } else {
                        switch state {
                        case .loading:
                            ProgressView("Bibliothek wird geladen …")
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                        case let .failed(error):
                            failure(error)
                        case .ready:
                            library(purchased, columns: columns)
                        }
                    }
                }
                .padding(.horizontal, 34)
                .padding(.top, 12)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            .libraryBackdrop()
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: LibraryRoute.self) { route in
                switch route {
                case .playbackTests:
                    PlaybackTestView().libraryBackdrop().toolbar(.hidden, for: .navigationBar)
                case let .title(id):
                    if case let .ready(catalog) = state, let title = catalog[id] {
                        LibraryTitleView(title: title, catalog: catalog, playbackSessions: playbackSessions,
                                         loadDetails: loadTitleDetails, checkPlayback: checkPlayback,
                                         loadTrailerURL: loadTrailerURL)
                            .id(title.detailIdentity)
                    }
                case let .prime(id, child):
                    if let selectedPrime, selectedPrime.id == id,
                       let title = child.flatMap({ selectedPrime.catalog[$0] }) ?? (child == nil ? selectedPrime.title : nil) {
                        LibraryTitleView(title: title, catalog: selectedPrime.catalog, playbackSessions: playbackSessions,
                                         prime: primeDetails(selectedPrime, root: child == nil),
                                         childRoute: { .prime(id, child: $0) })
                    }
                }
            }
        }
        .onChange(of: path) { oldPath, newPath in
            guard oldPath.isEmpty, let first = newPath.first else { return }
            returningFrom = first == .playbackTests ? .playbackTests : .poster(first)
        }
        .onChange(of: focus) {
            guard let focus, case let .poster(id) = focus else { return }
            lastPoster[tab] = id
            if let kind = tab.primeKind, !favoriteTabs.contains(kind),
               case let .prime(content, _) = id,
               pager.feed(kind).items.suffix(6).contains(where: { $0.id == content }) {
                pager.loadNext(kind)
            }
        }
        .task(id: retry) {
            let trigger: String
            if retry == 0 { trigger = "initial" }
            else if case .failed = state { trigger = "retry" }
            else { trigger = "refresh" }
            if repositoryLabel.hasPrefix("Amazon.de") {
                print("prime_library operation=load trigger=\(trigger)")
            }
            state = .loading
            didPlaceInitialFocus = false
            do {
                let catalog = try await repository.load()
                try Task.checkCancellation()
                updatePurchased(catalog)
                state = .ready(catalog)
            } catch is CancellationError {
                return
            } catch {
                state = .failed(loadErrorMessage(error))
            }
        }
        .task { await loadBookmarks() }
        .task(id: selectedPrime?.id) {
            guard let id = selectedPrime?.id, let loadPrimeDetails else { return }
            if let detail = try? await loadPrimeDetails(id), !Task.isCancelled, selectedPrime?.id == id {
                selectedPrime = detail
            }
        }
        .onChange(of: pager.pageRevision) {
            guard let kind = tab.primeKind, !bookmarks.isEmpty else { return }
            let updates = bookmarks.compactMap { pager.feed(kind)[$0.id].map(PrimeFavorite.init) }
            Task {
                do { bookmarks = try await favoritesStore.updateKnown(updates); bookmarkError = nil }
                catch { bookmarkError = error as? PrimeFavoriteError ?? .writeFailed }
            }
        }
    }

    private var header: some View {
        HStack(spacing: 30) {
            VStack(alignment: .leading, spacing: 5) {
                Text("Bibliothek")
                    .font(.system(size: 58, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                Text(repositoryLabel)
                    .font(.system(size: 24, weight: .medium))
                    .foregroundStyle(LibraryStyle.muted)
                    .accessibilityIdentifier("library-source")
            }
            Spacer()
            NavigationLink(value: LibraryRoute.playbackTests) {
                Label("Wiedergabetests", systemImage: "play.rectangle")
            }
            .buttonStyle(LibraryControlStyle(focused: focus == .playbackTests))
            .focused($focus, equals: .playbackTests)
            .accessibilityIdentifier("library-playback-tests")
            if let accountAction {
                Button(action: accountAction) {
                    Label("Amazon-Konto", systemImage: "person.crop.circle")
                }
                .buttonStyle(LibraryControlStyle(focused: focus == .account))
                .focused($focus, equals: .account)
                .accessibilityIdentifier("library-amazon-account")
            }
        }
        .focusSection()
    }

    private var tabs: some View {
        HStack(spacing: 14) {
            ForEach(LibraryTab.allCases) { option in
                Button(option.label) {
                    tab = option
                    if case let .ready(catalog) = state { updatePurchased(catalog) }
                    pager.select(primeUnavailableMessage == nil ? option.primeKind : nil)
                }
                .buttonStyle(LibraryControlStyle(focused: focus == .tab(option), selected: tab == option))
                .focused($focus, equals: .tab(option))
                .accessibilityAddTraits(tab == option ? .isSelected : [])
                .accessibilityIdentifier("library-tab-\(option.rawValue)")
            }
            Spacer()
            if let kind = tab.primeKind, primeUnavailableMessage == nil {
                Button {
                    if !favoriteTabs.insert(kind).inserted { favoriteTabs.remove(kind) }
                } label: {
                    Label("Nur Favoriten", systemImage: favoriteTabs.contains(kind) ? "bookmark.fill" : "bookmark")
                }
                .buttonStyle(LibraryControlStyle(focused: focus == .favorites, selected: favoriteTabs.contains(kind)))
                .focused($focus, equals: .favorites)
                .accessibilityAddTraits(favoriteTabs.contains(kind) ? .isSelected : [])
                .accessibilityIdentifier("library-favorites-only")
                let needsRetry = pager.feed(kind).phase.hasFailure
                Button(needsRetry ? "Erneut laden" : "Aktualisieren") {
                    if needsRetry { pager.retry(kind) } else { pager.refresh(kind) }
                }
                .buttonStyle(LibraryControlStyle(focused: focus == .refresh))
                .focused($focus, equals: .refresh)
                .accessibilityIdentifier(needsRetry ? "library-prime-retry" : "library-prime-refresh")
            } else if case let .ready(catalog) = state {
                if tab.primeKind == nil {
                    sortMenu(catalog)
                    Button("Aktualisieren") { retry += 1 }
                        .buttonStyle(LibraryControlStyle(focused: focus == .refresh))
                        .focused($focus, equals: .refresh)
                        .accessibilityIdentifier("library-purchases-refresh")
                }
            }
        }
    }

    private func library(_ tiles: [Tile], columns: Int) -> some View {
        let initial = tiles.first.map { Focus.poster($0.id) } ?? .tab(tab)
        return VStack(alignment: .leading, spacing: 12) {
            if let kind = tab.primeKind { primeStatus(kind).focusSection() }
            ScrollViewReader { scroll in
                ScrollView {
                    if tiles.isEmpty {
                        if let kind = tab.primeKind, pager.feed(kind).phase == .loading, !favoriteTabs.contains(kind) {
                            ProgressView("Prime-Katalog wird geladen …")
                        } else {
                            ContentUnavailableView(
                                "Keine Titel", systemImage: "rectangle.stack",
                                description: Text(tab.primeKind.map { favoriteTabs.contains($0) } == true
                                                  ? "Hier erscheinen gemerkte Prime-Titel." : "Für diese Bibliothek sind keine Titel hinterlegt.")
                            )
                        }
                    }
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 26, alignment: .top), count: columns),
                              alignment: .leading, spacing: 28) {
                        ForEach(tiles) { tile in
                            Button {
                                selectedPrime = tile.primeItem
                                path.append(tile.id)
                            } label: {
                                posterTile(tile, selected: focus == .poster(tile.id))
                            }
                            .buttonStyle(LibraryPosterButtonStyle())
                            .focusEffectDisabled()
                            .focused($focus, equals: .poster(tile.id))
                            .accessibilityIdentifier("library-poster-\(tile.title.id.rawValue)")
                            .id(tile.id)
                        }
                    }
                    .padding(.horizontal, 6)
                    .padding(.vertical, 7)
                    if let kind = tab.primeKind, !favoriteTabs.contains(kind),
                       pager.feed(kind).next != nil, pager.feed(kind).phase == .idle {
                        Button("Weitere Titel laden") { pager.loadNext(kind) }
                            .buttonStyle(LibraryControlStyle(focused: focus == .nextPage))
                            .focused($focus, equals: .nextPage)
                            .accessibilityIdentifier("library-prime-next")
                            .padding(.vertical, 12)
                    }
                }
                .scrollClipDisabled()
                .focusSection()
                .task(id: tab) {
                    await Task.yield()
                    guard !Task.isCancelled else { return }
                    if let target = lastPoster[tab], tiles.contains(where: { $0.id == target }) { scroll.scrollTo(target, anchor: .center) }
                    else if let first = tiles.first { scroll.scrollTo(first.id, anchor: .top) }
                }
                .onChange(of: sort) {
                    if let first = tiles.first { scroll.scrollTo(first.id, anchor: .top) }
                }
                .onChange(of: favoriteTabs) {
                    if let first = tiles.first { scroll.scrollTo(first.id, anchor: .top) }
                }
            }
        }
        .defaultFocus($focus, initial)
        .task {
            guard !didPlaceInitialFocus, tab == .movies, !tiles.isEmpty, path.isEmpty else { return }
            await Task.yield()
            guard !Task.isCancelled, path.isEmpty else { return }
            focus = initial
            didPlaceInitialFocus = true
        }
        .onChange(of: path.isEmpty) { _, isRoot in
            guard isRoot, let returningFrom else { return }
            if case let .poster(id) = returningFrom, !tiles.contains(where: { $0.id == id }) {
                focus = tab.primeKind == nil ? .tab(tab) : .favorites
            } else {
                focus = returningFrom
            }
            selectedPrime = nil
            self.returningFrom = nil
        }
    }

    private func primeStatus(_ kind: PrimeMediaKind) -> some View {
        let feed = pager.feed(kind)
        return HStack(spacing: 20) {
            switch feed.phase {
            case .loading:
                if feed.hasLoaded { ProgressView("Weitere Daten werden geladen …") }
            case let .failed(error):
                Text(error == .offline ? "Prime-Katalog offline." : "Prime-Katalog konnte nicht geladen werden.")
                    .foregroundStyle(LibraryStyle.accent)
                    .accessibilityIdentifier("library-prime-page-error")
            case .idle:
                if feed.isExhausted {
                    Text(feed.isComplete ? "Alle Titel geladen" : "Ende der verfügbaren Ergebnisse")
                        .foregroundStyle(LibraryStyle.muted)
                        .accessibilityIdentifier("library-prime-end")
                }
            }
            if let bookmarkError {
                Text(bookmarkError.message).foregroundStyle(LibraryStyle.accent)
            }
        }
        .font(.system(size: 24))
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func primeTiles(_ kind: PrimeMediaKind) -> [Tile] {
        let feed = pager.feed(kind)
        let query = pager.query(kind)
        let saved = Dictionary(uniqueKeysWithValues: bookmarks.map { ($0.id, $0) })
        let items = favoriteTabs.contains(kind)
            ? bookmarks.filter { query.contains($0.id) }.compactMap { feed[$0.id] ?? $0.displayItem() }
            : feed.items
        return items.map { item in
            Tile(title: item.title, id: .prime(item.id), primeItem: item,
                 availability: feed.availability(of: item.id, in: query), bookmarked: saved[item.id] != nil)
        }
    }

    private func primeDetails(_ item: PrimeCatalogItem, root: Bool) -> PrimeDetailPresentation {
        let feed = pager.feed(item.id.kind)
        let availability = root ? feed.availability(of: item.id, in: pager.query(item.id.kind)) : .unknown
        return PrimeDetailPresentation(
            availability: availability,
            isFavorite: root ? bookmarks.contains { $0.id == item.id } : nil,
            favoriteError: bookmarkError?.message,
            toggle: root ? { Task { await toggleBookmark(item) } } : nil
        )
    }

    private func loadBookmarks() async {
        do { bookmarks = try await favoritesStore.load(); bookmarkError = nil }
        catch { bookmarkError = error as? PrimeFavoriteError ?? .writeFailed }
    }

    private func toggleBookmark(_ item: PrimeCatalogItem) async {
        guard !changingBookmark else { return }
        changingBookmark = true
        defer { changingBookmark = false }
        let enabled = !bookmarks.contains { $0.id == item.id }
        do { bookmarks = try await favoritesStore.set(PrimeFavorite(item: item), enabled: enabled); bookmarkError = nil }
        catch { bookmarkError = error as? PrimeFavoriteError ?? .writeFailed }
    }

    private func updatePurchased(_ catalog: LibraryCatalog) {
        guard let filter = tab.purchasedFilter else { return }
        purchased = catalog.browse(filter: filter, sort: sort, purchasedOnly: true).map { Tile(title: $0, id: .title($0.id)) }
    }

    private func sortMenu(_ catalog: LibraryCatalog) -> some View {
        Menu {
            ForEach(LibrarySort.allCases) { option in
                Button {
                    sort = option
                    updatePurchased(catalog)
                } label: {
                    if sort == option { Label(option.label, systemImage: "checkmark") }
                    else { Text(option.label) }
                }
            }
        } label: {
            Label(sort.label, systemImage: "arrow.up.arrow.down")
                .accessibilityLabel("Sortierung: \(sort.label)")
        }
        .buttonStyle(LibraryControlStyle(focused: focus == .sort))
        .focused($focus, equals: .sort)
        .accessibilityIdentifier("library-sort")
    }

    private func posterTile(_ tile: Tile, selected: Bool) -> some View {
        let title = tile.title
        return VStack(alignment: .leading, spacing: 9) {
            LibraryPoster(title: title)
                .overlay {
                    RoundedRectangle(cornerRadius: 12)
                        .strokeBorder(LibraryStyle.accent.opacity(selected ? 1 : 0.20), lineWidth: selected ? 4 : 1)
                }
                .overlay(alignment: .topTrailing) {
                    if tile.bookmarked {
                        Image(systemName: "bookmark.fill").foregroundStyle(LibraryStyle.backgroundDeep)
                            .padding(10).background(LibraryStyle.accent, in: Circle())
                            .padding(12).accessibilityHidden(true)
                    }
                }
            Text(title.title)
                .font(.system(size: 23, weight: .semibold))
                .foregroundStyle(selected ? LibraryStyle.accent : .white)
                .lineLimit(1)
            Text([title.kind.label, title.releaseYear.map(String.init), title.edition?.name].compactMap { $0 }.joined(separator: " · "))
                .font(.system(size: 18, weight: .medium))
                .foregroundStyle(LibraryStyle.muted)
                .lineLimit(1)
            if let status = tile.availability, status != .included {
                Text(status.label)
                    .font(.system(size: 18))
                    .foregroundStyle(LibraryStyle.muted)
                    .lineLimit(2)
            }
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func loadErrorMessage(_ error: any Error) -> String {
        if let error = error as? PrimeDeviceError {
            switch error {
            case .sessionExpired, .loginRejected:
                return "Die Amazon-Sitzung ist nicht mehr gültig. Öffne Amazon-Konto und melde dich erneut an."
            case .credentialStorage:
                return "Die Amazon-Sitzung konnte im Schlüsselbund nicht verarbeitet werden."
            case .partialLibrary, .invalidContinuation, .invalidResponse:
                return "Die Amazon-Bibliothek konnte nicht vollständig gelesen werden. Bitte erneut laden."
            case .unsupportedMarketplace:
                return "Die Bibliothek dieses Kontos ist nicht dem deutschen Prime-Video-Marktplatz zugeordnet."
            default:
                return "Die Amazon-Bibliothek ist zurzeit nicht erreichbar. Bitte erneut laden."
            }
        }
        return loadFailureMessage ?? (error as? LibraryLoadError)?.message ?? "Die Bibliothek konnte nicht geladen werden."
    }

    private func failure(_ message: String) -> some View {
        VStack(spacing: 24) {
            ContentUnavailableView("Bibliothek konnte nicht geladen werden", systemImage: "exclamationmark.triangle",
                                   description: Text(message))
            Button("Erneut laden") { retry += 1 }
                .buttonStyle(LibraryControlStyle(focused: focus == .retry))
                .focused($focus, equals: .retry)
                .accessibilityIdentifier("library-retry")
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .defaultFocus($focus, .retry)
    }
}

private extension PrimeFavoriteError {
    var message: String {
        switch self {
        case .unsupportedVersion, .malformed: return "Favoriten konnten nicht gelesen werden. Die gespeicherten Daten bleiben erhalten."
        case .limitReached: return "Das lokale Favoritenlimit ist erreicht."
        case .writeFailed: return "Die Änderung konnte nicht lokal gespeichert werden."
        }
    }
}

private extension LibrarySort {
    var label: String {
        switch self {
        case .title: return "Titel A–Z"
        case .year: return "Erscheinungsjahr"
        case .acquired: return "Kaufdatum"
        }
    }
}

private extension LibraryLoadError {
    var message: String {
        switch self {
        case .fileUnavailable: return "Die lokale Datei ist nicht verfügbar."
        case .unsupportedVersion: return "Diese Version des Bibliotheksformats wird nicht unterstützt."
        case .malformedJSON, .invalidMetadata: return "Die lokale Datei enthält ungültige Daten."
        case .duplicateTitle, .duplicateInstallment, .duplicateAcquisition: return "Die lokale Datei enthält doppelte Einträge."
        case .invalidRelationship, .invalidAcquisition: return "Die lokale Datei enthält widersprüchliche Zuordnungen."
        }
    }
}


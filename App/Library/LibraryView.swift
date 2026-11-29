import SwiftUI

enum LibraryRoute: Hashable {
    case title(LibraryID)
    case playbackTests
    case purchaseImport
}

@MainActor
struct LibraryView: View {
    let repository: any LibraryRepository
    @State private var purchaseStore = PurchaseImportStore(scope: .demonstration)
    @State private var purchaseSnapshot = PurchaseImportSnapshot()
    @State private var purchaseStorageNeedsAttention = false

    private enum LoadState {
        case loading
        case ready(LibraryCatalog)
        case failed(LibraryLoadError)
    }

    private enum Focus: Hashable {
        case poster(LibraryID)
        case filter(LibraryFilter)
        case sort
        case playbackTests
        case retry
        case purchaseImport
    }

    @State private var state = LoadState.loading
    @State private var path: [LibraryRoute] = []
    @State private var visibleTitles: [LibraryTitle] = []
    @State private var filter = LibraryFilter.all
    @State private var sort = LibrarySort.title
    @State private var retry = 0
    @State private var didPlaceInitialFocus = false
    @State private var returningFrom: Focus?
    @FocusState private var focus: Focus?

    var body: some View {
        NavigationStack(path: $path) {
            GeometryReader { geometry in
                let width = max(1, geometry.size.width - 2 * 34)
                let columns = max(1, min(6, Int((width + 26) / (235 + 26))))
                VStack(alignment: .leading, spacing: 22) {
                    header
                    switch state {
                    case .loading:
                        ProgressView("Bibliothek wird geladen …")
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    case let .failed(error):
                        failure(error)
                    case let .ready(catalog):
                        library(catalog, columns: columns)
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
                    PlaybackTestView()
                        .libraryBackdrop()
                        .toolbar(.hidden, for: .navigationBar)
                case .purchaseImport:
                    if case let .ready(catalog) = state {
                        PurchaseImportView(catalog: catalog, store: purchaseStore) {
                            purchaseSnapshot = $0
                            purchaseStorageNeedsAttention = false
                        }
                    }
                case let .title(id):
                    if case let .ready(catalog) = state, let title = catalog[id] {
                        LibraryTitleView(title: title, catalog: catalog,
                                         importedPurchases: purchaseSnapshot.purchases(for: id, in: catalog.source))
                    }
                }
            }
        }
        .onChange(of: path) { oldPath, newPath in
            guard oldPath.isEmpty, let first = newPath.first else { return }
            switch first {
            case let .title(id): returningFrom = .poster(id)
            case .playbackTests: returningFrom = .playbackTests
            case .purchaseImport: returningFrom = .purchaseImport
            }
        }
        .task {
            do {
                let imported = try await purchaseStore.load()
                if !Task.isCancelled { purchaseSnapshot = imported.snapshot }
            } catch {
                if !Task.isCancelled { purchaseStorageNeedsAttention = true }
            }
        }
        .task(id: retry) {
            state = .loading
            didPlaceInitialFocus = false
            do {
                let catalog = try await repository.load()
                try Task.checkCancellation()
                visibleTitles = catalog.browse(filter: filter, sort: sort)
                state = .ready(catalog)
            } catch is CancellationError {
                return
            } catch {
                state = .failed(error as? LibraryLoadError ?? .fileUnavailable)
            }
        }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 30) {
            VStack(alignment: .leading, spacing: 5) {
                Text("Bibliothek")
                    .font(.system(size: 58, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                if case let .ready(catalog) = state {
                    Text(catalog.source.kind == .demonstration ? "Demobibliothek · Fiktive Titel" : "Lokaler Import")
                        .font(.system(size: 24, weight: .medium))
                        .foregroundStyle(LibraryStyle.muted)
                        .accessibilityIdentifier("library-source")
                }
            }
            Spacer()
            if case .loading = state {
                EmptyView()
            } else {
                NavigationLink(value: LibraryRoute.playbackTests) {
                    Label("Wiedergabetests", systemImage: "play.rectangle")
                }
                .buttonStyle(LibraryControlStyle(focused: focus == .playbackTests))
                .focused($focus, equals: .playbackTests)
                .accessibilityIdentifier("library-playback-tests")
                if case .ready = state {
                    NavigationLink(value: LibraryRoute.purchaseImport) {
                        Label(purchaseStorageNeedsAttention ? "Kaufimport prüfen" : "Kaufimport", systemImage: "tray.and.arrow.down")
                    }
                    .buttonStyle(LibraryControlStyle(focused: focus == .purchaseImport))
                    .focused($focus, equals: .purchaseImport)
                    .accessibilityIdentifier("library-purchase-import")
                }
            }
        }
        .focusSection()
    }

    private func library(_ catalog: LibraryCatalog, columns: Int) -> some View {
        let titles = visibleTitles
        let initial = titles.first.map { Focus.poster($0.id) } ?? .filter(filter)
        return VStack(alignment: .leading, spacing: 20) {
            controls(catalog)
                .focusSection()
            if titles.isEmpty {
                ContentUnavailableView(
                    "Keine Titel", systemImage: "rectangle.stack",
                    description: Text(catalog.titles.isEmpty ? "Die lokale Bibliothek ist leer." : "Für diesen Filter sind keine Titel hinterlegt.")
                )
            } else {
                ScrollViewReader { scroll in
                    ScrollView {
                        LazyVGrid(
                            columns: Array(repeating: GridItem(.flexible(), spacing: 26, alignment: .top), count: columns),
                            alignment: .leading, spacing: 28
                        ) {
                            ForEach(titles) { title in
                                NavigationLink(value: LibraryRoute.title(title.id)) {
                                    posterTile(title, selected: focus == .poster(title.id))
                                }
                                .buttonStyle(LibraryPosterButtonStyle())
                                .focusEffectDisabled()
                                .focused($focus, equals: .poster(title.id))
                                .accessibilityIdentifier("library-poster-\(title.id.rawValue)")
                                .id(title.id)
                            }
                        }
                        .padding(.horizontal, 6)
                        .padding(.vertical, 7)
                    }
                    .scrollClipDisabled()
                    .focusSection()
                    .onChange(of: filter) {
                        if let first = titles.first { scroll.scrollTo(first.id, anchor: .top) }
                    }
                    .onChange(of: sort) {
                        if let first = titles.first { scroll.scrollTo(first.id, anchor: .top) }
                    }
                }
            }
        }
        .defaultFocus($focus, initial)
        .task {
            guard !didPlaceInitialFocus, path.isEmpty else { return }
            await Task.yield()
            guard !Task.isCancelled, path.isEmpty else { return }
            focus = initial
            didPlaceInitialFocus = true
        }
        .onChange(of: path.isEmpty) { _, isRoot in
            guard isRoot, let returningFrom else { return }
            focus = returningFrom
            self.returningFrom = nil
        }
    }

    private func controls(_ catalog: LibraryCatalog) -> some View {
        HStack(spacing: 14) {
            ForEach(LibraryFilter.allCases) { option in
                Button(option.label) {
                    filter = option
                    visibleTitles = catalog.browse(filter: filter, sort: sort)
                }
                    .buttonStyle(LibraryControlStyle(focused: focus == .filter(option), selected: filter == option))
                    .focused($focus, equals: .filter(option))
                    .accessibilityAddTraits(filter == option ? .isSelected : [])
                    .accessibilityIdentifier("library-filter-\(option.rawValue)")
            }
            Spacer()
            Menu {
                ForEach(LibrarySort.allCases) { option in
                    Button {
                        sort = option
                        visibleTitles = catalog.browse(filter: filter, sort: sort)
                    } label: {
                        if sort == option {
                            Label(option.label, systemImage: "checkmark")
                        } else {
                            Text(option.label)
                        }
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
    }

    private func posterTile(_ title: LibraryTitle, selected: Bool) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            LibraryPoster(title: title)
                .overlay {
                    RoundedRectangle(cornerRadius: 12)
                        .strokeBorder(selected ? LibraryStyle.accent : .white.opacity(0.12), lineWidth: selected ? 4 : 1)
                }
            Text(title.title)
                .font(.system(size: 23, weight: .semibold))
                .foregroundStyle(selected ? LibraryStyle.accent : .white)
                .lineLimit(1)
            Text([title.kind.label, title.releaseYear.map(String.init), title.edition?.name].compactMap { $0 }.joined(separator: " · "))
                .font(.system(size: 18, weight: .medium))
                .foregroundStyle(LibraryStyle.muted)
                .lineLimit(1)
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func failure(_ error: LibraryLoadError) -> some View {
        VStack(spacing: 24) {
            ContentUnavailableView("Bibliothek konnte nicht geladen werden", systemImage: "exclamationmark.triangle",
                                   description: Text(error.message))
            Button("Erneut laden") { retry += 1 }
                .buttonStyle(LibraryControlStyle(focused: focus == .retry))
                .focused($focus, equals: .retry)
                .accessibilityIdentifier("library-retry")
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .defaultFocus($focus, .retry)
    }
}

private extension LibraryFilter {
    var label: String {
        switch self {
        case .all: return "Alle Titel"
        case .movies: return "Filme"
        case .series: return "Serien"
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

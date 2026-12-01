import SwiftUI
import UIKit

struct PrimeDetailPresentation {
    let availability: PrimeAvailability
    var isFavorite: Bool?
    var favoriteError: String?
    var toggle: (() -> Void)?
}

struct LibraryTitleView: View {
    let title: LibraryTitle
    let catalog: LibraryCatalog
    var prime: PrimeDetailPresentation?
    var childRoute: (LibraryID) -> LibraryRoute = { .title($0) }
    @Environment(\.dismiss) private var dismiss
    @FocusState private var backFocused: Bool
    @FocusState private var favoriteFocused: Bool
    @FocusState private var primeVideoFocused: Bool
    @State private var primeVideoOpenFailed = false
    @State private var primeVideoOpening = false

    private var primeVideoLink: PrimeVideoTitleLink? { catalog.primeVideoLink(for: title.id) }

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
                    if let link = primeVideoLink {
                        Button {
                            guard !primeVideoOpening else { return }
                            primeVideoOpening = true
                            primeVideoOpenFailed = false
                            Task {
                                defer { primeVideoOpening = false }
                                if let appURL = link.appURL, await UIApplication.shared.open(appURL) {
                                    return
                                }
                                let opened = await UIApplication.shared.open(link.webURL, options: [.universalLinksOnly: true])
                                primeVideoOpenFailed = !opened
                            }
                        } label: {
                            Label("In Prime Video öffnen", systemImage: "arrow.up.right.square")
                        }
                        .buttonStyle(LibraryControlStyle(focused: primeVideoFocused))
                        .focused($primeVideoFocused)
                        .accessibilityIdentifier("library-open-prime-video")
                    }
                    if let prime, let isFavorite = prime.isFavorite, let toggle = prime.toggle {
                        Button(action: toggle) {
                            Label(isFavorite ? "Vormerkung entfernen" : "Merken", systemImage: isFavorite ? "bookmark.fill" : "bookmark")
                        }
                        .buttonStyle(LibraryControlStyle(focused: favoriteFocused))
                        .focused($favoriteFocused)
                        .accessibilityIdentifier("library-prime-favorite-action")
                    }
                }

                HStack(alignment: .top, spacing: 54) {
                    VStack(spacing: 10) {
                        LibraryPoster(title: title)
                        if title.poster == nil {
                            Text("Kein Poster hinterlegt")
                                .font(.system(size: 21))
                                .foregroundStyle(LibraryStyle.muted)
                        }
                    }
                    .frame(width: 282)
                    metadata
                }
                installments
            }
            .padding(.horizontal, 40)
            .padding(.top, 14)
            .padding(.bottom, 40)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .libraryBackdrop()
        .toolbar(.hidden, for: .navigationBar)
    }

    private var metadata: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(catalog.source.kind == .demonstration ? "Fiktiver Titel · Demobibliothek" : "Lokaler Import")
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
            Text([title.installmentLabel, title.releaseYear.map(String.init), title.durationMinutes.map { "\($0) Min." }, title.edition?.name]
                .compactMap { $0 }.joined(separator: " · "))
                .font(.system(size: 25, weight: .medium))
                .foregroundStyle(LibraryStyle.muted)
            if let synopsis = title.synopsis {
                Text(synopsis)
                    .font(.system(size: 27))
                    .fixedSize(horizontal: false, vertical: true)
            }
            VStack(alignment: .leading, spacing: 7) {
                let purchases = catalog.purchases(for: title.id)
                if let prime {
                    Text(prime.availability.label)
                        .accessibilityIdentifier("library-prime-availability")
                } else if purchases.isEmpty {
                    Text("Kein Kauf für diesen Eintrag hinterlegt.")
                } else {
                    let label = catalog.source.kind == .demonstration ? "Simulierter Kauf" : "Kaufhistorie aus lokalem Import"
                    ForEach(purchases, id: \.id) { purchase in
                        Text("\(label) · \(purchase.date ?? "Datum unbekannt")")
                    }
                }
                Text(title.entitlement.label)
                    .accessibilityIdentifier("library-entitlement")
                if primeVideoOpenFailed {
                    Text("tvOS konnte den Titel-Link nicht an Prime Video übergeben.")
                        .accessibilityIdentifier("library-open-prime-video-failed")
                }
                if primeVideoLink == nil, prime != nil || catalog.playbackSelection(for: title.id) != nil {
                    Label("Amazon-Wiedergabe nicht verfügbar", systemImage: "play.slash")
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
    private var installments: some View {
        if title.kind == .series || title.kind == .season {
            let children = catalog.children(of: title.id)
            VStack(alignment: .leading, spacing: 14) {
                Text(title.kind == .series ? "Staffeln" : "Episoden")
                    .font(.system(size: 35, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                if children.isEmpty {
                    Text("Keine Einträge hinterlegt.")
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

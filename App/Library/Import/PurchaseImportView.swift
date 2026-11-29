import SwiftUI

@MainActor
struct PurchaseImportView: View {
    let catalog: LibraryCatalog
    let store: PurchaseImportStore
    let didSave: (PurchaseImportSnapshot) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var page = Page.overview
    @State private var state: PurchaseImportState?
    @State private var reviews: [PurchaseReview] = []
    @State private var preview: PurchaseImportPreview?
    @State private var choices: [Int: LibraryID] = [:]
    @State private var feedback: String?
    @State private var error: String?
    @State private var busy = false
    @State private var requestedFocus: Target?
    @FocusState private var focus: Target?

    private enum Page: Hashable {
        case overview, preview, input(Int), saved(PurchaseRecordID), reset
    }

    private enum Target: Hashable {
        case back, open, apply, reset, confirmReset, unresolved, input(Int), saved(PurchaseRecordID), candidate(LibraryID)
    }

    var body: some View {
        ScrollViewReader { reader in
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    action("Zurück", id: "purchase-back", target: .back, action: back)
                    Text(title)
                        .font(.system(size: 55, weight: .semibold))
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier("purchase-heading")
                    Text("Demoimport · Fiktive Kaufdaten")
                        .font(.system(size: 25, weight: .medium))
                        .foregroundStyle(LibraryStyle.accent)
                    Text("Externe Sicherung nicht eingerichtet. Die lokale Arbeitskopie kann verloren gehen.")
                        .font(.system(size: 23))
                        .foregroundStyle(LibraryStyle.muted)
                        .accessibilityIdentifier("purchase-backup-unavailable")
                    if let error {
                        Text(error)
                            .foregroundStyle(LibraryStyle.accent)
                            .accessibilityIdentifier("purchase-error")
                    }
                    if busy { ProgressView("Importdaten werden verarbeitet …") }
                    content
                }
                .frame(maxWidth: 1240, alignment: .leading)
                .padding(.horizontal, 42)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .task(id: page) {
                let target = requestedFocus ?? initialFocus
                requestedFocus = nil
                reader.scrollTo(target, anchor: .center)
                await Task.yield()
                if !Task.isCancelled { focus = target }
            }
        }
        .libraryBackdrop()
        .toolbar(.hidden, for: .navigationBar)
        .onExitCommand(perform: back)
        .task { await load() }
    }

    private var title: String {
        switch page {
        case .overview: return "Kaufbelege importieren"
        case .preview: return "Importvorschau"
        case .input: return "Beleg in der Vorschau"
        case .saved: return "Gespeicherter Beleg"
        case .reset: return "Demoimport zurücksetzen?"
        }
    }

    private var initialFocus: Target {
        switch page {
        case .overview: return .open
        case .preview: return .apply
        case .input, .saved: return .back
        case .reset: return .back
        }
    }

    @ViewBuilder
    private var content: some View {
        switch page {
        case .overview: overview
        case .preview:
            if let preview { previewContent(preview) }
        case let .input(index):
            if let row = preview?.rows[index] { inputDetail(row) }
        case let .saved(id):
            if let review = reviews.first(where: { $0.id == id }) { savedDetail(review) }
        case .reset:
            Text("Das löscht ausschließlich die importierten Demobelege und deren Zuordnungen. Der Demokatalog bleibt erhalten.")
            action("Demobelege endgültig löschen", id: "purchase-confirm-reset", target: .confirmReset) {
                Task { await reset() }
            }
        }
    }

    private var overview: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("In dieser Version ist die Beispieldatei eingebaut. Eine Übertragung eigener Dateien ist noch nicht verfügbar.")
                .foregroundStyle(LibraryStyle.muted)
            action("Demodatei prüfen", id: "purchase-open-demo", target: .open) {
                Task { await openPreview() }
            }
            if reviews.isEmpty, state != nil {
                Text("Keine importierten Belege.")
                    .accessibilityIdentifier("purchase-empty")
            }
            if let feedback {
                Text(feedback)
                    .foregroundStyle(LibraryStyle.accent)
                    .accessibilityIdentifier("purchase-applied")
            }
            if let state {
                Text("\(reviews.count) gespeicherte Belege · \(reviews.filter { $0.confirmedID != nil }.count) zugeordnet")
                    .accessibilityIdentifier("purchase-saved-summary")
                if state.recovered {
                    Text("Eine gültige lokale Fassung wurde wiederhergestellt. Prüfe die Liste auf fehlende Änderungen.")
                        .foregroundStyle(LibraryStyle.accent)
                }
            }
            if !reviews.isEmpty || (state == nil && error != nil) {
                action("Demoimport zurücksetzen", id: "purchase-reset", target: .reset) {
                    show(.reset)
                }
            }
            LazyVStack(alignment: .leading, spacing: 12) {
                ForEach(reviews) { review in
                    action("\(review.purchase.original.record.title) · \(review.status.label)",
                           id: "purchase-saved-\(review.id.recordID.rawValue)", target: .saved(review.id), row: true) {
                        show(.saved(review.id))
                    }
                }
            }
        }
    }

    private func previewContent(_ preview: PurchaseImportPreview) -> some View {
        let count = preview.counts
        return VStack(alignment: .leading, spacing: 16) {
            Text("\(count.total) Zeilen · \(count.new) neu · \(count.duplicate) doppelt · \(count.conflict) Konflikte · \(count.invalid) ungültig")
                .accessibilityIdentifier("purchase-preview-summary")
            Text("\(count.suggested) Einzelvorschläge · \(count.ambiguous) mehrdeutig · \(count.unmatched) ohne Treffer · \(choices.count) ausgewählt")
                .foregroundStyle(LibraryStyle.muted)
            if count.new + count.conflict > 0 {
                action("Import übernehmen", id: "purchase-apply", target: .apply) {
                    Task { await apply(preview) }
                }
                Text("Ohne Auswahl bleiben neue Belege offen. Konflikte werden separat erhalten. Ungültige Zeilen werden übersprungen.")
                    .font(.system(size: 24))
                    .foregroundStyle(LibraryStyle.muted)
            } else {
                Text("Keine neuen gültigen Belege oder Revisionen.")
            }
            LazyVStack(alignment: .leading, spacing: 12) {
                ForEach(preview.rows) { row in
                    let name = row.record?.title ?? "Zeile \(row.id + 1)"
                    action("\(name) · \(previewLabel(row))",
                           id: "purchase-preview-row-\(row.id)", target: .input(row.id), row: true) {
                        show(.input(row.id))
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func inputDetail(_ row: PurchaseImportPreview.Row) -> some View {
        if let record = row.record {
            recordDetails(record)
            Text(previewLabel(row))
                .foregroundStyle(LibraryStyle.accent)
                .accessibilityIdentifier("purchase-match-status")
            if row.disposition == .new {
                candidateList(row.candidates) { id in
                    choices[row.id] = id
                    back()
                }
            }
        } else {
            Text(row.error?.displayMessage ?? "Ungültiger Beleg")
        }
    }

    private func savedDetail(_ review: PurchaseReview) -> some View {
        let purchase = review.purchase
        return VStack(alignment: .leading, spacing: 12) {
            recordDetails(purchase.original.record)
            Text("Quelle \(purchase.source.id.rawValue) · Paket \(purchase.original.batchID.rawValue)")
                .foregroundStyle(LibraryStyle.muted)
            Text(review.status.label)
                .foregroundStyle(LibraryStyle.accent)
                .accessibilityIdentifier("purchase-match-status")
            if let id = review.confirmedID, let title = catalog[id] {
                Text("Zugeordnet zu \(candidateTitle(title))")
                    .accessibilityIdentifier("purchase-confirmed-title")
            } else if purchase.association != nil {
                Text("Die frühere Zuordnung verweist auf einen Eintrag außerhalb dieses Katalogs.")
            }
            candidateList(review.candidates, saving: true, linked: purchase.association != nil) { id in
                Task { await associate(review.id, title: id) }
            }
            ForEach(purchase.revisions.indices, id: \.self) { index in
                let revision = purchase.revisions[index]
                Divider()
                Text("Abweichende Quellfassung · Paket \(revision.batchID.rawValue)")
                    .font(.system(size: 27, weight: .semibold))
                recordDetails(revision.record)
            }
        }
    }

    private func recordDetails(_ record: SourcePurchase) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(record.title)
                .font(.system(size: 40, weight: .semibold))
                .accessibilityIdentifier("purchase-record-title")
            if let originalTitle = record.originalTitle { Text(originalTitle) }
            let details = [
                record.kind?.label, record.year.map(String.init), record.edition, record.seriesTitle,
                record.seasonNumber.map { "Staffel \($0)" }, record.episodeNumber.map { "Episode \($0)" },
                record.marketplace
            ].compactMap { $0 }
            if !details.isEmpty { Text(details.joined(separator: " · ")) }
            Text("\(record.acquisition.label) · \(record.status?.label ?? "Status nicht angegeben") · \(record.acquisitionDate ?? "Datum unbekannt")")
            if let ids = record.providerIDs, !ids.isEmpty {
                Text(ids.map { "\($0.namespace.rawValue) \($0.value) (\($0.marketplace))" }.joined(separator: " · "))
            }
            if let reference = record.referenceID {
                Text("Belegreferenz \(reference.rawValue)")
            }
        }
        .foregroundStyle(LibraryStyle.muted)
    }

    @ViewBuilder
    private func candidateList(_ candidates: [PurchaseCandidate], saving: Bool = false, linked: Bool = false,
                               choose: @escaping (LibraryID?) -> Void) -> some View {
        if candidates.isEmpty {
            Text("Kein passender Katalogeintrag gefunden.")
        } else {
            Text("Katalogvorschläge")
                .font(.system(size: 30, weight: .semibold))
        }
        action(linked ? "Zuordnung entfernen" : "Ohne Zuordnung behalten", id: "purchase-unresolved", target: .unresolved) {
            choose(nil)
        }
        ForEach(candidates) { candidate in
            if let title = catalog[candidate.id] {
                let basis = candidate.basis == .providerID ? "Kennung stimmt überein" : "Titel stimmt überein"
                let name = candidateTitle(title)
                action(saving ? "Verknüpfen mit \(name) · \(basis)" : "\(name) · \(basis)",
                       id: "purchase-candidate-\(candidate.id.rawValue)", target: .candidate(candidate.id), row: true) {
                    choose(candidate.id)
                }
            }
        }
    }

    private func candidateTitle(_ title: LibraryTitle) -> String {
        let parent = title.parentID.flatMap { catalog[$0] }
        let series = title.kind == .episode ? parent?.parentID.flatMap { catalog[$0] } : parent
        let seriesContext = series.map(\.title)
        let seasonNumber = title.kind == .episode ? parent?.number : title.kind == .season ? title.number : nil
        return [title.title, title.edition?.name, title.releaseYear.map(String.init), seriesContext,
                seasonNumber.map { "Staffel \($0)" }, title.kind == .episode ? title.number.map { "Episode \($0)" } : nil]
            .compactMap { $0 }.joined(separator: " · ")
    }

    private func action(_ label: String, id: String, target: Target, row: Bool = false,
                        action run: @escaping () -> Void) -> some View {
        Button(action: run) {
            Text(label)
                .lineLimit(2)
                .frame(maxWidth: row ? .infinity : nil, alignment: .leading)
        }
        .buttonStyle(LibraryControlStyle(focused: focus == target))
        .focused($focus, equals: target)
        .accessibilityIdentifier(id)
        .id(target)
        .disabled(busy)
    }

    private func previewLabel(_ row: PurchaseImportPreview.Row) -> String {
        switch row.disposition {
        case .duplicate: return "Doppelt"
        case .conflict: return "Konflikt"
        case .invalid: return "Ungültig"
        case .new:
            if let id = choices[row.id], let target = catalog[id] { return "Ausgewählt: \(candidateTitle(target))" }
            switch row.candidates.count {
            case 0: return "Ohne Treffer"
            case 1: return "Vorschlag"
            default: return "Mehrdeutig"
            }
        }
    }

    private func show(_ next: Page, focus target: Target? = nil) {
        error = nil
        requestedFocus = target
        page = next
    }

    private func back() {
        guard !busy else { return }
        switch page {
        case .overview: dismiss()
        case .preview:
            preview = nil
            choices = [:]
            show(.overview)
        case let .input(index): show(.preview, focus: .input(index))
        case let .saved(id): show(.overview, focus: .saved(id))
        case .reset: show(.overview, focus: .reset)
        }
    }

    private func load() async {
        do { await refresh(try await store.load()) }
        catch { report(error) }
    }

    private func openPreview() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            let file = Bundle.main.url(forResource: "DemoPurchaseImport", withExtension: "json")
            preview = try await store.demoPreview(file: file, catalog: catalog)
            choices = [:]
            show(.preview, focus: preview.map { $0.counts.new + $0.counts.conflict > 0 ? .apply : .back })
        } catch { report(error) }
    }

    private func apply(_ preview: PurchaseImportPreview) async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            let result = try await store.apply(preview, choices: choices)
            await refresh(result.state)
            feedback = "Lokal gespeichert: \(result.added) Belege · \(result.linked) Zuordnungen · \(result.revisions) abweichende Fassungen"
            self.preview = nil
            choices = [:]
            show(.overview)
        } catch { report(error) }
    }

    private func associate(_ id: PurchaseRecordID, title: LibraryID?) async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            await refresh(try await store.associate(id, with: title, in: catalog))
            error = nil
            feedback = title == nil ? "Lokale Zuordnung entfernt. Der Beleg bleibt erhalten." : "Zuordnung lokal gespeichert."
        } catch { report(error) }
    }

    private func reset() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            await refresh(try await store.resetDemonstration())
            feedback = "Demoimport zurückgesetzt."
            show(.overview)
        } catch { report(error) }
    }

    private func refresh(_ loaded: PurchaseImportState) async {
        didSave(loaded.snapshot)
        state = loaded
        reviews = await store.reviews(of: loaded, in: catalog)
    }

    private func report(_ problem: any Error) {
        if problem is CancellationError { return }
        error = (problem as? PurchaseImportError ?? .storageUnavailable).displayMessage
    }
}

extension SourcePurchase.Acquisition {
    var label: String {
        switch self {
        case .purchase: return "Kauf"
        case .rental: return "Leihe"
        case .subscription: return "Abo"
        case .unknown: return "Erwerbsart unbekannt"
        }
    }
}

extension SourcePurchase.Status {
    var label: String {
        switch self {
        case .completed: return "laut Quelle abgeschlossen"
        case .refunded: return "laut Quelle erstattet"
        case .cancelled: return "laut Quelle storniert"
        case .pending: return "laut Quelle ausstehend"
        case .unknown: return "Status unbekannt"
        }
    }
}

private extension PurchaseReview.Status {
    var label: String {
        switch self {
        case .unresolved: return "Offen · ohne Treffer"
        case .suggested: return "Offen · Vorschlag"
        case .ambiguous: return "Offen · mehrdeutig"
        case .confirmed: return "Zugeordnet"
        case .conflict: return "Konflikt"
        }
    }
}

private extension PurchaseImportError {
    var displayMessage: String {
        switch self {
        case .inputUnavailable: return "Die lokale Beispieldatei konnte nicht gelesen werden."
        case .inputTooLarge, .tooManyRecords: return "Die Eingabe überschreitet die Importgrenze."
        case .malformedDocument: return "Das Dokument entspricht nicht dem Importformat."
        case .unsupportedVersion: return "Diese Datenversion wird nicht unterstützt."
        case .unknownField: return "Die Eingabe enthält ein unbekanntes Feld."
        case .invalidRecord: return "Pflichtangaben fehlen oder sind ungültig."
        case .invalidDate: return "Der Beleg enthält kein gültiges Kalenderdatum."
        case .invalidIdentifiers: return "Kennungen fehlen, widersprechen sich oder sind ungültig."
        case .inconsistentMedia: return "Medientyp, Staffel oder Episode ergeben keinen gültigen Beleg."
        case .wrongScope: return "Die Quelle gehört nicht zu diesem Importbereich."
        case .stalePreview: return "Der gespeicherte Stand wurde geändert. Öffne die Vorschau erneut."
        case .invalidAssociation: return "Dieser Katalogeintrag kann dem Beleg nicht zugeordnet werden."
        case .storageLimit: return "Der lokale Speichergrenzwert ist erreicht. Der bisherige Stand bleibt erhalten."
        case .storageUnavailable: return "Der Importstand konnte nicht gespeichert werden."
        case .damagedStorage: return "Der gespeicherte Importstand konnte nicht gelesen werden."
        case .workingCopyMissing: return "Die Arbeitskopie fehlt. Für diesen Stand ist keine Sicherung verfügbar."
        case .migrationFailed: return "Die Migration konnte nicht abgeschlossen werden. Die bisherigen Kopien wurden nicht gelöscht."
        case .storageConflict: return "Die Arbeitskopie wurde inzwischen geändert. Öffne die Vorschau erneut."
        }
    }
}

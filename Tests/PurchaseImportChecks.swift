import Foundation

@main
struct PurchaseImportChecks {
    private struct Failure: Error { let message: String }

    static func main() async {
        do {
            let resources = URL(fileURLWithPath: "App/Library/Resources", isDirectory: true)
            let catalog = try await LocalLibraryRepository(
                fileURL: resources.appendingPathComponent("DemoLibrary.json")
            ).load()
            let demo = try Data(contentsOf: resources.appendingPathComponent("DemoPurchaseImport.json"))
            let checks: [(String, () async throws -> Void)] = [
                ("demo decoding, preview totals and no writes", { try await demoPreview(demo, catalog) }),
                ("version, required fields, dates and size limits", validation),
                ("duplicate source IDs, isolated sources and later batches", { try await identity(catalog) }),
                ("many editions and transparent title matching", { try matching(catalog) }),
                ("exact provider namespace and marketplace", providerMatching),
                ("season, episode and parent relationships", { try relationships(catalog) }),
                ("independent unresolved evidence, idempotency and confirmation", { try await apply(demo, catalog) }),
                ("conflicting source revisions preserved without granting rights", { try await conflicts(catalog) }),
                ("association correction and unlink survive reloading", { try await correction(demo, catalog) }),
                ("atomic failure, stale preview and previous snapshot recovery", { try await recovery(demo, catalog) }),
                ("corrupt and future versions fail closed", corruptStorage),
                ("storage capacity failure preserves valid snapshot", { try await capacity(catalog) }),
                ("demo reset touches only the demo namespace", { try await scopeReset(demo, catalog) }),
                ("bounded diagnostics omit rejected values", diagnostics),
                ("400-record preview, apply, and reload", scale)
            ]
            for (label, check) in checks {
                try await check()
                print("PASS \(label)")
            }
            print("\(checks.count)/\(checks.count) purchase-import checks passed")
        } catch let failure as Failure {
            print("FAIL \(failure.message)")
            exit(1)
        } catch let error as PurchaseImportError {
            print("FAIL \(error)")
            exit(1)
        } catch {
            print("FAIL unexpected test error")
            exit(1)
        }
    }

    private static func demoPreview(_ data: Data, _ catalog: LibraryCatalog) async throws {
        let backend = MemoryStorage()
        let store = PurchaseImportStore(scope: .demonstration, storage: backend)
        let preview = try await store.preview(data, catalog: catalog)
        let expected = PurchaseImportPreview.Counts(total: 12, new: 8, duplicate: 1, conflict: 2, invalid: 1,
                                                   suggested: 5, ambiguous: 1, unmatched: 2)
        try require(preview.source.kind == .demonstration && preview.batchID == LibraryID("demo-paket-01"), "demo source")
        try require(preview.counts == expected, "demo counters")
        try require(try await store.load().snapshot.purchases.isEmpty && backend.writes == 0, "preview mutated durable state")
    }

    private static func validation() throws {
        try rejects(.unsupportedVersion) { _ = try PurchaseImportBatch.decode(document([], version: 2)) }
        try rejects(.malformedDocument) { _ = try PurchaseImportBatch.decode(Data(#"{"schemaVersion":1}"#.utf8)) }
        try rejects(.inputTooLarge) { _ = try PurchaseImportBatch.decode(Data(count: PurchaseImportBatch.maximumInputBytes + 1)) }
        try rejects(.tooManyRecords) {
            _ = try PurchaseImportBatch.decode(document(Array(repeating: self.record("same"), count: 1_001)))
        }
        let batch = try PurchaseImportBatch.decode(document([
            ["id": "bad"], record("invalid id"), record("ok", extra: ["acquisitionDate": "2023-02-29"]),
            record("valid", extra: ["acquisitionDate": "2024-02-29"]), record("inconsistent", extra: ["kind": "movie", "seasonNumber": 2]),
            record("market", extra: ["marketplace": "DE", "providerIDs": [provider("asin", "id", "AT")]])
        ]))
        try require(batch.rows.compactMap { try? $0.get() }.map(\.id) == [LibraryID("valid")], "invalid rows filtered")
        try require(errors(batch) == [.invalidRecord, .invalidRecord, .invalidDate, .inconsistentMedia, .invalidIdentifiers], "typed validation")
    }

    private static func identity(_ catalog: LibraryCatalog) async throws {
        let store = PurchaseImportStore(scope: .localFile, storage: MemoryStorage())
        let initial = record("shared")
        let repeated = try await store.preview(document([initial, initial]), catalog: catalog)
        try require(repeated.counts.new == 1 && repeated.counts.duplicate == 1, "intra-batch duplicate")
        _ = try await store.apply(repeated, choices: [:])
        let later = try await store.preview(document([initial, record("distinct")], batchID: "later"), catalog: catalog)
        try require(later.counts.new == 1 && later.counts.duplicate == 1, "source record repeated across batches")
        _ = try await store.apply(later, choices: [:])
        let independent = try await store.preview(document([initial], sourceID: "other"), catalog: catalog)
        let state = try await store.apply(independent, choices: [:]).state.snapshot
        try require(state.purchases.count == 3 && Set(state.purchases.map(\.id)).count == 3, "distinct acquisitions and sources survive")
        try require(state.purchases.first?.original.batchID == LibraryID("batch"), "original provenance unchanged")
    }

    private static func matching(_ catalog: LibraryCatalog) throws {
        let matcher = PurchaseMatcher(catalog: catalog)
        let archive = try decode(record("a", title: "Archiv aus Glas"))
        let editions = matcher.candidates(for: archive)
        try require(editions.map(\.id) == ["film-archiv-kino", "film-archiv-studio"].map(LibraryID.init), "ambiguous titles")
        let variant = try decode(record("a", title: "Archiv aus Glas", extra: ["edition": "Studiofassung"]))
        try require(matcher.candidates(for: variant).map(\.id) == [LibraryID("film-archiv-studio")], "edition constrains candidates")
        let title = try decode(record("t", title: "Am Rand der Gezeiten", extra: ["year": 1810]))
        try require(matcher.candidates(for: title).isEmpty, "contradictory year")
        let original = try decode(record("t", title: "The Edge of the Tide", extra: ["kind": "movie"]))
        try require(matcher.candidates(for: original).first?.id == LibraryID("film-gezeiten"), "known original title")
        try require(matcher.candidates(for: try decode(record("u", title: "Nicht im Katalog"))).isEmpty, "unmatched survives")
    }

    private static func providerMatching() throws {
        let catalog = try makeCatalog([
            catalogTitle("a", "Film A", ids: [provider("asin", "same", "DE")]),
            catalogTitle("b", "Film B", ids: [provider("gti", "same", "DE")]),
            catalogTitle("c", "Film A", ids: [provider("asin", "same", "AT")])
        ])
        let matcher = PurchaseMatcher(catalog: catalog)
        let exact = try decode(record("p", title: "Film A", extra: ["providerIDs": [provider("asin", "same", "DE")]]))
        try require(matcher.candidates(for: exact) == [PurchaseCandidate(id: LibraryID("a"), basis: .providerID)], "exact ID scope")
        let contradictory = try decode(record("p", title: "Film A", extra: ["providerIDs": [provider("asin", "other", "DE")]]))
        try require(matcher.candidates(for: contradictory).isEmpty, "different same-namespace ID blocks title fallback")
        let gti = try decode(record("p", title: "Unknown", extra: ["providerIDs": [provider("gti", "same", "DE")]]))
        try require(matcher.candidates(for: gti).map(\.id) == [LibraryID("b")], "raw identifier not cross-matched")
        let many = try decode(record("p", extra: ["providerIDs": [provider("asin", "same", "DE"), provider("gti", "same", "DE")]]))
        let reordered = try decode(record("p", extra: ["providerIDs": [provider("gti", "same", "DE"), provider("asin", "same", "DE")]]))
        try require(many.hasSameEvidence(as: reordered), "identifier order not a source revision")
    }

    private static func relationships(_ catalog: LibraryCatalog) throws {
        let matcher = PurchaseMatcher(catalog: catalog)
        let season = try decode(record("s", title: "Inselprotokolle", extra: ["kind": "season", "seasonNumber": 1]))
        try require(matcher.candidates(for: season).map(\.id) == [LibraryID("insel-s1")], "series name plus explicit season")
        let episode = try decode(record("e", title: "Das Wetterfenster", extra: [
            "kind": "episode", "seriesTitle": "Inselprotokolle", "seasonNumber": 1, "episodeNumber": 1
        ]))
        try require(matcher.candidates(for: episode).map(\.id) == [LibraryID("insel-s1-e1")], "exact season/episode hierarchy")
        let wrong = try decode(record("e", title: "Das Wetterfenster", extra: [
            "kind": "episode", "seriesTitle": "Andere Serie", "seasonNumber": 1, "episodeNumber": 1
        ]))
        try require(matcher.candidates(for: wrong).isEmpty, "no candidate in incompatible parent series")
    }

    private static func apply(_ data: Data, _ catalog: LibraryCatalog) async throws {
        let backend = MemoryStorage()
        let store = PurchaseImportStore(scope: .demonstration, storage: backend)
        let preview = try await store.preview(data, catalog: catalog)
        do {
            _ = try await store.apply(preview, choices: [1: LibraryID("film-stern")])
            throw Failure(message: "unverified choice was applied")
        } catch PurchaseImportError.invalidAssociation {}
        let committed = try await store.apply(preview, choices: [0: LibraryID("film-gezeiten"), 4: LibraryID("insel-s1")])
        let snapshot = committed.state.snapshot
        try require(committed.added == 9 && committed.revisions == 1 && committed.linked == 2, "actual apply counts")
        try require(snapshot.purchases.first { $0.id.recordID == LibraryID("leuchtturm") }?.association == nil
                    && snapshot.purchases.contains { $0.id.recordID == LibraryID("leuchtturm") }, "unmatched evidence retained")
        try require(snapshot.purchases(for: LibraryID("insel-s1-e1"), in: catalog.source).isEmpty, "do not inherit from season")
        try require(catalog.purchases(for: LibraryID("film-gezeiten")).count == 1
                    && catalog[LibraryID("film-gezeiten")]?.entitlement == .unknown
                    && catalog[LibraryID("film-gezeiten")]?.playbackAvailability == .unknown, "catalog and rights unchanged")
        let repeatPreview = try await store.preview(data, catalog: catalog)
        try require(repeatPreview.counts.duplicate == 11 && repeatPreview.counts.invalid == 1, "all valid observations duplicate")
        let repeated = try await store.apply(repeatPreview, choices: [:])
        try require(repeated.state.snapshot == snapshot && backend.writes == 1, "idempotent apply writes nothing")
    }

    private static func conflicts(_ catalog: LibraryCatalog) async throws {
        let store = PurchaseImportStore(scope: .localFile, storage: MemoryStorage())
        let first = record("r", title: "Archiv aus Glas", extra: ["status": "completed"])
        let changed = record("r", title: "Archiv aus Glas", extra: ["status": "refunded"])
        let initial = try await store.preview(document([first]), catalog: catalog)
        _ = try await store.apply(initial, choices: [0: LibraryID("film-archiv-kino")])
        let newer = try await store.preview(document([changed], batchID: "second"), catalog: catalog)
        try require(newer.counts.conflict == 1 && newer.rows[0].candidates.isEmpty, "revision conflict has no link action in preview")
        let stored = try await store.apply(newer, choices: [:]).state
        let entry = try unwrap(stored.snapshot.purchases.first, "stored conflict")
        try require(entry.original.record.status == .completed && entry.revisions.first?.record.status == .refunded
                    && entry.association?.titleID == LibraryID("film-archiv-kino"), "preserved both versions and explicit link")
        try require(stored.reviews(in: catalog).first?.status == .conflict, "conflict visibly classified")
    }

    private static func correction(_ data: Data, _ catalog: LibraryCatalog) async throws {
        let backend = MemoryStorage()
        let store = PurchaseImportStore(scope: .demonstration, storage: backend)
        let preview = try await store.preview(data, catalog: catalog)
        let original = try await store.apply(preview, choices: [1: LibraryID("film-archiv-kino")]).state
        let id = PurchaseRecordID(source: preview.source, recordID: LibraryID("archiv"))
        let reopened = PurchaseImportStore(scope: .demonstration, storage: backend)
        let loaded = try await reopened.load()
        try require(loaded.snapshot == original.snapshot, "association persists in serialized snapshot")
        _ = try await reopened.associate(id, with: LibraryID("film-archiv-studio"), in: catalog)
        let corrected = try await store.load().snapshot
        try require(corrected.purchases(for: LibraryID("film-archiv-kino"), in: catalog.source).isEmpty
                    && corrected.purchases(for: LibraryID("film-archiv-studio"), in: catalog.source).count == 1, "corrected target survives reload")
        _ = try await reopened.associate(id, with: nil, in: catalog)
        let unlinked = try await store.load().snapshot
        try require(unlinked.purchases.count == original.snapshot.purchases.count
                    && unlinked.purchases.first(where: { $0.id == id })?.association == nil, "unlink preserves source")
    }

    private static func recovery(_ data: Data, _ catalog: LibraryCatalog) async throws {
        let backend = MemoryStorage()
        let store = PurchaseImportStore(scope: .demonstration, storage: backend)
        let preview = try await store.preview(data, catalog: catalog)
        backend.failNextReplace()
        do {
            _ = try await store.apply(preview, choices: [:])
            throw Failure(message: "injected failure ignored")
        } catch PurchaseImportError.storageUnavailable {}
        try require(try await store.load().snapshot.purchases.isEmpty, "no partial apply")
        let committed = try await store.apply(preview, choices: [:]).state
        do {
            _ = try await store.apply(preview, choices: [:])
            throw Failure(message: "stale preview applied")
        } catch PurchaseImportError.stalePreview {}
        let recordID = PurchaseRecordID(source: preview.source, recordID: LibraryID("archiv"))
        _ = try await store.associate(recordID, with: LibraryID("film-archiv-kino"), in: catalog)
        backend.corruptActive(.demonstration, data: Data("interrupted".utf8))
        let reopened = PurchaseImportStore(scope: .demonstration, storage: backend)
        let recovered = try await reopened.load()
        try require(recovered.recovered && recovered.snapshot == committed.snapshot, "fallback returns last valid state")
        try require(backend.writes == 2, "recovery read does not overwrite evidence")
    }

    private static func corruptStorage() async throws {
        let backend = MemoryStorage()
        let store = PurchaseImportStore(scope: .localFile, storage: backend)
        backend.corruptActive(.localFile, data: Data("broken".utf8))
        do {
            _ = try await store.load()
            throw Failure(message: "corrupt primary silently reset")
        } catch PurchaseImportError.damagedStorage {}
        backend.corruptActive(.localFile, data: Data(#"{"schemaVersion":2}"#.utf8))
        do {
            _ = try await store.load()
            throw Failure(message: "unknown stored version silently reset")
        } catch PurchaseImportError.unsupportedVersion {}
        try require(backend.writes == 0, "damaged snapshots not overwritten")
    }

    private static func capacity(_ catalog: LibraryCatalog) async throws {
        let backend = MemoryStorage()
        let store = PurchaseImportStore(scope: .localFile, storage: backend, maximumSnapshotBytes: 200 * 1024)
        let preview = try await store.preview(document([record("keep")]), catalog: catalog)
        let safe = try await store.apply(preview, choices: [:]).state
        let large = (0..<390).map { record("big-\($0)", title: String(repeating: "x", count: 512)) }
        let excess = try await store.preview(document(large), catalog: catalog)
        do {
            _ = try await store.apply(excess, choices: [:])
            throw Failure(message: "oversized snapshot accepted")
        } catch PurchaseImportError.storageLimit {}
        try require(try await store.load().snapshot == safe.snapshot && backend.writes == 1, "capacity preserves previous data")
    }

    private static func scopeReset(_ data: Data, _ catalog: LibraryCatalog) async throws {
        let backend = MemoryStorage()
        let demo = PurchaseImportStore(scope: .demonstration, storage: backend)
        let local = PurchaseImportStore(scope: .localFile, storage: backend)
        let localPreview = try await local.preview(document([record("keep")]), catalog: catalog)
        let localBefore = try await local.apply(localPreview, choices: [:]).state.snapshot
        let demoPreview = try await demo.preview(data, catalog: catalog)
        _ = try await demo.apply(demoPreview, choices: [:])
        do {
            _ = try await demo.preview(document([record("wrong-scope")]), catalog: catalog)
            throw Failure(message: "local records entered demo store")
        } catch PurchaseImportError.wrongScope {}
        _ = try await demo.resetDemonstration()
        try require(try await demo.load().snapshot.purchases.isEmpty && backend.read(.previous, scope: .demonstration) == nil,
                    "demo reset clears only its state and backup")
        try require(try await local.load().snapshot == localBefore, "other import namespace preserved")
    }

    private static func diagnostics() throws {
        let marker = "fixture-sensitive-marker"
        let batch = try PurchaseImportBatch.decode(document([
            record("foo", extra: ["ignoredSecret": marker]),
            record("bar", extra: ["providerIDs": [["namespace": "asin", "value": "id", "marketplace": "DE", "unknown": marker]]])
        ]))
        try require(errors(batch) == [.unknownField, .unknownField], "unknown fields rejected including nested")
        try require(!String(describing: batch.rows).contains(marker), "diagnostics omit rejected values")
    }

    private static func scale() async throws {
        let target = try makeCatalog((0..<400).map { catalogTitle("title-\($0)", "Fiktiver Film \($0)") })
        let data = try document((0..<400).map {
            record("evidence-\($0)", title: "Fiktiver Film \($0)", extra: ["acquisitionDate": "2025-02-20", "kind": "movie"])
        })
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let backend = AtomicFileStorage(directory: directory)
        let store = PurchaseImportStore(scope: .localFile, storage: backend)
        let clock = ContinuousClock()
        let start = clock.now
        let batch = try PurchaseImportBatch.decode(data)
        let decoded = clock.now
        let matcher = PurchaseMatcher(catalog: target)
        let candidates = batch.rows.compactMap { try? $0.get() }.map { matcher.candidates(for: $0) }
        let matched = clock.now
        let preview = try await store.preview(data, catalog: target)
        let previewed = clock.now
        let choices = Dictionary(uniqueKeysWithValues: preview.rows.compactMap { row in
            row.candidates.first.map { (row.id, $0.id) }
        })
        let result = try await store.apply(preview, choices: choices)
        let applied = clock.now
        let restarted = PurchaseImportStore(scope: .localFile, storage: backend)
        let loaded = try await restarted.load()
        let reloaded = clock.now
        try require(candidates.count == 400 && candidates.allSatisfy { $0.count == 1 }, "400 source rows resolved to unique suggestions")
        try require(preview.counts.suggested == 400 && result.added == 400 && result.linked == 400
                    && loaded.snapshot.purchases.count == 400 && loaded.snapshot.purchases.allSatisfy { $0.association != nil },
                    "400-row preview, commit and reload")
        let bytes = try backend.read(.active, scope: .localFile)?.count ?? 0
        print("400 rows: decode+validate \(start.duration(to: decoded)); match \(decoded.duration(to: matched)); preview \(matched.duration(to: previewed)); apply \(previewed.duration(to: applied)); reload \(applied.duration(to: reloaded)); snapshot \(bytes) bytes")
    }

    private static func record(_ id: String, title: String = "Titel aus einer fiktiven Quelle", extra: [String: Any] = [:]) -> [String: Any] {
        ["id": id, "title": title, "acquisition": "purchase"].merging(extra) { _, value in value }
    }

    private static func provider(_ namespace: String, _ value: String, _ market: String) -> [String: String] {
        ["namespace": namespace, "value": value, "marketplace": market]
    }

    private static func document(_ rows: [[String: Any]], version: Int = 1, batchID: String = "batch",
                                 sourceID: String = "fictional-source") throws -> Data {
        try JSONSerialization.data(withJSONObject: [
            "schemaVersion": version, "batchID": batchID, "source": ["id": sourceID, "kind": "localFile"], "records": rows
        ])
    }

    private static func catalogTitle(_ id: String, _ title: String, ids: [[String: String]] = []) -> [String: Any] {
        ["id": id, "title": title, "kind": "movie", "entitlement": "unknown", "playbackAvailability": "unknown", "providerIDs": ids]
    }

    private static func makeCatalog(_ titles: [[String: Any]]) throws -> LibraryCatalog {
        try LocalLibraryRepository.decode(JSONSerialization.data(withJSONObject: [
            "schemaVersion": 1, "source": ["id": "test-catalog", "kind": "localImport"], "titles": titles, "acquisitions": []
        ]))
    }

    private static func decode(_ row: [String: Any]) throws -> SourcePurchase {
        try PurchaseImportBatch.decode(document([row])).rows[0].get()
    }

    private static func errors(_ batch: PurchaseImportBatch) -> [PurchaseImportError] {
        batch.rows.compactMap { if case let .failure(error) = $0 { return error }; return nil }
    }

    private static func rejects(_ expected: PurchaseImportError, _ action: () throws -> Void) throws {
        do {
            try action()
            throw Failure(message: "accepted invalid input")
        } catch let error as PurchaseImportError { try require(error == expected, "expected typed input error") }
    }

    private static func require(_ condition: Bool, _ message: String) throws {
        if !condition { throw Failure(message: message) }
    }

    private static func unwrap<T>(_ value: T?, _ message: String) throws -> T {
        guard let value else { throw Failure(message: message) }
        return value
    }
}

private struct SnapshotPair: Codable {
    let active: Data
    let previous: Data?
}

private final class MemoryStorage: PurchaseSnapshotStorage, @unchecked Sendable {
    private let lock = NSLock()
    private var scopes: [PurchaseSource.Kind: SnapshotPair] = [:]
    private var fail = false
    private var writeCount = 0

    var writes: Int { lock.withLock { writeCount } }

    func read(_ slot: PurchaseSnapshotSlot, scope: PurchaseSource.Kind) -> Data? {
        lock.withLock { slot == .active ? scopes[scope]?.active : scopes[scope]?.previous }
    }

    func replace(active: Data, previous: Data?, scope: PurchaseSource.Kind) throws {
        try lock.withLock {
            if fail { fail = false; throw PurchaseImportError.storageUnavailable }
            scopes[scope] = SnapshotPair(active: active, previous: previous)
            writeCount += 1
        }
    }

    func failNextReplace() { lock.withLock { fail = true } }

    func corruptActive(_ scope: PurchaseSource.Kind, data: Data) {
        lock.withLock { scopes[scope] = SnapshotPair(active: data, previous: scopes[scope]?.previous) }
    }
}

private struct AtomicFileStorage: PurchaseSnapshotStorage {
    let directory: URL

    func read(_ slot: PurchaseSnapshotSlot, scope: PurchaseSource.Kind) throws -> Data? {
        let file = url(scope)
        guard FileManager.default.fileExists(atPath: file.path) else { return nil }
        let pair = try PropertyListDecoder().decode(SnapshotPair.self, from: Data(contentsOf: file))
        return slot == .active ? pair.active : pair.previous
    }

    func replace(active: Data, previous: Data?, scope: PurchaseSource.Kind) throws {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        let data = try encoder.encode(SnapshotPair(active: active, previous: previous))
        try data.write(to: url(scope), options: .atomic)
    }

    private func url(_ scope: PurchaseSource.Kind) -> URL { directory.appendingPathComponent(scope.rawValue) }
}

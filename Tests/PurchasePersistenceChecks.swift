import Foundation

@main
struct PurchasePersistenceChecks {
    private struct Failure: Error { let message: String }

    static func main() async {
        let tests: [(String, () async throws -> Void)] = [
            ("versioned snapshot round trip and scope validation", codec),
            ("legacy footprint at 400, 1,000 and 2,000 records", sizes),
            ("fresh install versus full cache eviction", missing),
            ("corrupt active finds the valid previous generation", corruption),
            ("interrupted checkpoint commit leaves previous state readable", interruption),
            ("legacy key roles select current and preserve both exact copies", migration),
            ("invalid legacy active recovers previous, future schema blocks", legacyRecovery),
            ("failed migration commits preserve legacy and can retry", migrationRetry),
            ("re-import after migration retains conflicts and unresolved evidence", duplicateAfterMigration),
            ("association correction after recovery becomes a new generation", correction),
            ("local file failure and checkpoint conflicts remain explicit", writeFailure),
            ("exact retained legacy recovery after eviction and reset isolation", evictionAndReset),
            ("unknown cache or marker is not an empty library and errors contain no source data", diagnostics)
        ]
        do {
            for (name, test) in tests {
                try await test()
                print("PASS \(name)")
            }
            print("\(tests.count)/\(tests.count) purchase-persistence checks passed")
        } catch let failure as Failure {
            print("FAIL \(failure.message)")
            exit(1)
        } catch {
            print("FAIL unexpected persistence test error")
            exit(1)
        }
    }

    private static func codec() async throws {
        let original = snapshot(12)
        let encoded = try encode(original)
        try check(PurchaseImportSnapshot.decode(encoded, scope: .localFile) == original, "exact decoded state")
        try rejects(.damagedStorage) { _ = try PurchaseImportSnapshot.decode(encoded, scope: .demonstration) }
        try rejects(.unsupportedVersion) {
            _ = try PurchaseImportSnapshot.decode(Data(#"{"schemaVersion":2}"#.utf8), scope: .localFile)
        }
    }

    private static func sizes() async throws {
        // The observed simulator domain had 0 non-import defaults. Include the
        // 84-byte demo value and measure the complete binary plist serialization.
        let demo = try encode(snapshot(0, scope: .demonstration))
        try check(demo.count == 84, "demo size matching the audited domain")
        for count in [400, 1_000, 2_000] {
            let previous = try encode(snapshot(count - 1))
            let active = try encode(snapshot(count))
            let plist: [String: Data] = [
                "purchaseImport.demonstration.snapshot": demo,
                "purchaseImport.localFile.snapshot": active,
                "purchaseImport.localFile.previous": previous
            ]
            let binary = try PropertyListSerialization.data(fromPropertyList: plist, format: .binary, options: 0)
            let xml = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            let sample = try Fixture(scope: .localFile)
            defer { sample.clean() }
            try sample.backend.replace(active: previous, previous: nil, scope: .localFile)
            try sample.backend.replace(active: active, previous: previous, scope: .localFile)
            let checkpointSize = try sample.metadata.checkpoint(scope: .localFile)?.count ?? 0
            let legacyFits = active.count <= 200 * 1024 && previous.count <= 200 * 1024
                && active.count + previous.count + demo.count <= 400 * 1024
            print("size records=\(count) active=\(active.count) previous=\(previous.count) demo=\(demo.count) defaultsBinary=\(binary.count) defaultsXML=\(xml.count) newCheckpoint=\(checkpointSize) legacyFits=\(legacyFits)")
            try check(checkpointSize > 0 && checkpointSize < 1024 && sample.slotCount == 2, "only bounded metadata in defaults")
            try check(try await sample.store.load().snapshot.purchases.count == count, "read back working copy at scale")
        }
    }

    private static func missing() async throws {
        let fixture = try Fixture()
        defer { fixture.clean() }
        let store = fixture.store
        try check(try await store.load().snapshot.purchases.isEmpty, "fresh store")
        let data = try encode(snapshot(4, scope: .demonstration))
        try fixture.backend.replace(active: data, previous: nil, scope: fixture.scope)
        try fixture.evict()
        do {
            _ = try await fixture.store.load()
            throw Failure(message: "eviction reported empty")
        } catch PurchaseImportError.workingCopyMissing {}
        try check(fixture.metadata.commits == 1, "missing state doesn't overwrite anything")
    }

    private static func corruption() async throws {
        let fixture = try Fixture(scope: .localFile)
        defer { fixture.clean() }
        let earlier = snapshot(4)
        let first = try encode(earlier)
        let later = try encode(snapshot(5))
        try fixture.backend.replace(active: first, previous: nil, scope: fixture.scope)
        try fixture.backend.replace(active: later, previous: first, scope: fixture.scope)
        // Replace the current bytes with valid JSON in the wrong generation.
        try fixture.overwriteSlot(containing: later, with: first)
        let restored = try await fixture.store.load()
        try check(restored.recovered && restored.snapshot == earlier, "digest detected valid-looking corruption")
        try check(fixture.metadata.commits == 2, "recovery read leaves both files in place")
    }

    private static func interruption() async throws {
        let fixture = try Fixture(scope: .localFile)
        defer { fixture.clean() }
        let first = try encode(snapshot(4))
        let second = try encode(snapshot(5))
        let third = try encode(snapshot(6))
        try fixture.backend.replace(active: first, previous: nil, scope: fixture.scope)
        try fixture.backend.replace(active: second, previous: first, scope: fixture.scope)
        fixture.metadata.rejectNextCommit = true
        try rejects(.storageUnavailable) {
            try fixture.backend.replace(active: third, previous: second, scope: fixture.scope)
        }
        try check(try fixture.backend.read(.active, scope: fixture.scope) == second, "active unchanged on failed commit")
        try check(try fixture.backend.read(.previous, scope: fixture.scope) == first, "previous unchanged on failed commit")
        // A fresh actor ignores the unreferenced staged file, then can reuse the slot.
        try check(try await fixture.store.load().snapshot.purchases.count == 5, "staged file ignored on reopen")
        try fixture.backend.replace(active: third, previous: second, scope: fixture.scope)
        try check(fixture.slotCount == 2 && (try fixture.backend.read(.active, scope: fixture.scope)) == third, "retry commits once")
    }

    private static func migration() async throws {
        let fixture = try Fixture(scope: .localFile)
        defer { fixture.clean() }
        // The later semantic state has fewer records. Order comes from the legacy
        // writer's key positions, never record count or UUID order.
        let active = try encode(snapshot(3, revision: uuid(1)))
        let backup = try encode(snapshot(5, revision: uuid(9)))
        fixture.metadata.seed(active, previous: backup, scope: fixture.scope)
        let migrated = try await fixture.store.load()
        try check(migrated.snapshot.purchases.count == 3 && !migrated.recovered, "active key selected")
        try check(try fixture.backend.read(.previous, scope: fixture.scope) == backup, "previous migrated exactly")
        try check(try fixture.metadata.legacy(.active, scope: fixture.scope) == active
                    && fixture.metadata.legacy(.previous, scope: fixture.scope) == backup, "legacy untouched")
        _ = try await fixture.store.load()
        try check(fixture.metadata.commits == 1, "migration idempotent")
    }

    private static func legacyRecovery() async throws {
        let fixture = try Fixture()
        defer { fixture.clean() }
        let valid = try encode(snapshot(2, scope: fixture.scope))
        let broken = Data("fixture-broken".utf8)
        fixture.metadata.seed(broken, previous: valid, scope: fixture.scope)
        let recovered = try await fixture.store.load()
        try check(recovered.recovered && recovered.snapshot.purchases.count == 2, "recover from valid legacy previous")
        try check(try fixture.metadata.legacy(.active, scope: fixture.scope) == broken, "corrupt legacy remains intact")
        let future = try Fixture()
        defer { future.clean() }
        future.metadata.seed(Data(#"{"schemaVersion":2}"#.utf8), previous: valid, scope: future.scope)
        do {
            _ = try await future.store.load()
            throw Failure(message: "future primary silently downgraded")
        } catch PurchaseImportError.unsupportedVersion {}
        try check(future.metadata.commits == 0, "future version untouched")
    }

    private static func migrationRetry() async throws {
        let fixture = try Fixture(scope: .localFile)
        defer { fixture.clean() }
        let active = try encode(snapshot(6))
        let previous = try encode(snapshot(5))
        fixture.metadata.seed(active, previous: previous, scope: fixture.scope)
        fixture.metadata.rejectNextCommit = true
        do {
            _ = try await fixture.store.load()
            throw Failure(message: "migration failure hidden")
        } catch PurchaseImportError.migrationFailed {}
        try check(try fixture.metadata.checkpoint(scope: fixture.scope) == nil, "migration did not publish")
        try check(try fixture.metadata.legacy(.active, scope: fixture.scope) == active
                    && fixture.metadata.legacy(.previous, scope: fixture.scope) == previous, "both old values still readable")
        try check(try await fixture.store.load().snapshot.purchases.count == 6, "migration retries safely despite staged files")
    }

    private static func duplicateAfterMigration() async throws {
        let fixture = try Fixture()
        defer { fixture.clean() }
        let (demo, catalog) = try await demoValues()
        let memory = FixtureMemorySnapshots()
        let legacy = PurchaseImportStore(scope: fixture.scope, storage: memory)
        let plan = try await legacy.preview(demo, catalog: catalog)
        let original = try await legacy.apply(plan, choices: [1: LibraryID("film-archiv-kino")])
        guard let bytes = memory.read(.active, scope: fixture.scope) else { throw Failure(message: "legacy output missing") }
        fixture.metadata.seed(bytes, previous: nil, scope: fixture.scope)
        let migrated = try await fixture.store.load()
        try check(migrated.snapshot == original.state.snapshot, "all revisions and associations migrated")
        try check(migrated.snapshot.purchases.contains { $0.association == nil } &&
                  migrated.snapshot.purchases.contains { !$0.revisions.isEmpty }, "unresolved and conflict evidence exist")
        let preview = try await fixture.store.preview(demo, catalog: catalog)
        try check(preview.counts.duplicate == 11 && preview.counts.invalid == 1, "re-import previews only duplicates")
        let repeated = try await fixture.store.apply(preview, choices: [:])
        try check(repeated.added == 0 && repeated.state.snapshot == migrated.snapshot && fixture.metadata.commits == 1,
                  "repeat didn't mutate migrated data")
    }

    private static func correction() async throws {
        let fixture = try Fixture()
        defer { fixture.clean() }
        let (input, catalog) = try await demoValues()
        let store = fixture.store
        let plan = try await store.preview(input, catalog: catalog)
        let before = try await store.apply(plan, choices: [1: LibraryID("film-archiv-kino")]).state
        let id = PurchaseRecordID(source: plan.source, recordID: LibraryID("archiv"))
        _ = try await store.associate(id, with: LibraryID("film-archiv-studio"), in: catalog)
        guard let active = try fixture.backend.read(.active, scope: fixture.scope),
              let previous = try fixture.backend.read(.previous, scope: fixture.scope) else {
            throw Failure(message: "expected two generations")
        }
        try fixture.overwriteSlot(containing: active, with: Data("invalid".utf8))
        let recovered = try await fixture.store.load()
        try check(recovered.recovered && recovered.snapshot == before.snapshot, "prior selection recovered")
        let corrected = try await fixture.store.associate(id, with: LibraryID("film-archiv-studio"), in: catalog)
        try check(!corrected.recovered && corrected.snapshot.purchases(for: LibraryID("film-archiv-studio"), in: catalog.source).count == 1,
                  "correction committed")
        try check(try fixture.backend.read(.previous, scope: fixture.scope) == previous, "last valid state retained")
        try check(try await fixture.store.load().snapshot == corrected.snapshot, "correction survives reopen")
    }

    private static func writeFailure() async throws {
        let fixture = try Fixture(scope: .localFile)
        defer { fixture.clean() }
        let first = try encode(snapshot(4))
        let second = try encode(snapshot(5))
        let third = try encode(snapshot(6))
        try fixture.backend.replace(active: first, previous: nil, scope: fixture.scope)
        try fixture.backend.replace(active: second, previous: first, scope: fixture.scope)
        try rejects(.storageConflict) { try fixture.backend.replace(active: third, previous: first, scope: fixture.scope) }
        try rejects(.storageConflict) { try fixture.backend.replace(active: third, previous: nil, scope: fixture.scope) }
        // A directory in the free slot makes atomic file replacement fail deterministically.
        try fixture.blockFreeSlot()
        try rejects(.storageUnavailable) { try fixture.backend.replace(active: third, previous: second, scope: fixture.scope) }
        try check(try await fixture.store.load().snapshot.purchases.count == 5 && fixture.metadata.commits == 2,
                  "neither stale nor failed write publishes")
    }

    private static func evictionAndReset() async throws {
        let fixture = try Fixture()
        defer { fixture.clean() }
        let active = try encode(snapshot(2, scope: fixture.scope))
        fixture.metadata.seed(active, previous: nil, scope: fixture.scope)
        let outside = try encode(snapshot(5))
        try fixture.backend.replace(active: outside, previous: nil, scope: .localFile)
        _ = try await fixture.store.load()
        try fixture.evict()
        let recovered = try await fixture.store.load()
        try check(recovered.recovered && recovered.snapshot.purchases.count == 2, "digest-equal retained legacy recovery")
        _ = try await fixture.store.resetDemonstration()
        try check(try await fixture.store.load().snapshot.purchases.isEmpty, "explicit demo reset")
        try check(try fixture.backend.read(.active, scope: .localFile) == outside, "real scope preserved")
        try fixture.evict()
        do {
            _ = try await fixture.store.load()
            throw Failure(message: "reset legacy resurrected after eviction")
        } catch PurchaseImportError.workingCopyMissing {}
        try check(try fixture.metadata.legacy(.active, scope: fixture.scope) == active, "legacy never deleted or silently revived")
    }

    private static func diagnostics() async throws {
        let fixture = try Fixture()
        defer { fixture.clean() }
        let marker = "fixture-private-value"
        try FileManager.default.createDirectory(at: fixture.scopeDirectory, withIntermediateDirectories: true)
        try Data(marker.utf8).write(to: fixture.scopeDirectory.appendingPathComponent("generation-0.json"))
        do {
            _ = try await fixture.store.load()
            throw Failure(message: "orphan treated as empty")
        } catch PurchaseImportError.workingCopyMissing {}
        fixture.metadata.setCorruptCheckpoint(Data(marker.utf8), scope: fixture.scope)
        do {
            _ = try await fixture.store.load()
            throw Failure(message: "corrupt metadata treated as empty")
        } catch let error as PurchaseImportError {
            try check(error == .damagedStorage && !String(describing: error).contains(marker), "error contains only classification")
        }
        try check(fixture.metadata.commits == 0, "storage remains untouched")
    }

    private static func demoValues() async throws -> (Data, LibraryCatalog) {
        let root = URL(fileURLWithPath: "App/Library/Resources", isDirectory: true)
        let demo = try Data(contentsOf: root.appendingPathComponent("DemoPurchaseImport.json"))
        let catalog = try await LocalLibraryRepository(fileURL: root.appendingPathComponent("DemoLibrary.json")).load()
        return (demo, catalog)
    }

    private static func snapshot(_ count: Int, scope: PurchaseSource.Kind = .localFile, revision: UUID? = nil) -> PurchaseImportSnapshot {
        let source = PurchaseSource(kind: scope, id: LibraryID("quelle-fixture"))
        let catalog = LibrarySource(kind: scope == .demonstration ? .demonstration : .localImport, id: LibraryID("catalog-fixture"))
        let purchases = (0..<count).map { index -> ImportedPurchase in
            let id = LibraryID("position-\(index)")
            let record = SourcePurchase(id: id, title: "Erfundener Filmtitel Nummer \(index)",
                                        originalTitle: "Invented film number \(index)", kind: .movie, year: 2010 + index % 16,
                                        edition: index % 2 == 0 ? "Kinofassung" : nil,
                                        providerIDs: [LibraryProviderID(namespace: .synthetic, value: "fixture-film-\(index)", marketplace: "DE-demo")],
                                        marketplace: "DE-demo", acquisitionDate: "2025-08-19",
                                        referenceID: LibraryID("fictional-reference-\(index)"), seriesTitle: nil, seasonNumber: nil,
                                        episodeNumber: nil, acquisition: .purchase, status: .completed)
            let original = ImportedPurchase.Observation(batchID: LibraryID("synthetic-original"), record: record)
            let linked = index % 4 == 3 ? nil : PurchaseAssociation(catalog: catalog, titleID: LibraryID("film-\(index)"))
            var purchase = ImportedPurchase(source: source, original: original, association: linked)
            if index % 10 == 0 {
                let revised = SourcePurchase(id: id, title: record.title, originalTitle: record.originalTitle, kind: record.kind,
                                             year: record.year, edition: record.edition, providerIDs: record.providerIDs,
                                             marketplace: record.marketplace, acquisitionDate: record.acquisitionDate,
                                             referenceID: record.referenceID, seriesTitle: nil, seasonNumber: nil, episodeNumber: nil,
                                             acquisition: .purchase, status: .refunded)
                purchase.revisions = [.init(batchID: LibraryID("synthetic-revision"), record: revised)]
            }
            return purchase
        }
        var value = PurchaseImportSnapshot()
        value.revision = revision ?? uuid(count)
        value.purchases = purchases
        return value
    }

    private static func uuid(_ integer: Int) -> UUID {
        UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", integer))!
    }

    private static func encode(_ snapshot: PurchaseImportSnapshot) throws -> Data {
        try JSONEncoder().encode(snapshot)
    }

    private static func check(_ condition: Bool, _ message: String) throws {
        if !condition { throw Failure(message: message) }
    }

    private static func rejects(_ expected: PurchaseImportError, _ body: () throws -> Void) throws {
        do {
            try body()
            throw Failure(message: "expected a classified storage failure")
        } catch let actual as PurchaseImportError { try check(actual == expected, "wrong storage failure classification") }
    }
}

private struct Fixture {
    let root: URL
    let scope: PurchaseSource.Kind
    let metadata = FakeMetadata()
    let backend: CachePurchaseSnapshotStorage

    init(scope: PurchaseSource.Kind = .demonstration) throws {
        self.scope = scope
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        backend = CachePurchaseSnapshotStorage(directory: root, metadata: metadata)
    }

    var store: PurchaseImportStore { PurchaseImportStore(scope: scope, storage: backend) }
    var scopeDirectory: URL { root.appendingPathComponent(scope.rawValue, isDirectory: true) }
    var slots: [URL] {
        (0..<3).map { scopeDirectory.appendingPathComponent("generation-\($0).json") }
    }
    var slotCount: Int { slots.filter { FileManager.default.fileExists(atPath: $0.path) }.count }

    func clean() { try? FileManager.default.removeItem(at: root) }
    func evict() throws { try FileManager.default.removeItem(at: scopeDirectory) }

    func overwriteSlot(containing bytes: Data, with replacement: Data) throws {
        let matching = slots.first { (try? Data(contentsOf: $0)) == bytes }
        guard let matching else { throw CocoaError(.fileNoSuchFile) }
        try replacement.write(to: matching, options: .atomic)
    }

    func blockFreeSlot() throws {
        guard let free = slots.first(where: { !FileManager.default.fileExists(atPath: $0.path) }) else {
            throw CocoaError(.fileWriteFileExists)
        }
        try FileManager.default.createDirectory(at: free, withIntermediateDirectories: false)
    }
}

private final class FakeMetadata: PurchaseCheckpointStorage, @unchecked Sendable {
    private struct Legacy { let active: Data?; let previous: Data? }
    private let lock = NSLock()
    private var checkpoints: [PurchaseSource.Kind: Data] = [:]
    private var previousValues: [PurchaseSource.Kind: Legacy] = [:]
    private var successfulCommits = 0
    private var shouldReject = false

    var commits: Int { lock.withLock { successfulCommits } }
    var rejectNextCommit: Bool {
        get { lock.withLock { shouldReject } }
        set { lock.withLock { shouldReject = newValue } }
    }

    func checkpoint(scope: PurchaseSource.Kind) throws -> Data? { lock.withLock { checkpoints[scope] } }
    func commit(_ data: Data, replacing expected: Data?, scope: PurchaseSource.Kind) throws {
        try lock.withLock {
            guard checkpoints[scope] == expected else { throw PurchaseImportError.storageConflict }
            if shouldReject {
                shouldReject = false
                throw PurchaseImportError.storageUnavailable
            }
            checkpoints[scope] = data
            successfulCommits += 1
        }
    }
    func legacy(_ slot: PurchaseSnapshotSlot, scope: PurchaseSource.Kind) throws -> Data? {
        lock.withLock { slot == .active ? previousValues[scope]?.active : previousValues[scope]?.previous }
    }
    func seed(_ active: Data?, previous: Data?, scope: PurchaseSource.Kind) {
        lock.withLock { previousValues[scope] = Legacy(active: active, previous: previous) }
    }
    func setCorruptCheckpoint(_ data: Data, scope: PurchaseSource.Kind) {
        lock.withLock { checkpoints[scope] = data }
    }
}

private final class FixtureMemorySnapshots: PurchaseSnapshotStorage, @unchecked Sendable {
    private let lock = NSLock()
    private var active: Data?
    func read(_ slot: PurchaseSnapshotSlot, scope: PurchaseSource.Kind) -> Data? {
        lock.withLock { slot == .active ? active : nil }
    }
    func replace(active: Data, previous: Data?, scope: PurchaseSource.Kind) throws {
        lock.withLock { self.active = active }
    }
}

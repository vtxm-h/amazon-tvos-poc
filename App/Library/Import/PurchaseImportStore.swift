import Foundation

struct PurchaseAssociation: Codable, Equatable, Sendable {
    let catalog: LibrarySource
    let titleID: LibraryID
}

struct ImportedPurchase: Codable, Equatable, Identifiable, Sendable {
    struct Observation: Codable, Equatable, Sendable {
        let batchID: LibraryID
        let record: SourcePurchase
    }

    let source: PurchaseSource
    let original: Observation
    var revisions: [Observation] = []
    var association: PurchaseAssociation?

    var id: PurchaseRecordID { PurchaseRecordID(source: source, recordID: original.record.id) }
}

struct PurchaseImportSnapshot: Codable, Equatable, Sendable {
    private(set) var schemaVersion = 1
    var revision: UUID?
    var purchases: [ImportedPurchase] = []

    func purchases(for titleID: LibraryID, in catalog: LibrarySource) -> [ImportedPurchase] {
        let target = PurchaseAssociation(catalog: catalog, titleID: titleID)
        return purchases.filter { $0.association == target }
    }

    static let maximumBytes = 8 * 1024 * 1024

    static func decode(_ data: Data, scope: PurchaseSource.Kind) throws -> Self {
        guard data.count <= maximumBytes else { throw PurchaseImportError.damagedStorage }
        do {
            struct Version: Decodable { let schemaVersion: Int }
            let decoder = JSONDecoder()
            guard try decoder.decode(Version.self, from: data).schemaVersion == 1 else {
                throw PurchaseImportError.unsupportedVersion
            }
            return try decoder.decode(Self.self, from: data).validated(for: scope)
        } catch PurchaseImportError.unsupportedVersion {
            throw PurchaseImportError.unsupportedVersion
        } catch {
            throw PurchaseImportError.damagedStorage
        }
    }

    func validated(for scope: PurchaseSource.Kind) throws -> Self {
        guard schemaVersion == 1 else { throw PurchaseImportError.unsupportedVersion }
        var identities: Set<PurchaseRecordID> = []
        for purchase in purchases {
            guard purchase.source.kind == scope, identities.insert(purchase.id).inserted,
                  purchase.revisions.allSatisfy({ $0.record.id == purchase.id.recordID }),
                  purchase.association.map({ scope != .demonstration || $0.catalog.kind == .demonstration }) ?? true
            else { throw PurchaseImportError.damagedStorage }
            let observations = [purchase.original] + purchase.revisions
            for (index, observation) in observations.enumerated() {
                try observation.record.validate(for: purchase.source)
                guard !observations.prefix(index).contains(where: {
                    $0.record.hasSameEvidence(as: observation.record)
                }) else { throw PurchaseImportError.damagedStorage }
            }
        }
        return self
    }
}

struct PurchaseImportPreview: Sendable {
    enum Disposition: String, Sendable { case new, duplicate, conflict, invalid }

    struct Row: Identifiable, Sendable {
        let id: Int
        let disposition: Disposition
        let record: SourcePurchase?
        let candidates: [PurchaseCandidate]
        let error: PurchaseImportError?
    }

    let source: PurchaseSource
    let batchID: LibraryID
    let rows: [Row]
    fileprivate let revision: UUID?
    fileprivate let catalogSource: LibrarySource

    struct Counts: Equatable, Sendable {
        var total = 0
        var new = 0
        var duplicate = 0
        var conflict = 0
        var invalid = 0
        var suggested = 0
        var ambiguous = 0
        var unmatched = 0
    }

    var counts: Counts {
        rows.reduce(into: Counts(total: rows.count)) { counts, row in
            switch row.disposition {
            case .new:
                counts.new += 1
                switch row.candidates.count {
                case 0: counts.unmatched += 1
                case 1: counts.suggested += 1
                default: counts.ambiguous += 1
                }
            case .duplicate: counts.duplicate += 1
            case .conflict: counts.conflict += 1
            case .invalid: counts.invalid += 1
            }
        }
    }
}

struct PurchaseReview: Identifiable, Sendable {
    enum Status: String, Sendable { case unresolved, suggested, ambiguous, confirmed, conflict }

    let purchase: ImportedPurchase
    let candidates: [PurchaseCandidate]
    let confirmedID: LibraryID?

    var id: PurchaseRecordID { purchase.id }

    var status: Status {
        if !purchase.revisions.isEmpty { return .conflict }
        if confirmedID != nil { return .confirmed }
        switch candidates.count {
        case 0: return .unresolved
        case 1: return .suggested
        default: return .ambiguous
        }
    }
}

struct PurchaseImportState: Sendable {
    let snapshot: PurchaseImportSnapshot
    let recovered: Bool

    func reviews(in catalog: LibraryCatalog) -> [PurchaseReview] {
        let matcher = PurchaseMatcher(catalog: catalog)
        return snapshot.purchases.map { purchase in
            let association = purchase.association
            let titleID = association.flatMap {
                $0.catalog == catalog.source && catalog[$0.titleID] != nil ? $0.titleID : nil
            }
            return PurchaseReview(purchase: purchase, candidates: matcher.candidates(for: purchase.original.record),
                                  confirmedID: titleID)
        }
    }
}

struct PurchaseApplyResult: Sendable {
    let state: PurchaseImportState
    let added: Int
    let revisions: Int
    let linked: Int
}

enum PurchaseSnapshotSlot: Sendable { case active, previous }

protocol PurchaseSnapshotStorage: Sendable {
    func prepare(scope: PurchaseSource.Kind) throws
    func readGeneration(_ slot: PurchaseSnapshotSlot, scope: PurchaseSource.Kind) throws -> StoredPurchaseGeneration?
    func read(_ slot: PurchaseSnapshotSlot, scope: PurchaseSource.Kind) throws -> Data?
    func replace(active: Data, previous: Data?, scope: PurchaseSource.Kind) throws
    func reset(active: Data, scope: PurchaseSource.Kind) throws
}

extension PurchaseSnapshotStorage {
    func prepare(scope: PurchaseSource.Kind) throws {}

    func readGeneration(_ slot: PurchaseSnapshotSlot, scope: PurchaseSource.Kind) throws -> StoredPurchaseGeneration? {
        try read(slot, scope: scope).map { StoredPurchaseGeneration(bytes: $0) }
    }

    func reset(active: Data, scope: PurchaseSource.Kind) throws {
        try replace(active: active, previous: nil, scope: scope)
    }
}

struct StoredPurchaseGeneration: Sendable {
    let bytes: Data
    var recovered = false
}

actor PurchaseImportStore {
    private let maximumSnapshotBytes: Int
    private let scope: PurchaseSource.Kind
    private let storage: any PurchaseSnapshotStorage

    init(scope: PurchaseSource.Kind, storage: any PurchaseSnapshotStorage = CachePurchaseSnapshotStorage(),
         maximumSnapshotBytes: Int = PurchaseImportSnapshot.maximumBytes) {
        self.scope = scope
        self.storage = storage
        self.maximumSnapshotBytes = maximumSnapshotBytes
    }

    private struct Loaded {
        let state: PurchaseImportState
        let bytes: Data?
    }

    func load() throws -> PurchaseImportState { try loadSnapshot().state }

    func reviews(of state: PurchaseImportState, in catalog: LibraryCatalog) -> [PurchaseReview] {
        state.reviews(in: catalog)
    }

    func demoPreview(file: URL?, catalog: LibraryCatalog) throws -> PurchaseImportPreview {
        guard scope == .demonstration, let file, file.isFileURL, file.host == nil || file.host == "",
              let data = try? Data(contentsOf: file) else {
            throw PurchaseImportError.inputUnavailable
        }
        return try preview(data, catalog: catalog)
    }

    func preview(_ data: Data, catalog: LibraryCatalog) throws -> PurchaseImportPreview {
        try Task.checkCancellation()
        let batch = try PurchaseImportBatch.decode(data)
        guard batch.source.kind == scope,
              scope != .demonstration || catalog.source.kind == .demonstration else { throw PurchaseImportError.wrongScope }
        let snapshot = try load().snapshot
        let matcher = PurchaseMatcher(catalog: catalog)
        var known: [LibraryID: [SourcePurchase]] = [:]
        for purchase in snapshot.purchases where purchase.source == batch.source {
            known[purchase.original.record.id] = [purchase.original.record] + purchase.revisions.map(\.record)
        }
        let firstInBatch = Dictionary(grouping: batch.rows.compactMap { try? $0.get() }, by: \.id)
        let rows = batch.rows.enumerated().map { index, input -> PurchaseImportPreview.Row in
            switch input {
            case let .failure(error):
                return .init(id: index, disposition: .invalid, record: nil, candidates: [], error: error)
            case let .success(record):
                let previous = known[record.id] ?? []
                let disposition: PurchaseImportPreview.Disposition
                if previous.contains(where: { $0.hasSameEvidence(as: record) }) {
                    disposition = .duplicate
                } else {
                    let batchDisagreement = firstInBatch[record.id, default: []].contains { !$0.hasSameEvidence(as: record) }
                    disposition = previous.isEmpty && !batchDisagreement ? .new : .conflict
                    known[record.id, default: []].append(record)
                }
                return .init(id: index, disposition: disposition, record: record,
                             candidates: disposition == .new ? matcher.candidates(for: record) : [], error: nil)
            }
        }
        return PurchaseImportPreview(source: batch.source, batchID: batch.batchID, rows: rows,
                                     revision: snapshot.revision, catalogSource: catalog.source)
    }

    func apply(_ preview: PurchaseImportPreview, choices: [Int: LibraryID]) throws -> PurchaseApplyResult {
        try Task.checkCancellation()
        let old = try loadSnapshot()
        guard preview.source.kind == scope else { throw PurchaseImportError.wrongScope }
        guard preview.revision == old.state.snapshot.revision else { throw PurchaseImportError.stalePreview }
        let eligible = Dictionary(uniqueKeysWithValues: preview.rows.filter { $0.disposition == .new }.map { ($0.id, $0.candidates) })
        guard choices.allSatisfy({ row, id in eligible[row]?.contains(where: { $0.id == id }) == true }) else {
            throw PurchaseImportError.invalidAssociation
        }
        var next = old.state.snapshot
        var index = Dictionary(uniqueKeysWithValues: next.purchases.enumerated().map { ($0.element.id, $0.offset) })
        var added = 0
        var revisions = 0
        for row in preview.rows where row.disposition == .new || row.disposition == .conflict {
            guard let record = row.record else { continue }
            let id = PurchaseRecordID(source: preview.source, recordID: record.id)
            let observation = ImportedPurchase.Observation(batchID: preview.batchID, record: record)
            if let position = index[id] {
                next.purchases[position].revisions.append(observation)
                revisions += 1
            } else {
                index[id] = next.purchases.count
                let association = choices[row.id].map { PurchaseAssociation(catalog: preview.catalogSource, titleID: $0) }
                next.purchases.append(ImportedPurchase(source: preview.source, original: observation, association: association))
                added += 1
            }
        }
        let state = added == 0 && revisions == 0 ? old.state : try save(next, previous: old.bytes)
        return PurchaseApplyResult(state: state, added: added, revisions: revisions, linked: choices.count)
    }

    func associate(_ recordID: PurchaseRecordID, with titleID: LibraryID?, in catalog: LibraryCatalog) throws -> PurchaseImportState {
        try Task.checkCancellation()
        let old = try loadSnapshot()
        var next = old.state.snapshot
        guard let index = next.purchases.firstIndex(where: { $0.id == recordID }),
              scope != .demonstration || catalog.source.kind == .demonstration else { throw PurchaseImportError.invalidAssociation }
        if let titleID, !PurchaseMatcher(catalog: catalog).candidates(for: next.purchases[index].original.record)
            .contains(where: { $0.id == titleID }) { throw PurchaseImportError.invalidAssociation }
        next.purchases[index].association = titleID.map { PurchaseAssociation(catalog: catalog.source, titleID: $0) }
        if next == old.state.snapshot { return old.state }
        return try save(next, previous: old.bytes)
    }

    func resetDemonstration() throws -> PurchaseImportState {
        guard scope == .demonstration else { throw PurchaseImportError.wrongScope }
        try Task.checkCancellation()
        return try save(PurchaseImportSnapshot(), previous: nil, reset: true)
    }

    private func loadSnapshot() throws -> Loaded {
        try storage.prepare(scope: scope)
        do {
            if let active = try storage.readGeneration(.active, scope: scope) {
                return try decode(active)
            }
        } catch PurchaseImportError.unsupportedVersion {
            throw PurchaseImportError.unsupportedVersion
        } catch let failure as PurchaseImportError
            where failure == .workingCopyMissing || failure == .damagedStorage {
            if let previous = try storage.readGeneration(.previous, scope: scope) {
                return try decode(StoredPurchaseGeneration(bytes: previous.bytes, recovered: true))
            }
            throw failure
        }
        if let previous = try storage.readGeneration(.previous, scope: scope) {
            return try decode(StoredPurchaseGeneration(bytes: previous.bytes, recovered: true))
        }
        return Loaded(state: PurchaseImportState(snapshot: PurchaseImportSnapshot(), recovered: false), bytes: nil)
    }

    private func decode(_ generation: StoredPurchaseGeneration) throws -> Loaded {
        let snapshot = try PurchaseImportSnapshot.decode(generation.bytes, scope: scope)
        return Loaded(state: PurchaseImportState(snapshot: snapshot, recovered: generation.recovered), bytes: generation.bytes)
    }

    private func save(_ snapshot: PurchaseImportSnapshot, previous: Data?, reset: Bool = false) throws -> PurchaseImportState {
        var next = snapshot
        next.revision = UUID()
        let data = try JSONEncoder().encode(next)
        guard data.count <= maximumSnapshotBytes else { throw PurchaseImportError.storageLimit }
        if reset {
            try storage.reset(active: data, scope: scope)
        } else {
            try storage.replace(active: data, previous: previous, scope: scope)
        }
        return PurchaseImportState(snapshot: next, recovered: false)
    }
}

import CoreFoundation
import CryptoKit
import Foundation

/// Preferences contain only a bounded commit reference for the working copy.
/// The old blob keys are read for migration and never changed here.
protocol PurchaseCheckpointStorage: Sendable {
    func checkpoint(scope: PurchaseSource.Kind) throws -> Data?
    func commit(_ data: Data, replacing expected: Data?, scope: PurchaseSource.Kind) throws
    func legacy(_ slot: PurchaseSnapshotSlot, scope: PurchaseSource.Kind) throws -> Data?
}

struct AppPurchaseCheckpointStorage: PurchaseCheckpointStorage {
    func checkpoint(scope: PurchaseSource.Kind) throws -> Data? {
        try read("purchaseImport.\(scope.rawValue).cacheCheckpoint")
    }

    func legacy(_ slot: PurchaseSnapshotSlot, scope: PurchaseSource.Kind) throws -> Data? {
        try read("purchaseImport.\(scope.rawValue).\(slot == .active ? "snapshot" : "previous")")
    }

    func commit(_ data: Data, replacing expected: Data?, scope: PurchaseSource.Kind) throws {
        guard try checkpoint(scope: scope) == expected else { throw PurchaseImportError.storageConflict }
        let key = "purchaseImport.\(scope.rawValue).cacheCheckpoint"
        set(data, for: key)
        do {
            guard synchronize(), try checkpoint(scope: scope) == data else { throw PurchaseImportError.storageUnavailable }
        } catch {
            set(expected, for: key)
            _ = synchronize()
            throw PurchaseImportError.storageUnavailable
        }
    }

    private func read(_ key: String) throws -> Data? {
        guard let value = CFPreferencesCopyValue(key as CFString, kCFPreferencesCurrentApplication,
                                                 kCFPreferencesCurrentUser, kCFPreferencesAnyHost) else { return nil }
        guard let data = value as? Data else { throw PurchaseImportError.damagedStorage }
        return data
    }

    private func set(_ data: Data?, for key: String) {
        CFPreferencesSetValue(key as CFString, data as CFData?, kCFPreferencesCurrentApplication,
                              kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
    }

    private func synchronize() -> Bool {
        CFPreferencesSynchronize(kCFPreferencesCurrentApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
    }
}

struct CachePurchaseSnapshotStorage: PurchaseSnapshotStorage {
    // Serialize slot allocation and checkpoint commits across instances in this process.
    private static let lock = NSLock()
    private let directory: URL?
    private let metadata: any PurchaseCheckpointStorage

    init(directory: URL? = URL.cachesDirectory.appendingPathComponent("PurchaseImport-v1", isDirectory: true),
         metadata: any PurchaseCheckpointStorage = AppPurchaseCheckpointStorage()) {
        self.directory = directory
        self.metadata = metadata
    }

    private struct Reference: Codable {
        let slot: Int
        let digest: Data

        init(slot: Int, bytes: Data) {
            self.slot = slot
            digest = Data(SHA256.hash(data: bytes))
        }

        var valid: Bool { (0..<3).contains(slot) && digest.count == 32 }

        func matches(_ bytes: Data) -> Bool {
            bytes.count <= PurchaseImportSnapshot.maximumBytes && digest == Data(SHA256.hash(data: bytes))
        }
    }

    private struct Checkpoint: Codable {
        private(set) var version = 1
        let scope: PurchaseSource.Kind
        let active: Reference
        let previous: Reference?
        let migratedFromPrevious: Bool

        func validate(scope: PurchaseSource.Kind) throws {
            guard version == 1 else { throw PurchaseImportError.unsupportedVersion }
            guard self.scope == scope, active.valid,
                  previous.map({ $0.valid && $0.slot != active.slot }) ?? true else {
                throw PurchaseImportError.damagedStorage
            }
        }
    }

    func prepare(scope: PurchaseSource.Kind) throws {
        try Self.lock.withLock {
            if try marker(scope: scope) != nil { return }
            let legacyActive = try legacyGeneration(.active, scope: scope)
            let legacyPrevious = try legacyGeneration(.previous, scope: scope)
            if let active = legacyActive.bytes ?? legacyPrevious.bytes {
                do {
                    try install(active: active, previous: legacyActive.bytes == nil ? nil : legacyPrevious.bytes,
                                former: nil, formerBytes: nil, scope: scope, migratedFromPrevious: legacyActive.bytes == nil)
                } catch {
                    throw PurchaseImportError.migrationFailed
                }
            } else if legacyActive.exists || legacyPrevious.exists {
                throw PurchaseImportError.migrationFailed
            } else if try (0..<3).contains(where: { try slotExists($0, scope: scope) }) {
                // Without a verifiable commit reference, never adopt an orphan by its age.
                throw PurchaseImportError.workingCopyMissing
            }
        }
    }

    func read(_ slot: PurchaseSnapshotSlot, scope: PurchaseSource.Kind) throws -> Data? {
        try readGeneration(slot, scope: scope)?.bytes
    }

    func readGeneration(_ slot: PurchaseSnapshotSlot, scope: PurchaseSource.Kind) throws -> StoredPurchaseGeneration? {
        try Self.lock.withLock {
            guard let (_, checkpoint) = try marker(scope: scope),
                  let reference = slot == .active ? checkpoint.active : checkpoint.previous else { return nil }
            return try committed(reference, scope: scope, recovered: slot == .previous || checkpoint.migratedFromPrevious)
        }
    }

    func replace(active: Data, previous: Data?, scope: PurchaseSource.Kind) throws {
        try Self.lock.withLock {
            let former = try marker(scope: scope)
            guard former == nil || previous != nil else { throw PurchaseImportError.storageConflict }
            try install(active: active, previous: previous, former: former?.checkpoint,
                        formerBytes: former?.bytes, scope: scope, migratedFromPrevious: false)
        }
    }

    func reset(active: Data, scope: PurchaseSource.Kind) throws {
        guard scope == .demonstration else { throw PurchaseImportError.wrongScope }
        try Self.lock.withLock {
            let former = try marker(scope: scope)
            try install(active: active, previous: nil, former: former?.checkpoint,
                        formerBytes: former?.bytes, scope: scope, migratedFromPrevious: false)
        }
    }

    private func marker(scope: PurchaseSource.Kind) throws -> (bytes: Data, checkpoint: Checkpoint)? {
        guard let data = try metadata.checkpoint(scope: scope) else { return nil }
        guard data.count <= 1024, let checkpoint = try? JSONDecoder().decode(Checkpoint.self, from: data) else {
            throw PurchaseImportError.damagedStorage
        }
        try checkpoint.validate(scope: scope)
        return (data, checkpoint)
    }

    private func legacyGeneration(_ slot: PurchaseSnapshotSlot, scope: PurchaseSource.Kind) throws -> (exists: Bool, bytes: Data?) {
        do {
            guard let data = try metadata.legacy(slot, scope: scope) else { return (false, nil) }
            _ = try PurchaseImportSnapshot.decode(data, scope: scope)
            return (true, data)
        } catch PurchaseImportError.unsupportedVersion {
            throw PurchaseImportError.unsupportedVersion
        } catch {
            return (true, nil)
        }
    }

    private func committed(_ reference: Reference, scope: PurchaseSource.Kind, recovered: Bool = false) throws -> StoredPurchaseGeneration {
        do {
            return StoredPurchaseGeneration(bytes: try load(reference, scope: scope), recovered: recovered)
        } catch let localError {
            // Retained legacy data can recover only the exact committed bytes.
            for slot in [PurchaseSnapshotSlot.active, .previous] {
                if let data = try? metadata.legacy(slot, scope: scope), reference.matches(data) {
                    _ = try PurchaseImportSnapshot.decode(data, scope: scope)
                    return StoredPurchaseGeneration(bytes: data, recovered: true)
                }
            }
            throw localError
        }
    }

    private func install(active: Data, previous: Data?, former: Checkpoint?, formerBytes: Data?,
                         scope: PurchaseSource.Kind, migratedFromPrevious: Bool) throws {
        _ = try PurchaseImportSnapshot.decode(active, scope: scope)
        let occupied = Set([former?.active.slot, former?.previous?.slot].compactMap { $0 })
        var available = (0..<3).filter { !occupied.contains($0) }
        guard let nextSlot = available.popLast() else { throw PurchaseImportError.storageConflict }
        var recovery: Reference?
        if let previous {
            if let existing = [former?.active, former?.previous].compactMap({ $0 }).first(where: { $0.matches(previous) }) {
                if let former, existing.slot != former.active.slot {
                    do {
                        _ = try committed(former.active, scope: scope)
                        throw PurchaseImportError.storageConflict
                    } catch PurchaseImportError.workingCopyMissing {
                        // Recovery may build on the previous generation when the current one is gone.
                    } catch PurchaseImportError.damagedStorage {
                        // The previous reference was checked above and will be read back before commit.
                    }
                }
                if (try? load(existing, scope: scope)) != previous {
                    try persist(previous, at: existing, scope: scope)
                }
                recovery = existing
            } else {
                guard former == nil, let free = available.popLast() else { throw PurchaseImportError.storageConflict }
                let reference = Reference(slot: free, bytes: previous)
                try persist(previous, at: reference, scope: scope)
                recovery = reference
            }
        }
        let next = Reference(slot: nextSlot, bytes: active)
        try persist(active, at: next, scope: scope)
        let checkpoint = Checkpoint(scope: scope, active: next, previous: recovery, migratedFromPrevious: migratedFromPrevious)
        let data = try JSONEncoder().encode(checkpoint)
        // The commit reference is updated only after both referenced files have been verified.
        try metadata.commit(data, replacing: formerBytes, scope: scope)
        for unused in (0..<3) where unused != next.slot && unused != recovery?.slot {
            if let url = try? location(unused, scope: scope) { try? FileManager.default.removeItem(at: url) }
        }
    }

    private func location(_ slot: Int, scope: PurchaseSource.Kind) throws -> URL {
        guard let directory, directory.isFileURL else { throw PurchaseImportError.storageUnavailable }
        return directory.appendingPathComponent(scope.rawValue, isDirectory: true)
            .appendingPathComponent("generation-\(slot).json")
    }

    private func slotExists(_ slot: Int, scope: PurchaseSource.Kind) throws -> Bool {
        FileManager.default.fileExists(atPath: try location(slot, scope: scope).path)
    }

    private func load(_ reference: Reference, scope: PurchaseSource.Kind) throws -> Data {
        let url = try location(reference.slot, scope: scope)
        do {
            let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
            guard attributes[.type] as? FileAttributeType == .typeRegular,
                  let count = attributes[.size] as? Int, count <= PurchaseImportSnapshot.maximumBytes else {
                throw PurchaseImportError.damagedStorage
            }
            let data = try Data(contentsOf: url)
            guard reference.matches(data) else { throw PurchaseImportError.damagedStorage }
            return data
        } catch let error as PurchaseImportError {
            throw error
        } catch let error as NSError {
            if error.domain == NSCocoaErrorDomain && [NSFileNoSuchFileError, NSFileReadNoSuchFileError].contains(error.code) {
                throw PurchaseImportError.workingCopyMissing
            }
            throw PurchaseImportError.storageUnavailable
        }
    }

    private func persist(_ bytes: Data, at reference: Reference, scope: PurchaseSource.Kind) throws {
        let destination = try location(reference.slot, scope: scope)
        do {
            _ = try PurchaseImportSnapshot.decode(bytes, scope: scope)
            try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            try bytes.write(to: destination, options: .atomic)
            let readBack = try load(reference, scope: scope)
            guard readBack == bytes else { throw PurchaseImportError.storageUnavailable }
            _ = try PurchaseImportSnapshot.decode(readBack, scope: scope)
        } catch {
            throw PurchaseImportError.storageUnavailable
        }
    }
}

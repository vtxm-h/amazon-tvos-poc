import Foundation
import CryptoKit
import CoreGraphics
import ImageIO

/// Immutable, downsampled bitmap shared by every view displaying the same cover.
final class LibraryPosterImage: @unchecked Sendable {
    let bitmap: CGImage
    init(_ bitmap: CGImage) { self.bitmap = bitmap }
    var memoryCost: Int { bitmap.bytesPerRow * bitmap.height }
}

/// NSCache may discard entries before its budget is exhausted. This LRU keeps the
/// most recently viewed covers until the explicit byte budget is reached.
private final class LibraryPosterMemory: @unchecked Sendable {
    private struct Entry { let image: LibraryPosterImage; var used: UInt64 }
    private let lock = NSLock()
    private let limit: Int
    private var entries: [URL: Entry] = [:]
    private var cost = 0
    private var sequence: UInt64 = 0
    private var hits = 0
    private var misses = 0

    init(limit: Int) { self.limit = max(0, limit) }

    func image(for url: URL) -> LibraryPosterImage? {
        lock.lock(); defer { lock.unlock() }
        guard var entry = entries[url] else { misses += 1; return nil }
        sequence &+= 1
        entry.used = sequence
        entries[url] = entry
        hits += 1
        return entry.image
    }

    func insert(_ image: LibraryPosterImage, for url: URL) {
        lock.lock(); defer { lock.unlock() }
        if let old = entries.removeValue(forKey: url) { cost -= old.image.memoryCost }
        guard image.memoryCost <= limit else { return }
        while cost + image.memoryCost > limit,
              let oldest = entries.min(by: { $0.value.used < $1.value.used }) {
            entries.removeValue(forKey: oldest.key)
            cost -= oldest.value.image.memoryCost
        }
        sequence &+= 1
        entries[url] = Entry(image: image, used: sequence)
        cost += image.memoryCost
    }

    var summary: String {
        lock.lock(); defer { lock.unlock() }
        return "memory_hits=\(hits) memory_misses=\(misses) memory_items=\(entries.count) memory_bytes=\(cost)"
    }
}

private actor LibraryPosterDownloader {
    private let session: URLSession
    private let report: (@Sendable (String) -> Void)?
    private var originalFallbacks: Set<URL> = []

    init(report: (@Sendable (String) -> Void)?) {
        self.report = report
        // Public artwork uses a separate session without account credentials or cookies.
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        configuration.timeoutIntervalForRequest = 20
        configuration.timeoutIntervalForResource = 30
        configuration.httpMaximumConnectionsPerHost = 4
        session = URLSession(configuration: configuration)
    }

    func data(for url: URL) async throws -> Data {
        let target = originalFallbacks.contains(url) ? url : LibraryPosterCache.thumbnailURL(for: url)
        let (data, response) = try await session.data(from: target)
        guard let response = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        if target != url, response.statusCode == 400 || response.statusCode == 404 {
            // Remember a rejected thumbnail variant so a timeout retry uses the original directly.
            originalFallbacks.insert(url)
            report?("poster_cache result=thumbnail_fallback http=\(response.statusCode)")
            let (original, response) = try await session.data(from: url)
            guard let response = response as? HTTPURLResponse, response.statusCode == 200 else {
                throw URLError(.badServerResponse)
            }
            return original
        }
        guard response.statusCode == 200 else { throw URLError(.badServerResponse) }
        return data
    }
}

/// Cover downloads belong to the library, not to the lifetime of a lazy grid cell.
actor LibraryPosterCache {
    static let shared = LibraryPosterCache(report: { print($0) })

    private nonisolated let memory: LibraryPosterMemory
    private let directory: URL?
    private let diskLimit: Int
    private let transferLimit: Int
    private let download: @Sendable (URL) async throws -> Data
    private let retryDelay: @Sendable () async -> Void
    private let now: @Sendable () -> Date
    private let report: (@Sendable (String) -> Void)?
    private var inFlight: [URL: Task<LibraryPosterImage?, Never>] = [:]
    private var retryAfter: [URL: Date] = [:]
    private var activeTransfers = 0
    private var waiting: [CheckedContinuation<Void, Never>] = []
    private var diskCost: Int?
    private var diskHits = 0
    private var networkLoads = 0
    private var retries = 0
    private var failures = 0
    private var completed = 0
    private var decodedPortrait = 0
    private var decodedLandscape = 0
    private var decodedSquare = 0

    init(directory: URL? = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent("LibraryPosters", isDirectory: true),
         memoryLimit: Int = 96 * 1_024 * 1_024,
         diskLimit: Int = 128 * 1_024 * 1_024,
         concurrentDownloads: Int = 4,
         download: (@Sendable (URL) async throws -> Data)? = nil,
         retryDelay: @escaping @Sendable () async -> Void = { try? await Task.sleep(nanoseconds: 500_000_000) },
         now: @escaping @Sendable () -> Date = { Date() },
         report: (@Sendable (String) -> Void)? = nil) {
        memory = LibraryPosterMemory(limit: memoryLimit)
        self.directory = directory
        self.diskLimit = max(0, diskLimit)
        transferLimit = max(1, concurrentDownloads)
        self.retryDelay = retryDelay
        self.now = now
        self.report = report
        if let download {
            self.download = download
        } else {
            let downloader = LibraryPosterDownloader(report: report)
            self.download = { try await downloader.data(for: $0) }
        }
        report?("poster_cache version=2 memory_mib=\(memoryLimit / 1_024 / 1_024) disk_mib=\(diskLimit / 1_024 / 1_024) transfers=\(max(1, concurrentDownloads))")
    }

    /// Synchronous lookup avoids showing a placeholder when SwiftUI recreates a cached cell.
    nonisolated func cachedImage(for url: URL) -> LibraryPosterImage? {
        memory.image(for: url)
    }

    /// Only this exact public CDN shape was verified with the smaller variant.
    /// Original URLs remain the cache keys, including when a legacy file is migrated.
    nonisolated static func thumbnailURL(for url: URL) -> URL {
        let prefix = "/images/S/pv-target-images/"
        guard var parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.scheme == "https", parts.host == "m.media-amazon.com", parts.port == nil,
              parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil,
              parts.percentEncodedPath.hasPrefix(prefix) else { return url }
        let filename = String(parts.percentEncodedPath.dropFirst(prefix.count))
        guard filename.range(of: #"^[0-9a-fA-F]{64}\.jpg$"#, options: .regularExpression) != nil else { return url }
        parts.percentEncodedPath = prefix + String(filename.dropLast(4)) + "._SX720_.jpg"
        return parts.url ?? url
    }

    func image(for url: URL) async -> LibraryPosterImage? {
        if let image = cachedImage(for: url) { return image }
        if let pending = inFlight[url] { return await pending.value }
        if let until = retryAfter[url], until > now() { return nil }
        retryAfter[url] = nil
        // The shared task survives an individual cell's cancellation. Network work
        // starts only after acquiring a slot, so queued cells cannot time out in URLSession.
        let pending = Task { await load(url) }
        inFlight[url] = pending
        let image = await pending.value
        if let image { memory.insert(image, for: url) }
        inFlight[url] = nil
        completed += 1
        if completed.isMultiple(of: 20) || image == nil { reportSummary() }
        return image
    }

    private func load(_ url: URL) async -> LibraryPosterImage? {
        let file = cacheFile(for: url)
        // Existing v1 originals are converted lazily, without downloading them again.
        for candidate in [file, cacheFile(for: url, legacy: true)].compactMap({ $0 }) {
            guard let data = try? Data(contentsOf: candidate) else { continue }
            if let image = Self.decode(data) {
                diskHits += 1
                countShape(of: image)
                if let file, candidate != file {
                    if let encoded = Self.encode(image) { store(encoded, at: file) }
                    if FileManager.default.fileExists(atPath: file.path) {
                        try? FileManager.default.removeItem(at: candidate)
                        diskCost = nil
                    }
                } else {
                    try? FileManager.default.setAttributes([.modificationDate: now()], ofItemAtPath: candidate.path)
                }
                return image
            }
            try? FileManager.default.removeItem(at: candidate)
            diskCost = nil
        }
        let data: Data
        do { data = try await downloadWithRetry(url) }
        catch {
            failures += 1
            retryAfter[url] = now().addingTimeInterval(10)
            let code = (error as NSError).code
            report?("poster_cache result=download_failed code=\(code) retry_after_seconds=10")
            return nil
        }
        guard let image = Self.decode(data) else { failures += 1; return nil }
        countShape(of: image)
        if let file, let encoded = Self.encode(image) { store(encoded, at: file) }
        return image
    }

    private func downloadWithRetry(_ url: URL) async throws -> Data {
        for attempt in 0...1 {
            await acquireTransfer()
            do {
                networkLoads += 1
                let data = try await download(url)
                releaseTransfer()
                return data
            } catch {
                releaseTransfer()
                guard attempt == 0, (error as? URLError)?.code == .timedOut else { throw error }
                retries += 1
                await retryDelay()
            }
        }
        throw URLError(.timedOut)
    }

    private func acquireTransfer() async {
        if activeTransfers < transferLimit { activeTransfers += 1; return }
        await withCheckedContinuation { waiting.append($0) }
    }

    private func releaseTransfer() {
        if waiting.isEmpty { activeTransfers -= 1 }
        else { waiting.removeFirst().resume() }
    }

    private static func decode(_ data: Data) -> LibraryPosterImage? {
        guard !data.isEmpty, data.count <= 8 * 1_024 * 1_024,
              let source = CGImageSourceCreateWithData(data as CFData,
                  [kCGImageSourceShouldCache: false] as CFDictionary),
              let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceCreateThumbnailWithTransform: true,
                  kCGImageSourceShouldCacheImmediately: true,
                  kCGImageSourceThumbnailMaxPixelSize: 960
              ] as CFDictionary),
              thumbnail.width > 0, thumbnail.height > 0,
              let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: thumbnail.width, height: thumbnail.height,
                  bitsPerComponent: 8, bytesPerRow: 0, space: colorSpace,
                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        // Normalize extended-range source artwork to ordinary 8-bit RGB before SwiftUI renders it.
        context.setFillColor(red: 0, green: 0, blue: 0, alpha: 1)
        let rect = CGRect(x: 0, y: 0, width: thumbnail.width, height: thumbnail.height)
        context.fill(rect)
        context.draw(thumbnail, in: rect)
        guard let bitmap = context.makeImage() else { return nil }
        return LibraryPosterImage(bitmap)
    }

    private static func encode(_ image: LibraryPosterImage) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data as CFMutableData,
            "public.jpeg" as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image.bitmap,
            [kCGImageDestinationLossyCompressionQuality: 0.82] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return data as Data
    }

    private func cacheFile(for url: URL, legacy: Bool = false) -> URL? {
        guard diskLimit > 0 else { return nil }
        let key = SHA256.hash(data: Data(url.absoluteString.utf8)).map { String(format: "%02x", $0) }.joined()
        return directory?.appendingPathComponent(key + (legacy ? "" : ".v2")).appendingPathExtension("poster")
    }

    private func store(_ data: Data, at file: URL) {
        guard data.count <= diskLimit, let directory else { return }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            if diskCost == nil { diskCost = diskEntries().reduce(0) { $0 + $1.size } }
            let previous = (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            try data.write(to: file, options: .atomic)
            diskCost = (diskCost ?? 0) - previous + data.count
            if (diskCost ?? 0) > diskLimit { trimDisk() }
        } catch {
            // A full or purged tvOS cache must not stop displaying a downloaded cover.
            diskCost = nil
        }
    }

    private func diskEntries() -> [(url: URL, size: Int, date: Date)] {
        guard let directory,
              let files = try? FileManager.default.contentsOfDirectory(at: directory,
                  includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey],
                  options: [.skipsHiddenFiles]) else { return [] }
        return files.filter { $0.pathExtension == "poster" }.compactMap { file in
            guard let values = try? file.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]),
                  let size = values.fileSize else { return nil }
            return (file, size, values.contentModificationDate ?? .distantPast)
        }
    }

    private func trimDisk() {
        let entries = diskEntries().sorted { $0.date == $1.date ? $0.url.path < $1.url.path : $0.date < $1.date }
        var size = entries.reduce(0) { $0 + $1.size }
        for entry in entries where size > diskLimit {
            if (try? FileManager.default.removeItem(at: entry.url)) != nil { size -= entry.size }
        }
        diskCost = size
    }

    private func reportSummary() {
        report?("poster_cache version=2 \(memory.summary) disk_hits=\(diskHits) network_loads=\(networkLoads) retries=\(retries) failures=\(failures) active=\(activeTransfers) queued=\(waiting.count) decoded_portrait=\(decodedPortrait) decoded_landscape=\(decodedLandscape) decoded_square=\(decodedSquare)")
    }

    private func countShape(of image: LibraryPosterImage) {
        if image.bitmap.width < image.bitmap.height { decodedPortrait += 1 }
        else if image.bitmap.width > image.bitmap.height { decodedLandscape += 1 }
        else { decodedSquare += 1 }
    }
}

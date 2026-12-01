import Foundation
import CryptoKit
import ImageIO

/// Immutable, downsampled bitmap shared by every view displaying the same cover.
final class LibraryPosterImage: @unchecked Sendable {
    let bitmap: CGImage
    init(_ bitmap: CGImage) { self.bitmap = bitmap }
    var memoryCost: Int { bitmap.bytesPerRow * bitmap.height }
}

private final class LibraryPosterMemory: @unchecked Sendable {
    let images = NSCache<NSURL, LibraryPosterImage>()
    init(limit: Int) { images.totalCostLimit = limit }
}

/// Cover downloads belong to the library, not to the lifetime of a lazy grid cell.
actor LibraryPosterCache {
    static let shared = LibraryPosterCache()

    private nonisolated let memory: LibraryPosterMemory
    private let directory: URL?
    private let diskLimit: Int
    private let download: @Sendable (URL) async throws -> Data
    private var inFlight: [URL: Task<LibraryPosterImage?, Never>] = [:]
    private var diskCost: Int?

    init(directory: URL? = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent("LibraryPosters", isDirectory: true),
         memoryLimit: Int = 64 * 1_024 * 1_024,
         diskLimit: Int = 128 * 1_024 * 1_024,
         download: (@Sendable (URL) async throws -> Data)? = nil) {
        memory = LibraryPosterMemory(limit: memoryLimit)
        self.directory = directory
        self.diskLimit = diskLimit
        if let download {
            self.download = download
        } else {
            // Public artwork uses a separate session without account credentials or cookies.
            let configuration = URLSessionConfiguration.ephemeral
            configuration.urlCache = nil
            configuration.httpCookieStorage = nil
            configuration.httpShouldSetCookies = false
            configuration.urlCredentialStorage = nil
            configuration.timeoutIntervalForRequest = 20
            configuration.timeoutIntervalForResource = 30
            configuration.httpMaximumConnectionsPerHost = 4
            let session = URLSession(configuration: configuration)
            self.download = { url in
                let (data, response) = try await session.data(from: url)
                guard let response = response as? HTTPURLResponse, response.statusCode == 200 else {
                    throw URLError(.badServerResponse)
                }
                return data
            }
        }
    }

    /// Synchronous lookup avoids showing a placeholder when SwiftUI recreates a cached cell.
    nonisolated func cachedImage(for url: URL) -> LibraryPosterImage? {
        memory.images.object(forKey: url as NSURL)
    }

    func image(for url: URL) async -> LibraryPosterImage? {
        if let image = cachedImage(for: url) { return image }
        if let pending = inFlight[url] { return await pending.value }
        // An unstructured shared task survives an individual cell's cancellation.
        let pending = Task { await load(url) }
        inFlight[url] = pending
        let image = await pending.value
        if let image { memory.images.setObject(image, forKey: url as NSURL, cost: image.memoryCost) }
        inFlight[url] = nil
        return image
    }

    private func load(_ url: URL) async -> LibraryPosterImage? {
        let file = cacheFile(for: url)
        if let file, let data = try? Data(contentsOf: file) {
            if let image = Self.decode(data) {
                try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: file.path)
                return image
            }
            try? FileManager.default.removeItem(at: file)
            diskCost = nil
        }
        guard let data = try? await download(url), let image = Self.decode(data) else { return nil }
        if let file { store(data, at: file) }
        return image
    }

    private static func decode(_ data: Data) -> LibraryPosterImage? {
        guard !data.isEmpty, data.count <= 8 * 1_024 * 1_024,
              let source = CGImageSourceCreateWithData(data as CFData,
                  [kCGImageSourceShouldCache: false] as CFDictionary),
              let bitmap = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceCreateThumbnailWithTransform: true,
                  kCGImageSourceShouldCacheImmediately: true,
                  kCGImageSourceThumbnailMaxPixelSize: 960
              ] as CFDictionary) else { return nil }
        return LibraryPosterImage(bitmap)
    }

    private func cacheFile(for url: URL) -> URL? {
        guard diskLimit > 0 else { return nil }
        let key = SHA256.hash(data: Data(url.absoluteString.utf8)).map { String(format: "%02x", $0) }.joined()
        return directory?.appendingPathComponent(key).appendingPathExtension("poster")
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
        let entries = diskEntries().sorted { $0.date < $1.date }
        var size = entries.reduce(0) { $0 + $1.size }
        for entry in entries where size > diskLimit {
            if (try? FileManager.default.removeItem(at: entry.url)) != nil { size -= entry.size }
        }
        diskCost = size
    }
}

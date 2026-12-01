import Foundation
import CryptoKit
import CoreGraphics
import ImageIO

@main
struct LibraryPosterCacheChecks {
    private struct Failure: Error { let message: String }
    private static let url = URL(string: "https://artwork.example.invalid/synthetic-cover.png")!

    static func main() async throws {
        let png = try makePNG()
        try await reusedBitmapIsImmediatelyAvailable(png)
        try await sharedDownloadSurvivesCellCancellation(png)
        try await diskCacheSurvivesNewInstance(png)
        try await invalidImageCanBeRetried(png)
        try await recentlyViewedImagesSurviveEviction(png)
        try await diskStoresThumbnailsAndMigratesOriginals()
        try await transfersAreGloballyBounded(png)
        try await timeoutRetryIsBounded(png)
        try thumbnailURLsStayWithinVerifiedShape()
        print("PASS 9 Covercache-Prüfungen ohne Netzwerk")
    }

    private static func reusedBitmapIsImmediatelyAvailable(_ png: Data) async throws {
        let wire = Wire([png])
        let cache = LibraryPosterCache(directory: nil, download: { _ in try await wire.read() })
        let first = try unwrap(await cache.image(for: url))
        try require(cache.cachedImage(for: url) === first, "recreated cell has no synchronous bitmap")
        let second = try unwrap(await cache.image(for: url))
        let count = await wire.count
        try require(second === first && count == 1, "same cover was downloaded or decoded again")
        try require(first.bitmap.width == 8 && first.bitmap.height == 12, "decoded cover has wrong dimensions")
    }

    private static func sharedDownloadSurvivesCellCancellation(_ png: Data) async throws {
        let pause = Pause()
        let wire = Wire([png], pause: pause)
        let cache = LibraryPosterCache(directory: nil, download: { _ in try await wire.read() })
        let first = Task { await cache.image(for: url) }
        await pause.waitUntilEntered()

        let (entered, signal) = AsyncStream<Void>.makeStream()
        let second = Task {
            await cache.imageForOverlapCheck(for: url) {
                signal.yield(())
                signal.finish()
            }
        }
        for await _ in entered { break }
        first.cancel()
        await pause.release()

        let firstImage = try unwrap(await first.value)
        let secondImage = try unwrap(await second.value)
        let count = await wire.count
        try require(count == 1 && firstImage === secondImage, "concurrent cells did not share one download")
        try require(cache.cachedImage(for: url) === secondImage, "cancelled cell prevented caching")
    }

    private static func diskCacheSurvivesNewInstance(_ png: Data) async throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let wire = Wire([png])
        let first = LibraryPosterCache(directory: directory, download: { _ in try await wire.read() })
        _ = try unwrap(await first.image(for: url))
        try require(try posterFiles(in: directory).count == 1, "downloaded artwork was not saved")

        let restored = LibraryPosterCache(directory: directory, download: { _ in try await wire.read() })
        try require(restored.cachedImage(for: url) == nil, "fixture unexpectedly shares a memory cache")
        let image = try unwrap(await restored.image(for: url))
        let count = await wire.count
        try require(count == 1 && image.bitmap.width == 8, "new cache instance downloaded stored cover")
        try require(restored.cachedImage(for: url) === image, "disk hit did not populate memory cache")
    }

    private static func invalidImageCanBeRetried(_ png: Data) async throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let wire = Wire([Data("not an image".utf8), png])
        let cache = LibraryPosterCache(directory: directory, download: { _ in try await wire.read() })
        let invalid = await cache.image(for: url)
        try require(invalid == nil && cache.cachedImage(for: url) == nil, "invalid data entered memory cache")
        try require(try posterFiles(in: directory).isEmpty, "invalid download was saved on disk")
        _ = try unwrap(await cache.image(for: url))
        let count = await wire.count
        try require(count == 2, "failed image remained stuck instead of allowing a retry")
        try require(try posterFiles(in: directory).count == 1, "successful retry was not cached")
    }

    private static func recentlyViewedImagesSurviveEviction(_ png: Data) async throws {
        let probe = LibraryPosterCache(directory: nil, download: { _ in png })
        let cost = try unwrap(await probe.image(for: url)).memoryCost
        let cache = LibraryPosterCache(directory: nil, memoryLimit: cost * 2, download: { _ in png })
        let a = url.appendingPathComponent("a"), b = url.appendingPathComponent("b"), c = url.appendingPathComponent("c")
        let first = try unwrap(await cache.image(for: a))
        _ = try unwrap(await cache.image(for: b))
        try require(cache.cachedImage(for: a) === first, "recently viewed cover disappeared below budget")
        _ = try unwrap(await cache.image(for: c))
        try require(cache.cachedImage(for: b) == nil, "least recently viewed cover was not evicted")
        try require(cache.cachedImage(for: a) === first && cache.cachedImage(for: c) != nil,
                    "recent covers were discarded instead of the oldest one")
    }

    private static func diskStoresThumbnailsAndMigratesOriginals() async throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let original = try makePNG(width: 1_200, height: 800, varied: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let legacyKey = SHA256.hash(data: Data(url.absoluteString.utf8)).map { String(format: "%02x", $0) }.joined()
        let legacyFile = directory.appendingPathComponent(legacyKey + ".poster")
        try original.write(to: legacyFile)
        let wire = Wire([])
        let cache = LibraryPosterCache(directory: directory, download: { _ in try await wire.read() })
        let migrated = try unwrap(await cache.image(for: url))
        let count = await wire.count
        try require(count == 0 && !FileManager.default.fileExists(atPath: legacyFile.path),
                    "legacy artwork was downloaded again or left unconverted")
        let files = try posterFiles(in: directory)
        try require(files.count == 1, "migration left duplicate cached originals")
        let bytes = try Data(contentsOf: files[0])
        try require(bytes.count < original.count / 2, "disk cache still retains the full original image")
        guard let source = CGImageSourceCreateWithData(bytes as CFData, nil),
              let stored = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            throw Failure(message: "cached thumbnail is not a decodable image")
        }
        try require(stored.width == 960 && stored.height == 640 && migrated.bitmap.bitsPerComponent == 8,
                    "thumbnail dimensions or display pixel format were not normalized")
        let restored = LibraryPosterCache(directory: directory, download: { _ in try await wire.read() })
        _ = try unwrap(await restored.image(for: url))
        let finalCount = await wire.count
        try require(finalCount == 0, "converted thumbnail was not reused by a new cache instance")
    }

    private static func transfersAreGloballyBounded(_ png: Data) async throws {
        let wire = ConcurrentWire(png)
        let cache = LibraryPosterCache(directory: nil, concurrentDownloads: 2,
                                      download: { _ in await wire.read() })
        let images = await withTaskGroup(of: LibraryPosterImage?.self, returning: Int.self) { group in
            for index in 0..<24 {
                group.addTask { await cache.image(for: url.appendingPathComponent(String(index))) }
            }
            var completed = 0
            for await image in group where image != nil { completed += 1 }
            return completed
        }
        let maximum = await wire.maximum
        let count = await wire.count
        try require(images == 24 && count == 24 && maximum > 0 && maximum <= 2,
                    "artwork transfer limit was exceeded or queued covers did not finish")
    }

    private static func timeoutRetryIsBounded(_ png: Data) async throws {
        let wire = TimeoutWire(png, failures: 2)
        let clock = Clock()
        let cache = LibraryPosterCache(directory: nil, download: { _ in try await wire.read() },
                                      retryDelay: {}, now: { clock.value })
        let failed = await cache.image(for: url)
        let firstCount = await wire.count
        try require(failed == nil && firstCount == 2, "timeout was not retried exactly once")
        let suppressed = await cache.image(for: url)
        let cooldownCount = await wire.count
        try require(suppressed == nil && cooldownCount == 2, "reappearing cell caused a timeout retry storm")
        clock.advance(11)
        _ = try unwrap(await cache.image(for: url))
        let finalCount = await wire.count
        try require(finalCount == 3, "cover could not recover after the short failure pause")
    }

    private static func thumbnailURLsStayWithinVerifiedShape() throws {
        let hashes = [
            "ef3a431666d2c4c38de6848936944f72320a112760ea0f3dcaf2ccbbff7b1b83",
            "e23d0f396ddd8889b120b9c93fa11316aeff1950e230628e129cdb822e844cb8"
        ]
        let base = "https://m.media-amazon.com/images/S/pv-target-images/"
        for hash in hashes {
            let original = URL(string: base + hash + ".jpg")!
            let expected = URL(string: base + hash + "._SX720_.jpg")!
            try require(LibraryPosterCache.thumbnailURL(for: original) == expected,
                        "verified original did not select the 720-pixel thumbnail")
        }
        let hash = hashes[0]
        let original = base + hash + ".jpg"
        let unchanged = [
            base + hash + "._SX720_.jpg", base + hash + "._SX360_.jpg",
            base + hash + ".png", base + hash + ".webp", base + "different-name.jpg",
            original + "?width=720", original + "#artwork",
            original.replacingOccurrences(of: "https:", with: "http:"),
            original.replacingOccurrences(of: "m.media-amazon.com", with: "unverified.example.invalid"),
            original.replacingOccurrences(of: "m.media-amazon.com", with: "m.media-amazon.com:443"),
            original.replacingOccurrences(of: "m.media-amazon.com", with: "fixture@m.media-amazon.com"),
            original.replacingOccurrences(of: "/images/S/", with: "/images/G/")
        ]
        for value in unchanged {
            let input = URL(string: value)!
            try require(LibraryPosterCache.thumbnailURL(for: input) == input,
                        "unverified URL shape was rewritten")
        }
    }

    private static func makePNG(width: Int = 8, height: Int = 12, varied: Bool = false) throws -> Data {
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
            bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw Failure(message: "cannot create synthetic bitmap")
        }
        context.setFillColor(red: 0.2, green: 0.4, blue: 0.8, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        if varied, let pixels = context.data?.assumingMemoryBound(to: UInt8.self) {
            var random: UInt32 = 123_456
            for row in 0..<height {
                for column in 0..<width {
                    let offset = row * context.bytesPerRow + column * 4
                    for channel in 0..<3 {
                        random = random &* 1_664_525 &+ 1_013_904_223
                        pixels[offset + channel] = UInt8(truncatingIfNeeded: random >> 24)
                    }
                    pixels[offset + 3] = 255
                }
            }
        }
        let data = NSMutableData()
        guard let image = context.makeImage(),
              let destination = CGImageDestinationCreateWithData(data as CFMutableData, "public.png" as CFString, 1, nil) else {
            throw Failure(message: "cannot create synthetic PNG")
        }
        CGImageDestinationAddImage(destination, image, nil)
        try require(CGImageDestinationFinalize(destination), "cannot encode synthetic PNG")
        return data as Data
    }

    private static func temporaryDirectory() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("poster-cache-check-" + UUID().uuidString,
                                                                      isDirectory: true)
    }

    private static func posterFiles(in directory: URL) throws -> [URL] {
        guard FileManager.default.fileExists(atPath: directory.path) else { return [] }
        return try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "poster" }
    }

    private static func unwrap(_ image: LibraryPosterImage?) throws -> LibraryPosterImage {
        guard let image else { throw Failure(message: "expected a decoded cover") }
        return image
    }

    private static func require(_ condition: Bool, _ message: String) throws {
        if !condition { throw Failure(message: message) }
    }

    private actor Wire {
        let replies: [Data]
        let pause: Pause?
        private(set) var count = 0
        init(_ replies: [Data], pause: Pause? = nil) { self.replies = replies; self.pause = pause }
        func read() async throws -> Data {
            let index = count
            count += 1
            if let pause { await pause.enter() }
            try Task.checkCancellation()
            guard index < replies.count else { throw Failure(message: "unexpected artwork download") }
            return replies[index]
        }
    }

    private actor ConcurrentWire {
        let png: Data
        private(set) var maximum = 0
        private(set) var count = 0
        private var active = 0
        init(_ png: Data) { self.png = png }
        func read() async -> Data {
            active += 1
            maximum = max(maximum, active)
            count += 1
            // Let competing tasks enter while this synthetic transfer is outstanding.
            for _ in 0..<24 { await Task.yield() }
            active -= 1
            return png
        }
    }

    private actor TimeoutWire {
        let png: Data
        let failures: Int
        private(set) var count = 0
        init(_ png: Data, failures: Int) { self.png = png; self.failures = failures }
        func read() throws -> Data {
            count += 1
            if count <= failures { throw URLError(.timedOut) }
            return png
        }
    }

    private final class Clock: @unchecked Sendable {
        private let lock = NSLock()
        private var date = Date(timeIntervalSince1970: 1_000)
        var value: Date { lock.lock(); defer { lock.unlock() }; return date }
        func advance(_ seconds: TimeInterval) {
            lock.lock(); defer { lock.unlock() }
            date.addTimeInterval(seconds)
        }
    }

    private actor Pause {
        private var entered = false
        private var released = false
        private var observers: [CheckedContinuation<Void, Never>] = []
        private var blocked: [CheckedContinuation<Void, Never>] = []
        func enter() async {
            entered = true
            let pending = observers
            observers.removeAll()
            for observer in pending { observer.resume() }
            if !released { await withCheckedContinuation { blocked.append($0) } }
        }
        func waitUntilEntered() async {
            if !entered { await withCheckedContinuation { observers.append($0) } }
        }
        func release() {
            released = true
            let pending = blocked
            blocked.removeAll()
            for continuation in pending { continuation.resume() }
        }
    }
}

private extension LibraryPosterCache {
    // Signal on the cache actor, then join the still-blocked request on that actor.
    func imageForOverlapCheck(for url: URL, entered: @Sendable () -> Void) async -> LibraryPosterImage? {
        entered()
        return await image(for: url)
    }
}

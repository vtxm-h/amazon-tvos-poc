import Foundation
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
        print("PASS 4 Covercache-Prüfungen ohne Netzwerk")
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

    private static func makePNG() throws -> Data {
        guard let context = CGContext(data: nil, width: 8, height: 12, bitsPerComponent: 8,
            bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw Failure(message: "cannot create synthetic bitmap")
        }
        context.setFillColor(red: 0.2, green: 0.4, blue: 0.8, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 8, height: 12))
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

import Foundation

/// Synthetic responses reproduce the measured envelope, page counts and routing
/// fields. They contain no captured account IDs, tokens, titles or API responses.
enum PrimeDeviceLibraryChecks {
    private struct CheckFailure: Error { let message: String }
    private static let deviceID = String(repeating: "a", count: 32)

    static func run() async throws {
        let catalog = try await liveShapedTraversal()
        try seasonMembership(catalog)
        try await serverContextAndRoute()
        try await malformedAndRejectedResponses()
        try await noGuessingOrRepeatedPages()
        try await artworkAndReleaseMetadata()
        print("PASS 6 native Prime-Bibliotheksprüfungen mit synthetischen Antworten")
    }

    private static func liveShapedTraversal() async throws -> LibraryCatalog {
        var rows: [[String: Any]] = (0..<444).map { index in
            var row: [String: Any] = ["catalogId": "fixture-provider-\(index)",
                                      "title": "Synthetic title \(index)", "contentType": index < 372 ? "MOVIE" : "SEASON"]
            if index >= 372 { row["showId"] = "missing-series-\(index)" }
            if index == 0 {
                row["asin"] = "B000000001"
                row["compactGti"] = "amzn1.dv.gti.00000000-0000-0000-0000-000000000001"
                row["imageUrl"] = "https://m.media-amazon.com/images/I/fixture.jpg"
                row["publicReleaseDate"] = 1_577_836_800_000
                row["originalTitle"] = "Synthetic original title"
            }
            return row
        }
        // The measured run delivered 445 page entries and 444 unique entries.
        rows.insert(rows[19], at: 20)
        var replies: [Reply] = []
        for page in 0..<23 {
            let lower = page * 20
            let slice = Array(rows[lower..<min(lower + 20, rows.count)])
            let pagination: Any = page == 22 ? NSNull() : model(index: (page + 1) * 20, token: "private-cursor-\(page)+/=&%")
            let resource: [String: Any] = page == 0
                ? ["titles": [["collectionItemList": slice, "paginationModel": pagination]]]
                : ["collectionItemList": slice, "paginationModel": pagination]
            replies.append(try reply(["resource": resource]))
        }
        let wire = Fixture(replies)
        let catalog = try await PrimeDeviceLibrary().load(deviceID: deviceID) { request in try await wire.send(request) }
        let requests = await wire.requests
        try require(requests.count == 23, "all 23 pages requested")
        try require(catalog.source.kind == .amazonService && catalog.titles.count == 444, "445 entries deduplicated to 444")
        try require(catalog.browse(filter: .movies, sort: .title, purchasedOnly: true).count == 372, "372 movies visible")
        try require(catalog.browse(filter: .series, sort: .title, purchasedOnly: true).count == 72, "72 standalone seasons visible")
        try require(catalog.browse(filter: .all, sort: .title, purchasedOnly: true).count == 444, "customer membership preserves every card")
        for (index, request) in requests.enumerated() {
            let url = request.url!
            let parameters = query(url)
            try require(request.httpMethod == "GET" && url.host == "atv-ps-eu.amazon.de", "DE GET only")
            try require(parameters["deviceID"] == deviceID && parameters["deviceTypeID"] == "A43PXU4ZN2AL1", "registered device reused")
            try require(request.value(forHTTPHeaderField: "Authorization") == nil, "caller owns bearer injection")
            try require(parameters["osLocale"] == "de_DE" && parameters["uxLocale"] == "de_DE"
                        && request.value(forHTTPHeaderField: "Accept-Language") == "de-DE,de;q=0.9",
                        "all pages retain the requested German locale")
            if index == 0 {
                try require(url.path.hasSuffix("libraryInitial/v2.js") && parameters["startIndex"] == nil, "initial request")
            } else {
                try require(url.path.hasSuffix("libraryNext/v2.js") && parameters["pageType"] == "yvl", "measured yvl routing")
                try require(parameters["startIndex"] == String(index * 20) && parameters["pageSize"] == "20", "server index and page size")
                try require(parameters["serviceToken"] == "private-cursor-\(index - 1)+/=&%", "opaque cursor encoded once")
            }
        }
        guard let movie = catalog.titles.first(where: { $0.amazonCatalogID == "fixture-provider-0" }) else {
            throw CheckFailure(message: "raw provider identity retained")
        }
        try require(LibraryID.isIdentifier(movie.id.rawValue) && movie.id.rawValue != movie.amazonCatalogID, "stable valid local identity")
        try require(movie.amazonIdentifiers?["asin"] == "B000000001" && movie.providerIDs?.count == 2, "raw and typed identities preserved")
        try require(movie.publicPosterURL?.host == "m.media-amazon.com" && movie.releaseYear == 2020, "available optional metadata")
        try require(catalog.titles.allSatisfy {
            $0.inCustomerLibrary == true && $0.entitlement == .unknown && $0.playbackAvailability == .unknown
                && catalog.purchases(for: $0.id).isEmpty
        }, "no fabricated receipt, entitlement or playback result")
        let again = Fixture([try reply(["resource": ["collectionItemList": [rows[0]], "paginationModel": NSNull()]])])
        let second = try await PrimeDeviceLibrary().load(deviceID: deviceID) { try await again.send($0) }
        try require(second.titles.first?.id == movie.id, "same provider ID keeps local ID across refreshes")
        return catalog
    }

    private static func seasonMembership(_ catalog: LibraryCatalog) throws {
        guard var season = catalog.titles.first(where: { $0.kind == .season }) else { throw CheckFailure(message: "season fixture") }
        try require(season.parentID == nil && season.number == nil, "unknown hierarchy and season number remain unknown")
        try require(season.amazonIdentifiers?["showId"] != nil && catalog.playbackSelection(for: season.id) == nil,
                    "unresolved relationship retained; season is not playable media")
        season.inCustomerLibrary = nil
        season.amazonCatalogID = nil
        season.amazonIdentifiers = nil
        season.publicPosterURL = nil
        do {
            _ = try LibraryCatalog(source: LibrarySource(kind: .localImport, id: LibraryID("fixture-local")),
                                   titles: [season], acquisitions: [])
            throw CheckFailure(message: "local import accepted an orphan season")
        } catch LibraryLoadError.invalidRelationship {}
    }

    private static func serverContextAndRoute() async throws {
        // Endpoint and labels here are synthetic. Only the envelope/field names
        // mirror source and the measured response; no live endpoint is inferred.
        let path = "/cdp/mobile/getDataByTransform/v1/dv-android/fixture/follow/v1.js"
        let first = movie("route-a")
        let last = movie("route-b")
        let next: [String: Any] = ["apiPath": path + "?routeToken=private%2B%2F%3D%26%25", "startIndex": 20,
                                  "id": "private-swift", "pageContext": ["parameters": [
                                    "pageType": "SYNTHETIC_OWNED", "serviceToken": "private-service"]]]
        let wire = Fixture([try reply(["resource": ["collectionItemList": [first], "paginationModel": next]]),
                            try reply(["resource": ["collectionItemList": [last]]])])
        let catalog = try await PrimeDeviceLibrary().load(deviceID: deviceID) { try await wire.send($0) }
        let requests = await wire.requests
        try require(catalog.titles.count == 2 && requests.count == 2, "short first page follows server context")
        let url = requests[1].url!
        let parameters = query(url)
        try require(url.path == path && parameters["startIndex"] == "20", "server path and fallback index")
        try require(parameters["swiftId"] == "private-swift" && parameters["routeToken"] == "private+/=&%", "fallback ID and path query retained")
        try require(parameters["pageType"] == "SYNTHETIC_OWNED" && parameters["pageSize"] == "20", "unrecognized pageType preserved")
    }

    private static func malformedAndRejectedResponses() async throws {
        let valid = movie("valid")
        let examples: [(String, [Reply], PrimeDeviceLibrary.Failure)] = [
            ("unparsed source slot", [try reply(["resource": ["collectionItemList": [valid, ["title": "Missing ID"]],
                                                               "paginationModel": NSNull()]])], .unparsedTitles),
            ("foreign route", [try reply(["resource": ["collectionItemList": [valid], "paginationModel": [
                "apiPath": "https://example.invalid/cdp/mobile/getDataByTransform/v1/next.js",
                "parameters": ["startIndex": 20]]]])], .unexpectedDestination),
            ("conflicting device", [try reply(["resource": ["collectionItemList": [valid], "paginationModel": [
                "parameters": ["startIndex": 20, "deviceID": "other-device"]]]])], .invalidPagination),
            ("unknown envelope", [try reply(["resource": ["unrelated": [], "paginationModel": NSNull()]])], .invalidResponse),
            ("second page HTTP failure", [try reply(["resource": ["collectionItemList": [valid], "paginationModel": model(index: 20)]]),
                                          try reply(["error": ["code": "InvalidParameter"]], status: 400)], .httpStatus(400))
        ]
        for (name, replies, expected) in examples {
            let wire = Fixture(replies)
            do {
                _ = try await PrimeDeviceLibrary().load(deviceID: deviceID) { try await wire.send($0) }
                throw CheckFailure(message: name + " was accepted")
            } catch let error as PrimeDeviceLibrary.Failure {
                try require(error == expected, name + " classified incorrectly")
            }
            let requests = await wire.requests
            try require(requests.count <= replies.count, name + " sent an extra request")
        }
    }

    private static func noGuessingOrRepeatedPages() async throws {
        let row = movie("same")
        let examples: [(String, [Reply], PrimeDeviceLibrary.Failure)] = [
            ("missing initial continuation", [try reply(["resource": ["collectionItemList": [row]]])], .incompleteResult),
            ("repeated page", [try reply(["resource": ["collectionItemList": [row], "paginationModel": model(index: 20)]]),
                               try reply(["resource": ["collectionItemList": [row], "paginationModel": NSNull()]])], .repeatedPage),
            ("conflicting title", [try reply(["resource": ["collectionItemList": [row], "paginationModel": model(index: 20)]]),
                                   try reply(["resource": ["collectionItemList": [["catalogId": "same", "title": "Different identity metadata", "contentType": "MOVIE"]],
                                                            "paginationModel": NSNull()]])], .conflictingTitles)
        ]
        for (name, replies, expected) in examples {
            let wire = Fixture(replies)
            do {
                _ = try await PrimeDeviceLibrary().load(deviceID: deviceID) { try await wire.send($0) }
                throw CheckFailure(message: name + " was accepted")
            } catch let error as PrimeDeviceLibrary.Failure {
                try require(error == expected, name + " classified incorrectly")
            }
            let requests = await wire.requests
            try require(requests.count == replies.count, name + " request count")
        }
    }

    private static func artworkAndReleaseMetadata() async throws {
        let imageBase = "https://m.media-amazon.com/images/I/"
        var portrait = movie("portrait")
        portrait["imageUrl"] = imageBase + "generic.jpg"
        portrait["titleImageUrls"] = ["POSTER": imageBase + "portrait.jpg", "BOX_ART": imageBase + "box.jpg"]
        portrait["releaseYear"] = 2021
        portrait["publicReleaseDate"] = 1_577_836_800_000
        portrait["runtime"] = ["valueMillis": 7_260_000]
        var wide = movie("wide")
        wide["heroImageUrl"] = imageBase + "hero.jpg"
        wide["publicReleaseDate"] = "-94694400000"
        wide["runtimeSeconds"] = 7_201
        var legacy = movie("legacy")
        legacy["titleImageUrls"] = ["BOX_ART": imageBase + "box.jpg", "WIDE": imageBase + "wide.jpg"]
        legacy["releaseDate"] = 1_577_836_800_000
        var invalid = movie("invalid")
        invalid["imageUrl"] = "https://example.invalid/art.jpg"
        invalid["titleImageUrls"] = ["POSTER": "http://m.media-amazon.com/insecure.jpg", "WIDE": imageBase + "valid-wide.jpg"]
        invalid["publicReleaseDate"] = false
        invalid["releaseDate"] = "not-a-date"
        invalid["runtime"] = ["valueMillis": 0]
        let wire = Fixture([try reply(["resource": [
            "collectionItemList": [portrait, wide, legacy, invalid, movie("no-artwork")],
            "paginationModel": NSNull()
        ]])])
        let catalog = try await PrimeDeviceLibrary().load(deviceID: deviceID) { try await wire.send($0) }
        let titles = Dictionary(uniqueKeysWithValues: catalog.titles.map { ($0.amazonCatalogID!, $0) })
        try require(titles["portrait"]?.publicPosterURL?.lastPathComponent == "portrait.jpg"
                    && titles["portrait"]?.artworkKind == .portrait, "explicit POSTER is preferred over generic artwork")
        try require(titles["portrait"]?.releaseYear == 2021 && titles["portrait"]?.durationMinutes == 121,
                    "explicit release year and nested runtime are retained")
        try require(titles["wide"]?.artworkKind == .landscape && titles["wide"]?.releaseYear == 1967
                    && titles["wide"]?.durationMinutes == 121, "hero role and pre-1970 Unix milliseconds")
        try require(titles["legacy"]?.artworkKind == .unknown && titles["legacy"]?.releaseYear == 2020,
                    "BOX_ART has no assumed aspect ratio; releaseDate fallback is milliseconds")
        try require(titles["invalid"]?.releaseYear == nil && titles["invalid"]?.durationMinutes == nil
                    && titles["invalid"]?.artworkKind == .landscape
                    && titles["invalid"]?.publicPosterURL?.lastPathComponent == "valid-wide.jpg",
                    "invalid optional metadata does not hide a valid later image")
        try require(titles["no-artwork"]?.publicPosterURL == nil && titles["no-artwork"]?.artworkKind == nil,
                    "missing artwork has no fabricated role")
    }

    private static func movie(_ id: String) -> [String: Any] {
        ["catalogId": id, "title": "Synthetic " + id, "contentType": "MOVIE"]
    }

    private static func model(index: Int, token: String = "private-cursor") -> [String: Any] {
        ["apiPath": NSNull(), "paginationType": "widgets", "parameters": [
            "decorationScheme": "synthetic", "pageId": "synthetic", "pageType": "yvl", "serviceToken": token,
            "startIndex": index, "swiftId": "private-swift-\(index)", "widgetScheme": "synthetic"]]
    }

    private struct Reply: Sendable {
        let data: Data
        let status: Int
    }

    private static func reply(_ object: [String: Any], status: Int = 200) throws -> Reply {
        Reply(data: try JSONSerialization.data(withJSONObject: object), status: status)
    }

    private actor Fixture {
        let replies: [Reply]
        private(set) var requests: [URLRequest] = []
        init(_ replies: [Reply]) { self.replies = replies }

        func send(_ request: URLRequest) throws -> PrimeDeviceHTTPResponse {
            guard requests.count < replies.count, let url = request.url else { throw CheckFailure(message: "unexpected HTTP request") }
            let reply = replies[requests.count]
            requests.append(request)
            return PrimeDeviceHTTPResponse(data: reply.data, status: reply.status, url: url)
        }
    }

    private static func query(_ url: URL) -> [String: String] {
        Dictionary(uniqueKeysWithValues: (URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? [])
            .map { ($0.name, $0.value ?? "") })
    }

    private static func require(_ condition: Bool, _ message: String) throws {
        guard condition else { throw CheckFailure(message: message) }
    }
}

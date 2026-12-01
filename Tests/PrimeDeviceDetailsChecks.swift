import Foundation

enum PrimeDeviceDetailsChecks {
    private struct CheckFailure: Error { let message: String }
    private static let deviceID = String(repeating: "a", count: 32)

    static func run() async throws {
        try await movieMetadataAndEnglishRequest()
        try await seasonUsesSelectedSeason()
        try await missingOptionalFieldsAndUnknownAlias()
        try await rejectsContradictoryOrFailedResponses()
        print("PASS 4 native Prime-Detailprüfungen mit synthetischen Antworten")
    }

    private static func movieMetadataAndEnglishRequest() async throws {
        let title = title()
        let wire = try Wire(["resource": [
            "title": "Synthetischer Film", "catalogId": title.amazonCatalogID!,
            "releaseDate": -568_080_000_000, "runtimeSeconds": 6_061,
            "synopsis": " English description. ", "amazonMaturityRating": "12",
            "genres": ["Drama", "Drama", "Drama > Krimi"], "directors": ["Beispiel Regie"],
            "imdbRating": 8.2, "imdbRatingCount": 12_345, "isTrailerAvailable": true
        ]])
        let result = try await PrimeDeviceDetails().load(for: title, deviceID: deviceID) { try await wire.send($0) }
        let requests = await wire.requests
        try require(requests.count == 1, "opening one title must make exactly one detail request")
        let request = requests[0]
        let values = Dictionary(uniqueKeysWithValues: URLComponents(url: request.url!, resolvingAgainstBaseURL: false)!
            .queryItems!.map { ($0.name, $0.value ?? "") })
        try require(request.httpMethod == "GET" && request.url?.host == "atv-ps-eu.amazon.de"
                    && request.url?.path.hasSuffix("android/atf/v3.jstl") == true, "reference detail route")
        try require(values["itemId"] == title.amazonCatalogID && values["deviceID"] == deviceID
                    && values["capabilities"] == "", "exact item and registered device")
        try require(values["osLocale"] == "en_US" && values["uxLocale"] == "en_US"
                    && request.value(forHTTPHeaderField: "Accept-Language") == "en-US,en;q=0.9", "English detail request in DE marketplace")
        try require(request.value(forHTTPHeaderField: "Authorization") == nil, "client owns bearer injection")
        try require(request.url!.absoluteString.contains("%2B"), "opaque item identifier is encoded once")
        try require(result.titleID == title.id && result.releaseYear == 1952 && result.durationMinutes == 102,
                    "old release timestamp and runtime converted")
        try require(result.synopsis == "English description." && result.ageRating == "12", "optional text fields")
        try require(result.isTrailerAvailable == true, "explicit trailer availability")
        try require(result.imdbRating == 8.2 && result.imdbRatingCount == 12_345, "Amazon-supplied IMDb fields")
        try require(result.genres == ["Drama"] && result.directors == ["Beispiel Regie"], "metadata lists normalized")
    }

    private static func seasonUsesSelectedSeason() async throws {
        let title = title(kind: .season)
        let wire = try Wire(["resource": [
            "title": "Synthetische Serie", "catalogId": "different-parent-series",
            "synopsis": "Parent description", "imdbRating": 9,
            "selectedSeason": ["title": "Synthetische Staffel", "catalogId": title.amazonCatalogID!,
                               "synopsis": "Beschreibung dieser Staffel", "runtimeSeconds": 0, "imdbRating": 0,
                               "isTrailerAvailable": false]
        ]])
        let result = try await PrimeDeviceDetails().load(for: title, deviceID: deviceID) { try await wire.send($0) }
        try require(result.titleID == title.id && result.synopsis == "Beschreibung dieser Staffel", "selected season metadata")
        try require(result.imdbRating == nil && result.durationMinutes == nil && result.releaseYear == nil,
                    "absent season values must not borrow parent data")
        try require(result.isTrailerAvailable == false, "explicit lack of season trailer remains distinct from unknown")
    }

    private static func missingOptionalFieldsAndUnknownAlias() async throws {
        let title = title()
        let wire = try Wire(["resource": [
            "title": "Synthetischer Film", "titleId": "new-namespace-alias",
            "releaseDate": true, "runtimeSeconds": "unknown", "imdbRating": 20,
            "imdbRatingCount": -3, "genres": NSNull(), "directors": [false, " "], "isTrailerAvailable": "true"
        ]])
        let result = try await PrimeDeviceDetails().load(for: title, deviceID: deviceID) { try await wire.send($0) }
        try require(result == LibraryTitleDetails(titleID: title.id), "optional missing values stay unknown")
        var missingID = title
        missingID.amazonCatalogID = nil
        do {
            _ = try await PrimeDeviceDetails().load(for: missingID, deviceID: deviceID) { try await wire.send($0) }
            throw CheckFailure(message: "missing catalog ID accepted")
        } catch PrimeDeviceDetails.Failure.invalidSelection {}
        let requests = await wire.requests
        try require(requests.count == 1, "missing ID must not trigger a guessed request")
    }

    private static func rejectsContradictoryOrFailedResponses() async throws {
        let title = title()
        let cases: [([String: Any], Int, PrimeDeviceDetails.Failure)] = [
            (["resource": ["title": "Wrong item", "catalogId": "other-catalog-id"]], 200, .mismatchedTitle),
            (["resource": ["title": "Unavailable"]], 503, .httpStatus(503)),
            (["resource": ["title": "Error", "metadata": ["errorId": "synthetic-error"]]], 200, .serviceError),
            (["unexpected": []], 200, .invalidResponse)
        ]
        for (body, status, expected) in cases {
            let wire = try Wire(body, status: status)
            do {
                _ = try await PrimeDeviceDetails().load(for: title, deviceID: deviceID) { try await wire.send($0) }
                throw CheckFailure(message: "failed response was accepted")
            } catch let error as PrimeDeviceDetails.Failure {
                try require(error == expected, "wrong detail failure classification")
            }
        }
    }

    private static func title(kind: LibraryTitle.Kind = .movie) -> LibraryTitle {
        let itemID = "fixture-detail+id/="
        return LibraryTitle(id: LibraryID("fixture-detail"), kind: kind, title: "Synthetic library title",
            originalTitle: nil, releaseYear: nil, edition: nil, synopsis: nil, durationMinutes: nil,
            poster: nil, providerIDs: nil, parentID: nil, number: nil,
            entitlement: .unknown, playbackAvailability: .unknown, inCustomerLibrary: true,
            amazonCatalogID: itemID, amazonIdentifiers: ["catalogId": itemID])
    }

    private static func require(_ condition: Bool, _ message: String) throws {
        if !condition { throw CheckFailure(message: message) }
    }

    private actor Wire {
        private let data: Data
        private let status: Int
        private(set) var requests: [URLRequest] = []
        init(_ body: [String: Any], status: Int = 200) throws {
            data = try JSONSerialization.data(withJSONObject: body)
            self.status = status
        }
        func send(_ request: URLRequest) throws -> PrimeDeviceHTTPResponse {
            requests.append(request)
            return PrimeDeviceHTTPResponse(data: data, status: status, url: request.url!)
        }
    }
}

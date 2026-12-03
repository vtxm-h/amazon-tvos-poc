import Foundation

enum PrimeDeviceDetailsChecks {
    private struct CheckFailure: Error { let message: String }
    private static let deviceID = String(repeating: "a", count: 32)

    static func run() async throws {
        try await movieMetadataAndEnglishRequest()
        try await seasonUsesSelectedSeason()
        try await missingOptionalFieldsAndUnknownAlias()
        try await rejectsContradictoryOrFailedResponses()
        try await referenceActions()
        try await rentalTrailerAndAmbiguousOffers()
        try await incompleteActionLists()
        try await identityNamespacesAndEditions()
        try await detailTitleGTIForShortLink()
        try await explicitServiceErrorsOverrideOffers()
        print("PASS 10 native Prime-Detailprüfungen mit lokalen Antwort-Fixtures")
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

    // Projections of 01d93d5's detail-atf-v3-movie/season.json, and the measured
    // PURCHASE action in docs/evidence/2026-12-03-native-certificate-result-and-preview.md.
    // Opaque IDs and the example windowStart timestamp are synthetic.
    private static func referenceActions() async throws {
        let path = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("Fixtures/PrimeDetailActions.json")
        let fixtures = try JSONSerialization.jsonObject(with: Data(contentsOf: path)) as? [String: [String: Any]]
        for (key, suffix, entitlement) in [("scriptGodMovie", "subscription", "PRIME_SUBSCRIPTION"),
                                          ("scriptGodFreeEpisode", "free", "FREE"),
                                          ("nativePurchase", "purchase", "PURCHASE")] {
            guard let fixture = fixtures?[key] else { throw CheckFailure(message: "missing detail control") }
            let title = title(kind: key == "scriptGodFreeEpisode" ? .episode : .movie, itemID: "catalog-" + suffix)
            let wire = try Wire(fixture)
            let result = try await PrimeDeviceDetails().load(for: title, deviceID: deviceID) { try await wire.send($0) }
            guard let offers = result.playbackOffers, offers.catalogItemID == title.amazonCatalogID,
                  offers.actions.count == 1, let offer = offers.actions.first else {
                throw CheckFailure(message: "lost reference action")
            }
            try require(offer.material == "Feature" && offer.entitlementType == entitlement, "material and entitlement observation")
            try require(offer.playbackID == "offer-" + suffix && offer.playbackID == offer.offerASIN
                        && offer.videoSourceID == "source-" + suffix && offer.playbackID != title.amazonCatalogID,
                        "catalog, playback, offer and video source IDs retain field provenance")
            try require(offer.consumptionType == "STREAM" && offer.consumable == true && offer.videoQuality == "SD"
                        && offer.playbackResolution == "RES_576P", "observed offer metadata")
            try require(title.entitlement == .unknown && title.playbackAvailability == .unknown, "reported offer grants no license")
            if entitlement == "PURCHASE" {
                try require(offer.windowStart == 1_700_000_000 && offer.windowEnd == nil
                            && offer.rentalClockStarted == nil, "purchase window preserves absence")
            }
        }
    }

    private static func rentalTrailerAndAmbiguousOffers() async throws {
        let title = title()
        let actions: [[String: Any]] = [
            ["videoMaterialType": "Trailer", "playbackId": "trailer-action"],
            ["videoMaterialType": "Feature", "playbackId": "rental-action",
             "userPlaybackMetadata": ["offerAsin": "rental-offer", "consumable": false],
             "userEntitlementMetadata": ["entitlementType": "RENTAL", "isRentalClockStarted": false,
                                         "rentalTermHoursToStart": 720, "rentalTermHoursToPlayback": 48,
                                         "windowEnd": 1_800_000_000]],
            ["videoMaterialType": "Feature", "playbackId": "second-feature",
             "userPlaybackMetadata": ["consumable": 1, "offerAsin": String(repeating: "a", count: 2_049),
                                      "videoQuality": "S\nD"]]
        ]
        let details = try await load(["titleId": title.amazonCatalogID!, "playbackActions": actions], for: title)
        guard let offers = details.playbackOffers?.actions, offers.count == 3 else { throw CheckFailure(message: "lost alternative offer") }
        let rental = offers[1]
        try require(offers.map(\.material) == ["Trailer", "Feature", "Feature"], "preserve all offers without first-choice selection")
        try require(offers[0].offerASIN == nil && offers[0].consumable == nil && offers[0].entitlementType == nil,
                    "trailer receives no fallback from feature")
        try require(rental.playbackID != rental.offerASIN && rental.entitlementType == "RENTAL" && rental.consumable == false
                    && rental.rentalHoursToStart == 720 && rental.rentalHoursToPlay == 48
                    && rental.rentalClockStarted == false && rental.windowEnd == 1_800_000_000, "rental fields stay action-local")
        try require(offers[2].consumable == nil && offers[2].rentalHoursToPlay == nil
                    && offers[2].offerASIN == nil && offers[2].videoQuality == nil, "malformed and missing values stay unknown")
    }

    private static func incompleteActionLists() async throws {
        let title = title()
        for (value, expectedCount): (Any?, Int?) in [(nil, nil), ([], 0), ([[:]], 1),
                                                     ([["videoMaterialType": "Feature"], NSNull()], nil),
                                                     (Array(repeating: [:] as [String: String], count: 101), nil)] {
            var resource: [String: Any] = ["catalogId": title.amazonCatalogID!]
            resource["playbackActions"] = value
            let details = try await load(resource, for: title)
            try require(details.playbackOffers?.actions.count == expectedCount, "incomplete action list treated as complete")
        }
    }

    private static func identityNamespacesAndEditions() async throws {
        let editions = [LibraryTitle.Edition(id: LibraryID("cinema"), name: "Cinema"),
                        LibraryTitle.Edition(id: LibraryID("extended"), name: "Extended")]
        let actions = [["playbackId": "cinema", "videoMaterialType": "Feature"]]
        var offersByEdition: [LibraryID: LibraryPlaybackOffers] = [:]
        for edition in editions {
            var title = title(edition: edition)
            title.amazonIdentifiers?["asin"] = "catalog-ASIN"
            for identifiers: [String: String] in [[:], ["asin": "catalog-ASIN"], ["titleId": "catalog-ASIN"],
                                                  ["titleId": edition.id.rawValue], ["titleId": "cinema"]] {
                var resource: [String: Any] = identifiers
                resource["playbackActions"] = actions
                let result = try await load(resource, for: title)
                try require((result.playbackOffers != nil) == (identifiers["asin"] == "catalog-ASIN"),
                            "bind by matching namespace, never by offer, edition, or title text")
                if let offers = result.playbackOffers { offersByEdition[edition.id] = offers }
            }
            do {
                _ = try await load(["catalogId": title.amazonCatalogID!, "asin": "different", "playbackActions": actions], for: title)
                throw CheckFailure(message: "matching catalog ID masked contradictory ASIN")
            } catch PrimeDeviceDetails.Failure.mismatchedTitle {}
        }
        try require(offersByEdition.count == 2 && offersByEdition[editions[0].id] == offersByEdition[editions[1].id],
                    "the same catalog evidence cannot distinguish the two local editions")
    }

    private static func explicitServiceErrorsOverrideOffers() async throws {
        let selection = title(kind: .season)
        let details: [String: Any] = ["title": "Fixture", "titleId": selection.amazonCatalogID!,
            "playbackActions": [["userEntitlementMetadata": ["entitlementType": "PURCHASE"]]]]
        for location in ["root", "resource", "selectedSeason"] {
            for field in ["error", "errorId"] {
                for rejected in [true, false] {
                    let marker: Any = rejected ? "fixture-error" as Any : NSNull()
                    let flag: [String: Any] = field == "error" ? ["error": marker] : ["metadata": ["errorId": marker]]
                    var resource = details
                    resource["selectedSeason"] = location == "selectedSeason" ? details.merging(flag) { _, rhs in rhs } : details
                    if location == "resource" { resource.merge(flag) { _, rhs in rhs } }
                    var body: [String: Any] = ["resource": resource]
                    if location == "root" { body.merge(flag) { _, rhs in rhs } }
                    let wire = try Wire(body)
                    do {
                        let value = try await PrimeDeviceDetails().load(for: selection, deviceID: deviceID) { try await wire.send($0) }
                        try require(!rejected && value.playbackOffers?.actions.first?.entitlementType == "PURCHASE",
                                    "expected PURCHASE only when the error marker is null")
                    } catch PrimeDeviceDetails.Failure.serviceError {
                        try require(rejected, "null error suppressed a valid offer")
                    }
                }
            }
        }
    }

    private static func detailTitleGTIForShortLink() async throws {
        let link = "B000000001"
        let gti = "amzn1.dv.gti.00000000-0000-0000-0000-000000000001"
        let otherGTI = "amzn1.dv.gti.00000000-0000-0000-0000-000000000002"
        var selected = title(itemID: link)
        selected.amazonIdentifiers = ["linkAction.titleId": link, "id": gti, "asin": link]
        let offer = [["videoMaterialType": "Feature", "userEntitlementMetadata": ["entitlementType": "PURCHASE"]]] as [[String: Any]]
        for echoed in [gti, link] {
            let details = try await load(["titleId": echoed, "playbackActions": offer], for: selected)
            try require(details.playbackOffers?.catalogItemID == link &&
                        details.playbackOffers?.actions.first?.entitlementType == "PURCHASE", "exact catalog pair must bind")
        }
        for fields in [["titleId": otherGTI, "asin": link], ["titleId": gti, "asin": "B000000002"]] {
            do {
                _ = try await load(fields, for: selected)
                throw CheckFailure(message: "a title alias masked a known conflicting identifier")
            } catch PrimeDeviceDetails.Failure.mismatchedTitle {}
        }
        selected.amazonIdentifiers?["id"] = nil
        let unknown = try await load(["titleId": gti, "playbackActions": offer], for: selected)
        try require(unknown.playbackOffers == nil, "GTI syntax alone cannot bind an action")
    }

    private static func load(_ fields: [String: Any], for title: LibraryTitle) async throws -> LibraryTitleDetails {
        var resource = fields
        resource["title"] = title.title
        let wire = try Wire(["resource": resource])
        return try await PrimeDeviceDetails().load(for: title, deviceID: deviceID) { try await wire.send($0) }
    }

    private static func title(kind: LibraryTitle.Kind = .movie, itemID: String = "fixture-detail+id/=",
                              edition: LibraryTitle.Edition? = nil) -> LibraryTitle {
        return LibraryTitle(id: edition?.id ?? LibraryID("fixture-detail"), kind: kind, title: "Synthetic library title",
            originalTitle: nil, releaseYear: nil, edition: edition, synopsis: nil, durationMinutes: nil,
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

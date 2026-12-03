import Foundation
import CoreFoundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Metadata-only port of ScriptGod's getDetailInfo/parseDetailInfo path.
/// The caller supplies the registered session and owns token renewal.
struct PrimeDeviceDetails: Sendable {
    enum Failure: Error, Equatable, Sendable {
        case invalidSelection, invalidResponse, mismatchedTitle, serviceError
        case httpStatus(Int)
    }

    private static let endpoint = URL(string:
        "https://atv-ps-eu.amazon.de/cdp/mobile/getDataByTransform/v1/android/atf/v3.jstl")!

    func load(
        for title: LibraryTitle,
        deviceID: String,
        send: @Sendable (URLRequest) async throws -> PrimeDeviceHTTPResponse
    ) async throws -> LibraryTitleDetails {
        try Task.checkCancellation()
        guard let itemID = title.amazonCatalogID, !itemID.isEmpty, itemID.utf8.count <= 2_048,
              !itemID.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }),
              deviceID.utf8.count == 32,
              deviceID.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) })
        else { throw Failure.invalidSelection }
        let parameters = [
            "deviceTypeID": PrimeDeviceProfile.deviceType, "deviceID": deviceID,
            "firmware": "fmw:22-app:3.0.351.3955", "softwareVersion": "351", "priorityLevel": "2",
            "format": "json", "featureScheme": "mobile-android-features-v13-hdr", "version": "1",
            "screenWidth": "sw1600dp", "osLocale": "en_US", "uxLocale": "en_US", "supportsPKMZ": "false",
            "isLiveEventsV2OverrideEnabled": "true", "swiftPriorityLevel": "critical", "supportsCategories": "true",
            "itemId": itemID, "capabilities": ""
        ]
        var components = URLComponents(url: Self.endpoint, resolvingAgainstBaseURL: false)!
        components.percentEncodedQuery = String(data: PrimeDeviceProfile.formBody(parameters), encoding: .utf8)
        guard let url = components.url else { throw Failure.invalidSelection }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        for (key, value) in PrimeDeviceProfile.baseHeaders { request.setValue(value, forHTTPHeaderField: key) }
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("en-US,en;q=0.9", forHTTPHeaderField: "Accept-Language")
        let response = try await send(request)
        try Task.checkCancellation()
        _ = try PrimeDeviceProfile.checkedURL(response.url, hosts: ["atv-ps-eu.amazon.de"])
        guard response.url.path == Self.endpoint.path else { throw Failure.invalidResponse }
        guard (200..<300).contains(response.status) else { throw Failure.httpStatus(response.status) }
        guard response.data.count <= 4 * 1_024 * 1_024,
              let root = (try? JSONSerialization.jsonObject(with: response.data)) as? [String: Any]
        else { throw Failure.invalidResponse }
        let resource = root["resource"] as? [String: Any]
        let season = resource?["selectedSeason"] as? [String: Any]
        for node in [root, resource, season].compactMap({ $0 }) {
            let metadata = node["metadata"] as? [String: Any]
            if [node["error"], metadata?["errorId"]].compactMap({ $0 }).contains(where: { !($0 is NSNull) }) {
                throw Failure.serviceError
            }
        }
        guard let resource else { throw Failure.invalidResponse }
        let data = title.kind == .season ? (season ?? resource) : resource
        guard Self.text(data["title"]) != nil else { throw Failure.invalidResponse }
        let matched = try Self.matchesTitle(data, title: title, requested: itemID)

        var result = LibraryTitleDetails(titleID: title.id)
        if matched, let actions = data["playbackActions"] as? [[String: Any]], actions.count <= 100 {
            result.playbackOffers = LibraryPlaybackOffers(catalogItemID: itemID, actions: actions.map(Self.offer))
        }
        result.synopsis = Self.text(data["synopsis"])
        result.releaseYear = Self.releaseYear(data["releaseDate"])
        if let seconds = Self.integer(data["runtimeSeconds"], range: 1...600_000) {
            result.durationMinutes = (seconds + 59) / 60
        }
        result.ageRating = Self.text(data["amazonMaturityRating"])
        result.genres = Self.strings(data["genres"]).filter { !$0.contains(">") }
        result.directors = Self.strings(data["directors"])
        if let rating = Self.number(data["imdbRating"]), rating > 0, rating <= 10 { result.imdbRating = rating }
        result.imdbRatingCount = Self.integer(data["imdbRatingCount"], range: 0...1_000_000_000)
        result.isTrailerAvailable = Self.boolean(data["isTrailerAvailable"])
        return result
    }

    private static func matchesTitle(_ data: [String: Any], title: LibraryTitle, requested: String) throws -> Bool {
        let fields = ["catalogId", "compactGti", "titleId", "id", "asin"]
        let returned = fields.reduce(into: [String: String]()) { values, key in
            if let value = text(data[key]) { values[key] = value }
        }
        let identity = title.detailIdentity
        var known = identity.identifiers
        known["titleId"] = identity.knownTitleID(for: returned["titleId"])
        if returned.contains(where: { key, value in known[key].map { $0 != value } ?? false }) {
            throw Failure.mismatchedTitle
        }
        if returned.contains(where: { key, value in known[key] == value }) { return true }
        // The mobile detail transform commonly echoes the requested itemId as
        // titleId. An equal value in an offer, parent or local edition is not that echo.
        return returned["titleId"] == requested || returned["catalogId"] == requested
    }

    private static func offer(_ action: [String: Any]) -> LibraryPlaybackOffer {
        let playback = action["userPlaybackMetadata"] as? [String: Any] ?? [:]
        let entitlement = action["userEntitlementMetadata"] as? [String: Any] ?? [:]
        return LibraryPlaybackOffer(
            material: field(action["videoMaterialType"]), playbackID: field(action["playbackId"], maxBytes: 2_048),
            offerASIN: field(playback["offerAsin"], maxBytes: 2_048), videoSourceID: field(playback["videoSourceId"], maxBytes: 2_048),
            entitlementType: field(entitlement["entitlementType"]), consumptionType: field(playback["consumptionType"]),
            consumable: boolean(playback["consumable"]), videoQuality: field(playback["videoQuality"]),
            playbackResolution: field(playback["playbackResolution"]),
            rentalClockStarted: boolean(entitlement["isRentalClockStarted"]),
            rentalHoursToStart: nonnegativeHours(entitlement["rentalTermHoursToStart"]),
            rentalHoursToPlay: nonnegativeHours(entitlement["rentalTermHoursToPlayback"]),
            windowStart: wholeNumber(entitlement["windowStart"]), windowEnd: wholeNumber(entitlement["windowEnd"])
        )
    }

    private static func boolean(_ value: Any?) -> Bool? {
        guard let value = value as? NSNumber, CFGetTypeID(value) == CFBooleanGetTypeID() else { return nil }
        return value.boolValue
    }

    private static func field(_ value: Any?, maxBytes: Int = 128) -> String? {
        guard let value = value as? String, !value.isEmpty, value.utf8.count <= maxBytes,
              value == value.trimmingCharacters(in: .whitespacesAndNewlines),
              !value.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else { return nil }
        return value
    }

    private static func nonnegativeHours(_ value: Any?) -> Int? {
        guard let value = wholeNumber(value), value >= 0 else { return nil }
        return Int(exactly: value)
    }

    private static func wholeNumber(_ value: Any?) -> Int64? {
        guard let value = value as? NSNumber, CFGetTypeID(value) != CFBooleanGetTypeID() else { return nil }
        return Int64(value.stringValue)
    }

    private static func releaseYear(_ value: Any?) -> Int? {
        guard let milliseconds = number(value), milliseconds != 0,
              (-5_364_662_400_000...7_289_654_400_000).contains(milliseconds) else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let year = calendar.component(.year, from: Date(timeIntervalSince1970: milliseconds / 1_000))
        return (1800...2200).contains(year) ? year : nil
    }

    private static func text(_ value: Any?) -> String? {
        guard let value = value as? String else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func number(_ value: Any?) -> Double? {
        let result: Double?
        if let value = value as? NSNumber, CFGetTypeID(value) != CFBooleanGetTypeID() {
            result = value.doubleValue
        } else if let value = text(value) { result = Double(value) }
        else { result = nil }
        return result.flatMap { $0.isFinite ? $0 : nil }
    }

    private static func integer(_ value: Any?, range: ClosedRange<Int>) -> Int? {
        guard let value = number(value), value.rounded(.towardZero) == value,
              Double(range.lowerBound) <= value, value <= Double(range.upperBound) else { return nil }
        return Int(value)
    }

    private static func strings(_ value: Any?) -> [String] {
        var seen = Set<String>()
        return (value as? [Any] ?? []).compactMap(text).filter { seen.insert($0).inserted }
    }
}

import Foundation
import CoreFoundation
import CryptoKit

/// Native port of the library traversal measured by the local device-login
/// experiment. Authentication and refresh belong to the caller's send closure.
struct PrimeDeviceLibrary: Sendable {
    enum Failure: Error, Equatable, Sendable {
        case invalidDeviceID, invalidResponse, serviceError, invalidPagination
        case unexpectedDestination, repeatedPage, incompleteResult, unparsedTitles
        case conflictingTitles, unsupportedContent
        case httpStatus(Int)
    }

    private static let host = "atv-ps-eu.amazon.de"
    private static let origin = "https://atv-ps-eu.amazon.de"
    private static let mobilePrefix = "/cdp/mobile/getDataByTransform/v1/"
    private static let prefixes = [mobilePrefix, "/cdp/switchblade/android/getDataByJvmTransform/v1/"]
    private static let initialPath = mobilePrefix + "dv-android/library/libraryInitial/v2.js"
    private static let source = LibrarySource(kind: .amazonService, id: LibraryID("amazon-DE"))
    private let maxPages: Int

    init(maxPages: Int = 100) { self.maxPages = maxPages }

    func load(
        deviceID: String,
        send: @escaping @Sendable (URLRequest) async throws -> PrimeDeviceHTTPResponse
    ) async throws -> LibraryCatalog {
        guard Self.matches(deviceID, "[a-f0-9]{32}") else { throw Failure.invalidDeviceID }
        guard maxPages > 0 else { throw Failure.incompleteResult }
        var continuation: Continuation?
        var currentIndex = 0
        var entries: [String: Entry] = [:]
        var order: [String] = []
        var seenPages: Set<String> = []
        var seenContinuations: Set<String> = []
        var previousSources: Set<String> = []

        for _ in 0..<maxPages {
            try Task.checkCancellation()
            let request = try Self.request(deviceID: deviceID, continuation: continuation)
            let response = try await send(request)
            try Task.checkCancellation()
            try Self.validateDestination(response.url)
            guard (200..<300).contains(response.status) else { throw Failure.httpStatus(response.status) }
            guard response.data.count <= 4 * 1_024 * 1_024,
                  let document = (try? JSONSerialization.jsonObject(with: response.data)) as? [String: Any]
            else { throw Failure.invalidResponse }
            for node in [document, document["resource"] as? [String: Any] ?? [:]] {
                if let metadata = node["metadata"] as? [String: Any], metadata["errorId"] != nil {
                    throw Failure.serviceError
                }
            }
            let page = try Self.parsePage(document)
            let next = try Self.nextPage(document, currentIndex: currentIndex,
                                         pageType: continuation?.pageType ?? "library", currentURL: response.url)
            guard page.unparsed == 0 else { throw Failure.unparsedTitles }
            for entry in page.entries {
                if let previous = entries[entry.id] {
                    entries[entry.id] = try previous.merging(entry)
                } else {
                    entries[entry.id] = entry
                    order.append(entry.id)
                }
            }
            if page.explicitEmpty {
                if case .next = next { throw Failure.invalidPagination }
                return try Self.catalog(order.compactMap { entries[$0] })
            }
            let previousSourceEmpty = !previousSources.isEmpty && page.lists.contains {
                previousSources.contains($0.path) && $0.rawCount == 0
            } && !page.lists.contains { !$0.widget && $0.rawCount > 0 }
            let empty = page.entries.isEmpty && (page.recognizedEmpty || previousSourceEmpty)
            guard !page.entries.isEmpty || empty else { throw Failure.invalidResponse }
            if !page.entries.isEmpty {
                let signature = Self.digest(Set(page.entries.map(\.id)).sorted().joined(separator: "\u{0}"))
                guard seenPages.insert(signature).inserted else { throw Failure.repeatedPage }
            }
            switch next {
            case .end:
                return try Self.catalog(order.compactMap { entries[$0] })
            case .absent:
                guard continuation != nil || empty else { throw Failure.incompleteResult }
                return try Self.catalog(order.compactMap { entries[$0] })
            case let .next(value):
                let signature = Self.digest((value.path ?? "") + "\u{0}" + value.pageType + "\u{0}" + Self.query(value.parameters))
                guard seenContinuations.insert(signature).inserted else { throw Failure.invalidPagination }
                continuation = value
                currentIndex = value.index
                previousSources = page.primaryPaths
            }
        }
        throw Failure.incompleteResult
    }

    private struct Continuation {
        let parameters: [String: String]
        let index: Int
        let path: String?
        let pageType: String
    }

    private enum NextPage { case absent, end, next(Continuation) }

    private static func request(deviceID: String, continuation: Continuation?) throws -> URLRequest {
        var parameters = [
            "deviceTypeID": "A43PXU4ZN2AL1", "deviceID": deviceID,
            "firmware": "fmw:22-app:3.0.351.3955", "softwareVersion": "351", "priorityLevel": "2",
            "format": "json", "featureScheme": "mobile-android-features-v13-hdr", "version": "1",
            "screenWidth": "sw1600dp", "osLocale": "de_DE", "uxLocale": "de_DE", "supportsPKMZ": "false",
            "isLiveEventsV2OverrideEnabled": "true", "swiftPriorityLevel": "critical", "supportsCategories": "true"
        ]
        var path = initialPath
        if let continuation {
            for (key, value) in continuation.parameters {
                if let fixed = parameters[key], fixed != value { throw Failure.invalidPagination }
                parameters[key] = value
            }
            path = continuation.path ?? (continuation.pageType == "browse"
                ? mobilePrefix + "dv-android/browse/v2/browseNext.js"
                : mobilePrefix + "dv-android/library/libraryNext/v2.js")
        }
        guard let url = URL(string: origin + path + "?" + query(parameters)) else { throw Failure.invalidPagination }
        try validateDestination(url)
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        request.httpMethod = "GET"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("utf-8", forHTTPHeaderField: "Accept-Charset")
        request.setValue("de-DE,de;q=0.9", forHTTPHeaderField: "Accept-Language")
        request.setValue("com.amazon.avod.thirdpartyclient", forHTTPHeaderField: "X-Requested-With")
        request.setValue("Dalvik/2.1.0 (Linux; U; Android 11; SHIELD Android TV RQ1A.210105.003)", forHTTPHeaderField: "User-Agent")
        return request
    }

    private static func nextPage(_ document: [String: Any], currentIndex: Int, pageType: String, currentURL: URL) throws -> NextPage {
        let root = document["resource"] as? [String: Any] ?? document
        var candidates: [[String: Any]] = []
        if let first = (root["titles"] as? [Any])?.first as? [String: Any] { candidates.append(first) }
        candidates.append(root)
        if document["resource"] is [String: Any] { candidates.append(document) }
        var models = candidates.compactMap { $0["paginationModel"] }
        if models.isEmpty {
            models = (root["collections"] as? [[String: Any]] ?? []).compactMap { $0["paginationModel"] }
            guard models.count <= 1 else { throw Failure.invalidPagination }
        }
        guard let rawModel = models.first else { return .absent }
        if rawModel is NSNull { return .end }
        guard let model = rawModel as? [String: Any] else { throw Failure.invalidPagination }
        if model.isEmpty { return .end }
        let rawParameters = findParameters(model)
        guard rawParameters == nil || rawParameters is [String: Any] else { throw Failure.invalidPagination }
        var parameters: [String: String] = [:]
        for (key, raw) in rawParameters as? [String: Any] ?? [:] {
            guard matches(key, "[A-Za-z_][A-Za-z0-9_.-]{0,63}"), let value = scalar(raw) else { throw Failure.invalidPagination }
            parameters[key] = value
        }
        var path: String?
        if let apiPath = model["apiPath"] as? String, !apiPath.isEmpty {
            let resolved = try resolve(apiPath, currentURL: currentURL, parameters: parameters)
            path = resolved.0
            parameters = resolved.1
        }
        if parameters["startIndex"] == nil {
            guard let index = scalar(model["startIndex"]), let id = model["id"] as? String, !id.isEmpty else {
                throw Failure.invalidPagination
            }
            parameters["startIndex"] = index
            parameters["swiftId"] = id
        }
        guard let rawIndex = parameters["startIndex"], matches(rawIndex, "[0-9]{1,12}"),
              let index = Int(rawIndex), index > currentIndex else { throw Failure.invalidPagination }
        parameters["pageSize"] = "20"
        return .next(Continuation(parameters: parameters, index: index, path: path,
                                  pageType: parameters["pageType"] ?? pageType))
    }

    private static func findParameters(_ value: Any, depth: Int = 0) -> Any? {
        guard depth < 16 else { return nil }
        if let object = value as? [String: Any] {
            if let direct = object["parameters"] { return direct }
            // pageContext is the known wrapper. Search other nested wrappers too.
            let keys = object.keys.sorted { ($0 == "pageContext" ? 0 : 1, $0) < ($1 == "pageContext" ? 0 : 1, $1) }
            for key in keys {
                if let child = object[key], let found = findParameters(child, depth: depth + 1), !empty(found) { return found }
            }
        } else if let values = value as? [Any] {
            for child in values {
                if let found = findParameters(child, depth: depth + 1), !empty(found) { return found }
            }
        }
        return nil
    }

    private static func empty(_ value: Any) -> Bool {
        if value is NSNull { return true }
        if let object = value as? [String: Any] { return object.isEmpty }
        if let array = value as? [Any] { return array.isEmpty }
        if let string = value as? String { return string.isEmpty }
        return false
    }

    private static func resolve(_ raw: String, currentURL: URL, parameters: [String: String]) throws -> (String, [String: String]) {
        guard !raw.unicodeScalars.contains(where: { $0.value < 33 }) else { throw Failure.invalidPagination }
        var relative = raw
        if relative.hasPrefix("cdp/") { relative = "/" + relative }
        if relative.hasPrefix("dv-android/") || relative.hasPrefix("android/") {
            guard let prefix = prefixes.first(where: { currentURL.path.hasPrefix($0) }) else { throw Failure.invalidPagination }
            relative = prefix + relative
        }
        guard !matches(relative, "[A-Za-z][A-Za-z0-9_-]*") else { throw Failure.invalidPagination }
        guard let url = URL(string: relative, relativeTo: currentURL)?.absoluteURL,
              let parts = URLComponents(url: url, resolvingAgainstBaseURL: true) else { throw Failure.invalidPagination }
        try validateDestination(url)
        var merged: [String: String] = [:]
        for item in (parts.percentEncodedQuery ?? "").split(separator: "&", omittingEmptySubsequences: true) {
            let pair = item.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard let key = String(pair[0]).replacingOccurrences(of: "+", with: " ").removingPercentEncoding,
                  let value = (pair.count == 2 ? String(pair[1]) : "").replacingOccurrences(of: "+", with: " ").removingPercentEncoding,
                  matches(key, "[A-Za-z_][A-Za-z0-9_.-]{0,63}") else { throw Failure.invalidPagination }
            if let previous = merged[key], previous != value { throw Failure.invalidPagination }
            merged[key] = value
        }
        for (key, value) in parameters {
            if let previous = merged[key], previous != value { throw Failure.invalidPagination }
            merged[key] = value
        }
        return (parts.percentEncodedPath, merged)
    }

    private static func validateDestination(_ url: URL) throws {
        guard url.scheme == "https", url.host?.lowercased() == host, url.user == nil, url.password == nil,
              url.port == nil || url.port == 443, url.fragment == nil,
              prefixes.contains(where: { url.path.hasPrefix($0) }), !url.path.contains("\\"),
              !url.path.split(separator: "/").contains(where: { $0 == "." || $0 == ".." }) else {
            throw Failure.unexpectedDestination
        }
    }

    private static func query(_ parameters: [String: String]) -> String {
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        return parameters.keys.sorted().map { key in
            (key.addingPercentEncoding(withAllowedCharacters: allowed) ?? "") + "="
                + (parameters[key]!.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")
        }.joined(separator: "&")
    }

    private struct Entry {
        let id: String
        let title: String
        let kind: LibraryTitle.Kind
        var identifiers: [String: String]
        var relationships: [String: String]
        var originalTitle: String?
        var year: Int?
        var synopsis: String?
        var minutes: Int?
        var poster: URL?
        var artworkKind: LibraryTitle.ArtworkKind
        var artworkSource: String?
        var number: Int?

        func merging(_ other: Entry) throws -> Entry {
            guard id == other.id, title == other.title, kind == other.kind,
                  number == nil || other.number == nil || number == other.number else { throw Failure.conflictingTitles }
            var result = self
            for (key, value) in other.identifiers {
                if let previous = identifiers[key], previous != value { throw Failure.conflictingTitles }
                result.identifiers[key] = value
            }
            for (key, value) in other.relationships {
                if let previous = relationships[key], previous != value { throw Failure.conflictingTitles }
                result.relationships[key] = value
            }
            result.originalTitle = originalTitle ?? other.originalTitle
            result.year = year ?? other.year
            result.synopsis = synopsis ?? other.synopsis
            result.minutes = minutes ?? other.minutes
            if poster == nil || (artworkKind != .portrait && other.artworkKind == .portrait) {
                result.poster = other.poster
                result.artworkKind = other.artworkKind
                result.artworkSource = other.artworkSource
            }
            result.number = number ?? other.number
            return result
        }
    }

    private struct ListInfo {
        let path: String
        let family: Int
        let widget: Bool
        let rawCount: Int
        let parsedCount: Int
    }

    private struct Page {
        let entries: [Entry]
        let lists: [ListInfo]
        let primaryPaths: Set<String>
        let unparsed: Int
        let explicitEmpty: Bool
        let recognizedEmpty: Bool
    }

    private static func parsePage(_ document: [String: Any]) throws -> Page {
        let root = document["resource"] as? [String: Any] ?? document
        var arrays: [(path: String, family: Int, widget: Bool, rows: [Any])] = []
        func collect(_ node: [String: Any], path: String, nested: Bool = false) {
            let extra = nested ? 10 : 0
            if let titles = node["titles"] as? [Any] {
                var direct: [Any] = []
                for (index, value) in titles.enumerated() {
                    if let group = value as? [String: Any], let rows = group["collectionItemList"] as? [Any] {
                        arrays.append((path + ".titles[\(index)].collectionItemList", extra, false, rows))
                    } else { direct.append(value) }
                }
                if !direct.isEmpty || titles.isEmpty { arrays.append((path + ".titles", extra, false, direct)) }
            }
            if let rows = node["collectionItemList"] as? [Any] { arrays.append((path + ".collectionItemList", extra + 1, false, rows)) }
            for (index, value) in (node["collections"] as? [Any] ?? []).enumerated() {
                if let collection = value as? [String: Any], let rows = collection["collectionItemList"] as? [Any] {
                    arrays.append((path + ".collections[\(index)].collectionItemList", extra + 2, false, rows))
                }
            }
            if let rows = node["dataWidgetModels"] as? [Any] { arrays.append((path + ".dataWidgetModels", extra + 3, true, rows)) }
            for key in ["seasons", "episodes"] {
                if let rows = node[key] as? [Any] { arrays.append((path + "." + key, extra + 4, false, rows)) }
            }
        }
        collect(root, path: "resource")
        for key in ["selectedSeason", "show"] {
            if let node = root[key] as? [String: Any] { collect(node, path: "resource." + key, nested: true) }
        }
        var entries: [Entry] = []
        var lists: [ListInfo] = []
        var marker = false
        for array in arrays {
            var parsed = 0
            for raw in array.rows {
                guard let object = raw as? [String: Any] else { continue }
                let model = object["model"] as? [String: Any] ?? object
                if text(model["textType"]) == "EMPTY_CUSTOMER_LIST" { marker = true }
                if let entry = try parseEntry(model) { entries.append(entry); parsed += 1 }
            }
            lists.append(ListInfo(path: array.path, family: array.family, widget: array.widget,
                                  rawCount: array.rows.count, parsedCount: parsed))
        }
        let content = lists.filter { !$0.widget }
        if marker && (!entries.isEmpty || content.contains(where: { $0.rawCount > 0 })) { throw Failure.invalidResponse }
        let primary = lists.filter { $0.parsedCount > 0 }.map(\.family).min()
        let sources = lists.filter { list in primary.map { list.family == $0 } ?? false }
        return Page(entries: entries, lists: lists, primaryPaths: Set(sources.map(\.path)),
                    unparsed: sources.reduce(0) { $0 + $1.rawCount - $1.parsedCount }, explicitEmpty: marker,
                    recognizedEmpty: !content.isEmpty && content.allSatisfy { $0.rawCount == 0 })
    }

    private static func parseEntry(_ model: [String: Any]) throws -> Entry? {
        guard let title = text(model["title"]) else { return nil }
        let link = model["linkAction"] as? [String: Any] ?? [:]
        let fields = ["catalogId", "compactGti", "titleId", "linkAction.titleId", "id", "asin"]
        var identifiers: [String: String] = [:]
        for key in fields {
            let value = key == "linkAction.titleId" ? link["titleId"] : model[key]
            if let id = text(value), validID(id) { identifiers[key] = id }
        }
        guard let id = fields.compactMap({ identifiers[$0] }).first else { return nil }
        let seasonNumber = integer(model["seasonNumber"] ?? model["number"], range: 0...9_999)
        let episodeNumber = integer(model["episodeNumber"], range: 0...9_999)
        let kind: LibraryTitle.Kind
        switch text(model["contentType"])?.lowercased() {
        case "movie", "feature": kind = .movie
        case "season", "tvseason": kind = .season
        case "series", "show", "tvseries": kind = .series
        case "episode", "tvepisode": kind = .episode
        case nil where episodeNumber != nil: kind = .episode
        case nil where seasonNumber != nil: kind = .season
        default: throw Failure.unsupportedContent
        }
        var relationships: [String: String] = [:]
        for key in ["showId", "seriesId", "showTitleId", "seasonId", "seasonTitleId"] {
            if let id = text(model[key]), validID(id) { relationships[key] = id }
        }
        if let id = text(link["seriesTitleId"]), validID(id) { relationships["linkAction.seriesTitleId"] = id }
        if let show = model["show"] as? [String: Any], let id = text(show["titleId"]), validID(id) { relationships["show.titleId"] = id }
        var minutes = integer(model["durationMinutes"], range: 1...10_000)
        if minutes == nil, let seconds = integer(model["runtimeSeconds"], range: 1...600_000) { minutes = (seconds + 59) / 60 }
        if minutes == nil, let milliseconds = integer(model["runtimeMillis"], range: 1...600_000_000) { minutes = (milliseconds + 59_999) / 60_000 }
        if minutes == nil, let runtime = model["runtime"] as? [String: Any],
           let milliseconds = integer(runtime["valueMillis"], range: 1...600_000_000) {
            minutes = (milliseconds + 59_999) / 60_000
        }
        let artwork = poster(model)
        return Entry(id: id, title: title, kind: kind, identifiers: identifiers, relationships: relationships,
                     originalTitle: text(model["originalTitle"]), year: releaseYear(model),
                     synopsis: text(model["synopsis"]) ?? text(model["plot"]), minutes: minutes, poster: artwork?.url,
                     artworkKind: artwork?.kind ?? .unknown, artworkSource: artwork?.source,
                     number: kind == .season ? seasonNumber : kind == .episode ? episodeNumber : nil)
    }

    private static func releaseYear(_ model: [String: Any]) -> Int? {
        if let year = integer(model["releaseYear"], range: 1800...2200) { return year }
        // The Android references supply these two dates as Unix milliseconds.
        // Preserve negative timestamps for films released before 1970.
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        for field in ["publicReleaseDate", "releaseDate"] {
            guard let raw = text(model[field]), let milliseconds = Double(raw),
                  milliseconds.isFinite, milliseconds != 0,
                  (-5_364_662_400_000.0...7_289_654_400_000.0).contains(milliseconds) else { continue }
            let year = calendar.component(.year, from: Date(timeIntervalSince1970: milliseconds / 1_000))
            if (1800...2200).contains(year) { return year }
        }
        return nil
    }

    private static func catalog(_ entries: [Entry]) throws -> LibraryCatalog {
        var aliases: [String: Set<LibraryID>] = [:]
        let byID = Dictionary(uniqueKeysWithValues: entries.map { (localID($0.id), $0) })
        for entry in entries {
            for alias in entry.identifiers.values { aliases[alias, default: []].insert(localID(entry.id)) }
        }
        let titles = entries.map { entry -> LibraryTitle in
            let parentKeys = entry.kind == .season
                ? ["showId", "seriesId", "showTitleId", "show.titleId", "linkAction.seriesTitleId"]
                : entry.kind == .episode ? ["seasonId", "seasonTitleId"] : []
            let wantedKind: LibraryTitle.Kind = entry.kind == .season ? .series : .season
            let parent = parentKeys.compactMap { entry.relationships[$0] }.compactMap { raw -> LibraryID? in
                guard let matches = aliases[raw], matches.count == 1, let id = matches.first,
                      byID[id]?.kind == wantedKind else { return nil }
                return id
            }.first
            // A linked season without a supplied number remains a standalone
            // card; its source relationship is retained in amazonIdentifiers.
            let linkedParent = entry.kind == .season && entry.number == nil ? nil : parent
            let providers = Set(entry.identifiers.values.compactMap { value -> LibraryProviderID? in
                let namespace: LibraryProviderID.Namespace
                if matches(value, "[A-Z0-9]{10}") { namespace = .asin }
                else if value.hasPrefix("amzn1.dv.gti."), LibraryID.isIdentifier(value) { namespace = .gti }
                else { return nil }
                return LibraryProviderID(namespace: namespace, value: value, marketplace: "DE")
            }).sorted { ($0.namespace.rawValue, $0.value) < ($1.namespace.rawValue, $1.value) }
            var title = LibraryTitle(
                id: localID(entry.id), kind: entry.kind, title: entry.title, originalTitle: entry.originalTitle,
                releaseYear: entry.year, edition: nil, synopsis: entry.synopsis, durationMinutes: entry.minutes,
                poster: nil, providerIDs: providers, parentID: linkedParent, number: entry.number,
                entitlement: .unknown, playbackAvailability: .unknown, publicPosterURL: entry.poster,
                inCustomerLibrary: true, amazonCatalogID: entry.id,
                amazonIdentifiers: entry.identifiers.merging(entry.relationships) { first, _ in first }
            )
            title.artworkKind = entry.poster == nil ? nil : entry.artworkKind
            return title
        }
        let catalog = try LibraryCatalog(source: source, titles: titles, acquisitions: [])
        // Counts and fixed field names describe source coverage without exposing titles or image URLs.
        let imageSources = Dictionary(grouping: entries, by: { $0.artworkSource ?? "none" })
            .mapValues(\.count).sorted { $0.key < $1.key }
            .map { "\($0.key):\($0.value)" }.joined(separator: ",")
        let years = entries.filter { $0.year != nil }.count
        let durations = entries.filter { $0.minutes != nil }.count
        print("prime_library operation=metadata_summary titles=\(entries.count) years=\(years) durations=\(durations) artwork_sources=\(imageSources)")
        return catalog
    }

    private struct Artwork {
        let url: URL
        let kind: LibraryTitle.ArtworkKind
        let source: String
    }

    private static func poster(_ model: [String: Any]) -> Artwork? {
        let image = model["image"] as? [String: Any] ?? [:]
        let urls = model["titleImageUrls"] as? [String: Any] ?? [:]
        // POSTER is the explicit portrait role in the reference. Generic BOX_ART,
        // COVER and LEGACY fields do not establish an aspect ratio by themselves.
        let candidates: [(String, Any?, LibraryTitle.ArtworkKind)] = [
            ("POSTER", urls["POSTER"], .portrait),
            ("image.url", image["url"], .unknown), ("imageUrl", model["imageUrl"], .unknown),
            ("BOX_ART", urls["BOX_ART"], .unknown), ("COVER", urls["COVER"], .unknown),
            ("LEGACY", urls["LEGACY"], .unknown), ("LEGACY_PRIME", urls["LEGACY_PRIME"], .unknown),
            ("WIDE", urls["WIDE"], .landscape), ("WIDE_PRIME", urls["WIDE_PRIME"], .landscape),
            ("heroImageUrl", model["heroImageUrl"], .landscape),
            ("titleImageUrl", model["titleImageUrl"], .unknown), ("imagePack", model["imagePack"], .unknown)
        ]
        for (source, raw, kind) in candidates {
            guard let raw = text(raw), let url = URL(string: raw) else { continue }
            guard url.scheme == "https", let host = url.host?.lowercased(),
                  host == "media-amazon.com" || host.hasSuffix(".media-amazon.com"),
                  url.user == nil, url.password == nil, url.port == nil, url.query == nil,
                  url.fragment == nil, url.path.count > 1 else { continue }
            return Artwork(url: url, kind: kind, source: source)
        }
        return nil
    }

    private static func scalar(_ value: Any?) -> String? {
        if let string = value as? String { return string }
        if let number = value as? NSNumber {
            if CFGetTypeID(number) == CFBooleanGetTypeID() { return number.boolValue ? "true" : "false" }
            return number.stringValue
        }
        return nil
    }

    private static func text(_ value: Any?) -> String? {
        if let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() { return nil }
        guard let value = scalar(value)?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return nil }
        return value
    }

    private static func integer(_ value: Any?, range: ClosedRange<Int>) -> Int? {
        guard let raw = scalar(value), let number = Int(raw), range.contains(number) else { return nil }
        return number
    }

    private static func validID(_ value: String) -> Bool {
        (1...2_048).contains(value.utf8.count) && !value.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) }
    }

    private static func matches(_ value: String, _ pattern: String) -> Bool {
        value.range(of: "\\A(?:" + pattern + ")\\z", options: .regularExpression) != nil
    }

    private static func digest(_ value: String) -> String {
        SHA256.hash(data: Data(value.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    private static func localID(_ raw: String) -> LibraryID { LibraryID("amazon-de-" + digest(raw)) }
}

# ScriptGod implementation reference

Date: 2026-11-30
Project: amazon-tvos-poc
Status: technical reference, not a new feasibility gate

## Purpose

Build the native tvOS Amazon purchase-library and Prime catalog integration using the existing ScriptGod implementation as the primary technical reference. Preserve the existing SwiftUI interface, library model, favorites and native player. Prioritize real service responses over additional synthetic tests, research reports or speculative blockers.

Upstream: https://github.com/ScriptGod1337/amazon-vod-fireos
Previously recorded reference revision: 01d93d5d63a8795814a77299890abb601b7c131a. The source files supplied on 2026-11-30 were reviewed as provided; their byte-for-byte identity with that revision has not been independently checked.

## Source index

The primary evidence is the uploaded upstream source and development history, not this summary.

| Source | Relevant responsibilities |
| --- | --- |
| LoginFlow.kt | OAuth/PKCE, account verification, device registration, session establishment |
| dev/register_device.py | Standalone Python predecessor to LoginFlow, demonstrating that its HTTP implementation does not require an Android runtime |
| AmazonAuthService.kt | Authenticated HTTP transport, expiry and refresh, single retry |
| TokenData.kt / TokenStore.kt | Session state and persistence |
| AmazonApiService.kt | Territory resolution, library, home rails, search, watchlist, details |
| ContentItemParser.kt / ContentItem.kt | Response parsing, title IDs, content types, hierarchy, availability and artwork |
| DetailInfo.kt / ContentRail.kt | Detail metadata and catalog groups |
| LoginActivity.kt / MainActivity.kt / BrowseActivity.kt / DetailActivity.kt | Actual integration of login, service, library traversal and series drill-down |
| ProgressRepository.kt | Local/server resume state |
| AmazonLicenseService.kt / PlaybackQuality.kt / PlayerActivity.kt | Android playback reference only; not part of the immediate implementation |
| progress.md | Chronological development history through phase 35, reported live results, failures and fixes |

## Evidence and limitations

These are upstream-reported observations, not independently reproduced test results for our client.

- Phase 5: Fire TV deployment and German territory resolution.
- Phase 6: catalog HTTP method and JSON envelope corrections; native Widevine playback reported.
- Phase 10 (progress.md lines 149-190): library endpoint called successfully; test account contained no purchased content. Documented response envelope includes resource, pageTitle, refineModel, titles and dataWidgetModels. An empty account produced an explicit EMPTY_CUSTOMER_LIST marker. This is evidence of a working request, not a failure of the library endpoint, but does not establish extraction completeness for a populated account or separation of purchases from rentals.
- Phase 12 (221-259): series/season drill-down, season and episode arrays, identifier fallbacks, episode playback.
- Territory fix (392-418): upstream reports a service rejection when request device type did not match registration; German service routing and locale subsequently worked. The device/client context matters. Do not assume an identity or authorization obtained for another client is transferable.
- Watchlist pagination (427-437): upstream reports 113 entries across six pages, no duplicates, after changing the paging mechanism. This is a watchlist result, not a purchased-library pagination result.
- Phase 19 (448-498): upstream reports 29 home rails over three page loads; this is curated catalog browsing, not proof of exhaustive Prime inventory.
- In-app login fix (577-614): upstream reports successful login and re-login. The implementation explicitly declares an existing Amazon Android application/device identity; its success does not establish authorization for an independently registered tvOS client. Do not copy another application's identity, security metadata or credentials.
- Phase 23 (800-859): detail metadata, artwork, series hierarchy and trailer availability reported.
- Prime badge correction (1078-1104): catalog-level showPrimeEmblem produced false positives for channel-only seasons. Upstream reports more accurate detail-level badges.prime; treat missing/ambiguous values as unknown rather than infer entitlement.
- Phase 28 (1384-1427): SD playback reported on emulator and hardware-secured playback on Fire TV. No implication for tvOS FairPlay availability.
- Phases 30-35: resume state, direct episode resume, scrub preview, completion behavior and player stability. Useful later; not immediate scope.

## Architecture to reuse

The reference follows one connected chain: account/service session -> authenticated transport -> territory -> library or catalog operations -> response parser -> app data and UI.

Use native Swift URLSession, structured concurrency, Codable or focused JSON parsing and Keychain storage as applicable. Keep service credentials in the local authorized session, restrict their use to intended recipients, and never log or commit secrets, full sensitive URLs, raw account responses, cookies, tokens or credentials. Do not reproduce the upstream Android-specific identity or anti-fraud metadata, or forward tokens intended for another audience.

Our existing LWA profile:user_id probe only establishes customer identity, not video-service entitlement. Its successful profile response should remain recorded separately. It returns identity evidence rather than a service session.

Latest local Codex report: --purchase-library exits with code 1 in Main.swift before creating a network session, reporting no_verified_prime_video_read_operation and http_request=NOT_SENT. This is a local diagnostic decision, not an Amazon server rejection. Live service authorization and actual library retrieval for our client remain untested. Do not treat the absence of a public API contract as proof of a measured denial.

The PagedPurchaseLibraryRepository is useful downstream: it merges pages, deduplicates consistent IDs, checks cancellation and rejects incomplete or repeated continuations. Its loadPage closure is the missing service boundary. No Amazon HTTP call or response mapping exists in that repository itself. Preserve it rather than redesigning it again.

## Library and content reference

AmazonApiService.kt lines 515-559 document the initial and subsequent library transforms (libraryInitial/v2.js and libraryNext/v2.js) and startIndex paging. Lines 716-740 show the transport and lines 765-814 the response traversal. These are upstream interface references, not a grant of access to our client.

- Parse the resource envelope and the actual collection/title structures. ContentItemParser supports title identifiers including catalogId, compactGti, titleId, nested linkAction.titleId, id and asin, and parent show/season identifiers. Preserve identifier provenance; do not assume different editions or identifiers are interchangeable.
- Detail data and child lists may appear under resource, selectedSeason and show; the reference uses a dedicated detail operation for series/season drill-down (AmazonApiService.kt 562-564, 593-695; BrowseActivity.kt 113-146).
- Retain Amazon artwork and metadata where supplied. Do not introduce an external catalog provider for this step.
- MainActivity.kt 631-675 advances the index using the post-filtered item count and can stop early if the first visible page is smaller than 20. Our traversal must not derive server pagination from filtered, sorted or deduplicated visible records.
- Upstream transport returns empty lists for HTTP errors or missing response bodies, and its parser can return empty/partial lists on errors. Preserve actual errors; distinguish an explicitly empty library from failed, malformed or incomplete retrieval.
- The library UI mentions rented as well as purchased titles; library membership, Prime badges and playability alone are not sufficient to assert permanent purchase ownership. Do not fabricate acquisition records, receipt IDs or entitlement evidence. Retain unresolved entries separately until the returned evidence supports classification.
- Series/season detail results can contain unowned seasons and episodes. Do not inherit purchase entitlement automatically through a parent/child relation.

## Prime catalog reference (later)

Use upstream home rails and Prime offer filtering as an initial reference. Its client filters media type and Prime availability, and the detail endpoint supplies richer data. Do not mistake editorial rails for an exhaustive catalog or Prime branding for base-subscription entitlement. Prime with ads is still the user's base subscription; exclude unrelated ad-supported free offers, rentals, purchases and separate channels where supported by actual response data. Keep existing local Prime favorites even if availability changes.

## Next implementation increment

One narrow goal: get a real read-only Amazon service response for the user's German purchase library, using only a session legitimately issued for the requesting client and its intended service. Use the existing upstream library operations as the technical reference, and the existing Swift diagnostic executable as the entry point. No UI redesign, new provider, partnership investigation, FairPlay work, or new synthetic catalog layer.

1. Inspect the current authentication result and service boundary. Preserve the working LWA profile flow, but do not mislabel its scope as Prime access.
2. Implement a small Swift read-only service transport and connect the existing diagnostic to an actual request when an appropriate own-client service session is available. Use the upstream response shape for decoding; do not invent credentials or impersonate another application/device. No hardcoded unconditional failure posing as a network result.
3. Record only non-sensitive stage, actual HTTP status if a request was made, sanitized service error category, response shape and item counts. A 401/403 or service error is an actual result, not permission to circumvent it. If no suitable session can be obtained, state the exact missing session and that no request was sent; do not generate another local substitute or claim an Amazon rejection.
4. Once real data arrives, connect the parser to the existing loadPage boundary. Traverse unfiltered pages, check explicit end conditions and separate purchased content from rentals and unknown entries. Validate against the user's known library and a few known purchased series/seasons before changing the active UI source.

Keep the change small. A real response, including an actual rejection, is the meaningful next result. Avoid further broad audits, multiple speculative implementation branches and repeated offline-only test suites. Do not commit/push implementation changes without the user's instruction.

## Existing project references

- docs/REFERENCE_BASELINE.md
- docs/research/2026-11-28/AMAZON_TV_FORENSIC_AUDIT.md
- docs/research/2026-11-28/EVIDENCE_REGISTER.md
- docs/research/2026-11-28-fireos-auth-bridge/01_FIREOS_AUTH_REGISTRATION.md
- docs/research/2026-11-29-prime-service-gate/GATE_1B_RESULTS.md

This reference does not supersede observed facts in those records. Earlier alternative-provider investigations are historical, not the active development direction.

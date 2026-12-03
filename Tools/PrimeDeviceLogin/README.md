# Concrete device-login experiment

This tool implements ScriptGod's existing SHIELD-reference login and device registration using Python 3.9+ and the standard library. It is an executable local experiment, not a replacement for the tvOS app.

**Live results, 2026-12-01:** Device login and MFA completed, the registered session was saved and renewed successfully in later processes, and the DE purchase-library traversal succeeded at code commit `b401a82e18cb318c607370ba3166a903a2a26447`. All 23 library requests returned HTTP 200. The export contains **444 unique titles: 372 movies and 72 seasons**, with zero unparsed source nodes. The final response ended the continuation, and the helper saved `library.json` on the Mac. [Successful traversal evidence and operation log](evidence/2026-12-01-library-traversal.md).

The measured continuation uses `pageType=yvl`, `paginationType=widgets`, no nonempty `apiPath`, and the existing `libraryNext/v2.js` route with all returned parameters plus `pageSize=20`. The earlier offset-only request and two local routing stops are retained in the historical record below. The same device-login and library flow is now integrated in the native app; see the relationship section below.

## Run on the Mac

From a checkout containing this directory:

```bash
python3 Tools/PrimeDeviceLogin/prime_device_login.py login
```

Enter your Amazon email, password and, if requested, MFA code in the terminal. The password and MFA input are hidden. No developer-console Client-ID is required. The tool derives the device Client-ID from a newly generated device serial, as in the reference implementation. Run the command yourself in Terminal; do not paste credentials or session files into a chat.

The sequence is:

1. Generate a fresh device serial and PKCE pair for this transaction.
2. Open the reference Amazon sign-in flow, preserve its cookies and hidden fields, and submit the locally entered credentials.
3. Continue an OTP/MFA challenge with the same transaction, when present.
4. Exchange the returned authorization code with its original verifier and device identity at `https://api.amazon.com/auth/register`.
5. Save the returned access token, refresh token, expiry and device identity immediately.
6. Make the reference `GetAppStartupConfig` request with that session and report the returned marketplace. A DE result selects `api.amazon.de` for subsequent refreshes.

A CAPTCHA or an unrecognized account-verification step is reported and stops this implementation. The tool does not repeat passwords, solve challenges automatically, or silently create successive device registrations.

### Reuse and renew the session

```bash
python3 Tools/PrimeDeviceLogin/prime_device_login.py check
python3 Tools/PrimeDeviceLogin/prime_device_login.py refresh
```

`check` reads the marketplace and renews the token first if it is near expiry. `refresh` explicitly exercises the refresh operation, saves the new expiry/access token, and then reads the marketplace. The device serial is preserved. Refresh-token rotation is retained if Amazon returns a new refresh token.

If `login` finds a saved session, it reuses it. To deliberately register a fresh device session, use `login --replace`. A failed new registration leaves the previously saved session intact. No remote device revocation is implemented.

On macOS the default session file is:

```text
~/Library/Application Support/PrimeTVPOC/device-session.json
```

It is a local JSON file with mode `0600`, written atomically outside the checkout. It contains credentials and must not be shared. The independent native app stores its own device identity and service credentials together in a separate Keychain entry. A custom helper file can be selected with `--session /absolute/path/device-session.json`.

### Read the first library page

```bash
python3 Tools/PrimeDeviceLogin/prime_device_login.py library
```

This command reuses the saved device session, refreshes it first if near expiry, checks the marketplace, and makes ScriptGod's exact DE `libraryInitial/v2.js` request with the stored device serial. It prints the count and up to ten returned titles, then saves the selected library metadata to:

```text
~/Library/Application Support/PrimeTVPOC/library-page-0.json
```

The export preserves the original title, all recognized title identifiers with their source fields, content type when supplied, and series/season/episode relationship fields. It contains no access token, refresh token, device serial, signed playback URL or raw HTTP body. Response-shape diagnostics retain field names and list counts for interpreting a new response format. Identical normalized entries are deduplicated; differing metadata for the same ID is retained.

The legacy offset-only diagnostic remains available:

```bash
python3 Tools/PrimeDeviceLogin/prime_device_login.py library --start-index 20
```

This selects `libraryNext/v2.js` with the supplied index and no server continuation context. That request with index 20 returned HTTP 400 in the recorded live traversal. ScriptGod's library UI uses this local item-count heuristic, but the original Kodi implementation carries additional server-provided parameters. Use `library-all` for the corrected traversal; `--start-index` is retained only to reproduce or investigate the old request. It reads **one requested page** and does not infer a valid continuation from title counts.

`EMPTY_CUSTOMER_LIST` is recognized as an explicit empty-list marker. A successful HTTP response with an unknown structure is reported as `no_parseable_titles`, with sanitized shape diagnostics saved, rather than as an empty account. A title returned by the library is not converted into a fabricated purchase receipt, purchase date or Prime-subscription entitlement.

### Read subsequent pages automatically

```bash
python3 Tools/PrimeDeviceLogin/prime_device_login.py library-all
```

The command starts with `libraryInitial` and uses the returned `paginationModel` to construct each following request. When a nonempty `apiPath` is present, it resolves that endpoint at runtime on the same DE API host and sends a GET with the path's query and the model's parameters. Without a nonempty `apiPath`, it uses `libraryNext/v2.js` with those parameters, retaining the existing browse-route fallback for a recognized browse continuation. The returned `pageType` is query data and is preserved even when it is outside the helper's local route names. This enriched library route succeeded through all 23 pages in the recorded user run; the earlier HTTP 400 was for an offset-only request. No carousel endpoint is inferred from an unknown page type.

For continuation parameters, it follows the original Kodi implementation: recursively locate the model's `parameters` object and preserve its values; add `pageSize=20`; and only if those parameters omit `startIndex`, take `paginationModel.startIndex` and `paginationModel.id` as `startIndex` and `swiftId`. It does not derive a continuation from the number of parsed, raw or deduplicated titles. Short nonempty pages continue when they carry a valid next model. The registered device identity and saved session are reused, with renewal between pages when needed.

Continuation parameter values and the endpoint's query stay in memory for the current traversal. Diagnostics and exports retain parameter names and response structure, not opaque parameter values or the raw `apiPath`. A missing continuation on the first nonempty page produces a partial result without sending a guessed offset request. Ambiguous or unusable models also stop as partial results.

The command prints progress per page and totals by returned content type. An explicit empty-list marker or a recognized empty content response can end the traversal. After a page requested with the server's continuation parameters, an otherwise valid page without a new pagination model is also recorded as the end of that traversal. A successful result is written to:

```text
~/Library/Application Support/PrimeTVPOC/library.json
```

The export records `pagination_method`, page metadata, continuation parameter names and the actual `stop_reason`. A missing model after a server-directed page is an observed traversal end, not a server guarantee of an independently complete or immutable inventory. No watchlist service token, home-rail cursor or other continuation value is invented.

On HTTP/schema failure, a repeated page, unparsed source entries, a missing or ambiguous required continuation, or the default limit of 100 pages, acquired entries are retained in `library.partial.json` and the command returns a nonzero result. An empty prior source cannot hide a nonempty unparsed content array elsewhere in the response. An existing `library.json` is not overwritten by that partial attempt. The page limit can be set explicitly with `--max-pages`. Both export forms contain selected title metadata and sanitized response structure, not account/session credentials or opaque continuation values. Identical normalized entries are deduplicated; differing metadata for the same ID is preserved.

### Diagnose a purchase hidden on Amazon

Using the updated standalone helper on the Mac and the existing saved session:

```bash
python3 /tmp/prime-device-login.py library-visibility --match-title 'Die Farbe Lila' --match-title 'Star Wars'
```

From a checkout, the equivalent command is:

```bash
python3 Tools/PrimeDeviceLogin/prime_device_login.py library-visibility --match-title 'Die Farbe Lila' --match-title 'Star Wars'
```

The command reuses the saved device session, renews it when needed, reads the startup configuration, and follows the same complete library traversal as `library-all`. It requires no new login while that saved session can still be renewed. It issues library GET requests and observes their responses. It never follows a returned removal, hide, restore, playback or filter action, and it does not change the native catalog or maintain a local hidden-title list.

`--match-title` selects models to describe in the report using a case-insensitive title substring. This includes editions such as “Die Farbe Lila (1985)” and “Die Farbe Lila (2023)” when returned. It does not filter the requests or stop after finding the first match. Repeat the option for another known title. The included “Star Wars” term captures matching entries for comparison even when the exact box-set bonus titles are unknown. It adds no requests beyond the same library traversal and does not assert which entries are bonuses or hidden purchases, or hide any Star Wars films.

After a finished traversal, the separate report is saved with mode `0600` to:

```text
~/Library/Application Support/PrimeTVPOC/visibility-report.json
```

The report contains:

- Initial `refineModel` and filter field names, readable labels, and returned `currentlyApplied`, `isSelected` or `selected` Boolean flags. It also examines `filters`/`refineCollection` and `categoryGroups`/`categories`, matching the structures read by the pinned Sandmann `getFilter` implementation.
- Parameter **names** from nested filter and action structures. Parameter values, including `serviceToken` and `swiftId`, are excluded.
- Matching source-model paths, safe title identifiers, title/content type when safely representable, model field names, and observed Boolean or short enumeration status fields. Unsafe scalar values are represented only by their type and an omission marker.
- Action structures and whether the model contains a `removeAction` key. A present key may also hold `null`; its value type is recorded. Action presence is never interpreted as an already-hidden title.
- The traversal result, stopping reason, counts and any unparsed source entries. A missing match means only that the selected title was not observed in the pages read.

The report excludes credentials, cookies, device identity, URLs, opaque query values and complete response bodies. The visibility command also suppresses the general library error-message and pagination-value diagnostics; HTTP status and fixed error codes remain available. Up to 100 matching model observations and 80 initial filter labels are retained, with explicit capture-limit indicators. All library pages continue to be traversed within `--max-pages` even if those report limits are reached.

A failed, incomplete or cancelled traversal writes `visibility-report.partial.json` and returns a nonzero exit status. It preserves any prior completed visibility report. `--output` can select another report filename; paths naming library exports, the session itself, links to the session, and existing unrelated files are refused before any requests. The existing library export is left intact.

The user identified “Die Farbe Lila” as hidden on Amazon but still present in the native library. This is the comparison case for the diagnostic. No live visibility report has been collected here, and no response field or filter has yet been verified as Amazon's hidden-purchase state. A reported status value is an observation to compare against that known example. The existence of `removeAction` alone establishes no hidden-state contract.

## Interpret the result

The useful observations are the actual HTTP status for each operation and, after success:

```text
operation=register result=tokens_saved
operation=startup result=marketplace_received marketplace=A1PA6795UKMFR9 market=DE
operation=experiment result=registration_and_startup_complete
```

These lines now match the successful user-run transcript recorded below. When a saved session is reused, the final result is `session_check_complete` instead. A successful startup response shows the response received with the session; it does not by itself establish which server-side authorization checks were applied.

HTTP failures are reported without printing entire server response bodies, redirect URLs, authorization codes or tokens. Recognized API error codes are reported from a small fixed set; unknown codes are `unclassified`. Messages from designated login error containers can be printed as a bounded, redacted `amazon_message`. Generic alert classes, inline validation placeholders and `noscript` content are not treated as server rejection. A usable first sign-in form is submitted once before response errors are evaluated, as in ScriptGod. `login_page step=mfa` means an active OTP input was found, and `phase` distinguishes before/after credential submission. An active MFA form takes precedence over generic error text. Enter the TOTP code separately when prompted.

The library commands read returned library metadata. They do not request a playback manifest or DRM license, or prove that the Android-reference session can obtain an Apple FairPlay playback context.

Library failures additionally report known JSON error fields and a bounded message with session credentials, device identity, continuation values and their URL-encoded forms removed. This preserves actionable missing-parameter feedback without dumping the response body. Service errors reported in `metadata.errorId`, including HTTP 200 responses, are treated as errors.

## Relationship to the current native app

The current `feature/native-device-library` branch implements device registration, renewal and the paginated library natively in Swift. The user confirmed registration, startup and the real purchase library on Apple TV. [Native implementation and device evidence](../../docs/Native-Prime-Device-Library.md)

This Python helper remains independently usable on the Mac. Its saved session file is separate from the native app's Keychain registration; neither is automatically copied into the other. The visibility diagnostic reuses the Mac session and does not change the app's catalog or stored preferences.

The earlier `4829f03` handoff on `feature/native-amazon-service-client` implemented a separate LWA profile flow and an optional `AuthorizedPrimeVideoSession` provider. That is historical context, not a prerequisite for the working device registration. Device-service tokens are not passed through the LWA `profile:user_id` flow. Native film playback remains a separate integration step.

## Inspect HLS and FairPlay metadata with the existing Mac session

The native Apple TV probe returned HTTP 200 and a `.m3u8` URL for **From Dusk Till Dawn [dt./OV]**. Its three negative FairPlay indicators only describe the known modern response paths it inspected. They do not prove that the legacy response contains no usable fields. [Observed result and complete Mac command](../../docs/evidence/2026-12-02-native-hls-live.md)

Run the new metadata helper alongside `prime_device_login.py`:

```bash
python3 Tools/PrimeDeviceLogin/prime_playback_inspect.py \
  --title 'From Dusk Till Dawn [dt./OV]' \
  --material both \
  --output "$HOME/Downloads/prime-playback-report.json"
```

It reuses the saved Mac device registration, including refresh when needed. This is a separate registration from the native tvOS Keychain session. It selects the exact movie title from `library.json`; only a missing export or missing title triggers one fresh library traversal. Different IDs with the same title remain ambiguous. `--session` and `--library` can select existing input files explicitly.

For `Feature` and `Trailer`, the helper sends the same resource fields as the current Swift HLS/FAIRPLAY experiment. It records HTTP status and JSON field paths, types and lengths, including heterogeneous array structures. It reads the selected HLS playlist and at most its first variant through a separate credential-free CDN transport. The report includes known key methods and formats, URI schemes, durations and segment counts. It contains no account tokens, full stream URLs, opaque key IDs, certificate bytes or complete response bodies. No media segment, key URI or license is requested.

Exit 0 means the diagnostic report was written, including when a resource or playlist returned an HTTP error. It does not mean playback succeeded. The file is created with private permissions; an existing report from this helper may be replaced, but session/library inputs and unrelated files are protected. The helper is standard-library-only and requires Python 3.9 or later. Its twelve offline checks passed; a live Mac execution has not yet been collected.

## Source and validation

Reference pinned to `ScriptGod1337/amazon-vod-fireos` commit `01d93d5d63a8795814a77299890abb601b7c131a`:

- [Python registration](https://github.com/ScriptGod1337/amazon-vod-fireos/blob/01d93d5d63a8795814a77299890abb601b7c131a/dev/register_device.py)
- [Kotlin login and registration](https://github.com/ScriptGod1337/amazon-vod-fireos/blob/01d93d5d63a8795814a77299890abb601b7c131a/app/src/main/java/com/scriptgod/fireos/avod/auth/LoginFlow.kt)
- [Refresh and device profile](https://github.com/ScriptGod1337/amazon-vod-fireos/blob/01d93d5d63a8795814a77299890abb601b7c131a/app/src/main/java/com/scriptgod/fireos/avod/auth/AmazonAuthService.kt)
- [Marketplace request](https://github.com/ScriptGod1337/amazon-vod-fireos/blob/01d93d5d63a8795814a77299890abb601b7c131a/app/src/main/java/com/scriptgod/fireos/avod/api/AmazonApiService.kt)
- [Published APK analysis of collection pagination and `apiPath`](https://github.com/ScriptGod1337/amazon-vod-fireos/blob/01d93d5d63a8795814a77299890abb601b7c131a/dev/analysis/prime-landing-rails-api-prime-3.0.438.2347.md)

The library continuation reference is additionally pinned to `Sandmann79/xbmc` commit `591d265c0f49ab5d14404e5e5687e37e8d1f30b1`:

- [Original Kodi library and pagination construction](https://github.com/Sandmann79/xbmc/blob/591d265c0f49ab5d14404e5e5687e37e8d1f30b1/plugin.video.amazon-test/resources/lib/android_api.py)
- [Recursive `findKey` lookup](https://github.com/Sandmann79/xbmc/blob/591d265c0f49ab5d14404e5e5687e37e8d1f30b1/plugin.video.amazon-test/resources/lib/common.py)
- [HTTP method selection](https://github.com/Sandmann79/xbmc/blob/591d265c0f49ab5d14404e5e5687e37e8d1f30b1/plugin.video.amazon-test/resources/lib/network.py)

ScriptGod's library port uses only the locally calculated offset for subsequent pages. Its [recorded library test](https://github.com/ScriptGod1337/amazon-vod-fireos/blob/01d93d5d63a8795814a77299890abb601b7c131a/progress.md) used an account without purchases, so it did not demonstrate a successful next-page request. The original Kodi code preserves the pagination model's parameters and adds the page size. Kodi also obtains initial library filter parameters from the response. Filter tokens must come from those returned parameters. The live HTTP 400 identifies a failed request, not the exact missing field. The source difference establishes the concrete request-construction gap addressed here.

ScriptGod's published APK analysis identifies `apiPath` as the collection-pagination target and `parameters` as its request context. This supports preferring an endpoint supplied with the model, but does not establish that every library continuation supplies one. The `4712671` diagnostic captured only field names. The later `1ac7c61` diagnostic reported `api_path_present=False`; it did not distinguish an absent, null or empty value, although the captured model keys included `apiPath`. Those earlier transcripts did not capture the actual `pageType` value. The later successful run at `b401a82` established `pageType=yvl` and acceptance of the enriched `libraryNext/v2.js` request through page 23, without a nonempty `apiPath`. A nonempty symbolic target with no resolvable path still requires an evidenced mapping rather than a guessed URL.

The reference reuses fixed public SHIELD/Amazon-app profile values. The client ID and serial are generated locally; the inspected path contains no hardware private-key or attestation step. The successful user-run transcript establishes acceptance of this concrete registration attempt. It does not establish provider approval, universal acceptance of this profile or FairPlay compatibility.

The MIT notice is retained in `SCRIPTGOD_LICENSE.txt`.

Run the bounded offline checks:

```bash
python3 -m unittest discover -s Tools/PrimeDeviceLogin -p 'test_*.py' -v
```

The helpers have **47 passing offline checks**: 35 existing login/library checks, including eight visibility-diagnostic cases, plus twelve new playback-metadata checks. The visibility cases cover complete traversal and multiple editions, initial and category filter labels and selection flags, raw status observations without interpreting action presence, token/cookie/URL and nested-parameter exclusion, ordinary labels and report replacement, partial-result preservation, protected output destinations, existing-session renewal, and explicit capture limits. The playback cases cover exact title/edition selection, matching Swift request fields, returned DASH despite requested HLS, heterogeneous response structures, quoted HLS attributes, master plus one variant only, credential-free CDN requests and redirects, and a saved diagnostic report after HTTP 400. All responses are synthetic.

Checks cover the standard PKCE vector; a complete scripted login/MFA/register/refresh path; consistent device identity; hidden-code completion; credential destination restrictions; challenge and server-error handling; session reuse; expiry and protected persistence; and absence of secrets in diagnostic output. Regression cases cover hidden error containers alongside an active TOTP form and a visible OTP error followed by a manually entered new code. Library checks cover the reference request, multiple title groups and identifier types, explicit-empty versus failed/unrecognized responses, and a session-reusing command with a sanitized export. Continuation cases exercise recursively nested server parameters, preservation of a supplied `startIndex`, the conditional model-index/`swiftId` fallback, `pageSize=20`, and exclusion of opaque parameter values from exports. Endpoint-routing cases cover a returned `apiPath` with a page type outside the local fallback table, replay of its query, same-host resolution, and absence of raw path/query values in exported diagnostics. Traversal cases distinguish a missing first-page continuation from a missing model after a server-directed page, and cover short nonempty pages, ambiguous models, repeated IDs, HTTP failure, page limits, parse gaps and preservation of an existing finished export during a partial attempt. These are local scripted checks without Amazon requests; they do not establish live success of the corrected continuation.

### First user-run observation, 2026-12-01

The user reported `signin http=200`, `login_form http=200`, then `amazon_login_error`. No registration call was reached. The original implementation discarded the actual error text, so the specific Amazon response is unknown. A local reproduction then identified that hidden error placeholders could take precedence over a valid TOTP form.

The first correction was too broad: the next user run stopped on the initial `signin http=200`, before any `login_form` request. The printed message combined a JavaScript fallback notice and field-validation templates such as “Enter your name” and password-length rules. The parser now excludes `noscript` and generic alert classes, prefers the named `signIn` form, and submits the first usable credential form once. Only subsequent responses can reject those submitted credentials; genuine repeated-password errors still stop without retry. A targeted regression reproduces the reported message combination and reaches a scripted OTP step. The subsequent user run completed successfully, as recorded below.

### Successful user-run registration, 2026-12-01

Evidence source: the terminal output supplied by the user after fetching code commit `48fb6e3dec815994f2b56b1a3906a7eafd29ae4f` from `experiment/scriptgod-device-login` and running `/tmp/prime-device-login.py login` on the Mac. The user entered the credentials and MFA code locally. Neither those inputs nor the resulting session file were collected for this record.

```text
operation=signin http=200
operation=login_page step=credentials error_hint=no phase=before_submission
operation=login_form http=302
operation=signin http=200
operation=login_page step=mfa error_hint=no phase=after_submission
operation=login_form http=302
operation=register http=200
operation=register result=tokens_saved
operation=startup http=200
operation=startup result=marketplace_received marketplace=A1PA6795UKMFR9 market=DE
operation=experiment result=registration_and_startup_complete
```

The code only prints `register result=tokens_saved` after it has decoded the registration response's access token, refresh token and expiry and written the session file. The device serial is retained from the same PKCE/login transaction. The later startup request uses that access token and serial; the returned marketplace is the DE identifier.

This establishes a working device login and registration using the SHIELD reference profile for this account/run, without an independent LWA profile login. It does not mean a physical SHIELD was used or that the native tvOS service adapter is already connected. The transcript contains no `/auth/token`, library, manifest or license request.

The subsequently executed command on the same Mac, using the existing script and session, was:

```bash
python3 /tmp/prime-device-login.py refresh
```

### Successful user-run renewal, 2026-12-01

Evidence source: the terminal output supplied by the user after running the `refresh` command above. No new login or MFA input appeared:

```text
operation=session result=loaded
operation=refresh http=200
operation=refresh result=tokens_saved
operation=startup http=200
operation=startup result=marketplace_received marketplace=A1PA6795UKMFR9 market=DE
operation=experiment result=session_check_complete
```

This confirms loading the saved session in a new process, exchanging its refresh token at the selected identity domain, persisting the returned access token/expiry and receiving the DE startup response afterward. The implementation retains the registered device serial. It does not measure unlimited session lifetime or a device reboot. The subsequent library request is recorded below.

### Successful first library page, 2026-12-01

Evidence source: the terminal output supplied by the user after fetching code commit `d5d9b31925391246420f6b4588d010dbd7dc902f` and running `/tmp/prime-device-login.py library`. The session loaded without credential input. The following excerpt preserves the operation results and the two relevant playback-test titles:

```text
operation=session result=loaded
operation=startup http=200
operation=startup result=marketplace_received marketplace=A1PA6795UKMFR9 market=DE
operation=library http=200
operation=library result=page_received start_index=0 titles=20 entries=20 raw_nodes=20 scope=page
operation=library_title number=1 title="Die purpurnen Flüsse" content_type="MOVIE"
operation=library_title number=5 title="Dolores" content_type="MOVIE"
operation=experiment result=library_page_read
```

The other displayed entries included three Game of Thrones seasons and additional films. The helper also reported saving `library-page-0.json` in the user's local application-support directory. The raw page and exported title IDs have not been collected here; the evidence is the supplied terminal transcript and the corresponding parser implementation. The observed library page contains both `MOVIE` and `SEASON` types. No next-page request or playback request appears in this run.

### First user-run traversal: next-page HTTP 400, 2026-12-01

Evidence source: the terminal output supplied by the user for code commit `039d4a6` and the `library-all` command. The observed sequence was:

| Operation | Observed result |
| --- | --- |
| Existing session and startup | Session reused; DE marketplace returned |
| `libraryInitial/v2.js` | HTTP 200; 20 titles, 20 entries, 20 raw nodes |
| `libraryNext/v2.js` with only the calculated `startIndex=20` continuation | HTTP 400; API error code unclassified |
| Saved traversal result | Partial, containing the first page: 9 `MOVIE` and 11 `SEASON` entries |

The 20 retained entries are useful acquired data, not a complete library export. The request reached Amazon; it was not blocked locally by a missing grant. Subsequent source comparison found that ScriptGod's offset-only implementation omitted the original Kodi continuation parameters described above. The corrected code follows that source construction, but no successful next-page response from the corrected version has been observed in this record.

Validation reported for the parameter-replay correction at `4712671`: all 23 offline helper checks passed. They included server-provided pagination, inherited browse routing, no guessed follow-up for missing initial context, preservation of partial exports, and redaction of raw and URL-encoded continuation values from error messages. These checks did not make Amazon network requests or demonstrate acceptance of the live page type observed next.

### Second user-run traversal: local page-type rejection, 2026-12-01

Evidence source: the terminal output supplied by the user for code commit `4712671`. The first page again returned HTTP 200 and 20 entries. Parsing its continuation then produced `unsupported_pagination_page_type` locally. No second-page request was sent, so this run supplies no Amazon status for the attempted continuation.

The captured response shape showed:

| Object | Observed field names |
| --- | --- |
| `paginationModel` | `analytics`, `apiPath`, `paginationType`, `parameters`, `text` |
| `paginationModel.parameters` | `decorationScheme`, `pageId`, `pageType`, `serviceToken`, `startIndex`, `swiftId`, `widgetScheme` |

The actual `pageType` and `apiPath` values were not captured in the supplied diagnostic. The rejection came from the helper's local library/browse restriction, not a measured rejection of those values by Amazon. The API-path correction resolved a supplied endpoint on the same DE API host and replayed its query plus parameters without that enum restriction. Its next live run stopped at the local check recorded below.

Validation of the API-path correction: all 26 offline checks passed. Three added cases cover a two-page response with a synthetic unknown page type and server path, URL/query resolution with same-host checks, and preservation of the registered device when parameters are embedded in the path query. Fixture values are explicitly synthetic; only their model and parameter field names are taken from the user's observed response. No authenticated Amazon request was made during these checks.

### Third user-run traversal: no nonempty API path, 2026-12-01

Evidence source: the terminal output supplied by the user for code commit `1ac7c61`. Session renewal, startup and the first library page each returned HTTP 200; the first page again contained 20 entries. Continuation diagnostics reported `api_path_present=False`, followed by the local error `missing_pagination_api_path`. No second-page request was sent. The model's reported keys included `apiPath`, but the transcript does not identify whether its value was null, empty or otherwise unavailable to the parser.

The helper now permits the library continuation route when no nonempty path is supplied, carrying all returned parameters, including an otherwise unrecognized `pageType`, plus `pageSize=20`. An explicit usable `apiPath` still takes precedence, and the known browse fallback remains. This removes the demonstrated local stop. It does not establish the server's routing behavior: the next live result must come from the enriched second-page GET, which differs from the offset-only request rejected at `039d4a6`.

Validation: all 27 offline checks passed. The added parameterized regression covers missing, null and empty `apiPath` values with both HTTP 200 and HTTP 400 follow-ups, asserting a second `libraryNext` GET with all seven returned parameters and `pageSize=20`, private-value redaction and partial-export preservation. These six synthetic cases made no Amazon requests.


### Successful library traversal, 2026-12-01

Code commit `b401a82e18cb318c607370ba3166a903a2a26447` completed the user-run `library-all` operation. Every library request returned HTTP 200: 22 pages of 20 entries and a final page of 5 entries. Deduplication produced 444 unique titles, comprising 372 `MOVIE` and 72 `SEASON` entries, with `unparsed_source_nodes=0`. The terminal pagination state was `end`; the helper reported `enumeration_finished` and saved `library.json`.

The successful continuation used `pageType=yvl`, `paginationType=widgets` and no nonempty `apiPath`. Its model moved from `resource.titles[0].paginationModel` on the first page to `resource.paginationModel` afterward. All necessary continuation values came from each current response. [Full evidence, exact operation sequence and interpretation](evidence/2026-12-01-library-traversal.md).

That documentation update recorded the measured traversal without changing executable code. At that point, validation comprised 27 offline checks. The current visibility-diagnostic update and its 35 checks are described above.

### Native title-detail metadata diagnostic

```bash
python3 Tools/PrimeDeviceLogin/prime_playback_inspect.py \
  --title "From Dusk Till Dawn [dt./OV]" \
  --material Feature --detail-metadata \
  --output "$HOME/Downloads/prime-title-detail-report.json"
```

This optional mode mirrors the existing `PrimeDeviceDetails.load` GET through the already registered Mac session. The title is selected from the existing library export (or the existing library lookup). It does not initialize media transport, follow returned actions, request playback resources or contact a license endpoint. Only allowlisted playback metadata field names, normalized paths, types, presence/counts, fixed material categories and a title-identity classification are reported. For a confirmed title, the library-action summary additionally reports known ordinary category labels (entitlement, consumption, quality and resolution), the boolean consumable state, identifier presence/equality and rental-field presence. Unknown category values are classified as unclassified, not copied. The vocabulary is not a service enum specification. Arbitrary key names and scalar values, including IDs, envelopes, handoff values, timestamps and URLs, are excluded. The fields remain distinct: library membership, entitlement type and consumable do not imply one another or an accepted DRM license. The scan limits and the distinction between confirmed and unconfirmed title identity are explicit. This is a separate Mac registration, not a capture of the live tvOS reply. The result cannot establish an authorized license contract.

### Advertised HLS variant quality (master only)

```bash
python3 Tools/PrimeDeviceLogin/prime_playback_inspect.py \
  --title "From Dusk Till Dawn [dt./OV]" \
  --material Feature --master-only \
  --output "$HOME/Downloads/prime-hls-quality-report.json"
```

This mode repeats the existing HLS resource request and inspects the selected root playlist without following variant, audio or segment addresses. The report lists each advertised ordinary variant's resolution, peak aggregate bandwidth, average aggregate bandwidth and frame rate when present. I-frame-only entries are not ordinary video variants. The inventory is bounded to 256 entries; truncation is explicit. Missing or invalid attributes are omitted. Playlist addresses and opaque attributes are not included in the inventory. These are advertised metadata, not a measured playback quality or a guarantee of entitlement, license acceptance or device support. The Mac registration is separate from the physical tvOS registration. No request parameters, DRM settings, device profile or license handling are changed.

### Playback-session correlation metadata comparison

```bash
python3 Tools/PrimeDeviceLogin/prime_playback_inspect.py \
  --title "From Dusk Till Dawn [dt./OV]" \
  --material Feature --watch-session-comparison \
  --output "$HOME/Downloads/prime-watch-session-comparison.json"
```

ScriptGod's `StreamReporter` creates a local playback-session UUID, and `AmazonApiService.getPlaybackInfo` accepts it as an optional correlation parameter. This diagnostic repeats the existing certificate metadata request as a positive control. Only if the control confirms the known resources, it repeats that request with a fresh local correlation UUID. The UUID is not exported. The report compares recognized session field presence, schema completeness and the previously verified resource shapes. It does not interpret any returned session token as authorization, send playback reporting events, request a license or retrieve media playlists. A local correlation ID is not a server-issued handoff. A negative comparison is limited to the recognized fields and the observed responses.

If the candidate request succeeds only after an HTTP 401 and token renewal, the result is `session_metadata_inconclusive` with reason `candidate_session_refreshed`. The control and successful candidate then used different credentials, so a response change cannot be attributed to the UUID.

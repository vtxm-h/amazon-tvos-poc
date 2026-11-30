# Prime Video authorization — current working state

Date: 2026-11-30
Scope: service authorization only
Companion: [ScriptGod implementation reference](SCRIPTGOD_IMPLEMENTATION_REFERENCE.md)

## Confirmed observations

- The existing own-client Login with Amazon (LWA) Code-Based Linking flow succeeded with `profile:user_id`: token issuance and customer profile returned HTTP 200. This is customer identification, not Prime Video service authorization.
- On 2026-11-30 the user ran a separate direct request from macOS using the existing device client and requested `device_auth_access` instead of `profile:user_id` at the LWA code-pair operation. Actual server response: HTTP 400, error `InvalidValue`, description `The request has an invalid parameter : scope`. This rejects that parameter in that flow; it does not establish a general Prime Video service rejection or test the separate device registration flow.
- The correct developer account and existing Vortex Media TV Development security profile were located. Separate Web and TVs and Other Devices client registrations exist. Web return URLs/origins are unset. No new client, return URL or iOS registration was needed or configured in the inspected profile. No Prime Video product/device-type registration was visible in the reviewed settings.
- ScriptGod's LoginFlow.kt and dev/register_device.py use a separate PKCE/device-registration flow and an existing Amazon product identity. The Python implementation is independent of Android runtime. Kodi, Audible Python and Lutris provide related examples of the registration infrastructure across Amazon services; they do not establish that an independent new client has the same service permissions.
- ScriptGod's progress.md documents a mismatch rejection when the device type in a service request differed from its registered type (lines 392-409). That establishes consistency checking in that observed case, not comprehensive verification of every client or hardware property.
- No self-service Prime Video product identity or own-client registration contract has been established. The existence of other Amazon device registration programs does not establish Prime Video access.

## Current local code (user-provided files; not committed here)

Branch reported in the development conversation: feature/amazon-service-integration. The exact current local tree is not accessible from this GitHub documentation update.

- Tools/AmazonAuthProbe/LWADeviceProbe.swift: the existing profile-only device flow. Returns identity evidence, not a transferable video service session.
- Tools/AmazonAuthProbe/AuthorizationEvidence.swift: historical/static Gate 1B diagnostics. These do not reflect a live Prime service rejection.
- Tools/AmazonAuthProbe/Main.swift: --purchase-library now imports a session and calls the service probe; no longer unconditionally aborts with the old static gate.
- Tools/AmazonAuthProbe/PrimePurchaseLibrary.swift: session input, expiry check, read-only startup/territory request, initial German library request, sanitized status and response-shape reporting. No session issuance or refresh implementation. Row counts do not prove purchase ownership. Imported session fields are syntax-checked, not independently proven to be issued for the intended client.
- Latest Codex run reported build success, 36 existing auth checks and four locally intercepted HTTP cases. The live library command stopped at load_service_session, missing_own_client_prime_video_session, http_request=NOT_SENT. These are local results; no Prime service response has been measured.
- A draft Swift registration component was discussed in chat. It is not a verified local source file or a complete login flow. It still requires a legitimately issued authorization code and valid client/device configuration. It has not been built or tested live.

## Active development decision

The sole immediate objective is to obtain a legitimate service session for our own application through an Amazon-supported authorization path, and observe the actual response. The unresolved issue is the acceptable service client/product registration and grant, not the downstream Swift library model.

Preserve the working LWA profile flow and existing local code. Do not copy another application's product identity or credentials, fabricate a device class, or use a profile token outside its intended audience. Do not circumvent a service denial.

Do not repeat the rejected CBL scope experiment, add another session-import abstraction or create another broad feasibility study. Do not work on pagination, catalog UI, metadata, playback or DRM before the authorization issue is addressed. No scraping the web interface, alternative catalog provider, manual purchase import or external outreach is part of the current direction.

Next concrete work: identify a legitimate own-client authorization/registration route, implement only the missing exchange once its inputs are available, and report actual operation, HTTP status and sanitized outcome. If no such route is established, explicitly retain this as an open dependency rather than claiming that a session has been obtained.

Keep research, architecture, small Swift snippets and GitHub documentation in Chat; use Codex selectively for local integration, implementation and tests. The user's temporary Pro upgrade does not change this division.

## Evidence boundary

The HTTP 400 scope rejection above is a direct user-reported live observation. Upstream project results remain maintainer-reported observations. A Prime Video service session, successful own-client library retrieval and native Amazon playback remain unverified. No credentials, account identifiers or session data are included in this document.

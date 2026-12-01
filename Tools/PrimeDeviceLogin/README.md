# Concrete device-login experiment

This tool implements ScriptGod's existing SHIELD-reference login and device registration using Python 3.9+ and the standard library. It is an executable local experiment, not a replacement for the tvOS app.

**Live result, 2026-12-01:** The user completed login and MFA on the Mac with code commit `48fb6e3dec815994f2b56b1a3906a7eafd29ae4f`. Amazon returned HTTP 200 from device registration; the tool parsed and saved the bearer tokens and then received the DE marketplace from `GetAppStartupConfig`. The sanitized terminal transcript is recorded below. Token renewal, purchase-library retrieval and native FairPlay playback are separate operations and were not exercised in this run.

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

It is a local JSON file with mode `0600`, written atomically outside the checkout. It contains credentials and must not be shared. This experiment does not claim Keychain storage; the eventual native implementation should keep device identity and service credentials together in a separate Keychain entry. A custom file can be selected with `--session /absolute/path/device-session.json`.

## Interpret the result

The useful observations are the actual HTTP status for each operation and, after success:

```text
operation=register result=tokens_saved
operation=startup result=marketplace_received marketplace=A1PA6795UKMFR9 market=DE
operation=experiment result=registration_and_startup_complete
```

These lines now match the successful user-run transcript recorded below. When a saved session is reused, the final result is `session_check_complete` instead. A successful startup response shows the response received with the session; it does not by itself establish which server-side authorization checks were applied.

HTTP failures are reported without printing entire server response bodies, redirect URLs, authorization codes or tokens. Recognized API error codes are reported from a small fixed set; unknown codes are `unclassified`. Messages from designated login error containers can be printed as a bounded, redacted `amazon_message`. Generic alert classes, inline validation placeholders and `noscript` content are not treated as server rejection. A usable first sign-in form is submitted once before response errors are evaluated, as in ScriptGod. `login_page step=mfa` means an active OTP input was found, and `phase` distinguishes before/after credential submission. An active MFA form takes precedence over generic error text. Enter the TOTP code separately when prompted.

This tool does not retrieve the purchase library, request a playback manifest, request a DRM license, or prove that the Android-reference session can obtain an Apple FairPlay playback context.

## Relationship to the current native app

Base project commit: `4829f03c313007b36ad9dbafa02e07c9bc80a858`, branch `feature/native-amazon-service-client`.

That commit implements the separate LWA profile flow and accepts an optional `AuthorizedPrimeVideoSession` provider; it does not implement this device registration. Its pushed auth probe also has no `--purchase-library` command. The experiment is not wired to that nonexistent command.

Device registration is now supported by a successful user-run result. The immediate next check is renewal of that same saved session using `refresh`, without another credential login or a newly generated device identity. The next native change is a direct device-session sign-in path with its own credential store. It should not funnel these service tokens through the LWA `profile:user_id` flow or assume those two account-identifier namespaces match. Library and playback operations can then be added to the service session using measured responses. Existing player and UI code are untouched by this experiment.

## Source and validation

Reference pinned to `ScriptGod1337/amazon-vod-fireos` commit `01d93d5d63a8795814a77299890abb601b7c131a`:

- [Python registration](https://github.com/ScriptGod1337/amazon-vod-fireos/blob/01d93d5d63a8795814a77299890abb601b7c131a/dev/register_device.py)
- [Kotlin login and registration](https://github.com/ScriptGod1337/amazon-vod-fireos/blob/01d93d5d63a8795814a77299890abb601b7c131a/app/src/main/java/com/scriptgod/fireos/avod/auth/LoginFlow.kt)
- [Refresh and device profile](https://github.com/ScriptGod1337/amazon-vod-fireos/blob/01d93d5d63a8795814a77299890abb601b7c131a/app/src/main/java/com/scriptgod/fireos/avod/auth/AmazonAuthService.kt)
- [Marketplace request](https://github.com/ScriptGod1337/amazon-vod-fireos/blob/01d93d5d63a8795814a77299890abb601b7c131a/app/src/main/java/com/scriptgod/fireos/avod/api/AmazonApiService.kt)

The reference reuses fixed public SHIELD/Amazon-app profile values. The client ID and serial are generated locally; the inspected path contains no hardware private-key or attestation step. The successful user-run transcript establishes acceptance of this concrete registration attempt. It does not establish provider approval, universal acceptance of this profile or FairPlay compatibility.

The MIT notice is retained in `SCRIPTGOD_LICENSE.txt`.

Run the bounded offline checks:

```bash
python3 -m unittest discover -s Tools/PrimeDeviceLogin -p 'test_*.py' -v
```

Checks cover the standard PKCE vector; a complete scripted login/MFA/register/refresh path; consistent device identity; hidden-code completion; credential destination restrictions; challenge and server-error handling; session reuse; expiry and protected persistence; and absence of secrets in diagnostic output. Regression cases cover hidden error containers alongside an active TOTP form and a visible OTP error followed by a manually entered new code. They make no network calls.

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

Next command on the same Mac, using the existing script and session:

```bash
python3 /tmp/prime-device-login.py refresh
```

The expected new observations are `operation=refresh http=200`, `operation=refresh result=tokens_saved` and another DE startup response. Until the user supplies that result, renewal remains unverified live.

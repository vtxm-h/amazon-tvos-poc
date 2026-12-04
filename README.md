# Native FairPlay Proof of Concept for Apple TV

SwiftUI application with a native tvOS target (tvOS 17 or later). The two original playback buttons each launch a public Axinom HLS test vector. The second vector uses FairPlay Streaming. On Apple TV, both are played in `AVPlayerViewController`.

> **Project status (3 December 2026): paused indefinitely.** The latest application changes are in [`9ddf7ec`](https://github.com/vtxm-h/amazon-tvos-poc/commit/9ddf7ec587d975b0d7ea599001547e4c2a1a61c2). Detail-page playback preparation and title/session/content-identifier binding passed local tests; this revision was not installed or tested live on the Apple TV. An authorized Amazon playback source remains unavailable. All development and test apps have been removed from the device. The sections below preserve the historical test results.

## Prime Video on Apple TV — 3 December 2026

On the physical Apple TV, **FairPlay POC Build 4** restored the existing Keychain session without another sign-in. For *From Dusk Till Dawn [dt./OV]*, it associated the short navigation identifier and the full GTI with the same selection. Both the detail action and the feature rendition reported `PURCHASE`. The resource check found HLS, key identifiers and a readable FairPlay certificate. This run examined metadata. Native SPC generation is documented separately for an earlier run. An authorized Amazon license transport, an Amazon CKC accepted through that transport, and fully native playback of the purchased movie remain unresolved. [Build 4 device evidence](docs/evidence/2026-12-03-amazon-device-playback-context.md)

The device build used the one-time Xcode override `CURRENT_PROJECT_VERSION=4`. The project default remains Build 1. The archived signed Build 1 is associated with revision `5a76fb5002d75d329ad689aafca5de44568f10fb` based on the Xcode run and reflog. Its embedded provisioning profile expires on **4 December 2026 at 20:02:20 CET**. The rollback archive contains the signed app, checksums and corresponding source state.

The separate Axinom test app played two protected titles in succession on the physical Apple TV. Automated tests confirmed key acceptance, displayable frames, playback progress and focus restoration. Manual verification of picture and sound for both titles was still pending at this historical stage. The earlier successful Amazon movie playback relied on Safari for the session context. [Axinom integration](docs/evidence/2026-12-03-integrated-library-playback.md) · [Corrections and Phase IV handover](docs/evidence/2026-12-03-phase-iv-handover.md)

## Historical project status — 2 December 2026

The `feature/native-device-library` branch integrates device sign-in, session renewal and the paginated Amazon.de purchase library directly into the tvOS app; the complete session is stored in the Keychain. **Native registration and display of the actual library were confirmed on Apple TV:** the user run returned 23 HTTP 200 library responses, and the user saw the cover artwork. An exact native title count was not recorded. The 444 distinct titles across 23 pages were counted in the separate Python reference run. [Native device run evidence](docs/evidence/2026-12-01-native-device-library-live.md)

The interface uses **at most five tiles per row and a dark-blue color palette**. At the user's explicit request, **English descriptions** are preferred. If only a German or other original description is available, it is displayed immediately. Detail requests use `en_US`; library titles and the German marketplace are preserved. Cover cache v2, smaller artwork files and the complete 3:4 presentation remain in place. [Interface changes](docs/evidence/2026-12-01-blue-english-playback-probes.md)

The user confirmed the corrected detail-screen navigation and returned movie/trailer resources on Apple TV. The HLS/FAIRPLAY request for **From Dusk Till Dawn [dt./OV]** returned **HTTP 200 and a URL identified as HLS**. At that stage, the format was identified from the file extension; playlist contents, FairPlay licensing and playback had not yet been tested. The three negative FairPlay indicators meant that the known modern field paths were not found. The Mac diagnostic helper therefore records response structure and playlist key tags for the movie and trailer with the existing Mac session. [Photo assessment and diagnostic command](docs/evidence/2026-12-02-native-hls-live.md)

The source code of the earlier successful Apple TV experiment was recovered and [archived as a reference with checksums](docs/research/2026-12-02-native-fairplay-reference/README.md). It documents the complete SKD identifier as UTF-8 and the license format used in that historical experiment. The old resource request originated dynamically in Safari; it is not an independent request builder for the current device session. Automatic inclusion of purchases hidden in Amazon also remains unresolved. [Hidden-purchase diagnostics](Tools/PrimeDeviceLogin/README.md)

**Verified:** HLS request experiment `36d40ac` passed [107 Swift checks, both tvOS builds and four simulator UI tests](https://github.com/vtxm-h/amazon-tvos-poc/actions/runs/46769609165), including remote-control navigation to both diagnostic buttons and the visible format indicator. These checks use synthetic responses and local UI fixtures; the subsequent real HLS resource response was documented in the user's photo. The Python helpers separately passed **47 offline checks**, including 12 for the new resource and playlist diagnostics. A live run of that new Mac helper was still pending at this stage.

According to the user, the second library traversal in the latest log was deliberately triggered using **Refresh**. Feature playback and the base Prime subscription catalog were not connected. Implementation, test status and access to the existing stable worktree on the development Mac are documented in [Native Prime device sign-in and purchase library](docs/Native-Prime-Device-Library.md).

The [Prime Video on Apple TV project documentation](docs/Prime-Video-Apple-TV.md) brings together sources, experimental setups and device results. In a separate native test build, a purchased Amazon.de movie played with picture and sound on Apple TV, with the Safari-assisted session described above. A reusable context and license source for additional purchases remains unresolved. The following table records the earlier reference-project status.

## Historical status — 27 November 2026

| Check | Status | Result |
| --- | --- | --- |
| OpenFlix source review and macOS build | PASS | Pinned copy built as an arm64 app; ad-hoc signature verified. 621 JavaScript and 70 Rust tests passed. |
| OpenFlix with Amazon account | BLOCKED | The reviewed build stores sign-in session data and writes raw playback and license data to a diagnostic file. |
| Swift playback core and Amazon adapter | PASS | Seven local checks and 23 Amazon adapter checks using isolated test data. The app project uses Swift 5 language mode. |
| Clear HLS stream, macOS CLI | PASS | Manifest HTTP 200, first displayable frame in the player layer, 1080p, playback progress, pause, seek to 30 s and resume. |
| FairPlay test vector, macOS CLI | PASS | Manifest, SPC, license HTTP 200, CKC acceptance, displayable frame, 1080p, playback progress and controls confirmed in three separate processes. The CLI test was muted and windowless. |
| tvOS builds | PASS | Xcode 27.2 (27B52) compiles the app and tests with the simulator SDK and the arm64 app with the device SDK. Both SDKs are version 27.2. Deployment target is tvOS 17.0. |
| Clear HLS stream, tvOS simulator | PASS | App installed and launched. Remote control, first frame at 1.381 s, 1080p, playback progress and return to the menu confirmed in the UI test. |
| Axinom FairPlay entry point, tvOS simulator | PASS | Certificate and test context available; manifest HTTP 200. The app then reports the simulator limitation and remains responsive. |
| Protected hardware playback, initial version | PASS | On Apple TV 4K (3rd generation, tvOS 27.2.1), the user confirmed moving pictures and audible sound. The device log contains SPC, license response and CKC acceptance. |
| Installation of stabilization version | PASS | Signed Personal Team build installed and freshly launched on the paired Apple TV. |
| Stability acceptance on Apple TV, initial build | PASS for startup | The user confirmed playback after selecting a title and several repeated starts with picture and sound. |
| Purchased Amazon.de movie | BLOCKED | No verified, Amazon-authorized way to obtain a title-bound playback context for this client identity. |

Sources and conclusions for the Amazon path are documented in [OpenFlix and Amazon review](docs/OpenFlix-Amazon.md).

The [Amazon context adapter and validation gates](docs/Amazon-Native-Playback.md) document the implemented media handoff and unresolved Prime Video authorization.

The [isolated LWA sign-in probe](docs/Amazon-Auth-Probe.md) documents registration for a separate device client and distinguishes account verification from access to the Prime Video service.

The initial findings, startup sequence, measurements and hardware acceptance matrix are documented in [FairPlay stabilization](docs/FairPlay-Stabilisierung.md).

## Project structure

| Path | Purpose |
| --- | --- |
| [FairPlayPOC.xcodeproj](FairPlayPOC.xcodeproj/project.pbxproj) | tvOS app and shared `FairPlayPOC` scheme |
| [App/FairPlayPOCApp.swift](App/FairPlayPOCApp.swift) | SwiftUI test menu and full-screen AVKit player |
| [App/Playback/PlaybackContext.swift](App/Playback/PlaybackContext.swift) | Provider contract for HLS, application certificate, content ID and license transport |
| [App/Playback/FairPlayKeyHandler.swift](App/Playback/FairPlayKeyHandler.swift) | Public FairPlay APIs for SPC, CKC, key renewal requests and cancellation |
| [App/Playback/NativeVideoPlayer.swift](App/Playback/NativeVideoPlayer.swift) | `AVURLAsset`, session lifetime, `AVPlayerItem`, timing, media formats and cleanup |
| [App/Playback/PlaybackDiagnostics.swift](App/Playback/PlaybackDiagnostics.swift) | Structured events with relative timing, status and numeric error codes |
| [App/Playback/AxinomTestContext.swift](App/Playback/AxinomTestContext.swift) | Public test provider with binary SPC/CKC transport |
| [Tests/EngineProbe.swift](Tests/EngineProbe.swift) | Local checks and muted macOS CLI test using the same playback core |
| [Tests/PlaybackUITests.swift](Tests/PlaybackUITests.swift) | Two simulator checks using the tvOS remote control |

The Axinom provider loads the public evaluation certificate and published test token at runtime. The project keeps the payloads in memory. HTTP transport uses an ephemeral HTTPS session without cookie, credential or URL caches and rejects redirects. Diagnostics do not include URLs, headers, request or response bodies, or `NSError.userInfo`. A separate GET checks the master manifest for the public test vectors. Future providers may allow AVFoundation to access their authorized URL directly. [Axinom test vectors](https://github.com/Axinom/public-test-vectors) · [Axinom AVFoundation integration](https://github.com/Axinom/drm-fairplay-integration-sample) · [FairPlay evaluation certificate](https://docs.axinom.com/services/drm/license-service/fairplay/fairplay-evaluation-certificate)

Apple's test streams and server SDK are available separately. Apple describes the SDK development credentials as inputs for KSM tests using test vectors. Complete client playback requires appropriate playback credentials and a license service. [FairPlay Streaming](https://developer.apple.com/streaming/fps/) · [Apple QA1967](https://developer.apple.com/library/archive/qa/qa1967/_index.html)

## Reproducing the tests on macOS

Run all commands from the project directory. The live test modes require HTTPS access to the public Axinom and GitHub endpoints.

```bash
Scripts/check-local.sh
.build/engine-probe clear
.build/engine-probe fps
.build/engine-probe fps
```

| Event | FPS run 1 (25 Nov) | FPS run 2 (25 Nov) | FPS run 3 (25 Nov) |
| --- | --- | --- | --- |
| Master manifest HTTP 200 | 187 ms | 163 ms | 372 ms |
| Key request and SPC | 366 / 384 ms | 398 / 416 ms | 550 / 563 ms |
| License HTTP 200 and CKC accepted by AVFoundation | 478 / 485 ms | 524 / 534 ms | 658 / 664 ms |
| Item `readyToPlay` and first displayable frame | 615 / 2679 ms | 631 / 2784 ms | 779 / 2878 ms |
| Video dimensions and audio track | 1920 × 1080, 2 channels | 1920 × 1080, 2 channels | 1920 × 1080, 2 channels |
| Pause, seek to 30 s, resume | PASS, up to 32 s | PASS, up to 32 s | PASS, up to 32 s |

Timing is relative to the beginning of each experiment. In all three FPS runs, the source reported a total duration of 734.167 s, and the player reported approximately two seconds of continuous progress before and after the seek. AVFoundation reported the track formats `qavc` and `qaac`. The separate playlist check confirmed HTTP 200, CMAF initialization and Apple FairPlay signaling with SAMPLE-AES for one video and one audio variant. Visible picture and audible sound are verified on the television. An earlier run had stopped at the key identifier. The correction preserves the system-provided SKD string byte for byte before the provider derives the content ID.

The macOS cross-check on 27 November confirmed SPC, license HTTP 200, CKC acceptance at 4.980 s, a displayable frame and 1080p. Pause, seek to 30 s and resume to 32 s worked again.

## Simulator

The first simulator run showed that `AVContentKeySession(keySystem: .fairPlayStreaming)` throws an Objective-C exception on tvOS Simulator 27.2. In the simulator, the app now loads the public test context and manifest and reports `fairplay_unavailable stage=keySession` before creating the session. In the device build, the player continues to add its URL asset to the FairPlay session and passes the native SPC through the Axinom transport to its license service. [Apple on session initialization](https://developer.apple.com/documentation/avfoundation/avcontentkeysession/init%28keysystem%3A%29)

Both UI tests passed in the tvOS 27.2 simulator **Apple TV 4K (4th generation, 1080p)**. Clear video reported approximately two seconds of continuous playback progress after 3.433 s. The observed AAC track had two channels. Audible sound was not tested in the simulator. The Xcode results and measurements are stored locally under `.build/tvos-ui-02.xcresult` and `.build/tvos-simulator-events.log`.

```bash
xcodebuild -version
xcodebuild -showsdks
xcrun simctl list devices available

SIM_ID='<UDID of an Apple TV simulator from the list>'
xcrun simctl bootstatus "$SIM_ID" -b
xcodebuild -project FairPlayPOC.xcodeproj -scheme FairPlayPOC -configuration Debug \
  -destination "platform=tvOS Simulator,id=$SIM_ID" \
  -derivedDataPath "$PWD/.build/DerivedData-tvOS-sim" -parallel-testing-enabled NO test

xcrun simctl install "$SIM_ID" .build/DerivedData-tvOS-sim/Build/Products/Debug-appletvsimulator/FairPlayPOC.app
xcrun simctl launch "$SIM_ID" org.playbacklab.FairPlayPOC
```

## Physical Apple TV 4K

The unsigned build checks the device code separately and produces `.build/DerivedData-tvOS-device/Build/Products/Debug-appletvos/FairPlayPOC.app`. For the live test, Apple TV requires HTTPS access to Axinom and the public test vector on GitHub.

```bash
xcodebuild -project FairPlayPOC.xcodeproj -scheme FairPlayPOC -configuration Debug \
  -destination 'generic/platform=tvOS' \
  -derivedDataPath "$PWD/.build/DerivedData-tvOS-device" CODE_SIGNING_ALLOWED=NO build
xcrun devicectl list devices
```

1. **Pair the device.** Connect the Mac and Apple TV 4K to the same local network. On Apple TV, open **Settings > Remotes and Devices > Remote App and Devices**. On the Mac, open **Xcode > Open Developer Tool > Device Hub** and use **+** to start device pairing. Select Apple TV and enter the code displayed on the television in Xcode. If Xcode requests confirmation, approve it on the device and wait for Apple TV to appear as an available destination. [Apple on pairing in Device Hub](https://developer.apple.com/documentation/xcode/managing-your-simulated-and-physical-devices-in-device-hub)
2. **Sign the app.** Add an Apple Account under **Xcode > Settings > Accounts**. In the **FairPlayPOC > Signing & Capabilities** target, leave automatic signing enabled and select an available development team. Apple also documents the **Personal Team** option for local device testing. Xcode requires an **Apple Development** certificate with its private key, device registration and a development provisioning profile for the device and bundle identifier. Automatic signing can manage this. If `org.playbacklab.FairPlayPOC` cannot be registered, use a unique bundle identifier. [Apple on Personal Team](https://developer.apple.com/help/account/basics/about-your-developer-account) · [Apple on development provisioning](https://developer.apple.com/help/account/provisioning-profiles/create-a-development-provisioning-profile/)
3. **Install.** Run `open -a Xcode FairPlayPOC.xcodeproj`. Select the paired Apple TV as the destination and choose **Run**. Xcode builds, signs, installs and launches the app. The historical device build was installed using automatic Personal Team signing. [Apple on Build and Run](https://developer.apple.com/documentation/xcode/running-your-app-on-simulated-or-physical-devices)
4. **Test FairPlay.** Select **FairPlay-Testvideo** (FairPlay test video) once. The sequence of `player_ready`, `player_presented` and `playback_start_requested` leads to `playback_began` and `playback_progressing` without another button press. Also check CKC acceptance and `first_frame_displayable`. Confirm at least 20 seconds of moving picture and audible sound directly on the television.
5. Pause using the remote control, wait three seconds and confirm that playback time remains unchanged. Seek to approximately 60 s, resume and confirm another five seconds of picture, sound and playback progress. Return to the test menu, start the FairPlay test video again and record whether picture and sound resume.
6. View sanitized events, for example in Console using subsystem `org.playbacklab.FairPlayPOC` and category `experiment`. Record only status, relative timing, visible resolution, available track format and on-device observations. For errors, `a` and `b` indicate the domain group and code; for playback progress, the position and continuous duration in milliseconds; for resolution, width and height; for format events, FourCC and channel count where available. Error groups are 1 for input/HTTP, 2 for URL transport, 3 for AVFoundation, 4 for OSStatus and 0 for other errors.

An Apple TV run is considered a PASS when AVFoundation confirms CKC acceptance and the television shows moving pictures, audible sound and stable playback progress after pausing and seeking. Record the status of each step as PASS, FAIL, BLOCKED or NOT TESTED.

Only perform the equivalent test with a purchased Amazon movie once an Amazon-approved context for this tvOS app is available. The feature must be entitled through the Amazon.de account and should ideally be outside the Prime subscription at the time of measurement. Confirm purchase entitlement, feature playback and device output directly. Record format and channel count only where observed.

## Canonical research baseline

The [research baseline of 28 November 2026](docs/REFERENCE_BASELINE.md) links to the complete forensic audit, the register of 69 evidence IDs and the project reset point. These are historical records; the current project status is stated at the top of this README.

The [3 December 2026 review of the Amazon VOD Kodi forum thread](docs/research/2026-12-03-kodi-amazon-vod-forenbericht.pdf) documents all 80 pages. It contextualizes reports about purchased titles and device registration. An Amazon-supported FairPlay license integration for an independent tvOS app remains unresolved. The original report is in German.

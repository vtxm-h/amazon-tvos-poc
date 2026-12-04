# Native FairPlay Proof of Concept for Apple TV

SwiftUI application with a native tvOS target (tvOS 17 or later). The two original playback buttons each launch a public Axinom HLS test vector. The second vector uses FairPlay Streaming. On Apple TV, both are played in `AVPlayerViewController`.

> **Project status (3 December 2026): paused indefinitely.** This branch documents the earlier proof of concept. The latest saved application and research state is available on [milestone/native-device-library-build4](https://github.com/vtxm-h/amazon-tvos-poc/tree/milestone/native-device-library-build4). Fully native playback of purchased Amazon content has not been demonstrated.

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

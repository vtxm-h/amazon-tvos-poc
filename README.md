# Nativer FairPlay-PoC für Apple TV

SwiftUI-App mit einem echten tvOS-Target ab tvOS 17. Die beiden Wiedergabetasten starten je einen öffentlichen Axinom-HLS-Testvektor. Der zweite Vektor verwendet FairPlay Streaming. Auf Apple TV laufen beide in `AVPlayerViewController`.

## Prime Video auf dem Apple TV am 3. Dezember 2026

Der physische **FairPlay POC Build 4** stellte die bestehende Keychain-Sitzung ohne erneute Anmeldung wieder her. Für *From Dusk Till Dawn [dt./OV]* ordnete er den kurzen Navigationsschlüssel und die vollständige GTI derselben Auswahl zu. Detailaktion und Feature-Rendition meldeten jeweils PURCHASE. Die Ressourcenprüfung fand HLS, Schlüsselkennungen und ein lesbares FairPlay-Zertifikat. Dieser Lauf prüfte Metadaten. Die native SPC-Erzeugung ist separat für einen früheren Lauf belegt. Ein autorisierter Amazon-Lizenztransport, eine auf diesem Weg akzeptierte Amazon-CKC und die vollständig native Wiedergabe des Kauffilms bleiben offen. [Build-4-Gerätebeleg](docs/evidence/2026-12-03-amazon-device-playback-context.md)

Der Gerätebuild verwendete den einmaligen Xcode-Override `CURRENT_PROJECT_VERSION=4`. Der Projektstandard bleibt Build 1. Der gesicherte signierte Build 1 ist anhand von Xcode-Lauf und Reflog der Revision `5a76fb5002d75d329ad689aafca5de44568f10fb` zugeordnet. Sein eingebettetes Profil läuft am **4. Dezember 2026 um 20:02:20 MEZ** ab. Die Rücksicherung enthält die signierte App, Prüfsummen und den zugeordneten Quellstand.

Die separate Axinom-Testapp spielte zwei geschützte Titel nacheinander auf dem physischen Apple TV ab. Schlüsselannahme, darstellbare Frames, Zeitfortschritt und Fokusrückkehr sind automatisiert belegt. Die persönliche Bild- und Tonabnahme beider Titel steht aus. Der historische Amazon-Filmerfolg nutzte Safari für den Sitzungskontext. [Axinom-Integration](docs/evidence/2026-12-03-integrated-library-playback.md) · [Korrekturen und Übergabe an Phase IV](docs/evidence/2026-12-03-phase-iv-handover.md)

## Historischer Projektstand am 2. Dezember 2026

Der Branch `feature/native-device-library` integriert den Geräte-Anmeldeweg, die Sitzungserneuerung und die paginierte Amazon.de-Kaufbibliothek direkt in die tvOS-App; die vollständige Sitzung wird im Schlüsselbund gespeichert. **Native Registrierung und Anzeige der echten Bibliothek sind am Apple TV bestätigt:** Der Nutzerlauf lieferte 23 Bibliotheksantworten mit HTTP 200, und der Nutzer sah die Cover. Eine genaue native Titelzahl wurde nicht erfasst. Die 444 verschiedenen Titel auf 23 Seiten stammen aus dem getrennten Python-Referenzlauf. [Nachweis des nativen Gerätelaufs](docs/evidence/2026-12-01-native-device-library-live.md)

Die aktuelle Oberfläche verwendet **höchstens fünf Kacheln pro Reihe und eine dunkelblaue Farbpalette**. Auf ausdrücklichen Nutzerwunsch werden **englische Beschreibungen** bevorzugt. Ist nur eine deutsche oder andere Originalbeschreibung verfügbar, erscheint sie sofort. Die Detailanfrage verwendet `en_US`; Bibliothekstitel und deutscher Marktplatz bleiben erhalten. Covercache v2, kleinere Bilddateien und die vollständige 3:4-Darstellung bleiben bestehen. [Aktueller Änderungsstand](docs/evidence/2026-12-01-blue-english-playback-probes.md)

Der Nutzer bestätigte die korrigierte Detailbedienung und zurückgegebene Film-/Trailerressourcen auf dem Apple TV. Die aktuelle HLS/FAIRPLAY-Anfrage lieferte für **From Dusk Till Dawn [dt./OV]** **HTTP 200 und eine als HLS erkannte URL**. Das Format wird bislang an der Dateiendung erkannt; Playlist, FairPlay-Lizenz und Filmstart wurden damit noch nicht geprüft. Die drei negativen FairPlay-Anzeigen bedeuten, dass die bekannten modernen Feldpfade nicht gefunden wurden. Der neue Mac-Helfer erfasst deshalb die Antwortstruktur und die Schlüssel-Tags der Playlists für Film und Trailer mit der bereits vorhandenen Mac-Sitzung. [Fotoauswertung und Diagnosebefehl](docs/evidence/2026-12-02-native-hls-live.md)

Der Quellcode des früheren erfolgreichen Apple-TV-Versuchs wurde wiedergefunden und [als Referenz mit Prüfsummen gesichert](docs/research/2026-12-02-native-fairplay-reference/README.md). Damit sind die vollständige SKD-Kennung als UTF-8 und das konkrete Lizenzformat belegt. Der alte Ressourcenrequest kam dynamisch aus Safari und ist noch kein eigenständiger Requestbuilder für die aktuelle Gerätesitzung. Die automatische Übernahme in Amazon ausgeblendeter Käufe ist ebenfalls offen. [Diagnose ausgeblendeter Käufe](Tools/PrimeDeviceLogin/README.md)

**Verifiziert:** Für den HLS-Anfrageversuch `36d40ac` bestanden [107 Swift-Prüfungen, beide tvOS-Builds und vier Simulator-UI-Tests](https://github.com/vtxm-h/amazon-tvos-poc/actions/runs/46769609165), einschließlich der Fernbedienungsnavigation zu beiden Prüftasten und der sichtbaren Formatanzeige. Diese Prüfungen verwenden synthetische Antworten und lokale UI-Fixtures; die anschließende echte HLS-Ressourcenantwort ist im Nutzerfoto belegt. Für die Python-Helfer bestanden separat **47 Offline-Prüfungen**, davon 12 für die neue Ressourcen-/Playlistdiagnose. Ein echter Lauf dieses neuen Mac-Helfers steht noch aus.

Der zweite Bibliotheksdurchlauf im jüngsten Log wurde laut Nutzer bewusst über **Aktualisieren** ausgelöst. Filmstart und Basis-Prime-Katalog sind weiterhin nicht angeschlossen. Umsetzung, Teststand und Öffnen des vorhandenen stabilen Worktrees auf dem Entwicklungsmac stehen in [Native Prime-Geräteanmeldung und Kaufbibliothek](docs/Native-Prime-Device-Library.md).

Die [Projektdokumentation zu Prime Video auf Apple TV](docs/Prime-Video-Apple-TV.md) bündelt Quellen, Versuchsaufbauten und Geräteergebnisse. Im separaten nativen Testbuild lief ein Amazon.de-Kauffilm mit Bild und Ton am Apple TV. Die wiederverwendbare Kontext- und Lizenzquelle für weitere Käufe ist offen. Die folgende Tabelle hält den früheren Stand des Referenzprojekts fest.

## Stand am 27. November 2026

| Prüfung | Status | Ergebnis |
| --- | --- | --- |
| OpenFlix-Quellprüfung und macOS-Build | PASS | Gepinnte Kopie als arm64-App gebaut und Ad-hoc-Signatur geprüft. 621 JavaScript- und 70 Rust-Tests bestanden. |
| OpenFlix mit Amazon-Konto | BLOCKED | Der geprüfte Build speichert Anmeldesitzungsdaten und schreibt rohe Playback- und Lizenzdaten in eine Diagnosedatei. |
| Swift-Playback-Kern und Amazon-Adapter | PASS | Sieben lokale Prüfungen und 23 Amazon-Adapterprüfungen mit isolierten Testdaten. Das App-Projekt verwendet den Swift-5-Sprachmodus. |
| Klarer HLS-Stream, macOS-CLI | PASS | Manifest 200, erster Frame im Player-Layer darstellbar, 1080p, Zeitfortschritt sowie Pause, Sprung auf 30 s und Fortsetzen. |
| FairPlay-Testvektor, macOS-CLI | PASS | Manifest, SPC, Lizenz 200, CKC-Annahme, darstellbarer Frame, 1080p, Zeitfortschritt und Steuerung in drei separaten Prozessen bestätigt. Der CLI-Test war stumm und ohne Fenster. |
| tvOS-Builds | PASS | Xcode 27.2 (27B52) kompiliert App und Tests mit dem Simulator-SDK und die arm64-App mit dem Geräte-SDK. Beide SDKs sind 27.2. Deployment Target ist tvOS 17.0. |
| Klarer HLS-Stream, tvOS-Simulator | PASS | App installiert und gestartet. Fernbedienung, erster Frame bei 1,381 s, 1080p, Zeitfortschritt und Rückkehr ins Menü im UI-Test nachgewiesen. |
| Axinom-FairPlay-Einstieg, tvOS-Simulator | PASS | Zertifikat und Testkontext verfügbar, Manifest HTTP 200. Danach meldet die App die Simulatorgrenze und bleibt bedienbar. |
| Geschützte Hardware-Wiedergabe, Ausgangsversion | PASS | Auf dem Apple TV 4K (3. Generation, tvOS 27.2.1) bestätigte der Nutzer bewegtes Bild und hörbaren Ton. Das Geräteprotokoll enthält SPC, Lizenzantwort und CKC-Annahme. |
| Installation der Stabilisierungsversion | PASS | Signierter Personal-Team-Build auf dem gekoppelten Apple TV installiert und frisch gestartet. |
| Stabilitätsabnahme auf Apple TV, Ausgangsbuild | PASS für den Start | Der Nutzer bestätigte den Start nach einer Auswahl und mehrere Wiederholungen mit Bild und Ton. |
| Gekaufter Film von Amazon.de | BLOCKED | Für diese Client-Identität fehlt ein belegter, von Amazon autorisierter Bezug eines titelgebundenen Wiedergabekontexts. |

Quelle und Schlussfolgerungen zum Amazon-Pfad stehen in [OpenFlix- und Amazon-Prüfung](docs/OpenFlix-Amazon.md).

Der [Amazon-Kontextadapter und seine Prüfgates](docs/Amazon-Native-Playback.md) dokumentieren die implementierte Medienübergabe und die noch offene Prime-Video-Autorisierung.

Die [isolierte LWA-Anmeldeprobe](docs/Amazon-Auth-Probe.md) enthält die Registrierungsschritte für einen eigenen Geräteclient und trennt die Account-Prüfung von Prime-Video-Dienstzugriff.

Ausgangsbefund, Startreihenfolge, Messwerte und die Hardware-Abnahmematrix stehen in [FairPlay-Stabilisierung](docs/FairPlay-Stabilisierung.md).

## Projekt

| Pfad | Aufgabe |
| --- | --- |
| [FairPlayPOC.xcodeproj](FairPlayPOC.xcodeproj/project.pbxproj) | tvOS-App und geteiltes Scheme `FairPlayPOC` |
| [App/FairPlayPOCApp.swift](App/FairPlayPOCApp.swift) | SwiftUI-Testmenü und AVKit-Vollbildplayer |
| [App/Playback/PlaybackContext.swift](App/Playback/PlaybackContext.swift) | Provider-Vertrag für HLS, App-Zertifikat, Content-ID und Lizenztransport |
| [App/Playback/FairPlayKeyHandler.swift](App/Playback/FairPlayKeyHandler.swift) | Öffentliche FairPlay-APIs für SPC, CKC, Key-Erneuerungsanfragen und Abbruch |
| [App/Playback/NativeVideoPlayer.swift](App/Playback/NativeVideoPlayer.swift) | `AVURLAsset`, Session-Lebensdauer, `AVPlayerItem`, Zeitmessung, Medienformate und Bereinigung |
| [App/Playback/PlaybackDiagnostics.swift](App/Playback/PlaybackDiagnostics.swift) | Strukturierte Ereignisse mit relativer Zeit, Status und numerischen Fehlercodes |
| [App/Playback/AxinomTestContext.swift](App/Playback/AxinomTestContext.swift) | Öffentlicher Testprovider mit binärem SPC/CKC-Transport |
| [Tests/EngineProbe.swift](Tests/EngineProbe.swift) | Lokale Prüfungen und stummer macOS-CLI-Test mit demselben Playback-Kern |
| [Tests/PlaybackUITests.swift](Tests/PlaybackUITests.swift) | Zwei Simulatorprüfungen über die tvOS-Fernbedienung |

Der Axinom-Provider lädt das öffentliche Evaluierungszertifikat und den publizierten Testtoken zur Laufzeit. Das Projekt hält die Nutzdaten im Speicher. Der HTTP-Transport verwendet eine flüchtige HTTPS-Session ohne Cookie-, Credential- und URL-Cache und lehnt Weiterleitungen ab. Die Diagnostik übernimmt weder URLs noch Header, Request- oder Response-Inhalte oder `NSError.userInfo`. Für die öffentlichen Vektoren prüft ein separater GET das Master-Manifest. Künftige Provider können AVFoundation direkt auf ihre autorisierte URL zugreifen lassen. [Axinom-Testvektoren](https://github.com/Axinom/public-test-vectors) · [Axinom AVFoundation-Integration](https://github.com/Axinom/drm-fairplay-integration-sample) · [FairPlay-Evaluierungszertifikat](https://docs.axinom.com/services/drm/license-service/fairplay/fairplay-evaluation-certificate)

Apples Teststreams und Server-SDK sind separat verfügbar. Apple beschreibt die SDK-Entwicklungsnachweise als Eingaben für KSM-Tests mit Testvektoren. Für eine komplette Client-Wiedergabe sind passende Wiedergabenachweise und ein Lizenzdienst erforderlich. [FairPlay Streaming](https://developer.apple.com/streaming/fps/) · [Apple QA1967](https://developer.apple.com/library/archive/qa/qa1967/_index.html)

## Reproduzieren auf dem Mac

Alle Befehle laufen im Projektverzeichnis. Für die beiden Live-Läufe braucht der Prozess HTTPS-Zugriff auf die öffentlichen Axinom- und GitHub-Endpunkte.

```bash
Scripts/check-local.sh
.build/engine-probe clear
.build/engine-probe fps
.build/engine-probe fps
```

| Ereignis | FPS-Lauf 1 (25.11.) | FPS-Lauf 2 (25.11.) | FPS-Lauf 3 (25.11.) |
| --- | --- | --- | --- |
| Master-Manifest 200 | 187 ms | 163 ms | 372 ms |
| Schlüsselanfrage und SPC | 366 / 384 ms | 398 / 416 ms | 550 / 563 ms |
| Lizenz HTTP 200 und CKC von AVFoundation akzeptiert | 478 / 485 ms | 524 / 534 ms | 658 / 664 ms |
| Item `readyToPlay` und erster darstellbarer Frame | 615 / 2679 ms | 631 / 2784 ms | 779 / 2878 ms |
| Darstellung und Audiospur | 1920 × 1080, 2 Kanäle | 1920 × 1080, 2 Kanäle | 1920 × 1080, 2 Kanäle |
| Pause, Sprung auf 30 s, Fortsetzen | PASS, bis 32 s | PASS, bis 32 s | PASS, bis 32 s |

Die Zeitangaben beginnen jeweils beim Start des Versuchs. In allen drei FPS-Läufen meldete die Quelle 734,167 s Gesamtdauer und der Player rund zwei Sekunden kontinuierlichen Fortschritt vor und nach dem Sprung. AVFoundation meldete die Spurformate `qavc` und `qaac`. Die separate Playlist-Prüfung bestätigte für je eine Video- und Audio-Variante HTTP 200, CMAF-Initialisierung und die Apple-FairPlay-Signalisierung mit SAMPLE-AES. Die sichtbare Bild- und hörbare Tonausgabe wird auf dem Fernseher bestätigt. Ein früherer Lauf hatte bei der Schlüssel-ID abgebrochen. Die Korrektur erhält die vom System gelieferte SKD-Zeichenfolge bytegetreu, bevor der Provider die Content-ID ableitet.

Die macOS-Gegenprobe am 27. November bestätigte SPC, Lizenz HTTP 200, CKC-Annahme bei 4,980 s, einen darstellbaren Frame und 1080p. Pause, Sprung auf 30 s und Fortsetzen bis 32 s funktionierten erneut.

## Simulator

Der erste Simulatorlauf zeigte, dass `AVContentKeySession(keySystem: .fairPlayStreaming)` auf tvOS Simulator 27.2 eine Objective-C-Ausnahme wirft. Die App lädt im Simulator jetzt den öffentlichen Testkontext und das Manifest und meldet `fairplay_unavailable stage=keySession`, bevor sie die Session anlegt. Im Gerätebuild fügt der Player sein URL-Asset weiterhin der FairPlay-Session hinzu und reicht den nativen SPC über den Axinom-Transport an deren Lizenzdienst. [Apple zur Session-Initialisierung](https://developer.apple.com/documentation/avfoundation/avcontentkeysession/init%28keysystem%3A%29)

Beide UI-Tests bestanden im tvOS-27.2-Simulator **Apple TV 4K (4. Generation, 1080p)**. Das klare Video meldete nach 3,433 s rund zwei Sekunden kontinuierlichen Wiedergabefortschritt. Die beobachtete AAC-Spur hatte zwei Kanäle. Hörbarer Ton wurde im Simulator nicht geprüft. Xcode-Befund und Messwerte liegen lokal unter `.build/tvos-ui-02.xcresult` und `.build/tvos-simulator-events.log`.

```bash
xcodebuild -version
xcodebuild -showsdks
xcrun simctl list devices available

SIM_ID='<UDID eines Apple-TV-Simulators aus der Liste>'
xcrun simctl bootstatus "$SIM_ID" -b
xcodebuild -project FairPlayPOC.xcodeproj -scheme FairPlayPOC -configuration Debug \
  -destination "platform=tvOS Simulator,id=$SIM_ID" \
  -derivedDataPath "$PWD/.build/DerivedData-tvOS-sim" -parallel-testing-enabled NO test

xcrun simctl install "$SIM_ID" .build/DerivedData-tvOS-sim/Build/Products/Debug-appletvsimulator/FairPlayPOC.app
xcrun simctl launch "$SIM_ID" org.playbacklab.FairPlayPOC
```

## Physisches Apple TV 4K

Der unsignierte Build prüft den Gerätecode separat und erzeugt `.build/DerivedData-tvOS-device/Build/Products/Debug-appletvos/FairPlayPOC.app`. Für den Live-Test benötigt Apple TV HTTPS-Zugriff auf Axinom und den öffentlichen Testvektor auf GitHub.

```bash
xcodebuild -project FairPlayPOC.xcodeproj -scheme FairPlayPOC -configuration Debug \
  -destination 'generic/platform=tvOS' \
  -derivedDataPath "$PWD/.build/DerivedData-tvOS-device" CODE_SIGNING_ALLOWED=NO build
xcrun devicectl list devices
```

1. **Koppeln.** Mac und Apple TV 4K ins gleiche lokale Netz bringen. Auf Apple TV **Einstellungen > Fernbedienungen und Geräte > Remote-App und Geräte** öffnen. Am Mac **Xcode > Open Developer Tool > Device Hub** öffnen und über **+** die Gerätekopplung starten. Apple TV auswählen und den am TV angezeigten Code in Xcode eingeben. Falls Xcode zur Bestätigung auffordert, am Gerät freigeben und warten, bis Apple TV als verfügbares Ziel erscheint. [Apple zur Kopplung im Device Hub](https://developer.apple.com/documentation/xcode/managing-your-simulated-and-physical-devices-in-device-hub)
2. **Signieren.** In **Xcode > Settings > Accounts** einen Apple Account hinzufügen. Im Target **FairPlayPOC > Signing & Capabilities** automatische Signierung aktiviert lassen und ein verfügbares Entwicklungsteam auswählen. Apple dokumentiert für lokale Gerätetests auch **Personal Team**. Xcode benötigt ein **Apple Development**-Zertifikat mit privatem Schlüssel, die Geräte-Registrierung und ein Entwicklungsprofil für dieses Gerät und den Bundle Identifier. Xcode kann das bei der automatischen Signierung verwalten. Falls `org.playbacklab.FairPlayPOC` nicht registrierbar ist, einen eindeutigen Bundle Identifier verwenden. [Apple zum Personal Team](https://developer.apple.com/help/account/basics/about-your-developer-account) · [Apple zur Entwicklungsbereitstellung](https://developer.apple.com/help/account/provisioning-profiles/create-a-development-provisioning-profile/)
3. **Installieren.** `open -a Xcode FairPlayPOC.xcodeproj` ausführen. Das gekoppelte Apple TV als Ziel auswählen und **Run** ausführen. Xcode baut, signiert, installiert und startet die App. Der aktuelle Geräte-Build wurde mit automatischer Personal-Team-Signierung installiert. [Apple zu Build und Run](https://developer.apple.com/documentation/xcode/running-your-app-on-simulated-or-physical-devices)
4. **FairPlay prüfen.** **FairPlay-Testvideo** einmal wählen. Die Sequenz aus `player_ready`, `player_presented` und `playback_start_requested` führt ohne weiteren Tastendruck zu `playback_began` und `playback_progressing`. Zusätzlich CKC-Annahme und `first_frame_displayable` prüfen. Auf dem Panasonic mindestens 20 s bewegtes Bild und hörbaren Ton direkt bestätigen.
5. Mit der Fernbedienung pausieren, drei Sekunden warten und prüfen, dass die Zeit stehen bleibt. Auf ungefähr 60 s springen, weiterlaufen lassen und weitere fünf Sekunden Bild, Ton und Zeitfortschritt bestätigen. Zurück ins Testmenü gehen, das FairPlay-Testvideo neu starten und den erneuten Bild-/Tonstart vermerken.
6. Bereinigte Ereignisse anzeigen lassen, etwa in Console mit dem Subsystem `org.playbacklab.FairPlayPOC` und der Kategorie `experiment`. Nur Status, relative Zeiten, sichtbare Auflösung, verfügbares Spurformat und die Vor-Ort-Beobachtungen notieren. `a` und `b` bedeuten bei Fehlern Domänengruppe und Code, bei Zeitfortschritt Position und kontinuierliche Dauer in Millisekunden, bei Auflösung Breite und Höhe und bei Formatereignissen FourCC und ggf. Kanäle. Fehlergruppen sind 1 Eingabe/HTTP, 2 URL-Transport, 3 AVFoundation, 4 OSStatus, 0 sonstige.

Ein Testlauf gilt auf Apple TV als PASS, wenn AVFoundation die CKC bestätigt und auf dem Panasonic bewegtes Bild, hörbarer Ton sowie stabiler Fortschritt nach Pause und Sprung zu sehen sind. Den Status je Schritt als PASS, FAIL, BLOCKED oder NOT TESTED erfassen.

Für den Amazon-Kauffilm denselben Gerätetest erst mit einem von Amazon für diese tvOS-App freigegebenen Kontext durchführen. Der gekaufte Hauptfilm sollte über das Amazon.de-Konto berechtigt und zum Messzeitpunkt idealerweise außerhalb des Prime-Abos sein. Kaufberechtigung, Hauptfilm und Geräteausgabe vor Ort bestätigen. Format und Kanäle nur bei vorhandenen Beobachtungen eintragen.

## Kanonischer Forschungsstand

Der [Forschungsstand vom 28. November 2026](docs/REFERENCE_BASELINE.md) verlinkt den vollständigen forensischen Audit, das Register mit 69 Evidenz-IDs und den Reset Point für die Fortsetzung. Das native tvOS-Projekt bleibt aktiv.

Die [Auswertung des Kodi-Forenthreads zu Amazon VOD vom 3. Dezember 2026](docs/research/2026-12-03-kodi-amazon-vod-forenbericht.pdf) dokumentiert alle 80 Seiten. Sie ordnet die Berichte über gekaufte Titel und Geräteregistrierung ein. Ein von Amazon unterstützter FairPlay-Lizenzzugang für eine eigenständige tvOS-App bleibt offen.

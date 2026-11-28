# FairPlay-Stabilisierung auf Apple TV 4K

## Ausgangslage und Befund

Der Nutzer bestätigte mit der Ausgangsversion geschütztes Axinom-HLS im eigenen Player auf Apple TV 4K (3. Generation), tvOS 27.2.1, am Panasonic TX-55LZW1004. Bewegtes Bild und hörbarer Ton waren vorhanden. Das Geräteprotokoll zeigt SPC bei 2453 ms, Lizenz HTTP 200 bei 2539 ms und CKC-Annahme bei 4171 ms. Danach meldete es `playback_paused a=0`, ein darstellbares Bild und später `player_ready`. Die Bestätigung durch den Nutzer belegt die tatsächliche Ausgabe.

Das Projektverzeichnis hat keine Git-Metadaten. Der vor der Änderung gesicherte Quellstand liegt mit SHA-256-Prüfsummen unter `.build/stabilization-baseline`. Die beiden Referenzrepos waren zu Beginn sauber. Die Projektkonfiguration enthielt bereits die funktionierende automatische Entwicklungssignierung.

Der frühere Ablauf ging vom Tastendruck über Kontext, Manifest-Vorabprüfung und `AVURLAsset` zur FairPlay-Session. Der Player setzte den Delegate auf einer seriellen Queue, registrierte das Asset, hielt Session und Handler und beobachtete das Item vor dem Einsetzen. Der vorhandene Handler erzeugte SPC, übermittelte ihn über den Axinom-Transport und reichte die CKC bei AVFoundation ein. Als das Item eingesetzt war, setzte der Player `hasItem` und rief sofort `play()` auf. SwiftUI öffnete über `hasItem` asynchron das Vollbild. Item-Status, Wartezustand, Zeitverlauf, Anzeige und Medienformate wurden getrennt beobachtet. Ein Fehler am Item erzeugte einen Logeintrag. Für den Start fehlten eine Ende-zu-Ende-Frist und ein sichtbarer Fehlerzustand mit Bereinigung.

| Beobachtung | Belegt | Offen |
| --- | --- | --- |
| Erster FairPlay-Start blieb in der Warteanzeige | Der bisherige Code konnte ohne Ende-zu-Ende-Timeout im Start hängen. Der Netzwerktransport hatte separate Fristen pro HTTP-Aufruf. | Für diesen Versuch fehlen die letzten Ereignisse. Der Abbruchpunkt zwischen Kontext, Manifest, Schlüssel und Player ist unbekannt. |
| Zweiter Tastendruck startete das Bild | Der einzige App-Startbefehl kam vor `readyToPlay` und der Präsentation. Im erfolgreichen Lauf meldete der Player nach CKC-Annahme zunächst Pause an Position null. | Ob AVKit, AVFoundation oder ein anderer Zustandswechsel den Startbefehl zurücksetzte, ist mit dem alten Log nicht belegbar. |
| Klarer Stream lief zwischen den geschützten Versuchen | Das ist die beobachtete Reihenfolge. Beide Starts erzeugten jeweils ein neues Asset. Der FairPlay-Start erzeugte seine eigene Session. | Aus dem Ablauf folgt keine Abhängigkeit des geschützten Starts von einem klaren Stream. |

`first_video_frame` der Ausgangsversion kam aus KVO von `AVPlayerViewController.isReadyForDisplay`. Das Signal bedeutet, dass der erste Videoframe zur Anzeige bereitsteht. Es ist kein Zähler decodierter Frames. Die neue Benennung lautet `first_frame_displayable`. Im klaren Simulatorlauf erschien sie vor dem expliziten Startbefehl. `playback_began` misst den ersten kleinen Zeitfortschritt anhand von zwei Media-Time-Samples. `playback_progressing` misst anschließend mehr als ungefähr zwei Sekunden zusammenhängenden Zeitfortschritt. Bild und Ton am Fernseher werden vor Ort beurteilt. [Apple zur Anzeige-Bereitschaft](https://developer.apple.com/documentation/avkit/avplayerviewcontroller/isreadyfordisplay) · [Apple zur Wiedergabebereitschaft](https://developer.apple.com/documentation/avfoundation/controlling-the-transport-behavior-of-a-player)

## Gezielte Änderungen

| Datei | Änderung |
| --- | --- |
| [FairPlayPOCApp.swift](../App/FairPlayPOCApp.swift) | Sichtbarer Fortschritts- und Fehlerzustand im Menü. Der UIKit-Host meldet `viewDidAppear` für die konkrete Vollbildinstanz. AVKit steuert weiterhin die Fernbedienung. Das Schließen wird der passenden Wiedergabe zugeordnet. |
| [NativeVideoPlayer.swift](../App/Playback/NativeVideoPlayer.swift) | Erst `readyToPlay`, dann Präsentation, dann genau ein App-Startbefehl pro Auswahl. Das Einsetzen des Items startet die Vorbereitung. Die Startfrist endet nach messbarem Medienzeitfortschritt oder bei beobachtetem explizitem Pausieren nach Eintritt in `playing`. Fehler und die 45-s-Frist bereinigen den laufenden Versuch. Veraltete Rückrufe werden über die Lauf-ID verworfen. |
| [PlaybackDiagnostics.swift](../App/Playback/PlaybackDiagnostics.swift) | Ereignisse für Auswahl, Manifest- und Asset-Start, Session, Item- und Spielerzustände, Präsentation, Startbefehl, Zeitfortschritt und Bereinigung. |
| [EngineProbe.swift](../Tests/EngineProbe.swift) | Zwei lokale Prüfungen für Ablauf einer Frist und einen fehlgeschlagenen Manifest-Versuch nach einem Neustart. |
| [PlaybackUITests.swift](../Tests/PlaybackUITests.swift) | Der klare Start wartet auf gemessenen Fortschritt. Der Test umfasst den nativen Player, Pause/Fortsetzen und Rückkehr. Der FairPlay-Test prüft weiterhin Manifest und Simulatorgrenze. |

`FairPlayKeyHandler.swift`, `PlaybackContext.swift`, `AxinomTestContext.swift` und die Xcode-Build-Einstellungen entsprechen dem Ausgangsstand. Bereitschaft folgt dem öffentlichen AVPlayerItem-Status. Es gibt keine Wartebedingung auf ein separates CKC-Callback und keine erneuten Startbefehle nach einer Pause. Ob das geschützte Asset auf der Hardware vor dem einzigen `play()` zuverlässig bereit wird, ist der entscheidende neue Versuch. Die macOS-Gegenprobe erreichte CKC und `readyToPlay` über die unveränderte Lizenzkette vor `play()`.

Das Logfeld `a` bei `item_status_changed` enthält 0 unbekannt, 1 bereit oder 2 fehlgeschlagen. Bei `time_control_status_changed` enthält es 0 pausiert, 1 wartend oder 2 spielend. Bei `playback_rate_changed` ist `a` die Rate × 1000. `b` enthält 1 explizit gesetzte Rate, 2 Setzen fehlgeschlagen, 3 Audio-Unterbrechung, 4 Hintergrund oder 0 sonstiger Grund. `pause_command_observed` signalisiert eine explizite Ratenänderung auf null während eines laufenden Versuchs. AVPlayer gibt dabei keine Identität des Auslösers an. Der UI-Test kennt die Herkunft durch seinen eigenen Fernbedienungsbefehl. Bei `startup_timed_out` nennt `stage` den noch offenen Abschnitt, `a` den Item-Status, falls vorhanden, und `b` den Playerzustand. Das Einstiegslog unterscheidet Schlüsselanfrage, SPC, Lizenzantwort und CKC-Annahme. Die Diagnostik protokolliert feste Kategorien, relative Zeit und Zahlenwerte.

## Validierung und Gerätetest

- **PASS** Xcode 27.2 baut die App mit tvOS Simulator SDK 27.2 und arm64 tvOS SDK 27.2. Der Gerätebuild wurde für das gekoppelte Apple TV mit dem vorhandenen Personal Team signiert.
- **PASS** Sieben lokale Swift-Prüfungen, einschließlich Frist, Fehlermeldung und frischem Versuch.
- **PASS** Zwei UI-Tests in der finalen Suite. Im ersten klaren Lauf wurde das Item bei 756 ms bereit, der Controller erschien bei 1744 ms, der Startbefehl folgte im selben Schritt und die Medienzeit schritt bei 1852 ms erstmals voran. Im erweiterten Lauf gab es nach einer einzigen Auswahl zunächst Zeitfortschritt, dann einen Pausebefehl per Fernbedienung und erst nach dem zweiten Play/Pause-Tastendruck wieder Zeitfortschritt. Rückkehr und Bereinigung wurden gemessen. FairPlay-Simulatorgrenze weiterhin **PASS**. Ergebnis und App-Ereignisse liegen unter `.build/stabilization-controls.xcresult` und `.build/stabilization-controls-events.log`.
- **PASS** Geschützter Axinom-Vektor im stummen macOS-Probe: SPC 575 ms, Lizenz HTTP 200 bei 678 ms, CKC-Annahme 707 ms, Item bereit und Startbefehl 828 ms, Zeitfortschritt 1459 ms, 1080p, Pause, Sprung auf 30 s und Fortsetzen bis 32 s.
- **PASS** Signiertes Bundle auf dem physischen Apple TV installiert und App mit beendetem Vorgängerprozess neu gestartet. Der Startvorgang bestätigt die Installation und das Öffnen der App.

### Abnahme der aktualisierten Fassung am Fernseher

| Test | Stand | Handlung und Sollbefund |
| --- | --- | --- |
| A Kaltstart | NOT TESTED | App vollständig beenden und neu öffnen. Einmal **FairPlay-Testvideo** wählen. Bewegtes Bild und Ton beginnen ohne weiteren Tastendruck. Bei einem Fehler den sichtbaren Schritt und die letzten Diagnoseereignisse festhalten. |
| B Wiederholte Starts | NOT TESTED | Fünfmal aus dem Menü starten. Jeweils Bild und Ton und genau einen `playback_start_requested` pro Auswahl erfassen. |
| C Wechsel der Modi | NOT TESTED | Klar → geschützt → klar und geschützt → klar → geschützt prüfen. Beide Modi beginnen unabhängig. |
| D Bedienung | NOT TESTED | Im geschützten Stream pausieren, fortsetzen, vor- und zurückspringen sowie ins Menü zurückkehren. Zeitfortschritt und Bild/Ton nach der Interaktion beobachten. |
| E Bereinigung | NOT TESTED | Geschützten Stream schließen und erneut starten. `cleanup_completed` und danach eine neue Session mit erfolgreichem Start beobachten. |
| F Fehlererholung | PASS lokal, NOT TESTED am Gerät | Lokale Test-Provider prüfen Frist und protokollierten Manifest-Fehler. Einen echten Fehlschlag am Gerät mit Schritt, Fehleranzeige und anschließendem normalem Wiederholungsversuch dokumentieren, sofern er auftritt. |

Den Stand je Versuch mit sichtbarem Bild, hörbarem Ton, Zeitverlauf und den zugehörigen Ereignissen festhalten. Der frühere Hardwareerfolg gilt als Ausgangsnachweis. Die Stabilitätsabnahme erfordert die aktualisierte Version auf dem Gerät.

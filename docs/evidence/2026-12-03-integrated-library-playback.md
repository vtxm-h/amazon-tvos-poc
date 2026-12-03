# Geschützte Wiedergabe aus der Bibliothek am Apple TV

Am 3. Dezember 2026 spielte die Debug-App **Axinom Library Test** auf einem physischen Apple TV 4K der dritten Generation mit tvOS 27.2.1 zwei geschützte Axinom-Testfilme nacheinander ab. Der abschließende XCUITest mit Xcode 27.2 dauerte 34,910 Sekunden und bestand. Ausgangsbasis war der lokale Detached HEAD `5a182e2` auf dem Stand von `origin/feature/native-device-library`, einschließlich der bereits vorhandenen Arbeitskopie-Änderungen.

## Was der Gerätetest gemessen hat

Der Test öffnete mit der Fernbedienung **Am Rand der Gezeiten**, wählte im Detail **Abspielen**, beendete die Wiedergabe, kehrte zur Kachel zurück und wiederholte den Ablauf mit **Archiv aus Glas**. Die beiden lokalen Titel stehen für einen geschützten CMAF-Vektor und einen geschützten HLS-Transportstream. Die Testbibliothek verwendet ausschließlich die veröffentlichten Axinom-Medien und deren Lizenzdienst.

Beide Auswahlen durchliefen `LibraryView`, `LibraryTitleView`, `LibraryCatalog.playbackSelection`, `TitlePlaybackSession`, `AxinomTestContext`, den vorhandenen `NativeVideoPlayer` und `FairPlayKeyHandler`. Pro Titel prüfte XCTest den verfügbaren Kontext, das geladene Manifest, Apples Schlüsselannahme-Callback, die Vollbildpräsentation, den ersten darstellbaren Frame und mindestens zwei Sekunden fortschreitende Playerzeit. Anschließend prüfte XCTest die abgeschlossene Bereinigung, den Wiedergabestopp und den Fokus auf der ursprünglichen Kachel. Eine Person hat bei diesem Lauf weder Bild noch Ton am angeschlossenen Fernseher beurteilt.

Die separate App verwendet `org.playbacklab.AxinomLibraryTest`, der UI-Test-Runner `org.playbacklab.AxinomLibraryUITests.xctrunner`. Beide haben eigene tvOS-Entwicklungsprofile bis zum 10. Dezember 2026. Die drei vorher installierten PlaybackLab-Apps behielten ihre Kennungen und Buildnummern. Die SHA-256-Prüfsummen der drei ursprünglichen lokalen Profile und der Fingerabdruck der verwendeten Signieridentität stimmten vor und nach der Installation überein.

## Hypothesen und Befunde

| Test | Ausgangsbeobachtung und Kontrolle | Variation und erwartetes Signal | Ergebnis |
| --- | --- | --- | --- |
| T01 Detailaktionen | Der bisherige Detailparser las Anzeigetext und Formate. ScriptGods Antwort und der gemessene DE-Kauftitel enthielten zusätzlich `playbackActions`. | Material, Kauf, Abo, Leihe, fehlende Metadaten und mehrere Angebote variieren. Jedes Feld soll genau seiner Aktion zugeordnet bleiben. | Bestätigt. Der Parser bewahrt die Liste eines zugeordneten Titels im Sitzungsspeicher auf. Fehlende Felder bleiben unbekannt. Die Auswahl eines Angebots erfolgt weiterhin beim zuständigen Dienst. |
| T02 Titelidentität | In den acht geprüften ScriptGod-Aktionen und im deutschen Kaufbericht galt `playbackId == offerAsin`. Die Katalog- und Videoquellenkennung wichen davon ab. | Eine passende Kennung einem anderen Feld zuweisen, eine widersprüchliche ASIN ergänzen oder die Edition wechseln. Erwartet wird die Trennung von Katalog-, Editions- und Angebotsbezug. | Ein Treffer konnte zuvor einen Widerspruch verdecken. Swift und Python prüfen widersprüchliche bekannte Felder zuerst. Unbestätigte Zuordnungen liefern keine verwertbare Aktionsliste. Die App leitet aus Kennungsgleichheit keine Lizenzfreigabe ab. |
| T03 Watch-Session | Der positive Feature-Abruf für **From Dusk Till Dawn [dt./OV]** lieferte auf der Mac-Registrierung HLS und das direkte Zertifikatsfeld. | Der bereits ausgeführte Vergleich ergänzte nur eine lokale Watch-Session-ID. Erwartet wurde eine Änderung an einem bekannten Sitzungsfeld. | Für diesen Titel und Abruf widerlegt. Der lokale Bericht vom 03.12., 07:08 MEZ, enthält zweimal HTTP 200 beim ersten Versuch und zwei vollständige Schemata. Beide enthielten null erkannte Sitzungsfelder und keinen nichtleeren Handoff. Die zweite Berichtsdatei war bytegleich. |
| T04 Ressourcenparser | Diagnose und Kontextprovider lasen dieselben Mediendaten mit getrenntem Code. Kontrollen waren das gemessene Legacy-Layout und die verschachtelte VOD-Form mit synthetischen Testwerten. | Dieselben Antwortbytes an beide Schnittstellen geben. Default-Auswahl, fremden Key, fehlendes oder doppeltes Zertifikat und Ressourcenfehler einzeln variieren. | 13 Paritätsfälle bestanden. Beide lesen dieselbe Medienauswahl, Schlüsselmenge und Zertifikatsstruktur. Auch ein einzelnes eindeutiges Legacy-Set ohne expliziten Default wird erkannt. Die Diagnose kann vorhandene Felder bei einer Ablehnung anzeigen. Der Provider verwirft den Start. |
| T05 Lebenszyklus | Vorhandene Tests deckten neue und wiederholte Auswahl, abgelaufenen Kontext, Token-Erneuerung sowie Abmeldung bei laufendem Abruf ab. | A, B und nochmals A bei ausstehendem Abruf auswählen. Eine alte Antwort und ein verspätetes Schließen dürfen die neue Auswahl nicht beeinflussen. | Bestätigt. Der neue Test prüft die Identität jedes einzelnen Versuchs. Die Detailansicht schließt bei Titelwechsel auch die aktive Hauptfilmsitzung. |
| T06 Integration | Der bisherige separate FairPlay-Test bewies die Engine. Offen war die Wiedergabe aus der app-eigenen Bibliotheksnavigation. | Der erste geschützte Titel ist die Kontrolle. Ein zweiter Titel mit eigenem geschütztem Testmaterial muss nach dem Stopp einen neuen Schlüssel annehmen und fortschreiten. | Auf dem physischen Apple TV für beide Titel bestanden. Der stumme Mac-Kontrolllauf zeigte ebenfalls je eine neue SPC, Lizenz-HTTP 200, Schlüsselannahme, darstellbaren Frame, Zeitfortschritt und Stopp. Der Simulator prüft die gemeldete FairPlay-Grenze und spielt als zweite Auswahl eine ungeschützte Kontrolle ab. |
| T07 Amazon-Hauptfilm | Die DE-Gerätesitzung erreichte nach dokumentiertem Nutzertest HLS, lesbares DER, Schlüsselkennung und eine lokal erzeugte SPC. Der Kauftitel meldete `PURCHASE` und `consumable=true`. Der frühere Hauptfilmerfolg beruhte auf einer eigenen Safari-gebundenen Sitzung. | Ein vollständiger Test braucht einen vom Dienst für genau diesen Client, Titel, Markt und diese Sitzung zugelassenen SPC-zu-CKC-Transport. Ein positiver Lauf muss Schlüsselannahme und anschließende Wiedergabe liefern. | Offen. Der vorhandene Metadatenversuch mit der zusätzlich angeforderten Lizenzressource meldete `PRS.InvalidRequest` ohne SPC. Für den Geräteclient liegt kein zugelassener Lizenztransport vor. Für einen Amazon-Hauptfilm wurden in diesem Durchlauf weder eine CKC angefordert noch Medien abgespielt. |

Die echte Gerätebibliothek verwendet `PrimeDeviceClient` für Konto, Käufe, Details und Ressourcen. Der Trailer besitzt bereits einen eigenen AVFoundation-Einstieg. Für einen Hauptfilm muss ein zugelassener Dienst die Auswahl mit einem gültigen `AmazonIssuedVOD`, dem zum Zertifikat und Schlüssel passenden Content-Identifier und einem sitzungsgebundenen Lizenztransport verbinden. `AmazonPlaybackContextProvider` und die Titelsitzung können dieses Ergebnis prüfen und an den Player geben. Die App übergibt der realen Kaufbibliothek derzeit keinen solchen Hauptfilmprovider.

## Veränderte Dateien und lokale Prüfungen

| Bereich | Dateien |
| --- | --- |
| App und Auswahl | `App/FairPlayPOCApp.swift`, `App/Library/LibraryCatalog.swift`, `App/Library/LibraryTitleView.swift`, neu `App/Library/AxinomLibraryFixture.swift` |
| Amazon-Parser | `App/AmazonService/PrimeDeviceDetails.swift`, `App/AmazonService/PrimeDevicePlayback.swift`, `App/Playback/AmazonPlaybackContext.swift`, neu `App/Playback/AmazonResourceResponse.swift` |
| Build | `FairPlayPOC.xcodeproj/project.pbxproj`, `Scripts/check-local.sh`, `Scripts/check-prime-device-client.sh` |
| Swift-Prüfungen | `Tests/AmazonContextChecks.swift`, `Tests/EngineProbe.swift`, `Tests/LibraryUITests.swift`, `Tests/PrimeDeviceDetailsChecks.swift`, `Tests/TitlePlaybackSessionChecks.swift`, neu `Tests/Fixtures/PrimeDetailActions.json` |
| Python | `Tools/PrimeDeviceLogin/prime_playback_inspect.py` und `test_prime_playback_inspect.py` im selben Verzeichnis |
| Nachweise | Dieser Bericht und der Verweis im vorherigen Zertifikatsbericht |

`bash Scripts/check-local.sh unit` bestand mit 139 Prüfungen, darunter 43 Amazon-Adapterfälle. Die separate Swift-Vertragssuite bestand 14 von 14, die LWA- und Gate-1B-Prüfungen 11 und 25 Fälle. Die Python-Suite bestand 72 von 72. Die vor Arbeitsbeginn vorhandenen Änderungen an den Vertragstests, der Python-Dokumentation und dem älteren Nachweis sind im Worktree erhalten.

Der vollständige tvOS-27.2-Simulatorlauf bestand alle 13 UI-Tests in 259,947 Sekunden. Im ersten Durchlauf hatte AVKit einen Menü-Druck zum Ausblenden der Bedienelemente verbraucht. Zwei ältere Tests zur Katalogpaginierung setzten eine feste Fokusposition und eine bereits sichtbare Kachel voraus. Die korrigierten Tests bedienen die tatsächliche Fokuszeile und scrollen zur Kachel. Beide Paginierungsfälle bestanden zusätzlich auf dem 1080p-Simulator. Der reguläre Release-Build für tvOS kompilierte mit der ursprünglichen Bundle-ID. Die auf dem Gerät installierte Axinom-App ist ein separat signierter Debug-Build.

Lokale Ergebnisbundles sind `.build/axinom-physical-final.xcresult` und `.build/axinom-sim-final.xcresult`. Das bereinigte Mac-Protokoll liegt in `.build/axinom-mac-final.log`.

## Geräteprüfung wiederholen

Für die Sicht- und Hörprüfung am Fernseher **Axinom Library Test** über das App-Symbol öffnen. **Am Rand der Gezeiten** auswählen, **Abspielen** drücken, bewegtes Bild und hörbaren Ton prüfen, mit Zurück den Player und die Detailansicht verlassen. Bei sichtbaren AVKit-Bedienelementen kann der erste Druck diese ausblenden. Den gleichen Ablauf für **Archiv aus Glas** wiederholen.

Der automatisierte Lauf verwendet das vorhandene Projekt und die separaten Kennungen. `TV_UDID` bezeichnet den verbundenen Apple TV, `DEVELOPMENT_TEAM` das bereits verwendete Apple-Entwicklerteam.

```sh
xcodebuild -project FairPlayPOC.xcodeproj -scheme FairPlayPOC -configuration Debug \
  -destination "platform=tvOS,id=$TV_UDID" -derivedDataPath .build/AxinomDeviceFinal \
  -parallel-testing-enabled NO \
  PLAYBACK_DEBUG_APP_ID=org.playbacklab.AxinomLibraryTest \
  PLAYBACK_DEBUG_UI_TEST_ID=org.playbacklab.AxinomLibraryUITests \
  'INFOPLIST_KEY_CFBundleDisplayName=Axinom Library Test' DEVELOPMENT_TEAM="$DEVELOPMENT_TEAM" \
  -only-testing:FairPlayPOCUITests/LibraryUITests/testLibraryAxinomPlaybackLifecycle test
```

## Herangezogene Implementierungen

- ScriptGod `01d93d5`, insbesondere die publizierten Detailantworten, Ressourcenabruf und lokale Watch-Session. [ScriptGod](https://github.com/ScriptGod1337/amazon-vod-fireos/tree/01d93d5d63a8795814a77299890abb601b7c131a)
- Sandmann79 im lokalen Legacy-Archiv, auf `master` und im Zweig `new_endpoints` bei `a6f2af5`. Der letzte Pfad bindet Web-Metadaten an Widevine. [Legacy](https://github.com/Sandmann79/xbmc/tree/ef3dad0de3e274a28ea4130bb5bf15144792afaf) · [master](https://github.com/Sandmann79/xbmc/blob/master/plugin.video.amazon-test/resources/lib/playback.py) · [new_endpoints](https://github.com/Sandmann79/xbmc/blob/a6f2af55b7c969c68bf553ceae2d75962843d9ae/plugin.video.amazon-test/resources/lib/playback.py)
- Feenichs `b442344` für die Zuordnung von Titel und Wiedergabeaktion. OpenFlix `bd3a403` für den Ressourcenparser und den sitzungsgebundenen FairPlay-Transport. [Feenichs](https://github.com/Feenichs/plugin.video.amazon-test/blob/b44234416b4faa6e527c24d6eef72299840cad27/resources/lib/webplayback.py) · [OpenFlix](https://github.com/puppe1990/openflix/tree/bd3a403ecfce06dfbe64a110fa158916b283096a)
- Lokaler Handover `RESET_POINT_PRIME_OBERFLAECHE_II.md`, archivierte erfolgreiche Apple-TV-Implementierung, bestehender Axinom-Player, Swift-Geräteclient und Python-Prüfwerkzeuge. [Archivierter Referenzlauf](../research/2026-12-02-native-fairplay-reference/README.md) · [Bisherige Gerätemessungen](2026-12-03-native-certificate-result-and-preview.md)

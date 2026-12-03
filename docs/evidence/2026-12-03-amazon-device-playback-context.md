# Amazon-Kaufkontext auf dem physischen Apple TV

Am 3. Dezember 2026 lieferte die bestehende Apple-TV-Registrierung für **From Dusk Till Dawn [dt./OV]** eine zugeordnete Kaufaktion und FairPlay-Metadaten für den Hauptfilm. Die Korrektur eines Fehlers bei der Titelzuordnung wurde auf demselben Gerät bestätigt. Für den Produktionspfad gilt Ergebnis **C**. Keine der geprüften Implementierungen weist einen für diesen Geräteclient zugelassenen Amazon-Lizenztransport nach. Eine Ablehnung einer echten Lizenzanfrage durch Amazon wurde bei diesem Test ebenso wenig beobachtet wie die Annahme eines Schlüssels.

## Gerätemessung

FairPlay POC lief als signierter Debug-Build auf einem Apple TV 4K. Der eng begrenzte Einstieg in derselben App verwendete die bestehende Keychain-Registrierung, den regulären Swift-Geräteclient und dessen Detail- und Feature-Anfragen. Ein bereits vorhandener Mac-Bibliotheksexport lieferte die beiden öffentlichen Titelkennungen für genau einen Filmeintrag. Konto, Startkonfiguration, Detail und Ressourcen kamen beim Test vom Apple TV. Die vollständige Gerätebibliothek wurde dafür nicht erneut abgerufen.

| Beobachtung | Build 3 vor der Korrektur | Build 4 nach der Korrektur |
| --- | --- | --- |
| Bestehende Geräteanmeldung | Startup HTTP 200 | Startup HTTP 200, ohne erneute Anmeldung |
| Detail | HTTP 200. Die zurückgegebene `titleId` war exakt die volle GTI aus dem gewählten Bibliothekseintrag. Die App meldete `title_mismatch`. | HTTP 200. Detail dem gewählten Titel zugeordnet, genau eine Feature-Aktion, `PURCHASE`, `consumable=true`. |
| Unabhängige Ressourcenanfrage | HTTP 200. Hauptfilm und Titel zugeordnet, ausgewählte Berechtigung `PURCHASE`. | Dieselbe Zuordnung und Berechtigung bei HTTP 200. |
| Medienvorbereitung | Legacy-URL-Set mit HLS, Schlüsselkennungen und als DER lesbarem FairPlay-Zertifikat | Gleicher Befund |
| Sitzung und Wiedergabe | Kein nichtleerer Wert am geprüften Handoff-Pfad | Gleicher Befund. Keine SPC erzeugt, keine Lizenz angefragt, keine CKC angenommen, kein Amazon-Film gestartet. |

Build 2 hatte zunächst nur einen allgemeinen Metadatenfehler gemeldet. Build 3 trennte die HTTP-Antwort vom lokalen Identitätsvergleich. Vor der Korrektur fiel auch der neue Python-Gegenversuch durch. Build 4 verwendet wieder den regulären HTTP-Transport. Der Debug-Einstieg protokolliert nur fest definierte Kategorien, Zähler und Statuswerte. Der frühere Nutzerbefund einer lokal erzeugten SPC auf dem Apple TV gehört zum damaligen Test. [Vorheriger Zertifikats- und SPC-Befund](2026-12-03-native-certificate-result-and-preview.md)

## H01 bis H05

| Hypothese und Kontrolle | Kleinste Variation und erwartetes Signal | Befund |
| --- | --- | --- |
| H01. Die bisherige Metadatengrenze könnte auf die Mac-Registrierung beschränkt sein. Kontrolle war der gespeicherte Mac-Befund zum selben Film und Zertifikatsprofil. | Denselben Film mit der Apple-TV-Registrierung prüfen. Ein Unterschied an HLS, Zertifikat, zugeordnetem Angebot oder Handoff wäre sichtbar. | Die Gerätebefunde zu HLS, Zertifikat, Schlüsseln und geprüftem Handoff stimmen überein. Das Kaufangebot ist jetzt direkt auf dem Apple TV sowohl im Detail als auch in der Ressourcenantwort bestätigt. Weitere Sitzungsmerkmale außerhalb der geprüften Pfade bleiben offen. |
| H02. Ein fachlich passendes Feld kann vorhanden sein, obwohl ein Parser es übersieht. Kontrollen waren das gemessene Legacy-Layout und die verschachtelte VOD-Fixture. | Rendition, unbekanntes Geschwisterfeld am Zertifikat, alternative Schreibweise von Ressourcenfehlern, Nullwerte und konkurrierende Zertifikate einzeln variieren. Nur ein eindeutiger Wert darf gelten. | Bestätigt. Der gemeinsame Parser erkennt die ausgewählte Berechtigung, beide untersuchten Schreibweisen der relevanten Ressourcenfehler und das direkte Zertifikat mit unabhängigem Zusatzfeld. Bei konkurrierenden Zertifikaten bleibt die Auswahl gesperrt. Unbekannte Felder werden nicht nach beliebigen Token durchsucht. |
| H03. Die App kann eine korrekte Antwort selbst vom ausgewählten Titel trennen. Kontrolle war die Kurzkennung im Detailaufruf. | In der Antwort die exakte GTI desselben Eintrags, eine fremde GTI, einen zweiten widersprüchlichen Bezeichner oder eine GTI ohne bekannte Zuordnung einsetzen. | Auf dem Gerät reproduziert und behoben. Swift und Python akzeptieren das gemessene Kennungspaar. Bekannte Widersprüche gewinnen auch bei einem zweiten exakten Treffer. Eine unbekannte GTI allein bindet kein Angebot. Die vorhandenen Fixture-Tests für Kontowechsel durch Abmeldung, Erneuerung, Ablauf, erneute Auswahl und verspätete Ergebnisse bestanden. |
| H04. Die historische VOD-Antwort und der heutige Gerätepfad könnten denselben nutzbaren Kontext liefern. Positivkontrolle war der archivierte Safari-gestützte Amazon-Start. | Identische bereinigte Medienantworten an Diagnose und Kontextprovider übergeben. Anbieterangaben mit abweichender GTI oder Trailer-Material in den Rohdaten kombinieren. | Für die unterstützten Formen sind Manifest, Zertifikat und ausgewählter Schlüssel strukturell lesbar. Ein erkannter Widerspruch bei Titel oder Material stoppt den Kontextaufbau. Der Legacy-Gerätetest liefert keinen Nachweis für die Sitzungs- und Lizenzvoraussetzungen des Safari-Falls. |
| H05. Ein geprüfter Anbieter könnte einen autorisierten FairPlay-Lizenztransport für die vorhandene Registrierung liefern. | Herkunft der erfolgreichen Lizenz gegen Client, Konto und Titel des heutigen Ressourcenabrufs prüfen. Erfolgskriterium wäre ein anwendbarer Dienstvertrag und anschließend eine von AVFoundation akzeptierte CKC. | Ergebnis C. Die positive Amazon-Referenz benutzte die Autorisierung der Safari-Sitzung. Die Kodi-Referenzen verwenden Widevine. Axinom autorisiert seine Testmedien. Keiner dieser Fälle stellt den gesuchten Transport für die bestehende Registrierung bereit. Ob Amazon ihn anderweitig anbietet, bleibt offen. |

## Welche Referenz was belegt

- Im archivierten Lauf mit **Die purpurnen Flüsse** sah der Nutzer auf dem angeschlossenen Fernseher bewegtes Bild und hörte Ton. Der Apple TV erzeugte die eigene SPC. Der damalige Anbieter ordnete die erfolgreiche Lizenztransaktion über Titel, Envelope, Handoff und die angemeldete Safari-Sitzung zu. Die lokalen Wartefristen belegen keine serverseitige Gültigkeit. [Archivierte Implementation und Ergebnis](../research/2026-12-02-native-fairplay-reference/README.md)
- ScriptGod bei `01d93d5` liefert die Referenz für Android-Geräteregistrierung, Titelaktion und Legacy-Ressourcen. Seine archivierte Trailer-Antwort enthält bei der ausgewählten Rendition `FREE` und übereinstimmende Kurzkennungen. Das ist eine Kontrolle für die Struktur. [ScriptGod](https://github.com/ScriptGod1337/amazon-vod-fireos/tree/01d93d5d63a8795814a77299890abb601b7c131a)
- Sandmann79 Legacy und master verwenden in den geprüften Playerpfaden Widevine. Der Zweig `new_endpoints` und Feenichs ordnen Web-Playback-Metadaten einer Auswahl zu und führen sie zu Widevine. [Legacy](https://github.com/Sandmann79/xbmc/blob/ef3dad0de3e274a28ea4130bb5bf15144792afaf/plugin.video.amazon-test/resources/lib/playback.py) · [master](https://github.com/Sandmann79/xbmc/blob/master/plugin.video.amazon-test/resources/lib/playback.py) · [new_endpoints](https://github.com/Sandmann79/xbmc/blob/a6f2af55b7c969c68bf553ceae2d75962843d9ae/plugin.video.amazon-test/resources/lib/playback.py) · [Feenichs](https://github.com/Feenichs/plugin.video.amazon-test/blob/b44234416b4faa6e527c24d6eef72299840cad27/resources/lib/webplayback.py)
- OpenFlix bei `bd3a403` verwendet den Ressourcenrequest des offiziellen Players und einen dazugehörigen Web-Sitzungskontext. Die Swift-App und die Python-Inspektion verwenden eigene Geräteregistrierungen. Der Geräteclient bestätigt jetzt eine konkrete Kaufauswahl aus Detail und Ressourcen. Der lokale Client kann die Lizenzberechtigung dafür nicht selbst ausstellen. [OpenFlix](https://github.com/puppe1990/openflix/tree/bd3a403ecfce06dfbe64a110fa158916b283096a)
- Die vorhandene Axinom-Integration ist die physische Positivkontrolle für Bibliothek, Titelsitzung und Player. Im aktuellen Metadatentest war kein neuer Playerlauf erforderlich. Der frühere Watch-Session-Vergleich wurde als bestehendes Ergebnis herangezogen. [T01 bis T07](2026-12-03-integrated-library-playback.md)

## Änderungen und ausgeführte Regressionen

| Bereich | Geänderte Dateien in diesem Durchlauf |
| --- | --- |
| Apple-TV-Prüfung | `App/FairPlayPOCApp.swift` |
| Titel und Ressourcen | `App/AmazonService/PrimeDeviceDetails.swift`, `App/AmazonService/PrimeDevicePlayback.swift`, `App/Playback/AmazonResourceResponse.swift`, `App/Playback/AmazonPlaybackContext.swift` |
| Swift-Fixtures und Regressionen | `Tests/PrimeDeviceDetailsChecks.swift`, `Tests/PrimeDevicePlaybackChecks.swift`, `Tests/AmazonContextChecks.swift` |
| Python | `Tools/PrimeDeviceLogin/prime_playback_inspect.py`, `Tools/PrimeDeviceLogin/test_prime_playback_inspect.py` |
| Nachweis | Dieser Bericht |

`bash Scripts/check-local.sh unit` bestand alle 146 Prüfungen. Darunter waren 48 Amazon-Adapterfälle, 13 Geräte-Sitzungsprüfungen, 9 Detailprüfungen und 12 Ressourcengruppen. Die separate Swift-Vertragssuite bestand 14 von 14, die LWA- und Gate-1B-Prüfungen 11 und 25. Die Python-Suite bestand 73 von 73. Xcode erstellte den signierten tvOS-Debug-Build 4 erfolgreich. Die bereinigten Geräteprotokolle der beiden Vergleichsläufe liegen lokal in `.build/device-context-build-3.txt` und `.build/device-context-live.txt`.

## Installation und Wiederherstellung

FairPlay POC wurde über die bestehende Installation aktualisiert. Der installierte Stand ist Version 0.1.0, Build 4, Bundle-ID `org.playbacklab.FairPlayPOC`, Team `S4Z5FH29J4`. Basis des neuen Builds ist der uncommittete Arbeitsstand über `5a182e2`. Die App wurde nicht deinstalliert. Die Geräteanmeldung blieb nutzbar. Es wurde kein Datencontainer exportiert oder gelöscht. Die vier anderen PlaybackLab-Installationen behielten ihre Buildnummern. Alle fünf vorhandenen lokalen Entwicklungsprofile hatten nach dem Update dieselben SHA-256-Prüfsummen. Das eingebettete Profil ist bytegleich mit Build 1. Die ursprüngliche Signieridentität ist vorhanden.

Der vorherige signierte Xcode-Gerätebuild 0.1.0 (1), sein App- und Projektquellstand sowie die Prüfsummen liegen lokal außerhalb des Buildcaches in `FairPlayPOC-Rollback.local/`. Xcode-Gerätelauf und Worktree-Reflog ordnen ihn der Revision `5a76fb5002d75d329ad689aafca5de44568f10fb` zu. Die installierte App meldete Build 1, enthielt jedoch keine ausgelesene Git-Revision. Die Signatur der gesicherten App und ihre Dateien wurden geprüft. Für eine Rückkehr lässt sich die gesicherte App über dieselbe Bundle-ID installieren. Ihr vorhandenes Entwicklungsprofil läuft am **4. Dezember 2026 um 20:02:20 MEZ** ab.

## Nächste Entscheidung

Eine weitere Geräteprüfung der Lizenzstufe setzt einen von Amazon oder einem autorisierten Anbieter für diesen Client, Titel, Markt und diese Sitzung vorgesehenen Kontextlieferanten einschließlich SPC-zu-CKC-Transport voraus. Mit diesem Lieferanten ist der konkrete Test ein Start desselben Hauptfilms aus der Bibliothek über `LicenseTransport`, gefolgt von beobachteter Schlüsselannahme, erstem darstellbaren Frame und Zeitfortschritt am Apple TV. Die Lebensdauer eines solchen Amazon-Kontexts und das Ergebnis eines echten Lizenzaufrufs sind offen.

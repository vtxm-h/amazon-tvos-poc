# Fünf Spalten, Dunkelblau, englische Beschreibungen und Ressourcenprüfungen

Stand: 1. Dezember 2026. Ausgangspunkt: `776fdefc8bd58624e4145d0cabea8800e96f9c86` auf `feature/native-device-library`. Swift-Codecommit: `46eaf676c583a07401367537db22a050ec8e1188`.

## Nutzerkorrekturen

- Sechs Filme pro Reihe sind zu viel; maximal fünf sind gewünscht.
- Die gemeinsame Oberflächenfarbe soll in Richtung Dunkelblau gehen.
- Die gelesenen deutschen Beschreibungstexte sind dem Nutzer qualitativ unzureichend. Englisch ersetzt deshalb Deutsch als bevorzugte Beschreibungssprache.
- Trailer sollen angebunden werden; der fehlende Filmstart bleibt ein Ziel.
- **Die Farbe Lila** ist ein konkret benannter, bei Amazon ausgeblendeter Kauf, der in unserer Bibliothek erscheint. Weitere Fälle sind noch nicht exakt identifizierte Star-Wars-Bonusfilme aus einer gekauften Box.

Die frühere Klarstellung bleibt gültig: Der zweite vollständige Bibliotheksdurchlauf im Nutzerlog wurde bewusst über **Aktualisieren** ausgelöst.

## Oberfläche und Beschreibungen

`LibraryView` begrenzt das responsive Raster auf fünf Spalten. Kleinere verfügbare Breiten können weiterhin weniger Spalten zeigen. `LibraryStyle` in `LibraryPoster.swift` definiert nun marineblaue Hintergrundfarben, hellblaue Akzente und blau abgestimmte Sekundärtexte und Bedienelemente. Die echten Bilddateien, 3:4-Rahmen und Cachelogik werden dadurch nicht verändert. Zwei bestehende UI-Testabläufe wurden an die neue Zeilengrenze angepasst.

`PrimeDeviceDetails` fordert `en_US` mit `Accept-Language: en-US,en;q=0.9` an. Der Bibliotheksabruf verwendet weiter `de_DE`. Beide verwenden den deutschen Diensthost; das Konto bleibt dem DE-Marktplatz zugeordnet. Die Antwortüberschrift des englischen Detailabrufs ersetzt nicht den gespeicherten Bibliothekstitel.

`LibrarySynopsis` bevorzugt verlässlich englische Texte aus der Detailantwort, danach entsprechende Bibliothekstexte. Wenn kein Text ausreichend sicher als Englisch erkannt wird, bleibt der unveränderte Originaltext über **Originalbeschreibung anzeigen** erreichbar. Es gibt keine Übersetzung und keine Änderung der Amazon-Kontosprache. Die vier Sprachprüfungen kontrollieren englische Präferenz aus beiden Quellen, Priorität innerhalb derselben Sprache, erhaltene deutsche/französische Originale und fehlende oder kurze Texte.

## Film- und Trailerressourcen

Die neue Datei `PrimeDevicePlayback.swift` setzt einen konkreten Request nach ScriptGod um:

```text
POST https://atv-ps-eu.amazon.de/cdp/catalog/GetPlaybackResources
videoMaterialType=Feature oder Trailer
asin=<ID des gewählten Titels>
deviceDrmOverride=CENC
deviceStreamingTechnologyOverride=DASH
deviceVideoCodecOverride=H264
deviceVideoQualityOverride=HD
```

Der Body ist leer. Header, registrierte Geräte-ID, DE-Marketplace und weitere Parameter folgen dem Referenzprofil. `PrimeDeviceClient` ergänzt den aktuellen Bearer, erneuert ihn bei einem HTTP 401 höchstens einmal und verwirft Antworten aus einer inzwischen abgemeldeten Sitzung. Die bestehende Freigabe für authentifizierte Metadaten-GETs wurde dafür um genau diesen POST-Pfad mit leerem Body ergänzt.

**Wiedergabe prüfen** ruft Feature-Ressourcen für Filme oder Folgen ab. **Trailer prüfen** erscheint für Filme oder Staffeln nur bei einem echten booleschen `isTrailerAvailable: true` in der jeweiligen Detailantwort. Beide Aktionen sind als Prüfungen bezeichnet. Es wird kein funktionierender Play-Button vorgetäuscht: Der neue Code lädt weder Medien noch Lizenzen und startet keinen Player.

Das Ergebnis unterscheidet HTTP-Fehler, explizites `PRS.NoRights`, sonstige Ressourcenfehler, erkennbare Ressourcen und unbekannte Antworten. Die Diagnose enthält ausschließlich fest definierte Zustände: Material, HTTP-Status, Manifestformat und die Anwesenheit bestimmter FairPlay-/Handoff-Felder. Ein HLS-Dateiname oder ein vorhandenes Feld allein gilt nicht als funktionsfähiger FairPlay-Kontext. Da der Request ausdrücklich DASH/CENC anfordert, ist ein zurückgegebenes DASH-Manifest erwartbar und kein Nachweis einer Ablehnung von HLS oder FairPlay.

### Quellen und verbleibende Verbindung

- [ScriptGod AmazonApiService.kt, Revision 01d93d5](https://github.com/ScriptGod1337/amazon-vod-fireos/blob/01d93d5d63a8795814a77299890abb601b7c131a/app/src/main/java/com/scriptgod/fireos/avod/api/AmazonApiService.kt): `getDetailInfo`/`parseDetailInfo`, `isTrailerAvailable`, `getPlaybackInfo` und `extractManifestUrl`.
- [ScriptGod DetailActivity.kt](https://github.com/ScriptGod1337/amazon-vod-fireos/blob/01d93d5d63a8795814a77299890abb601b7c131a/app/src/main/java/com/scriptgod/fireos/avod/ui/DetailActivity.kt): Trailer für Filme und Staffeln; dieselbe Titel-ID mit Material `Trailer`.
- [ScriptGod PlayerActivity.kt](https://github.com/ScriptGod1337/amazon-vod-fireos/blob/01d93d5d63a8795814a77299890abb601b7c131a/app/src/main/java/com/scriptgod/fireos/avod/ui/PlayerActivity.kt): Standardmaterial `Feature`, auch für Folgen.
- Der vorhandene Apple-Kontextadapter `App/Playback/AmazonPlaybackContext.swift` verarbeitet eine andere Antwortform mit `vodPlaybackUrls.result`, FairPlay-Zertifikat, Schlüsselkennungen und an die Sitzung gebundenem Lizenzaufruf. Der neue Android-Ressourcenrequest erzeugt diesen Apple-Kontext nicht automatisch.

Offen ist die konkrete Verbindung der registrierten Gerätesitzung zum titelbezogenen Apple-Ressourcen- und Lizenzabruf. Aus dieser Implementierungslücke wird keine Amazon-seitige Ablehnung des Kontos oder fehlende Berechtigung abgeleitet. AVFoundation-Player und FairPlay-Schlüsselhandler bleiben unverändert.

## Ausgeblendete Käufe untersuchen

Der neue Python-Befehl folgt mit der vorhandenen lokalen Gerätesitzung der bereits geprüften Bibliothekspagination:

```bash
python3 Tools/PrimeDeviceLogin/prime_device_login.py library-visibility \
  --match-title "Die Farbe Lila" --match-title "Star Wars"
```

Er sammelt bereinigte Bibliotheksfilter sowie Status- und Aktionsstruktur der passenden Titelmodelle in einem gesonderten Bericht. Ein Titelname dient nur zur Auswahl der Diagnoseprobe, niemals als Produktfilter. Der zusätzliche Star-Wars-Begriff erfasst mögliche Bonusfilme im selben Durchlauf; er markiert nicht sämtliche passenden Filme als ausgeblendet und erzeugt keine zusätzlichen Abrufe.

Die Diagnose übernimmt keinen geratenen Ausblendestatus. Insbesondere bedeutet ein vorhandenes `removeAction` nur, dass die Antwort eine solche Aktion enthält. Der Befehl führt diese Aktion nicht aus. Ein fehlendes Feld belegt weder Sichtbarkeit noch Unsichtbarkeit. [Verwendung und Ausgabe](../../Tools/PrimeDeviceLogin/README.md)

## Prüfung

Der [erste macOS-/tvOS-Prüflauf für `46eaf67`](https://github.com/vtxm-h/amazon-tvos-poc/actions/runs/46748988806) bestand unter Xcode 26.6 mit 106 Swift-Prüfungen sowie Simulator- und Gerätebuild. Die Swift-Prüfgruppen umfassen 61 bestehende, 6 Authentifizierungs-, 6 Bibliotheks-, 11 Sitzungs-, 9 Cache-, 4 Detail-, 4 Sprach- und 5 Ressourcenprüfungen.

Von den beiden UI-Tests bestand zunächst die native Anmeldeansicht. Der Navigationstest scheiterte am Vergleich der Kartenmittelpunkte: 590,36 gegenüber 548,5 bei einer Toleranz von 20 Punkten. Das Raster verwendet `.top` als Ausrichtung; die Korrektur in `f85b53fccb49e4066ad7600f349d1be231ff8014` vergleicht deshalb die Oberkanten. Die Prüfung der zweiten Zeile, der Fokusbewegung und der Rückkehr aus den Filmdetails bleibt bestehen. Anwendungscode, Player und Authentifizierung wurden für diese Testkorrektur nicht geändert.

Der [abschließende Prüflauf für `f85b53f`](https://github.com/vtxm-h/amazon-tvos-poc/actions/runs/46750704882) bestand unter Xcode 26.6 vollständig: 106 Swift-Prüfungen, Simulatorbuild, unsignierter Gerätebuild und beide UI-Tests. Das Protokoll enthält zweimal `BUILD SUCCEEDED`, `Executed 2 tests, with 0 failures` und `TEST SUCCEEDED`. Die UI-Fälle sind `testAmazonAccountOffersNativeCredentialForm` und `testMovieGridRestoresFocusAfterBack`.

Die lokal ausgeführten Python-Prüfungen des Diagnosehelfers bestanden mit **35 von 35 Tests**, darunter acht neue Fälle für gezielte Modellerfassung, Filterformen, Ausgabe ohne Token/URLs/Parameterwerte, normale Filterlabels, Wiederholung des Berichts, unvollständige Traversierung, geschützte Ausgabedateien, Sitzungserneuerung und ausgewiesene Erfassungsgrenzen. Die Antworten sind synthetisch; kein Test fragt das Amazon-Konto ab.

Die neue Oberfläche, die englischen Live-Detailantworten, die Feature-/Trailer-Ressourcenantworten und der Ausblendvergleich wurden in diesem Arbeitslauf noch nicht mit dem Nutzerkonto auf dem physischen Apple TV beziehungsweise Entwicklungsmac ausgeführt.

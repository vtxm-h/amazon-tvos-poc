# Coverformate, Cache v2 und zusätzliche Details, 1. Dezember 2026

## Neues Nutzerprotokoll

Der Nutzer lieferte ein weiteres Xcode-Protokoll und bestätigte problemloses Scrollen in der Film- und Serienbibliothek. Er berichtete weiter kurze Bildhaltung im Cache, beschnitten wirkende Cover, fehlende Detaildaten und gemischte Beschreibungssprachen. Play-Button und Basis-Prime-Katalog waren weiterhin nicht verbunden.

Das Protokoll enthält `startup http=200`, anschließend zwei Gruppen aus Initial- und Folgeseiten der Bibliothek mit HTTP 200. Der Nutzer stellte klar, dass die zweite Gruppe durch bewusstes **Aktualisieren** ausgelöst wurde. Daraus wird kein automatischer Neuabruf beim Scrollen abgeleitet. Ein Reload-Guard oder eine Änderung des automatischen Bibliotheksabrufs gehört nicht zu dieser Nachbesserung.

Vor Startup sind in diesem Ausschnitt weder Login noch neue Registrierung zu sehen. Das ist ein Indiz für die Wiederverwendung einer vorhandenen Sitzung. Das Protokoll enthält weder eine Build-Kennung noch einen gesonderten Nachweis eines vollständigen Prozessneustarts. Eine native Token-Erneuerung ist in diesem Ausschnitt ebenfalls nicht enthalten.

Zwei `NSURLErrorDomain`-Fehler mit Code `-1001` betreffen die unten aufgeführten öffentlichen Bildadressen. Die Bibliotheksanfragen selbst lieferten HTTP 200. Die beiden Bildtimeouts belegen eine Überschreitung der jeweiligen Anforderungszeit; ihre genaue Netzwerkursache wurde dadurch nicht bestimmt. Systemmeldungen zu XPC, Tastatur, Pixeltransfer und Snapshots werden hier nicht pauschal als harmlos oder als Ursache des Coverfehlers eingeordnet.

## Öffentliche Bildproben

Die zwei im Nutzerprotokoll genannten Originale wurden öffentlich abgerufen. Bildgröße und Format wurden mit Pillow aus den Dateien gelesen. Anschließend wurden genau für diese beiden Adressen kleinere Varianten mit `._SX720_.jpg` geprüft.

| Probe | Original | Originalgröße | Originalbytes | Geprüfte kleinere Variante | Größe der Variante | Bytes der Variante | Variantenabruf |
| --- | --- | --- | ---: | --- | --- | ---: | --- |
| 1 | [Originalbild 1](https://m.media-amazon.com/images/S/pv-target-images/ef3a431666d2c4c38de6848936944f72320a112760ea0f3dcaf2ccbbff7b1b83.jpg) | 1920 × 2560, 3:4 | 5.186.643 | [720-Pixel-Variante 1](https://m.media-amazon.com/images/S/pv-target-images/ef3a431666d2c4c38de6848936944f72320a112760ea0f3dcaf2ccbbff7b1b83._SX720_.jpg) | 720 × 960, 3:4 | 187.481 | HTTP 200 |
| 2 | [Originalbild 2](https://m.media-amazon.com/images/S/pv-target-images/e23d0f396ddd8889b120b9c93fa11316aeff1950e230628e129cdb822e844cb8.jpg) | 2250 × 3000, 3:4 | 4.688.713 | [720-Pixel-Variante 2](https://m.media-amazon.com/images/S/pv-target-images/e23d0f396ddd8889b120b9c93fa11316aeff1950e230628e129cdb822e844cb8._SX720_.jpg) | 720 × 960, 3:4 | 79.180 | HTTP 200 |

Beide Proben sind Hochkantbilder. Ein 2:3-Rahmen mit füllender Skalierung kann ein 3:4-Bild seitlich beschneiden. Diese Messung unterstützt die Änderung zu vollständiger Darstellung in einem 3:4-Rahmen. Sie belegt keine Verteilung der Bildformate in der gesamten Kaufbibliothek. Die Bilddateien werden nicht in das Repository aufgenommen.

## Umsetzung der Nachbesserung

### Bilder und Cache

- Echte Bibliothekstitel verwenden einen 3:4-Rahmen und `scaledToFit`; alle Bildinhalte bleiben sichtbar. Die Demokarten behalten 2:3.
- `titleImageUrls.POSTER` wird vor generischen Bildern bevorzugt. `BOX_ART`, `COVER` und `LEGACY` werden anhand ihres Namens nicht einem konkreten Seitenverhältnis zugeordnet.
- Der gemeinsame Bitmapcache verwaltet zuletzt verwendete Bilder mit einem Budget von 96 MiB. Der Dateicache hält verkleinerte Bilder statt großer Originaldateien und ist auf 128 MiB begrenzt. Bestehende Originaldateien werden beim Lesen umgewandelt; tvOS darf Cachedateien weiterhin freigeben.
- Höchstens vier Bildtransfers beginnen gleichzeitig. Eine Zeitüberschreitung wird einmal wiederholt; anschließend verhindert eine kurze Wartefrist sofortige Wiederholungen derselben Kachel.
- Die geprüfte URL-Umformung wird nur auf passende öffentliche `m.media-amazon.com/images/S/pv-target-images/`-Adressen mit 64-stelligem Bildhash angewendet. Antwortet die kleinere Variante mit HTTP 400 oder 404, wird das Original verwendet. Andere Bildadressen bleiben unverändert.
- Eigene Diagnosezeilen kennzeichnen `poster_cache version=2` und melden aggregierte Cache-, Transfer- und Bildformwerte. Bibliotheksdiagnosen melden die Verteilung ausgewählter Bildfelder und vorhandener Metadaten, ohne Titel oder Bildadressen auszugeben.

### Details und Sprache

Der Bibliotheksparser liest Jahre zusätzlich aus `publicReleaseDate` beziehungsweise `releaseDate` in Unix-Millisekunden und übernimmt `runtime.valueMillis`. Auch Zeitstempel vor 1970 bleiben erhalten.

Der neue Detailabruf folgt [ScriptGods `getDetailInfo`](https://github.com/ScriptGod1337/amazon-vod-fireos/blob/01d93d5d63a8795814a77299890abb601b7c131a/app/src/main/java/com/scriptgod/fireos/avod/api/AmazonApiService.kt): `android/atf/v3.jstl` mit `itemId`, Daten unter `resource` beziehungsweise `resource.selectedSeason`. Er wird beim Öffnen eines Titels ausgeführt; Ergebnisse bleiben 15 Minuten in der aktuellen Sitzung im Speicher. Jahr, Laufzeit, Genre, Regie, Alter und IMDb-Wertung einschließlich Bewertungszahl werden nur aus vorhandenen Antwortfeldern übernommen. Eine IMDb-Anzeige benötigt deshalb keinen zusätzlichen Drittanbieterabruf.

Bibliotheks- und Detailrequests fordern Deutsch an. Die lokale Sprachbewertung betrachtet vorhandene Detail- und Bibliothekstexte und bevorzugt einen verlässlich deutschen Text. Kurze oder uneindeutige sowie fremdsprachige Beschreibungen bleiben als Original erhalten und sind über **Originalbeschreibung anzeigen** erreichbar. Es gibt keine automatische Übersetzung und keine Änderung der Amazon-Kontosprache. Ein nicht als Deutsch erkannter Text beweist nicht, dass Amazon für den Titel keinen deutschen Text führt.

## Bereits bei Amazon ausgeblendete Käufe

Der Nutzer ergänzte, dass bereits in Amazon ausgeblendete Käufe in unserer Bibliothek wieder auftauchen. Dieser gespeicherte Amazon-Zustand soll auch in unserer Darstellung berücksichtigt werden.

[Eine Amazon-Staff-Antwort](https://www.amazonforum.com/s/question/0D5at00000hnjzwCAA/delete-or-hide-movie-purchase?language=en_US) beschreibt einen wiederherstellbaren Bereich `Deleted Items` für entfernte Käufe. Das ist von ausgeblendeten Empfehlungen oder dem Entfernen aus einer Watchlist zu unterscheiden. Die Antwort beschreibt die Produktoberfläche, aber kein Flag und keinen Endpunkt der hier verwendeten Android-API.

Die geprüften ScriptGod-Bibliotheks- und Parserpfade lesen keinen solchen Zustand. [Sandmanns Bibliothekscode](https://github.com/Sandmann79/xbmc/blob/591d265c0f49ab5d14404e5e5687e37e8d1f30b1/plugin.video.amazon-test/resources/lib/android_api.py) verarbeitet zusätzlich servergelieferte Filter mit `refineCollection`, `parameters`, `currentlyApplied` und `isSelected`. Unser Loader übernimmt derzeit Titel und Pagination, aber keine solche Filterauswahl. Welche Sichtbarkeitsfilter Amazon für dieses Konto liefert, ist in den lokal vorliegenden Daten nicht festgehalten.

Als nächster Abgleich dienen die tatsächlichen Filter der Initialantwort und die Statusfelder eines bekanntermaßen ausgeblendeten Kaufs. Das früher beobachtete Feld `removeAction` belegt nur eine angebotene Aktion, nicht den Zustand des Titels; diese Aktion wird für den Abgleich nicht ausgeführt. Eine zweite, manuell gepflegte Ausblendliste wurde nicht ergänzt. Die automatische Übernahme von Amazons Ausblendestatus ist in dieser Version noch offen.

## Prüfstand und offene Punkte

Die vorliegenden öffentlichen HTTP- und Bildmesswerte gelten nur für die zwei angegebenen Cover. Sie sind kein authentifizierter Amazon-Detailtest.

Der [CI-Lauf für Codecommit `5786c3b1537da58de9805b78a2be148d655c5f59`](https://github.com/vtxm-h/amazon-tvos-poc/actions/runs/46741663176) bestand unter Xcode 26.6:

- 98 Swift-Prüfungen mit isolierten Antworten: 61 bestehende Prüfungen, 6 Authentifizierungs-, 6 Bibliotheks-, 9 Sitzungs-, 9 Covercache-, 4 Detail- und 3 Sprachprüfungen.
- Simulatorbuild und unsignierter Gerätebuild jeweils mit `BUILD SUCCEEDED`.
- Zwei bestehende Simulator-UI-Tests für die native Anmeldeansicht und die Fokuswiederherstellung nach Filmdetails: `Executed 2 tests, with 0 failures` und `TEST SUCCEEDED`.

Der CI-Lauf führte keinen Amazon-Kontologin oder authentifizierten Detailabruf aus. Der frühere [CI-Erfolg mit 83 Prüfungen](https://github.com/vtxm-h/amazon-tvos-poc/actions/runs/46734671371) gehört zur ersten Coverkorrektur `cc7b274`.

Auf dem physischen Apple TV sind Coverhaltung und vollständige Bilddarstellung der neuen Version, der neue Detailabruf sowie die Auswahl der Beschreibungssprache noch zu prüfen. Der Play-Anschluss und der Basis-Prime-Katalog bleiben offen. Dieser Änderungsstand fügt keinen Amazon-Filmstart hinzu.

Die aktuellen Dateien, Prüfungen und Mac-Schritte stehen in [Native Prime-Geräteanmeldung und Kaufbibliothek](../Native-Prime-Device-Library.md).

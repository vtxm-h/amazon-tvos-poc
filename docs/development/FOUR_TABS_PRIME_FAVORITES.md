# Vier Bibliotheken und Prime-Favoriten

Ausgangspunkt ist `main` auf `634e5ddb9efd03e114a61a33cc89b90b2536b2de`. Die Umsetzung entstand auf `feat/four-library-tabs-prime-favorites`. Der Importprototyp ist mit `d019ebb0648e9b4b0a5433d8fa5de291d7793c25` separat in `feat/local-purchase-import` bewahrt. Seine [14 archivierten Dateien](https://github.com/vtxm-h/amazon-tvos-poc/commit/d019ebb0648e9b4b0a5433d8fa5de291d7793c25) umfassen Importdatenmodell, Store, Oberfläche, Cache, Fixture, Tests, Dokumentation und Projekteinbindung.

## Produkt und Datenquellen

| Tab | Quelle und Bedeutung |
|---|---|
| Filme | Filme und Editionen mit einem eigenen simulierten Kaufbeleg im Demokatalog aus `LibraryRepository`. |
| Serien | Serien mit einem simulierten Kaufbeleg für die Serie selbst oder für eine zugehörige Staffel oder Folge. In den Details bleiben Belege beim tatsächlich erfassten Eintrag. |
| Prime Filme | Filmangebote, die die separate Prime-Quelle ausdrücklich als im Basisabo enthalten klassifiziert. |
| Prime Serien | Im Basisabo enthaltene Serien samt Detailhierarchie. |

Kauf, Basisabo, aktuelles Entitlement und Wiedergabekontext bleiben getrennt. Ein Titel darf in beiden Katalogen gleichzeitig vorkommen. Zum Beispiel erscheint „Am Rand der Gezeiten“ in den fiktiven Kauflisten und als fiktives Basisabo-Angebot. Kaufangebote, Leihen, Zusatzkanäle und öffentliche Storefront-Einträge werden aus dem Prime-Raster ausgeschlossen. Die Aufteilung ist eine Quellenklassifizierung und keine Live-Auskunft über ein Amazon-Konto. [Kaufquelle](../../App/Library/LibraryRepository.swift) · [Prime-Vertrag](../../App/Library/Prime/PrimeCatalog.swift)

Die vier Tabs verwenden denselben `LazyVGrid`-Pfad mit bis zu sechs Spalten, den vorhandenen Posterplatzhaltern und nativen Fokusgruppen. Angesteuerte Rasterpositionen bleiben je Tab im Laufzeitspeicher. Von einer Detailansicht führt die Rücknavigation wieder zum jeweiligen Poster. Wurde der Favorit aus dem gefilterten Raster entfernt, erhält „Nur Favoriten“ den Fokus. Kauf-Tabs bieten die lokale Sortierung nach Titel, Jahr und Kaufdatum. Prime übernimmt die Anbieterreihenfolge der Seiten. Es gibt keine Behauptung einer global sortierten Teilmenge.

## Identität, Angebote und Verfügbarkeit

`PrimeContentID` besteht aus Anbieter, Kennungsnamensraum, Kennung, Markt, Medientyp und optionaler Edition. Die Gleichheit prüft diese Felder. ASIN, GTI und synthetische Kennungen bleiben getrennt. Der Demoanbieter nutzt vorhandene synthetische Kennungen oder deterministisch erzeugte IDs. Serien behalten eine lokale Hierarchie mit stabilen Staffel- und Episoden-IDs. Ein Cursor oder Angebotszustand spielt bei der Favoritenidentität keine Rolle. Ein künftiger Amazon-Adapter benötigt eine bestätigte stabile Identitätszuordnung für seinen Markt. Bei fehlendem Vertrag ergibt sich keine belastbare Crosswalk-Regel.

| Zustand | Evidenz und Anzeige |
|---|---|
| `included` | Frischer positiver Basisabo-Befund. „In Prime enthalten“. |
| `notIncluded` | Expliziter Ausschluss durch die Quelle oder Abwesenheit aus einer frischen, vollständigen Abfolge für genau diesen Anbieter, Markt und Medientyp. „Derzeit nicht in Prime enthalten“. |
| `unknown` | Keine aktuelle Beobachtung für diese Identität. Insbesondere liefert die Abwesenheit auf einer Teilseite keinen Ausschluss. „Prime-Verfügbarkeit ungeprüft“. |
| `stale` | Ein zuvor beobachteter Eintrag ist nach unvollständiger Aktualisierung nicht bestätigt, die Kopfanfrage für eine Aktualisierung ist fehlgeschlagen oder der Befund ist älter als 24 Stunden. „Prime-Verfügbarkeit nicht aktuell“. |

Die 24-Stunden-Grenze ist eine lokale Anzeigeregel bis zu einem echten Anbieter-Vertrag. Fehlgeschlagene Weiterseiten behalten ihre vorhandenen positiven Befunde und das bisherige Raster. Ein frischer expliziter Ausschluss gilt auch in einer Teilantwort. Ein Serienangebot liefert in diesem Beispiel keine eigene Beobachtung für Staffeln oder Folgen. Diese erscheinen deshalb als ungeprüft. Die letzte beobachtete Verfügbarkeit liegt im Laufzeitzustand. Persistiert wird das Lesezeichen mit Anzeigedaten. Ein nach App-Neustart noch nicht beobachteter Titel bleibt im Favoritenfilter sichtbar und erhält den Zustand „ungeprüft“.

## Favoriten

Die Prime-Filmdetails und Prime-Seriendetails bieten „Merken“ bzw. „Vormerkung entfernen“. „Nur Favoriten“ befindet sich in den beiden Prime-Tabs, mit getrenntem Filterzustand während der Sitzung. Der Filter enthält auch verschwundene Favoriten. Eine Rückkehr derselben bestätigten Identität verbindet wieder die aktuellen Metadaten. Das Speichern erteilt keine Berechtigung und ändert keinen Kaufstatus.

Der kleine Preferences-Wert `primeFavorites.bookmarks` ist versioniert, deterministisch nach Identität sortiert und auf 150 Lesezeichen und 48 KiB begrenzt. Gespeichert werden die Identität, Titel, optionales Jahr, lokaler Posterplatzhalter und eine kurze Editionsbezeichnung für die Anzeige gleichnamiger verschwundener Fassungen. Keine weiteren Katalog- oder Angebotsdaten. Aktualisierungen betreffen nur schon gemerkte Titel. Nicht lesbare oder neue Speicherformate blockieren Änderungen und erhalten die vorhandenen Bytes. Bei einer erkennbar fehlgeschlagenen Synchronisation versucht der Speicher, den vorherigen Wert wiederherzustellen und meldet einen Fehler. Normale App-Neustarts sind unterstützt. Geräteverlust, App-Löschung und Verlust des lokalen Zustands benötigen künftig einen eigenen Wiederherstellungsweg. [Favoriten-Store](../../App/Library/Prime/PrimeFavorites.swift)

## Seiten und Austausch der Quelle

`PrimeCatalogSource.page(for:after:refreshing:)` ist asynchron. Abfrage: Anbieter, Markt und Medientyp. Antwort: begrenzte Angebote, explizite Ausschlüsse, beobachteter Zeitpunkt, opaker Cursor und eine stabile Snapshot-Kennung für die Laufzeit der Seitenfolge. Die App akzeptiert bis zu 24 Angebote und 24 Ausschlüsse pro Seite. Nur ein vertrauenswürdiges Vollständigkeitssignal auf der erschöpften Folge ermöglicht negative Evidenz durch Abwesenheit. Doppelte Titel auf späteren Seiten behalten ihre erste Position. Zyklische Cursor, widersprüchliche Ausschlüsse oder ein Snapshotwechsel mitten in der Folge erzeugen einen sichtbaren Seitenfehler. Eine Wiederholung nutzt denselben Cursor. Beim Tabwechsel bricht der Pager die Anfrage ab und verwirft nachträgliche Ergebnisse. Der Fokus nahe dem letzten Rasterabschnitt lädt die nächste Seite; am Ende der geladenen Liste gibt es zusätzlich „Weitere Titel laden“.

Die [Prime-Fixture](../../App/Library/Resources/DemoPrimeLibrary.json) enthält fiktive Filme und Serien, Staffel- und Episodendetails, gleichnamige Titel und Editionen, fehlende Bilder und Metadaten. Die [Demoquelle](../../App/Library/Prime/DemoPrimeCatalogSource.swift) ergänzt 720 generierte Film- und 240 Serienangebote auf Anfrage. Sie liefert je Abruf bis zu zwölf Angebote. Die zweite Filmseite scheitert einmal künstlich und lässt sich erneut anfordern. Bei der ersten gezielten Aktualisierung fehlt „Der Kompass im Schnee“ mit expliziter Ausschlussmeldung. „Wind über Kobalt“ fehlt in einer unvollständigen Antwort ohne negative Evidenz. Bei der nächsten Aktualisierung kehren beide zurück. Ein Favorit auf einer erst später geladenen Seite bleibt nach Neustart im Filter mit ungeprüfter Verfügbarkeit sichtbar, bis eine neue Beobachtung eintrifft.

Vollständige fiktive Katalogseiten werden im laufenden Prozess schrittweise gehalten. Die App persistiert keine Angebotsseiten. Ein unterbrochener oder veralteter Abruf löscht die zuletzt verwendbare Seite nicht, und die restlichen Tabs wechseln nicht ihre Quelle.

## Player und Metadaten

Details verwenden die bestehende hierarchische Ansicht. Prime-Titel fragen beim Öffnen keinen Player an. Sie zeigen „Amazon-Wiedergabe nicht verfügbar“. Der separate Bereich „Wiedergabetests“ führt zur bisherigen Axinom-Implementierung. Die Engine unter `App/Playback/` und die Auth-Probe bleiben unverändert. [Gate 1B](../research/2026-11-29-prime-service-gate/GATE_1B_RESULTS.md)

Ein späterer lizenzierter Metadatenanbieter kann aufgelöste `LibraryTitle`-Metadaten am Source-Rand ergänzen. Ungeklärte Titeldubletten, Rechte und Anbieterkennungen dürfen dabei getrennt bleiben. Dieser Schritt verwendet lokale Beschreibungen und Posterformen. Es gibt keine externen Poster, Trailer, Bewertungen oder Metadatenabfragen.

## Prüfungen

`bash Scripts/check-local.sh` führt die vorhandenen Swift- und Bibliotheksprüfungen sowie zwölf neue Prime-Fälle aus. Sie prüfen unter anderem Quellenabgrenzung, Editionen, Doppelangebote, Markt und Namensraum, Speicherung und Korrektur, fehlende und wiederkehrende Angebote, korrupte Preferences, Cursor, Wiederholung, Abbruch und eine größere Liste. Der bestehende Basissatz umfasst 114 Offline-Prüfungen. Die 142 Offline- und sechs UI-Ergebnisse des Importarchivs stammen aus der vorherigen Aufgabe. [Offline-Prime-Tests](../../Tests/PrimeLibraryChecks.swift) · [Fernbedienungstests](../../Tests/LibraryUITests.swift)

Bei der Integrationsprüfung bestanden alle 126 Offline-Prüfungen. Die Kaufklassifizierung prüft dabei separat die Belege zweier Editionen, Käufe auf Staffel- und Episodenebene und die unveränderten Belege an den einzelnen Einträgen. 150 synthetische Favoriten belegten 24.857 Bytes. Der 400-Datensatz-Test auf dem Mac maß rund 5,5 ms für Dekodierung und Validierung sowie 17,0 ms für 18 Sortier-/Filterläufe. Ein separater Lauf mit Kaufbeleg-Filter für 379 sichtbare Filme benötigte 22,2 ms für 18 Rasterabfragen. Der Prime-Hostlauf lud zunächst zehn Basisabo-Angebote und insgesamt 1.211 Filme über 102 Seiten in rund 0,63 s einschließlich der Test-Pollingzeit.

Im 1080p-Simulator mit tvOS 27.2 wurde die App für tvOS ab 17.0 gebaut. Alle neun UI-Fälle bestanden. Sieben Bibliothekstests prüften die vier deutschen Tabs, sechs Spalten, die Navigationsrichtung und Fokuswiederherstellung, Film- und Episodendetails, Favoriten und deren Neustartverhalten, ungeprüfte und bestätigte Nichtverfügbarkeit, wiederholten Tabwechsel und Seitenwiederholung. Die zwei bestehenden Axinom-Fälle prüften Clear HLS mit Fortschritt, Pause, Fortsetzen und Stopp sowie den FairPlay-Kontext bis zur erwarteten Simulatorgrenze. Ein separater Simulatorlauf mit 400 Datensätzen im tatsächlich installierten Testbundle prüfte das Raster, Richtungswechsel und den Rücksprung. Danach wurde das normale Demobundle wieder installiert. Durchsatz und Framerate auf physischer Hardware sowie tvOS 17 als Laufzeit sind **NOT TESTED**.

Erneut ausführen mit der Geräte-ID aus `xcrun simctl list devices available`:

```sh
bash Scripts/check-local.sh
xcodebuild -project FairPlayPOC.xcodeproj -scheme FairPlayPOC \
  -destination "id=$SIMULATOR_ID" -derivedDataPath .build/four-tabs-sim \
  -parallel-testing-enabled NO CODE_SIGNING_ALLOWED=NO test
```

## Nächster Meilenstein

Einen nachweislich autorisierten Quellvertrag für genau eine Kauf- oder Basisabo-Abfrage im deutschen Markt klären, einschließlich stabiler Inhaltsidentität, Angebotsklassifizierung, Cursor und Aussagekraft des Vollständigkeitssignals. Ein überprüfbarer Vertrag ist die Voraussetzung für Live-Daten. Wiedergabeautorisierung bleibt ein separater Schritt.

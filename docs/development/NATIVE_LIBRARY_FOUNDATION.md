# Native Bibliothek für Apple TV

Ausgangspunkt ist `0ab94ec4b3ff8a0d75325c21fe49b3930f42d093` aus `main`. Die Bibliothek liegt auf `feat/native-library-foundation`, verwendet den bestehenden tvOS-17-Deployment-Target und kompiliert im Swift-5-Sprachmodus. Gate 1B bleibt für den eigenen Prime-Video-Dienstzugang blockiert. [Referenzbasis](../REFERENCE_BASELINE.md) · [Gate-1B-Befund](../research/2026-11-29-prime-service-gate/GATE_1B_RESULTS.md)

## Modell und Datenquelle

`LibraryCatalog` validiert die Daten beim Laden und indiziert Titel, Kindeinträge und Erwerbsbelege. Lokale IDs bleiben auch bei gleichnamigen Titeln stabil. Anbieterkennungen bestehen aus Namensraum, Wert und Marktplatz. Derselbe Wert in ASIN und GTI ergibt zwei unterschiedliche Kennungen. Eine Kennung kann in mehreren Datensätzen vorkommen und löst allein keine Zusammenführung aus. Die Demo macht eine solche Mehrdeutigkeit mit zwei gleichnamigen Filmeditionen sichtbar. [Domänenmodell](../../App/Library/LibraryCatalog.swift) · [Bibliotheksrecherche](../research/2026-11-28-service-and-library/AMAZON_PURCHASE_LIBRARY.md)

Die vier Ebenen bleiben getrennt:

| Ebene | Repräsentation |
|---|---|
| Katalog | Titel, optionale Metadaten und Edition, Verweise auf Serie oder Staffel |
| Kaufhistorie | Unabhängige Erwerbsbelege mit Titel-ID und optionalem Kaufdatum. Ein Staffelbeleg verbleibt bei der Staffel. |
| Aktuelle Berechtigung | Eigener Status pro Eintrag. Importwerte sind Angaben aus der lokalen Quelle. |
| Wiedergabeverfügbarkeit | Separater Status. Formatversion 1 kann `unknown` und `unavailable` speichern. Zur Wiedergabe wäre unabhängig davon ein autorisierter Anbieter erforderlich. |

`LibraryRepository.load() async throws -> LibraryCatalog` ist der Einstieg für Lieferanten. `LocalLibraryRepository` akzeptiert ausschließlich lokale Datei-URLs und lädt die Ressource im asynchronen, nicht an den Main Actor gebundenen Repository. Der App-Start verbindet sie mit der eingebetteten Datei. Die Oberfläche behält den dekodierten Katalog im Speicher und berechnet die sichtbare Reihenfolge bei Daten-, Filter- oder Sortierwechsel neu. [Repository](../../App/Library/LibraryRepository.swift) · [App-Einstieg](../../App/FairPlayPOCApp.swift)

## JSON-Format 1

| Schlüssel | Bedeutung und lokale Validierung |
|---|---|
| `schemaVersion` | Pflichtfeld vom Typ Zahl. Unterstützter Wert ist ganzzahlig `1`. Andere Versionen erhalten einen eigenen Fehlerstatus. |
| `source` | Pflichtobjekt mit `kind` (`demonstration` oder `localImport`) und `id`. Die Herkunft gilt für Titel und Erwerbsbelege im Dokument. |
| `titles` | Pflichtliste. Jeder Eintrag benötigt eine im Katalog eindeutige `id`, `kind` (`movie`, `series`, `season`, `episode`) und einen nicht leeren `title`. |
| Optionale Titelattribute | `originalTitle`, `releaseYear` (1800–2200), `edition` (`id`, `name`), `synopsis`, `durationMinutes` (1–10000), `poster`, `providerIDs` (Liste aus `namespace`, `value`, `marketplace`). |
| Hierarchie | `season` benötigt eine `series` als `parentID`, `episode` benötigt eine `season`. Beide benötigen `number` (0–9999, 0 für Specials). Film und Serie haben keine Eltern-ID und Nummer. Pro Eltern-ID, Nummer und Editions-ID gibt es nur einen Eintrag. |
| Titelstatus | `entitlement` (`unknown`, `confirmed`, `denied`) und `playbackAvailability` (`unknown`, `unavailable`) sind Pflichtfelder. In `demonstration` muss die Berechtigung `unknown` sein. |
| Anbieterkennungen | `synthetic`, `asin` und `gti` sind unterschiedliche Namensräume. Die Demo akzeptiert nur `synthetic`. Identische Kennungen innerhalb desselben Eintrags werden abgelehnt. |
| `acquisitions` | Pflichtliste. Jeder Beleg enthält eindeutige `id`, vorhandene `titleID` und `kind: "purchase"`. `date` ist optional und verwendet einen gültigen gregorianischen Kalendertag in `YYYY-MM-DD`. |
| Poster | `dusk`, `ember`, `tide`, `moss`, `violet`, `frost` wählen lokale SwiftUI-Platzhalter. Bei fehlendem Wert erscheint eine neutrale Fläche. Das Feld akzeptiert keine URL. |

Die unterstützten IDs bestehen aus 1–128 ASCII-Zeichen. Erlaubt sind Buchstaben, Ziffern, Punkt, Bindestrich und Unterstrich. Eine ungültige Version, ungültige JSON-Struktur, doppelte lokale IDs und widersprüchliche Referenzen haben vorhersehbare Fehler. Lesefehler geben keine Dateiinhalte oder Pfade an die Oberfläche weiter. Das Format definiert keine Zugangsdaten, DRM- oder Medien-URLs. [Beispieldatei](../../App/Library/Resources/DemoLibrary.json)

## Oberfläche und Wiedergabegrenze

- Start in der Bibliothek. Die Demo enthält zehn Filme und drei Serien im Raster, fünf Staffeln und zehn Episoden. Fiktive Titel und simulierte Käufe sind entsprechend gekennzeichnet.
- Das `LazyVGrid` bildet auf breitem Apple-TV-Layout fünf bis sechs Spalten mit 2:3-Platzhaltern. Breite und Abstand richten sich nach der sicheren verfügbaren Fläche. Fokus erhält einen hellen Rahmen. Die Filter „Alle Titel“, „Filme“ und „Serien“ behalten native Richtungsnavigation. Lade-, Fehler- und Leerzustände haben eigene Anzeigen.
- Titel sortieren in deutscher A–Z-Reihenfolge mit stabiler ID als letztem Vergleich. Das Erscheinungsjahr und das neueste bekannte Kaufdatum sortieren absteigend. Fehlende Werte stehen danach. Für das Sortieren einer Serie zählt auch das neueste ausdrücklich erfasste Kaufdatum einer ihrer Staffeln oder Episoden. Der Beleg bleibt am Originaleintrag.
- Die tiefere Navigation folgt Serie → Staffel → Episode. Die Filmdetails zeigen, soweit vorhanden, Laufzeit, Jahr, Edition, Beschreibung, Kaufquelle und Berechtigung. Die Staffelliste weist die Episodenanzahl aus. Die Episodenliste zeigt Nummer, Titel und vorhandene Dauer. Der native Zurück-Weg führt zur vorherigen Ansicht. [Raster](../../App/Library/LibraryView.swift) · [Details](../../App/Library/LibraryTitleView.swift)
- `LibraryPlaybackSelection` beschreibt einen konkreten Film oder eine konkrete Episode mit lokaler ID, Edition, Provenienz und Anbieterkennungen. Eine Episode trägt zusätzlich ihre Serien- und Staffel-ID. Der Auswahltyp erstellt keinen Wiedergabekontext, referenziert keinen DRM-Wert und ist mit keinem Player verbunden. Die Oberfläche weist auf die fehlende Amazon-Wiedergabe hin.
- Der separate Eintrag „Wiedergabetests“ führt zum bisherigen Axinom-Testmenü mit Clear HLS, FairPlay-Testvideo, Stopp, Diagnose und Vollbild. Der Testplayer räumt beim Verlassen des Menüs eine laufende Vorbereitung auf. Der Code unter `App/Playback/` bleibt unverändert.

## Prüfungen

`Scripts/check-local.sh` im Standardmodus führt die vorhandenen Engine- und Adapter-Prüfungen sowie die zehn neuen Bibliotheksprüfungen aus. Die 400er-Fixture entsteht deterministisch aus 360 Filmen, zehn Serien, zehn Staffeln und 20 Episoden, mit 370 Kaufbelegen. Sie misst Dekodierung und Validierung sowie 18 Sortier-/Filterdurchläufe auf dem Mac. Die Zeiten sind Beobachtungen und keine gerätebezogenen Leistungsgrenzen. [Host-Prüfungen](../../Tests/LibraryCatalogChecks.swift)

`LibraryUITests` verwendet die Simulator-Fernbedienung. Die vorhandenen Playback-UI-Tests öffnen den separaten Testbereich über die Bibliothek. Ihre Wiedergabeassertionen bleiben erhalten. [Bibliotheks-UI-Tests](../../Tests/LibraryUITests.swift) · [Playback-UI-Tests](../../Tests/PlaybackUITests.swift)

| Prüfung | Ergebnis |
|---|---|
| Lokale Host-Prüfungen auf arm64 | **PASS**. 10 Bibliotheks-, 7 Engine- und 23 Amazon-Adapterprüfungen. Bei 400 Medien-Datensätzen und 370 Belegen rund 5,3 ms für Dekodierung und Validierung sowie 16,9 ms für 18 Sortier-/Filterdurchläufe. |
| Weitere Offline-Regressionen | **PASS**. 36 Auth-Probe-, 13 Swift-Vertrags-, 7 OpenFlix-Charakterisierungs- und 18 gepinnte OpenFlix-Referenzprüfungen. |
| Simulator-Build | **PASS**. Xcode 27.2, Apple-TV-Simulator-SDK und Runtime 27.2, `MinimumOSVersion` 17.0. App und UI-Testtarget kompiliert. |
| Simulator-UI-Suite | **PASS**, 5/5. Drei Bibliotheksfälle prüfen Startfokus, sechs Rasterspalten, horizontale und vertikale Richtungsnavigation, Titeldetails, Fokus-Rücksprung, Filter, Staffel-/Episodenansicht und den separaten Testbereich. Zwei Axinom-Regressionen prüfen Clear HLS mit erstem Bild, Fortschritt, Pause, Fortsetzen und Stopp sowie den FairPlay-Kontext mit Ende vor der Schlüsselanfrage. |
| 1080p-Layout | **PASS**. Sechs Poster pro Zeile im Screenshot, mit markiertem erstem Poster und sichtbaren Seitenrändern. |
| 400 Datensätze im 1080p-Simulator | **PASS**. Der Raster-, Richtungs- und Rücksprungtest lief mit einem separaten lokalen Testbundle. Die Anzahl im installierten Bundle wurde verifiziert. Der Test navigierte die ersten Rasterzeilen und maß keine Framerate. Danach wurde die normale Demodatei wieder installiert. |
| Physisches Apple TV und tvOS-17-Runtime | **NOT TESTED**. In diesem Auftrag lief der native FairPlay-Pfad nur bis zur vorgesehenen Simulatorgrenze. Fokus in Fehler- und Leeransichten wurde nicht per UI-Test ausgeführt. |

## Nächster Meilenstein

Ein lokaler Import mit Vorschau und nachvollziehbarer Zuordnung von Beleg, Titel und Edition. Mehrdeutige Kandidaten zur Bestätigung anzeigen und unverknüpfte Belege erhalten. Die heute eingebaute Datenquelle bleibt schreibgeschützt; Import-Oberfläche, Synchronisation und Amazon-Wiedergabe sind separate Arbeiten.

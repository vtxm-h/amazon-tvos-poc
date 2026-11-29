# Lokaler Kaufimport auf Apple TV

Ausgangspunkt ist `634e5ddb9efd03e114a61a33cc89b90b2536b2de` aus `main`. Die Umsetzung liegt auf `feat/local-purchase-import` und nutzt tvOS 17 als Deployment-Target, SwiftUI und Swift im Sprachmodus 5. Der Katalog bleibt mit seinen bisherigen Validierungsregeln erhalten. [Bibliotheksbasis](NATIVE_LIBRARY_FOUNDATION.md) · [Entscheidungen zu Kaufquellen](../research/2026-11-28-service-and-library/AMAZON_PURCHASE_LIBRARY.md)

## Drei getrennte Ergebnisse

| Ergebnis | Aussage |
|---|---|
| **Import erfolgreich** | Der lokale Snapshot enthält den gültigen Quellbeleg samt Herkunft und Paket-ID. Ein Beleg kann ohne Titelzuordnung vollständig erhalten bleiben. |
| **Katalogzuordnung erfolgreich** | Der Nutzer hat eine konkrete lokale Titel-ID im konkreten Katalog bestätigt. Beim Korrigieren oder Entfernen dieser Beziehung bleibt der Quellbeleg erhalten. |
| **Aktuelles Abspielrecht** | Erfordert eine separat autorisierte Aussage des Dienstes. Ein Import verändert weder `entitlement` noch `playbackAvailability` und erstellt keinen Wiedergabekontext. |

## Eingabeformat 1

Ein adapterneutrales JSON-Dokument. Das Format gehört zum Projekt und unterscheidet sich vom Schema des Demokatalogs. Die Beispieldatei enthält fiktive Quellwerte und simulierte Käufe. [Importmodell](../../App/Library/Import/PurchaseImport.swift) · [Beispieldatei](../../App/Library/Resources/DemoPurchaseImport.json)

| Schlüssel | Format |
|---|---|
| `schemaVersion` | Ganzzahl `1`. Andere Versionen erhalten einen eigenen Fehlerstatus. |
| `source` | `kind` (`demonstration` oder `localFile`) und stabile `id`. Ein Store verarbeitet nur seinen zugewiesenen Quelltyp. Demo akzeptiert nur synthetische Anbieterkennungen und einen Demokatalog. |
| `batchID` | Stabile Kennung der gelieferten Datei bzw. des Pakets. |
| `records` | Liste mit bis zu 1.000 Zeilen. Pflichtfelder pro Zeile sind `id`, `title` und `acquisition` (`purchase`, `rental`, `subscription`, `unknown`). |
| Optionale Felder | `originalTitle`, `kind` (`movie`, `series`, `season`, `episode`), `year`, `edition`, `marketplace`, `acquisitionDate`, `referenceID`, `seriesTitle`, `seasonNumber`, `episodeNumber`, `status` (`completed`, `refunded`, `cancelled`, `pending`, `unknown`). |
| `providerIDs` | Optional bis zu 16 eindeutige Objekte mit `namespace`, `value` und `marketplace`. Eine explizite Belegregion muss zu diesen Kennungen passen. |

512 KiB Eingabegröße. Lokale IDs, Markt und Anbieterwerte nutzen dieselben begrenzten ASCII-Zeichen wie der Katalog. Texte sind auf 512 UTF-8-Bytes begrenzt. Datumswerte verwenden einen gültigen Kalendertag `YYYY-MM-DD`. Fehlende optionale Daten bleiben unbekannt. Unbekannte Felder im Kopf stoppen die Vorschau; solche Felder in Datensätzen oder deren Anbieterkennungen markieren die jeweilige Zeile als ungültig. Fehlermeldungen verwenden feste Kategorien. Rohdaten, Kundendaten, Zahlungsdetails, Zugangsdaten und Medienressourcen haben kein Eingabefeld.

## Vorschau, Matching und Wiederholung

- Die Vorschau liest den Stand und berechnet Zeilenzähler, ohne zu schreiben. Neue Zeilen zeigen einen Einzelvorschlag, mehrere Kandidaten oder keinen Treffer. Doppelte, widersprüchliche und ungültige Zeilen bleiben unterscheidbar. Nur explizit ausgewählte Kandidaten werden beim Übernehmen verknüpft.
- Ein exakter Anbieterabgleich verlangt denselben Namensraum, Wert und Markt. Sonst sind identische normalisierte Titel bzw. Originaltitel Kandidaten. Groß- und Kleinschreibung, Akzente und Satzzeichen beeinflussen den Titelabgleich nicht. Bei einer angegebenen Staffelnummer kann auch der Serientitel zur Staffelsuche dienen. Angegebene und widersprechende Typen, Jahre, Editionsangaben, Regionen oder Staffel- und Episodenbeziehungen können Kandidaten ausschließen. Verschiedene plausible Editionen bleiben getrennt. Eine eindeutige Rangfolge erzeugt noch keine Verknüpfung.
- Die gespeicherte Identität ist das Tupel aus Quelltyp, Quell-ID und Quell-Datensatz-ID. Gleiche Evidenz zählt weder im selben noch in einem späteren Paket erneut. Fehlende und leere Anbieterlisten sowie unterschiedliche Reihenfolge identischer Kennungen sind gleichwertig. Verschiedene Beleg-IDs bleiben als einzelne Erwerbsnachweise erhalten. Eine identische Aufnahme in eine zweite unabhängige Quelle bleibt als eigenes Quellzeugnis erhalten.
- Abweichende Fassungen zur selben Identität werden mit Paket-ID neben der Erstfassung abgelegt. Falls bereits eine Zuordnung vorliegt, bleibt sie an der Erstfassung. Die Übersicht und die Titeldetails kennzeichnen den Konflikt. Die Oberfläche erlaubt, Belege zuzuordnen oder zu lösen. Sie bewahrt Revisionen zur Einsicht und übernimmt sie nicht automatisch als neue Erstfassung.
- Das Übernehmen fügt gültige neue Zeilen und noch nicht gespeicherte Konfliktfassungen in einem Vorgang hinzu. Ungültige Zeilen werden ausgelassen. Eine geänderte Snapshot-Revision macht ältere Vorschauen ungültig. Fehler beim Speichern lassen keine zeilenweise angewendete Teilmenge zurück. [Speicher- und Zuordnungsmodell](../../App/Library/Import/PurchaseImportStore.swift)

## Speicherung und Wiederherstellung

Dieser Abschnitt dokumentiert den ursprünglichen Importstand. Die aktuelle Architektur steht unter [tvOS Persistence and Recovery](#tvos-persistence-and-recovery).

Der Actor `PurchaseImportStore` serialisiert die Operationen und erledigt die Datenarbeit außerhalb des Main Actor. Ein versionierter JSON-Snapshot enthält alle Belege, Revisionen und bestätigten Zuordnungen einer Quellebene. Eine Vorschau kennt die Snapshot-Revision, die sie gelesen hat. App-Einstellungen halten den aktiven und den vorherigen validierten Snapshot als Datenwerte im eigenen Sandbox-Bereich. Ein Aufruf von `CFPreferencesSetMultiple` ersetzt die Werte als Gruppe, `CFPreferencesSynchronize` prüft den Schreibabschluss. Bei einem gemeldeten Fehler stellt das Backend die vorherigen Werte wieder her und meldet den Fehler. Die App wartet mit der Erfolgsmeldung auf den bestätigten Abschluss.

Die Anwendung belastet die App-Einstellungen mit höchstens 200 KiB pro Snapshot und 400 KiB Datenwerten insgesamt. Das lässt Platz für andere Einstellungen. Eine Überschreitung lehnt die nächste Änderung ab, der gültige Stand bleibt erhalten. Ist der aktive Snapshot beschädigt, wird die vorherige gültige Fassung mit einem Hinweis angezeigt. Bei zwei unlesbaren Fassungen erscheint ein Fehler. Ein neueres Speicherformat wird beim Lesen abgelehnt. Der Demo-Reset verlangt einen zweiten ausdrücklichen Tastendruck und ersetzt ausschließlich die beiden Demo-Werte. Der mitgelieferte Demokatalog und Daten anderer Quellen bleiben erhalten.

Apple dokumentiert begrenzten persistenten Speicher in den App-Einstellungen und möglichen Verlust von Cache-Dateien zwischen Starts. Die Lösung verwendet deshalb weder den Cache für Originalbelege noch eine Cloud. Eine vollständige Wiederherstellung nach Verlust des App-Containers oder bei Ausfall der gesamten Preferences-Datei ist ohne externes Backup nicht möglich. [tvOS-Speichergrenzen](https://developer.apple.com/videos/play/wwdc2023/10256/) · [Apple App Programming Guide](https://developer.apple.com/library/archive/documentation/General/Conceptual/AppleTV_PG/) · [CFPreferences-Synchronisation](https://developer.apple.com/documentation/corefoundation/cfpreferencessynchronize(_:_:_:))

## Bedienung und Adaptergrenze

1. In der Bibliothek mit der Fernbedienung `Kaufimport` öffnen.
2. `Demodatei prüfen` wählen. Die Vorschau enthält zwölf Zeilen: acht neu, eine doppelt, zwei Konfliktzeilen und eine ungültig.
3. Ein Ergebnis auswählen. Bei `Archiv aus Glas` beide Editionsvorschläge vergleichen und eine Edition wählen. Ein Beleg ohne Treffer kann ohne Zuordnung übernommen werden.
4. `Import übernehmen` speichert neun eindeutige Belege einschließlich eines Konflikts mit zwei Fassungen. In der gespeicherten Liste lassen sich Belege und Korrekturen öffnen. Erneutes Prüfen zeigt elf bekannte Zeilen und die ungültige Zeile.
5. Mit `Menu` oder `Zurück` zur Bibliothek. Bestätigte importierte Belege erscheinen in den Details des konkreten Titels. Bestehende Demokäufe und Katalogsortierung behalten ihre bisherigen Regeln. Neue Belege ändern die Kaufdatum-Sortierung des Katalogs in diesem Schritt nicht.

Die SwiftUI- und UIKit-Schnittstellen im SDK 27.2 kennzeichnen `fileImporter` und `UIDocumentPickerViewController` als auf tvOS nicht verfügbar. Die Oberfläche bietet ausschließlich die eingebettete Demodatei an. Ein zukünftiger autorisierter Quelladapter kann bereinigte Kaufdaten in dieses JSON-Schema übersetzen und `PurchaseImportStore.preview(_:catalog:)` die lokalen `Data` übergeben. Nach Vorschau und Nutzerauswahl folgt `apply(_:choices:)`. Ein Adapter muss echte Beleg-, Quell- und Medienkennungen semantisch sauber trennen und Accounts, Zahlungen, Medien und unbekannte Felder beim Übersetzen auslassen. Import einer echten Exportdatei, Transport zum Gerät und plattformübergreifende Synchronisation gehören zu einem separaten Schritt. [SwiftUI-Eingabeoberflächen](https://developer.apple.com/documentation/SwiftUI/View-Presentation) · [tvOS-Importoberfläche](../../App/Library/Import/PurchaseImportView.swift)

## Validierung

`bash Scripts/check-local.sh` führt die vorhandenen 40 Swift-Prüfungen sowie 15 neue Importprüfungen aus. Die neuen Fälle decken unter anderem Formatgrenzen, Konfliktfassungen, Markt und Kennungsnamensraum, nicht zugeordnete Belege, Korrektur, Rücknahme, gespeicherte Revisionen, injizierte Schreibfehler, Backup-Wiederherstellung und Demo-Isolation ab. Weitere Regressionen liefen mit `Scripts/check-amazon-auth-probe.sh` (36), den Swift-Playback-Vertragstests (13) und den OpenFlix-Charakterisierungs- und Referenztests (7 + 18, Pin `051029341e0fa61fc6cc85f8d452a5f342efc747`). Alle 114 bisherigen und alle 15 neuen Offline-Prüfungen bestanden. [Importprüfungen](../../Tests/PurchaseImportChecks.swift)

Letzter Hostlauf auf arm64 mit 400 fiktiven Belegen und 400 bestätigten Zuordnungen:

| Vorgang | Dauer |
|---|---:|
| JSON dekodieren und validieren | 5,4 ms |
| Kandidatenindex aufbauen und 400 Belege abgleichen | 67,2 ms |
| Vorschau insgesamt erstellen | 75,2 ms |
| Übernehmen und atomar in die temporäre Testdatei schreiben | 11,7 ms |
| Gespeicherten Zustand neu laden und validieren | 8,6 ms |

Der Snapshot enthielt 128.953 Bytes. Gemessen wurde der Hostlauf mit einem temporären Datei-Backend. Der Simulator prüft separat das tatsächliche App-Einstellungsbackend durch Neustarts des App-Prozesses. Physisches Apple TV, tvOS 17 als Laufzeit und Wiederherstellung nach einem Stromausfall wurden nicht getestet.

Der Build für den 1080p-Apple-TV-Simulator mit Xcode 27.2 und tvOS 27.2 war erfolgreich. Alle sechs UI-Tests bestanden, darunter die fünf vorhandenen Bibliotheks- und Axinom-Fälle. Der neue Fernbedienungsfall öffnet die Vorschau, wählt eine Edition, lässt einen Beleg ohne Treffer offen, speichert, prüft den Fokus-Rücksprung sowie die Anzeige in den Filmdetails, startet die App zweimal neu, korrigiert die Edition, erkennt den erneuten Import und setzt nur die Demobelege zurück. Die Bibliothek behält ihr Sechs-Spalten-Raster. Der Axinom-Regressionslauf erreicht die erwartete Simulatorgrenze vor der FairPlay-Schlüsselanfrage. [Fernbedienungstest](../../Tests/PurchaseImportUITests.swift)

Erneut ausführen mit der Geräte-ID aus `xcrun simctl list devices available`:

```sh
bash Scripts/check-local.sh
xcodebuild -project FairPlayPOC.xcodeproj -scheme FairPlayPOC \
  -destination "id=$SIMULATOR_ID" -derivedDataPath .build/purchase-import-sim \
  -parallel-testing-enabled NO CODE_SIGNING_ALLOWED=NO test
```

## Geänderte Dateien

- Neu sind `PurchaseImport.swift`, `PurchaseImportStore.swift`, `PurchaseImportView.swift` unter `App/Library/Import/`, `DemoPurchaseImport.json`, `PurchaseImportChecks.swift`, `PurchaseImportUITests.swift` und dieses Dokument.
- Geändert sind `LibraryCatalog.swift` für wiederverwendbare Codierung und Datumsprüfung, `LibraryView.swift` und `LibraryTitleView.swift` für Navigation und Beleganzeige, `project.pbxproj` für Zielmitgliedschaft sowie `Scripts/check-local.sh` für den Hosttest.
- Beide vorhandenen UI-Testklassen, der eingebettete Demokatalog, `App/Playback/` und `Tools/AmazonAuthProbe/` bleiben unverändert.

## tvOS Persistence and Recovery

**Abnahme: LOCAL SAFEGUARDS ONLY.** Der neue Stand ersetzt die oben historisch dokumentierten Snapshot-Schreibvorgänge in den Einstellungen. Lokale Wiederherstellung und Migration sind implementiert. Ein externer autoritativer Speicher ist für dieses Projekt nicht konfiguriert. Unersetzliche Kaufbelege und Zuordnungen dürfen mit dieser Konfiguration keine alleinige Kopie auf dem Apple TV haben.

### Speicher-Audit

Der ursprüngliche Store nutzte `CFPreferences` in der Domäne der App für aktuellen Nutzer und beliebigen Host. Betroffen waren `purchaseImport.demonstration.snapshot`, `purchaseImport.demonstration.previous`, `purchaseImport.localFile.snapshot` und `purchaseImport.localFile.previous`. Die Werte sind Teil derselben tvOS-Einstellungsdatenbank wie gewöhnliche Defaults. Die App schrieb einen vollständigen JSON-Snapshot und höchstens seine unmittelbar vorherige gültige Fassung. Auslöser waren neue Belege oder Konfliktfassungen, geänderte Zuordnungen und ein bestätigter Demo-Reset. Die Vorschau schrieb keine Importdaten. Der Store prüfte das Ergebnis von `CFPreferencesSynchronize`; er las die neuen Bytes danach nicht erneut zum Inhaltsabgleich. Beim Lesen war der aktuelle Schlüssel maßgeblich, bei beschädigten Daten konnte der vorige Schlüssel einspringen. Die alten App-Grenzen lagen bei 200 KiB je Snapshot und 400 KiB für die Summe der Import-Datenwerte. Andere Defaults und die Serialisierung der gesamten Datenbank wurden dabei nicht gemessen.

Der lesend beobachtete 1080p-Simulator enthielt nach dem alten Demo-Reset einen 84-Byte-Snapshot und keine anderen Einstellungsschlüssel. Die gesamte Datei maß 173 Bytes. Der frühere Minimaltest mit 400 Zuordnungen hatte 128.953 Byte für **einen** JSON-Snapshot gemessen. Der neue Größenlauf serialisiert umfangreichere synthetische Belege mit Herkunft, IDs und Feldern, 75 % bestätigten Zuordnungen, 25 % offenen Belegen und je einer Konfliktfassung für jeden zehnten Beleg. Für die Vorgängergeneration fehlt der letzte Beleg. Die vollständige binäre Plist des Modells umfasst beide Generationen im Bereich `localFile`, den beobachteten 84-Byte-Demowert, die Namen aller Schlüssel und deren Datei-Overhead. Für andere Defaults waren null beobachtet. Reale weitere Schlüssel würden den Verbrauch erhöhen.

| Belege | JSON aktuell (Bytes) | JSON vorherig (Bytes) | Ganze binäre Plist (Bytes) | Ganze XML-Plist (Bytes) | Neuer Verweis (Bytes) |
|---:|---:|---:|---:|---:|---:|
| 400 | 245.375 | 244.885 | 490.546 | 673.409 | 217 |
| 1.000 | 614.345 | 613.855 | 1.228.486 | 1.686.267 | 218 |
| 2.000 | 1.235.545 | 1.235.050 | 2.470.881 | 3.391.517 | 218 |

Das sind gemessene Bytes des konkreten synthetischen Falls und keine interpolierten Werte. Alle drei Fälle hätten bereits die bisherige App-interne Größengrenze überschritten. Die XML-Spalte illustriert die Abhängigkeit vom Dateiformat. Eine echte tvOS-Domäne wurde absichtlich nicht mit diesen Größen befüllt. Apple dokumentiert eine Warnung bei 512 KB sowie eine App-Terminierung, wenn weitere Writes die Datenbank auf mindestens 1 MB bringen. Apple empfiehlt auf tvOS die Cache-Ablage für lokale Dateien und weist auf mögliche Löschung zwischen Starts hin. [tvOS-Defaults-Grenze](https://developer.apple.com/documentation/foundation/userdefaults/sizelimitexceededmessage) · [tvOS-Dateispeicherung](https://developer.apple.com/videos/play/wwdc2023/10256/)

### Arbeitskopie, Migration und Rückgewinnung

- **Domänenzustand:** Das JSON-Snapshotformat 1 bleibt erhalten. Quellbelege, Konfliktfassungen, offene Belege und bestätigte Zuordnungen behalten ihre Identität. Die Arbeitskopie hat eine Grenze von 8 MiB je Generation.
- **Arbeitskopie:** Dateibasierter Cache mit je drei festen Slots für Demo und lokale Quelldaten. Zwei Slots können als aktuelle und vorige gültige Generation referenziert sein. Der dritte dient dem nächsten Schreibvorgang. Vor der Freigabe wird eine Datei atomar ersetzt, wieder eingelesen, per SHA-256 geprüft und als Snapshot validiert. Der Hash dient der Korruptionserkennung.
- **Freigabe einer Generation:** Nur der kleine versionierte Verweis unter `purchaseImport.<bereich>.cacheCheckpoint` gibt eine Generation frei. Er enthält Bereich, Slotnummern und Prüfsummen. Der Store prüft vor dem Schreiben den vorherigen Verweis und nach der Synchronisation den zurückgelesenen Wert. Bei einem gemeldeten Fehler bleiben die bisherigen Slotdaten erhalten. Ein nicht referenzierter Slot ist keine bestätigte Generation. Verwaiste Dateien werden bei späteren erfolgreichen Freigaben nur innerhalb des jeweiligen Slotbereichs bereinigt.
- **Migration:** Ohne Freigabeverweis liest der Store beide alten Schlüssel und prüft Version, Struktur und Bereich. Der bisherige Schreiber belegt, dass `snapshot` aktuell und `previous` sein unmittelbar vorheriger Stand ist. Die Auswahl verwendet diese Rollen. UUIDs, Dateizeiten und Belegzahl sind keine Reihenfolgemerkmale. Ist der aktuelle Altwert defekt, kann der geprüfte vorherige Altwert mit Wiederherstellungshinweis übernommen werden. Neue unbekannte Versionen stoppen den Vorgang. Die übernommenen Bytes werden vor der Freigabe wieder gelesen und validiert. Beide alten Schlüssel bleiben erhalten, da kein extern bestätigtes Backup existiert. Nach Freigabe startet der Vorgang nicht erneut.
- **Lokaler Verlust:** Fehlt die freigegebene Cache-Datei oder ist sie beschädigt, kann exakt dieselbe im Altschlüssel aufbewahrte Generation anhand ihrer Prüfsumme gelesen werden. Andernfalls wird eine noch vorhandene gültige Vorgängergeneration mit Hinweis angeboten. Sie kann jüngste Änderungen vermissen lassen. Fehlen alle verifizierbaren Kopien bei bekanntem Importstand, zeigt die App einen Fehler. Sie übernimmt keinen älteren Altschlüssel allein aufgrund seines Namens. Verwaiste Cache-Dateien ohne Verweis werden ebenfalls nicht als leerer oder neuer Stand behandelt. Sind der App-Container und alle Verweise verloren, kann die App eine frühere Installation ohne externen Speicher nicht erkennen.
- **Konflikte:** Ein geänderter Vorschau-Stand oder ein veralteter lokaler Freigabeverweis verhindert versehentliches Überschreiben. Fachliche Quellrevisionen bleiben getrennt gespeichert. Der Demo-Reset veröffentlicht nach erneuter Bestätigung einen leeren Snapshot nur im Demo-Bereich. Alte Demo-Werte werden danach nicht automatisch wieder aufgenommen.
- **Oberfläche:** Sie unterscheidet „Lokal gespeichert“, „Externe Sicherung nicht eingerichtet“, einen Konflikt, fehlende Arbeitskopie und wiederhergestellten lokalen Stand. Es gibt keine vorgetäuschte Remote-Bestätigung oder ausstehende Übertragung. [Cache-Backend](../../App/Library/Import/PurchaseSnapshotCache.swift) · [Import-Store](../../App/Library/Import/PurchaseImportStore.swift)

### Autoritative Sicherung und Signing

Das Projekt verwendet unverändertes automatisches Signing. Die Projektkonfiguration enthält weder eine CloudKit-Capability noch eine zugewiesene Entitlements-Datei oder einen iCloud-Container. Der vorhandene signierte Gerätebuild und sein tvOS-Provisioning-Profil wurden rein lesend geprüft. Beide enthalten keine CloudKit- oder iCloud-Container-Berechtigung. Das geprüfte Profil hat sieben Tage Laufzeit. Die frühere Gerätevalidierung dokumentiert Personal-Team-Signing. Ob außerhalb der aktuellen Konfiguration bereits eine geeignete bezahlte Mitgliedschaft besteht, ist damit nicht belegt.

Eine private CloudKit-Datenbank braucht ein berechtigtes Team, korrekt provisionierte App und Container sowie einen autorisierten Lauf mit Zugriff auf die private Datenbank. Apple beschreibt dafür eine aktive Apple-Developer-Program-Mitgliedschaft mit Administrationsrechten für die Einrichtung. Die aktuelle Entwicklungskonfiguration reicht für diesen Nachweis nicht aus. Der Store enthält deshalb kein CloudKit-, KVS-, NAS- oder anderes Remote-Backend. Kleinster nächster Nachweis ist, mit einem bereits berechtigten Team eine autorisierte Speicherung synthetischer Daten in einer privaten Entwicklungsdatenbank zu bestätigen und dieselben Daten nach Verlust der lokalen Testkopie wiederherzustellen. [Apple tvOS-Capabilities](https://developer.apple.com/help/account/reference/supported-capabilities-tvos) · [CloudKit aktivieren](https://developer.apple.com/documentation/cloudkit/enabling-cloudkit-in-your-app) · [Bestehende Gerätevalidierung](../FairPlay-Stabilisierung.md)

### Prüfungen und Grenzen

13 neue deterministische Hostprüfungen nutzen isolierte temporäre Cache-Verzeichnisse und injizierbare Einstellungsmetadaten. Geprüft wurden Versionsschema, Größenlauf, fehlender Zustand, korrupte aktive Generation, Rückfall, Unterbrechung vor der Freigabe, Migration samt Wiederholung und vollständigem Belegabgleich, Duplikate, Zuordnungskorrektur nach einer Wiederherstellung, lokaler Schreibfehler, konkurrierender lokaler Stand, Cache-Verlust, Demo-Isolation und bereinigte Fehler. Die Entitlement-, Matching- und Importregeln bleiben erhalten. Ablehnung einer Remote-Speicherung, Konflikte auf dem Server, tatsächliche tvOS-Eviction unter Speicherdruck und Stromausfall auf Hardware bleiben **NOT TESTED**. Es gab keinen Live-CloudKit- oder Amazon-Aufruf. [Persistenzprüfungen](../../Tests/PurchasePersistenceChecks.swift)

Alle 142 Offline-Prüfungen bestanden. Darin sind die 13 neuen Persistenzfälle, die bestehenden 15 Importfälle und 114 Regressionen enthalten. Build und alle sechs UI-Tests bestanden auf dem 1080p-Apple-TV-Simulator mit tvOS 27.2. Die Tests leiteten keine DRM-Schlüsselanfrage ein. Nach dem regulären Demo-Reset waren der frühere 84-Byte-Altwert, der 143-Byte-Checkpoint und der leere, der Prüfsumme entsprechende Cache-Snapshot lesend nachweisbar. Der Vorgängerslot war nach diesem Reset nicht freigegeben. Der Größenlauf mit zwei Generationen ergab bei Wiederholungen je nach JSON-Escaping 217 bis 219 Byte für den Verweis.

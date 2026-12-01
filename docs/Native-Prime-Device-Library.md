# Native Prime-Geräteanmeldung und Kaufbibliothek

Stand: 1. Dezember 2026. Branch: `feature/native-device-library`.

**Aktuelle Nachbesserung: Covercache v2 und zusätzliche Titeldetails.** Zwei öffentlich abrufbare Bilder aus dem Nutzerprotokoll sind beide Hochkantbilder im Verhältnis 3:4 und jeweils rund 5 MB groß. Die aktuelle Umsetzung verwendet passende kleinere Bildvarianten, zeigt das vollständige Bild ohne Beschnitt und lädt zusätzliche Metadaten erst beim Öffnen eines Titels. Für Codecommit `5786c3b` bestanden [98 Swift-Prüfungen, beide tvOS-Builds und zwei Simulator-UI-Tests](https://github.com/vtxm-h/amazon-tvos-poc/actions/runs/46741663176). Der Test dieser Nachbesserung auf dem physischen Apple TV steht aus. [Messwerte und Umfang](evidence/2026-12-01-artwork-and-details.md)

## Umsetzung

Die tvOS-App verwendet jetzt unter **Amazon-Konto** denselben Geräte-Anmeldeweg, der im Python-Experiment erfolgreich gegen Amazon geprüft wurde: Anmeldung, manueller Bestätigungscode, PKCE-Codeaustausch, Geräteregistrierung, Token-Erneuerung und Ermittlung des deutschen Marktplatzes. Die Eingabe erfolgt in nativen SwiftUI-Feldern. Für diesen Weg muss keine eigene LWA-Client-ID in Xcode eingetragen werden.

Die Referenzwerte stammen aus dem dokumentierten ScriptGod-SHIELD-Profil. Die Gerätekennung und der PKCE-Verifier werden für die Anmeldung neu erzeugt. Die gespeicherte Registrierung enthält Gerätekennung, Access- und Refresh-Token, Ablaufzeit, Marktplatz und Sign-in-Domain als zusammengehörigen Datensatz im lokalen Schlüsselbund. Passwort und Bestätigungscode werden nicht persistiert. Eine auf dem Mac erzeugte Python-Sitzung wird nicht automatisch auf das Apple TV übertragen.

Beim App-Start wird eine vorhandene Registrierung geladen und bei Bedarf erneuert. Nach erfolgreicher DE-Zuordnung lädt die App die echte Kaufbibliothek. Bei einer verspäteten Antwort nach Abmeldung oder Wechsel der Anmeldeoperation werden weder Titel zurückgegeben noch neue Tokens gespeichert. Ein temporärer Startup-Fehler entfernt die zuvor registrierte Sitzung nicht; die Kontoansicht bietet eine Wiederherstellung an.

| Datei | Aufgabe |
| --- | --- |
| [PrimeDeviceProtocol.swift](../App/AmazonService/PrimeDeviceProtocol.swift) | Referenzprofil, Session- und Transporttypen, kontrollierte Redirect-Behandlung |
| [PrimeDeviceAuthentication.swift](../App/AmazonService/PrimeDeviceAuthentication.swift) | HTML-Formulare, OTP, PKCE, Registrierung, Refresh, Startup |
| [PrimeDeviceCredentialStore.swift](../App/AmazonService/PrimeDeviceCredentialStore.swift) | Vollständige Registrierung in einem getrennten Keychain-Eintrag |
| [PrimeDeviceClient.swift](../App/AmazonService/PrimeDeviceClient.swift) | Kontozustand, Sitzungserneuerung, Abbruch, autorisierte Bibliotheksanfragen |
| [PrimeDeviceLibrary.swift](../App/AmazonService/PrimeDeviceLibrary.swift) | Initial- und Folgeseiten, Deduplizierung, Normalisierung |
| [PrimeDeviceDetails.swift](../App/AmazonService/PrimeDeviceDetails.swift) | Titelbezogener Detailabruf mit Jahr, Laufzeit, Genre, Regie, Alter und gegebenenfalls IMDb-Wertung |
| [AmazonAccountView.swift](../App/AmazonService/AmazonAccountView.swift) | Native Anmeldedaten- und Code-Eingabe |

Der bisherige LWA-Client bleibt als getrennte Implementierung mit seinen bestehenden Tests erhalten. Der neue App-Einstieg verwendet `PrimeDeviceClient` direkt.

## Bibliothek

Der Loader übernimmt die gemessene Amazon-Navigation: `libraryInitial/v2.js`, danach `libraryNext/v2.js`, `pageType=yvl`, `paginationType=widgets`, leeres `apiPath` und die jeweils aktuellen Fortsetzungsparameter. Der Server bestimmt den nächsten Index. Undurchsichtige Werte wie `serviceToken` werden als Werte weitergereicht und einmal URL-kodiert. Ein bloßes Hochzählen eines Offsets ersetzt diesen Kontext nicht.

Die App übernimmt nur einen erfolgreich abgeschlossenen Durchlauf. Ein Fehler auf einer Folgeseite erscheint als Ladefehler mit Wiederholungsmöglichkeit. Doppelte Einträge werden zusammengeführt. Originale Amazon-IDs bleiben zusätzlich zu stabilen lokalen IDs erhalten.

Die Bibliothek liefert Mitgliedschaft, aber keine verlässlichen Kaufdaten oder aktuelle Wiedergaberechte. Deshalb gibt es das optionale Modellfeld `inCustomerLibrary`; Kaufbelege und Entitlements werden nicht erfunden. Eigenständige Staffeln ohne mitgelieferte Elternserie oder Staffelnummer erscheinen unter **Serien**. Noch nicht geladene Folgen werden entsprechend bezeichnet.

Nach Abmeldung zeigt die App die ausdrücklich bezeichnete Demobibliothek. Im angemeldeten Zustand zeigen die Prime-Reiter einen Hinweis auf den noch nicht angeschlossenen Prime-Katalog. Amazon-Wiedergabekontexte und FairPlay-Lizenzen sind in diesem Entwicklungsschritt nicht ergänzt; die vorhandenen Wiedergabetests bleiben erreichbar.

## Cover beim Scrollen

Der erste Fix ersetzte die einzelnen `AsyncImage`-Instanzen durch einen gemeinsamen Cache. Der anschließende Nutzerlauf zeigte weiter kurze Bildhaltung und zwei Zeitüberschreitungen beim Abruf öffentlicher Cover. Die beiden betroffenen Originale messen 1920 × 2560 und 2250 × 3000 Pixel, jeweils 3:4; sie sind 5.186.643 und 4.688.713 Bytes groß. Die geprüften Varianten mit `._SX720_.jpg` antworteten mit HTTP 200, messen jeweils 720 × 960 Pixel und sind 187.481 beziehungsweise 79.180 Bytes groß. Diese zwei Proben rechtfertigen keine Aussage über die gesamte Bibliothek und keinen pauschalen Wechsel zu Querformatkacheln. [Bildmessung](evidence/2026-12-01-artwork-and-details.md#öffentliche-bildproben)

[LibraryPosterCache.swift](../App/Library/LibraryPosterCache.swift) verwendet in Version 2 einen nach letzter Nutzung geordneten Speicher mit 96 MiB Budget. Der Dateicache hält verkleinerte Bilder statt der großen Originale und bleibt auf 128 MiB begrenzt. Bereits vorhandene Originaldateien werden beim Lesen umgewandelt. Gleichzeitige Anfragen für dasselbe Bild teilen einen Abruf; insgesamt beginnen höchstens vier Bildtransfers gleichzeitig. Bei einer Zeitüberschreitung erfolgt höchstens eine automatische Wiederholung, danach verhindert eine kurze Wartefrist sofortige neue Versuche derselben Kachel. tvOS darf Cachedateien weiterhin freigeben.

Für die konkret geprüfte öffentliche CDN-Pfadform wird zuerst die kleinere Variante angefordert. Falls der Server diese Variante mit HTTP 400 oder 404 ablehnt, bleibt das Original als Rückfall erhalten. Andere Bild-URLs werden nicht nach einem geratenen Schema umgeschrieben. Bibliothek und Details teilen den Cache. Bildabrufe verwenden keine Amazon-Kontotokens oder Login-Cookies.

Die echte Bibliothek verwendet einen 3:4-Bildrahmen und passt das vollständige Bild darin ein. Die Demobibliothek behält ihre bisherigen 2:3-Karten. `titleImageUrls.POSTER` wird bei der Auswahl bevorzugt; generische Felder wie `BOX_ART` werden nicht automatisch als ein bestimmtes Seitenverhältnis klassifiziert. Aggregierte Diagnosewerte zeigen beim nächsten Gerätelauf die tatsächlich gelesenen Bildformen und gewählten Quellfelder. Der Scrolltest auf dem Apple TV steht für Version 2 noch aus.

## Details und Beschreibungssprache

Der Bibliotheksparser übernimmt Jahre jetzt auch aus den belegten Feldern `publicReleaseDate` und `releaseDate` in Unix-Millisekunden. Negative Zeitstempel für Filme vor 1970 bleiben erhalten. Zusätzlich wird die Laufzeit aus `runtime.valueMillis` erkannt.

Beim Öffnen einer Detailseite lädt [PrimeDeviceDetails.swift](../App/AmazonService/PrimeDeviceDetails.swift) über den aus ScriptGod bekannten Pfad `android/atf/v3.jstl` die Daten des ausgewählten Titels. Abgerufene Details bleiben für 15 Minuten innerhalb der aktuellen Sitzung im Speicher; sie werden nicht für die gesamte Bibliothek vorab geladen. Jahr, Laufzeit, Genre, Regie und Altersangabe erscheinen, soweit Amazon sie liefert. Eine IMDb-Wertung samt Bewertungszahl wird nur angezeigt, wenn diese Felder in der Amazon-Antwort enthalten sind. Es gibt dafür keinen zusätzlichen Drittanbieterabruf.

Bibliotheks- und Detailrequests fordern Deutsch mit `osLocale=de_DE`, `uxLocale=de_DE` und `Accept-Language: de-DE,de;q=0.9` an. Das ist keine Garantie für die Sprache einer gelieferten Beschreibung. [LibrarySynopsis.swift](../App/Library/LibrarySynopsis.swift) bewertet deshalb vorhandene Texte lokal: Eine verlässlich als Deutsch erkannte Detailbeschreibung wird bevorzugt, andernfalls ein entsprechender Bibliothekstext. Fremdsprachige oder zu kurze, uneindeutige Texte bleiben über **Originalbeschreibung anzeigen** erreichbar und erscheinen nicht automatisch als englische Prosa. Es findet keine automatische Übersetzung und keine Änderung der Amazon-Kontosprache statt.

Der bestehende Play-Button in `LibraryTitleView` wird erst mit einer angeschlossenen Wiedergabesitzung angezeigt. Diese Verbindung und der Basis-Prime-Katalog sind weiterhin offen; die Metadatenergänzung implementiert keinen Wiedergabe- oder Prime-Katalogzugriff.

## In Amazon ausgeblendete Käufe

Die Kaufbibliothek zeigt bislang auch Titel, die der Nutzer bereits in Amazons Oberfläche ausgeblendet hat. Die automatische Übernahme dieses Zustands ist noch offen. Der konkrete nächste Ansatz sind die von Amazon gelieferten Bibliotheksfilter und die Statusfelder eines bekanntermaßen ausgeblendeten Kaufs. Die Referenzclients belegen noch kein hierfür verwendbares Statusfeld; `removeAction` allein sagt nicht, ob ein Titel bereits ausgeblendet ist. [Befund und Quellen](evidence/2026-12-01-artwork-and-details.md#bereits-bei-amazon-ausgeblendete-käufe)

## Nachweise und Grenzen

Der [erste native Gerätelauf vom 1. Dezember 2026](evidence/2026-12-01-native-device-library-live.md) bestätigt Registrierung, Startup und 23 Bibliotheksantworten mit HTTP 200: einmal `library_initial` und 22-mal `library_next`. Anschließend bestätigte der Nutzer die sichtbaren Cover der echten Bibliothek auf dem Apple TV. Aus dem Clientablauf folgt, dass die DE-Zuordnung und das Speichern der Sitzung im Schlüsselbund erfolgreich abgeschlossen wurden. Im [späteren Nutzerprotokoll](evidence/2026-12-01-artwork-and-details.md#neues-nutzerprotokoll) folgen Startup und Bibliotheksabruf ohne sichtbaren Login oder neue Registrierung. Das ist ein Indiz für die Wiederverwendung der gespeicherten Sitzung, aber kein separat protokollierter Prozessneustart oder Build-Fingerprint. Eine native Token-Erneuerung ist in diesem Protokoll nicht enthalten.

Eine genaue Titelzahl wurde im nativen Lauf nicht protokolliert. Der getrennte [Python-Lauf](../Tools/PrimeDeviceLogin/evidence/2026-12-01-library-traversal.md) lieferte 445 Einträge und 444 verschiedene Titel auf 23 Seiten, davon 372 Filme und 72 Staffeln. Sein letzter Serverzustand enthielt keine nächste Seite. Diese Zählwerte gehören zum Python-Lauf.

Der Nutzer bestätigte flüssiges Scrollen bei Filmen und Serien, berichtete aber weiter kurze Cachehaltung, beschnitten wirkende Cover und fehlende Detaildaten. Er stellte außerdem klar, dass der zweite vollständige Bibliotheksdurchlauf durch bewusstes **Aktualisieren** ausgelöst wurde. Daraus wird kein automatischer Neuabruf beim Scrollen abgeleitet; ein entsprechender Reload-Guard wurde nicht ergänzt. Der Play-Button und der Prime-Katalog bleiben unabhängig davon offen.

Die isolierten Swift-Prüfungen decken den Formular- und MFA-Ablauf, Registrierung, Refresh, die vorher gefundenen HTML-Fehlerinterpretationen, eine synthetische 23-Seiten-Bibliothek und den Sitzungslebenszyklus ab. Die Testdaten enthalten keine aufgezeichneten Kontodaten. Der [GitHub-Workflow](../.github/workflows/native-device-library.yml) kompiliert auf macOS, baut für tvOS-Simulator und Gerät und prüft den Anmeldedialog sowie die vorhandene Bibliotheksnavigation.

### Historische Prüfung der ersten Coverkorrektur

Der [erfolgreiche macOS-/tvOS-Lauf der ersten Coverkorrektur](https://github.com/vtxm-h/amazon-tvos-poc/actions/runs/46734671371) prüfte Codecommit `cc7b27407db2b485892556846c1e78a60834a7d6` mit Xcode 26.6. Alle 83 Swift-Prüfungen, beide tvOS-Builds und die zwei vorhandenen UI-Tests bestanden. Diese Ergebnisse gehören zu Version 1 und belegen nicht die nachfolgende Cache- und Detailänderung. Der ursprüngliche Geräteclient war zuvor bereits im [Lauf für `3c10688`](https://github.com/vtxm-h/amazon-tvos-poc/actions/runs/46717411238) geprüft worden.

| Prüfung | Ergebnis |
| --- | --- |
| Bestehende Swift-Prüfungen | 61 bestanden |
| Native Geräteauthentifizierung | 6 Prüfgruppen bestanden |
| Native Kaufbibliothek mit synthetischen Antworten | 5 Prüfgruppen bestanden, einschließlich 23 Seiten / 445 Einträge / 444 Titel |
| Nativer Sitzungslebenszyklus | 7 Prüfgruppen bestanden, einschließlich Refresh-Rotation, Abmeldung während einer Antwort und OTP-Abbruch |
| Covercache | 4 Prüfungen bestanden: synchroner Bildtreffer, gemeinsamer Download trotz Kachel-Abbruch, Dateicache bei neuer Instanz und Wiederholung nach ungültigen Daten |
| tvOS-Simulatorbuild | Erfolgreich kompiliert |
| tvOS-Gerätebuild | Ohne Signierung erfolgreich kompiliert |
| Konto- und Bibliotheks-UI | Beide Tests bestanden: native Anmeldefelder mit leerem Schlüsselbund; Grid-Navigation und Fokus nach Rückkehr aus Filmdetails |
| Native Amazon-Anmeldung auf dem Apple TV | Registrierung und Startup jeweils HTTP 200; nachfolgende Bibliotheksabrufe erfolgreich |
| Echte Bibliothek auf dem Apple TV | 23 Bibliotheksantworten mit HTTP 200; sichtbare Cover vom Nutzer bestätigt; keine native Titelzählung |
| Wiederaufnahme und Token-Erneuerung auf dem Apple TV | In diesem Gerätelauf nicht separat gemessen |

Der CI-Lauf führte keinen Amazon-Login aus und installierte keine App auf dem physischen Apple TV. Der anschließend vom Nutzer ausgeführte Gerätelauf ist der oben verlinkte separate Live-Nachweis.

Der erste unsignierte Simulator-UI-Lauf zeigte die Anmeldefelder, aber einen abweichenden Kontostatus. Für den abschließenden UI-Lauf wurde die App ad hoc signiert; danach bestand auch die Prüfung des abgemeldeten Kontozustands. Der Anwendungs-Code und seine Behandlung von Keychain-Fehlern wurden dafür nicht geändert. Die beiden ausgewählten Tests endeten am 1. Dezember 2026 mit `Executed 2 tests, with 0 failures` und `TEST SUCCEEDED`.

### Prüfung der Nachbesserung v2

Der [macOS-/tvOS-Lauf für Codecommit `5786c3b1537da58de9805b78a2be148d655c5f59`](https://github.com/vtxm-h/amazon-tvos-poc/actions/runs/46741663176) bestand unter Xcode 26.6. Erfolgreich waren insgesamt 98 Swift-Prüfungen: 61 bestehende Prüfungen, 6 Authentifizierungs-, 6 Bibliotheks-, 9 Sitzungs-, 9 Covercache-, 4 Detail- und 3 Sprachprüfungen. Simulatorbuild und unsignierter Gerätebuild endeten mit `BUILD SUCCEEDED`. Die zwei bestehenden UI-Tests für die native Anmeldeansicht und die Fokuswiederherstellung nach Filmdetails endeten mit `Executed 2 tests, with 0 failures` und `TEST SUCCEEDED`.

Der CI-Lauf verwendete isolierte Antworten und führte keinen Amazon-Kontologin oder authentifizierten Detailabruf aus. Auf dem physischen Apple TV stehen Coverhaltung, Detailabruf und Beschreibungsauswahl für diese Version noch aus.

## Auf dem Entwicklungsmac öffnen

Der vorhandene separate Checkout liegt unter `/Users/benlax/Main/Projekte/Standards/Build/codex/amazon-tvos-native-device-library`. Zum erneuten Öffnen genügt:

```bash
cd "/Users/benlax/Main/Projekte/Standards/Build/codex/amazon-tvos-native-device-library" &&
open FairPlayPOC.xcodeproj
```

Für eine neuere Version im vorhandenen Checkout:

```bash
cd "/Users/benlax/Main/Projekte/Standards/Build/codex/amazon-tvos-native-device-library" &&
git fetch origin feature/native-device-library &&
git merge --ff-only origin/feature/native-device-library &&
open FairPlayPOC.xcodeproj
```

Nur bei einer erstmaligen Einrichtung, wenn dieser Checkout noch nicht vorhanden ist, wird der Worktree angelegt:

```bash
cd "/Users/benlax/Main/Projekte/Standards/Build/codex/amazon-tvos-poc" &&
git fetch origin feature/native-device-library &&
git worktree add --detach "/Users/benlax/Main/Projekte/Standards/Build/codex/amazon-tvos-native-device-library" origin/feature/native-device-library &&
open "/Users/benlax/Main/Projekte/Standards/Build/codex/amazon-tvos-native-device-library/FairPlayPOC.xcodeproj"
```

Der frühere Checkout im Downloads-Verzeichnis war später als `prunable` gemeldet; die Ursache seines Dateiverlusts ist unbekannt. Die aktuelle Anleitung verwendet den vorhandenen stabilen Pfad.

In Xcode das Scheme **FairPlayPOC**, das gekoppelte Apple TV und das bereits eingerichtete Signierungsteam auswählen. Apple TV aufwecken und **Run** beziehungsweise **Cmd-R** ausführen. In der App bei Bedarf **Amazon-Konto** öffnen, anmelden und den Bestätigungscode eingeben. Danach zur Bibliothek zurückkehren. Die eigene Bibliothek erscheint unter **Filme** und **Serien**. Die Anzahl kann sich gegenüber dem früheren Lauf ändern, wenn sich der Kontobestand geändert hat.

Lokale Offline-Prüfung mit Xcode:

```bash
bash Scripts/check-local.sh unit
```

Nur die neuen Geräteclient-Prüfungen:

```bash
bash Scripts/check-prime-device-client.sh
```

Die Wiederaufnahme nach einem App-Neustart und ein Bibliotheksrefresh prüfen anschließend die gespeicherte Registrierung. Bei einer zusätzlichen Amazon-Challenge, die keine unterstützte OTP-Abfrage ist, zeigt die App einen konkreten Hinweis; dieser Fall ist nicht als erfolgreicher Login behandelt.

Die eigenen Diagnosezeilen melden beim echten Transport feste Operationsnamen und HTTP-Status, etwa `prime_device operation=register http=200`. `prime_library operation=metadata_summary` ergänzt aggregierte Titel- und Metadatenzahlen; `poster_cache version=2` kennzeichnet die Cachekonfiguration und Treffer-/Transferzahlen. Diese eigenen Zeilen enthalten keine Titel, Bild-URLs, Kontotokens oder Antwortinhalte. Zusätzliche URLSession-Systemmeldungen können bei Bildfehlern öffentliche Coveradressen nennen, wie im Nutzerprotokoll beobachtet.

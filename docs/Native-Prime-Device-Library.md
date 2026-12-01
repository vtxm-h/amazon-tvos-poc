# Native Prime-Geräteanmeldung und Kaufbibliothek

Stand: 1. Dezember 2026. Branch: `feature/native-device-library`.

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
| [AmazonAccountView.swift](../App/AmazonService/AmazonAccountView.swift) | Native Anmeldedaten- und Code-Eingabe |

Der bisherige LWA-Client bleibt als getrennte Implementierung mit seinen bestehenden Tests erhalten. Der neue App-Einstieg verwendet `PrimeDeviceClient` direkt.

## Bibliothek

Der Loader übernimmt die gemessene Amazon-Navigation: `libraryInitial/v2.js`, danach `libraryNext/v2.js`, `pageType=yvl`, `paginationType=widgets`, leeres `apiPath` und die jeweils aktuellen Fortsetzungsparameter. Der Server bestimmt den nächsten Index. Undurchsichtige Werte wie `serviceToken` werden als Werte weitergereicht und einmal URL-kodiert. Ein bloßes Hochzählen eines Offsets ersetzt diesen Kontext nicht.

Die App übernimmt nur einen erfolgreich abgeschlossenen Durchlauf. Ein Fehler auf einer Folgeseite erscheint als Ladefehler mit Wiederholungsmöglichkeit. Doppelte Einträge werden zusammengeführt. Originale Amazon-IDs bleiben zusätzlich zu stabilen lokalen IDs erhalten.

Die Bibliothek liefert Mitgliedschaft, aber keine verlässlichen Kaufdaten oder aktuelle Wiedergaberechte. Deshalb gibt es das optionale Modellfeld `inCustomerLibrary`; Kaufbelege und Entitlements werden nicht erfunden. Eigenständige Staffeln ohne mitgelieferte Elternserie oder Staffelnummer erscheinen unter **Serien**. Noch nicht geladene Folgen werden entsprechend bezeichnet.

Nach Abmeldung zeigt die App die ausdrücklich bezeichnete Demobibliothek. Im angemeldeten Zustand zeigen die Prime-Reiter einen Hinweis auf den noch nicht angeschlossenen Prime-Katalog. Amazon-Wiedergabekontexte und FairPlay-Lizenzen sind in diesem Entwicklungsschritt nicht ergänzt; die vorhandenen Wiedergabetests bleiben erreichbar.

## Cover beim Scrollen

Der gemeldete Gerätelauf verwendete für jede Kachel ein eigenes `AsyncImage`. Die anschließende Korrektur ersetzt dies durch [LibraryPosterCache.swift](../App/Library/LibraryPosterCache.swift): Alle Kacheln und Detailansichten verwenden denselben Bildspeicher. Bereits dekodierte Cover werden beim Wiederanzeigen sofort übernommen. Gleichzeitige Anfragen für dieselbe URL teilen einen Download; das Verlassen einer Kachel bricht diesen gemeinsamen Abruf nicht ab.

Der Speicher hält verkleinerte Bitmaps mit höchstens 960 Pixeln an der längsten Seite und einem Cachebudget von 64 MiB. Ein getrennter Dateicache von höchstens 128 MiB hält heruntergeladene Bilder für erneutes Anzeigen nach einer Speicherfreigabe oder einem App-Neustart vor. Ältere Dateieinträge werden bei Platzbedarf entfernt. tvOS darf diesen Cache ebenfalls freigeben. Bildabrufe verwenden keine Amazon-Kontotokens oder Login-Cookies.

Die Änderung betrifft die Coveranzeige. Ein weiterer Test auf dem physischen Apple TV muss das Scrollverhalten der korrigierten Version bestätigen. Der bestehende Play-Button in `LibraryTitleView` wird erst mit einer angeschlossenen Wiedergabesitzung angezeigt; diese wird im nativen Geräteclient noch nicht erzeugt.

## Nachweise und Grenzen

Der [native Gerätelauf vom 1. Dezember 2026](evidence/2026-12-01-native-device-library-live.md) bestätigt Registrierung, Startup und 23 Bibliotheksantworten mit HTTP 200: einmal `library_initial` und 22-mal `library_next`. Anschließend bestätigte der Nutzer die sichtbaren Cover der echten Bibliothek auf dem Apple TV. Aus dem Clientablauf folgt, dass die DE-Zuordnung und das Speichern der Sitzung im Schlüsselbund erfolgreich abgeschlossen wurden. Wiederaufnahme nach einem App-Neustart und native Token-Erneuerung sind damit noch nicht separat gemessen.

Eine genaue Titelzahl wurde im nativen Lauf nicht protokolliert. Der getrennte [Python-Lauf](../Tools/PrimeDeviceLogin/evidence/2026-12-01-library-traversal.md) lieferte 445 Einträge und 444 verschiedene Titel auf 23 Seiten, davon 372 Filme und 72 Staffeln. Sein letzter Serverzustand enthielt keine nächste Seite. Diese Zählwerte gehören zum Python-Lauf.

Zwei Bedienbefunde bleiben aus dem nativen Gerätelauf offen: Beim Hoch- und Herunterscrollen laden bereits sichtbare Cover erneut, und der Nutzer sieht keinen Play-Button. Das erneute Laden der Cover ist noch kein Nachweis wiederholter Bibliotheksabrufe. Der Geräteclient liefert derzeit Bibliotheksdaten; ein titelbezogener Amazon-Wiedergabekontext samt FairPlay-Lizenzzugriff ist noch nicht angeschlossen. Der Lauf belegt keine Korrektur des Cover-Verhaltens und keinen Amazon-Wiedergabestart.

Die isolierten Swift-Prüfungen decken den Formular- und MFA-Ablauf, Registrierung, Refresh, die vorher gefundenen HTML-Fehlerinterpretationen, eine synthetische 23-Seiten-Bibliothek und den Sitzungslebenszyklus ab. Die Testdaten enthalten keine aufgezeichneten Kontodaten. Der [GitHub-Workflow](../.github/workflows/native-device-library.yml) kompiliert auf macOS, baut für tvOS-Simulator und Gerät und prüft den Anmeldedialog sowie die vorhandene Bibliotheksnavigation.

Der [erfolgreiche macOS-/tvOS-Lauf der Coverkorrektur](https://github.com/vtxm-h/amazon-tvos-poc/actions/runs/46734671371) prüfte Codecommit `cc7b27407db2b485892556846c1e78a60834a7d6` mit Xcode 26.6. Alle 83 Swift-Prüfungen, beide tvOS-Builds und die zwei vorhandenen UI-Tests bestanden. Der ursprüngliche Geräteclient war zuvor bereits im [Lauf für `3c10688`](https://github.com/vtxm-h/amazon-tvos-poc/actions/runs/46717411238) geprüft worden.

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

Die Xcode-Konsole meldet beim echten Transport feste Operationsnamen und HTTP-Status, etwa `prime_device operation=register http=200`. URLs, Abfrageparameter, Anmeldeformulare, Codes, Tokens und Antwortinhalte werden dabei nicht ausgegeben.

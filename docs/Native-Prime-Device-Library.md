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

## Nachweise und Grenzen

Der [erfolgreiche Python-Lauf](../Tools/PrimeDeviceLogin/evidence/2026-12-01-library-traversal.md) ist der bisherige Live-Nachweis: 23 Bibliotheksanfragen mit HTTP 200, 445 gelieferte Einträge, 444 verschiedene Titel, davon 372 Filme und 72 Staffeln. Der letzte Serverzustand enthielt keine nächste Seite. Dieser Befund wird nicht als bereits erfolgter nativer tvOS-Test ausgegeben.

Die isolierten Swift-Prüfungen decken den Formular- und MFA-Ablauf, Registrierung, Refresh, die vorher gefundenen HTML-Fehlerinterpretationen, eine synthetische 23-Seiten-Bibliothek und den Sitzungslebenszyklus ab. Die Testdaten enthalten keine aufgezeichneten Kontodaten. Der [GitHub-Workflow](../.github/workflows/native-device-library.yml) kompiliert auf macOS, baut für tvOS-Simulator und Gerät und prüft den Anmeldedialog sowie die vorhandene Bibliotheksnavigation.

Der [erfolgreiche macOS-/tvOS-Lauf](https://github.com/vtxm-h/amazon-tvos-poc/actions/runs/46717411238) prüfte Codecommit `3c10688ba9cde8f1ff608e098c7df65b084d14b9` mit Xcode 26.6. Der Gesamtlauf war erfolgreich. Spätere reine Dokumentationsänderungen verändern diesen Code nicht.

| Prüfung | Ergebnis |
| --- | --- |
| Bestehende Swift-Prüfungen | 61 bestanden |
| Native Geräteauthentifizierung | 6 Prüfgruppen bestanden |
| Native Kaufbibliothek | 5 Prüfgruppen bestanden, einschließlich 23 Seiten / 445 Einträge / 444 Titel |
| Nativer Sitzungslebenszyklus | 7 Prüfgruppen bestanden, einschließlich Refresh-Rotation, Abmeldung während einer Antwort und OTP-Abbruch |
| tvOS-Simulatorbuild | Erfolgreich kompiliert |
| tvOS-Gerätebuild | Ohne Signierung erfolgreich kompiliert |
| Konto- und Bibliotheks-UI | Beide Tests bestanden: native Anmeldefelder mit leerem Schlüsselbund; Grid-Navigation und Fokus nach Rückkehr aus Filmdetails |
| Native Amazon-Anmeldung auf dem Apple TV | Noch nicht ausgeführt |

Ein neuer Amazon-Login und die Darstellung der echten Bibliothek auf dem physischen Apple TV stehen für diesen Swift-Stand noch aus. Die aktuelle App wurde von diesem Lauf nicht auf dem Gerät installiert.

Der erste unsignierte Simulator-UI-Lauf zeigte die Anmeldefelder, aber einen abweichenden Kontostatus. Für den abschließenden UI-Lauf wurde die App ad hoc signiert; danach bestand auch die Prüfung des abgemeldeten Kontozustands. Der Anwendungs-Code und seine Behandlung von Keychain-Fehlern wurden dafür nicht geändert. Die beiden ausgewählten Tests endeten am 1. Dezember 2026 mit `Executed 2 tests, with 0 failures` und `TEST SUCCEEDED`.

## Auf dem Entwicklungsmac öffnen

Dieser Ablauf legt einen separaten Checkout an und lässt die vorhandenen lokalen Änderungen im bisherigen Projektverzeichnis stehen:

```bash
cd "/Users/benlax/Main/Projekte/Standards/Build/codex/amazon-tvos-poc" &&
git fetch origin feature/native-device-library &&
PRIME_NATIVE_DIR="$(mktemp -d "$HOME/Downloads/amazon-tvos-native.XXXXXX")" &&
git worktree add --detach "$PRIME_NATIVE_DIR" FETCH_HEAD &&
cd "$PRIME_NATIVE_DIR" &&
open FairPlayPOC.xcodeproj
```

In Xcode das Scheme **FairPlayPOC**, das gekoppelte Apple TV und das bereits eingerichtete Signierungsteam auswählen, dann **Run**. In der App **Amazon-Konto** öffnen, anmelden und gegebenenfalls den Bestätigungscode eingeben. Danach zur Bibliothek zurückkehren. Die eigene Bibliothek sollte unter **Filme** und **Serien** erscheinen. Die Anzahl kann sich gegenüber dem früheren Lauf ändern, wenn sich der Kontobestand geändert hat.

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

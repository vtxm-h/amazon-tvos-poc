# Native Geräteanmeldung und sichtbare Kaufbibliothek, 1. Dezember 2026

## Quelle und Umfang

Der Nutzer lieferte das Xcode-Protokoll eines Laufs der eigenen tvOS-App auf seinem Apple TV und bestätigte anschließend die sichtbaren Cover der echten Bibliothek. Beim Hoch- und Herunterscrollen laden die Cover laut Nutzer erneut; außerdem sieht er keinen Play-Button. Dieses Dokument fasst den Gerätelauf und die anschließende Beobachtung zusammen. Es enthält keine Kontodaten, Geräte-IDs oder Rohsystemlogs.

Die vorher vorgelegte Worktree-Ausgabe ordnete den geöffneten Checkout dem Commit `5ed0d87` auf dem Entwicklungsstand `feature/native-device-library` zu. Das Laufprotokoll selbst enthält keine Commit-Kennung. Die folgenden Schlussfolgerungen zum Steuerfluss beziehen sich auf den zugehörigen nativen Geräteclient.

## Beobachteter Ablauf

| Operation oder Beobachtung | Ergebnis | Herkunft |
| --- | --- | --- |
| `signin` | HTTP 200, 302, 200, 302 in dieser Reihenfolge | Xcode-Protokoll |
| `register` | Einmal HTTP 200 | Xcode-Protokoll |
| `startup` | Einmal HTTP 200 | Xcode-Protokoll |
| `library_initial` | Einmal HTTP 200 | Xcode-Protokoll |
| `library_next` | 22-mal HTTP 200 | Xcode-Protokoll |
| Bibliotheksantworten insgesamt | 23, alle HTTP 200 | Zählung der Bibliotheksoperationen |
| Echte Bibliothek mit Covern am Fernseher | Sichtbar | Nutzerbestätigung nach dem Lauf |
| Cover beim Hoch- und Herunterscrollen | Laden erneut | Nutzerbeobachtung |
| Play-Button | Vom Nutzer nicht gesehen | Nutzerbeobachtung |

## Was der Ablauf zusätzlich belegt

Der Live-Einstieg in [PrimeDeviceClient.swift](../../App/AmazonService/PrimeDeviceClient.swift) verwendet den [Schlüsselbundspeicher](../../App/AmazonService/PrimeDeviceCredentialStore.swift). Zwischen Registrierung und Bibliotheksabruf muss der Client die Registrierungsantwort in eine Sitzung einlesen, diese speichern, die Startup-Antwort verarbeiten, den deutschen Marktplatz akzeptieren und den vorbereiteten Sitzungsdatensatz erneut speichern. Erst dann erreicht er den Zustand `signedIn`, in dem `load()` die Bibliothek anfordert. Die folgenden erfolgreichen Bibliotheksoperationen belegen deshalb mehr als einen isolierten HTTP-200-Status der Registrierung: Diese Zwischenschritte wurden im bekannten Ablauf ohne Fehler abgeschlossen.

Der [HTTP-Transport](../../App/AmazonService/PrimeDeviceProtocol.swift) protokolliert den Status vor der Verarbeitung des Antwortinhalts. Im [Bibliotheksloader](../../App/AmazonService/PrimeDeviceLibrary.swift) wird die nächste Seite erst nach Prüfung und Verarbeitung der vorherigen Seite angefordert. Die 22 Folgeanfragen belegen somit die Verarbeitung der ersten 22 Antworten weit genug für die jeweilige Fortsetzung. Allein der letzte HTTP-200-Status würde keinen erfolgreichen Abschluss der letzten Seite belegen. Die anschließende Nutzerbestätigung ergänzt den Nachweis um die tatsächlich sichtbare native Bibliothek.

Das native Protokoll enthält weder eine Titelzählung noch eine abschließende Pagination-Zusammenfassung. Eine genaue Anzahl oder ein unabhängiger Abgleich des gesamten Kontobestands wird hier daher nicht behauptet. Ebenso fehlen in diesem Lauf ein separat beobachtetes Wiederöffnen mit gespeicherter Sitzung und eine native Token-Erneuerung.

## Getrennte Referenz- und CI-Ergebnisse

Der [Python-Referenzlauf](../../Tools/PrimeDeviceLogin/evidence/2026-12-01-library-traversal.md) verarbeitete separat 23 Seiten mit 445 Einträgen und 444 verschiedenen Titeln, darunter 372 Filme und 72 Staffeln. Dort wurden keine ungeparsten Titelknoten und das Ende der Serverpagination gemeldet. Die übereinstimmende Anzahl von 23 Bibliotheksanfragen überträgt diese Titelzahlen nicht auf den nativen Lauf.

Der [CI-Lauf für `3c10688`](https://github.com/vtxm-h/amazon-tvos-poc/actions/runs/46717411238) prüfte die Swift-Implementierung, Simulator- und Gerätebuild sowie zwei UI-Tests. Nur für diesen CI-Lauf gilt: kein Amazon-Login, keine an Amazon gesendeten Zugangsdaten und keine Installation auf dem physischen Apple TV. Der vom Nutzer ausgeführte Live-Lauf ist ein separater Nachweis.

## Offene Befunde

- **Cover laden erneut.** Der Nutzer beobachtet das erneute Laden beim Scrollen. Das Protokoll weist keine nachfolgende Wiederholung des gesamten Bibliotheksabrufs aus. Ob ein bereits geladenes Bild aus dem Speicher fällt oder erneut über das Netzwerk bezogen wird, wurde in diesem Lauf nicht gemessen. Eine Korrektur ist durch diesen Lauf nicht bestätigt.
- **Play-Button fehlt.** Der Nutzer sieht keinen Abspieleinstieg. Der native Geräteclient stellt bislang Bibliotheksdaten bereit; die Verbindung zu einem frischen Amazon-Wiedergabekontext mit passendem FairPlay-Lizenzzugriff fehlt. Dieser Lauf enthält weder eine Amazon-Lizenzanfrage noch einen Filmstart.
- **Systemmeldungen.** Die XPC-, Tastatur- und CoreUI-Meldungen verhinderten die dokumentierte Registrierung und Bibliotheksanzeige nicht. Die beiden Dateizugriffsfehler am Ende nennen keine Datei und keinen zugehörigen App-Aufruf. Ihre Ursache und ihr Bezug zum Cover-Verhalten bleiben ungeklärt.

Der frühere Checkout im Downloads-Verzeichnis war als `prunable` gemeldet. Die Ursache des Dateiverlusts wurde nicht ermittelt. Die [aktuelle Öffnungsanleitung](../Native-Prime-Device-Library.md#auf-dem-entwicklungsmac-öffnen) verwendet den vorhandenen stabilen Worktree unter `/Users/benlax/Main/Projekte/Standards/Build/codex/amazon-tvos-native-device-library` und trennt das Öffnen von der erstmaligen Erstellung.

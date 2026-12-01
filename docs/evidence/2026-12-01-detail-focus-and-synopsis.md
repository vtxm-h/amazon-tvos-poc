# Erreichbare Detailaktionen und direkt sichtbare Ersatzbeschreibung

Stand: 1. Dezember 2026. Ausgangspunkt: `38ff5b32fc8b756a6b34dd0b7ea7895ea74b4b4d` auf `feature/native-device-library`.

## Beobachtung auf dem Apple TV

Der Nutzer bestätigte die dunkelblaue Farbpalette und fünf Filme pro Reihe. In der Detailansicht konnte er von **Zurück** aus nicht nach unten zu **Wiedergabe prüfen** oder **Trailer prüfen** wechseln. Außerdem soll eine vorhandene deutsche Originalbeschreibung sofort erscheinen, wenn kein englischer Text verfügbar ist; Englisch bleibt bevorzugt.

## Korrektur

Die Ressourcenaktionen standen rechts unter sämtlichen Metadaten und der Beschreibung. Der Zurück-Button stand dagegen links über dem Poster. Damit lagen die Fokusziele seitlich versetzt und bei langen Texten zusätzlich weit unterhalb des sichtbaren Ausschnitts. Die vorige UI-Prüfung öffnete nur eine Demodetailseite und kehrte zurück; sie prüfte diese zusätzlichen Aktionen nicht.

`LibraryTitleView` zeigt die Ressourcenaktionen jetzt in einer eigenen linksbündigen Zeile direkt unter der oberen Navigation. Die Navigations- und Aktionsbereiche verwenden über ihre volle Breite `focusSection()`. Lange Beschreibungen stehen darunter. Die Tasten bleiben während einer asynchronen Prüfung fokussierbar; ein bereits vorhandener `resourceRequest` verhindert parallele Auslösungen. [Apple zu Fokusbereichen](https://developer.apple.com/documentation/swiftui/view/focussection())

Die Sprachauswahl in `LibrarySynopsis` bleibt erhalten. Ihr gewählter Text wird nun immer unmittelbar angezeigt. Der zusätzliche Originalbeschreibung-Button und sein Zustand entfallen. Somit erscheinen englische Texte bevorzugt und ein vorhandener deutscher oder anderssprachiger Ersatztext ohne weitere Auswahl.

## Gezielte Prüfung

Codecommit: [`e2d6dbb`](https://github.com/vtxm-h/amazon-tvos-poc/commit/e2d6dbbbad3389e3015f653d20ef1c7b97a81b5c).

Der ausschließlich im Debug-Build verfügbare Startparameter `--ui-test-library-details` versorgt die bestehende Bibliotheks- und Detailansicht mit lokalen Testdaten. Die Testdaten enthalten eine lange deutsche Beschreibung, eine englische Detailbeschreibung und unterschiedliche asynchrone Film-/Trailer-Ergebnisse. Der Modus überspringt Kontowiederherstellung und Konto-Observations und ruft Amazon nicht auf. Release-Builds enthalten diese Testdaten nicht.

- `testDetailGermanFallbackAndResourceActionsRemainReachable` prüft die direkt sichtbare deutsche Beschreibung und den Weg mit der Fernbedienung: Zurück, Runter zur Filmprüfung, Rechts zur Trailerprüfung, Auswahl, Links zur Filmprüfung, Auswahl, Hinauf zu Zurück und Menü zurück zur ursprünglichen Kachel. Nach beiden asynchronen Ergebnissen wird der erhaltene Fokus geprüft.
- `testDetailPrefersEnglishWithoutChangingLibraryTitle` prüft die englische Beschreibung bei weiterhin deutschem Bibliothekstitel und die Rückkehr zur Kachel.

Der [macOS-/tvOS-Lauf](https://github.com/vtxm-h/amazon-tvos-poc/actions/runs/46756235460) für `e2d6dbbbad3389e3015f653d20ef1c7b97a81b5c` bestand unter Xcode 26.6. Erfolgreich waren die 106 bestehenden Swift-Prüfungen, Simulatorbuild, unsignierter Gerätebuild und alle vier ausgewählten UI-Tests. Beide neuen Detailtests bestanden ebenso wie die bisherigen Konto- und Rastertests. Das Protokoll enthält zweimal `BUILD SUCCEEDED`, `Executed 4 tests, with 0 failures` und `TEST SUCCEEDED`. Eine erneute Bedienungsprüfung auf dem physischen Apple TV wurde in diesem Arbeitslauf nicht durchgeführt.

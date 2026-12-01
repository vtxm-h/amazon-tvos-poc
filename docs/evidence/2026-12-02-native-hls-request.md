# Direkter HLS-Anfrageversuch mit der bestehenden Gerätesitzung

Stand: 02.12.2026. Branch: `feature/native-device-library`.

## Ausgangspunkt

Der Nutzer bestätigte auf dem Apple TV, dass **Wiedergabe prüfen** und **Trailer prüfen** jeweils die Meldung über zurückgegebene Ressourcen anzeigen. Diese Version forderte ausdrücklich DASH/CENC an. Ein HLS-Stream oder eine neue FairPlay-Lizenz wurde damit nicht gemessen.

Die anschließend hochgeladene alte Playerreferenz wurde untersucht und mit Prüfsummen im Repository gesichert: [native FairPlay-Referenz](../research/2026-12-02-native-fairplay-reference/README.md). Sie belegt die vollständige SKD-Kennung als UTF-8 für den damals erfolgreichen nativen SPC. Außerdem belegt sie den Lizenzbody mit `playbackEnvelope`, `sessionHandoffToken` und `licenseChallenge` sowie die CKC-Antwort unter `fairPlayLicense.license`. Der damalige Ressourcenrequest und die vollständige Lizenz-URL kamen dynamisch aus Safari. Ein eigenständiger Apple-Ressourcenbuilder ist in diesen Dateien nicht vorhanden.

## Änderung

Die aktuelle Detailansicht bietet **Apple-Wiedergabe prüfen** und **Apple-Trailer prüfen**. Beide verwenden den vorhandenen Geräteclient und senden einen Ressourcenrequest nach:

```text
POST https://atv-ps-eu.amazon.de/cdp/catalog/GetPlaybackResources
```

Gegenüber dem nachgebauten ScriptGod-Request ändern sich ausschließlich zwei Query-Werte:

| Parameter | Bisherige Referenz | Neuer Versuch |
| --- | --- | --- |
| `deviceStreamingTechnologyOverride` | `DASH` | `HLS` |
| `deviceDrmOverride` | `CENC` | `FAIRPLAY` |

**Diese Kombination ist ein Implementierungsexperiment.** Ihre Annahme durch den Endpunkt ist noch nicht nachgewiesen. Die Werte stammen nicht aus der wiedergefundenen Safari-Requestvorlage; eine solche vollständige Vorlage liegt weiterhin nicht vor. Gerätekennung, registrierter Gerätetyp, Titel, Material, Marktplatz, Header und angeforderte Ressourcen bleiben dieselben. Es wird keine andere Geräteidentität erfunden oder eine neue Anmeldung ausgeführt. Es werden auch keine unbelegten Zertifikats-/Lizenznamen in `desiredResources` ergänzt.

Jede Betätigung erzeugt einen einzelnen Ressourcenversuch. Nur der bereits bestehende Umgang mit HTTP 401 kann einmal denselben Request nach Token-Erneuerung wiederholen. Es gibt keine automatische Suche durch verschiedene Geräte- oder DRM-Profile. Der unveränderte DASH-Referenzrequest bleibt im Code gezielt aufrufbar.

Die Antwort wird unabhängig vom angeforderten Format ausgewertet. Ein zurückgegebenes DASH-Manifest bleibt in Anzeige und Diagnose DASH, auch wenn HLS angefordert wurde. Die App zeigt HTTP-Status, erkanntes Format und die Anwesenheit der bereits bekannten FairPlay-Zertifikats-, Schlüssel- und Handoff-Felder. Diese Felder werden nicht als gültige Lizenz ausgegeben. Private URLs, Token, Zertifikatswerte und Schlüsselkennungen erscheinen nicht im Bericht.

## Noch kein neuer Filmstart

Dieser Schritt misst den offenen Formatübergang mit der heute tatsächlich registrierten Sitzung. Er löst keinen Medienabruf und keinen Lizenzrequest aus. Der native Player ist dadurch noch nicht mit dem Geräteclient verbunden. Ein fehlender oder abweichender Ressourcenbefund ist ein Ergebnis dieses konkreten Requests und kein Nachweis einer generellen Ablehnung der App durch Amazon.

Für die vollständige Verbindung bleiben ein passender HLS-/FairPlay-Kontext sowie dessen konkreter Lizenzzugriff mit der aktuellen Sitzung erforderlich. Die wiedergefundene UTF-8-Abbildung und das Lizenzformat stehen dafür jetzt als echte Quellreferenz bereit.

## Prüfung

Gezielte Offline-Prüfungen vergleichen die Referenz- und Versuchsrequests, prüfen die unveränderte Geräte-/Titelbindung und verlangen, dass eine HTTP-200-DASH-Antwort weiterhin als DASH angezeigt wird. Eine HTTP-400-Antwort darf keinen automatischen Profilwechsel auslösen. Die bestehende Clientprüfung deckt Token-Erneuerung und Abmeldung auch für den HLS-Versuch ab. Der Simulatorfall kontrolliert die erreichbaren Prüftasten und die neue Formatanzeige.

Für Codecommit `36d40ac2be55ef2385c6db52268f4975b40a3530` bestand der [GitHub-CI-Lauf](https://github.com/vtxm-h/amazon-tvos-poc/actions/runs/46769609165): 107 Swift-Prüfungen, tvOS-Simulatorbuild, unsignierter Apple-TV-Gerätebuild und alle vier ausgewählten Simulator-UI-Tests mit null Fehlern. Die UI-Tests prüften Anmeldeansicht, Rückkehr zur Bibliothek, erreichbare Ressourcenaktionen mit sichtbarer Formatanzeige und die Beschreibungsauswahl. Sie verwendeten lokale Debug-Fixtures.

Ein authentifizierter Amazon-Aufruf für diesen neuen Versuch wurde hier nicht ausgeführt; die aktuelle Sitzung liegt auf dem Apple TV des Nutzers. Der CI-Erfolg belegt weder die Annahme der experimentellen Formatwerte durch Amazon noch eine neue FairPlay-Lizenz oder Wiedergabe.

## Gerätelauf

Den aktuellen Branch im stabilen Worktree aktualisieren, in Xcode bauen und am aufgeweckten Apple TV starten. Bei einem bekannten Kauffilm zuerst **Apple-Wiedergabe prüfen**, danach **Apple-Trailer prüfen** wählen. Die Ergebniszeilen oder die jeweiligen `prime_playback`-Zeilen reichen für den nächsten Schritt. Eine erneute Anmeldung ist nur nötig, wenn die vorhandene Sitzung tatsächlich abgelaufen oder abgemeldet ist.

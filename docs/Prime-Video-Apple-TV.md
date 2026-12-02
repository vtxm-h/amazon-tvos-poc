# Prime Video auf Apple TV · Projektdokumentation

Stand 02.12.2026. Projekt `amazon-tvos-poc`. Dokumentiert sind Quellcodeanalysen, verworfene Ansätze, gebaute Prototypen und die Ergebnisse am physischen Apple TV.

**Ein deutscher Amazon-Kauffilm lief bereits im eigenen tvOS-Player mit bewegtem Bild und Ton.** In derselben bestehenden Safari-Sitzung ließen sich zwei Amazon-Filme nacheinander im offiziellen Webplayer starten. Eine separate Kontrolle auf dem Apple TV prüfte zwei echte FairPlay-Lizenzen für öffentliche Teststreams über dieselbe Kopplung. Der fehlende Schritt für die gesamte Kaufbibliothek ist eine dauerhaft nutzbare Quelle, die der eigenen tvOS-App zu jedem ausgewählten Amazon-Film einen aktuellen Wiedergabekontext und den passenden Lizenzzugriff liefert.

**Die native Geräteanmeldung und die Anzeige der echten Kaufbibliothek sind inzwischen am Apple TV bestätigt.** Der Nutzerlauf lieferte 23 Bibliotheksantworten mit HTTP 200; anschließend waren die Cover sichtbar. Der neue Geräteclient hat noch keinen Amazon-Film gestartet. [Nativer Gerätelauf](evidence/2026-12-01-native-device-library-live.md)

**Aktueller Schritt: HLS-Antwort erhalten, konkrete FairPlay-Daten untersuchen.** Das Nutzerfoto zeigt für **From Dusk Till Dawn [dt./OV]** HTTP 200 und eine als HLS erkannte URL aus der nativen Gerätesitzung. Die bekannten modernen Zertifikats-, Schlüssel- und Handoff-Feldpfade wurden nicht gefunden. Der neue Mac-Helfer liest mit der vorhandenen separaten Mac-Sitzung die Ressourcenstruktur und höchstens zwei Playlists je Film-/Traileranfrage. Ein neuer Filmstart oder Lizenzabruf ist damit noch nicht implementiert. [HLS-Beobachtung und Diagnose](evidence/2026-12-02-native-hls-live.md) · [Archivierte Playerreferenz](research/2026-12-02-native-fairplay-reference/README.md)

## 1. Ziel und Messkriterien

Die eigene App soll die Amazon.de-Kaufbibliothek anzeigen und einen Film aus der nativen Detailseite im vorhandenen AVFoundation-/FairPlay-Player starten. Für den Zwei-Film-Versuch sollte die bestehende Safari-Sitzung einmal gekoppelt bleiben. Beide Starts sollten vom Apple TV ausgehen und ohne erneuten Login und ohne manuelles Starten in Safari funktionieren. Der vorhandene FairPlay-Referenzbuild blieb als eigenständige App installiert.

Für jeden Test wurden sechs Dinge eigenständig bewertet. **Kontoidentität**, **Zugriff auf Prime Video**, **Berechtigung für den konkreten Titel**, **Beschaffung des Wiedergabekontexts**, **Annahme des FairPlay-Schlüssels** und **Ausgabe am Fernseher**. Ein HTTP-200-Status belegt die Antwort auf den jeweiligen Aufruf. Ein angenommener Schlüssel und eine laufende Wiedergabezeit belegen weitere Schritte. Bewegtes HDMI-Bild und hörbarer Ton wurden am Gerät gesondert bestätigt.

Quellbefunde beschreiben untersuchte Revisionen. Historische Berichte anderer Projekte und Nutzerbeobachtungen sind als solche kenntlich. Live-Versuche in diesem Projekt nutzten die bereits angemeldete Safari-Sitzung im jeweils freigegebenen Umfang. Die Dokumentation enthält Dateipfade und bereinigte Testergebnisse. Zugangsdaten, signierte Medienadressen, Envelope-Werte, Schlüssel und Lizenzdaten gehören nicht in die Unterlagen.

## 2. Ausgangsbasis, eigene Anmeldung und Bibliothek

Dieser Abschnitt beschreibt die Ausgangsbasis vor dem Geräteclient. Den aktuellen nativen Live-Stand enthält Abschnitt 13.

- **Nativer Referenzplayer.** Der eigene AVFoundation-/FairPlay-Pfad war vor der Amazon-Untersuchung am physischen Apple TV mit geschütztem Axinom-Testmaterial und sichtbarem Bild und Ton verifiziert. `FairPlay POC` blieb als separate Referenz bei Build 1. Simulatorläufe mit einem klaren Teststream prüften zusätzlich die Bedienkette von Bibliothek und Detailansicht über den Player bis zurück zur Bibliothek. [FairPlay-Stabilisierung](FairPlay-Stabilisierung.md)

- **Login with Amazon.** Der eigene Client bestätigte per Geräteanmeldung und HTTP 200 auf dem Profilabruf die Amazon-Kontoidentität. Eine eigene Prime-Video-Dienstsitzung wurde dabei nicht verifiziert. Der geklärte Registrierungsfehler HTTP 400 betraf die Prüfung von Eingaben. Für den Schritt davor fehlt ein Autorisierungsvorgang, der im Kontext der eigenen App einen für die untersuchte Prime-Registrierung akzeptierten Code ausstellt. Ein funktionierender LWA-Profilabruf beantwortet diese Frage nicht. [Projektprotokoll der Anmeldung](Amazon-Auth-Probe.md) · [Amazon-Dokumentation zum Authorization Code Grant](https://developer.amazon.com/docs/login-with-amazon/authorization-code-grant.html)

- **Kaufbibliothek und deutscher Gesamtkatalog.** Der native Bibliothekscode kann importierte Einträge anzeigen und einen paginierten Import zusammenführen. Ein Probeabruf prüft vor der ersten Seite die Region. In diesem Entwicklungsstand blieb der authentifizierte Vollimport aus einer eigenen Sitzungsquelle unbestätigt. Für einen allgemeinen deutschen Katalog wurde die Quellenfrage separat untersucht. Ein Metadatenanbieter oder eine Verfügbarkeitsangabe bescheinigt keinen Kauf und liefert keinen FairPlay-Kontext. [Bibliothekscode](../App/Library/LibraryRepository.swift) · [Kaufbibliotheksprobe](../Tools/AmazonAuthProbe/PrimePurchaseLibrary.swift) · Katalogquellen

## 3. Quellcode und Entwicklungshistorie der Referenzen

### ScriptGod · amazon-vod-fireos

Der lokale Download unter `amazon-vod-fireos-2026.10.25.1` enthält kein `.git`. 193 verglichene Dateien stimmten bytegleich mit Tag `v2026.10.25.1` auf `01d93d5d63a8795814a77299890abb601b7c131a` überein, darunter alle 42 Kotlin-Dateien. Drei gespeicherte API-Antworten, der Signaturschlüsselspeicher und Finder-Metadaten lagen außerhalb des Inhaltsvergleichs. Gegenüber `v2026.03.29.1` wurde der Login-Code aufgeteilt, die lokale Prüfung vorhandener Sitzungen verschärft und der Player umfangreich geändert. Die zugrunde liegende Geräteautorisierung blieb erhalten. [Release-Revision](https://github.com/ScriptGod1337/amazon-vod-fireos/commit/01d93d5d63a8795814a77299890abb601b7c131a)

| Bereich | Befund | Quelle |
| --- | --- | --- |
| Build und TV-App | Android-/Kotlin-Gradle-Modul mit Manifest, Android-TV-Oberfläche und Medienabhängigkeiten. Der App-Paketname gehört zur Android-App. Die Geräteklasse der Amazon-Autorisierung ist eine eigene Protokollebene. | [Modul-Build](https://github.com/ScriptGod1337/amazon-vod-fireos/blob/01d93d5d63a8795814a77299890abb601b7c131a/app/build.gradle.kts) · [Manifest](https://github.com/ScriptGod1337/amazon-vod-fireos/blob/01d93d5d63a8795814a77299890abb601b7c131a/app/src/main/AndroidManifest.xml) |
| Login und Sitzung | `LoginFlow.kt` organisiert den Anmeldeablauf. `AmazonAuthService.kt` verwaltet Geräteautorisierung, Sitzungsdaten und Erneuerung. Der Quellstand verwendet eine bestehende Amazon-Android-Geräteklasse. | [LoginFlow.kt](https://github.com/ScriptGod1337/amazon-vod-fireos/blob/01d93d5d63a8795814a77299890abb601b7c131a/app/src/main/java/com/scriptgod/fireos/avod/auth/LoginFlow.kt) · [AmazonAuthService.kt](https://github.com/ScriptGod1337/amazon-vod-fireos/blob/01d93d5d63a8795814a77299890abb601b7c131a/app/src/main/java/com/scriptgod/fireos/avod/auth/AmazonAuthService.kt) |
| API, Katalog und Käufe | Die API und ihre Parser bedienen Startflächen, Suche, Detaildaten und Bibliothek. Für die Bibliothek existieren getrennte Abfragen `libraryInitial/v2.js` und `libraryNext/v2.js`. Seitenweises Filtern und Sortieren sowie die Offset-Fortschreibung anhand des gefilterten Bestands lassen die Vollständigkeit einer großen echten Bibliothek offen. | [AmazonApiService.kt](https://github.com/ScriptGod1337/amazon-vod-fireos/blob/01d93d5d63a8795814a77299890abb601b7c131a/app/src/main/java/com/scriptgod/fireos/avod/api/AmazonApiService.kt) |
| Player und DRM | Der ExoPlayer-/Media3-Pfad verarbeitet geschütztes DASH/CENC mit Widevine. Die Lizenzlogik ist in `AmazonLicenseService.kt` getrennt. Das zeigt, wo Abruf und DRM in dieser Implementierung liegen, liefert aber keinen nativen FairPlay-Pfad für tvOS. | [AmazonLicenseService.kt](https://github.com/ScriptGod1337/amazon-vod-fireos/blob/01d93d5d63a8795814a77299890abb601b7c131a/app/src/main/java/com/scriptgod/fireos/avod/drm/AmazonLicenseService.kt) |

Der Modul-Build setzt `compileSdk` und `targetSdk` auf 34 und `minSdk` auf 25. Neben Media3 bindet die App OkHttp und Gson ein. `ContentItemParser.kt` übersetzt die API-Inhalte in anzeigbare Titel, `BrowseActivity.kt` und `DetailActivity.kt` tragen die TV-Navigation und `PlayerActivity.kt` den Wiedergabeeinstieg. [Parser](https://github.com/ScriptGod1337/amazon-vod-fireos/blob/01d93d5d63a8795814a77299890abb601b7c131a/app/src/main/java/com/scriptgod/fireos/avod/api/ContentItemParser.kt) · [BrowseActivity.kt](https://github.com/ScriptGod1337/amazon-vod-fireos/blob/01d93d5d63a8795814a77299890abb601b7c131a/app/src/main/java/com/scriptgod/fireos/avod/ui/BrowseActivity.kt) · [DetailActivity.kt](https://github.com/ScriptGod1337/amazon-vod-fireos/blob/01d93d5d63a8795814a77299890abb601b7c131a/app/src/main/java/com/scriptgod/fireos/avod/ui/DetailActivity.kt) · [PlayerActivity.kt](https://github.com/ScriptGod1337/amazon-vod-fireos/blob/01d93d5d63a8795814a77299890abb601b7c131a/app/src/main/java/com/scriptgod/fireos/avod/ui/PlayerActivity.kt)

Die Historie zeigt zuerst einen Python-Helfer als Vorläufer und danach PKCE innerhalb der App. Die referenzierte Geräteklasse war bereits vor der In-App-Umstellung vorhanden. Die Commits erklären die Herkunft der Implementierung. Eine Zulassung unserer tvOS-Identität belegen sie nicht. [Python-Vorläufer](https://github.com/ScriptGod1337/amazon-vod-fireos/commit/f8ec1ee3c6a27dc9fa9bc9dc665dcc418b434d93) · [In-App-PKCE](https://github.com/ScriptGod1337/amazon-vod-fireos/commit/1a80aa319bb1033365f1d5231daa78eaff2264a3)

### Smooth Prime · plugin.video.primeinterface

In Version `0.2.78` wurden der reguläre Weblogin, die Webbibliothek unter „My Stuff“ und der optionale Geräteanmeldeweg getrennt betrachtet. Der Geräteweg übernimmt eine bestehende Referenzklasse. Für das Projekt ist die Trennung von Anmeldung, Bibliotheksabruf und Playback nützlich. Der Quellcode liefert keinen Nachweis eines eigenen tvOS-Dienstzugangs. `prime_login.py` · `catalog_gateway.py` · `prime_signin.py`

### Sandmann79 · xbmc

Acht geprüfte Dateien aus `xbmc-Repository` entsprechen bytegleich dem archivierten Stand vom 29. März 2020. Die damalige Version verwendete eine Websitzung mit Cookies und eine regionale API für die deutsche Bibliothek. Der Android-Geräteweg kam erst 2022 hinzu. Commit `591d265` ergänzte später eine Auswahl für Browser- oder Mobil-Anmeldung mit QR-Code. Diese Änderung betrifft den Login-Einstieg. Sie weist keine neue tvOS-Geräteklasse aus. [Quellstand 2020](https://github.com/Sandmann79/xbmc/commit/ef3dad0de3e274a28ea4130bb5bf15144792afaf) · [Geräteanmeldung 2022](https://github.com/Sandmann79/xbmc/commit/c89ccf1882f689978ce11686e7aa600f6a5f2853) · [Browser- und QR-Login](https://github.com/Sandmann79/xbmc/commit/591d265c0f49ab5d14404e5e5687e37e8d1f30b1)

PR #847 ergänzte Diagnose für eine abgelehnte Widevine-Lizenz. Der dokumentierte Windows-/Kodi-21-Fall unter Widevine L3 meldete `HdContentNotAllowed` und verwies auf SD. Der konkrete Lauf belegt die HD-Ablehnung. Ob SD für exakt diesen Fall lief, wurde nicht belegt. Aus diesem Befund lässt sich kein Rückschluss auf FairPlay auf dem Apple TV ziehen. [Sandmann79 PR #847](https://github.com/Sandmann79/xbmc/pull/847)

### Feenichs und OpenFlix · Vergleich der Wiedergabepfade

Feenichs liest auf dem untersuchten Branch `tv-interface` die gewählte Wiedergabeaktion aus der Detailantwort. Der Parser verwendet `playbackID` oder `titleID`, Materialart und Zugangsart für die Zuordnung und liest `playbackEnvelope` aus der Aktion. Der weitere Pfad verwendet Widevine. Der Autor berichtete für deutsche Käufe und Leihen über Wiedergabe mit 960 × 540 und Dolby Digital Plus 5.1. Das ist eine Angabe des Projekts für dessen Plattform. [Feenichs-Parser und Ressourcenrequest](https://github.com/Feenichs/plugin.video.amazon-test/blob/b44234416b4faa6e527c24d6eef72299840cad27/resources/lib/webplayback.py) · [Feenichs-Release](https://github.com/Feenichs/plugin.video.amazon-test/releases/tag/v1.2.4-tv25)

OpenFlix beobachtet im aktiven Pfad den titelbezogenen Ressourcenrequest des offiziellen Players und liest daraus `globalParameters.playbackEnvelope`. HLS-Ressourcen, FairPlay-Zertifikat und Informationen zur Lizenzsitzung kommen in diesem Pfad aus der Ressourcenantwort. In beiden Projekten ist der Envelope derselbe benannte Protokollparameter. Ob sein konkreter Wert für denselben Film und dieselbe Materialaktion übereinstimmt, blieb offen. Ebenso offen blieb die vollständige Liste der FairPlay-spezifischen Zusatzfelder aus Amazons offiziellem Request und deren Herkunft. [OpenFlix PR #37](https://github.com/puppe1990/openflix/pull/37) · [OpenFlix-Referenzstand](https://github.com/puppe1990/openflix/commit/bd3a403ecfce06dfbe64a110fa158916b283096a)

OpenFlix PR #37 wurde am 11. November 2026 mit einem Commit gemergt. Der PR dokumentiert den Bericht des Autors über Bild und Ton in macOS WebKit. Seine Testdaten enthalten keinen vollständigen offiziellen FairPlay-Request für einen deutschen Kauf mit zugehöriger Detailantwort. `web/primeNative.mjs` koordiniert den Kontext, `prime_oracle_hook.js` beobachtet den Browser, `prime_session.rs` und `prime_drm.rs` sind die Sitzungs- und Lizenzteile, `src/primePlayback.mjs` und `src/fairPlay.mjs` bedienen die Wiedergabe. Die verwendete `WKWebView` war im untersuchten öffentlichen tvOS-SDK 27.2 nicht verfügbar. Übertragbar war die Architektur mit getrenntem Kontextlieferanten, Lizenztransport und Player. [Quellbaum des OpenFlix-Referenzstands](https://github.com/puppe1990/openflix/tree/bd3a403ecfce06dfbe64a110fa158916b283096a)

## 4. Capture-Hook und Offline-Diagnose

Der OpenFlix-Hook erhält den vollständigen JSON-Body samt Geräteblock, wenn er ihm über eine unterstützte Fetch- oder XHR-Form vorliegt. Bereits als `Request` gekapselte oder gestreamte Bodies haben Blindstellen. HTTP-Header und Cookies werden vom Hook nicht mit erfasst. Selbst ein vollständig erfasster Body zeigt nicht, welche Felder aus welcher Detailaktion kamen. Separat stellte die Sicherheitsprüfung am damaligen Stand Rohdaten in der persistierten Netzdiagnose und eigene Sitzungsdaten im lokalen Speicher fest. Die bereinigten Experimente nutzten daher nur die für den jeweiligen Nachweis benötigten Informationen. [Original-Hook](https://github.com/puppe1990/openflix/blob/bd3a403ecfce06dfbe64a110fa158916b283096a/src-tauri/src/prime_oracle_hook.js)

Die erste Fassung der Offline-Diagnose konnte einen Fehler verdecken, weil sie den Envelope selbst zur Zuordnung heranzog. In der Korrektur hängen Zuordnung und Gleichheitsprüfung getrennt voneinander ab. Ein unmarkierter Trailer ergab **unbestimmt** und ließ den Versuch offen. Ein danach eindeutig zugeordneter Hauptfilm mit abweichendem Envelope ergab **false** und schloss ihn ab. Die Ausgabe beschränkte sich auf Feldpfade, Typen und Envelope-Gleichheit. Unbekannte Feldnamen wurden als `*` ausgegeben.

Nur in der separaten Kopie wurde der Diff angewendet. Dort liefen fünf gezielte synthetische Tests, die Initialisierung in einer isolierten WKWebView ohne Netzwerk, die Prüfung auf doppelte Handler, 621 OpenFlix-JavaScript-Tests und der Frontend-Build erfolgreich. Die vollständige Tauri-App und ein Amazon-Lauf waren in diesem Offline-Test nicht Teil der Prüfung.

## 5. GitHub und Prime Link Test

Der separate Branch `feat/prime-video-title-links` wurde gepusht. PR #5 war bei der Prüfung offen. Der erste dokumentierte Commit war `39f9b4d`. Die signierte App **Prime Link Test** in Version `0.1.0`, zunächst Build 2, wurde getrennt von **FairPlay POC** auf dem Apple TV installiert. Im ersten Gerätetest ließ sich der Web-Detail-Link nicht öffnen. Build 3 von `467af79` nutzte zuerst den Prime-Video-App-Link zur Detailansicht, mit HTTPS als Rückfall. tvOS leitete den Aufruf an die offizielle App weiter. 53 lokale Prüfungen und der gezielte Simulatortest waren erfolgreich. [PR #5 mit Änderung und Installation](https://github.com/vtxm-h/amazon-tvos-poc/pull/5)

Bei **Dune: Part Two** beobachtete der Nutzer zunächst die Prime-Startseite und Profilauswahl, bei Wiederholung die Film-Detailseite. Das Ergebnis belegt den Link als Weg zur offiziellen Detailseite. Ob die App den ersten Link während der Profilinitialisierung verlor, blieb eine Erklärungshypothese. Danach wurde das eigentliche Ziel präzisiert. Der Kauffilm soll aus unserer Bibliothek im eigenen Player laufen. Der Link-PR und die späteren FairPlay-Testbuilds sind eigenständige Lieferungen.

## 6. Safari und AVFoundation auf demselben Mac

1. **Netzwerk-Kontrolle.** Die lokale Fixture erzeugte Anfragen aus Hauptfenster, Unterframe mit eigener Origin und Worker. Damit war die Testseite verifiziert. Eine vollständige Sichtbarkeitsmatrix für den Safari-Inspektor entstand daraus nicht. Beim späteren offiziellen Filmstart waren Ressourcen- und Lizenzabruf für den deutschen Prime-Host sichtbar, jeweils HTTP 200. Der alte OpenFlix-Hook war auf andere Hosts begrenzt und übersah beide Anfragen im Kontrollvergleich.

2. **Lokale Übergabe.** Die Fixture und die signierte lokale Safari-Erweiterung prüften Titelzuordnung und Übergabe an AVFoundation. Ein Trailer wurde übersprungen, eine fremde Versuchs-ID trotz HTTP 200 verworfen, ohne Sitzung kam HTTP 401. Der gültige Lauf dekodierte einen unverschlüsselten Testclip. Die Lizenz war simuliert.

3. **Live-Diagnosen 0.1.1 und 0.1.2.** Die Markierung des Fortsetzen-Elements und der Neustart des Erweiterungsprozesses wurden diagnostiziert. Die Zeitmarken unterschieden das Vorschauvideo vom laufenden Hauptfilm. Die beobachteten HTTP-200-Antworten gehörten zum offiziellen Safari-Player. AVFoundation im eigenen Mac-Testplayer hatte noch keine eigene Lizenzanfrage erzeugt.

4. **Mac 0.1.3.** Der native Player erhielt den Kontext zu **Die purpurnen Flüsse**, erzeugte eine eigene FairPlay-Challenge, erhielt HTTP 200 und akzeptierte die Lizenz. Die Wiedergabezeit lief. Der Safari-Tab war stumm, der Nutzer hörte Ton aus dem nativen Testplayer und sah kein bewegtes Bild. Er beobachtete dasselbe Schwarzbild bereits im offiziellen Player auf diesem Mac.

5. **Mac 0.1.4.** AVKit meldete ein darstellbares Bild mit 526 × 224 Pixeln. Gleichzeitig meldete AVFoundation während laufender Wiedergabe in zwei aufeinanderfolgenden Beobachtungen eine Verdeckung wegen unzureichendem externem Ausgabeschutz. Das belegt den Mechanismus für diesen Mac-Lauf. Welche Komponente der Ausgabekette auslöste, wurde nicht ermittelt. [Apple AVFoundation](https://developer.apple.com/documentation/avfoundation/avplayer/isoutputobscuredduetoinsufficientexternalprotection)

## 7. Nativer Amazon-Einzeltitel auf dem Apple TV

**Prime FairPlay TV-Test** ist eine separate signierte App mit der Bundle-ID `org.playbacklab.PrimeTVTrial`. Das Gerät war ein Apple TV 4K der 3. Generation mit tvOS 27.2.1. Die bestehende Referenz `org.playbacklab.FairPlayPOC` blieb getrennt bei Build 1. Die lokale Kopplung wurde mit gepinntem TLS-Zertifikat und Positiv- und Negativkontrollen geprüft. Beim Amazon-Test erzeugte der Apple TV die FairPlay-Challenge, lud den Stream selbst und gab das Bild über den angeschlossenen Fernseher aus. Safari am Mac hielt die angemeldete Sitzung für den Lizenztransport.

| Build | Geprüft | Ergebnis |
| --- | --- | --- |
| 1 | Separate Diagnoseansicht, lokaler Gerätekanal, erster Amazon-Versuch | Der Apple TV erzeugte die Challenge. Es kam keine verwertbare Lizenzantwort zurück. HTTP-Status unbekannt, Abbruch vor der Bildausgabe. |
| 2 | Integration in die native Bibliothek mit „Abspielen“, verbesserte Lizenz- und Ausgabediagnose | Signiert, installiert und mit lokaler Kontrolle geprüft. Der geplante Live-Lauf stoppte vor Filmstart, weil die automatische Prüfung die Aktivierung der Erweiterung für den aktiven Tab ablehnte. |
| 3 | Explizit freigegebener einzelner Filmtab und native Abspielaktion für **Die purpurnen Flüsse** | HTTP 200 für die Challenge des Apple TV, Schlüssel angenommen, darstellbares Bild, laufender Player, keine gemeldete Ausgabesperre. Der Nutzer bestätigte bewegtes Bild und hörbaren Ton am direkt angeschlossenen Fernseher. |

Der Nutzer meldete UHD. Die App protokollierte beim Start eine Videogröße bis 1917 × 816. Eine durchgehende Messung des Streamprofils liegt für den Lauf nicht vor. Der sichtbare Erfolg auf dem Fernseher löst die Frage der Bildausgabe für diesen Aufbau und Titel. Nach der Schlüsselannahme wurden der Testtab geschlossen, die Erweiterung deaktiviert und der lokale Lizenzkanal beendet.

## 8. Zweiter Amazon-Titel · Dolores

**Auswahl und Build 4.** Der Titel erschien in der privaten Videobibliothek und in den Digitalbestellungen. Die Detailseite verwendete die Sammelkennzeichnung für Kauf oder Leihe. Der alte Bestelleintrag und die aktuelle Verfügbarkeit sprechen für einen Kauf. In der Testbibliothek wurde er als Kaufimport mit unbekannter aktueller Wiedergabeberechtigung erfasst. Build 4 wurde auf dem Gerät installiert. Die native Abspielaktion fragte über die lokale Kopplung für genau diesen Titel an. Der Kontrollkanal lieferte erwartungsgemäß keinen Kontext. Der Abbruch lag vor jeder Amazon-Lizenzanfrage.

**Passiver Safari-Versuch.** Das Laden der offiziellen Detailseite in der bestehenden Sitzung löste Ressourcen- und Sitzungsaufrufe und sechs HLS-Playlistantworten aus. Die fünf vollständigen Medienlisten ergaben rund 36,16 bis 36,18 Sekunden. Das war Vorschau-Material. Eine explizite Beschriftung als Trailer wurde dabei nicht beobachtet. Die Detailseite enthielt eine Hauptfilm-Wiedergabeaktion, ohne dass ein vollständiger Hauptfilm-Kontext samt konkretem Envelope aus der passiven Antwort belegt werden konnte.

**Start im offiziellen Player.** Im gesondert freigegebenen Startversuch erschienen die ersten Hauptfilm-Anfragen nach ungefähr 1,1 Sekunden. Die Lizenzantwort war HTTP 200. Der Player meldete etwa 7.892 Sekunden Laufzeit, deutlich mehr als die Vorschau. Auch der direkte offizielle Wiedergabeeinstieg spielte denselben Hauptfilm weiter. Bei diesem direkten Einstieg wurde die vollständige Folge von Ressourcen- und Lizenzaufrufen nicht erneut gemessen.

**Zwei Titel in derselben Safari-Sitzung.** Der anschließende A/B-Versuch spielte erst **Die purpurnen Flüsse** mit rund 6.374 Sekunden Gesamtdauer und dann **Dolores** mit rund 7.892 Sekunden. Bei beiden lief die Wiedergabezeit im selben angemeldeten Safari-Tab weiter. Ein neuer Login war nicht erforderlich. Dieser Versuch beantwortet die Frage, ob die bestehende Sitzung im offiziellen Player einen zweiten Hauptfilm beginnen kann. Die eigene tvOS-App erhielt dabei keinen zweiten Amazon-Kontext.

## 9. Wiederverwendbare Kopplung und Lizenzwechsel

**Lokaler Zwei-Titel-Test.** Zwei synthetische Titel bekamen über dieselbe Kopplung getrennte Kontexte und simulierte Lizenzantworten. Eine verspätete Antwort für Film A wurde nach Wechsel zu Film B verworfen. Die Zuordnung beruhte auf Titel und Startanforderung.

**Build 5 auf dem physischen Gerät.** Die App nutzte dieselbe Kopplung für zwei getrennte Anforderungen und prüfte die Antworten gegen Titel und Startanforderung. Die erste Ausführung scheiterte am schlafenden Gerät. Nach dem Aufwecken erreichten beide Anforderungen den lokalen Kontrollkanal und der Gerätemodus meldete `TV_CONTEXT_WIRE_PASS`. Dabei wurden Testkontexte übertragen. Es gab keinen Streamabruf und keine Lizenzanfrage.

**Warum „Abspielen“ für Amazon weiter scheiterte.** Der alte Mac-Einzeltitelhelfer nahm nur einen vorab bereitgestellten Kontext für **Die purpurnen Flüsse** an und lief nach 145 Sekunden aus. Er verstand die neu hinzugekommene Titelauswahl-Nachricht des TV-Clients nicht. Damit konnte die installierte App eine korrekte Anfrage für **Dolores** stellen, ohne dass auf der anderen Seite überhaupt ein passender Hauptfilm-Kontext beschafft wurde. Der lokale Fehler liefert kein Signal über eine Amazon-Entscheidung zu diesem Titel.

**Build 6 mit zwei echten Testlizenzen.** Der letzte hier verifizierte TV-Testbuild spielte nacheinander die veröffentlichten Axinom-Varianten H.264 CMAF SingleKey und H.264 HLS SingleKey aus demselben Ausgangsfilm **Tears of Steel**. Beide Varianten hatten unterschiedliche Inhaltsschlüssel. Beide Lizenzaufrufe lieferten HTTP 200. Das Gerät nahm jeweils den richtigen Schlüssel an und die Wiedergabezeit lief weiter. Dieser Diagnosemodus war stumm und hatte keine Videoansicht. HDMI-Bild und Ton waren in diesem Lauf folglich nicht Gegenstand der Prüfung. Der in der App sichtbare Menüpunkt für ein einzelnes FairPlay-Testvideo ist eine eigene Kontrolle.

## 10. Bausteine im eigenen Projekt und Abnahmestand

Im Repository `amazon-tvos-poc` liegt die Trennung bereits vor. Die Bibliothek liefert den gewählten Titeleintrag. Der Kontexttyp steht zwischen Bibliothek und Player. Der Lizenztransport liegt getrennt vom AVFoundation-Player und vom Schlüsselhandler. Für dauerhafte Integration braucht dieser Eingang für jeden Kauf einen aktuellen Hauptfilm-Kontext mit passender Titel- und Regionszuordnung. Eine Quelle muss zusätzlich den dazugehörigen Lizenzzugriff für den eigenen Player tragen. [AmazonPlaybackContext.swift](../App/Playback/AmazonPlaybackContext.swift) · [NativeVideoPlayer.swift](../App/Playback/NativeVideoPlayer.swift) · [FairPlayKeyHandler.swift](../App/Playback/FairPlayKeyHandler.swift)

Die Projektgeschichte umfasst den nativen Ausgangsstand `55af363`, die Amazon-Forschungsprüfungen in `79254bc`, die dokumentierte offene Dienstautorisierung aus PR #1 bei `0ab94ec`, die native Bibliothek aus PR #2 bei `634e5dd` und die vier Bibliotheksbereiche mit Favoriten aus PR #3 bei `0f37572`. [Projektverlauf](https://github.com/vtxm-h/amazon-tvos-poc/commits/main/)

Beim Dokumentationsabgleich stand der lokale Research-Checkout auf `feature/amazon-service-integration` bei `71b68d3` und enthielt lokale Forschungsänderungen. Die Link-Variante ist über PR #5 nachvollziehbar. Die späteren Geräteversuche sind über separate Testkopien und Messprotokolle nachvollziehbar. Die separaten Geräte-Builds und lokalen Messprotokolle sind Forschungsartefakte des Entwicklungsmacs. Für den Wiedereinstieg stehen die maßgeblichen Ergebnisse in diesem Dokument.

| Abnahmefrage | Status | Nachweis |
| --- | --- | --- |
| Spielt der eigene Player einen echten Amazon.de-Kauffilm auf dem Apple TV? | **Bestätigt für einen Titel.** | **Die purpurnen Flüsse**, Build 3, Lizenzannahme, Bild und Ton direkt am Fernseher. |
| Startet dieselbe bestehende Sitzung zwei Hauptfilme? | **Bestätigt im offiziellen Safari-Player.** | **Die purpurnen Flüsse** und **Dolores** in einem angemeldeten Tab. |
| Kann die native App über dieselbe Kopplung den Titel wechseln? | **Bestätigt mit zwei Testkontexten.** | Build 5, eindeutige Titel- und Versuchszuordnung am Gerät. |
| Verarbeitet sie zwei getrennte echte FairPlay-Lizenzen über dieselbe Kopplung? | **Bestätigt mit öffentlichen Teststreams.** | Build 6, zwei verschiedene Schlüssel und je ein erfolgreicher Lizenzabruf. |
| Starten zwei echte Amazon-Käufe direkt aus unserer Bibliothek ohne manuellen Safari-Start? | **Offen.** | Der zweite frische Amazon-Kontext wurde der nativen App nie bereitgestellt. |
| Lässt sich die gesamte private Amazon.de-Kaufbibliothek importieren und abspielen? | **Offen.** | Ein vollständiger paginierter Live-Import und die Wiedergabe über eine dauerhafte Quelle sind unbestätigt. |

Der nächste entscheidende Produktnachweis ist derselbe Zwei-Film-Test aus der nativen Bibliothek mit einer für unsere App nutzbaren Kontext- und Lizenzquelle. Pro Titel braucht es einen eindeutig zugeordneten Hauptfilm-Kontext, die auf dem Apple TV akzeptierte Lizenz und die Bestätigung von bewegtem Bild und Ton am Fernseher. Die bestehende Kopplung und der native Player können dabei als bereits geprüfte Bausteine dienen.

## 11. Native Sitzungen für aufeinanderfolgende Titel

Der isolierte Entwicklungsbranch `experiment/native-playback-sessions` baut auf dem Dokumentationscommit `f97e6d2` auf. Die ursprüngliche Build-3-Implementierung und die installierten Referenzbuilds bleiben als historische Vergleichsbasis erhalten. Die Erneuerung betrifft den nativen Kontextlebenszyklus. Der damalige Safari-Einzeltitelhelfer bleibt auf seinen Versuch beschränkt.

- [TitlePlaybackSession.swift](../App/Playback/TitlePlaybackSession.swift) vergibt für jede Auswahl eine neue Versuchskennung, auch bei erneutem Start desselben Titels. Die Kontextantwort muss zum Titel und zu genau dieser Kennung passen. Die Sitzung prüft vor und nach jedem asynchronen Kontext- und Lizenzabruf, ob der Versuch noch aktiv ist. Nach Wechsel oder Beenden werden alte Ergebnisse verworfen.
- [LibraryView.swift](../App/Library/LibraryView.swift) kann eine Kontextquelle für die native Bibliothek entgegennehmen. [LibraryTitleView.swift](../App/Library/LibraryTitleView.swift) bindet den Abspielknopf an die konkrete Bibliotheksauswahl. Der Standardbuild hat keine konfigurierte Amazon-Quelle und kennzeichnet die Wiedergabe als unverfügbar. Der Amazon-Adapter prüft weiterhin insbesondere Titel, Markt, Profil, Kaufrecht und Hauptfilm-Zuordnung.
- Der Testpfad verwendet dieselbe Sitzungslogik direkt mit den beiden [öffentlichen Axinom-Vektoren](https://github.com/Axinom/public-test-vectors#v10). Er braucht keinen Mac-Relay und keine Browsersitzung. `NativeVideoPlayer.swift` und `FairPlayKeyHandler.swift` sind gegenüber `f97e6d2` bytegleich.

| Prüfung | Ergebnis |
| --- | --- |
| Lokale Swift-Prüfungen | 56 bestanden. Darunter vier gezielte Sitzungstests für verspätete Kontexte, verspätete Lizenzen, abweichende Titel oder Versuchskennungen und erneute Auswahl desselben Titels. |
| Öffentliche FairPlay-Vektoren unter macOS | CMAF und HLS/TS nacheinander im selben AVFoundation-Player. Jeweils HTTP 200 für die Lizenz, Schlüsselannahme und fortlaufende Wiedergabezeit. Der Lauf war stumm und ohne Bildfenster. |
| tvOS-27.2-Simulator | Vier UI-Tests bestanden. Bibliotheksnavigation, Rückkehr zum Testmenü, klares HLS mit darstellbarem Bild und Fortschritt sowie der FairPlay-Simulatorhinweis wurden geprüft. |
| tvOS-Gerätebuild | Ohne Signierung kompiliert. Der physische Apple TV wurde für diesen Stand nicht neu installiert. |
| Zwei echte Amazon.de-Käufe im nativen Test | Offen. Es fehlt eine für den eigenen Client freigegebene Quelle, die Kaufrecht, Hauptfilm-Kontext und Lizenzzugriff pro Titel zusammenführt. |

`Scripts/check-local.sh` führt die lokalen Prüfungen aus. Anschließend wiederholt `.build/engine-probe fps-switch` den stummen macOS-Wechsel mit den beiden öffentlichen Vektoren. Die tvOS-Testansicht stellt beide Vektoren zur getrennten Auswahl bereit.

Die öffentlich geprüften Amazon-Unterlagen beschreiben das LWA-Kundenprofil und die Verwaltung von Anbieterrechten. Daraus ergibt sich für diesen Client kein belegter Verbraucherzugang zu gekauften Streams. Der kleinste nächste Nachweis ist eine für unsere App freigegebene Kontext- und Lizenzquelle für zwei bekannte Käufe. Erst dann lassen sich Schlüsselannahme, fortlaufende Zeit, bewegtes Bild und Ton für beide Titel am Fernseher abnehmen. [Amazon LWA-Kundenprofil](https://developer.amazon.com/docs/login-with-amazon/customer-profile.html) · [Prime Video Avails API](https://videocentral.amazon.com/support/avails-api-faq?language=en_US)

## 12. Nativer Amazon-Serviceclient im tvOS-Target

Historischer Stand des LWA-Adapters. Der neue Geräte-Anmeldeweg und die echte Kaufbibliothek sind in Abschnitt 13 beschrieben.

Der Branch `feature/native-amazon-service-client` baut auf `58b62ed` auf. Die App hat unter **Amazon-Konto** einen nativen Einstieg für den dokumentierten Login-with-Amazon-Geräteflow. Die bisherige Kommandozeilenprobe verwendet dieselbe Implementierung. Für einen Build mit der eigenen bereits registrierten Gerätekennung dient `AMAZON_LWA_DEVICE_CLIENT_ID` als lokale Xcode-Buildeinstellung. Beim Gerätekonto-Login zeigt die App ausschließlich den offiziellen Bestätigungsschritt und den kurzlebigen Benutzercode. [Eigene LWA-Geräteregistrierung](https://developer.amazon.com/docs/login-with-amazon/register-other-platforms-cbl-docs.html) · [LWA-Erneuerung](https://developer.amazon.com/docs/login-with-amazon/retrieve-token-other-platforms-cbl-docs.html)

[LoginWithAmazon.swift](../App/AmazonService/LoginWithAmazon.swift) verifiziert das Konto mit dem LWA-Profilabruf. Der Access-Token bleibt bei dieser Operation. Das Erneuerungstoken liegt je Geräteclient im lokalen, nicht synchronisierten Schlüsselbund. Wiederaufnahme, Tokenrotation, Ablauf und Abmeldung gehören zum App-Lebenszyklus. Die Anmeldung und die separate Prime-Video-Dienstfreigabe haben eigene Zustände. Ein Profilabruf allein startet keinen Kauf- oder Wiedergabeabruf. [Amazon zum LWA-Profil](https://developer.amazon.com/docs/login-with-amazon/customer-profile-other-platforms-cbl-docs.html)

[AmazonServiceClient.swift](../App/AmazonService/AmazonServiceClient.swift) ist die gemeinsame Quelle für die native Kaufbibliothek, Prime-Katalogseiten, Details und Wiedergabe. Er akzeptiert nur eine zum bestätigten Konto und zu Amazon.de passende Prime-Video-Sitzung. Der paginierte Bibliotheksimport dedupliziert Einträge und prüft Titel- und Staffelbeziehungen. Katalog und Detailansicht prüfen Anbieter, Markt, Titelart und Ausgabe. Die vorhandenen Prime-Angebotsarten unterscheiden Kauf, Leihe, Abo, Kanal und Shop. Öffentliche Amazon-Poster sind optional. Die vier Bibliotheksbereiche und der Favoritenspeicher bleiben erhalten.

Die App übergibt eine berechtigte Titelauswahl an den bestehenden Kontextadapter und die native Wiedergabesitzung aus `58b62ed`. Der Kontext braucht eine noch gültige Laufzeit und eine bestätigte Berechtigung für den Hauptfilm. Die Lizenzkommunikation bleibt an die ausstellende Dienstsitzung gebunden. Nach Abmeldung, Sitzungswechsel oder Ablauf werden alte Zugriffe verworfen. AVFoundation-Player und FairPlay-Schlüsselhandler blieben bytegleich. Der vorgesehene Dienstlauf besteht aus der nativen tvOS-App und ihrer autorisierten Dienstverbindung.

Der eigene Prime-Video-Vertrag für Registrierung, Session und Verbraucher-Endpunkte fehlt weiterhin. `AuthorizedPrimeVideoSession` beschreibt die dafür benötigten Operationen. In der App ist dafür aktuell kein Anbieter-Adapter konfiguriert. Bis zur separaten Freigabe zeigt die App die gekennzeichnete Demobibliothek. Weder ein neuer Live-Kontologin noch Kaufbibliothek, Hauptfilm-Kontext, native Amazon-Lizenz oder Bild und Ton für die zwei Referenztitel wurden mit diesem Stand gemessen. Der frühere native Einzeltiteltest bleibt der belegte Gerätestand. Die öffentliche Avails API beschreibt die Rechteverwaltung für Inhaltsanbieter. [Amazon Avails API](https://videocentral.amazon.com/support/avails-api-faq?language=en_US)

Fünf unabhängige Clientprüfungen decken den Abbruch vor dem ersten Tokenabruf, Erneuerung und Rotation, Ablauf ohne gültigen Grant, Dienstablehnung und Kontomismatch sowie den durchgängigen Weg von zwei überlappenden Kaufseiten über Katalog und Details zu zwei Titelkontexten und sitzungsgebundener Lizenz ab. Die Prüfung verwendet isolierte Antworten. Der Anbieter muss für die Live-Abnahme eine eigene Client-Registrierung beziehungsweise einen akzeptierten Grant samt dokumentierter Bibliotheks-, Playback- und FairPlay-Operation bereitstellen.

Das tvOS-Target kompiliert für Simulator und Gerät. Die gezielten Simulatorprüfungen bestätigten Kontoansicht ohne Gerätekennung und Rückkehr zur vorherigen Bibliotheksauswahl. Der Gerätebuild wurde nicht installiert.

## 13. Geräteanmeldung und echte Kaufbibliothek im nativen Client

Der erfolgreiche Python-Referenzlauf hat Anmeldung mit Bestätigungscode, Geräteregistrierung, Erneuerung und den DE-Marktplatz bestätigt. Der anschließende [Bibliothekslauf](../Tools/PrimeDeviceLogin/evidence/2026-12-01-library-traversal.md) verarbeitete 23 Seiten mit 445 Einträgen und 444 verschiedenen Titeln: 372 Filme und 72 Staffeln. Alle Seiten antworteten mit HTTP 200; es blieben keine ungeparsten Titelknoten.

`feature/native-device-library` übernimmt diesen Ablauf in einen eigenständigen Swift-Geräteclient und verbindet ihn mit Kontoansicht und Bibliothek. Die native Anmeldung verlangt keine LWA-Client-ID-Konfiguration. Der Schlüsselbund hält die vollständige Geräte-Sitzung zusammen. Die Pagination unterstützt die tatsächlich beobachteten `yvl`-/`widgets`-Antworten mit leerem `apiPath`. Staffeln bleiben auch ohne übergeordnete Serie sichtbar. Mitgliedschaft in der Bibliothek wird getrennt von Kaufbeleg und Wiedergaberecht modelliert.

Der anschließende [native Gerätelauf](evidence/2026-12-01-native-device-library-live.md) erreichte Registrierung und Startup mit jeweils HTTP 200 sowie eine Initial- und 22 Folgeseiten der Bibliothek mit HTTP 200. Der Nutzer bestätigte anschließend die sichtbaren Cover der echten Bibliothek auf dem Apple TV. Aus dem Clientablauf folgen die erfolgreiche DE-Zuordnung und das Speichern der Sitzung im Schlüsselbund. Eine genaue native Titelzahl, Wiederaufnahme nach App-Neustart und native Token-Erneuerung wurden in diesem Lauf nicht gesondert erfasst. Die 444 Titel oben sind das Ergebnis des Python-Referenzlaufs.

Beim Hoch- und Herunterscrollen laden die Cover laut Nutzer erneut, und ein Play-Button fehlt. Für diesen gemeldeten Stand ist keine Korrektur des Cover-Verhaltens nachgewiesen. Der Geräteclient liefert noch keine Amazon-Wiedergabekontexte oder FairPlay-Lizenzen. Die Bibliotheksanzeige bestätigt daher keinen neuen Wiedergabestart. Implementierung, Validierungsstand und Mac-Schritte mit dem stabilen Worktree stehen in [Native Prime-Geräteanmeldung und Kaufbibliothek](Native-Prime-Device-Library.md).

Der [abschließende CI-Lauf für `3c10688`](https://github.com/vtxm-h/amazon-tvos-poc/actions/runs/46717411238) bestand unter Xcode 26.6: 79 Swift-Prüfungen, Simulatorbuild, unsignierter Gerätebuild und zwei UI-Tests. Der Konto-UI-Test verwendet eine ad hoc signierte Simulator-App, damit die reale Keychain-Abfrage mit einer App-Identität ausgeführt wird. In diesem CI-Lauf wurde kein Amazon-Konto angemeldet und wurden keine Zugangsdaten an Amazon geschickt. Der native Nutzerlauf oben erfolgte separat auf dem physischen Apple TV.

## 14. Erste Coverkorrektur nach dem nativen Gerätelauf

Die beim Scrollen erneut ladenden Cover verwendeten jeweils ein eigenes `AsyncImage`. Codecommit `cc7b27407db2b485892556846c1e78a60834a7d6` ersetzt dies durch einen gemeinsamen Bildspeicher und einen begrenzten Dateicache. Kacheln und Detailansichten teilen heruntergeladene Bilder. Ein Kachelwechsel beendet den gemeinsamen Download nicht. Bilder werden vor der Anzeige auf höchstens 960 Pixel an der längsten Seite verkleinert; die Cachebudgets betragen 64 MiB für Bitmaps und 128 MiB für Dateien. Nach Verdrängung aus dem Speicher erfolgt ein erneutes Dekodieren aus der Datei, solange tvOS oder die Cachebegrenzung sie nicht entfernt haben.

Der [CI-Lauf für diese Korrektur](https://github.com/vtxm-h/amazon-tvos-poc/actions/runs/46734671371) bestand unter Xcode 26.6: 83 Swift-Prüfungen einschließlich vier gezielter Cachefälle, Simulatorbuild, unsignierter Gerätebuild und zwei UI-Tests. Das Scrollverhalten dieser neuen Version wurde noch nicht am physischen Apple TV bestätigt. Der Play-Button ist im Detailview vorhanden; für seine Aktivierung fehlt weiterhin die Verbindung des Geräteclients zum titelbezogenen Ressourcen- und FairPlay-Lizenzabruf. Der Coverfix fügt keine Amazon-Wiedergabe hinzu.

## 15. Bildproben, Covercache v2 und Detailmetadaten

Der folgende Nutzerlauf meldete weiterhin kurze Cachehaltung sowie zwei URLSession-Zeitüberschreitungen für öffentliche Cover. Scrollen in Film- und Serienbibliothek war laut Nutzer problemlos. Der zweite vollständige Bibliotheksdurchlauf entstand durch bewusstes **Aktualisieren**; er ist kein belegter Scroll- oder automatischer Reloadfehler. Das Protokoll beginnt mit Startup und Bibliotheksabruf ohne sichtbaren Login oder neue Registrierung. Dies spricht für eine wiederverwendete Sitzung, enthält aber keinen Build-Fingerprint oder gesonderten Nachweis eines vollständigen Prozessneustarts.

Die beiden betroffenen Originale wurden öffentlich abgerufen und mit Pillow vermessen: 1920 × 2560 und 2250 × 3000 Pixel, jeweils 3:4, bei 5.186.643 beziehungsweise 4.688.713 Bytes. Die Varianten mit `._SX720_.jpg` antworteten beide mit HTTP 200, messen 720 × 960 Pixel und sind 187.481 beziehungsweise 79.180 Bytes groß. Die Messung betrifft genau zwei Bilder. Eine überwiegend horizontale Bildsammlung ist dadurch nicht belegt. [URLs und Messwerte](evidence/2026-12-01-artwork-and-details.md#öffentliche-bildproben)

Die aktuelle UI verwendet für echte Titel 3:4-Rahmen und zeigt das vollständige Bild mit `scaledToFit`. Explizite `POSTER`-Bilder werden bei der Auswahl bevorzugt. Cache v2 hält nach letzter Nutzung geordnete Bitmaps mit 96 MiB Budget und verkleinerte Bilddateien mit 128 MiB Budget. Höchstens vier Transfers beginnen gleichzeitig; Zeitüberschreitungen werden einmal automatisch wiederholt. Weitere sofortige Versuche derselben Kachel werden kurz zurückgestellt. Die konkret gemessene öffentliche CDN-Pfadform kann die kleinere Variante verwenden; falls diese mit HTTP 400 oder 404 abgelehnt wird, bleibt das Original als Rückfall erhalten.

Jahreszahlen aus `publicReleaseDate` und `releaseDate` werden nun aus Unix-Millisekunden übernommen, zusätzliche Laufzeiten aus `runtime.valueMillis`. Beim Öffnen eines Titels verwendet der Geräteclient den in ScriptGod vorhandenen Detailpfad `android/atf/v3.jstl`. Detaildaten bleiben 15 Minuten in der aktuellen Sitzung verfügbar. Jahr, Laufzeit, Genre, Regie, Alter und gegebenenfalls IMDb-Wertung stammen aus dieser Amazon-Antwort; es wird kein externer Metadatenanbieter hinzugefügt.

Requests fordern Deutsch an. Eine lokale Sprachbewertung bevorzugt verlässlich deutsche Detail- oder Bibliotheksbeschreibungen. Fremdsprachige und zu kurze, uneindeutige Originaltexte bleiben über **Originalbeschreibung anzeigen** erreichbar. Es findet keine automatische Übersetzung statt, und die Amazon-Kontosprache wird nicht verändert.

Für Codecommit `5786c3b1537da58de9805b78a2be148d655c5f59` bestanden [98 Swift-Prüfungen, Simulatorbuild, unsignierter Gerätebuild und zwei Simulator-UI-Tests](https://github.com/vtxm-h/amazon-tvos-poc/actions/runs/46741663176) unter Xcode 26.6. Die UI-Tests prüfen die native Anmeldeansicht und die Fokuswiederherstellung nach Filmdetails. Der historische Erfolg mit 83 Prüfungen in Abschnitt 14 gehört zur ersten Coverkorrektur. Ein authentifizierter Detailabruf und das Coververhalten dieser neuen Version auf dem physischen Apple TV stehen noch aus.

Bereits in Amazon ausgeblendete Käufe erscheinen laut Nutzer weiter in unserer Bibliothek. Die Übernahme dieses Zustands ist noch offen; servergelieferte Bibliotheksfilter sind der nächste konkrete Ansatz. [Untersuchungsstand](evidence/2026-12-01-artwork-and-details.md#bereits-bei-amazon-ausgeblendete-käufe). Play-Anschluss und Basis-Prime-Katalog bleiben ebenfalls offen.

## 16. Fünf Spalten, Dunkelblau, Englisch und konkrete Ressourcenprüfungen

Der Nutzer begrenzte das gewünschte Raster auf fünf Kacheln pro Reihe und änderte die Farbpräferenz auf Dunkelblau. Nach dem Lesen der deutschen Texte wünscht er ausdrücklich englische Beschreibungen. Der Code setzt diese drei Änderungen um; Bibliotheksbezeichnungen und Marktplatz bleiben deutsch beziehungsweise DE.

Der neue Ressourcenrequest folgt ScriptGods `GetPlaybackResources` für `Feature` oder `Trailer`. Die native Detailansicht bietet **Wiedergabe prüfen** sowie bei gemeldetem Trailer **Trailer prüfen**. Die Requests verwenden die bestehende Gerätesitzung und melden HTTP-Status und erkannte Ressourcenform. Sie führen noch keinen Film- oder Trailerstart aus. Player und FairPlay-Handler bleiben unverändert.

Als konkret ausgeblendeten Kauf nannte der Nutzer **Die Farbe Lila**, daneben Star-Wars-Beigaben aus einer Box ohne genaue Titelangaben. Der neue Python-Befehl `library-visibility` sammelt die entsprechenden Titelmodelle und Bibliotheksfilter in einem bereinigten Bericht. Er führt keine Amazon-Ausblendaktion aus und filtert die App nicht anhand dieser Namen. Alle 35 Python-Prüfungen bestanden; der tatsächliche Antwortvergleich mit dem Nutzerkonto steht aus.

Für `f85b53f` bestanden [106 Swift-Prüfungen, beide tvOS-Builds und zwei UI-Tests](https://github.com/vtxm-h/amazon-tvos-poc/actions/runs/46750704882). Der erste UI-Lauf hatte eine unpassende Prüfung der Kartenmittelpunkte gezeigt; die korrigierte Oberkantenprüfung und die bestehenden Navigations- und Fokusprüfungen bestanden im abschließenden Lauf. Anwendungscode und Player wurden für diese Testkorrektur nicht geändert. Quellen und genaue Ergebnisse stehen in [Fünf Spalten, Dunkelblau, englische Beschreibungen und Ressourcenprüfungen](evidence/2026-12-01-blue-english-playback-probes.md).



## 17. Detailfokus und direkt sichtbare Ersatzbeschreibung

Der anschließende Nutzerlauf bestätigte dunkelblaue Farben und fünf Filme pro Reihe. Die Film-/Trailer-Prüftasten waren ausgehend von Zurück mit Runter nicht erreichbar. Außerdem soll der vorhandene deutsche Originaltext sofort erscheinen, falls kein englischer Beschreibungstext verfügbar ist.

Der Codecommit `e2d6dbbbad3389e3015f653d20ef1c7b97a81b5c` verschiebt die Prüftasten aus der rechten Metadatenspalte unter dem Beschreibungstext in eine eigene linksbündige Aktionszeile direkt unter Zurück. Fokusbereiche verbinden die Navigation; während einer Prüfung bleibt die ausgewählte Taste fokussierbar, und der bestehende Anfragezustand verhindert paralleles Auslösen. Der von der englischen Präferenz ausgewählte Beschreibungstext erscheint immer direkt.

Zwei neue lokale UI-Testfälle prüfen den vollständigen Fernbedienungsweg zu beiden Aktionen bei langer deutscher Beschreibung sowie die englische Beschreibung bei unverändert deutschem Filmtitel. Sie verwenden ausschließlich Debug-Testdaten und keine Amazon-Sitzung. [Umfang und Ergebnisse](evidence/2026-12-01-detail-focus-and-synopsis.md)

Der [macOS-/tvOS-Lauf für diesen Codecommit](https://github.com/vtxm-h/amazon-tvos-poc/actions/runs/46756235460) bestand mit 106 Swift-Prüfungen, beiden tvOS-Builds und allen vier ausgewählten UI-Tests unter Xcode 26.6. Die korrigierte Detailbedienung wurde im Simulator geprüft; ein erneuter physischer Apple-TV-Lauf steht aus.

## 18. Wiedergefundene FairPlay-Referenz und direkter HLS-Versuch

Nach der Detailkorrektur bestätigte der Nutzer auf dem physischen Apple TV die Ressourcenmeldungen sowohl für Film als auch Trailer. Der damalige Request verlangte DASH/CENC; der Nutzerbericht belegt keinen neuen HLS-Kontext oder Filmstart.

Die anschließend hochgeladene alte Playerreferenz wurde untersucht und mit SHA-256-Prüfsummen [archiviert](research/2026-12-02-native-fairplay-reference/README.md). Der erfolgreiche native Code verwendet die vollständige `skd://…`-Kennung als UTF-8. Sein Lizenzbody enthält `playbackEnvelope`, `sessionHandoffToken` und den Base64-kodierten eigenen SPC als `licenseChallenge`; die CKC kommt aus `fairPlayLicense.license`. Der Ressourcenrequest und die vollständige Lizenz-URL wurden dynamisch aus Safari übernommen. Die Dateien enthalten keinen eigenständigen Apple-PRS-Requestbuilder. Die damaligen 145- und 105-Sekunden-Fristen sind lokale Testlimits.

Codecommit `36d40ac2be55ef2385c6db52268f4975b40a3530` ergänzt einen ausdrücklichen HLS/FAIRPLAY-Versuch am bestehenden `GetPlaybackResources`-Endpunkt. **Apple-Wiedergabe prüfen** und **Apple-Trailer prüfen** verwenden dieselbe registrierte Gerätesitzung und ändern gegenüber der DASH-Referenz nur die beiden Format-/DRM-Overridewerte. Die Diagnose kennzeichnet `requested_profile=apple_hls_experiment` und nennt unabhängig davon das tatsächlich erkannte Antwortformat. Eine DASH-Antwort wird nicht als HLS-Erfolg ausgegeben. Die Annahme dieses Versuchs durch Amazon ist noch nicht gemessen.

Dieser Stand enthält keinen neuen Filmstart und keinen Lizenzrequest. Der Anschluss des Players bleibt abhängig vom konkreten HLS-/FairPlay-Kontext und dessen Lizenzzugriff mit der aktuellen Sitzung. [Requestumfang, Offline-Prüfungen und Anleitung zum Gerätelauf](evidence/2026-12-02-native-hls-request.md)

Der [CI-Lauf zu `36d40ac`](https://github.com/vtxm-h/amazon-tvos-poc/actions/runs/46769609165) bestand mit 107 Swift-Prüfungen, Simulatorbuild, unsigniertem Apple-TV-Gerätebuild und allen vier ausgewählten Simulator-UI-Tests ohne Fehler. Die neue Formatanzeige wurde mit lokalen Testdaten geprüft. Die echte Amazon-Antwort auf den HLS-Versuch steht aus.

## 19. HLS-Ressourcenantwort am Apple TV und Playlistdiagnose

Der folgende Nutzerlauf beantwortet die in Abschnitt 18 noch offene Ressourcenfrage: Das Foto der Detailseite von **From Dusk Till Dawn [dt./OV]** zeigt **HTTP 200 · Format: HLS**. Die Erkennung basiert auf der `.m3u8`-Dateiendung. Zertifikat, Schlüsselkennungen und Sitzungshandoff wurden an den bekannten modernen Feldpfaden nicht gefunden; das beweist nicht ihre Abwesenheit in der gesamten Legacy-Antwort. Die Ressourcenliste fordert bislang kein separates Zertifikat an.

`Tools/PrimeDeviceLogin/prime_playback_inspect.py` erfasst nun mit der bestehenden Mac-Geräteregistrierung für den exakt ausgewählten Film und seinen Trailer die JSON-Struktur sowie HLS-Schlüssel-Tags aus der gewählten Playlist und höchstens einer Variante. Die Mac-Registrierung bleibt getrennt von der nativen tvOS-Sitzung und ist im Bericht entsprechend bezeichnet. Private Werte und Medienadressen bleiben aus dem Bericht. Ein neuer Login, Segmentabruf oder Lizenzrequest gehört nicht zu diesem Diagnosebefehl.

Alle **47 Python-Prüfungen** bestanden, darunter zwölf neue Fälle für Editionsauswahl, Requestgleichheit, Antwortstruktur, HLS-Parsing, begrenzte Playlistabrufe und bereinigte Fehlerberichte. Der neue Helper verändert keine App-Dateien; ein weiterer tvOS-Build war dafür nicht erforderlich. Ein echter Lauf des Mac-Helfers steht noch aus. [Vollständiger Befund und ausführbarer Befehl](evidence/2026-12-02-native-hls-live.md)

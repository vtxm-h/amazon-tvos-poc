# Amazon.de-Wiedergabekontext für FairPlayPOC

## Entscheidung

Der Arbeitsschritt vor dem nächsten Amazon-Wiedergabeversuch ist ein für unsere Client-Identität ausgestellter, überprüfbarer Prime-Video-Zugriff. Es fehlt konkret der Dienstweg, der ein Amazon.de-Konto mit dieser Client-Identität für eine Prime-Video-Operation autorisiert. Der vorhandene Medienadapter kann danach einen bereits autorisierten VOD-Kontext für einen Kauf an den unveränderten Player übergeben. Die Machbarkeit der eigenständigen tvOS-Kontexterstellung bleibt offen.

Der Nutzer hat den stabilisierten Ausgangsbuild auf Apple TV 4K (3. Generation, tvOS 27.2.1) bestätigt. Geschütztes Axinom-HLS begann mit einer Auswahl und spielte bei mehreren Starts mit sichtbarem Bild und hörbarem Ton. Das Projekt verwendet Xcode 27.2. Dieses Verzeichnis hat keine Git-Metadaten. Die SHA-256-Prüfsummen des Ausgangsstands liegen in `.build/amazon-context-baseline/SHA256SUMS`. OpenFlix steht auf `bd3a403ecfce06dfbe64a110fa158916b283096a`, FireOS auf `01d93d5d63a8795814a77299890abb601b7c131a`. Beide Referenz-Worktrees waren bei der Prüfung sauber.

## Quellenbefund

**OpenFlix** öffnet den offiziellen Titel im Webview, beobachtet dessen Ressourcen- und Lizenztransaktionen und ordnet die letzte FairPlay-Anfrage der vorangehenden Ressourcenabfrage zeitlich zu. Aus dem Web-Kontext erhält es ein titelbezogenes Envelope, aus der Ressourcen-Antwort Handoff, URL-Auswahl und App-Zertifikat. Der beobachtete Lizenzrequest liefert die Dienst-URL. Der eigene Ressourcenabruf versucht eine frische Session mit diesem Web-Kontext. Sein Fehlerpfad behält den beobachteten Kontext. Danach schließt OpenFlix das Panel und erzeugt über die eigene WebKit-Medieninstanz eine neue Challenge. Der Rust-Transport wechselt diese mit Kontext und Account-Sitzung gegen die Lizenzantwort. Dass eine eigene Medieninstanz den SPC erzeugt, belegt die Trennung vom offiziellen Ausgabefenster. Der Bootstrap des Titels bleibt vom Webplayer abhängig. Die zeitliche Zuordnung der Requests ist eine Implementierungsheuristik. [OpenFlix-Orchestrierung](../../openflix/web/primeNative.mjs#L33) · [Ressourcenparser](../../openflix/src/primePlayback.mjs#L73) · [Ressourcenabruf](../../openflix/src-tauri/src/prime_session.rs#L59) · [Lizenztransport](../../openflix/src-tauri/src/prime_drm.rs#L65)

Der geprüfte OpenFlix-Logger speichert beobachtete Request- und Response-Daten. Der Loginpfad persistiert eine Cookie-Kopie in JSON. Diese Architektur wäre für einen sicheren Nutzertest mit FairPlayPOC ungeeignet. [Oracle-Protokoll](../../openflix/src-tauri/src/prime_oracle.rs#L154) · [Sitzungsspeicherung](../../openflix/src-tauri/src/prime_window.rs#L95)

**FireOS** implementiert einen Android-orientierten Registrierungsfluss mit eigener Login-Oberfläche, PKCE und einer Geräteidentität. Der authentifizierte Client erneuert das Access-Token bei Ablauf oder HTTP 401. Das Territorium liefert Diensthost, Marketplace und Sprache. Die Bibliothek wird über Android-Katalogendpunkte gelesen. Der Playback-Request bindet ASIN, Markt, Geräteidentität und Materialtyp an DASH/CENC. Die Lizenzschicht verwendet Widevine. Die App interpretiert `PRS.NoRights` beim fehlenden Manifest als Rechtefehler. Sie sendet Wiedergabefortschritt und PES-Start, -Update und -Stop. Damit ist ein direkter Ressourcenabruf für diesen referenzierten Android-Kontext im Code nachweisbar. Welche Grants unser eigener Client bekäme, lässt sich daraus nicht ableiten. [FireOS-Login](../../amazon-vod-fireos/app/src/main/java/com/scriptgod/fireos/avod/auth/LoginFlow.kt#L103) · [Token-Refresh](../../amazon-vod-fireos/app/src/main/java/com/scriptgod/fireos/avod/auth/AmazonAuthService.kt#L51) · [Territorium](../../amazon-vod-fireos/app/src/main/java/com/scriptgod/fireos/avod/api/AmazonApiService.kt#L91) · [Ressourcen](../../amazon-vod-fireos/app/src/main/java/com/scriptgod/fireos/avod/api/AmazonApiService.kt#L946) · [Session und Fortschritt](../../amazon-vod-fireos/app/src/main/java/com/scriptgod/fireos/avod/player/StreamReporter.kt#L39)

In der Tabelle bedeuten O und F beobachteten Quellcode der Referenzen. A und Ap bezeichnen öffentlichen Amazon- beziehungsweise Apple-Vertrag. Offene Punkte betreffen unsere Client-Identität.

| Stufe | Beleg und Grenze |
| --- | --- |
| A Account | **O** nutzt die offizielle Prime-Video-Webview-Sitzung und speichert eine Cookie-Kopie. **F** nutzt Geräte-Registrierung und erneuerbare Account-Tokens. **A** dokumentiert Login with Amazon einschließlich TV-Code-Flow und Profil-Scope. **OFFEN** Prime-Video-Zugriff für unseren Client. |
| B Marketplace | **O** dokumentiert einen brasilianischen Ablauf und erhält Marktkontext in der Web-Sitzung. **F** löst das Territorium auf und kennt eine deutsche Retail-Zuordnung. **OFFEN** welche Prime-Video-Territory- und Marketplace-Zuordnung der autorisierte eigene Client für diesen Kauf erhält. |
| C Prime-Video-Profil | **O** übernimmt den aktiven Web-Kontext. **F** implementiert im geprüften Pfad keine eigenständige Profilauswahl. **A** beschreibt im LWA-Scope ein Amazon-Kundenprofil. **OFFEN** Auswahl und Bindung eines Prime-Video-Profils an den fremdclientfähigen Wiedergabekontext. |
| D Titelauswahl | **O** verwendet den Web-Titel bzw. GTI im Ablauf. **F** verwendet einen ASIN/Katalogwert und liest die Android-Bibliothek. **OFFEN** die vom künftigen Dienstweg geforderte Kennung. Keine belastbare allgemeine GTI-ASIN-Übersetzung. |
| E Kaufrecht | **O** stützt sich auf die vom eingeloggten Webplayer eröffnete Titelsitzung. **F** wertet Bibliothek, Entitlement-Angaben und Ressourcenfehler aus. Ein erlaubtes Play kann auch aus Abo oder Miete resultieren. **OFFEN** positives, aktuelles Kaufrecht für genau den Titel im eigenen Client. |
| F Ressourcen | **O** liest Web-VOD-Ressourcen mit Envelope und Handoff und versucht Neuausstellung innerhalb dieses Kontexts. **F** fragt Ressourcen mit Geräte- und Marktparametern an. **OFFEN** das für die eigene Client-ID zugelassene Verfahren und die Berechtigung für den Hauptfilm. |
| G HLS | **O** verwendet den ausgewählten VOD-HLS-URL-Satz. **F** extrahiert DASH und bietet hier keine FairPlay-HLS-Evidenz. **Ap** stellt native HLS-Unterstützung bereit. **OFFEN** ein für dieses Apple TV ausgegebener und akzeptierter HLS-Stream. |
| H Zertifikat | **O** liest Base64-Zertifikat aus dem PRS-FairPlay-Resultat. **Ap** verlangt die zum Schlüsselservice passende App-Identifikation für den SPC. **OFFEN** Auslieferung und Annahme im eigenen Amazon-Kontext. |
| I Key-ID | **O** liest Metadaten zum Schlüssel und verwendet im WebKit-Pfad den nativen SKD-Event. **Ap** verarbeitet einen vom Anbieter erwarteten Content-Identifier für den Key-Request. **OFFEN** exakte Codierung für den nativen Amazon-SPC und ob die autorisierte Antwort dieselben SKD-IDs explizit liefert. |
| J Lizenz | **O** wählt den Dienst aus dem offiziellen Titelverkehr und bindet die eigene Challenge an Web-Sitzung und Titeldaten. **F** implementiert eine Widevine-Lizenz. **Ap** verarbeitet CKC über AVFoundation. **OFFEN** welcher Amazon-Dienst einem SPC dieser nativen Client-Sitzung eine gültige CKC ausstellt. |
| K Lifecycle | **O** beobachtet Web-Bootstrap und die titelgebundene Übergabe. **F** unterscheidet Watch-Session, Fortschritt und PES. Die OpenFlix-Unterlagen unterscheiden Handoff und PES-Session-Token. **OFFEN** welche Bindungen im autorisierten tvOS-Kontext Pflicht sind. |
| L Ablauf und Erneuerung | **F** erneuert Account-Tokens getrennt von PES und verwendet vom Server gemeldete Update-Intervalle. **Ap** unterstützt Content-Key-Erneuerungsanfragen. **OFFEN** Laufzeit und Erneuerung der Amazon-Ressourcen, HLS-URLs und Lizenz im eigenen Client. |

Die sechs technischen Kontexte haben eigene Zuständigkeiten. Der Account-Grant identifiziert und autorisiert den Nutzer. Die Client-Registrierung definiert zulässige Geräte- und Dienstoperationen. Die Playback-Session bindet Autorisierung und Lebensdauer an einen Titel. Das Asset trägt HLS-URL und Key-Signalisierung. Der native Key-Request kombiniert das Zertifikat und den vom Dienst erwarteten Identifier im SPC. Die CKC beantwortet diesen konkreten Request. Ein HTTP-Erfolg ersetzt weder die CKC-Annahme noch den Nachweis des Kaufs. [Apple zu SPC](https://developer.apple.com/documentation/avfoundation/avcontentkeyrequest/makestreamingcontentkeyrequestdata%28forapp%3Acontentidentifier%3Aoptions%3Acompletionhandler%3A%29) · [Apple zu CKC](https://developer.apple.com/documentation/avfoundation/avcontentkeyresponse/init%28fairplaystreamingkeyresponsedata%3A%29)

## Mögliche Einstiege

| Ansatz | Eingabe und erwartetes Ergebnis | Entscheidende Lücke |
| --- | --- | --- |
| A Eigene App mit Nutzer-Login | App-Registrierung, eigenes Client-Identitätsmerkmal und Nutzerfreigabe. Ein autorisierter Zugang müsste einen nicht geheimen Prime-Video-Konto- oder Bibliotheksbefund für den deutschen Markt liefern. | Anbieter für diesen Grant und zulässige Operation, Profilbindung, Laufzeit und nachgelagerte Media-Berechtigung sind ungeklärt. |
| B TV-Code oder Kontoverknüpfung | Amazon dokumentiert Code-Based Linking mit eigener Registrierung. Der Nutzer bestätigt auf einem zweiten Gerät. Der dokumentierte Profil-Scope liefert die angegebenen Kundendaten und die dazugehörige Account-Verknüpfung. | Kein Nachweis eines Prime-Video-Kauf- oder Stream-Scopes. Ein legitimer Konto-Token beantwortet die Fragen zu Titelrechten, HLS und Lizenz nicht. |
| C Medienadapter nach dem Referenzmodell | Autorisierte Auswahl mit Markt, getypter Titel-ID und optionalem Prime-Video-Profil. Dazu Kauf- und Hauptfilmstatus, Ressourcen, Key-ID-Abbildung und an dieselbe Session gebundener Lizenztransport. | Lokal implementiert und geprüft. Eine Quelle für diese Eingaben für unsere tvOS-App fehlt. |
| D Von Amazon freigegebene Integration | Anbieterfreigabe für diese Client-Identität sowie definierte Authentifizierung, Rechteoperation und Ressourcenausstellung für genau einen Kauf. | Die geprüften Video-Central-APIs betreffen die Content-Zulieferung, Rechteverwaltung für Lieferanten und Auswertung. Verfügbarkeit und technische Parameter eines entsprechenden Consumer-Testwegs sind offen. |

Der öffentlich dokumentierte LWA-Profilendpunkt antwortete ohne Anmeldeparameter mit **HTTP 400**. Die Messung verwendete kein Account-Material und erfasste nur den Status. Sie prüft die erreichbare Login-Grenze, kein Prime-Video-Playback. Amazons Data-Portability-Schemata enthalten digitale Bestellungsdaten. Ein solcher Datensatz könnte bei berechtigtem Zugriff bei der Titelauswahl helfen. Für Gate 2 ist eine aktuelle Wiedergabeberechtigung durch den zuständigen Dienst erforderlich. [Amazon Code-Based Linking](https://www.developer.amazon.com/docs/login-with-amazon/customer-profile-other-platforms-cbl-docs.html) · [Amazon Profil-Scope](https://developer.amazon.com/docs/login-with-amazon/customer-profile.html) · [Amazon Data Portability](https://developer.amazon.com/docs/amazon-data-portability/available-scopes-category-2.html) · [Amazon Prime Video APIs](https://videocentral.amazon.com/support/prime-video-apis?language=en_US)

## Implementierte Grenze

[AmazonPlaybackContext.swift](../App/Playback/AmazonPlaybackContext.swift) modelliert GTI und ASIN getrennt. Der `AmazonPlaybackContextProvider` übernimmt eine autorisierte Beschaffungsfunktion und prüft exakte Titel-, Markt- und Profilzuordnung, positiven Kauf- und Hauptfilmstatus sowie bekannten Ablauf. Er decodiert das im OpenFlix-Pfad belegte verschachtelte VOD-Feldschema. Seine unterstützte Teilmenge verlangt einen eindeutig ausgewählten HTTPS-`.m3u8`-URL-Satz, ein strukturell gültiges Base64-X.509-Zertifikat und explizite SKD-IDs. Schema und Zertifikatsstruktur liefern noch keinen Echtheits- oder Kompatibilitätsnachweis. Unbekannte Formate und explizite Ressourcenfehler werden abgewiesen.

Der Adapter verlangt die vom Herausgeber bestätigte Key-ID-Abbildung und einen an seine Session gebundenen `LicenseTransport`. Er reicht die vorgefundene SKD-Zeichenfolge an diese Abbildung weiter, verwirft dem URL-Satz fremde Identifier und übergibt die URL direkt an AVFoundation. Eine separate Vorabfrage könnte bei einer einmal nutzbaren URL den eigentlichen Abruf beeinträchtigen. Die Rohantwort endet an der Decodergrenze. Die zur Laufzeit benötigten URL- und Schlüsselparameter verbleiben im Speicher. Der eingehängte Transport ist als Schnittstelle vorhanden. Ein Amazon-Netzwerktransport ist mangels verifizierter Client-Autorisierung und Lizenzvertrag kein Teil des Builds.

Das Xcode-Projekt kompiliert den Adapter mit. Der Nutzer startet unverändert die bestehenden Axinom-Tests. [PlaybackDiagnostics.swift](../App/Playback/PlaybackDiagnostics.swift) klassifiziert Account-Autorisierung, Kaufrecht und Ressourcenfehler mit festen Stufen und Zahlencodes. [FairPlayPOCApp.swift](../App/FairPlayPOCApp.swift) ergänzt die Fehlerbeschriftung. [AmazonContextChecks.swift](../Tests/AmazonContextChecks.swift), [EngineProbe.swift](../Tests/EngineProbe.swift) und [check-local.sh](../Scripts/check-local.sh) testen die Grenze mit isolierten Fixtures. Unter anderem bleiben bei fehlender Autorisierung, unbekanntem Kaufrecht, Quellfehler und abgelehnter Ressource `AVPlayer.currentItem` und Präsentation leer. Tests prüfen die Diagnostik mit einem Geheimnis-Marker. NativeVideoPlayer, der AVContentKeySession-Delegate, die Playback-Schnittstellen und der Axinom-Provider blieben bytegleich.

## Durchgeführte Prüfungen

| Prüfung | Ergebnis |
| --- | --- |
| Xcode 27.2 mit tvOS SDK 27.2 | **PASS** Simulator-Build und arm64-Gerätebuild, Deployment Target tvOS 17. Der Gerätebuild diente der Kompilierprüfung. |
| Swift-Prüfungen | **PASS** Sieben bestehende und 23 Adapterprüfungen. Die positiven Medienwerte stammen aus isolierten Fixtures. |
| tvOS-Simulator | **PASS** Zwei UI-Tests, klares HLS mit Zeitfortschritt, Pause/Fortsetzen und Rückkehr sowie Axinom-FairPlay-Einstieg bis zum Simulator-Guard. `.build/amazon-context-final-ui.xcresult`. |
| Öffentlicher Axinom-Stream auf macOS | **PASS** SPC bei 581 ms, Lizenz HTTP 200 bei 697 ms, CKC-Annahme bei 718 ms, 1080p und ein darstellbarer Frame. Fortlaufende Medienzeit, Pause, Sprung und Fortsetzen bis 32 s. Der CLI-Probe ist stumm und ohne Fenster. `.build/amazon-context-final-axinom.log`. |
| Apple TV mit dem neuen Adapter | **NOT TESTED** Der Schutzstream auf dem Gerät ist für den bestätigten Ausgangsbuild belegt. |

```bash
Scripts/check-local.sh
.build/engine-probe fps
/usr/bin/curl --disable --silent --show-error --max-time 12 --output /dev/null \
  --write-out 'HTTP %{http_code}\n' https://api.amazon.com/user/profile
```

## Gates der echten Amazon-Integration

| Gate | Status | Nachweis oder fehlender Eingang |
| --- | --- | --- |
| 1 Account-Sitzung | **BLOCKED** | Kein belegter Prime-Video-Grant für die eigene App mit account-spezifischer, read-only Prime-Video-Antwort. Die öffentliche LWA-Messung enthielt keine Nutzerfreigabe. |
| 2 Kaufrecht | **NOT TESTED** | Bestätigung des aktuellen Kaufrechts für den ausgewählten Amazon.de-Hauptfilm im autorisierten Client-Kontext. |
| 3 Wiedergabekontext | **NOT TESTED** | Frische providerseitige Ressourcenausstellung für diese Client-Identität mit VOD, kompatiblen Ressourcen und an die Session gebundener Lizenz. |
| 4 Geschütztes HLS | **NOT TESTED** | Amazon-HLS wird geladen und löst die passende native Key-Anfrage aus. |
| 5 Amazon-Lizenz | **NOT TESTED** | Amazon akzeptiert den auf Apple TV erzeugten SPC. AVFoundation meldet CKC-Annahme. |
| 6 Gekaufter Film | **NOT TESTED** | Der ausgewählte Hauptfilm spielt in FairPlayPOC mit Bild, Ton und stabil fortlaufender Zeit auf dem Fernseher. |

## Kleinster nächster Versuch

1. Einen für die eigene registrierte Client-ID freigegebenen Prime-Video-Zugriffsweg und **eine** lesende Operation mit dokumentierter Grant-Bindung festlegen. Der kleinste belastbare Befund ist, dass eine echte Account-Sitzung einen autorisierten Prime-Video-Dienststatus für das deutsche Konto liefert. Für diesen Schritt reichen Ergebnis und Scope-Kategorie, ohne Antwortinhalte zu archivieren.
2. Erst bei belegtem Zweck und Scope den Nutzer über den konkreten Anbieterflow, die eine lesende Operation, die angefragten Rechte, lokale Aufbewahrung und Widerruf informieren. Der Nutzer meldet sich selbst auf der offiziellen Amazon-Oberfläche an. Für den Einmaltest genügt flüchtige Speicherung. Bei späterer persistenter Sitzung gehören legitim ausgestellte Tokens in die Keychain. Beim Abmelden lokale Kopien löschen und den Grant über die vom konkreten Anbieter dokumentierte Kontoverwaltung oder Widerrufsfunktion entziehen. Prime-Video-Scope, Profilbindung und Sessionablauf bleiben bis zu diesem Test offen.
3. Einen eindeutig gekauften Hauptfilm auswählen, idealerweise außerhalb eines aktuellen Prime-Aboangebots. Den aktuellen Kauf- und Hauptfilmstatus unter genau dieser Client-Sitzung prüfen. HLS-Auswahl, Zertifikat, Key-ID-Abbildung und Lizenzbindung vom Anbieter für diesen einen Titel beziehen. Die Resultate in den Adapter einspeisen.
4. Auf dem bereits gekoppelten Apple TV die Ereignisse für Asset, Key-Request, SPC, Lizenz, CKC, Anzeige und Fortschritt erfassen. Nach sichtbarem Bild und hörbarem Ton erst Gate 6 als PASS werten.

Das fehlende Bindeglied ist damit eine autorisierte, identitätsgebundene Prime-Video-Operation und nachfolgende Ressourcen-Ausstellung. Ein dokumentiertes Verfahren oder ein dafür bereitgestellter autorisierter Test ist der kleinste Weg, die Hypothese über einen unabhängigen Client zu entscheiden. Bis dahin wurde weder eine Annahme noch eine Ablehnung eines nativen tvOS-Requests durch Amazons Playback-Service gemessen.

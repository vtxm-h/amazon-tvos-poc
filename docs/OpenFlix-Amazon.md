# OpenFlix und Amazon-Wiedergabekontext

## Geprüfte Revisionen und Reproduktion

| Referenz | Revision | Befund |
| --- | --- | --- |
| [OpenFlix](https://github.com/puppe1990/openflix/tree/bd3a403ecfce06dfbe64a110fa158916b283096a) | `bd3a403ecfce06dfbe64a110fa158916b283096a` | Die sieben benannten Dateien liegen vor. Die Quellprüfung umfasst zusätzlich Login, Oracle-Hook, Webview, Player-Bindung und das macOS-Buildskript. |
| [Amazon VOD FireOS](https://github.com/ScriptGod1337/amazon-vod-fireos/tree/01d93d5d63a8795814a77299890abb601b7c131a) | `01d93d5d63a8795814a77299890abb601b7c131a` | Die Android-Quellen wurden gelesen. Beide Referenz-Worktrees waren vor und nach der Prüfung sauber. |

Der isolierte OpenFlix-Build verwendet den Commit-Stand aus `git archive`, Node 25.4.0, npm 11.7.0, Rust 1.100.0, arm64 Command Line Tools und das macOS-SDK. Upstream verlangt Node ≥22 und verwendet Rust stable. Das Skript baut das Web-Frontend, kompiliert Cargo mit unverändertem Lockfile und verwendet den Upstream-Packager mit Ad-hoc-Signatur. Die reproduzierte Anwendung hat den Bundle Identifier `com.life-tv.app`. Das Upstream-Bundle deklariert macOS 11 als Minimum. Die FairPlay-Erkennung im Quellcode setzt Tauri, macOS und vorhandene WebKit-Medien-APIs voraus. Der Lauf auf älteren macOS-Versionen und die tatsächliche Prime-Video-Ausgabe sind offen. Ein Rust-Buildhinweis betrifft ungenutzten Upstream-Code.

```bash
Scripts/build-openflix.sh
snapshot="$(cat .build/openflix-snapshot)"
codesign --verify --deep --strict "$snapshot/target-app/OpenFlix.app"
file "$snapshot/target-app/OpenFlix.app/Contents/MacOS/life-tv"
```

Mit zuvor gefüllten Caches wurde das Buildskript mit `npm_config_offline=true CARGO_NET_OFFLINE=true` wiederholt. `cargo test --release --locked --bins --manifest-path "$snapshot/src-tauri/Cargo.toml"` ergänzt die 621 JavaScript-Tests um 70 Rust-Tests. Falls Rust im Projekt unter `.build/rust` liegt, verwendet das Buildskript diesen Toolchain-Pfad. Der separate Cargo-Aufruf verwendet dieselbe Toolchain.

```bash
export RUSTUP_HOME="$PWD/.build/rust/rustup"
export CARGO_HOME="$PWD/.build/rust/cargo"
export PATH="$CARGO_HOME/bin:$PATH"
cargo test --release --locked --bins --manifest-path "$(cat .build/openflix-snapshot)/src-tauri/Cargo.toml"
```

### OpenFlix-Mechanismus

1. `prime_window.rs` öffnet die offizielle Anmeldeseite im Tauri-Webview. Die Funktion **Usar sessão deste app** synchronisiert ausgewählte Prime-Video-Cookies aus diesem Webview. Die Startseite und der eigenständige Ressourcenabruf verwenden diese Sitzung. [Login und Sitzung](../../openflix/src-tauri/src/prime_window.rs#L60)
2. `web/primeNative.mjs` startet bei passender WebKit-Unterstützung das offizielle Titel-Panel. Der Hook beobachtet Playback- und Lizenzverkehr. `src/primePlayback.mjs` verwendet ein Titelpaar aus Ressourcen- und Lizenzanfrage und liest daraus unter anderem HLS, Zertifikat und Sitzungsdaten. `prime_session.rs` versucht einen eigenen Ressourcenabruf mit demselben Titelkontext. Bei einem Fehler fällt dieser Abruf auf den erfassten Kontext zurück. Erst danach veranlasst die Oberfläche das Schließen des Webviews und wechselt zum unabhängigen Player. [Ablauf](../../openflix/web/primeNative.mjs#L40) · [Parser](../../openflix/src/primePlayback.mjs) · [Ressourcenabruf](../../openflix/src-tauri/src/prime_session.rs#L60) · [Panel-Schließung](../../openflix/src-tauri/src/prime_pane.rs#L176)
3. `web/playerView.mjs` bindet ein eigenes HTML-Video. `src/fairPlay.mjs` setzt im macOS-WebKit-Pfad auf `WebKitMediaKeys` und temporäre Sessions. Der lokale WebKit-Medienstapel erzeugt eine neue Challenge. `prime_drm.rs` übermittelt sie mit dem Titelkontext an Amazons Lizenzdienst, extrahiert den CKC und reicht ihn über das WebKit-Session-Update ein. Beim Abbau schließt OpenFlix die Keys und löst die Quelle. [Playerbindung](../../openflix/web/playerView.mjs#L323) · [FairPlay-Client](../../openflix/src/fairPlay.mjs#L214) · [Transport](../../openflix/src-tauri/src/prime_drm.rs)
4. Der Maintainer beschreibt am 10. November 2026 VOD-Decoding mit pt-BR-Ton. Dieser Bericht beschreibt den Ausgangspunkt. Im lokalen Experiment wurden Build und synthetische Tests reproduziert. Laufzeitstatus für den Prime-Hauptfilm bleibt NOT TESTED. [Upstream VOD-Bericht](../../openflix/docs/prime-video-endpoints.md#L698)

### Sicherheitsbefund

- `prime_window.rs` gibt den Cookie-Header über IPC zurück und speichert ihn in `secrets.json`. `secrets.rs` schreibt JSON-Klartext und setzt Unix-Modus 0600 beim Anlegen. Die offizielle Webview-Sitzung kann darüber hinaus Browsing-Daten halten. Der Logout löscht die lokale Cookie-Kopie und fordert für die offene Login-Webview ein Bereinigen ihrer Browsing-Daten an. [Sitzung](../../openflix/src-tauri/src/prime_window.rs#L95) · [Speicherung](../../openflix/src-tauri/src/secrets.rs#L19)
- Der Hook nimmt URLs, Request-Bodies und lesbare Response-Bodies über Fetch/XHR auf. Das kann signierte Medien-URLs, Playback- und Handoff-Werte sowie DRM-Challenges und Lizenzantworten umfassen. Der Hook sammelt die Cookie- oder Authorization-Header in dieser Struktur nicht ausdrücklich. `prime_oracle.rs` schreibt die Capture-JSONs ohne Feldfilter im App-Konfigurationsverzeichnis in `prime-oracle.jsonl`. Das Log wird ohne expliziten 0600-Modus geöffnet. Das Loopback-Relay wird regulär gestartet und prüft am Capture-Endpunkt keinen Client-Nachweis. [Hook](../../openflix/src-tauri/src/prime_oracle_hook.js#L85) · [Speicherung](../../openflix/src-tauri/src/prime_oracle.rs#L139) · [Start](../../openflix/src-tauri/src/main.rs#L222)
- Bei einzelnen Fehlern übernimmt Rust Teile des eingehenden oder empfangenen Bodys in den Fehlertext. Die nativen JavaScript-Traces können Fehlertexte weitergeben. Der macOS-Packager lockert App Transport Security für die gesamte Anwendung. Konfigurationen, HAR-Dateien, vollständige Fehlermeldungen und Rohtraces bleiben außerhalb des Testprotokolls. [Ressourcenfehler](../../openflix/src-tauri/src/prime_session.rs#L34) · [Lizenzfehler](../../openflix/src-tauri/src/prime_drm.rs#L108) · [App-Packager](../../openflix/scripts/build-macos-app.sh)
- FireOS ist ebenfalls nur eine Quellreferenz. Der Login-Code nimmt in seiner eigenen Oberfläche Zugangsdaten entgegen und nutzt Registrierung und Refresh mit einer App-/Geräteidentität. TokenStore persistiert JSON im App-Speicher und kennt einen Legacy-Import aus dem Debug-Verzeichnis. Login- und HTTP-Fehlerpfade loggen Inhalte bzw. URLs. [Login und Token-Speicherung](../../amazon-vod-fireos/app/src/main/java/com/scriptgod/fireos/avod/auth) · [HTTP-Logging](../../amazon-vod-fireos/app/src/main/java/com/scriptgod/fireos/avod/auth/AmazonAuthService.kt#L158)

### Manueller OpenFlix-Test nach einem geprüften sicheren Build

Die lokal gebaute Revision bleibt für Kontoanmeldung BLOCKED. Voraussetzung ist eine geprüfte Variante, deren Autorisierung beim Nutzer bleibt, die vom Anbieter gestattet ist und deren Diagnostik nur fixe Statusfelder und Zahlen aufzeichnet. Dafür müssen Capture-Datei und rohe Fehlerausgaben entfallen, der lokale Listener abgesichert oder entfallen und der Umgang mit Cookies und Browsing-Daten geprüft sein. Eine Portierung des Captures auf Apple TV ist für diesen Test entbehrlich.

1. Die geprüfte Variante in einer isolierten macOS-Testsitzung öffnen. In OpenFlix **Prime Video > Abrir Prime Video no app** wählen. Du gibst Login und MFA ausschließlich in der offiziellen Amazon-Oberfläche ein. Die Funktion **Usar sessão deste app** erst verwenden, wenn ihre geprüfte Implementierung die Anmeldesitzung angemessen behandelt.
2. Einen tatsächlich gekauften Titel mit klarer Kaufberechtigung wählen. In OpenFlix **Assistir no app** für den Hauptfilm auslösen. Beim Übergang auf das unabhängige Video mindestens 20 s bewegtes Bild und Ton bestätigen. Bei mehreren Webviews deren Reihenfolge anhand der Instrumentierung und der Oberfläche prüfen.
3. Nur die folgende Prüftabelle ausfüllen. Für SKD-Familie und Lizenz gelten Kategorien und Statuscodes. Am Ende die Sitzung über **Sair** beenden.

| Schritt | Evidenz für PASS | Stand |
| --- | --- | --- |
| 1. Amazon-Webplayer gestartet | Wiedergabestart des Hauptfilm-Players in der offiziellen View beobachten | NOT TESTED |
| 2. Kontext verfügbar | Passendes Titelpaar und verwertbarer Kontext, Ergebnis einer eventuellen Neuausstellung als Status | NOT TESTED |
| 3. Offizielle View geschlossen | Tatsächliche Schließung der konkreten View | NOT TESTED |
| 4. Unabhängiger Player initialisiert | Eigene Video-Instanz gebunden und Medienpipeline bereit | NOT TESTED |
| 5. Neue DRM-Anfrage | Schlüsselereignis der eigenen WebKit-Session | NOT TESTED |
| 6. Lizenztransaktion abgeschlossen | Status des Shell-Transports und Lizenzantwort erhalten | NOT TESTED |
| 7. Schlüssel akzeptiert | Positives Schlüsselereignis der eigenen WebKit-Session | NOT TESTED |
| 8. Video decodiert | Frame-Zähler fortlaufend und bewegte Hauptfilm-Frames im eigenen Player | NOT TESTED |
| 9. Audio bestätigt | Hauptfilm-Ton hörbar | NOT TESTED |
| 10. Zeit läuft weiter | Zwei Zeitwerte mit mindestens 20 s Abstand sowie eindeutige Pause und Fortsetzung | NOT TESTED |

`pane-open` zeigt einen geöffneten View. `playing` aus `tryPrimeNative` folgt auf den UI-Wechsel. Im regulären `bindPrimeHls` bleibt `attachFairPlay.onEvent` unverdrahtet. Ein HTTP-Erfolg oder die Rückkehr aus `session.update` reicht als Messung jeweils bis zu diesem Schritt. [UI-Ablauf](../../openflix/web/primeNative.mjs#L117) · [Playerbindung](../../openflix/web/playerView.mjs#L323)

## Amazon.de im nativen Client

| Abhängigkeit | Einordnung anhand der Quellen |
| --- | --- |
| Identität und Account | Für einen legitimen Kaufabruf braucht der Dienst einen autorisierten Nutzer- und Client-Kontext. OpenFlix übernimmt seine Web-Sitzung. FireOS implementiert Registrierung und Token-Refresh für Android. Das dokumentierte Login with Amazon liefert Profildaten im erteilten Scope. Ein Prime-Video-Playback-Scope für diese App wurde in den geprüften Quellen nicht gefunden. |
| Markt und Berechtigung | Der Kauffilm muss am Amazon.de-Konto berechtigt sein. FireOS löst den Markt auf, enthält eine DE-Zuordnung und listet die Bibliothek. OpenFlix' Daten und Maintainer-Bericht stammen aus einer brasilianischen Sitzung. Die Quellen liefern keinen gemessenen Kaufberechtigungsfluss für die eigene tvOS-App. |
| Ressourcen und Titelsitzung | OpenFlix braucht das vom offiziellen Webplayer ausgelöste Titelpaar und verwendet daraus Titelkontext und Handoff. Diese Bootstrap-Strategie ist in OpenFlix belegt. Die genaue Anforderung an eine andere registrierte Client-Identität bleibt offen. FireOS ruft Ressourcen direkt für Android ab. |
| Format und Zertifikat | OpenFlix verarbeitet HLS plus FairPlay-Zertifikat aus seiner Ressourcen-Antwort. FireOS verwendet DASH/Widevine. Für AVFoundation-FPS braucht der tvOS-Client kompatibles geschütztes HLS und ein Zertifikat des zugehörigen Lizenzsystems. |
| Lizenz und Clientprüfung | Der lokale WebKit-Teil einschließlich Legacy-InitData kann durch AVFoundation und den nativen SPC ersetzt werden. Ob Amazon für diese App einen kompatiblen Kontext ausstellt und einen nativen SPC innerhalb dieses Kontexts akzeptiert, ist ungeprüft. Weder die Wirkung einer anderen Bundle-ID noch die Portabilität von Sitzungen ist aus den Quellen ableitbar. |
| Erneuerung | FireOS sendet Start-, Fortschritts- und Stop-Ereignisse auch über PES. OpenFlix erzeugt einen initialen Kontext für seinen unabhängigen Player. Die für eine autorisierte tvOS-Sitzung vorgeschriebenen Laufzeiten und Erneuerungen bleiben offen. AVFoundation-Key-Renewal ist im PoC verdrahtet und bisher NOT TESTED. |

[OpenFlix-Ressourcen und PES](../../openflix/docs/prime-video-endpoints.md#L202) · [FireOS-API](../../amazon-vod-fireos/app/src/main/java/com/scriptgod/fireos/avod/api/AmazonApiService.kt) · [FireOS-Fortschritt](../../amazon-vod-fireos/app/src/main/java/com/scriptgod/fireos/avod/player/StreamReporter.kt#L39) · [Login with Amazon](https://developer.amazon.com/docs/login-with-amazon/customer-profile.html)

Amazon dokumentiert Code-Based Linking für Fernseher und andere Geräte. Eine registrierte Anwendung zeigt einen Code und eine Verifikationsadresse an. Die Anmeldung und Freigabe finden durch den Nutzer auf einem zweiten Gerät statt. Das wäre ein Weg zur Account-Zuordnung über die dokumentierten Login-Scope-Funktionen. Für Prime-Video-Käufe fehlt in diesem Ablauf weiterhin eine vertrags- oder API-seitig zugängliche Wiedergabeautorisierung. [Amazon Code-Based Linking](https://www.developer.amazon.com/docs/login-with-amazon/customer-profile-other-platforms-cbl-docs.html)

**Der Ablauf stoppt vor dem ersten titelgebundenen Wiedergaberessourcenabruf der eigenen tvOS-App.** Für diese Identität fehlt eine belegte Amazon-Autorisierung, mit der ein Kauf ausgewählt und ein gültiger HLS-FairPlay-Kontext für den Hauptfilm bezogen werden kann. Unklar ist, ob Amazon dafür eine Partnerintegration anbietet und welche Registrierungs-, Berechtigungs-, Lizenz- und Session-Vorgaben dafür gelten. Die geprüften Video-Central-APIs behandeln Zulieferung, Rechteverwaltung und Reporting für Content-Partner. [Amazon Prime Video APIs](https://videocentral.amazon.com/support/prime-video-apis?language=en_US)

Der kleinste Amazon-Versuch nach Klärung dieser Autorisierung verwendet genau einen Kauf, einen frisch ausgestellten Kontext für diese Client-Identität, eine HLS-URL, das passende App-Zertifikat und eine dokumentierte Lizenztransaktion. Für die vorhandene Media-Pipeline wird dafür ein `PlaybackContextProvider` mit `LicenseTransport` ergänzt. Bei providerseitig erforderlichen CDN-Optionen kann der Provider-Vertrag am URL-Asset-Eingang ergänzt werden. Für App und Prüfung zählen die CKC-Annahme, die tatsächliche Hauptfilm-Ausgabe auf Apple TV, das Zeitverhalten und die beobachtbaren Formate. Der öffentliche FairPlay-Test hat die Amazon-Autorisierung und Amazon-Lizenzverhandlung offengelassen.

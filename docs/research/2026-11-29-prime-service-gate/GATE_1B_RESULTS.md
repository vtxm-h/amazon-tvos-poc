# Prime Video - Gate 1B

Stand 29.11.2026. Repository `amazon-tvos-poc`, Ausgangscommit `79254bcc51a424e6b6bc8ea9da22dcdfa7653aca`. Der lokale Branch `feat/prime-service-auth-gate` entstand aus dem sauberen `main`. Der Tag `baseline-2026-11-28` verweist weiterhin auf `55af363a15f03bbeb8c73866344e10cfa75d7df5`. [Kanonische Basis](../../REFERENCE_BASELINE.md) · [Bisherige Gate-Evidenz](../../Amazon-Auth-Probe.md#L7)

## Ergebnis nach Evidenzklasse

| Prüffrage | Status | Evidenz |
|---|---|---|
| Gate 1A, eigene LWA-Kundenidentität | **PASS**, früher live bestätigt | Eigene Device Client ID, nutzerautorisierter Code-Based-Linking-Grant für `profile:user_id`, Bearer und kontospezifisches LWA-Profil über HTTP 200. Kein neuer Login in diesem Auftrag. [Bereinigter Livebefund](../../Amazon-Auth-Probe.md#L7) |
| LWA-Audience für genau den echten Token | **NOT TESTED** | Dokumentierter `aud`-Abgleich ist synthetisch geprüft. Kein echter `tokeninfo`-Aufruf und keine echte Audience-Antwort. |
| LWA-Scope, Ablauf und Token-Typ | Frühere **VERIFIED RUNTIME** profilbezogene Berechtigung. Neue Metadatenprüfung **VERIFIED OFFLINE**. | Der Profilabruf belegt die effektive Profilberechtigung. Der Probe kennzeichnet den exakten zurückgelieferten Scope separat. Ein fehlendes `scope`-Feld wird als `NOT_REPORTED` ausgegeben. `bearer` und positive Restgültigkeit werden wie zuvor an der Token-Antwort geprüft. |
| Prime Video, eigene Clientklasse | **Gate 1B BLOCKED** · Operation **NOT TESTED** · Autorisierung **UNKNOWN** | Keine bestätigte Zuordnung zwischen eigener Client-ID, akzeptiertem Prime-Dienstgrant und kontospezifischer Leseoperation. Es gab keinen Authenticated- oder Gastaufruf zu Prime Video, keine gemessene Ablehnung und keinen neuen Providerstatus. |

`--gate-status` ist eine rein lokale Statusausgabe. Sein `gate_1a=NOT_TESTED` gilt für diesen Aufruf. Der abgeschlossene frühere Gate-1A-Lauf bleibt **PASS**.

## Belegter LWA-Vertrag und Sicherheitsentscheidung

Amazon beschreibt auf der CBL-Profilseite den Abgleich des in `tokeninfo` zurückgegebenen `aud`-Werts mit der registrierten Client-ID. Die Beispiele befördern den Bearer in einem Query-Parameter des HTTPS-GET. Das dokumentiert die Clientzuordnung des Tokens bei einem vertrauenswürdigen Dienstreply. Ein zusätzliches Issuer-Feld oder eine Geräteattestierung lässt sich aus diesem Beispiel nicht ableiten. Die CBL-Token-Referenz dokumentiert `token_type` und `expires_in` für den Token-Exchange. Sie garantiert dort kein `scope`-Feld. Der lokale Vergleich eines mitgelieferten `scope` mit dem angeforderten Minimalwert erhält das bisherige Verhalten. [Amazon CBL-Profil und Audience-Beispiel](https://developer.amazon.com/docs/login-with-amazon/customer-profile-other-platforms-cbl-docs.html) · [Amazon CBL-Token-Response](https://developer.amazon.com/docs/login-with-amazon/retrieve-token-other-platforms-cbl-docs.html)

Der Initiator des bekannten CBL-Flows und der erwartete Audience-Wert beziehen sich auf unsere eigene Device Client ID. Mit HTTPS wäre der Query-String während des Transports gegen gewöhnliches passives Mitlesen geschützt. Ein Bearer in einer URL kann dennoch an der empfangenden Infrastruktur oder über URL-Diagnostik erfasst werden. Die vorhandene ephemere Sitzung ohne Caches, Cookies und Credential Storage und mit abgelehnten Redirects deckt diese zusätzliche URL-Exposition nicht vollständig ab. Eine offiziell belegte Header- oder Body-Variante für diesen konkreten `tokeninfo`-Aufruf ging aus den geprüften Quellen nicht hervor. Deshalb gibt es für die optionale Audience-Diagnose keine Live-Route. Ein synthetischer Parser prüft Gleichheit bytegenau und unterscheidet fehlende, leere, abweichende und fehlerhafte Angaben. Die Live-Probe kennzeichnet Audience ausdrücklich als `NOT_TESTED` und behält den bestehenden Profilabruf mit Authorization-Header bei. [RFC 6750, Abschnitt 2.3](https://www.rfc-editor.org/rfc/rfc6750.html#section-2.3) · [Audience-Auswertung](../../../Tools/AmazonAuthProbe/AuthorizationEvidence.swift#L3) · [HTTP-Sitzung](../../../Tools/AmazonAuthProbe/LWADeviceProbe.swift#L281)

Nur die üblichen fest definierten Diagnosekategorien werden ausgegeben. Bearer, Client-ID, Account-ID, Einzelwerte aus dem Antworttext, URLs mit Query-Daten und Refresh-Token bleiben aus der Ausgabe. Der Token-Decoder übernimmt keinen Refresh-Token in das Grant-Modell. Der bereits vorhandene einmalige Kopplungscode bleibt der interaktiven Anzeige auf `/dev/tty` vorbehalten. [CBL- und Profilablauf](../../../Tools/AmazonAuthProbe/LWADeviceProbe.swift#L102) · [CLI](../../../Tools/AmazonAuthProbe/Main.swift)

## Welche Dienstgrenze noch fehlt

| Aspekt | Eigener Client und bestätigter Befund | ScriptGod, Pin `01d93d5d63a8795814a77299890abb601b7c131a` | Offener oder nicht übertragbarer Teil |
|---|---|---|---|
| Registrierung | Eigener offiziell registrierter LWA-Geräteclient, früher CBL tatsächlich eingelöst. | Neue Geräteinstanz im bestehenden Android-Prime-Videokontext. | Eigene Prime-Clientzulassung und Gerätebindung unbekannt. Fremde Clientklasse und Registrierung bleiben bei der Referenz. |
| Grant-Ursprung | Öffentlich dokumentierter CBL-Token-Exchange und LWA-Profil. | Dienstbearer aus einem anderen Geräte-Registrierungsablauf. | Kein belegter Austausch unseres LWA-Grants gegen einen Prime-Dienstkontext. |
| Audience | Erwartete Client-ID lokal bekannt, tatsächlicher Token-`aud` ungemessen. | Wiederverwendung des registrierten Dienstkontexts im Code. | Referenz-Source belegt kein für uns übertragbares Audience-Format oder eine Serverregel. |
| Scope und Dienstrechte | `profile:user_id` angefordert; früherer kontospezifischer Profilabruf bestätigt diese Fähigkeit. | Referenz fordert im Registrierungsfluss andere Dienstberechtigungen an. | `device_auth_access` ist für unseren Client nicht als verfügbare oder genehmigte Berechtigung nachgewiesen. Keine 401/403-Rechteprobe gegen Prime. |
| Geräte- und App-Assoziation | CBL koppelt den Kunden an die eigene LWA-App. | Startup-Typdiskrepanz wurde laut Entwickler im registrierten Kontext abgelehnt. | Das isoliert weder sämtliche serverseitigen Bindungen noch spezifiziert es unsere native Rolle. |
| Konto, Marktplatz, Profil | LWA-Kunde über das gewählte Konto bestätigt. | Region und Marketplace werden im Android-Dienst bestimmt. | LWA gibt hier weder das Prime-Videoprofil noch den deutschen Dienstmarkt oder personenbezogene Kaufrechte zurück. |
| Ablauf und Renewal | Ablauf aus CBL-Tokenantwort. Die Einmalprobe persistiert keine Erneuerungsdaten. | Regionaler, gerätebezogener Refresh im Referenzpfad. | Kein bestätigter Prime-Token oder Erneuerungsvertrag für unsere App. |
| Erste kontospezifische Leseoperation | Für die eigene Prime-Rolle keine bestätigte Operation. | Eigene kontobezogene Bibliotheks-/Watchlist-Funktionen unter der Android-Rolle. | Lese-Route, erlaubtes Credential und Merkmal für den Kontonachweis müssen für unsere Clientklasse zusammen belegt werden. |

Die wiederverwendbare Idee ist die Schichtung: Konto, Clientzulassung, Gerätebindung, Markt, kontospezifische Operation, Ressourcen und DRM bleiben getrennt. Die beobachteten Entscheidungen des Android-Dienstes gelten für dessen Kontext. [FireOS-Registrierung und Renewal](../2026-11-28-fireos-auth-bridge/01_FIREOS_AUTH_REGISTRATION.md) · [Service-Recherche](../2026-11-28-service-and-library/AMAZON_SERVICE_AUTHORIZATION.md) · [Native Integrationsgrenzen](../2026-11-28-fairplay-resource-bridge/03_NATIVE_TVOS_INTEGRATION_GAPS.md)

**Geprüfte Kandidaten:** LWA-Profil ist ein Identitätsendpunkt. Data Portability hat separate Rollen, Zulassung und Einwilligung. Digitale Bestellhistorie belegt keinen aktuellen Prime-Dienstkontext. Die dokumentierten Slate-APIs adressieren Inhaltsanbieter und deren Angebote oder Auswertungen. Der frühere OpenFlix-Befund zeigt, dass eine öffentliche oder Gast-Katalogantwort existieren kann. In keiner dieser Quellen wurde ein für unsere registrierte Identität zugelassener, kontospezifischer Prime-Video-Aufruf gefunden. Das ist ein Befund zur vorhandenen Evidenz, keine serverseitig gemessene Berechtigungsablehnung. [Prime Video Slate, API Onboarding](https://videocentral.amazon.com/support/api-onboarding?language=en_US) · [Amazon Data Portability](https://developer.amazon.com/docs/amazon-data-portability/overview) · [Früherer Gate-1B-Quellenvergleich](../../Amazon-Auth-Probe.md#L28)

## Änderungen und Prüfungen

| Datei | Änderung |
|---|---|
| [AuthorizationEvidence.swift](../../../Tools/AmazonAuthProbe/AuthorizationEvidence.swift) | Klassifiziert Audience offline und den Scope der vorhandenen Tokenantwort. Das Prime-Ergebnis unterscheidet fehlende verifizierte Operation, fehlenden Vertrag, belegte fehlende Clientberechtigung und benötigte Nutzereinwilligung als getrennte Blocker. Gast, kontospezifisch, HTTP-/Transportfehler und unerwartete Struktur existieren als explizite **Offline-Fixture-Klassen**. Das aktuelle Modell enthält keinen Live-PASS-Pfad. |
| [LWADeviceProbe.swift](../../../Tools/AmazonAuthProbe/LWADeviceProbe.swift) | Gibt nach erfolgreichem Profilabruf einen Bericht über die tatsächlich geprüften LWA-Metadaten zurück. Verwendet dieselben LWA-Routen und Prüfungen. |
| [Main.swift](../../../Tools/AmazonAuthProbe/Main.swift) | Fügt `--gate-status` hinzu und hält Gate-Status, Audience, Scope und Identität getrennt. `--login` bleibt ausdrücklich interaktiv. |
| [Buildskript](../../../Scripts/build-amazon-auth-probe.sh) und [Prüfskript](../../../Scripts/check-amazon-auth-probe.sh) | Nehmen die neue Evidenzdatei in den vorhandenen Swift-Host-Build auf. |
| [AmazonAuthProbeChecks.swift](../../../Tests/AmazonAuthProbeChecks.swift#L104) | Ergänzt isolierte Fixtures zum Bytevergleich der Audience, Scope, Gate-/Antwortklassifikation, HTTP-Fehlern, Abbruch und Diagnosehygiene. |

- **36 Auth-Probeprüfungen bestanden, 0 fehlgeschlagen.** 11 vorhandene Prüfungen vor den Änderungen und erneut danach. 25 neue Prüfungen bestanden. Die schon vorhandene Ablaufprüfung mit `expires_in=0` endete weiterhin vor dem Profilabruf. Eine explizit klassifizierte LWA-Scope-Ablehnung bleibt von einem nackten HTTP 403 getrennt. Fake-Kontoantworten behalten immer den Fixture-Status.
- **68 Playback-/Referenzprüfungen bestanden, 0 fehlgeschlagen.** 7 lokale Swift- und 23 vorhandene Adapterprüfungen, 13 Swift-Vertragsprüfungen, 7 OpenFlix-Charakterisierungstests und 18 Originaltests gegen `051029341e0fa61fc6cc85f8d452a5f342efc747`. [Vertragstestbefund](../2026-11-28-fairplay-contract-validation/VALIDATION_RESULTS.md)
- CLI kompiliert. `--gate-status` gab die unten stehenden Zustandsspalten aus. `--login` ohne konfigurierte Client-ID brach lokal mit Exit 1 ab. Ausschließlich synthetische Kunden-/Response-Daten, öffentliche Dokumentation und lokale Builds. Kein echter CBL-Lauf, `tokeninfo`, Prime-Video-Aufruf oder Playback in diesem Auftrag.

```text
gate_1a=NOT_TESTED
gate_1b=BLOCKED reason=no_verified_prime_video_read_operation operation=NOT_TESTED prime_service_authorization=UNKNOWN
```

## Antworten Q1 bis Q10

| Frage | Entscheidung |
|---|---|
| Q1 | Der eigene registrierte LWA-Client durfte nach der dokumentierten, vom Nutzer bestätigten Freigabe das zugehörige LWA-Kundenprofil lesen. |
| Q2 | Die tatsächliche Audience ist weiterhin ungemessen. Der dokumentierte Vergleich ist offline reproduziert. |
| Q3 | ScriptGod zeigt, warum Grant-Ursprung, gebundene Geräteinstanz, Markt und kontospezifische Fachoperation getrennt modelliert werden müssen. |
| Q4 und Q5 | Die unmittelbar belegte Lücke ist der fehlende **verifizierte Anbieter-Dienstvertrag** zur eigenen Client-ID und zu einer read-only Operation. Konkrete Scope-/Clientablehnung, vorhandene Freigabe und technische Anbietermöglichkeit bleiben unbekannt. Ein fehlender HTTP-Client ist nicht die entscheidende Lücke. |
| Q6 | Keine geeignete und für unseren registrierten Client belegte Prime-Video-Leseoperation gefunden. |
| Q7 | Ein einzelner ausdrücklich genehmigter Aufruf mit unserer Rolle, der ein laut Vertrag intern überprüfbares kontospezifisches Prime-Ergebnis und den vorgesehenen Dienstkontext liefert. Katalog, Region, HTTP 200 oder ein LWA-Profil allein erfüllen das Kriterium nicht. |
| Q8 | Eine konkrete Vertragsbeschreibung oder autorisierte Fixture beschaffen, die für die eigene Client-/Geräteklasse den akzeptierten Grant, genau eine Leseoperation und das Kriterium für Kontobindung nennt. Erst damit das eine CLI-Opt-in implementieren. Eine dokumentierte URL-freie Audience-Prüfung wäre ein separater LWA-Nachweis. |
| Q9 | Ja. Dieser Gate-Test benötigt weder einen Player noch Medien- oder DRM-Zugriffe. |
| Q10 | Echt-Audience, Prime-Grant, Markt-/Profilassoziation, Gate-1B-Antwort, Kaufberechtigung und native Ressourcen-/Lizenzausstellung. |

Produktionscode, Player, Xcode-Projekt und bestehende Forschungsberichte sind unverändert. Arbeitsstand auf `feat/prime-service-auth-gate` mit fünf geänderten Dateien und zwei neuen Dateien einschließlich dieses Berichts. Index leer. Kein Commit und kein Push.

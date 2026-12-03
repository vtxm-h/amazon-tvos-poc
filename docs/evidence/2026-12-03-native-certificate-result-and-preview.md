# Native Zertifikatsprüfung und Trailer-Wiedergabe

Stand 03.12.2026. Gerätefoto des Nutzers, Titel **From Dusk Till Dawn [dt./OV]**, nach `Apple-Wiedergabe prüfen` im Stand `ffeb9d4`.

Gemessen: HTTP 200, HLS, Zertifikat angefordert: ja, FairPlay-Zertifikat: nein, Schlüsselkennungen: ja, Sitzungshandoff: nein. Damit ist die Korrektur des Legacy-FairPlay-IDs-Parsers am physischen Apple TV bestätigt. Der zusätzliche Request nach der Zertifikatsressource liefert kein Zertifikat am bisher ausgewerteten modernen Feldpfad. Es wurde keine vollständige Antwortstruktur dieses neuen Requests erfasst; daraus folgt keine Aussage über andere Feldpfade oder andere vom Anbieter autorisierte Schnittstellen. Die erforderliche Lizenzquelle für die bestehende Gerätesitzung bleibt unbestätigt.

Der GitHub-Prüflauf 47017797801 zum vorigen Commit scheiterte an einer veralteten Erwartung im Client-Test (identisches Anfrageprofil für Feature und Trailer). Diese Erwartung wird korrigiert und überprüft nun die getrennte Zertifikatsanforderung; der vorherige Parser-Commit 42c533c bestand seinen vollständigen CI-Lauf.

**Getrennter Vorschaupfad:** Die vorherige Mac-Diagnose erhielt für Trailer und Feature je gültige HLS-Playlists, beim Trailer 98,9738 s und keine Schlüssel-Tags in der geprüften Variante. Der neue Button `Trailer abspielen` nutzt ausschließlich `videoMaterialType=Trailer`, dieselbe registrierte Session und die vom Server gelieferte aktuelle HTTPS-HLS-Adresse. Die ausgewählte Antwort muss Material und angeforderte Titelkennung bestätigen, einen eindeutigen Legacy-Default-Manifestpfad besitzen und darf keine nichtleere FairPlay-Kennungsmenge enthalten. Er führt keine Schlüssel- oder Lizenzanfrage und keine Veränderung der Medienadresse aus. Die normale AVFoundation-Wiedergabe ohne eigene FairPlay-Konfiguration erzwingt weiterhin jeden vorhandenen Inhaltsschutz; fehlende IDs sind kein Nachweis unverschlüsselter Varianten. Der Player kann bei einem geschützten oder nicht unterstützten Trailer regulär fehlschlagen. Es wird keine Ausweichanfrage für einen Hauptfilm gesendet.

Die bisherigen Diagnosebuttons bleiben erhalten. Neue synthetische Tests prüfen die Material-/Titelbindung, fehlende oder falsche URL-Sets, Schutzkennungen, HTTPS-CDN-Ziel und Abbruch nach Abmeldung. Der Simulator-Bedienungstest nutzt einen bewusst fehlschlagenden lokalen Vorschaukontext ohne Netzwerk.

## Bestätigter Trailerstart

Am 03.12.2026 bestätigte der Nutzer: „Trailer abspielen für 21 Bridges funktioniert“. Der GitHub-Prüflauf 47020076364 für `579a8b3` ist vollständig erfolgreich (Swift-Prüfungen, Simulator- und Gerätebuild, Konto-/Bibliotheks-/Detail-UI-Tests). Der konkrete Nutzerbericht bestätigt erstmals den Trailerstart aus der nativen Amazon-Bibliothek ohne Safari-Relay. Eine vollständige Messung weiterer Titel, Laufzeit, Bildqualität oder Audioformate liegt nicht vor. Der Hauptfilmstart ist weiterhin nicht angeschlossen.

## Eng begrenzte Antwortdiagnose

Der frühere vollständige Mac-Bericht wurde mit dem HLS-Basisprofil erzeugt, nicht mit der zusätzlichen Zertifikatsressource. Der native Gerätetest meldete bei der zusätzlichen Anforderung weiterhin „FairPlay-Zertifikat: nein“, prüfte aber ausschließlich den bekannten modernen Zertifikatsfeldpfad.

Der vorhandene Python-Helfer erhält deshalb einen expliziten Modus `--material Feature --certificate-resource`. Dieser bildet genau den bereits auf dem Apple TV ausgeführten Ressourcenrequest nach und gibt dessen bereinigte JSON-Struktur aus. Die Auswertung nennt mögliche Zertifikats-/Lizenz-/Handoff-Felder einschließlich etwaiger Fehlerstrukturen. Die frühere HLS-Playlistmessung wird nicht wiederholt. Kein neuer Geräte- oder Clienttyp, kein neues Login, keine zusätzliche Lizenzanfrage, keine Mediendaten oder Schlüsselwerte im Bericht. Die Mac-Sitzung ist weiterhin eine separate Registrierung; ihr Ergebnis muss entsprechend eingeordnet werden.

Ein erfolgreicher HTTP-Aufruf oder ein Feldname allein ersetzt weder ein gültiges Zertifikat noch einen vom Anbieter autorisierten Lizenztransport. Falls diese Antwort keine passende Ressource liefert, ist aus dem bisherigen Gerätevertrag kein weiterer konkreter FairPlay-Lizenzrequest ableitbar. Es werden dann nicht beliebig weitere Requestnamen, Geräteprofile oder Zertifikate ausprobiert.

## Ergebnis des Mac-Zertifikatsreports und Parserkorrektur

Am 03.12.2026 lieferte der Nutzer `prime-certificate-report.json` aus dem Feature-Zertifikatsmodus für **From Dusk Till Dawn [dt./OV]**. HTTP 200, HLS, sieben Wurzelfelder; das Antwortschema wurde nicht abgeschnitten. Gegenüber dem früheren Feature-Report mit sechs Wurzelfeldern ist `fairPlayApplicationCertificate` hinzugekommen. Die beobachtete Struktur lautet:

- `fairPlayApplicationCertificate`: Objekt mit einem Feld.
- `fairPlayApplicationCertificate.encodedApplicationCertificate`: String, 1656 Zeichen.
- `playbackUrls.urlSets.{entry}.urls.manifest.fairplayKeyIds`: Array mit einem String (42 Zeichen).
- Keine weiteren Zertifikats-/Lizenz-/Handoff-Felder im bereinigten Schema.

Die zusätzliche Ressourcenanforderung funktioniert damit auf der separaten Mac-Geräteregistrierung. Der frühere Apple-TV-Test wertete nur die aus Safari bekannte verschachtelte Form `fairPlayApplicationCertificate.result.encodedApplicationCertificate` aus; die fehlende Anzeige ist kein Nachweis einer fehlenden Ressource. Der aktuelle Report exportiert keine Zertifikatsbytes, deshalb ist die Gültigkeit als DER-Zertifikat noch nicht live bestätigt.

Der korrigierte Swift-Geräteparser und der bestehende Kontextparser unterstützen die direkte und die gewrappte Form. Zwei gleichzeitig gelieferte Zertifikatspfade werden nicht als eindeutiges Zertifikat akzeptiert. Die Geräteanzeige unterscheidet Feldpräsenz von struktureller DER-Lesbarkeit; die Konsolendiagnose bleibt bereinigt. Neue lokale Fixtures prüfen beide Formen, ungültige Daten und Mehrdeutigkeit. Die Kontextprüfung mit `SecCertificateCreateWithData` bleibt zwingend und prüft keine Vertrauenskette oder konkrete Wiedergabefreigabe.

Der Mac-Report liefert keine Lizenzantwort und keine passende Lizenz-URL bzw. keinen belegten Handoff. Der vorhandene AVFoundation-Player und die erfolgreiche Trailer-Anbindung bleiben unverändert. Ein Hauptfilmstart benötigt weiterhin einen vom Anbieter autorisierten, zur Ressource und Sitzung gehörenden Lizenztransport; der Safari-Referenzweg darf nicht einfach mit der Geräte-Bearer-Sitzung gleichgesetzt werden.

## Lizenzschnittstelle: begrenzter Ressourcenerkennungstest

Die öffentliche Recherche und die bereits archivierten Referenzen unterscheiden den Legacy-Gerätepfad (Widevine-Ressourcenlizenz) vom Safari-VOD-Pfad (separater FairPlay-Lizenz-Endpunkt, sitzungsgebundener Kontext). Der neue Zertifikatsreport belegt keine direkte FairPlay-Lizenzoperation für die bestehende Gerätesitzung. Auch der öffentliche Video-Central-API-Katalog dokumentiert keinen Consumer-Playback-Lizenzvertrag für diese App.

Quellenvergleich: [OpenFlix-Endpunktdokumentation, gepinnte Revision](https://github.com/puppe1990/openflix/blob/d2cfd3f02635cc98ec81cebc655374192fac0255/docs/prime-video-endpoints.md), [Amazon Video Central API-Onboarding](https://videocentral.amazon.com/support/api-onboarding?language=en_US).

Als einmaliger, ausdrücklich hypothetischer Erkennungstest wird für den bereits ausgewählten Feature-Titel derselbe HLS-Geräte-Request mit ausschließlich `desiredResources=FairPlayLicense` und leerem Body gesendet. Die Bezeichnung ist vom beobachteten Safari-Antwortobjekt abgeleitet, nicht als Legacy-Ressourcenname belegt. Es wird kein SPC erzeugt oder gesendet, kein Medienabruf ausgelöst, keine Lizenz dekodiert oder übernommen, kein anderer Client nachgeahmt und kein Authentifizierungsmechanismus geändert. HTTP-Status und fest definierte Merkmale von Fehlern werden erfasst; unbekannte Meldungen, Credentials, URLs und Lizenzinhalte werden nicht exportiert. Bei HTTP 200 ohne Ressourcenobjekt bzw. ohne eindeutiges Fehlersignal ist das Ergebnis unbestimmt, nicht die Widerlegung oder Bestätigung des hypothetischen Endpunkts. Keine automatischen weiteren Ressourcennamen, Challenge-Parameter oder Ausweichpfade.

Der Test ist explizit mit `--material Feature --license-resource-probe` auswählbar. Das bisherige Zertifikatsprofil und die Trailer-Wiedergabe bleiben unverändert. Ein konkreter Lizenztransport wird erst implementiert, wenn dessen Schnittstelle und die zum Film und zur bestehenden Anmeldung passende Autorisierung belegt sind. Die neuen synthetischen Tests prüfen die unveränderte Request-Identität, den leeren Body, getrennte Ergebnisse und die vollständige Auslassung privater Inhalte. Kein Live-Ergebnis liegt bislang vor.

## Ergebnis des Lizenzressourcentests

Am 03.12.2026 lieferte der Nutzer `prime-license-report.json` für **From Dusk Till Dawn [dt./OV]**, Profil `apple_hls_license_resource_probe`, aus der separat registrierten Mac-Gerätesitzung. Der Test mit der hypothetischen Ressource `FairPlayLicense` und leerem Request-Body ergab:

- HTTP 200 bei einem Versuch, aber `license_resource_present: false`.
- `resource_specific_error_present: true`, `service_error_present: true`.
- Erkannter Fehlercode: `PRS.InvalidRequest`.
- Keine erfasste Erwähnung einer Challenge, fehlender Pflichtparameter, unbekannter/nicht unterstützter Ressourcen oder eines Autorisierungsfehlers.
- Ergebnis: `license_resource_error_observed`. Keine Playlist- oder Lizenzdaten wurden abgerufen bzw. übernommen.

Der Aufruf war auf Anwendungsebene ungültig. Der ressourcenspezifische Fehler allein belegt weder, dass der hypothetische Ressourcenname unterstützt wird, noch, dass er unbekannt ist. Aus diesem Report lässt sich kein konkretes erforderliches Challenge-Feld und kein weiterer belastbarer Lizenzrequest ableiten. Es liegt auch keine ausdrückliche Ablehnung der Titelberechtigung vor.

Der direkte HLS-Hauptfilm, die Schlüsselkennungen und das Zertifikatsfeld bleiben bestätigt; die konkrete Lizenzfreigabe und der Hauptfilmstart bleiben offen. Die funktionierende native Trailer-Wiedergabe und der bestehende Player bleiben unverändert. Kein weiterer spekulativer Requestparameter oder Clientwechsel wird aus diesem Befund abgeleitet. Benötigt wird eine belastbare Quelle für den zur bestehenden Sitzung gehörenden, vom Anbieter zugelassenen FairPlay-Lizenzvertrag. Der vorliegende Dokumentationsstand enthält keine Implementierung dieses noch unbekannten Transportes.

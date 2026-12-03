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

## Kontrollierter Vergleich nach dem ersten ungültigen Lizenzressourcen-Request

Auf ausdrücklichen Wunsch des Nutzers wird die offene Hypothese noch einmal mit einem positiven Kontrollabruf geprüft. Der erste Versuch hatte ausschließlich die hypothetische Lizenzressource angefordert. Die neue Diagnose führt zunächst das bekannte Feature-Zertifikatsprofil aus. Nur wenn das erwartete Legacy-HLS-Manifest und das direkte Zertifikatsfeld erneut geliefert werden und keine bekannten Basisressourcenfehler vorliegen, folgt ein zweiter Abruf mit genau einer Ergänzung der Ressourcenliste: `FairPlayLicense`. Alle anderen Anfrageparameter und die vorhandene Registrierung bleiben gleich; eine notwendige reguläre Session-Erneuerung kann wie bisher stattfinden. Es wird kein SPC, kein zusätzlicher Challenge-Parameter und kein neuer Lizenz-Endpunkt ausprobiert.

`--material Feature --license-resource-comparison` gibt den Kontroll- und Vergleichsbefund aus. Der zweite Befund unterscheidet HTTP-/Gesamtfehler, Verlust der Basisressourcen und den Erhalt der Basisressourcen bei separatem Lizenzressourcenfehler. Auch verschachtelte Fehlerobjekte werden begrenzt nach den bisherigen fest definierten Fehlersignalen ausgewertet. Freitext, Zertifikatsbytes, Lizenzinhalte, Schlüsselkennungen und signierte URLs bleiben außerhalb des Reports. Es werden keine Playlists oder Mediensegmente abgerufen. Die bestehende Zertifikatsdiagnose und der bisherige isolierte Test bleiben verfügbar.

Der Vergleich kann zeigen, ob die zusätzliche Ressource die bereits funktionierenden Ressourcen beeinträchtigt. Auch ein isolierter Fehler bei erhaltenen Basisressourcen belegt weder einen gültigen Lizenzvertrag noch die konkret erforderliche Anfrageform. Ohne einen solchen Vertrag bleibt der Hauptfilmstart offen. Der native Player und der bestätigte Trailerstart werden nicht verändert.

## Ergebnis des kontrollierten Lizenzressourcenvergleichs

Der Nutzer lieferte am 03.12.2026 `prime-license-comparison.json` für **From Dusk Till Dawn [dt./OV]**. Beide Anfragen verwendeten die vorhandene, separat vom Apple TV registrierte Mac-Gerätesitzung. Der Kontrollabruf und der Vergleichsabruf erhielten jeweils HTTP 200 beim ersten Versuch.

| Beobachtung | Kontrolle | Vergleich mit zusätzlicher hypothetischer Lizenzressource |
| --- | --- | --- |
| Legacy-HLS-Manifest vorhanden | ja | ja |
| Direktes Zertifikatsfeld vorhanden | ja | ja |
| Verschachteltes Zertifikatsfeld vorhanden | nein | nein |
| Fehler im Gesamtrequest bzw. bei den Basisressourcen | nein | nein |
| Lizenzressource vorhanden | nicht angefordert | nein |
| Ressourcenspezifischer Lizenzfehler | nicht geprüft | ja, PRS.InvalidRequest |

Vergleichsergebnis: `baseline_preserved_with_license_resource_error`. Die erweiterte Fehlerauswertung erkannte keine Erwähnung einer Challenge, fehlender Pflichtparameter, einer nicht unterstützten oder unbekannten Ressource oder eines Autorisierungsfehlers.

Damit ist bestätigt, dass die hinzugefügte hypothetische Lizenzressource den Abruf von HLS-Manifest und Zertifikatsfeld nicht verhindert. Der Fehler ist auf Ebene der angeforderten Lizenzressource beobachtet worden. Ob der Ressourcenname tatsächlich unterstützt wird und welche Anfrageform bzw. Autorisierung dafür erforderlich ist, bleibt unbelegt. Eine vorhandene Lizenz, deren Gültigkeit oder eine bestätigte Abspielberechtigung folgt aus diesem Versuch nicht.

Keine weitere Variation der Ressourcenliste ist aus dem Ergebnis begründbar. Der weitere technische Bedarf ist der verifizierte, zur bestehenden Sitzung gehörende FairPlay-Lizenzvertrag eines autorisierten Dienstes. Unabhängig davon kann der bereits implementierte native Parser die DER-Lesbarkeit des tatsächlich gelieferten Zertifikats am Gerät prüfen; eine solche Prüfung ersetzt den fehlenden Lizenzvertrag nicht.

Die App und alle erfolgreichen Wiedergabe- und Anmeldepfade bleiben in diesem Dokumentationscommit unverändert. Es werden keine weiteren Anfragen, Tests mit fremden Clientidentitäten oder Lizenzparameter abgeleitet.

## Physisch bestätigte DER-Lesbarkeit und lokale SPC-Diagnose

Der Nutzer zeigte am 03.12.2026 nach Aktualisierung der nativen App und `Apple-Wiedergabe prüfen` ein Gerätefoto für **From Dusk Till Dawn [dt./OV]** mit: HTTP 200, Format HLS, Zertifikat angefordert: ja, FairPlay-Zertifikat: ja (DER), Schlüsselkennungen: ja, Sitzungshandoff: nein. Damit ist die strukturelle DER-Lesbarkeit des gelieferten Zertifikats nun am physischen Apple TV bestätigt. Die App hat dabei noch keine Lizenz angefordert oder den Hauptfilm abgespielt. DER-Lesbarkeit ist keine Aussage zur Vertrauenskette oder Lizenzfreigabe.

Der nächste Patch ergänzt am bestehenden Feature-Prüfbutton eine lokale, begrenzte SPC-Diagnose. Sie übernimmt ausschließlich das direkte, als DER lesbare Zertifikat und eine eindeutige Schlüsselkennung des vom Dienst bestätigten Feature-Renderings eines Bibliothekstitels. Der ausgewählte Legacy-Manifestpfad, HTTPS-Ziel, Titel- und Materialbindung werden vorab geprüft. Mehrdeutige Ressourcen, falsche Titel, fehlende Zertifikate, unbekannte Media-Hosts und zu lange oder ungültige Kennungen werden abgelehnt. Die Bibliothekszugehörigkeit wird nicht mit einer endgültigen Lizenzfreigabe gleichgesetzt.

Die manuelle Schlüsselanforderung verwendet die dokumentierte [AVContentKeySession.processContentKeyRequest](https://developer.apple.com/documentation/avfoundation/avcontentkeysession/processcontentkeyrequest(withidentifier:initializationdata:options:)) und [AVContentKeyRequest.makeStreamingContentKeyRequestData](https://developer.apple.com/documentation/avfoundation/avcontentkeyrequest/makestreamingcontentkeyrequestdata(forapp:contentidentifier:options:completionhandler:)). Es wird kein Medien-Asset an die Session gebunden, keine Lizenzanfrage eingerichtet und keine CKC erzeugt. Die Diagnose verwirft den erzeugten SPC und beendet die unerfüllte Schlüsselanforderung absichtlich. Ausschließlich ein fester Ergebnisstatus erscheint im Report; ein nichtleerer SPC ist keine Bestätigung der späteren Lizenzannahme. Abbruch, Session-Lebensdauer, Simulator-Ausschluss und Zeitlimit bleiben getrennt. Der vorhandene Player, Trailerstart und Autorisierungspfad werden nicht verändert.

Neue Offline-Tests ersetzen ausschließlich die lokale SPC-Funktion durch einen Test-Callback. Sie prüfen die genaue Material-/Titel-/Ressourcenbindung, die Weitergabe nur des ausgewählten Kontexts, das Ausbleiben weiterer Netzwerkrequests sowie die Ablehnung verspäteter Ergebnisse nach Logout. Die eigentliche FairPlay-SPC-Erzeugung mit dem gelieferten Zertifikat muss am physischen Apple TV gemessen werden.

## Bestätigte native SPC-Erzeugung und Erweiterung der Fehlerdiagnose

Am 03.12.2026 bestätigte der Nutzer für den physischen Apple TV die Anzeige `SPC: erzeugt. Kein Lizenzabruf.` nach dem zuvor bereitgestellten lokalen Diagnosetest (`5a76fb5`). Der Gerätecode erzeugt damit einen nichtleeren SPC aus dem gelieferten FairPlay-Zertifikat und der ausgewählten Kennung. Der SPC wird verworfen; Lizenzübertragung, CKC-Annahme und Hauptfilmstart bleiben unbestätigt.

Der bisherige isolierte und der kontrollierte Lizenzressourcentest lieferten `PRS.InvalidRequest`, zeichneten aber nur fest klassifizierte Fehlermerkmale auf. Auf ausdrücklichen Wunsch des Nutzers erhält der Mac-Helfer den optionalen Schalter `--include-error-text` für die bestehenden Lizenzressourcendiagnosen. Er ändert weder die Ressourcennamen, Requestparameter, Clientidentität, den leeren Request-Body noch die Anzahl der Testanfragen. Keine Medienabfrage, kein SPC-/CKC-Transport und keine Lizenzverarbeitung werden ergänzt.

Die Auswertung erfasst ausschließlich begrenzte, bereinigte Textausschnitte und strukturierte Fehlernamen aus bekannten Fehlerobjekten. Unbekannte Nutzdatenfelder werden nicht besucht, der vollständige Antwortkörper wird nicht gespeichert, und der Fehlertext erscheint nicht im Terminal. Bekannte Sitzungswerte, IDs, URI, Adressen, sensitive Zuweisungen und lange opaque Zeichenfolgen werden nach Möglichkeit redigiert. Da beliebiger Serverfreitext nicht vollständig als unbedenklich garantiert werden kann, ist der zusätzliche lokale Bericht vor Weitergabe zu prüfen. Der Standardbericht ohne Opt-in bleibt unverändert. Neue Tests prüfen unveränderte Requests, Ausgabebeschränkungen, Redaktion, lokale Ausgabe und fehlende Medienabrufe. Die native App bleibt unverändert.

## Vollständiger Fehlerbefund des isolierten Ressourcenabrufs

Der lokale Bericht `prime-license-error-details.json`, vom Nutzer am 03.12.2026 geliefert, bestätigt erneut HTTP 200 für den isolierten, challenge-freien Metadatenabruf. Die Fehlerquelle ist ausschließlich `errorsByResource.FairPlayLicense`. Die opt-in Fehlerauswertung gibt drei Felder aus:

- `errorCode`: `PRS.InvalidRequest`
- `type`: `PRSInvalidRequestException`
- `message`: `Cannot complete request.`

Alle drei Einträge sind ungekürzt und nicht redigiert. Der Bericht weist null nicht ausgewertete Felder aus und meldet kein erreichtes Auswertungslimit. Kein Lizenzobjekt, kein übergeordneter Fehler. Die Fehlermeldung benennt weder fehlende Parameter noch eine konkrete Autorisierungsursache; der hypothetische Ressourcenname und der FairPlay-Lizenzvertrag bleiben unbestätigt. Eine weitere Verfeinerung derselben Fehlerauswertung verspricht aus diesem Befund keinen zusätzlichen Erkenntnisgewinn.

Die bestätigten Gerätefunktionen bleiben unverändert. Es werden weder Anfragen mit geratenen Lizenzparametern noch Änderungen am Player vorgenommen.

## Vergleich der Detailmetadaten und begrenzte Bestandsaufnahme

Der erneute Quellvergleich identifizierte Sandmanns Entwicklungsbranch [new_endpoints, a6f2af5](https://github.com/Sandmann79/xbmc/tree/a6f2af55b7c969c68bf553ceae2d75962843d9ae). Er verwendet titelbezogene Webplayer-Wiedergabemetadaten und eine neuere Ressourcen-API für Widevine. Der Code sieht Token- und Cookie-Pfade vor; ein vollständig browserunabhängiger FairPlay-Lizenzabruf ist damit nicht belegt. Feenichs und OpenFlix verwenden im geprüften Webplayer-Pfad ebenfalls titelbezogene Metadaten. Der bereits erfolgreiche Safari-Relay belegt dagegen nur seinen eigenen autorisierten Sitzungskontext.

ScriptGods archivierte [Detailantwort für einen Film](https://github.com/ScriptGod1337/amazon-vod-fireos/blob/01d93d5d63a8795814a77299890abb601b7c131a/dev/analysis/detail-atf-v3-movie.json) enthält unter anderem `playbackActions`, `userPlaybackMetadata`, `userEntitlementMetadata`, `videoMaterialType` und `playbackId`. Das ist ein Referenzbefund und keine Messung für den Bibliothekstitel des Nutzers.

Der native Detailparser verwendet diese Felder bislang nicht. Auf Wunsch des Nutzers ergänzt der Mac-Helfer den optionalen Modus `--detail-metadata`. Er wiederholt ausschließlich den bestehenden Detail-GET aus `PrimeDeviceDetails.load` in der bereits vorhandenen Mac-Gerätesitzung. Der Client, die Abfrageparameter und der App-Code bleiben unverändert. Die Diagnose berichtet aus einer begrenzten Strukturprüfung nur vorab erlaubte Feldnamen, abstrahierte Pfade, Typen, Vorkommen, nichtleere String-Präsenz sowie fest definierte Materialkategorien und die Zuordnungsqualität zum ausgewählten Bibliothekstitel. Unbekannte Pfadsegmente bleiben Platzhalter. Keine Metadatenwerte, Identifikatoren, URLs oder Autorisierungsdaten werden ausgegeben; keine Aktion wird aufgerufen. Ein unvollständiger Scan wird als solcher markiert. Neue Offline-Tests überprüfen Requestgleichheit, Ausgabebeschränkungen, Titelzuordnung, Fehlerfälle und den Ausschluss von Medienabrufen. Ein realer Detailbericht steht noch aus.

## Gemessene native Detailantwort

Der Nutzer lieferte am 03.12.2026 den Bericht `prime-title-detail-report.json` für **From Dusk Till Dawn [dt./OV]**. Der Detail-GET über die bestehende separate Mac-Gerätesitzung meldete HTTP 200 beim ersten Versuch, `identity_status=confirmed`, `scan_complete=true` und `detail_metadata_read`.

Die Detailantwort enthält genau eine Wiedergabeaktion der Materialart `Feature`. Unter `resource.playbackActions[]` wurden ein nichtleerer String `playbackId`, die Objekte `userEntitlementMetadata` und `userPlaybackMetadata` mit jeweils nichtleeren Feldern `entitlementType` und `playbackResolution` sowie `videoMaterialType` beobachtet. Der strukturelle Bericht enthält keine Werte dieser Identifikatoren, Berechtigungsarten oder Qualitätsangaben. Die gemessenen Feldnamen entsprechen der archivierten Detailstruktur von ScriptGod. Die drei zusätzlichen, nicht aufgelösten playback-/entitlement-bezogenen Feldvorkommen werden nicht als neue, bestimmte Protokollparameter interpretiert.

Die Felder `playbackExperienceMetadata`, `playbackEnvelope` und `sessionHandoffToken` wurden bei diesem abgeschlossenen Strukturtest nicht beobachtet. Damit ist der Webplayer-Kontext aus dem Kodi-Entwicklungsbranch nicht in dieser Detailantwort nachgewiesen. Das ist eine Aussage über diese konkrete Anfrage und deren Antwort, nicht über sämtliche Amazon-Endpunkte oder die generelle Möglichkeit eines autorisierten FairPlay-Zugangs. Die separate Mac-Registrierung bleibt von der physischen tvOS-Registrierung zu unterscheiden.

Eine Wiedergabeaktion ist kein Nachweis einer erfolgreichen DRM-Lizenzfreigabe. Der Bericht etabliert weder einen Zusammenhang zwischen `playbackId` und `playbackEnvelope` noch einen unterstützten Lizenzvertrag. Es werden keine Download-Aktionen verfolgt, keine Lizenzparameter abgeleitet und keine Änderungen am Player vorgenommen. Die bisher bestätigten nativen Funktionen bleiben erhalten.

## Bedeutung der Angebots- und Nutzungsmetadaten

Der Vergleich der veröffentlichten ScriptGod-Film- und Staffeldetailantworten (ein Film und sieben Episoden, Referenzstand `01d93d5`) ergab acht Wiedergabeaktionen. In allen acht entspricht `playbackId` genau `userPlaybackMetadata.offerAsin`; sie unterscheidet sich sowohl von der Eltern-`titleId` als auch von `videoSourceId`. Die beobachteten Katalog-IDs besitzen GTI-Form, die Angebots-IDs ASIN-Form. Das ist ein Befund zu diesen Beispielen und kein allgemeiner Lizenzvertrag. ScriptGod verwendet beim normalen Filmstart weiterhin die ursprüngliche Katalog-ASIN. Kodi verwendet eine Web-`playbackID` bei der Auswahl von Live-Events bzw. Wiederholungen, nicht als Ersatz für den Webplayer-Envelope.

Alle acht Aktionen der archivierten Antworten nennen `consumptionType=STREAM`, `videoQuality=SD`, `playbackResolution=RES_576P` und `consumable=true`. Die Berechtigungsarten umfassen `PRIME_SUBSCRIPTION` und `FREE`. Kodis [getAsins](https://github.com/Sandmann79/xbmc/blob/591d265c0f49ab5d14404e5e5687e37e8d1f30b1/plugin.video.amazon-test/resources/lib/android_api.py#L571-L601) verwendet die Qualitätsangabe für sein HD-Flag und übernimmt `consumable` als `isPrime`. Diese Zusammenfassung ist für eine Bibliothek, die Käufe, Leihen, kostenlose und abonnementgebundene Titel unterscheiden soll, nicht hinreichend. Nutzbarkeit, Berechtigungsart und Zugehörigkeit zur Kundenbibliothek bleiben getrennte Beobachtungen. Die genaue Verwendung von `videoSourceId` ist anhand der untersuchten Pfade nicht belegt.

Die vorhandene Detaildiagnose erhält ein begrenztes `library_action_metadata`-Objekt für den bestätigten Titel. Nur die direkt gelieferten Wiedergabeaktionen werden kategorisiert. Bekannte gewöhnliche Kategorien, Boolean-Nutzbarkeit, Präsenz- und Gleichheitsbeobachtungen sowie die Präsenz von Leihmetadaten werden ausgegeben. Die Kategorienliste ist eine begrenzte Darstellungs-Auswahl, keine vollständige Spezifikation der Amazon-Enums. Unbekannte Kategorien bleiben unklassifiziert. Weder Identifikatorwerte noch Zeitstempel werden ausgegeben, und keine Identifikatorbeziehung wird für weitere Anfragen verwendet. Der Request, die App und ihre Berechtigungsbehandlung bleiben unverändert. Ein weiterer Gerätebericht ist für den Nachweis der konkreten Metadaten des Kundentitels erforderlich.

Quellen: [Detail-Film](https://github.com/ScriptGod1337/amazon-vod-fireos/blob/01d93d5d63a8795814a77299890abb601b7c131a/dev/analysis/detail-atf-v3-movie.json), [Detail-Staffel](https://github.com/ScriptGod1337/amazon-vod-fireos/blob/01d93d5d63a8795814a77299890abb601b7c131a/dev/analysis/detail-atf-v3-season.json), [API-Analyse](https://github.com/ScriptGod1337/amazon-vod-fireos/blob/01d93d5d63a8795814a77299890abb601b7c131a/dev/analysis/detail-page-api.md).

## Gemessene Angebots- und Berechtigungsmetadaten

Der Nutzer lieferte am 03.12.2026 den erweiterten Bericht `prime-title-detail-extended.json` für **From Dusk Till Dawn [dt./OV]**. Die separate Mac-Gerätesitzung erhielt beim ersten Detailabruf HTTP 200; die Titelidentität war bestätigt, der Struktur- und Aktionsscan vollständig.

Die einzige Wiedergabeaktion ist `Feature`. Ihre beobachteten Werte:

| Feld | Wert |
| --- | --- |
| entitlementType | PURCHASE |
| consumptionType | STREAM |
| consumable | true |
| videoQuality | SD |
| playbackResolution | RES_576P |

`playbackId`, `offerAsin` und `videoSourceId` sind vorhanden. `playbackId` entspricht `offerAsin`, unterscheidet sich aber von `titleId` und `videoSourceId`. Dies bestätigt die zuvor in den acht ScriptGod-Beispielen beobachtete Beziehung auch für diesen konkreten Kauftitel. `windowStart` ist vorhanden; `windowEnd`, `isRentalClockStarted`, `rentalTermHoursToPlayback` und `rentalTermHoursToStart` sind null. Daraus wird keine unbegrenzte zukünftige Verfügbarkeit abgeleitet.

Im Unterschied zu den publizierten Beispielen mit PRIME_SUBSCRIPTION und FREE ist hier PURCHASE direkt beobachtet. Kundenbibliothekszugehörigkeit, Berechtigungsart und die gemeldete Nutzbarkeit sind getrennte Eigenschaften. SD/RES_576P bezeichnet die Metadaten der angebotenen Aktion und belegt weder die tatsächliche Streamqualität noch eine endgültige Qualitätsgrenze des Apple TV.

Keine weiteren nicht zugeordneten Wiedergabe-/Berechtigungsfeldvorkommen im erweiterten Scan. Playback-Envelope und Session-Handoff bleiben in dieser Antwort unbeobachtet. Die explizite Kaufberechtigung ist ein Katalog-/Berechtigungsbefund und ersetzt keine erfolgreiche DRM-Lizenzfreigabe. Die App, Anfragen und Zugriffskontrollen bleiben unverändert.

## Qualitätsmetadaten: Master-Manifest statt Detailanzeige

Der gemessene Detailabruf meldete SD/RES_576P, während die bisherige HLS-Ressourcenabfrage HD anfordert. In der archivierten Filmantwort von ScriptGod stehen zugleich `badges.uhd=true`, `badges.hdr=true` und `userPlaybackMetadata.videoQuality=SD` / `playbackResolution=RES_576P`. Die Detailangabe belegt deshalb keine tatsächliche Begrenzung aller angebotenen Video-Varianten. Die genaue Ursache ist noch nicht geklärt.

Der bestehende Python-Helfer zählte bislang die gewöhnlichen Varianten der Master-Playlist, berichtete jedoch nur die Qualitätsattribute der ersten. Der neue Modus `--master-only` wiederholt denselben HLS-Ressourcenabruf und liest ausschließlich die ausgewählte Root-Playlist. Er führt pro gewöhnlicher Variante die vorhandenen und syntaktisch gültigen numerischen Angaben zu Auflösung, Peak-Bandbreite, durchschnittlicher Bandbreite und Bildrate auf. Die HLS-Bandbreite bezeichnet die beworbene aggregierte Variant-Bandbreite und keine gemessene Videobitrate. I-Frame-only-Varianten werden nicht mitgezählt. Die Liste ist auf 256 Einträge begrenzt; das Limit wird explizit angezeigt. Keine Variante, kein Audio-Track, kein Segment und keine Schlüsseladresse werden verfolgt. Der Test ändert weder Profil noch DRM- oder Lizenzanforderungen. Eine angebotene Variante ist kein Nachweis erfolgreicher Wiedergabe. Die App bleibt unverändert.

## Gemessene HLS-Qualitätsvarianten

Der Nutzer lieferte am 03.12.2026 `prime-hls-quality-report.json` für **From Dusk Till Dawn [dt./OV]**. Die separate Mac-Gerätesitzung erhielt beim bisherigen HLS-Ressourcenprofil `apple_hls_experiment` HTTP 200; die ausgewählte Master-Playlist war ebenfalls HTTP 200, gültig und vollständig mit zehn gewöhnlichen Varianten erfasst.

| Auflösung | Varianten | Peak-Bandbreite (bit/s) | Durchschnittliche Bandbreite (bit/s) |
| --- | ---: | --- | --- |
| 512 × 288 | 4 | 283000, 361000, 393000, 789000 | 195000, 245000, 277000, 528000 |
| 720 × 405 | 3 | 1006000, 2160000, 3217000 | 674000, 1431000, 2096000 |
| 1280 × 720 | 2 | 3884000, 5904000 | 2644000, 4171000 |
| 1920 × 1080 | 1 | 13434000 | 10039000 |

Alle zehn Varianten geben 23,976 fps an. Die Bandbreiten sind aggregierte Manifestangaben, keine gemessenen reinen Videobitraten. Das Master-Manifest enthält weiterhin EXT-X-SESSION-KEY, SAMPLE-AES und die Apple-FairPlay-KEYFORMAT-Angabe. Keine Varianten-Playlist und kein Segment wurde geladen.

Der vorherige Detailbefund SD/RES_576P ist keine Obergrenze der durch diesen Ressourcenrequest angebotenen Varianten. Das Master-Manifest enthält Full HD; die tatsächliche Abspielbarkeit, Lizenzfreigabe und erreichbare Wiedergabequalität sind damit jedoch nicht bestätigt. Die Ursache der unterschiedlichen Angaben ist weiterhin offen. Es wird keine Änderung des Qualitäts- oder Geräteprofils vorgenommen. Die App bleibt unverändert.

## Vergleich der dokumentierten Wiedergabesitzung

Der Nutzer möchte zunächst die dokumentierten Verfahren von ScriptGod und Sandmann weiter untersuchen. Der Quellvergleich bestätigt, dass ScriptGod im [StreamReporter](https://github.com/ScriptGod1337/amazon-vod-fireos/blob/01d93d5d63a8795814a77299890abb601b7c131a/app/src/main/java/com/scriptgod/fireos/avod/player/StreamReporter.kt#L27) eine lokale Wiedergabe-UUID erzeugt und sie im [Ressourcenrequest](https://github.com/ScriptGod1337/amazon-vod-fireos/blob/01d93d5d63a8795814a77299890abb601b7c131a/app/src/main/java/com/scriptgod/fireos/avod/api/AmazonApiService.kt#L978-L981) zur Korrelation verwendet. Sandmanns neuer Zweig unterscheidet davon den Webplayer-Envelope und den serverseitigen Sitzungsübergang. Keine dieser Quellen belegt, dass eine lokale UUID einen FairPlay-Lizenzvertrag oder einen serverseitigen Handoff ersetzen kann.

Der optionale Metadatenvergleich verwendet den bereits bestätigten Zertifikat-Ressourcenabruf als Kontrolle und wiederholt ihn nur bei erfolgreicher Kontrolle mit der in ScriptGod dokumentierten Korrelationsangabe. Keine anderen Requestfelder, Profile oder Ressourcen werden geändert. Es werden ausschließlich bereits bekannte Session-Feldpfade und die Verfügbarkeit der Basisressourcen verglichen; keine Sitzungswerte ausgegeben, keine Lizenzanfrage und keine Medienabfrage vorgenommen. Eine ausbleibende Änderung beweist nicht, dass die Korrelationsangabe grundsätzlich ignoriert wird; sie begrenzt nur den Befund dieser Untersuchung. Ein autorisierter Lizenzvertrag bleibt separat nachzuweisen. Die App bleibt unverändert.

### Abschlussprüfung auf Basis von `5a182e2`

Für den Watch-Session-Vergleich liegt kein belegter Live-Bericht vor. Der Mac-Helfer verwendet das SHIELD-Referenzprofil. Eine Amazon-Freigabe dieses Profils für die eigene App ist unbelegt. Der Vergleich wurde in dieser Prüfung ausschließlich mit synthetischen Antworten ausgeführt. Vor dem Fix meldete er bei einem neuen Handoff-Feld einen Treffer, obwohl zwischen Kontrolle und erfolgreichem Kandidaten der Zugangstoken erneuert worden war. Dieser Fall liefert jetzt ausdrücklich ein nicht auswertbares Ergebnis. Die Fixture für eine erfolgreiche Kontrolle mit genau einem geänderten Requestfeld bleibt der Positivfall.

Der native Geräteclient kann HLS, Zertifikat und SPC diagnostizieren. Der bestehende Adapter `AmazonPlaybackContextProvider` erwartet für Hauptfilme einen autorisierten Lieferanten für Titel, Markt, Profil, Berechtigung, Ressourcen und zugehörigen Lizenztransport. Er verlangt eine passende Auswahl, Hauptfilmmaterial, eine zulässige Berechtigung, gültige Ressourcen und passende Schlüsselkennungen. Die Herkunft der gelieferten Werte und die Zusammengehörigkeit mit dem Transport muss der Lieferant belegen. Das integrierte Dienstmodell und die titelspezifischen Sitzungen prüfen die Gültigkeit vor und nach asynchroner Arbeit. Der Adapter weist jetzt auch nicht erfolgreiche HTTP-Antworten und leere Lizenzantworten vor der Übergabe an AVFoundation ab. Der gemeinsame Player und sein Schlüsselhandler wurden für diese Korrektur nicht verändert.

| Priorität und Hypothese | Kontrolle | Einzelne Variation | Erwartetes Signal | Abbruchkriterium |
| --- | --- | --- | --- | --- |
| 1. Amazon bietet einen freigegebenen FairPlay-Vertrag für die eigene tvOS-Clientidentität | Amazon stellt für denselben Client und Lizenzdienst einen freigegebenen FairPlay-Referenztitel bereit. Der Schlüssel wird angenommen. | Nur den Titel wechseln, zunächst auf **From Dusk Till Dawn [dt./OV]**, jeweils mit neuem titelgebundenem Kontext. | Amazon liefert eine zum SPC gehörende CKC. Auf dem physischen Apple TV folgen Schlüsselannahme, fortlaufende Zeit, bewegtes Bild und hörbarer Ton. | Fehlende Clientfreigabe, fehlender offizieller Lizenzvertrag, Lizenzablehnung oder fehlender Ausgabeschutz. Kein weiterer Test mit einem anderen Geräteprofil. |
| 2. Die lokale Watch-ID verändert sichtbare Sitzungsmetadaten | Der bestehende Ressourcenabruf für denselben Kauftitel liefert HTTP 200, HLS und das direkte Zertifikatsfeld. Zugriff und Clientprofil müssen freigegeben sein. | Nur `userWatchSessionId` ergänzen. | Änderung bekannter Sitzungspfade oder der Präsenz eines nicht leeren Handoff-Felds. | Unbestätigte Kontrollressourcen, veränderte Anmeldegrundlage oder unvollständiges Schema. Bei vergleichbaren Antworten ohne Änderung ist dieser Versuch abgeschlossen. |
| 3. Gemischte oder verspätete Kontexte können einen Titelwechsel stören | Synthetische Ressource und Lizenztransport stammen aus derselben Fixture-Sitzung. | Je Fixture entweder den Transport austauschen oder während einer ausstehenden Antwort genau einmal den Titel wechseln. | Der Testtransport lehnt den fremden Sitzungskontext ab. Der Player übernimmt keine verspätete Antwort. | Jede Übernahme unter falschem Titel oder nach Sitzungsende blockiert die Geräteabnahme. |
| 4. Ein Lizenzfehler wird fälschlich als CKC-Fehler sichtbar | Synthetische HTTP-200-Antwort mit nicht leerem Marker erreicht die Adaptergrenze. | Status auf 401, 403 oder 500 ändern. Separater Fall mit unverändertem HTTP 200 und leerem Körper. | Der Adapter meldet den Lizenzfehler vor der Übergabe an AVFoundation. | Eine abgelehnte oder leere Antwort erreicht die Schlüsselverarbeitung. |

Für die Geräteabnahme muss der erste Hauptfilm alle Signale aus Zeile 1 liefern. Anschließend wird **Dolores** in derselben autorisierten App-Anmeldung mit frischem Titelkontext gestartet. Der Titel ist die einzige fachliche Variation. Erfolg erfordert erneut Schlüsselannahme, Zeitfortschritt, Bild und Ton. Es werden ausschließlich Stufe, Status und Ergebnis protokolliert.

Der ältere Safari-gestützte Lauf von **Die purpurnen Flüsse** belegt Bild und Ton am Apple TV für den damaligen Kontext. Der frühere Mac-Befund zum Ausgabeschutz gehört zu einer anderen Wiedergabekette. Die Ablaufzeit der Ressource wird beim Erstellen des Kontexts geprüft. Die Regeln für spätere Lizenzanfragen und Schlüsselerneuerungen muss der zugelassene Dienstlieferant vorgeben. Die Fixtures prüfen den Umgang mit abgelaufenen Kontexten und verspäteten Antworten, ohne eine serverseitige Ablaufregel zu unterstellen.

**Lokale Ergebnisse.** 71 Python-Tests, 121 reguläre Swift-Prüfungen, 14 separate Swift-Vertragstests und vier tvOS-UI-Tests bestanden. Der unsignierte tvOS-Gerätebuild kompiliert mit Xcode 27.2. Beide neuen Regressionstests schlugen vor der jeweiligen Korrektur fehl. Die UI-Tests decken den nativen Anmeldeeinstieg, Fokusrückkehr sowie Detailaktionen und Sprachwahl mit Testdaten ab. Der abschließende Stand enthält weder eine neue Amazon-Live-Anfrage noch eine neue Geräteinstallation.

Apple dokumentiert SPC-Erzeugung und CKC-Übergabe über `AVContentKeySession` und `AVContentKeyRequest`. Das Server-SDK enthält Testmaterial und Entwicklungsschlüssel für den eigenen KSM. Produktionsberechtigungen richten sich an berechtigte Inhaltsanbieter. Für Amazon-Material ist die entscheidende Auskunft von Prime Video, ob eine eigene tvOS-Clientidentität für DE-Käufe unterstützt wird und unter welchen Bedingungen der Anbieter titelgebundenen Kontext, Zertifikat, Inhaltskennung, Lizenztransport und Erneuerung freigibt. Amazons öffentlich beschriebene Gerätepartnerschaften belegen, dass es einen Zertifizierungsprozess für Partnergeräte gibt. Die Zulassung dieser App bleibt offen. [Apple FairPlay Streaming](https://developer.apple.com/streaming/fps/) · [Apples CKC-Übergabe](https://developer.apple.com/documentation/avfoundation/avcontentkeyrequest/processcontentkeyresponse(_:)) · [Amazon Prime Video Device Partnerships](https://www.amazon.jobs/en-gb/jobs/10511464/software-development-manager-device-partnerships-prime-video)

## Nachtrag zum Watch-Session-Vergleich und zum Gerätetest

Der inzwischen aufgefundene Live-Bericht vom 03.12.2026 um 07:08 MEZ schließt den oben offenen Watch-Session-Vergleich für den untersuchten Kauftitel ab. Kontrolle und Variation ergaben jeweils HTTP 200 beim ersten Versuch und dieselben bekannten Sitzungsfelder. Der getrennte Axinom-Gerätetest bestätigt geschützte Wiedergabe über die Bibliotheksnavigation für zwei aufeinanderfolgende Titel. [Messwerte und Geräteprüfung](2026-12-03-integrated-library-playback.md)

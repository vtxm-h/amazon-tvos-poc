# Zertifikatsressource am bestehenden Geräte-Endpunkt (begrenzter Versuch)

Stand: 03.12.2026. Branch: `feature/native-device-library`.

Die echte HLS-Diagnose für **From Dusk Till Dawn [dt./OV]** belegt einen geschützten Hauptfilm mit `SAMPLE-AES`, `com.apple.streamingkeydelivery`, `skd://` sowie `playbackUrls.urlSets[defaultUrlSetId].urls.manifest.fairplayKeyIds`. Eine gesonderte `fairPlayApplicationCertificate`-Ressource und die Wiedergabe-Lizenzantwort waren im vorhandenen Geräte-Response nicht vorhanden.

Die archivierte Safari-VOD-Referenz belegt das Feld `fairPlayApplicationCertificate.result.encodedApplicationCertificate`, **aber an einem anderen Servicepfad**. Um die Übertragbarkeit gezielt zu messen, ergänzt dieser Patch ein einziges neues Requestprofil `apple_hls_certificate_experiment`:

- Bestehendes Profil: `deviceStreamingTechnologyOverride=HLS`, `deviceDrmOverride=FAIRPLAY`, `desiredResources=PlaybackUrls,SubtitleUrls,ForcedNarratives,TransitionTimecodes,TrickplayUrls`.
- Neuer, **nicht verifizierter** Versuch: dieselben Parameter, dieselbe registrierte Session, dieselbe Titel-ID, nur `,FairPlayApplicationCertificate` am Ende von `desiredResources`.
- Der bekannte Trailer-Request bleibt unverändert. Der Feature-Button `Apple-Wiedergabe prüfen` verwendet das neue Profil für genau einen Nutzeraufruf. Ein vorhandener HTTP-401-Refresh kann wie bisher denselben Request einmal wiederholen, keine Profile ausprobieren.
- Die Antwortanzeige unterscheidet `Zertifikat angefordert` von `FairPlay-Zertifikat vorhanden`, außerdem `Schlüsselkennungen`. Eine Fehlerantwort in `errorsByResource.FairPlayApplicationCertificate` wird als Servicefehler erkannt.
- Es wird kein SPC oder Lizenzrequest versendet. Kein Zertifikat, Credential, signierter Stream oder Lizenzschlüssel wird geloggt. Kein Wechsel der Client-Identität.

Dieser Schritt belegt die Annahme der Zertifikatsressource **noch nicht**. Die echten HTTP-/Ressourcen-Ergebnisse können auf dem bereits angemeldeten Apple TV mit einmal `Apple-Wiedergabe prüfen` gemessen werden. Auch bei erfolgreichem Zertifikatsabruf fehlt zunächst noch der passende, für die Gerätesitzung berechtigte FairPlay-Lizenztransport, dessen vollständige URL und Handshake in der Safari-Referenz sitzungsgebunden waren.

Die bisherigen synthetischen Testfälle der HLS-Quelle bleiben erhalten. Neu geprüft werden: einziger geänderter Parameter, Fehlerrückgabe ohne automatischen Profilwechsel, ausgewähltes Legacy-Manifest, geschützter Feature- und nicht geschützter Trailer-Zustand und bereinigte Konsolenausgabe.

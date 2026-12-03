# Legacy-FairPlay-IDs aus dem echten Amazon-HLS-Abruf

Stand: 03.12.2026. Ausgangsbasis `4bd7e433`, Branch `feature/native-device-library`.

Die Bereitstellung des Nutzers `prime-playback-report.json` belegt für **From Dusk Till Dawn [dt./OV]** einen Amazon-Feature- und Trailer-Ressourcenrequest (je HTTP 200). Die HLS-Master- und erste Medienplaylist antworteten für beide mit HTTP 200.

Beim **Feature** meldet die Masterplaylist `EXT-X-SESSION-KEY` und die Medienplaylist `EXT-X-KEY` mit `SAMPLE-AES`, `com.apple.streamingkeydelivery` und `skd://`. Die geprüfte Variantenplaylist umfasst 1622 Segmente und 6487.8145 Sekunden. Beim **Trailer** hat die geprüfte Variante 25 Segmente und 98.9738 Sekunden ohne gemeldete Schlüssel-Tags. Weitere Varianten wurden nicht untersucht.

Die echte Legacy-Antwort enthält im ausgewählten `playbackUrls.urlSets[defaultUrlSetId].urls.manifest` das Array `fairplayKeyIds` (Feature: 1 Element); die ältere Swift-Diagnose suchte ausschließlich im modernen `vodPlaybackUrls`-Pfad. Der Clientbericht wurde deshalb fälschlich als `Schlüsselkennungen: nein` dargestellt.

Die Korrektur nutzt den durch `defaultUrlSetId` ausgewählten Manifest-Eintrag, zieht keine Kennungen eines Fallback-CDN hinzu und erkennt nur `skd://`-Kennungen. Der vorhandene `AmazonPlaybackContextProvider` kann neben dem modernen Safari-VOD-Format nun auch das Legacy-Ressourcenlayout lesen, **verlangt für einen Playerkontext aber weiterhin ein gültiges FairPlay-Zertifikat und einen bestehenden, passenden Lizenztransport**. Das aktuelle Mac-JSON enthält weder das in der früheren Safari-Antwort beobachtete Zertifikatsobjekt noch einen Session-Handoff. Aus HTTP 200 + FairPlay-ID allein folgt deshalb noch keine funktionsfähige native Lizenz oder Abspielberechtigung.

Der Patch verändert weder Login noch Geräteidentität, DRM-Schlüsselhandler, Lizenzserver oder Medienrequests. Die neue Legacy-Parserprüfung benutzt ausschließlich synthetische Antworten und ein selbstsigniertes, nicht zum Abspielen verwendetes Testzertifikat.

Der nächste technisch konkrete Bedarf ist ein für diese Sitzung erreichbarer gültiger Zertifikats- und Lizenztransport, der zur ausgewählten Ressource gehört. Keine Lizenzadresse wird aus der früheren Safari-Sitzung geraten oder übernommen.

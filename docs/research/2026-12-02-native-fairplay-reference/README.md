# Wiedergefundene native FairPlay-Referenz

Stand: 02.12.2026. Herkunft ist die vom Nutzer hochgeladene Datei `prime-player-reference.zip`, erstellt aus dem früheren lokalen Versuch `prime-appletv-trial.hgPipz`. Die hier abgelegten fünf Quelldateien sind bytegleich mit ihren ZIP-Einträgen. Der Upload selbst und doppelte Build-Produkte werden nicht in dieses Referenzverzeichnis übernommen.

SHA-256 des ursprünglichen ZIP-Uploads:

```text
2899e754e957bc9981efb24ee843e119aff16c9f2466428da14c57b3f723a2d0
```

Die Prüfsummen der kopierten Quelldateien stehen in [SHA256SUMS](SHA256SUMS).

## Herkunft der Dateien

| ZIP-Eintrag | Archivierte Datei |
| --- | --- |
| `Mac/Player/PrimeBridge.swift` | [PrimeBridge.swift](sources/mac/PrimeBridge.swift) |
| `Mac/Player/TVRelaySession.swift` | [TVRelaySession.swift](sources/mac/TVRelaySession.swift) |
| `Mac/Playback Handoff Fixture/Playback Handoff Fixture Extension/Resources/prime-page.js` | [prime-page.js](sources/safari/prime-page.js) |
| `LibraryPOC/App/Playback/TVContextProvider.swift` | [TVContextProvider.swift](sources/tv/TVContextProvider.swift) |
| `TV/Player/FairPlayKeyHandler.swift` | [FairPlayKeyHandler.swift](sources/tv/FairPlayKeyHandler.swift) |

## Was damit belegt ist

Der Nutzer hatte für **Die purpurnen Flüsse** bewegtes Bild und hörbaren Ton in der eigenen Apple-TV-App bestätigt. Der damalige Lauf ist in [Prime Video auf Apple TV](../../Prime-Video-Apple-TV.md) dokumentiert. Das wiedergefundene Material erklärt den verwendeten Codepfad; seine Archivierung ist kein neuer Wiedergabetest.

`TVContextProvider` übernimmt das HLS-Manifest, das DER-Zertifikat und die Schlüsselkennungen aus dem lokalen Relay. Er prüft die vom Player angeforderte Kennung gegen die übergebene Schlüsselmenge und verwendet **`Data(identifier.utf8)` für die vollständige `skd://…`-Zeichenfolge**. `FairPlayKeyHandler` übergibt diese Bytes mit dem Zertifikat an `makeStreamingContentKeyRequestData`, `options: nil`. Die Kennung wird weder auf einen Teilwert reduziert noch in UTF-16 umgewandelt.

Die Safari-Komponente beobachtet den vom offiziellen Player erzeugten `POST /playback/prs/GetVodPlaybackResources`. Sie liest daraus `globalParameters.playbackEnvelope` sowie aus der Antwort `sessionization.sessionHandoffToken`, das ausgewählte HLS-Manifest, `fairplayKeyIds` und `fairPlayApplicationCertificate.result.encodedApplicationCertificate`. Den vollständigen Ressourcenrequest erzeugt sie nicht selbst und bewahrt ihn auch nicht als wiederverwendbare Vorlage auf.

Für die Lizenz wird die vollständige beobachtete URL unter `/playback/drm-vod/GetFairPlayLicense`, einschließlich ihrer Query, übernommen. Ressourcenantwort und ursprünglicher Lizenzaufruf werden über Titel-ID, Envelope und Handoff zugeordnet. Der Apple TV erzeugt einen eigenen SPC. Safari sendet anschließend mit seiner bestehenden Cookie-Sitzung (`credentials: "include"`) diesen Body an genau die zugeordnete Lizenz-URL:

```json
{
  "playbackEnvelope": "<aus dem passenden Ressourcenrequest>",
  "sessionHandoffToken": "<aus dessen Antwort>",
  "licenseChallenge": "<Base64 des nativen SPC>"
}
```

Die Antwort wird aus `fairPlayLicense.license` gelesen, Base64-dekodiert und als CKC an die native Key-Session gegeben. Der gezeigte Pfad verwendet denselben zugeordneten Handoff nach dem beobachteten ursprünglichen Lizenzaufruf; eine allgemeine Pflicht, dafür erst einen zweiten Ressourcenkontext anzufordern, lässt sich daraus nicht ableiten.

## Grenzen der Übertragung

- Die damalige Implementierung ist ein Einzeltitelversuch mit festem Titel und Laufzeitfenster. Sie ist hier **Referenzmaterial**, kein Bestandteil des aktuellen App-Targets.
- Die 145 Sekunden im Mac-Helfer und 105 Sekunden im JavaScript sind lokale Testfristen. Sie belegen keine Amazon-seitige Gültigkeitsdauer.
- Ein vollständiger selbst konstruierter Apple-Ressourcenrequest fehlt in diesen Dateien. Ebenso belegen sie nicht, dass die damaligen Cookie-Aufrufe unverändert mit dem heutigen Geräte-Bearer funktionieren.
- Die Quellprüfung fand in den fünf kopierten Dateien keine eingebetteten Zugangsdaten, Sitzungswerte, privaten Schlüssel oder tatsächlichen Lizenzdaten. Die enthaltene ASIN ist die öffentliche Titelkennung des damaligen Versuchs. Sitzungsdateien, Kopplungsgeheimnisse und Signiermaterial sind nicht Teil dieses Archivs.

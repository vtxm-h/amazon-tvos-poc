# Native HLS-Antwort und nächster DRM-Metadatenvergleich

Stand: 02.12.2026.

## Beobachtung auf dem Apple TV

Der Nutzer lieferte ein Foto der Detailseite von **From Dusk Till Dawn [dt./OV]** nach **Apple-Wiedergabe prüfen**. Die Anzeige nennt:

| Feld | Beobachtung |
| --- | --- |
| Material | Film / Feature |
| HTTP | 200 |
| Format | HLS |
| FairPlay-Zertifikat | nein |
| Schlüsselkennungen | nein |
| Sitzungshandoff | nein |

Der vorherige Xcode-Screenshot zeigte Quellstand `19916dc`, erfolgreiche Token-Erneuerung, Startup und Bibliotheksantworten. Der dazugehörige ausführbare HLS-Versuch stammt aus `36d40ac` und verwendet die bestehende native Gerätesitzung. [Implementierung und CI](2026-12-02-native-hls-request.md)

**Der konkrete Ressourcenrequest mit `deviceStreamingTechnologyOverride=HLS` und `deviceDrmOverride=FAIRPLAY` erhielt somit HTTP 200 und eine als HLS erkannte URL.** Die App ermittelt dieses Format aus der Dateiendung `.m3u8`; der Nutzerlauf enthält noch keinen Playlist-, Lizenz- oder Videosegmentabruf. Er beweist weder, dass Amazon den DRM-Override berücksichtigt, noch dass die URL bereits einen vollständig abspielbaren FairPlay-Kontext liefert. Ein Trailerergebnis wurde mit diesem Foto nicht übermittelt.

Die drei negativen Anzeigen betreffen ausschließlich die bis dahin geprüften modernen Feldpfade:

```text
fairPlayApplicationCertificate.result.encodedApplicationCertificate
vodPlaybackUrls.result.playbackUrls.urlSets[].fairplayKeyIds
sessionization.sessionHandoffToken
```

Der aktuelle Request benennt kein separates Zertifikat in `desiredResources`. Nichtfund an diesen drei Stellen ist daher kein allgemeiner Nachweis fehlender Legacy-Felder oder einer Amazon-seitigen Ablehnung. Der nächste konkrete Schritt ist die Untersuchung der gelieferten Antwortstruktur und der HLS-Schlüsselsignalisierung.

## Diagnose mit der vorhandenen Mac-Sitzung

[prime_playback_inspect.py](../../Tools/PrimeDeviceLogin/prime_playback_inspect.py) verwendet den bestehenden Python-Gerätelogin und dessen lokale Registrierung. **Diese Registrierung ist von der im Schlüsselbund des Apple TV gespeicherten Sitzung getrennt.** Der Bericht benennt deshalb ausdrücklich `existing_mac_device_registration` als Quelle.

Der Helfer wählt den exakten Titel aus der vorhandenen lokalen Bibliotheksdatei. Mehrere verschiedene IDs zum gleichen Titel werden nicht stillschweigend aufgelöst. Nur wenn der Export fehlt oder den Titel nicht enthält, dient ein erneuter Bibliothekslauf als Rückfall. Die Anfrage verwendet dieselben HLS-/FairPlay-Overridewerte und dieselbe Ressourcenliste wie die Swift-Probe. Ein neuer Login oder eine neue Geräteregistrierung ist kein Bestandteil dieses Befehls; eine nötige Erneuerung der vorhandenen Sitzung bleibt erhalten.

Für Film und Trailer wird jeweils aufgenommen:

- HTTP-Status und Struktur der JSON-Antwort: Feldpfade, Typen, Arraygrößen und Stringlängen;
- alle innerhalb der begrenzten Aufnahme erkannten unterschiedlichen Arraystrukturen;
- die ausgewählte Manifestquelle ohne deren private URL;
- Metadaten der Masterplaylist und höchstens einer Variantenplaylist;
- `EXT-X-KEY` / `EXT-X-SESSION-KEY`, bekannte Methoden und Schlüsselformate, URI-Schema, Dauer und Segmentanzahl.

Eine separate HTTPS-Verbindung liest die Playlists ohne Amazon-Bearer oder Login-Cookies. Der Helfer lädt weder Mediensegmente noch Schlüssel-URIs und sendet keine Lizenzanfrage. Private Stringwerte, Streamadressen, Zertifikatsbytes, Tokens und Schlüsselkennungen werden nicht in den teilbaren Bericht übernommen. Größen- oder Tiefenbegrenzungen werden im Bericht sichtbar gemacht.

Das FairPlay-Signal `KEYFORMAT="com.apple.streamingkeydelivery"` mit einer `skd://`-URI ist in Apples [TN2454](https://developer.apple.com/library/archive/technotes/tn2454/_index.html) beschrieben. Die Rollen von Schlüssel-Tags in Master- und Medienplaylists beschreibt [RFC 8216, Abschnitte 4.3.2.4 und 4.3.4.5](https://www.rfc-editor.org/rfc/rfc8216.html). Die Diagnose liest diese Tags unverändert. Ein fehlender Schlüssel-Tag im Master allein wird nicht als ungeschützter Film ausgelegt.

## Ausführen

Die beiden Python-Dateien werden aus dem aktuellen Repositorystand in ein temporäres Hilfsverzeichnis gelesen. Der vorhandene Xcode-Checkout wird nicht verändert:

```bash
cd "$HOME/Main/Projekte/Standards/Build/codex/amazon-tvos-native-device-library" &&
git fetch origin feature/native-device-library &&
prime_probe_dir="$(mktemp -d /tmp/prime-playback.XXXXXX)" &&
git show FETCH_HEAD:Tools/PrimeDeviceLogin/prime_device_login.py > "$prime_probe_dir/prime_device_login.py" &&
git show FETCH_HEAD:Tools/PrimeDeviceLogin/prime_playback_inspect.py > "$prime_probe_dir/prime_playback_inspect.py" &&
python3 "$prime_probe_dir/prime_playback_inspect.py" \
  --title "From Dusk Till Dawn [dt./OV]" --material both \
  --output "$HOME/Downloads/prime-playback-report.json" &&
open -R "$HOME/Downloads/prime-playback-report.json"
```

Der letzte Befehl zeigt den neu geschriebenen Bericht im Finder. Ein erfolgreicher Diagnoseabschluss bedeutet, dass der Bericht erzeugt wurde; HTTP-Fehler und nicht erkannte Playlistformen stehen als solche im Bericht und gelten nicht als erfolgreiche Wiedergabe.

## Validierung

Alle **47 Python-Prüfungen** bestanden: 35 bestehende Login-/Bibliotheksprüfungen sowie zwölf neue Fälle für exakte Editionsauswahl, Requestgleichheit, unterschiedliche Antwortformate, bereinigte Schemaaufnahme, HLS-Attribute, höchstens Master plus erste Variante, CDN-Redirects ohne Kontoheader und den Bericht nach HTTP 400. Ausgeführt wurde:

```bash
python3 -m unittest discover -s Tools/PrimeDeviceLogin -p 'test_*.py' -v
```

Ein echter Mac-Lauf dieses Helfers wurde hier noch nicht ausgeführt. Die App und ihr letzter erfolgreicher Build werden durch diesen Diagnosehelfer nicht geändert.

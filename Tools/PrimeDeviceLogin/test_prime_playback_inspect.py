"""Offline resource/schema/HLS checks. No request reaches Amazon or a CDN."""
import contextlib
import io
import json
import tempfile
import time
import unittest
from pathlib import Path
from unittest.mock import patch
from urllib.error import HTTPError
from urllib.parse import parse_qs, urlsplit

import prime_device_login as login
import prime_playback_inspect as probe


TITLE = "From Dusk Till Dawn [dt./OV]"
CATALOG_ID = "fixture+catalog/id=="
MASTER_URL = "https://fixture.cloudfront.net/video/master.m3u8?signature=private-master"
VARIANT_URL = "https://fixture.cloudfront.net/video/variant,name.m3u8?signature=private-variant"
KEY_URI = "skd://private-key,opaque-iv"


def session():
    return login.DeviceSession(
        "private-access-token", "private-refresh-token", "c" * 32,
        3600, int(time.time()) + 3600, signin_domain="amazon.de",
        marketplace=login.MARKETPLACE_DE,
    )


def item(identifier=CATALOG_ID, title=TITLE, kind="MOVIE"):
    return login.library_item({"catalogId": identifier, "title": title, "contentType": kind})


def library(*items):
    return {"marketplace": login.MARKETPLACE_DE, "items": list(items)}


def resource_body(url=MASTER_URL):
    return {"playbackUrls": {"defaultUrlSetId": "private-default-set-id", "urlSets": {
        "private-default-set-id": {"urls": {"manifest": {"url": url}}},
    }}}


class ScriptedAPI:
    def __init__(self, responses):
        self.responses = list(responses)
        self.requests = []

    def request(self, stage, method, url, headers=None, data=None):
        self.requests.append((stage, method, url, dict(headers or {}), data))
        if not self.responses:
            raise AssertionError("Unexpected API request, including a license request")
        status, body = self.responses.pop(0)
        if isinstance(body, (dict, list)):
            body = json.dumps(body).encode()
        elif isinstance(body, str):
            body = body.encode()
        return login.Response(status, {"Content-Type": "application/json"}, body, url)


class ScriptedMedia:
    def __init__(self, responses):
        self.responses = dict(responses)
        self.requests = []

    def get(self, url):
        self.requests.append(url)
        if url not in self.responses:
            raise AssertionError("Unexpected media, key or segment request")
        status, body = self.responses[url]
        if isinstance(body, str):
            body = body.encode()
        return login.Response(status, {"Content-Type": "application/vnd.apple.mpegurl"}, body, url)


class OpenResponse(io.BytesIO):
    def __init__(self, code, body, url, headers=None):
        super().__init__(body)
        self.code = self.status = code
        self.url = url
        self.headers = headers or {}

    def geturl(self):
        return self.url


class ScriptedOpener:
    def __init__(self, responses):
        self.responses = list(responses)
        self.requests = []

    def open(self, request, timeout=None):
        self.requests.append(request)
        if not self.responses:
            raise AssertionError("Unexpected redirected media request")
        status, headers, body = self.responses.pop(0)
        if isinstance(body, str):
            body = body.encode()
        if status >= 300:
            raise HTTPError(request.full_url, status, "synthetic status", headers, io.BytesIO(body))
        return OpenResponse(status, body, request.full_url, headers)


class PrimePlaybackInspectChecks(unittest.TestCase):
    def test_exact_title_selects_the_edition_and_deduplicates_same_identifier(self):
        selected = item()
        document = library(item("other", "From Dusk Till Dawn"), selected, dict(selected))
        self.assertEqual(probe.select_title(document, TITLE)["id"], CATALOG_ID)
        self.assertEqual(probe.select_title(document, "  From   Dusk Till Dawn [dt./OV]  ")["id"], CATALOG_ID)
        for missing in ("Dusk Till Dawn", TITLE.lower(), TITLE + " Uncut"):
            with self.subTest(title=missing), self.assertRaises(login.FlowError) as raised:
                probe.select_title(document, missing)
            self.assertEqual(raised.exception.reason, "title_not_found")

    def test_identical_titles_with_distinct_identifiers_are_ambiguous(self):
        with self.assertRaises(login.FlowError) as raised:
            probe.select_title(library(item(), item("fixture-other-edition")), TITLE)
        self.assertEqual(raised.exception.stage, "playback_selection")
        self.assertEqual(raised.exception.reason, "ambiguous_title")

    def test_resource_request_matches_current_swift_profile_and_registered_identity(self):
        active = session()
        expected = {
            "asin": CATALOG_ID, "deviceTypeID": login.DEVICE_TYPE,
            "firmware": "1", "deviceID": active.device_id, "marketplaceID": login.MARKETPLACE_DE,
            "format": "json", "version": "2", "gascEnabled": "true",
            "resourceUsage": "ImmediateConsumption", "consumptionType": "Streaming",
            "deviceDrmOverride": "FAIRPLAY", "deviceStreamingTechnologyOverride": "HLS",
            "deviceProtocolOverride": "Https", "deviceBitrateAdaptationsOverride": "CVBR,CBR",
            "audioTrackId": "all", "languageFeature": "MLFv2",
            "desiredResources": "PlaybackUrls,SubtitleUrls,ForcedNarratives,TransitionTimecodes,TrickplayUrls",
            "supportedDRMKeyScheme": "DUAL_KEY", "deviceVideoCodecOverride": "H264",
            "deviceHdrFormatsOverride": "None", "deviceVideoQualityOverride": "HD",
        }
        for material in ("Feature", "Trailer"):
            with self.subTest(material=material):
                url, headers, body = probe.build_resource_request(active, item(), material)
                parsed = urlsplit(url)
                self.assertEqual((parsed.scheme, parsed.hostname, parsed.path),
                                 ("https", "atv-ps-eu.amazon.de", "/cdp/catalog/GetPlaybackResources"))
                query = parse_qs(parsed.query, keep_blank_values=True)
                self.assertEqual(query, {key: [value] for key, value in
                                        dict(expected, videoMaterialType=material).items()})
                normalized = {key.lower(): value for key, value in headers.items()}
                self.assertEqual(normalized["authorization"], "Bearer " + active.access_token)
                self.assertEqual(normalized["content-type"], "application/x-www-form-urlencoded")
                self.assertEqual(body, b"")
                self.assertNotIn("cookie", normalized)
                self.assertNotIn(active.refresh_token, url + str(headers))
                self.assertNotIn("License", query["desiredResources"][0])

    def test_watch_session_comparison_changes_only_documented_correlation_parameter(self):
        active = session()
        baseline = resource_body()
        baseline["fairPlayApplicationCertificate"] = {
            "encodedApplicationCertificate": "fixture-private-certificate"
        }
        candidate = dict(baseline)
        candidate["sessionization"] = {"sessionHandoffToken": "fixture-private-handoff"}
        api = ScriptedAPI([(200, baseline), (200, candidate)])
        with tempfile.TemporaryDirectory() as folder:
            reports, comparison = probe.inspect_watch_session_comparison(
                api, active, Path(folder) / "session.json", item())
        self.assertEqual(len(api.requests), 2)
        a = parse_qs(urlsplit(api.requests[0][2]).query)
        b = parse_qs(urlsplit(api.requests[1][2]).query)
        self.assertNotIn("userWatchSessionId", a)
        self.assertEqual(set(b) - set(a), {"userWatchSessionId"})
        correlation = b.pop("userWatchSessionId")[0]
        self.assertEqual(a, b)
        self.assertEqual(api.requests[0][-2:], api.requests[1][-2:])
        self.assertEqual(api.requests[1][-1], b"")
        self.assertEqual(comparison["result"], "recognized_session_metadata_changed")
        self.assertFalse(comparison["control"]["handoff_nonempty_string_present"])
        self.assertTrue(comparison["candidate"]["handoff_nonempty_string_present"])
        self.assertEqual(comparison["candidate"]["recognized_session_fields"],
                         ["$.sessionization", "$.sessionization.sessionHandoffToken"])
        serialized = json.dumps([reports, comparison])
        for private in (correlation, "fixture-private-certificate", "fixture-private-handoff",
                        MASTER_URL, CATALOG_ID, active.access_token, active.refresh_token):
            self.assertNotIn(private, serialized)
        for report in reports:
            self.assertEqual(report["hls"]["sample_scope"], "not_requested")

    def test_watch_session_comparison_preserves_control_and_bounds_requests(self):
        active = session()
        baseline = resource_body()
        baseline["fairPlayApplicationCertificate"] = {
            "encodedApplicationCertificate": "fixture-private-certificate"
        }
        cases = [
            ([(200, baseline), (200, baseline)], "no_recognized_session_metadata_change", 2),
            ([(200, resource_body())], "control_not_confirmed", 1),
            ([(200, baseline), (400, {"error": {}})], "candidate_resources_not_confirmed", 2),
        ]
        with tempfile.TemporaryDirectory() as folder:
            for responses, expected, count in cases:
                with self.subTest(expected=expected):
                    api = ScriptedAPI(responses)
                    reports, comparison = probe.inspect_watch_session_comparison(
                        api, active, Path(folder) / "session.json", item())
                    self.assertEqual(comparison["result"], expected)
                    self.assertEqual(comparison["candidate_sent"], count == 2)
                    self.assertEqual(len(api.requests), count)
                    self.assertEqual(len(reports), count)

    def test_watch_session_comparison_is_inconclusive_after_candidate_token_refresh(self):
        active = session()
        baseline = resource_body()
        baseline["fairPlayApplicationCertificate"] = {
            "encodedApplicationCertificate": "fixture-private-certificate"
        }
        candidate = dict(baseline, sessionization={"sessionHandoffToken": "fixture-private-handoff"})
        api = ScriptedAPI([(200, baseline), (401, {}), (200, candidate)])

        def renew(transport, current):
            current.access_token = "fixture-renewed-access-token"

        with tempfile.TemporaryDirectory() as folder, patch.object(login, "refresh_session", side_effect=renew):
            reports, comparison = probe.inspect_watch_session_comparison(
                api, active, Path(folder) / "session.json", item())

        self.assertEqual(reports[1]["resources"]["attempt_http_statuses"], [401, 200])
        self.assertEqual(len(api.requests), 3)
        self.assertNotEqual(api.requests[0][3]["Authorization"], api.requests[2][3]["Authorization"])
        self.assertTrue(comparison["candidate"]["handoff_nonempty_string_present"])
        self.assertEqual(comparison["result"], "session_metadata_inconclusive")
        self.assertEqual(comparison["reason"], "candidate_session_refreshed")

    def test_native_detail_request_matches_existing_swift_detail_profile(self):
        active = session()
        url, headers = probe.build_detail_request(active, item())
        parsed = urlsplit(url)
        self.assertEqual((parsed.scheme, parsed.hostname, parsed.path),
                         ("https", "atv-ps-eu.amazon.de",
                          "/cdp/mobile/getDataByTransform/v1/android/atf/v3.jstl"))
        expected = {
            "deviceTypeID": login.DEVICE_TYPE, "deviceID": active.device_id,
            "firmware": "fmw:22-app:3.0.351.3955", "softwareVersion": "351",
            "priorityLevel": "2", "format": "json",
            "featureScheme": "mobile-android-features-v13-hdr", "version": "1",
            "screenWidth": "sw1600dp", "osLocale": "en_US", "uxLocale": "en_US",
            "supportsPKMZ": "false", "isLiveEventsV2OverrideEnabled": "true",
            "swiftPriorityLevel": "critical", "supportsCategories": "true",
            "itemId": CATALOG_ID, "capabilities": "",
        }
        self.assertEqual(parse_qs(parsed.query, keep_blank_values=True),
                         {key: [value] for key, value in expected.items()})
        self.assertEqual(headers, {
            **login.BASE_HEADERS, "Accept": "application/json",
            "Accept-Language": "en-US,en;q=0.9",
            "Authorization": "Bearer " + active.access_token,
        })
        with self.assertRaises(login.FlowError):
            probe.build_detail_request(active, item(kind="SEASON"))

    def test_detail_metadata_is_structural_only_and_does_not_follow_actions(self):
        active = session()
        payload = {"resource": {
            "title": TITLE, "catalogId": CATALOG_ID,
            "playbackActions": [
                {"playbackId": "private-action-id", "videoMaterialType": "Feature",
                 "userPlaybackMetadata": {"playbackResolution": "private-resolution"},
                 "userEntitlementMetadata": {"entitlementType": "private-entitlement"}},
                {"videoMaterialType": "Trailer", "payload": {
                    "playbackExperienceMetadata": {"playbackEnvelope": "private-envelope"},
                    "sessionization": {"sessionHandoffToken": "private-handoff"},
                }},
                {"videoMaterialType": "private-material"},
            ],
            "private-dynamic-key": {
                "playbackEnvelope": {"value": "private-wrapper-value"},
                "unknownPlaybackPrivateKey": "private-unknown-value",
            },
            "unrelated": active.access_token,
            "url": MASTER_URL,
        }}
        api = ScriptedAPI([(200, payload)])
        with tempfile.TemporaryDirectory() as folder:
            report = probe.inspect_detail(api, active, Path(folder) / "session.json", item())
        self.assertEqual(report["result"], "detail_metadata_read")
        self.assertEqual(report["identity_status"], "confirmed")
        self.assertEqual(report["attempt_http_statuses"], [200])
        self.assertEqual(len(api.requests), 1)
        self.assertEqual(api.requests[0][1], "GET")
        self.assertIsNone(api.requests[0][-1])
        meta = report["metadata"]
        self.assertTrue(meta["scan_complete"])
        self.assertEqual(meta["playback_actions"], {
            "count": 3, "material_types": {"Feature": 1, "Trailer": 1, "unclassified": 1},
        })
        self.assertTrue(meta["playback_envelope_field_present"])
        self.assertTrue(meta["playback_envelope_nonempty_string_present"])
        self.assertTrue(meta["session_handoff_field_present"])
        self.assertEqual(meta["other_playback_named_fields"], 1)
        fields = {entry["path"]: entry for entry in meta["playback_fields"]}
        self.assertIn("$.resource.playbackActions[].userPlaybackMetadata", fields)
        self.assertIn("$.resource.playbackActions[].payload.playbackExperienceMetadata.playbackEnvelope", fields)
        self.assertIn("$.resource.{field}.playbackEnvelope", fields)
        serialized = json.dumps(report)
        for value in (CATALOG_ID, MASTER_URL, active.access_token, active.refresh_token,
                      active.device_id, "private-action-id", "private-resolution",
                      "private-entitlement", "private-envelope", "private-handoff",
                      "private-material", "private-dynamic-key", "unknownPlaybackPrivateKey",
                      "private-wrapper-value", "private-unknown-value"):
            self.assertNotIn(value, serialized)

    def test_library_action_metadata_preserves_distinct_entitlement_and_consumability(self):
        active = session()
        def action(entitlement, consumable, quality="SD"):
            return {
                "videoMaterialType": "Feature",
                "playbackId": "fixture-private-offer",
                "userPlaybackMetadata": {
                    "offerAsin": "fixture-private-offer",
                    "videoSourceId": "fixture-private-source",
                    "consumptionType": "STREAM", "videoQuality": quality,
                    "playbackResolution": "RES_576P", "consumable": consumable,
                },
                "userEntitlementMetadata": {
                    "entitlementType": entitlement, "isRentalClockStarted": None,
                    "windowEnd": 1999999999,
                },
            }
        payload = {"resource": {
            "title": TITLE, "titleId": CATALOG_ID,
            "playbackActions": [
                action("PRIME_SUBSCRIPTION", True),
                action("FREE", True),
                action("PURCHASE", False, "HD"),
                action("fixture-private-category", "true", "fixture-private-quality"),
                {"videoMaterialType": "Trailer"},
            ],
        }}
        api = ScriptedAPI([(200, payload)])
        with tempfile.TemporaryDirectory() as folder:
            report = probe.inspect_detail(api, active, Path(folder) / "session.json", item())
        self.assertEqual(len(api.requests), 1)
        self.assertEqual(api.requests[0][1], "GET")
        summary = report["metadata"]["library_action_metadata"]
        self.assertTrue(summary["complete"])
        observations = summary["actions"]
        self.assertEqual([entry["entitlement_type"] for entry in observations],
                         ["PRIME_SUBSCRIPTION", "FREE", "PURCHASE", "unclassified", None])
        self.assertEqual([entry["consumable"] for entry in observations],
                         [True, True, False, None, None])
        self.assertEqual(observations[0]["identifiers"], {
            "playback_id_present": True, "offer_asin_present": True,
            "video_source_id_present": True, "playback_id_equals_offer_asin": True,
            "playback_id_equals_title_id": False, "playback_id_equals_video_source_id": False,
        })
        self.assertEqual(observations[0]["consumption_type"], "STREAM")
        self.assertEqual(observations[0]["playback_resolution"], "RES_576P")
        self.assertEqual(observations[2]["video_quality"], "HD")
        self.assertEqual(observations[3]["video_quality"], "unclassified")
        self.assertIsNone(observations[4]["identifiers"]["playback_id_equals_offer_asin"])
        self.assertTrue(observations[0]["rental_metadata"]["window_end_present"])
        serialized = json.dumps(report)
        for private in (CATALOG_ID, "fixture-private-offer", "fixture-private-source",
                        "fixture-private-category", "fixture-private-quality", "1999999999"):
            self.assertNotIn(private, serialized)

    def test_library_action_metadata_handles_missing_and_bounded_actions(self):
        self.assertFalse(probe._library_action_metadata({})["action_array_present"])
        summary = probe._library_action_metadata({"playbackActions": [None] * 101})
        self.assertFalse(summary["complete"])
        self.assertEqual(len(summary["actions"]), 100)
        self.assertEqual(summary["actions"][0]["result"], "unrecognized_action")

    def test_detail_metadata_distinguishes_absence_unconfirmed_and_failed_response(self):
        active = session()
        cases = [
            (200, {"resource": {"title": TITLE, "catalogId": CATALOG_ID,
                                "playbackActions": [{"videoMaterialType": "Feature"}]}},
             "detail_metadata_read", "confirmed"),
            (200, {"resource": {"title": TITLE, "titleId": "unmapped-alias"}},
             "detail_metadata_read", "unconfirmed"),
            (200, {"resource": {"title": TITLE, "catalogId": "other-title"}},
             "detail_mismatched_title", "mismatched"),
            (200, {"resource": {"metadata": {"errorId": "private-error"}}},
             "detail_service_error", None),
            (400, {"error": {"message": "private-message"}},
             "detail_http_error", None),
            (200, "not json", "detail_invalid_json", None),
        ]
        with tempfile.TemporaryDirectory() as folder:
            for status, body, result, identity in cases:
                with self.subTest(result=result, identity=identity):
                    api = ScriptedAPI([(status, body)])
                    report = probe.inspect_detail(api, active, Path(folder) / "session.json", item())
                    self.assertEqual(report["result"], result)
                    self.assertEqual(report["identity_status"], identity)
                    if result == "detail_metadata_read":
                        self.assertTrue(report["metadata"]["scan_complete"])
                        self.assertFalse(report["metadata"]["playback_envelope_field_present"])
                        self.assertFalse(report["metadata"]["session_handoff_field_present"])
                        if identity == "unconfirmed":
                            self.assertIsNone(report["metadata"]["library_action_metadata"])
                    else:
                        self.assertIsNone(report["metadata"])
                    self.assertEqual(len(api.requests), 1)

    def test_detail_service_errors_override_purchase_at_each_level(self):
        title = {"title": TITLE, "titleId": CATALOG_ID,
                 "playbackActions": [{"userEntitlementMetadata": {"entitlementType": "PURCHASE"}}]}
        for location in ("root", "resource", "selectedSeason"):
            for field in ("error", "errorId"):
                for value in (None, "fixture-error"):
                    with self.subTest(location=location, field=field, value=value):
                        resource = dict(title, selectedSeason=dict(title))
                        root = {"resource": resource}
                        node = {"root": root, "resource": resource, "selectedSeason": resource["selectedSeason"]}[location]
                        node.update({"error": value} if field == "error" else {"metadata": {"errorId": value}})
                        report = probe.inspect_detail(ScriptedAPI([(200, root)]), session(), None, item())
                        if value is None:
                            self.assertEqual(report["metadata"]["library_action_metadata"]["actions"][0]["entitlement_type"],
                                             "PURCHASE")
                        else:
                            self.assertEqual(report["result"], "detail_service_error")
                            self.assertIsNone(report["metadata"])

    def test_detail_identity_keeps_namespaces_and_checks_every_known_field(self):
        selected = item()
        selected["identifiers"]["asin"] = "fixture-secondary-asin"
        selected["identifiers"]["linkAction.titleId"] = "fixture-link-title"
        for resource, expected in [
                ({"catalogId": CATALOG_ID}, "confirmed"),
                ({"titleId": "fixture-link-title"}, "confirmed"),
                ({"id": "fixture-secondary-asin"}, "unconfirmed"),
                ({"playbackId": CATALOG_ID}, "unconfirmed"),
                ({"catalogId": CATALOG_ID, "asin": "different"}, "mismatched")]:
            with self.subTest(expected=expected):
                self.assertEqual(probe._detail_identity(resource, selected), expected)

    def test_detail_title_gti_for_short_library_link(self):
        link = "B000000001"
        gti = "amzn1.dv.gti.00000000-0000-0000-0000-000000000001"
        other = "amzn1.dv.gti.00000000-0000-0000-0000-000000000002"
        selected = {"id": link, "identifiers": {"linkAction.titleId": link, "id": gti, "asin": link}}
        for resource, expected in [
                ({"titleId": gti}, "confirmed"), ({"titleId": link}, "confirmed"),
                ({"titleId": other, "asin": link}, "mismatched"),
                ({"titleId": gti, "asin": "B000000002"}, "mismatched")]:
            with self.subTest(resource=resource):
                self.assertEqual(probe._detail_identity(resource, selected), expected)
        del selected["identifiers"]["id"]
        self.assertEqual(probe._detail_identity({"titleId": gti}, selected), "unconfirmed")

    def test_detail_metadata_cli_never_initializes_media_transport(self):
        active = session()
        api = ScriptedAPI([
            (200, {"territoryConfig": {"avMarketplace": login.MARKETPLACE_DE}}),
            (200, {"resource": {"title": TITLE, "catalogId": CATALOG_ID,
                                "playbackActions": [{"playbackId": "private-id"}]}}),
        ])
        with tempfile.TemporaryDirectory() as folder:
            session_path = Path(folder) / "session.json"
            library_path = Path(folder) / "library.json"
            report_path = Path(folder) / "detail.json"
            login.save_session(session_path, active)
            library_path.write_text(json.dumps(library(item())), encoding="utf-8")
            output = io.StringIO()
            with patch.object(probe.login, "Transport", return_value=api), \
                    patch.object(probe, "MediaTransport", side_effect=AssertionError("unexpected media transport")), \
                    contextlib.redirect_stdout(output):
                result = probe.main(["--title", TITLE, "--material", "Feature", "--detail-metadata",
                                     "--session", str(session_path), "--library", str(library_path),
                                     "--output", str(report_path)])
            self.assertEqual(result, 0)
            report = json.loads(report_path.read_text(encoding="utf-8"))
            self.assertEqual(report["materials"], [])
            self.assertEqual(report["detail"]["result"], "detail_metadata_read")
            self.assertEqual(len(api.requests), 2)
            self.assertEqual(api.requests[-1][1], "GET")
            self.assertEqual(urlsplit(api.requests[-1][2]).path, urlsplit(probe.DETAIL_URL).path)
            self.assertNotIn("private-id", json.dumps(report) + output.getvalue())

    def test_certificate_request_changes_only_the_existing_feature_resource_list(self):
        active = session()
        plain, headers, body = probe.build_resource_request(active, item(), "Feature")
        cert, cert_headers, cert_body = probe.build_resource_request(
            active, item(), "Feature", certificate_resource=True)
        a = parse_qs(urlsplit(plain).query)
        b = parse_qs(urlsplit(cert).query)
        self.assertEqual({key for key in a if a[key] != b[key]}, {"desiredResources"})
        self.assertEqual(b["desiredResources"], [a["desiredResources"][0] + ",FairPlayApplicationCertificate"])
        self.assertEqual((headers, body), (cert_headers, cert_body))
        self.assertEqual(urlsplit(plain).path, urlsplit(cert).path)
        with self.assertRaises(login.FlowError):
            probe.build_resource_request(active, item(), "Trailer", certificate_resource=True)

    def test_certificate_mode_reports_fields_without_media_or_private_values(self):
        active = session()
        payload = resource_body()
        payload["fairPlayApplicationCertificate"] = {
            "result": {"encodedApplicationCertificate": "fixture-private-certificate"}
        }
        payload["otherLicenseShape"] = {"privateValue": "fixture-private-license"}
        payload["sessionization"] = {"sessionHandoffToken": "fixture-private-handoff"}
        api = ScriptedAPI([
            (200, {"territoryConfig": {"avMarketplace": login.MARKETPLACE_DE}}),
            (200, payload),
        ])
        with tempfile.TemporaryDirectory() as folder:
            session_path = Path(folder) / "session.json"
            library_path = Path(folder) / "library.json"
            report_path = Path(folder) / "certificate-report.json"
            login.save_session(session_path, active)
            library_path.write_text(json.dumps(library(item())), encoding="utf-8")
            output = io.StringIO()
            with patch.object(probe.login, "Transport", return_value=api), \
                    patch.object(probe, "MediaTransport", side_effect=AssertionError("unexpected media transport")), \
                    contextlib.redirect_stdout(output):
                result = probe.main(["--title", TITLE, "--material", "Feature",
                                     "--certificate-resource", "--session", str(session_path),
                                     "--library", str(library_path), "--output", str(report_path)])
            self.assertEqual(result, 0)
            report = json.loads(report_path.read_text(encoding="utf-8"))
            feature = report["materials"][0]
            self.assertEqual(feature["requested_profile"], "apple_hls_certificate_experiment")
            self.assertEqual(feature["result"], "resource_metadata_read")
            self.assertEqual(feature["hls"], {"sample_scope": "not_requested", "root": None, "variant": None})
            candidates = {entry["path"] for entry in feature["resources"]["certificate_or_license_fields"]}
            self.assertIn("$.fairPlayApplicationCertificate.result.encodedApplicationCertificate", candidates)
            self.assertIn("$.otherLicenseShape.privateValue", candidates)
            self.assertIn("$.sessionization.sessionHandoffToken", candidates)
            serialized = json.dumps(report) + output.getvalue()
            for value in (MASTER_URL, active.access_token, active.refresh_token, active.device_id,
                          CATALOG_ID, "fixture-private-certificate", "fixture-private-license",
                          "fixture-private-handoff"):
                self.assertNotIn(value, serialized)
            self.assertEqual(len(api.requests), 2)
            query = parse_qs(urlsplit(api.requests[-1][2]).query)
            self.assertEqual(query["videoMaterialType"], ["Feature"])
            self.assertTrue(query["desiredResources"][0].endswith(",FairPlayApplicationCertificate"))

    def test_certificate_mode_retains_response_shape_when_manifest_is_missing(self):
        active = session()
        payload = {"errorsByResource": {"FairPlayApplicationCertificate": {"errorCode": "fixture-private-code"}}}
        api = ScriptedAPI([(200, payload)])
        media = ScriptedMedia({})
        with tempfile.TemporaryDirectory() as folder:
            result = probe.inspect_material(api, media, active, Path(folder) / "session.json",
                                            item(), "Feature", certificate_resource=True)
        self.assertEqual(result["resources"]["http_status"], 200)
        self.assertEqual(result["result"], "resource_metadata_read")
        self.assertTrue(result["resources"]["certificate_or_license_fields"])
        self.assertIsNone(result["resources"]["manifest_source_path"])
        self.assertEqual(media.requests, [])
        self.assertNotIn("fixture-private-code", json.dumps(result))

    def test_license_resource_probe_changes_only_desired_resources_and_has_no_challenge(self):
        active = session()
        plain, headers, body = probe.build_resource_request(active, item(), "Feature")
        requested, actual_headers, actual_body = probe.build_resource_request(
            active, item(), "Feature", license_resource_probe=True)
        a = parse_qs(urlsplit(plain).query)
        b = parse_qs(urlsplit(requested).query)
        self.assertEqual({key for key in a if a[key] != b[key]}, {"desiredResources"})
        self.assertEqual(b["desiredResources"], ["FairPlayLicense"])
        self.assertEqual((headers, body), (actual_headers, actual_body))
        self.assertEqual(actual_body, b"")
        self.assertEqual(urlsplit(plain).path, urlsplit(requested).path)
        with self.assertRaises(login.FlowError):
            probe.build_resource_request(active, item(), "Trailer", license_resource_probe=True)
        with self.assertRaises(login.FlowError):
            probe.build_resource_request(active, item(), "Feature", certificate_resource=True,
                                         license_resource_probe=True)

    def test_license_resource_probe_returns_only_fixed_observations(self):
        active = session()
        fixtures = (
            (400, {"errorsByResource": {"FairPlayLicense": {
                "errorCode": "PRS.MissingParameter",
                "message": "Required challenge missing; private-diagnostic-value",
            }}}, "resource_http_error", True, False),
            (400, {"error": {
                "errorCode": "PRS.MissingParameter",
                "message": "Required SPC missing",
            }}, "resource_http_error", True, False),
            (200, {"errorsByResource": {"FairPlayLicense": {
                "errorCode": "fixture-private-code",
                "message": "Unknown resource; private-diagnostic-value",
            }}}, "license_resource_error_observed", False, False),
            (200, resource_body(), "license_resource_not_observed", False, False),
            (200, {"fairPlayLicense": {"license": "fixture-private-opaque-response"}},
             "license_resource_object_observed", False, True),
        )
        with tempfile.TemporaryDirectory() as folder:
            for status, payload, expected, challenge, present in fixtures:
                with self.subTest(expected=expected):
                    api = ScriptedAPI([(status, payload)])
                    media = ScriptedMedia({})
                    result = probe.inspect_material(api, media, active, Path(folder) / "session.json",
                                                    item(), "Feature", license_resource_probe=True)
                    self.assertEqual(result["requested_profile"], "apple_hls_license_resource_probe")
                    self.assertEqual(result["result"], expected)
                    self.assertEqual(result["hls"]["sample_scope"], "not_requested")
                    self.assertEqual(result["resources"]["schema"], [])
                    observation = result["resources"]["license_resource_observation"]
                    self.assertEqual(observation["challenge_mentioned"], challenge)
                    self.assertEqual(observation["license_resource_present"], present)
                    if challenge:
                        self.assertTrue(observation["missing_or_required_mentioned"])
                        self.assertEqual(observation["recognized_error_codes"], ["PRS.MissingParameter"])
                    self.assertEqual(media.requests, [])
                    self.assertEqual(len(api.requests), 1)
                    self.assertEqual(api.requests[0][-1], b"")
                    serialized = json.dumps(result)
                    for value in (active.access_token, active.refresh_token, active.device_id,
                                  MASTER_URL, CATALOG_ID, "private-diagnostic-value",
                                  "fixture-private-code", "fixture-private-opaque-response"):
                        self.assertNotIn(value, serialized)

    def test_error_text_is_opt_in_and_limited_to_redacted_error_fields(self):
        active = session()
        actual_message = "The requested resource cannot be processed."
        payload = {
            "errorsByResource": {"FairPlayLicense": {
                "errorCode": "PRS.InvalidRequest",
                "message": actual_message,
                "details": [{
                    "reason": "A mandatory request field is absent.",
                    "errorMessage": (
                        f"URL {MASTER_URL} Bearer {active.access_token} "
                        f"deviceID={active.device_id} {active.refresh_token} "
                        f"{CATALOG_ID} user@example.invalid "
                        "cookie=short-secret signature='another-secret' "
                        "spc=short-spc https://example.invalid/path?secret=123 "
                        "skd://synthetic-private-key 123456789"
                    ),
                    "license": {"message": "opaque-license-secret"},
                    "sessionHandoffToken": "never-export-this-value",
                }],
            }},
            "fairPlayLicense": {"license": "opaque-license-body", "message": "not-an-error"},
            "unrelated": {"error": {"message": "unrelated-private-message"}},
        }
        with tempfile.TemporaryDirectory() as folder:
            for enabled in (False, True):
                api = ScriptedAPI([(200, payload)])
                media = ScriptedMedia({})
                result = probe.inspect_material(
                    api, media, active, Path(folder) / "session.json", item(), "Feature",
                    license_resource_probe=True, include_error_text=enabled)
                self.assertEqual(len(api.requests), 1)
                self.assertEqual(api.requests[0][-1], b"")
                self.assertEqual(media.requests, [])
                serialized = json.dumps(result)
                resources = result["resources"]
                if enabled:
                    details = resources["error_details"]
                    self.assertTrue(details["review_before_sharing"])
                    texts = [entry["text"] for entry in details["entries"]]
                    self.assertIn(actual_message, texts)
                    self.assertIn("A mandatory request field is absent.", texts)
                    self.assertIn("PRS.InvalidRequest", texts)
                    self.assertTrue(any(entry["redacted"] for entry in details["entries"]))
                    self.assertGreaterEqual(details["uninspected_fields"], 2)
                else:
                    self.assertNotIn("error_details", resources)
                    self.assertNotIn(actual_message, serialized)
                for secret in (MASTER_URL, active.access_token, active.refresh_token,
                               active.device_id, CATALOG_ID, "user@example.invalid",
                               "short-secret", "another-secret", "short-spc",
                               "synthetic-private-key", "123456789",
                               "opaque-license-body", "opaque-license-secret",
                               "never-export-this-value", "unrelated-private-message",
                               "not-an-error"):
                    self.assertNotIn(secret, serialized)

    def test_error_text_limits_and_unknown_roots(self):
        payload = {"error": {
            "message": "A " * 400,
            "details": [{"message": f"Error number {i}"} for i in range(40)],
            "description": "x" * 17_000,
            "unknown": {"message": "never-walk-unknown-container"},
        }}
        details = probe._license_error_details(payload, [])
        self.assertTrue(details["limits_reached"])
        self.assertLessEqual(len(details["entries"]), 16)
        self.assertTrue(any(entry["truncated"] for entry in details["entries"]))
        self.assertTrue(all(len(entry["text"]) <= 600 for entry in details["entries"]))
        self.assertNotIn("never-walk-unknown-container", json.dumps(details))
        self.assertIn("[oversized error text omitted]", json.dumps(details))

    def test_license_resource_probe_cli_never_initializes_media_transport(self):
        active = session()
        api = ScriptedAPI([
            (200, {"territoryConfig": {"avMarketplace": login.MARKETPLACE_DE}}),
            (200, {}),
        ])
        with tempfile.TemporaryDirectory() as folder:
            session_path = Path(folder) / "session.json"
            library_path = Path(folder) / "library.json"
            report_path = Path(folder) / "probe.json"
            login.save_session(session_path, active)
            library_path.write_text(json.dumps(library(item())), encoding="utf-8")
            output = io.StringIO()
            with patch.object(probe.login, "Transport", return_value=api), \
                    patch.object(probe, "MediaTransport", side_effect=AssertionError("unexpected media transport")), \
                    contextlib.redirect_stdout(output):
                result = probe.main(["--title", TITLE, "--material", "Feature", "--license-resource-probe",
                                     "--session", str(session_path), "--library", str(library_path),
                                     "--output", str(report_path)])
            self.assertEqual(result, 0)
            report = json.loads(report_path.read_text(encoding="utf-8"))
            self.assertEqual(len(report["materials"]), 1)
            self.assertEqual(report["materials"][0]["result"], "license_resource_not_observed")
            self.assertEqual(len(api.requests), 2)
            self.assertEqual(api.requests[-1][-1], b"")
            self.assertEqual(parse_qs(urlsplit(api.requests[-1][2]).query)["desiredResources"], ["FairPlayLicense"])

    def test_error_text_cli_does_not_print_messages_or_fetch_media(self):
        active = session()
        message = "The request is invalid."
        api = ScriptedAPI([
            (200, {"territoryConfig": {"avMarketplace": login.MARKETPLACE_DE}}),
            (200, {"errorsByResource": {"FairPlayLicense": {
                "errorCode": "PRS.InvalidRequest", "message": message,
            }}}),
        ])
        with tempfile.TemporaryDirectory() as folder:
            session_path = Path(folder) / "session.json"
            library_path = Path(folder) / "library.json"
            report_path = Path(folder) / "error-details.json"
            login.save_session(session_path, active)
            library_path.write_text(json.dumps(library(item())), encoding="utf-8")
            output = io.StringIO()
            with patch.object(probe.login, "Transport", return_value=api), \
                    patch.object(probe, "MediaTransport", side_effect=AssertionError("unexpected media transport")), \
                    contextlib.redirect_stdout(output):
                result = probe.main(["--title", TITLE, "--material", "Feature",
                                     "--license-resource-probe", "--include-error-text",
                                     "--session", str(session_path), "--library", str(library_path),
                                     "--output", str(report_path)])
            self.assertEqual(result, 0)
            report = json.loads(report_path.read_text(encoding="utf-8"))
            self.assertEqual(len(api.requests), 2)
            self.assertEqual(api.requests[-1][-1], b"")
            self.assertEqual(parse_qs(urlsplit(api.requests[-1][2]).query)["desiredResources"], ["FairPlayLicense"])
            self.assertIn(message, json.dumps(report["materials"][0]["resources"]["error_details"]))
            self.assertNotIn(message, output.getvalue())

    def test_license_comparison_appends_only_one_resource_to_confirmed_control(self):
        active = session()
        baseline = resource_body()
        baseline["fairPlayApplicationCertificate"] = {
            "encodedApplicationCertificate": "fixture-private-certificate"
        }
        candidate = dict(baseline)
        candidate["errorsByResource"] = {"FairPlayLicense": {
            "errorCode": "PRS.InvalidRequest",
            "details": [{"message": "Required challenge; fixture-private-message"}]
        }}
        api = ScriptedAPI([(200, baseline), (200, candidate)])
        with tempfile.TemporaryDirectory() as folder:
            reports, comparison = probe.inspect_license_comparison(
                api, active, Path(folder) / "session.json", item())
        self.assertEqual(len(reports), 2)
        self.assertEqual(comparison, {
            "result": "baseline_preserved_with_license_resource_error", "candidate_sent": True
        })
        requests = api.requests
        self.assertEqual(len(requests), 2)
        a = parse_qs(urlsplit(requests[0][2]).query)
        b = parse_qs(urlsplit(requests[1][2]).query)
        self.assertEqual({key for key in a if a[key] != b[key]}, {"desiredResources"})
        self.assertEqual(b["desiredResources"], [a["desiredResources"][0] + ",FairPlayLicense"])
        self.assertTrue(a["desiredResources"][0].endswith(",FairPlayApplicationCertificate"))
        self.assertEqual(requests[0][-2:], requests[1][-2:])
        self.assertEqual(requests[1][-1], b"")
        self.assertEqual(reports[1]["resources"]["schema"], [])
        observation = reports[1]["resources"]["license_resource_observation"]
        self.assertTrue(observation["challenge_mentioned"])
        self.assertTrue(observation["missing_or_required_mentioned"])
        self.assertFalse(observation["license_resource_present"])
        self.assertEqual(observation["recognized_error_codes"], ["PRS.InvalidRequest"])
        for report in reports:
            self.assertEqual(report["hls"]["sample_scope"], "not_requested")
        for value in (MASTER_URL, active.access_token, active.refresh_token, active.device_id,
                      CATALOG_ID, "fixture-private-certificate", "fixture-private-message"):
            self.assertNotIn(value, json.dumps(reports))

    def test_license_comparison_stops_when_control_is_not_confirmed(self):
        active = session()
        api = ScriptedAPI([(200, resource_body())])
        with tempfile.TemporaryDirectory() as folder:
            reports, comparison = probe.inspect_license_comparison(
                api, active, Path(folder) / "session.json", item())
        self.assertEqual(comparison, {"result": "control_not_confirmed", "candidate_sent": False})
        self.assertEqual(len(reports), 1)
        self.assertEqual(len(api.requests), 1)

    def test_license_comparison_distinguishes_whole_request_failure_and_resource_loss(self):
        active = session()
        baseline = resource_body()
        baseline["fairPlayApplicationCertificate"] = {
            "encodedApplicationCertificate": "fixture-private-certificate"
        }
        cases = (
            (400, {"error": {"errorCode": "PRS.InvalidRequest"}}, "candidate_request_failed"),
            (200, {"error": {"errorCode": "PRS.InvalidRequest"}}, "candidate_request_failed"),
            (200, {"errorsByResource": {"FairPlayLicense": {"errorCode": "PRS.InvalidRequest"}}},
             "baseline_resources_not_preserved"),
            (200, baseline, "baseline_preserved_without_explicit_license_resource_error"),
        )
        with tempfile.TemporaryDirectory() as folder:
            for status, response, expected in cases:
                with self.subTest(expected=expected):
                    api = ScriptedAPI([(200, baseline), (status, response)])
                    reports, comparison = probe.inspect_license_comparison(
                        api, active, Path(folder) / "session.json", item())
                    self.assertEqual(comparison, {"result": expected, "candidate_sent": True})
                    self.assertEqual(len(reports), 2)
                    self.assertEqual(len(api.requests), 2)

    def test_schema_includes_heterogeneous_array_fields_without_source_values(self):
        active = session()
        secret_key = "private-dynamic-url-set-id"
        document = {
            "resources": [
                {"url": MASTER_URL},
                {"fairPlayCertificate": "private-certificate-bytes"},
                {"license": {"challenge": "private-spc-bytes", "count": 42731}},
            ],
            "playbackUrls": {"urlSets": {secret_key: {"keyId": KEY_URI}}},
            "sessionHandoffToken": "private-handoff-token",
            active.access_token: {"value": active.refresh_token},
        }
        shape = probe.resource_shape(document, secrets=(active.access_token, active.refresh_token, active.device_id))
        paths = {entry["path"] for entry in shape["schema"]}
        self.assertIn("$.resources[].url", paths)
        self.assertIn("$.resources[].fairPlayCertificate", paths)
        self.assertIn("$.resources[].license.challenge", paths)
        self.assertIn("$.resources[].license.count", paths)
        serialized = json.dumps(shape)
        for private in (MASTER_URL, KEY_URI, secret_key, active.access_token, active.refresh_token,
                        "private-certificate-bytes", "private-spc-bytes", "private-handoff-token", "42731"):
            self.assertNotIn(private, serialized)
        self.assertFalse(shape["truncated"])

    def test_manifest_selection_preserves_the_explicit_default_and_private_url_only_internally(self):
        document = resource_body()
        document["playbackUrls"]["urlSets"]["unselected"] = {
            "urls": {"manifest": {"url": "https://fixture.cloudfront.net/unselected.m3u8"}},
        }
        url, path = probe.select_manifest(document)
        self.assertEqual(url, MASTER_URL)
        self.assertIsInstance(path, str)
        self.assertNotIn("private-master", path)
        self.assertNotIn("private-default-set-id", path)

    def test_hls_quoted_comma_and_skd_are_parsed_without_disclosing_the_key_uri(self):
        text = f'''#EXTM3U
#EXT-X-SESSION-KEY:METHOD=SAMPLE-AES,URI="{KEY_URI}",KEYFORMAT="com.apple.streamingkeydelivery",KEYFORMATVERSIONS="1"
#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="audio",URI="audio,main.m3u8?token=private-audio",NAME="Deutsch"
#EXT-X-STREAM-INF:BANDWIDTH=2000000,CODECS="avc1.4d401f,mp4a.40.2",AUDIO="audio"
variant,name.m3u8?signature=private-variant
#EXT-X-STREAM-INF:BANDWIDTH=5000000,CODECS="avc1.640028,mp4a.40.2"
second.m3u8?token=private-second
'''
        summary, variant = probe.parse_hls(text.encode(), MASTER_URL)
        self.assertTrue(summary["valid_hls"])
        self.assertEqual(summary["playlist_type"], "master")
        self.assertEqual(summary["variant_count"], 2)
        self.assertEqual(variant, VARIANT_URL)
        self.assertTrue(summary["skd_present"])
        self.assertEqual(len(summary["keys"]), 1)
        self.assertEqual(summary["keys"][0]["method"], "SAMPLE-AES")
        self.assertEqual(summary["keys"][0]["keyformat"], "com.apple.streamingkeydelivery")
        self.assertEqual(summary["keys"][0]["uri_scheme"], "skd")
        self.assertEqual(summary["keys"][0]["uri_length"], len(KEY_URI))
        serialized = json.dumps(summary)
        for private in (KEY_URI, "private-key", "private-audio", "private-variant", "private-second", "https://"):
            self.assertNotIn(private, serialized)

    def test_master_only_reports_every_advertised_variant_without_following_it(self):
        master = '''#EXTM3U
#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="audio",URI="audio.m3u8?secret=private-audio"
#EXT-X-STREAM-INF:BANDWIDTH=2000000,AVERAGE-BANDWIDTH=1800000,RESOLUTION=1024x576,FRAME-RATE=23.976
low.m3u8?secret=private-low
#EXT-X-STREAM-INF:BANDWIDTH=5000000,RESOLUTION=1920x1080,FRAME-RATE=24.0
high.m3u8?secret=private-high
#EXT-X-STREAM-INF:BANDWIDTH=0,RESOLUTION=0x1080,FRAME-RATE=unknown
unknown.m3u8?secret=private-unknown
#EXT-X-I-FRAME-STREAM-INF:BANDWIDTH=100000,RESOLUTION=640x360,URI="iframe.m3u8?secret=private-iframe"
'''
        api = ScriptedAPI([(200, resource_body())])
        media = ScriptedMedia({MASTER_URL: (200, master)})
        active = session()
        with tempfile.TemporaryDirectory() as folder:
            result = probe.inspect_material(api, media, active, Path(folder) / "session.json",
                                            item(), "Feature", master_only=True)
        self.assertEqual(len(api.requests), 1)
        self.assertEqual(api.requests[0][1], "POST")
        self.assertEqual(media.requests, [MASTER_URL])
        self.assertEqual(result["result"], "metadata_read")
        self.assertEqual(result["hls"]["sample_scope"], "master_only")
        self.assertIsNone(result["hls"]["variant"])
        root = result["hls"]["root"]
        self.assertEqual(root["playlist_type"], "master")
        self.assertEqual(root["variant_count"], 3)
        self.assertEqual(root["variants"], [
            {"index": 1, "bandwidth": 2000000, "average_bandwidth": 1800000,
             "resolution": "1024x576", "frame_rate": 23.976},
            {"index": 2, "bandwidth": 5000000, "resolution": "1920x1080", "frame_rate": 24.0},
            {"index": 3},
        ])
        self.assertFalse(root["variants_truncated"])
        serialized = json.dumps(result)
        for private in (MASTER_URL, "private-audio", "private-low", "private-high",
                        "private-unknown", "private-iframe", active.access_token, CATALOG_ID):
            self.assertNotIn(private, serialized)

    def test_variant_inventory_has_explicit_bound(self):
        count = probe.MAX_REPORTED_VARIANTS + 1
        master = "#EXTM3U\n" + "#EXT-X-STREAM-INF:BANDWIDTH=200000,RESOLUTION=640x360\nvariant.m3u8\n" * count
        summary, _ = probe.parse_hls(master, MASTER_URL)
        self.assertEqual(summary["variant_count"], count)
        self.assertEqual(len(summary["variants"]), probe.MAX_REPORTED_VARIANTS)
        self.assertTrue(summary["variants_truncated"])

    def test_master_only_cli_uses_existing_resource_request(self):
        active = session()
        api = ScriptedAPI([
            (200, {"territoryConfig": {"avMarketplace": login.MARKETPLACE_DE}}),
            (200, resource_body()),
        ])
        media = ScriptedMedia({MASTER_URL: (200, "#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=2500000,RESOLUTION=1280x720\nprivate-variant.m3u8\n")})
        with tempfile.TemporaryDirectory() as folder:
            session_path = Path(folder) / "session.json"
            library_path = Path(folder) / "library.json"
            report_path = Path(folder) / "master.json"
            login.save_session(session_path, active)
            library_path.write_text(json.dumps(library(item())), encoding="utf-8")
            output = io.StringIO()
            with patch.object(probe.login, "Transport", return_value=api), \
                    patch.object(probe, "MediaTransport", return_value=media), \
                    contextlib.redirect_stdout(output):
                result = probe.main(["--title", TITLE, "--material", "Feature", "--master-only",
                                     "--session", str(session_path), "--library", str(library_path),
                                     "--output", str(report_path)])
            self.assertEqual(result, 0)
            report = json.loads(report_path.read_text(encoding="utf-8"))
            self.assertEqual(len(api.requests), 2)
            expected_url, _, expected_body = probe.build_resource_request(active, item(), "Feature")
            self.assertEqual(api.requests[-1][2], expected_url)
            self.assertEqual(api.requests[-1][-1], expected_body)
            self.assertEqual(media.requests, [MASTER_URL])
            self.assertEqual(report["materials"][0]["hls"]["root"]["variants"][0]["resolution"], "1280x720")
            self.assertNotIn("private-variant", json.dumps(report) + output.getvalue())

    def test_only_master_and_first_variant_are_read_without_keys_segments_or_licenses(self):
        master = f'''#EXTM3U
#EXT-X-SESSION-KEY:METHOD=SAMPLE-AES,URI="{KEY_URI}",KEYFORMAT="com.apple.streamingkeydelivery"
#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="audio",URI="audio.m3u8?secret=private-audio"
#EXT-X-STREAM-INF:BANDWIDTH=2000000,CODECS="avc1.4d401f,mp4a.40.2"
variant,name.m3u8?signature=private-variant
#EXT-X-STREAM-INF:BANDWIDTH=5000000
second.m3u8?secret=private-second
'''
        variant = '''#EXTM3U
#EXT-X-TARGETDURATION:6
#EXT-X-KEY:METHOD=AES-128,URI="https://keys.example.test/key?token=private-content-key"
#EXT-X-MAP:URI="init.mp4?token=private-init"
#EXTINF:5.5,
segment01.ts?token=private-segment
#EXTINF:5.5,
https://segments.example.test/segment02.ts?token=private-segment2
#EXT-X-ENDLIST
'''
        body = resource_body()
        body["sessionization"] = {"sessionHandoffToken": "private-handoff"}
        api = ScriptedAPI([(200, body)])
        media = ScriptedMedia({MASTER_URL: (200, master), VARIANT_URL: (200, variant)})
        active = session()
        output = io.StringIO()
        with tempfile.TemporaryDirectory() as folder, contextlib.redirect_stdout(output):
            path = Path(folder) / "session.json"
            login.save_session(path, active)
            result = probe.inspect_material(api, media, active, path, item(), "Feature")
        self.assertEqual(len(api.requests), 1)
        self.assertEqual(api.requests[0][1], "POST")
        self.assertEqual(urlsplit(api.requests[0][2]).path, "/cdp/catalog/GetPlaybackResources")
        self.assertEqual(media.requests, [MASTER_URL, VARIANT_URL])
        self.assertEqual(result["result"], "metadata_read")
        self.assertEqual(result["material"], "Feature")
        self.assertEqual(result["requested_profile"], "apple_hls_experiment")
        self.assertEqual(result["resources"]["http_status"], 200)
        self.assertEqual(result["hls"]["sample_scope"], "root_and_one_variant")
        self.assertTrue(result["hls"]["root"]["skd_present"])
        self.assertEqual(result["hls"]["root"]["variant_count"], 2)
        self.assertEqual(result["hls"]["variant"]["segment_count"], 2)
        serialized = json.dumps(result) + output.getvalue()
        for private in (MASTER_URL, VARIANT_URL, KEY_URI, active.access_token, active.refresh_token,
                        active.device_id, CATALOG_ID, "private-handoff", "private-content-key",
                        "private-audio", "private-second", "private-init", "private-segment", "private-default-set-id"):
            self.assertNotIn(private, serialized)

    def test_media_redirects_keep_signed_urls_but_never_carry_account_headers_or_cookies(self):
        redirected = "https://second.cloudfront.net/master.m3u8?signature=private-redirect"
        opener = ScriptedOpener([
            (302, {"Location": redirected, "Set-Cookie": "private-cookie=value"}, b""),
            (200, {}, b"#EXTM3U\n#EXT-X-ENDLIST\n"),
        ])
        response = probe.MediaTransport(opener=opener).get(MASTER_URL)
        self.assertEqual(response.status, 200)
        self.assertEqual(response.url, redirected)
        self.assertEqual([request.full_url for request in opener.requests], [MASTER_URL, redirected])
        for request in opener.requests:
            self.assertEqual(request.get_method(), "GET")
            self.assertIsNone(request.data)
            names = {name.lower() for name, _ in request.header_items()}
            self.assertNotIn("authorization", names)
            self.assertNotIn("cookie", names)
            self.assertNotIn("proxy-authorization", names)

    def test_returned_dash_is_reported_as_dash_despite_the_requested_hls_profile(self):
        dash_url = "https://fixture.cloudfront.net/video/manifest.mpd?signature=private-dash"
        api = ScriptedAPI([(200, resource_body(dash_url))])
        media = ScriptedMedia({})
        active = session()
        with tempfile.TemporaryDirectory() as folder:
            path = Path(folder) / "session.json"
            login.save_session(path, active)
            result = probe.inspect_material(api, media, active, path, item(), "Trailer")
        requested = parse_qs(urlsplit(api.requests[0][2]).query)
        self.assertEqual(requested["deviceStreamingTechnologyOverride"], ["HLS"])
        self.assertEqual(requested["videoMaterialType"], ["Trailer"])
        self.assertEqual(result["requested_profile"], "apple_hls_experiment")
        self.assertEqual(result["resources"]["manifest_format"], "dash")
        self.assertEqual(result["result"], "non_hls_manifest")
        self.assertIsNone(result["hls"]["root"])
        self.assertIsNone(result["hls"]["variant"])
        self.assertEqual(len(api.requests), 1)
        self.assertEqual(media.requests, [])
        self.assertNotIn(dash_url, json.dumps(result))
        self.assertNotIn("private-dash", json.dumps(result))

    def test_media_rejects_untrusted_destinations_before_sending_any_request(self):
        destinations = (
            "https://fixture.cloudfront.net.evil.example/master.m3u8",
            "https://127.0.0.1/master.m3u8",
            "http://fixture.cloudfront.net/master.m3u8",
            "https://private:secret@fixture.cloudfront.net/master.m3u8",
            "https://fixture.cloudfront.net:444/master.m3u8",
            "https://fixture.cloudfront.net/master.m3u8#private-fragment",
        )
        for destination in destinations:
            with self.subTest(destination=destination):
                opener = ScriptedOpener([])
                with self.assertRaises(login.FlowError) as raised:
                    probe.MediaTransport(opener=opener).get(destination)
                self.assertEqual(raised.exception.reason, "unexpected_media_destination")
                self.assertEqual(opener.requests, [])

    def test_media_redirect_cannot_escape_the_allowlist_or_loop(self):
        opener = ScriptedOpener([(302, {"Location": "https://evil.example/private-token"}, b"")])
        with self.assertRaises(login.FlowError) as raised:
            probe.MediaTransport(opener=opener).get(MASTER_URL)
        self.assertEqual(raised.exception.reason, "unexpected_media_destination")
        self.assertEqual(len(opener.requests), 1)

        opener = ScriptedOpener([(302, {"Location": MASTER_URL}, b"")] * 3)
        with self.assertRaises(login.FlowError) as raised:
            probe.MediaTransport(opener=opener).get(MASTER_URL)
        self.assertEqual(raised.exception.reason, "redirect_limit")
        self.assertEqual(len(opener.requests), 3)

    def test_http_400_writes_a_sanitized_schema_report_without_media_or_license_requests(self):
        active = session()
        api = ScriptedAPI([
            (200, {"territoryConfig": {"avMarketplace": login.MARKETPLACE_DE}}),
            (400, {"error": {"errorCode": "private-rejection-code", "message": "private-api-message"},
                   "resources": [{"license": "private-license-value"}, {"certificate": "private-cert-value"}]}),
        ])
        media = ScriptedMedia({})
        output = io.StringIO()
        with tempfile.TemporaryDirectory() as folder:
            session_path = Path(folder) / "session.json"
            library_path = Path(folder) / "library.json"
            report_path = Path(folder) / "inspection.json"
            login.save_session(session_path, active)
            library_path.write_text(json.dumps(library(item())), encoding="utf-8")
            with patch.object(probe.login, "Transport", return_value=api), \
                    patch.object(probe, "MediaTransport", return_value=media), \
                    contextlib.redirect_stdout(output), contextlib.redirect_stderr(output):
                exit_code = probe.main(["--title", TITLE, "--material", "Feature",
                                        "--session", str(session_path), "--library", str(library_path),
                                        "--output", str(report_path)])
            self.assertEqual(exit_code, 0)
            self.assertTrue(report_path.is_file())
            saved = json.loads(report_path.read_text(encoding="utf-8"))
            serialized = json.dumps(saved)
        self.assertIn('"http_status": 400', serialized)
        self.assertIn("resource_http_error", serialized)
        self.assertIn("$.error.errorCode", serialized)
        self.assertIn("$.resources[].license", serialized)
        self.assertIn("$.resources[].certificate", serialized)
        self.assertIn("diagnostic_read_completed", output.getvalue())
        self.assertEqual(len(api.requests), 2)
        self.assertEqual(media.requests, [])
        for private in (active.access_token, active.refresh_token, active.device_id, CATALOG_ID,
                        "private-rejection-code", "private-api-message", "private-license-value", "private-cert-value"):
            self.assertNotIn(private, serialized + output.getvalue())


if __name__ == "__main__":
    unittest.main()

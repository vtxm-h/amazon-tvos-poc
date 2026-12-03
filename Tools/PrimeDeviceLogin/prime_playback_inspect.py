#!/usr/bin/env python3
"""Read playback response/playlist metadata using an existing Mac device session.

Python 3.9+, standard library only. No login, license, segment or key download.
Raw resource replies, playlist URLs and opaque key identifiers stay in memory.
"""
from __future__ import annotations

import argparse
import json
import math
import re
import time
import unicodedata
import urllib.error
import urllib.parse
import urllib.request
import uuid
from pathlib import Path

import prime_device_login as login


RESOURCE_URL = "https://atv-ps-eu.amazon.de/cdp/catalog/GetPlaybackResources"
DETAIL_URL = "https://atv-ps-eu.amazon.de/cdp/mobile/getDataByTransform/v1/android/atf/v3.jstl"
REPORT_SCOPE = "prime_playback_metadata_diagnostic"
MAX_MEDIA_BYTES = 2 * 1024 * 1024
MAX_REPORTED_VARIANTS = 256
MEDIA_DOMAINS = (
    "pv-cdn.net", "akamaized.net", "akamaihd.net", "fastly-edge.com",
    "aiv-cdn.net", "cloudfront.net", "amazonvideo.com",
)


def _title(value):
    if not isinstance(value, str) or not value.strip() or len(value) > 2048:
        raise login.FlowError("playback_selection", "invalid_title")
    return " ".join(unicodedata.normalize("NFC", value).split())


def _valid_id(value):
    try:
        return (isinstance(value, str) and bool(value) and len(value.encode("utf-8")) <= 2048
                and not any(unicodedata.category(char) == "Cc" for char in value))
    except UnicodeError:
        return False


def select_title(document, title):
    """Select one exact normalized movie title; never guess between editions."""
    wanted = _title(title)
    if (not isinstance(document, dict) or document.get("marketplace") != login.MARKETPLACE_DE
            or not isinstance(document.get("items"), list)):
        raise login.FlowError("playback_selection", "invalid_library")
    matches = {}
    for item in document["items"]:
        if not isinstance(item, dict) or not isinstance(item.get("title"), str):
            continue
        try:
            candidate_title = _title(item["title"])
        except login.FlowError:
            continue
        if candidate_title != wanted:
            continue
        if (not _valid_id(item.get("id"))
                or str(item.get("contentType", "")).upper() not in {"MOVIE", "FEATURE"}):
            raise login.FlowError("playback_selection", "invalid_matching_item")
        matches.setdefault(item["id"], item)
    if len(matches) > 1:
        raise login.FlowError("playback_selection", "ambiguous_title")
    if not matches:
        raise login.FlowError("playback_selection", "title_not_found")
    return dict(next(iter(matches.values())))


def build_resource_request(session, item, material, *, certificate_resource=False,
                           license_resource_probe=False, license_resource_comparison=False,
                           watch_session_id=None):
    """Construct an existing HLS profile or a bounded challenge-free metadata probe."""
    modes = (certificate_resource, license_resource_probe, license_resource_comparison)
    if (material not in {"Feature", "Trailer"}
            or (any(modes) and material != "Feature")
            or sum(modes) > 1 or not _valid_id(item.get("id"))
            or str(item.get("contentType", "")).upper() not in {"MOVIE", "FEATURE"}
            or session.marketplace != login.MARKETPLACE_DE
            or not re.fullmatch(r"[a-f0-9]{32}", session.device_id)):
        raise login.FlowError("playback_resources", "invalid_selection")
    if watch_session_id is not None and (
        not certificate_resource or not isinstance(watch_session_id, str)
        or not re.fullmatch(r"[a-f0-9]{8}-[a-f0-9]{4}-4[a-f0-9]{3}-[89ab][a-f0-9]{3}-[a-f0-9]{12}", watch_session_id)
    ):
        raise login.FlowError("playback_resources", "invalid_selection")
    fields = {
        "asin": item["id"], "deviceTypeID": login.DEVICE_TYPE,
        "firmware": "1", "deviceID": session.device_id, "marketplaceID": login.MARKETPLACE_DE,
        "format": "json", "version": "2", "gascEnabled": "true",
        "resourceUsage": "ImmediateConsumption", "consumptionType": "Streaming",
        "deviceDrmOverride": "FAIRPLAY", "deviceStreamingTechnologyOverride": "HLS",
        "deviceProtocolOverride": "Https", "deviceBitrateAdaptationsOverride": "CVBR,CBR",
        "audioTrackId": "all", "languageFeature": "MLFv2", "videoMaterialType": material,
        "desiredResources": "PlaybackUrls,SubtitleUrls,ForcedNarratives,TransitionTimecodes,TrickplayUrls",
        "supportedDRMKeyScheme": "DUAL_KEY", "deviceVideoCodecOverride": "H264",
        "deviceHdrFormatsOverride": "None", "deviceVideoQualityOverride": "HD",
    }
    if certificate_resource or license_resource_comparison:
        fields["desiredResources"] += ",FairPlayApplicationCertificate"
        if license_resource_comparison:
            # One additional resource relative to the measured certificate request.
            # No challenge, new client identity or additional endpoint.
            fields["desiredResources"] += ",FairPlayLicense"
    elif license_resource_probe:
        # Hypothesis only: the observed Safari response has a fairPlayLicense
        # object; its existence does not establish a legacy resource name.
        # This recognition probe contains no SPC and never consumes a license.
        fields["desiredResources"] = "FairPlayLicense"
    if watch_session_id is not None:
        fields["userWatchSessionId"] = watch_session_id
    headers = {
        **login.BASE_HEADERS, "Content-Type": "application/x-www-form-urlencoded",
        "Authorization": "Bearer " + session.access_token,
    }
    return RESOURCE_URL + "?" + urllib.parse.urlencode(sorted(fields.items())), headers, b""


def build_detail_request(session, item):
    """Mirror the existing PrimeDeviceDetails.load request, metadata only."""
    if (not _valid_id(item.get("id"))
            or str(item.get("contentType", "")).upper() not in {"MOVIE", "FEATURE"}
            or session.marketplace != login.MARKETPLACE_DE
            or not re.fullmatch(r"[a-f0-9]{32}", session.device_id)):
        raise login.FlowError("title_detail", "invalid_selection")
    fields = {
        "deviceTypeID": login.DEVICE_TYPE, "deviceID": session.device_id,
        "firmware": "fmw:22-app:3.0.351.3955", "softwareVersion": "351",
        "priorityLevel": "2", "format": "json",
        "featureScheme": "mobile-android-features-v13-hdr", "version": "1",
        "screenWidth": "sw1600dp", "osLocale": "en_US", "uxLocale": "en_US",
        "supportsPKMZ": "false", "isLiveEventsV2OverrideEnabled": "true",
        "swiftPriorityLevel": "critical", "supportsCategories": "true",
        "itemId": item["id"], "capabilities": "",
    }
    headers = {
        **login.BASE_HEADERS, "Accept": "application/json",
        "Accept-Language": "en-US,en;q=0.9",
        "Authorization": "Bearer " + session.access_token,
    }
    return DETAIL_URL + "?" + urllib.parse.urlencode(sorted(fields.items())), headers


# Names from the existing native detail schema, ScriptGod's published detail
# fixture and the compared web-player metadata references. No arbitrary keys,
# identifiers, URLs, or scalar values from a server response are exported.
_DETAIL_PLAYBACK_FIELDS = (
    "playbackActions", "playbackAction", "playAction", "buyBoxActions",
    "playbackLabels", "userPlaybackMetadata", "userEntitlementMetadata",
    "playbackResolution", "playbackId", "videoMaterialType", "actionType",
    "playbackExperienceMetadata", "playbackEnvelope", "playbackPayload",
    "sessionization", "sessionHandoffToken", "entitlementType",
    "entitlementCues", "selectedEntitlement", "playbackMetadata",
    "playbackContext", "playbackSettings", "playbackSettingsRequest",
    "playbackParameters", "playbackInfo", "playbackDetails",
    "playbackUrl", "playbackUrls", "isTrailerAvailable", "trailerAction",
    "primeAcquisitionActions", "transactionalAcquisitionActions",
    "offerAsin", "videoSourceId", "consumable", "consumptionType", "videoQuality",
    "isRentalClockStarted", "rentalTermHoursToPlayback", "rentalTermHoursToStart",
    "windowStart", "windowEnd",
)
_DETAIL_FIELD_NAMES = {name.casefold(): name for name in _DETAIL_PLAYBACK_FIELDS}
_DETAIL_PATH_NAMES = {
    **_DETAIL_FIELD_NAMES,
    **{name.casefold(): name for name in (
        "resource", "metadata", "payload", "actions", "result", "data",
        "enrichments", "title", "titleId", "catalogId", "compactGti", "asin",
        "contentType", "label", "value", "envelope", "downloadAction",
        "itemDownloadAction", "selectedSeason", "children",
    )},
}


def _detail_identity(resource, item):
    fields = ("catalogId", "compactGti", "titleId", "id", "asin")
    known = item.get("identifiers")
    known = {key: value for key, value in known.items()
             if key in fields + ("linkAction.titleId",) and isinstance(value, str)} \
        if isinstance(known, dict) else {}
    returned = {key: resource[key].strip() for key in fields
                if isinstance(resource.get(key), str) and resource[key].strip()}
    if "titleId" not in known and "linkAction.titleId" in known:
        link = known["linkAction.titleId"]
        if link == item["id"] and returned.get("titleId", "").startswith("amzn1.dv.gti."):
            if known.get("id", "").startswith("amzn1.dv.gti."):
                known["titleId"] = known["id"]
        else:
            known["titleId"] = link
    if any(key in known and known[key] != value for key, value in returned.items()):
        return "mismatched"
    if any(known.get(key) == value for key, value in returned.items()):
        return "confirmed"
    if item["id"] in (returned.get("titleId"), returned.get("catalogId")):
        return "confirmed"
    return "unconfirmed"


# A small display vocabulary, not a recovered service enum or authorization
# mapping. PRIME_SUBSCRIPTION, FREE, STREAM, SD and RES_576P were observed
# in the eight published ScriptGod actions. Other ordinary labels below
# are recognized only if actually returned; unknown values are never copied.
_LIBRARY_ACTION_ENUMS = {
    "material_type": {"Feature", "Trailer", "Episode", "Live"},
    "entitlement_type": {
        "PRIME_SUBSCRIPTION", "FREE", "PURCHASE", "PURCHASED", "RENTAL",
        "RENT", "SUBSCRIPTION", "TVOD_PURCHASE", "TVOD_RENTAL",
        "EST", "TVOD", "SVOD", "AVOD", "OWNED", "NONE", "NOT_ENTITLED",
    },
    "consumption_type": {"STREAM", "DOWNLOAD", "STREAMING"},
    "video_quality": {"SD", "HD", "UHD", "FHD", "4K"},
    "playback_resolution": {
        "RES_240P", "RES_360P", "RES_480P", "RES_540P", "RES_576P",
        "RES_720P", "RES_1080P", "RES_1440P", "RES_2160P",
    },
}


def _library_category(value, category):
    if value is None:
        return None
    return value if isinstance(value, str) and value in _LIBRARY_ACTION_ENUMS[category] else "unclassified"


def _nonempty_identifier(value):
    return isinstance(value, str) and bool(value.strip())


def _identifier_equal(left, right):
    if not (_nonempty_identifier(left) and _nonempty_identifier(right)):
        return None
    return left == right


def _library_action_metadata(resource):
    """Describe ordinary library metadata; never infer or change access rights."""
    actions = resource.get("playbackActions")
    if not isinstance(actions, list):
        return {"action_array_present": False, "complete": False, "actions": []}
    observations = []
    for index, action in enumerate(actions[:100]):
        if not isinstance(action, dict):
            observations.append({"index": index, "result": "unrecognized_action"})
            continue
        playback = action.get("userPlaybackMetadata")
        entitlement = action.get("userEntitlementMetadata")
        playback = playback if isinstance(playback, dict) else {}
        entitlement = entitlement if isinstance(entitlement, dict) else {}
        playback_id = action.get("playbackId")
        offer_asin = playback.get("offerAsin")
        source_id = playback.get("videoSourceId")
        consumable = playback.get("consumable")
        observations.append({
            "index": index,
            "result": "metadata_observed",
            "material_type": _library_category(action.get("videoMaterialType"), "material_type"),
            "entitlement_type": _library_category(entitlement.get("entitlementType"), "entitlement_type"),
            "consumption_type": _library_category(playback.get("consumptionType"), "consumption_type"),
            "consumable": consumable if isinstance(consumable, bool) else None,
            "video_quality": _library_category(playback.get("videoQuality"), "video_quality"),
            "playback_resolution": _library_category(playback.get("playbackResolution"), "playback_resolution"),
            "identifiers": {
                "playback_id_present": _nonempty_identifier(playback_id),
                "offer_asin_present": _nonempty_identifier(offer_asin),
                "video_source_id_present": _nonempty_identifier(source_id),
                "playback_id_equals_offer_asin": _identifier_equal(playback_id, offer_asin),
                "playback_id_equals_title_id": _identifier_equal(playback_id, resource.get("titleId")),
                "playback_id_equals_video_source_id": _identifier_equal(playback_id, source_id),
            },
            "rental_metadata": {
                "rental_clock_state_present": isinstance(entitlement.get("isRentalClockStarted"), bool),
                "playback_term_present": entitlement.get("rentalTermHoursToPlayback") is not None,
                "start_term_present": entitlement.get("rentalTermHoursToStart") is not None,
                "window_start_present": entitlement.get("windowStart") is not None,
                "window_end_present": entitlement.get("windowEnd") is not None,
            },
        })
    return {
        "action_array_present": True,
        "complete": len(actions) <= 100,
        "actions": observations,
    }


def _detail_playback_metadata(document):
    """Walk the full JSON structure; emit only allowlisted field presence/types."""
    entries = {}
    visited = 0
    complete = True
    unknown_fields = 0
    stack = [(document, "$", 0)]
    while stack:
        node, path, depth = stack.pop()
        visited += 1
        if visited > 50_000:
            complete = False
            break
        if depth > 32:
            complete = False
            continue
        if isinstance(node, dict):
            for key, value in node.items():
                folded = key.casefold()
                name = _DETAIL_PATH_NAMES.get(folded, "{field}")
                child_path = path + "." + name
                field = _DETAIL_FIELD_NAMES.get(folded)
                if field:
                    kind = ("object" if isinstance(value, dict)
                            else "array" if isinstance(value, list)
                            else "string" if isinstance(value, str)
                            else "boolean" if isinstance(value, bool)
                            else "null" if value is None
                            else "number")
                    identity = (child_path, kind)
                    if identity not in entries and len(entries) >= 1_000:
                        complete = False
                    else:
                        entry = entries.setdefault(identity, {
                            "field": field, "path": child_path, "type": kind,
                            "occurrences": 0, "nonempty_strings": 0,
                        })
                        entry["occurrences"] += 1
                        if isinstance(value, str) and value.strip():
                            entry["nonempty_strings"] += 1
                elif name == "{field}" and any(
                    term in folded for term in ("playback", "entitlement", "handoff")
                ):
                    # Signal unfamiliar playback-related names without copying
                    # potentially private or dynamic keys into the report.
                    unknown_fields += 1
                if isinstance(value, (dict, list)):
                    if len(stack) + visited >= 50_000:
                        complete = False
                    else:
                        stack.append((value, child_path, depth + 1))
        elif isinstance(node, list):
            for child in node:
                if isinstance(child, (dict, list)):
                    if len(stack) + visited >= 50_000:
                        complete = False
                    else:
                        stack.append((child, path + "[]", depth + 1))
    fields = sorted(entries.values(), key=lambda entry: (entry["path"], entry["type"]))
    present = {entry["field"] for entry in fields}
    resource = document.get("resource", {})
    actions = resource.get("playbackActions") if isinstance(resource, dict) else None
    summary = {"count": len(actions) if isinstance(actions, list) else None,
               "material_types": {}}
    if isinstance(actions, list):
        # A fixed vocabulary for ordinary material classification only.
        materials = {}
        for action in actions[:1_000]:
            material = action.get("videoMaterialType") if isinstance(action, dict) else None
            name = material if isinstance(material, str) and material in {
                "Feature", "Trailer", "Episode", "Live"
            } else "unclassified"
            materials[name] = materials.get(name, 0) + 1
        summary["material_types"] = materials
        if len(actions) > 1_000:
            complete = False
    return {
        "scan_complete": complete,
        "playback_fields": fields,
        "other_playback_named_fields": unknown_fields,
        "playback_actions": summary,
        "playback_envelope_field_present": "playbackEnvelope" in present,
        "playback_envelope_nonempty_string_present": any(
            entry["field"] == "playbackEnvelope" and entry["nonempty_strings"] > 0
            for entry in fields),
        "session_handoff_field_present": "sessionHandoffToken" in present,
    }


def inspect_detail(api, session, session_path, item):
    """One existing detail GET (at most one normal renewal), no playback requests."""
    report = {
        "requested_profile": "native_title_detail_metadata",
        "http_status": None,
        "attempt_http_statuses": [],
        "identity_status": None,
        "metadata": None,
        "result": "detail_not_read",
    }
    try:
        for attempt in range(2):
            url, headers = build_detail_request(session, item)
            response = api.request("title_detail", "GET", url, headers)
            report["http_status"] = response.status
            report["attempt_http_statuses"].append(response.status)
            if response.status != 401 or attempt == 1:
                break
            login.refresh_session(api, session)
            login.save_session(session_path, session)
        if not 200 <= response.status < 300:
            report["result"] = "detail_http_error"
            return report
        if len(response.body) > 4 * 1024 * 1024:
            report["result"] = "detail_response_too_large"
            return report
        try:
            document = json.loads(response.body)
        except (ValueError, UnicodeError, RecursionError):
            report["result"] = "detail_invalid_json"
            return report
        resource = document.get("resource") if isinstance(document, dict) else None
        season = resource.get("selectedSeason") if isinstance(resource, dict) else None
        for node in (document, resource, season):
            if not isinstance(node, dict):
                continue
            metadata = node.get("metadata")
            if (node.get("error") is not None
                    or isinstance(metadata, dict) and metadata.get("errorId") is not None):
                report["result"] = "detail_service_error"
                return report
        if not isinstance(resource, dict):
            report["result"] = "detail_missing_resource"
            return report
        if not isinstance(resource.get("title"), str) or not resource["title"].strip():
            report["result"] = "detail_missing_title"
            return report
        report["identity_status"] = _detail_identity(resource, item)
        if report["identity_status"] == "mismatched":
            report["result"] = "detail_mismatched_title"
            return report
        report["metadata"] = _detail_playback_metadata(document)
        # Bind the ordinary categorical summary to the already confirmed title.
        # The structural report still covers a response with an unmapped alias.
        report["metadata"]["library_action_metadata"] = (
            _library_action_metadata(resource) if report["identity_status"] == "confirmed" else None
        )
        report["result"] = "detail_metadata_read"
    except login.FlowError as error:
        report["result"] = "detail_request_error"
        report["reason"] = error.reason
    return report


def resource_shape(document, secrets=()):
    """Inventory every heterogeneous shape without exporting scalar values."""
    private = {variant for value in secrets if isinstance(value, str) and value
               for variant in (value, urllib.parse.quote(value, safe=""),
                               urllib.parse.quote_plus(value, safe=""))}
    schema, seen = [], set()
    result = {"schema": schema, "truncated": False, "redacted_keys": 0}
    visited = 0

    def visit(value, path, depth):
        nonlocal visited
        visited += 1
        if visited > 50000 or depth > 32 or len(schema) >= 20000:
            result["truncated"] = True
            return
        if isinstance(value, dict):
            kind, length = "object", len(value)
        elif isinstance(value, list):
            kind, length = "array", len(value)
        elif isinstance(value, str):
            kind, length = "string", len(value)
        elif value is None:
            kind, length = "null", None
        elif isinstance(value, bool):
            kind, length = "boolean", None
        elif isinstance(value, (int, float)):
            kind, length = "number", None
        else:
            kind, length = "other", None
        identity = (path, kind, length)
        if identity not in seen:
            seen.add(identity)
            entry = {"path": path, "type": kind}
            if length is not None:
                entry["length"] = length
            schema.append(entry)
        if isinstance(value, dict):
            dynamic = path.endswith(".urlSets")
            for key, child in value.items():
                safe = (isinstance(key, str) and
                        re.fullmatch(r"[A-Za-z_][A-Za-z0-9_]{0,80}", key) and
                        not re.fullmatch(r"[a-fA-F0-9]{16,}", key) and
                        not any(secret in key for secret in private))
                if dynamic or not safe:
                    name = "{entry}"
                    result["redacted_keys"] += 1
                else:
                    name = key
                visit(child, path + "." + name, depth + 1)
                if visited > 50000 or len(schema) >= 20000:
                    result["truncated"] = True
                    break
        elif isinstance(value, list):
            for child in value:
                visit(child, path + "[]", depth + 1)
                if visited > 50000 or len(schema) >= 20000:
                    result["truncated"] = True
                    break

    visit(document, "$", 0)
    return result


def _https_url(value):
    try:
        parts = urllib.parse.urlsplit(value)
        return (isinstance(value, str) and len(value) <= 16384 and parts.scheme == "https"
                and bool(parts.hostname) and parts.username is None and parts.password is None
                and parts.port in (None, 443) and not parts.fragment
                and not any(ord(char) < 33 for char in value))
    except (ValueError, TypeError, AttributeError):
        return False


def select_manifest(document):
    """Read only known PRS manifest shapes; keep the chosen address in memory."""
    if not isinstance(document, dict):
        return None, None
    playback = document.get("playbackUrls")
    if isinstance(playback, dict) and isinstance(playback.get("urlSets"), dict):
        sets = playback["urlSets"]
        default = playback.get("defaultUrlSetId")
        selected = sets.get(default) if isinstance(default, str) else (
            next(iter(sets.values())) if len(sets) == 1 else None)
        if isinstance(selected, dict):
            urls = selected.get("urls")
            manifest = urls.get("manifest") if isinstance(urls, dict) else None
            url = manifest.get("url") if isinstance(manifest, dict) else None
            if _https_url(url):
                return url, "playbackUrls.urlSets.{entry}.urls.manifest.url"
    legacy = document.get("audioVideoUrls")
    if isinstance(legacy, dict):
        sets = legacy.get("avCdnUrlSets")
        if isinstance(sets, list) and sets and isinstance(sets[0], dict):
            urls = sets[0].get("avUrlInfoList")
            if isinstance(urls, list) and urls and isinstance(urls[0], dict):
                url = urls[0].get("url")
                if _https_url(url):
                    return url, "audioVideoUrls.avCdnUrlSets[0].avUrlInfoList[0].url"
    vod = document.get("vodPlaybackUrls")
    result = vod.get("result") if isinstance(vod, dict) else None
    playback = result.get("playbackUrls") if isinstance(result, dict) else None
    if isinstance(playback, dict) and isinstance(playback.get("urlSets"), list):
        sets = playback["urlSets"]
        default = playback.get("defaultUrlSetId")
        candidates = ([item for item in sets if isinstance(item, dict) and item.get("urlSetId") == default]
                      if isinstance(default, str) else sets)
        if len(candidates) == 1 and isinstance(candidates[0], dict):
            url = candidates[0].get("url")
            if _https_url(url):
                return url, "vodPlaybackUrls.result.playbackUrls.urlSets[].url"
    return None, None


def _attributes(text):
    return {match.group(1): match.group(2) if match.group(2) is not None else match.group(3).strip()
            for match in re.finditer(r'(?:^|,)\s*([A-Z0-9-]+)=(?:"([^"]*)"|([^,]*))', text)}


def _variant_metadata(attributes):
    result = {}
    for tag, field in (("BANDWIDTH", "bandwidth"), ("AVERAGE-BANDWIDTH", "average_bandwidth")):
        bandwidth = attributes.get(tag, "")
        if re.fullmatch(r"[0-9]{1,12}", bandwidth) and int(bandwidth) > 0:
            result[field] = int(bandwidth)
    resolution = attributes.get("RESOLUTION", "")
    if re.fullmatch(r"[0-9]{1,5}x[0-9]{1,5}", resolution):
        width, height = (int(part) for part in resolution.split("x"))
        if width > 0 and height > 0:
            result["resolution"] = f"{width}x{height}"
    frame_rate = attributes.get("FRAME-RATE", "")
    if re.fullmatch(r"[0-9]{1,3}(?:\.[0-9]{1,6})?", frame_rate) and float(frame_rate) > 0:
        result["frame_rate"] = float(frame_rate)
    if "CODECS" in attributes:
        result["codecs"] = [
            codec if re.fullmatch(r"(?:avc1|avc3|hvc1|hev1|mp4a|ac-3|ec-3|av01|vp09)(?:\.[A-Za-z0-9.]+)?", codec)
            else "other" for codec in attributes["CODECS"].split(",")[:16]
            for codec in [codec.strip()]
        ]
    return result


def parse_hls(body, base_url):
    """Read tags only. Never return an opaque key/segment URI in the summary."""
    if isinstance(body, bytes):
        try:
            text = body.decode("utf-8-sig")
        except UnicodeError:
            raise login.FlowError("hls", "invalid_playlist") from None
    elif isinstance(body, str):
        text = body.lstrip("\ufeff")
    else:
        raise login.FlowError("hls", "invalid_playlist")
    if len(text.encode("utf-8")) > MAX_MEDIA_BYTES:
        raise login.FlowError("hls", "playlist_too_large")
    lines = text.splitlines()
    if not lines or lines[0].strip() != "#EXTM3U":
        raise login.FlowError("hls", "invalid_playlist")
    known_tags = {
        "EXTM3U", "EXTINF", "EXT-X-BYTERANGE", "EXT-X-DISCONTINUITY", "EXT-X-KEY",
        "EXT-X-MAP", "EXT-X-PROGRAM-DATE-TIME", "EXT-X-DATERANGE", "EXT-X-TARGETDURATION",
        "EXT-X-MEDIA-SEQUENCE", "EXT-X-DISCONTINUITY-SEQUENCE", "EXT-X-ENDLIST",
        "EXT-X-PLAYLIST-TYPE", "EXT-X-I-FRAMES-ONLY", "EXT-X-MEDIA", "EXT-X-STREAM-INF",
        "EXT-X-I-FRAME-STREAM-INF", "EXT-X-SESSION-DATA", "EXT-X-SESSION-KEY",
        "EXT-X-INDEPENDENT-SEGMENTS", "EXT-X-START", "EXT-X-DEFINE", "EXT-X-VERSION",
        "EXT-X-PART", "EXT-X-PART-INF", "EXT-X-SERVER-CONTROL", "EXT-X-PRELOAD-HINT",
        "EXT-X-RENDITION-REPORT", "EXT-X-SKIP", "EXT-X-CONTENT-STEERING",
    }
    summary = {
        "valid_hls": True, "playlist_type": "unknown", "tags": {}, "variant_count": 0,
        "variants": [], "variants_truncated": False,
        "keys": [], "skd_present": False, "segment_count": 0,
        "duration_seconds": 0.0, "endlist": False,
    }
    pending = None
    first_variant = None
    for raw in lines:
        line = raw.strip()
        if not line:
            continue
        if not line.startswith("#"):
            if pending is not None:
                try:
                    url = urllib.parse.urljoin(base_url, line)
                except ValueError:
                    raise login.FlowError("hls", "invalid_variant_uri") from None
                summary["variant_count"] += 1
                metadata = _variant_metadata(pending)
                if len(summary["variants"]) < MAX_REPORTED_VARIANTS:
                    # Only numeric quality attributes; no URL, rendition ID,
                    # arbitrary codec string or other opaque attribute.
                    summary["variants"].append({
                        "index": summary["variant_count"],
                        **{field: metadata[field] for field in (
                            "resolution", "bandwidth", "average_bandwidth", "frame_rate"
                        ) if field in metadata},
                    })
                else:
                    summary["variants_truncated"] = True
                if first_variant is None:
                    first_variant = url
                    summary["selected_variant"] = metadata
                pending = None
            continue
        tag, _, value = line[1:].partition(":")
        name = tag if tag in known_tags else "OTHER"
        summary["tags"][name] = summary["tags"].get(name, 0) + 1
        if tag in {"EXT-X-KEY", "EXT-X-SESSION-KEY"}:
            attrs = _attributes(value)
            uri = attrs.get("URI", "")
            scheme = re.match(r"^([A-Za-z][A-Za-z0-9+.-]*):", uri)
            scheme = scheme.group(1).lower() if scheme else "none"
            scheme = scheme if scheme in {"skd", "https", "http", "data", "none"} else "other"
            method = attrs.get("METHOD")
            keyformat = attrs.get("KEYFORMAT")
            versions = attrs.get("KEYFORMATVERSIONS")
            summary["keys"].append({
                "tag": tag,
                "method": method if method in {"NONE", "AES-128", "SAMPLE-AES", "SAMPLE-AES-CTR"} else "other" if method else None,
                "keyformat": keyformat if keyformat in {"com.apple.streamingkeydelivery", "identity"} else "other" if keyformat else None,
                "keyformat_versions": versions if versions and re.fullmatch(r"[0-9]{1,3}(?:/[0-9]{1,3}){0,7}", versions) else "other" if versions else None,
                "uri_scheme": scheme, "uri_length": len(uri.encode("utf-8")),
            })
            summary["skd_present"] |= scheme == "skd"
        elif tag == "EXT-X-STREAM-INF":
            pending = _attributes(value)
        elif tag == "EXTINF":
            summary["segment_count"] += 1
            try:
                duration = float(value.split(",", 1)[0])
                if (math.isfinite(duration) and duration >= 0
                        and math.isfinite(summary["duration_seconds"] + duration)):
                    summary["duration_seconds"] += duration
            except ValueError:
                pass
        elif tag == "EXT-X-ENDLIST":
            summary["endlist"] = True
    summary["duration_seconds"] = round(summary["duration_seconds"], 6)
    if summary["variant_count"]:
        summary["playlist_type"] = "master"
    elif summary["segment_count"] or "EXT-X-TARGETDURATION" in summary["tags"]:
        summary["playlist_type"] = "media"
    return summary, first_variant


def _media_url(url):
    if not _https_url(url):
        raise login.FlowError("hls", "unexpected_media_destination")
    host = urllib.parse.urlsplit(url).hostname.lower()
    if not any(host == domain or host.endswith("." + domain) for domain in MEDIA_DOMAINS):
        raise login.FlowError("hls", "unexpected_media_destination")
    return url


class MediaTransport:
    """Independent metadata transport: no CookieJar, Authorization or key fetch."""
    def __init__(self, opener=None):
        self.opener = opener if opener is not None else urllib.request.build_opener(login.NoRedirect())

    def get(self, url):
        current = _media_url(url)
        for redirect in range(3):
            request = urllib.request.Request(current, method="GET", headers={
                "User-Agent": login.USER_AGENT,
                "Accept": "application/vnd.apple.mpegurl,application/x-mpegURL,text/plain",
            })
            try:
                try:
                    response = self.opener.open(request, timeout=30)
                except urllib.error.HTTPError as error:
                    response = error
                with response:
                    status = response.code
                    headers = dict(response.headers.items())
                    if status in {301, 302, 303, 307, 308}:
                        if redirect == 2:
                            raise login.FlowError("hls", "redirect_limit")
                        location = next((value for key, value in headers.items() if key.lower() == "location"), None)
                        if not isinstance(location, str):
                            raise login.FlowError("hls", "missing_redirect_destination")
                        current = _media_url(urllib.parse.urljoin(current, location))
                        continue
                    data = response.read(MAX_MEDIA_BYTES + 1)
                    if len(data) > MAX_MEDIA_BYTES:
                        raise login.FlowError("hls", "playlist_too_large")
                    login.report("hls_metadata", http=status)
                    return login.Response(status, headers, data, current)
            except (urllib.error.URLError, OSError, ValueError):
                raise login.FlowError("hls", "transport_failed") from None
        raise login.FlowError("hls", "redirect_limit")


def _resource_availability_observation(document):
    """Only known resource presence and errors, never URLs or certificate data."""
    root = document if isinstance(document, dict) else {}
    url, path = select_manifest(root)
    certificate = root.get("fairPlayApplicationCertificate")
    certificate = certificate if isinstance(certificate, dict) else {}
    result = certificate.get("result")
    wrapped = result.get("encodedApplicationCertificate") if isinstance(result, dict) else None
    direct = certificate.get("encodedApplicationCertificate")
    def present(value):
        return isinstance(value, str) and bool(value.strip())
    errors = root.get("errorsByResource")
    errors = errors if isinstance(errors, dict) else {}
    return {
        "legacy_hls_manifest_present": bool(
            url and path == "playbackUrls.urlSets.{entry}.urls.manifest.url"
            and urllib.parse.urlsplit(url).path.lower().endswith(".m3u8")
        ),
        "direct_certificate_field_present": present(direct),
        "wrapped_certificate_field_present": present(wrapped),
        "top_level_error_present": root.get("error") is not None,
        "playback_resource_error_present": any(errors.get(key) is not None for key in
                                              ("PlaybackUrls", "playbackUrls", "AudioVideoUrls", "audioVideoUrls")),
        "certificate_resource_error_present": (
            certificate.get("error") is not None
            or any(errors.get(key) is not None for key in
                   ("FairPlayApplicationCertificate", "fairPlayApplicationCertificate"))
        ),
    }


def _license_resource_observation(document):
    """Fixed-vocabulary observations only, never serialize a license or server error text."""
    root = document if isinstance(document, dict) else {}
    resource = root.get("fairPlayLicense")
    resource_present = resource is not None
    errors = root.get("errorsByResource")
    errors = errors if isinstance(errors, dict) else {}
    specific = errors.get("FairPlayLicense")
    if specific is None:
        specific = errors.get("fairPlayLicense")
    wrapped_error = resource.get("error") if isinstance(resource, dict) else None
    observed_errors = [value for value in (root.get("error"), specific, wrapped_error)
                       if value is not None]
    allowed_codes = {
        "PRS.NoRights", "PRS.InvalidRequest", "PRS.InvalidParameter", "PRS.MissingParameter",
        "PRS.UnsupportedResource", "PRS.InvalidArgument", "PRS.InvalidClient",
        "PRS.InvalidDevice", "PRS.NotAuthorized", "PRS.AccessDenied",
        "InvalidRequest", "InvalidParameter", "MissingParameter", "UnsupportedResource",
        "InvalidArgument", "AccessDenied", "Unauthorized", "Forbidden",
    }
    codes, phrases = set(), []
    # The original probe examined only direct error fields. Examine bounded
    # nested error objects as well; export only the existing fixed classifications.
    stack = [(value, 0) for value in observed_errors]
    visited = 0
    while stack and visited < 128:
        value, depth = stack.pop()
        visited += 1
        if isinstance(value, dict):
            if depth < 4:
                stack.extend((child, depth + 1) for child in list(value.values())[:32]
                             if isinstance(child, (dict, list)))
            for field in ("errorCode", "code", "errorType"):
                code = value.get(field)
                if isinstance(code, str) and code in allowed_codes:
                    codes.add(code)
            for field in ("errorCode", "code", "errorType", "message", "errorMessage", "description"):
                text = value.get(field)
                if isinstance(text, str):
                    phrases.append(text[:4096].casefold())
        elif isinstance(value, list) and depth < 4:
            stack.extend((child, depth + 1) for child in value[:32])
        elif isinstance(value, str):
            phrases.append(value[:4096].casefold())
    combined = " ".join(phrases)
    return {
        "license_resource_present": resource_present,
        "resource_specific_error_present": specific is not None or wrapped_error is not None,
        "service_error_present": bool(observed_errors),
        "recognized_error_codes": sorted(codes),
        "challenge_mentioned": bool(re.search(r"challenge|\bspc\b", combined)),
        "missing_or_required_mentioned": any(word in combined for word in ("missing", "required", "mandatory")),
        "unsupported_or_unknown_mentioned": any(word in combined for word in ("unsupported", "unknown", "not supported", "unrecognized")),
        "authorization_mentioned": any(word in combined for word in ("authoriz", "entitlement", "no rights", "norights", "access denied", "forbidden")),
    }


# Explicitly opt-in, local error text, not a raw response dump. Unknown keys
# cannot introduce additional output fields. Only known error containers and
# human-readable message fields are visited.
_ERROR_TEXT_FIELDS = (
    "message", "Message", "errorMessage", "error_message", "description",
    "errorDescription", "error_description", "reason", "detail", "details",
    "error", "exceptionMessage",
)
_ERROR_CONTAINER_FIELDS = (
    "error", "errors", "detail", "details", "cause", "exception",
    "innerError", "innererror", "errorDetails", "errorDetail", "errorInfo",
    "additionalInfo",
)
_ERROR_CODE_FIELDS = ("errorCode", "code", "errorType", "type", "__type")


def _redact_error_text(value, private):
    """Best-effort redaction before bounding text. Reports still need human review."""
    if len(value) > 16_384:
        return "[oversized error text omitted]", True, True
    text = value
    known = set()
    for secret in private:
        if isinstance(secret, str) and secret:
            known.update((secret, urllib.parse.quote(secret, safe=""),
                          urllib.parse.quote_plus(secret, safe=""),
                          json.dumps(secret, ensure_ascii=False)[1:-1]))
    for secret in sorted(known, key=len, reverse=True):
        if secret:
            text = text.replace(secret, "[redacted]")
    # Entire URI, not just its query: signed paths and SKD identifiers are opaque.
    text = re.sub(r"""(?i)(?:[a-z][a-z0-9+.-]*://|www\.)[^\s<>"']+""", "[uri]", text)
    text = re.sub(r"\b[\w.+%=-]+@[\w.-]+\.[A-Za-z]{2,}\b", "[email]", text)
    text = re.sub(r"(?i)\bBearer\s+[^\s,;]+", "Bearer [redacted]", text)
    # Named sensitive values can be short. Do not mask standalone parameter
    # names, for example "Missing required parameter: ..." in server prose.
    labels = (
        r"authorization|cookie|set-cookie|password|passwd|secret|credential"
        r"|(?:access|refresh|session|handoff|service|auth)[_-]?token"
        r"|device[_-]?id|customer[_-]?id|account[_-]?id|profile[_-]?id"
        r"|signature|sig|spc|ckc|(?:fairplay|license|widevine2)?[_-]?challenge"
        r"|(?:fairplay|widevine2)?[_-]?license|content[_-]?key"
        r"|key[_-]?id|encodedApplicationCertificate|certificate"
    )
    text = re.sub(
        rf"""(?i)\b({labels})["']?\s*[:=]\s*(?:"[^"]*"|'[^']*'|[^\s,;}}\]]+)""",
        lambda m: m.group(1) + "=[redacted]", text,
    )
    text = re.sub(r"(?i)\b[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}\b",
                  "[identifier]", text)
    text = re.sub(r"\b\d{6,}\b", "[number]", text)
    text = re.sub(r"(?<![A-Za-z0-9])[A-Za-z0-9_+./%=-]{40,}(?![A-Za-z0-9])",
                  "[opaque value]", text)
    # Strip non-printing characters and normalize whitespace; never emit
    # control sequences or raw structured payloads.
    text = "".join(ch if ch.isprintable() else " " for ch in text)
    text = " ".join(text.split())
    truncated = len(text) > 600
    return text[:600], text != " ".join(value.split()), truncated


def _license_error_details(document, private):
    """Extract bounded original error excerpts from the three known error roots."""
    root = document if isinstance(document, dict) else {}
    errors = root.get("errorsByResource")
    errors = errors if isinstance(errors, dict) else {}
    license_obj = root.get("fairPlayLicense")
    license_obj = license_obj if isinstance(license_obj, dict) else {}
    sources = (
        ("error", root.get("error")),
        ("errorsByResource.FairPlayLicense", errors.get("FairPlayLicense")),
        ("errorsByResource.fairPlayLicense", errors.get("fairPlayLicense")),
        ("fairPlayLicense.error", license_obj.get("error")),
    )
    entries, seen = [], set()
    roots = [source for source, value in sources if value is not None]
    stack = [(source, value, 0) for source, value in reversed(sources) if value is not None]
    visited = 0
    omitted = 0
    limits = False

    def add(path, value):
        nonlocal limits
        if not isinstance(value, str) or not value.strip():
            return
        text, redacted, truncated = _redact_error_text(value, private)
        if not text:
            return
        identity = (path, text)
        if identity in seen:
            return
        if len(entries) >= 16:
            limits = True
            return
        seen.add(identity)
        entries.append({"field": path, "text": text,
                        "redacted": redacted, "truncated": truncated})

    while stack and visited < 128:
        path, value, depth = stack.pop()
        visited += 1
        if isinstance(value, str):
            add(path, value)
        elif isinstance(value, dict):
            for field in _ERROR_CODE_FIELDS:
                candidate = value.get(field)
                # Retain short, structured error names, not arbitrary IDs.
                if isinstance(candidate, str) and re.fullmatch(
                    r"(?:PRS\.[A-Za-z][A-Za-z0-9_.-]{0,79}|[A-Za-z][A-Za-z0-9_.-]{0,59}(?:Error|Exception))",
                    candidate,
                ):
                    add(path + "." + field, candidate)
            for field in _ERROR_TEXT_FIELDS:
                if isinstance(value.get(field), str):
                    add(path + "." + field, value[field])
            omitted += sum(1 for field in value if field not in
                           _ERROR_TEXT_FIELDS + _ERROR_CONTAINER_FIELDS + _ERROR_CODE_FIELDS)
            children = [(path + "." + field, value[field], depth + 1)
                        for field in _ERROR_CONTAINER_FIELDS
                        if isinstance(value.get(field), (dict, list))]
            if depth < 5:
                stack.extend(reversed(children))
            elif children:
                limits = True
        elif isinstance(value, list):
            if depth < 5:
                if len(value) > 16:
                    limits = True
                stack.extend(reversed([(path + "[]", item, depth + 1) for item in value[:16]]))
            elif value:
                limits = True
    if stack:
        limits = True
    return {
        "scope": "local_redacted_error_excerpts",
        "review_before_sharing": True,
        "error_roots": roots,
        "entries": entries,
        "uninspected_fields": omitted,
        "limits_reached": limits,
    }


def inspect_material(api, media, session, session_path, item, material, *,
                     certificate_resource=False, license_resource_probe=False,
                     license_resource_comparison=False, include_error_text=False,
                     master_only=False, watch_session_id=None):
    license_check = license_resource_probe or license_resource_comparison
    report = {
        "material": material,
        "requested_profile": ("apple_hls_certificate_and_license_probe" if license_resource_comparison
                              else "apple_hls_license_resource_probe" if license_resource_probe
                              else "apple_hls_certificate_experiment" if certificate_resource
                              else "apple_hls_experiment"),
        "resources": {"http_status": None, "attempt_http_statuses": [], "schema": [],
                      "schema_truncated": False, "manifest_source_path": None},
        "hls": {"sample_scope": ("not_requested" if certificate_resource or license_check
                                 else "master_only" if master_only else "root_and_one_variant"),
                "root": None, "variant": None},
    }
    private = [session.access_token, session.refresh_token, session.device_id, item.get("id")]
    if watch_session_id is not None:
        private.append(watch_session_id)
    try:
        for attempt in range(2):
            url, headers, body = build_resource_request(
                session, item, material, certificate_resource=certificate_resource,
                license_resource_probe=license_resource_probe,
                license_resource_comparison=license_resource_comparison,
                watch_session_id=watch_session_id)
            response = api.request("playback_resources", "POST", url, headers, body)
            report["resources"]["http_status"] = response.status
            report["resources"]["attempt_http_statuses"].append(response.status)
            if response.status != 401 or attempt == 1:
                break
            login.refresh_session(api, session)
            login.save_session(session_path, session)
            private.extend([session.access_token, session.refresh_token])
        try:
            document = json.loads(response.body)
        except (ValueError, UnicodeError, RecursionError):
            report["result"] = "resource_invalid_json" if 200 <= response.status < 300 else "resource_http_error"
            return report
        if certificate_resource or license_check:
            report["resources"]["resource_availability"] = _resource_availability_observation(document)
        if license_check:
            # Even if the service unexpectedly returns a license, do not inspect,
            # decode, persist, export or pass its contents to a media player.
            observation = _license_resource_observation(document)
            report["resources"]["license_resource_observation"] = observation
            if include_error_text:
                # The ordinary shareable report remains fixed-vocabulary.
                # This opt-in extension never visits license payload fields.
                report["resources"]["error_details"] = _license_error_details(
                    document, private + [url])
            if not 200 <= response.status < 300:
                report["result"] = "resource_http_error"
            elif observation["service_error_present"]:
                report["result"] = "license_resource_error_observed"
            elif observation["license_resource_present"]:
                report["result"] = "license_resource_object_observed"
            else:
                report["result"] = "license_resource_not_observed"
            return report
        shape = resource_shape(document, private)
        report["resources"].update(schema=shape["schema"], schema_truncated=shape["truncated"],
                                   redacted_keys=shape["redacted_keys"])
        if certificate_resource:
            # Paths and types only: never copy certificate bytes, license data,
            # unknown response values, or session credentials into the report.
            candidates = {"certificate", "license", "handoff", "envelope", "sessionization"}
            report["resources"]["certificate_or_license_fields"] = [
                entry for entry in shape["schema"]
                if any(term in entry["path"].casefold() for term in candidates)
            ]
        if not 200 <= response.status < 300:
            report["result"] = "resource_http_error"
            return report
        manifest, path = select_manifest(document)
        report["resources"]["manifest_source_path"] = path
        if manifest is None:
            report["result"] = "resource_metadata_read" if certificate_resource else "manifest_missing"
            return report
        extension = urllib.parse.urlsplit(manifest).path.lower().rsplit(".", 1)[-1]
        report["resources"]["manifest_format"] = "hls" if extension == "m3u8" else "dash" if extension == "mpd" else "other"
        if certificate_resource:
            # The existing live report already verified the HLS playlists.
            # Do not download playlists again in this comparison.
            report["result"] = "resource_metadata_read"
            return report
        if extension != "m3u8":
            report["result"] = "non_hls_manifest"
            return report
        response = media.get(manifest)
        report["hls"]["root"] = {"http_status": response.status}
        if not 200 <= response.status < 300:
            raise login.FlowError("hls", "playlist_http_error")
        summary, variant = parse_hls(response.body, response.url)
        report["hls"]["root"].update(summary)
        if variant is not None and not master_only:
            response = media.get(variant)
            report["hls"]["variant"] = {"http_status": response.status}
            if not 200 <= response.status < 300:
                raise login.FlowError("hls", "playlist_http_error")
            summary, _ = parse_hls(response.body, response.url)
            report["hls"]["variant"].update(summary)
        report["result"] = "metadata_read"
    except login.FlowError as error:
        report["result"] = "hls_error" if error.stage == "hls" else "resource_error"
        report["reason"] = error.reason
    return report


def inspect_license_comparison(api, session, session_path, item, *, include_error_text=False):
    """One positive control and, only if healthy, one additional-resource request."""
    control = inspect_material(api, None, session, session_path, item, "Feature",
                               certificate_resource=True)
    reports = [control]
    availability = control["resources"].get("resource_availability", {})
    healthy = (
        control["result"] == "resource_metadata_read"
        and availability.get("legacy_hls_manifest_present") is True
        and availability.get("direct_certificate_field_present") is True
        and availability.get("wrapped_certificate_field_present") is False
        and all(availability.get(key) is False for key in
                ("top_level_error_present", "playback_resource_error_present",
                 "certificate_resource_error_present"))
    )
    if not healthy:
        return reports, {"result": "control_not_confirmed", "candidate_sent": False}
    candidate = inspect_material(api, None, session, session_path, item, "Feature",
                                 license_resource_comparison=True, include_error_text=include_error_text)
    reports.append(candidate)
    observed = candidate["resources"].get("resource_availability", {})
    license_result = candidate["resources"].get("license_resource_observation", {})
    if not observed:
        outcome = "candidate_response_not_classified"
    elif candidate["resources"].get("http_status") != 200 or observed.get("top_level_error_present"):
        outcome = "candidate_request_failed"
    elif (observed.get("legacy_hls_manifest_present")
          and observed.get("direct_certificate_field_present")
          and not observed.get("playback_resource_error_present")
          and not observed.get("certificate_resource_error_present")):
        outcome = ("baseline_preserved_with_license_resource_error"
                   if license_result.get("resource_specific_error_present")
                   else "baseline_preserved_without_explicit_license_resource_error")
    else:
        outcome = "baseline_resources_not_preserved"
    return reports, {"result": outcome, "candidate_sent": True}


def _watch_session_observation(report):
    """Report only known structural observations, not session credentials."""
    resources = report["resources"]
    schema = resources.get("schema", [])
    entries = [entry for entry in schema if isinstance(entry, dict)]
    session_fields = {
        "$.sessionization", "$.sessionization.sessionHandoffToken",
        "$.sessionization.userWatchSessionId", "$.userWatchSessionId",
        "$.playbackEnvelope", "$.globalParameters.playbackEnvelope",
    }
    paths = sorted({entry["path"] for entry in entries if entry.get("path") in session_fields})
    availability = resources.get("resource_availability", {})
    healthy = (
        report["result"] == "resource_metadata_read"
        and resources.get("http_status") == 200
        and availability.get("legacy_hls_manifest_present") is True
        and availability.get("direct_certificate_field_present") is True
        and availability.get("wrapped_certificate_field_present") is False
        and all(availability.get(key) is False for key in
                ("top_level_error_present", "playback_resource_error_present",
                 "certificate_resource_error_present"))
    )
    return {
        "baseline_resources_confirmed": healthy,
        "schema_complete": bool(entries) and not resources.get("schema_truncated", True),
        "recognized_session_fields": paths,
        "handoff_nonempty_string_present": any(
            entry.get("path") == "$.sessionization.sessionHandoffToken"
            and entry.get("type") == "string" and entry.get("length", 0) > 0
            for entry in entries
        ),
    }


def inspect_watch_session_comparison(api, session, session_path, item):
    """Compare the same metadata request with and without a correlation UUID."""
    control = inspect_material(api, None, session, session_path, item, "Feature",
                               certificate_resource=True)
    observed_control = _watch_session_observation(control)
    reports = [control]
    comparison = {
        "result": "control_not_confirmed", "candidate_sent": False,
        "control": observed_control,
    }
    if not observed_control["baseline_resources_confirmed"]:
        return reports, comparison
    candidate = inspect_material(api, None, session, session_path, item, "Feature",
                                 certificate_resource=True, watch_session_id=str(uuid.uuid4()))
    reports.append(candidate)
    observed_candidate = _watch_session_observation(candidate)
    comparison.update(candidate_sent=True, candidate=observed_candidate)
    if not observed_candidate["baseline_resources_confirmed"]:
        comparison["result"] = "candidate_resources_not_confirmed"
    elif candidate["resources"]["attempt_http_statuses"] != [200]:
        # A retry after HTTP 401 uses renewed credentials, adding a second variable.
        comparison.update(result="session_metadata_inconclusive", reason="candidate_session_refreshed")
    elif not observed_control["schema_complete"] or not observed_candidate["schema_complete"]:
        comparison["result"] = "session_metadata_inconclusive"
    else:
        comparison["result"] = (
            "recognized_session_metadata_changed"
            if (observed_control["recognized_session_fields"] != observed_candidate["recognized_session_fields"]
                or observed_control["handoff_nonempty_string_present"] != observed_candidate["handoff_nonempty_string_present"])
            else "no_recognized_session_metadata_change"
        )
    return reports, comparison


def _check_output(path, session_path, library_path):
    if path.is_symlink():
        raise login.FlowError("playback_report", "output_must_be_regular_file")
    for protected in (session_path, library_path):
        if (path.resolve() == protected.resolve() or
                (path.exists() and protected.exists() and path.samefile(protected))):
            raise login.FlowError("playback_report", "output_conflicts_with_input")
    if path.exists():
        try:
            if not path.is_file() or path.stat().st_size > 16 * 1024 * 1024:
                raise ValueError
            previous = json.loads(path.read_text(encoding="utf-8"))
            if not isinstance(previous, dict) or previous.get("scope") != REPORT_SCOPE:
                raise ValueError
        except (ValueError, UnicodeError):
            raise login.FlowError("playback_report", "output_is_not_a_playback_report") from None


def _library_selection(api, session, session_path, library_path, title):
    fresh = False
    try:
        if library_path.stat().st_size > 16 * 1024 * 1024:
            raise login.FlowError("playback_selection", "invalid_library")
        document = json.loads(library_path.read_text(encoding="utf-8"))
    except FileNotFoundError:
        fresh = True
    except (ValueError, UnicodeError):
        raise login.FlowError("playback_selection", "invalid_library") from None
    if not fresh:
        try:
            return select_title(document, title), "existing_library_export"
        except login.FlowError as error:
            if error.reason != "title_not_found":
                raise
    document = login.read_all_library_pages(api, session, session_path, quiet=True)
    if document.get("result") != "enumeration_finished":
        raise login.FlowError("playback_selection", "library_lookup_incomplete")
    return select_title(document, title), "fresh_library_lookup"


def main(argv=None):
    parser = argparse.ArgumentParser(description="Bereinigte HLS-/FairPlay-Metadaten mit bestehender Mac-Gerätesitzung lesen.")
    parser.add_argument("--title", required=True, help="Exakter Filmtitel einschließlich Editionszusatz.")
    parser.add_argument("--material", choices=("Feature", "Trailer", "both"), default="both")
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--watch-session-comparison", action="store_true",
                      help="Compare the existing certificate metadata request with and without a local correlation UUID.")
    mode.add_argument("--master-only", action="store_true",
                      help="Inspect advertised HLS variant quality in the root playlist only.")
    mode.add_argument("--detail-metadata", action="store_true",
                      help="Inspect the existing native title-detail response; export only known metadata field presence.")
    mode.add_argument("--certificate-resource", action="store_true",
                      help="Match the native Feature certificate request; inspect response structure only.")
    mode.add_argument("--license-resource-probe", action="store_true",
                      help="Probe recognition of the hypothesized FairPlayLicense resource without a challenge.")
    mode.add_argument("--license-resource-comparison", action="store_true",
                      help="Compare the verified certificate request with the same request plus FairPlayLicense.")
    parser.add_argument("--include-error-text", action="store_true",
                        help="Include bounded, redacted server error excerpts in the local report. Review before sharing.")
    parser.add_argument("--session", type=Path, default=login.default_session_path())
    parser.add_argument("--library", type=Path, help="Vorhandener library.json-Export neben der Sitzungsdatei.")
    parser.add_argument("--output", type=Path, default=Path.home() / "Downloads/prime-playback-report.json")
    args = parser.parse_args(argv)
    if (args.detail_metadata or args.certificate_resource or args.license_resource_probe
            or args.license_resource_comparison or args.watch_session_comparison) and args.material != "Feature":
        parser.error("resource diagnostic modes require --material Feature")
    if args.include_error_text and not (args.license_resource_probe or args.license_resource_comparison):
        parser.error("--include-error-text requires a license resource diagnostic mode")
    library_path = args.library or args.session.parent / "library.json"
    try:
        _title(args.title)
        _check_output(args.output, args.session, library_path)
        session = login.load_session(args.session)
        login.report("session", result="loaded", source="existing_mac_device_registration")
        api = login.Transport()
        if session.expires_at <= time.time() + 60:
            login.refresh_session(api, session)
            login.save_session(args.session, session)
        login.read_marketplace(api, session)
        login.save_session(args.session, session)
        if session.marketplace != login.MARKETPLACE_DE:
            raise login.FlowError("playback_selection", "marketplace_not_de")
        item, source = _library_selection(api, session, args.session, library_path, args.title)
        document = {
            "schema_version": 1, "scope": REPORT_SCOPE, "read_only": True,
            "session_source": "existing_mac_device_registration",
            "session_note": "separate_registration_from_tvos",
            "marketplace": session.marketplace, "retrieved_at": int(time.time()),
            "selection": {"title": _title(item["title"]), "content_type": item["contentType"],
                          "id_source": item.get("id_source") if item.get("id_source") in
                          {"catalogId", "compactGti", "titleId", "linkAction.titleId", "id", "asin"} else "unclassified",
                          "unique_match": True, "library_source": source},
            "materials": [],
        }
        if args.detail_metadata:
            result = inspect_detail(api, session, args.session, item)
            document["detail"] = result
            login.report("title_detail", result=result["result"], http=result["http_status"])
        elif args.watch_session_comparison:
            reports, comparison = inspect_watch_session_comparison(api, session, args.session, item)
            document["materials"] = reports
            document["watch_session_comparison"] = comparison
            login.report("watch_session_comparison", result=comparison["result"])
        elif args.license_resource_comparison:
            reports, comparison = inspect_license_comparison(
                api, session, args.session, item, include_error_text=args.include_error_text)
            document["materials"] = reports
            document["comparison"] = comparison
            login.report("license_resource_comparison", result=comparison["result"])
        else:
            media = None if args.certificate_resource or args.license_resource_probe else MediaTransport()
            materials = ("Feature", "Trailer") if args.material == "both" else (args.material,)
            for material in materials:
                result = inspect_material(api, media, session, args.session, item, material,
                                          certificate_resource=args.certificate_resource,
                                          license_resource_probe=args.license_resource_probe,
                                          include_error_text=args.include_error_text,
                                          master_only=args.master_only)
                document["materials"].append(result)
                login.report("playback_inspect", material=material, result=result["result"],
                             http=result["resources"]["http_status"])
        _check_output(args.output, args.session, library_path)
        login.save_private_json(args.output, document)
        login.report("playback_inspect", result="diagnostic_read_completed",
                     path=json.dumps(str(args.output), ensure_ascii=False))
        return 0
    except login.FlowError as error:
        login.report(error.stage, result=error.reason)
        return 1
    except (KeyboardInterrupt, EOFError):
        login.report("playback_inspect", result="cancelled")
        return 130
    except OSError:
        login.report("playback_inspect", result="local_io_failed")
        return 1


if __name__ == "__main__":
    raise SystemExit(main())

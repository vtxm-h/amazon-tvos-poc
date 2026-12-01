#!/usr/bin/env python3
"""Local ScriptGod-compatible device login experiment; Python 3.9+, stdlib only.

Derived from ScriptGod1337/amazon-vod-fireos at
01d93d5d63a8795814a77299890abb601b7c131a (MIT; see SCRIPTGOD_LICENSE.txt).
Credentials are entered locally. Diagnostics never contain entire response bodies,
redirect query strings, passwords, authorization codes or bearer tokens.
"""
from __future__ import annotations

import argparse
import base64
import getpass
import hashlib
import http.cookiejar
import json
import os
import re
import secrets
import stat
import sys
import tempfile
import time
import urllib.error
import urllib.parse
import urllib.request
import uuid
from dataclasses import asdict, dataclass, field
from html.parser import HTMLParser
from pathlib import Path


PROFILE = "scriptgod-shield-01d93d5"
DEVICE_TYPE = "A43PXU4ZN2AL1"
CLIENT_SUFFIX = "#A1MPSLFC7L5AFK"
APP_NAME = "com.amazon.avod.thirdpartyclient"
APP_VERSION = "296016847"
DEVICE_MODEL = "mdarcy/nvidia/SHIELD Android TV"
OS_VERSION = "NVIDIA/mdarcy/mdarcy:11/RQ1A.210105.003/7094531_2971.7725:user/release-keys"
USER_AGENT = "Dalvik/2.1.0 (Linux; U; Android 11; SHIELD Android TV RQ1A.210105.003)"
LOGIN_HOSTS = {"www.amazon.com", "amazon.com", "www.amazon.de", "amazon.de"}
API_HOSTS = {"api.amazon.com", "api.amazon.de", "atv-ps.amazon.com", "atv-ps-eu.amazon.de"}
MARKETPLACE_DE = "A1PA6795UKMFR9"
STARTUP_URL = "https://atv-ps.amazon.com/cdp/usage/v3/GetAppStartupConfig"
LIBRARY_BASE = "https://atv-ps-eu.amazon.de/cdp/mobile/getDataByTransform/v1/dv-android/library/"
LIBRARY_PAGE_SIZE = 20
CATALOG_TRANSFORM_PREFIXES = (
    "/cdp/mobile/getDataByTransform/v1/",
    "/cdp/switchblade/android/getDataByJvmTransform/v1/",
)
SUPPORTED_LOCALES = "da_DK,de_DE,en_US,en_GB,es_ES,fr_FR,it_IT,ja_JP,ko_KR,nl_NL,pl_PL,pt_BR,pt_PT,ru_RU,sv_SE,tr_TR,zh_CN,zh_TW"
BASE_HEADERS = {"User-Agent": USER_AGENT, "Accept-Charset": "utf-8"}
LOGIN_HEADERS = {
    **BASE_HEADERS, "X-Requested-With": APP_NAME, "x-gasc-enabled": "true",
    "Accept": "text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8",
    "Accept-Language": "en-US,en;q=0.9", "Upgrade-Insecure-Requests": "1",
}


class FlowError(Exception):
    """Only fixed, non-sensitive diagnostic codes may be used here."""

    def __init__(self, stage: str, reason: str):
        super().__init__(reason)
        self.stage, self.reason = stage, reason


def report(operation: str, **fields) -> None:
    print(" ".join([f"operation={operation}"] + [f"{k}={v}" for k, v in fields.items()]), flush=True)


def checked_url(url: str, hosts: set[str], stage: str) -> str:
    try:
        parts = urllib.parse.urlsplit(url)
        valid = (parts.scheme == "https" and parts.hostname in hosts
                 and parts.port in (None, 443) and parts.username is None
                 and parts.password is None and not any(ord(c) < 33 for c in url))
    except ValueError:
        valid = False
    if not valid:
        raise FlowError(stage, "unexpected_destination")
    return url


def b64url(data: bytes) -> str:
    return base64.urlsafe_b64encode(data).rstrip(b"=").decode("ascii")


@dataclass(frozen=True, repr=False)
class Identity:
    device_id: str
    verifier: str

    @classmethod
    def fresh(cls) -> Identity:
        return cls(uuid.uuid4().hex, b64url(secrets.token_bytes(32)))

    @property
    def client_id(self) -> str:
        return (self.device_id + CLIENT_SUFFIX).encode("utf-8").hex()

    @property
    def challenge(self) -> str:
        return b64url(hashlib.sha256(self.verifier.encode("ascii")).digest())


def device_data(device_id: str) -> dict:
    return {
        "domain": "DeviceLegacy", "device_type": DEVICE_TYPE, "device_serial": device_id,
        "app_name": APP_NAME, "app_version": APP_VERSION,
        "device_model": DEVICE_MODEL, "os_version": OS_VERSION,
    }


def signin_url(identity: Identity) -> str:
    query = {
        "openid.assoc_handle": "amzn_piv_android_v2_us",
        "openid.return_to": "https://www.amazon.com/ap/maplanding",
        "openid.oa2.response_type": "code", "openid.oa2.code_challenge_method": "S256",
        "openid.oa2.code_challenge": identity.challenge, "pageId": "amzn_dv_ios_blue",
        "openid.ns.oa2": "http://www.amazon.com/ap/ext/oauth/2",
        "openid.oa2.client_id": "device:" + identity.client_id,
        "openid.ns.pape": "http://specs.openid.net/extensions/pape/1.0",
        "openid.oa2.scope": "device_auth_access", "openid.mode": "checkid_setup",
        "openid.identity": "http://specs.openid.net/auth/2.0/identifier_select",
        "openid.ns": "http://specs.openid.net/auth/2.0", "accountStatusPolicy": "P1",
        "openid.claimed_id": "http://specs.openid.net/auth/2.0/identifier_select",
        "language": "en_US", "disableLoginPrepopulate": "0", "openid.pape.max_auth_age": "0",
    }
    return "https://www.amazon.com/ap/signin?" + urllib.parse.urlencode(query)


def registration_payload(identity: Identity, code: str) -> dict:
    return {
        "auth_data": {"client_id": identity.client_id, "authorization_code": code,
                      "code_verifier": identity.verifier, "code_algorithm": "SHA-256",
                      "client_domain": "DeviceLegacy"},
        "registration_data": device_data(identity.device_id),
        "requested_token_type": ["bearer", "website_cookies"],
        "requested_extensions": ["device_info", "customer_info"],
        "cookies": {"domain": ".amazon.com", "website_cookies": []},
    }


@dataclass(repr=False)
class Response:
    status: int
    headers: dict
    body: bytes
    url: str


class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        return None


class Transport:
    def __init__(self):
        self.cookies = http.cookiejar.CookieJar()
        self.opener = urllib.request.build_opener(
            urllib.request.HTTPCookieProcessor(self.cookies), NoRedirect())

    def seed_login_cookies(self) -> None:
        metadata = {
            "device_registration_data": {"software_version": "130050002"},
            "app_identifier": {
                "package": APP_NAME,
                "SHA-256": ["2f19adeb284eb36f7f07786152b9a1d14b21653203ad0b04ebbf9c73ab6d7625"],
                "app_version": "351003955", "app_version_name": "3.0.351.3955",
                "app_sms_hash": "e0kK4QFSWp0", "map_version": "MAPAndroidLib-1.3.14913.0",
            },
            "app_info": {"auto_pv": 0, "auto_pv_with_smsretriever": 0,
                         "smartlock_supported": 0, "permission_runtime_grant": 0},
        }
        values = {"frc": base64.b64encode(secrets.token_bytes(313)).decode("ascii"),
                  "map-md": base64.b64encode(json.dumps(metadata).encode()).decode("ascii"), "sid": ""}
        for name, value in values.items():
            self.cookies.set_cookie(http.cookiejar.Cookie(
                0, name, value, None, False, ".amazon.com", True, True, "/", True,
                True, int(time.time()) + 86400, False, None, None, {}, False))

    def request(self, stage: str, method: str, url: str, headers=None, data=None) -> Response:
        checked_url(url, LOGIN_HOSTS | API_HOSTS, stage)
        request = urllib.request.Request(url, data=data, headers=headers or {}, method=method)
        try:
            try:
                response = self.opener.open(request, timeout=30)
            except urllib.error.HTTPError as error:
                response = error
            with response:
                body = response.read(4 * 1024 * 1024 + 1)
                if len(body) > 4 * 1024 * 1024:
                    raise FlowError(stage, "response_too_large")
                report(stage, http=response.code)
                return Response(response.code, dict(response.headers.items()), body, url)
        except (urllib.error.URLError, OSError, ValueError):
            raise FlowError(stage, "transport_failed") from None


@dataclass(repr=False)
class Form:
    attrs: dict
    values: dict = field(default_factory=dict)
    controls: dict = field(default_factory=dict)
    hidden: bool = False


class Forms(HTMLParser):
    VOID_TAGS = {"area", "base", "br", "col", "embed", "hr", "img", "input", "link", "meta", "param", "source", "track", "wbr"}

    def __init__(self, body: bytes):
        super().__init__(convert_charrefs=True)
        self.forms: list[Form] = []
        self.authorization_codes: set[str] = set()
        self.current = None
        self.captcha = False
        self.elements: list[tuple[str, bool, bool]] = []
        self.error_text: list[str] = []
        self.feed(body.decode("utf-8", errors="replace"))

    def handle_starttag(self, tag, attrs):
        attrs = dict(attrs)
        parent_hidden = self.elements[-1][1] if self.elements else False
        parent_error = self.elements[-1][2] if self.elements else False
        classes = set((attrs.get("class") or "").split())
        style = re.sub(r"\s+", "", attrs.get("style") or "").lower()
        hidden = (parent_hidden or "hidden" in attrs or attrs.get("aria-hidden", "").lower() == "true"
                  or bool(classes & {"aok-hidden", "a-hidden", "aok-invisible"})
                  or "display:none" in style or "visibility:hidden" in style
                  or tag in {"script", "style", "template", "noscript"})
        in_error = (parent_error or attrs.get("id") in {
            "auth-error-message-box", "auth-error-message-id", "ap_error_page_message",
        })
        if tag not in self.VOID_TAGS:
            self.elements.append((tag, hidden, in_error))
        marker = " ".join(str(attrs.get(k, "")) for k in ("id", "name", "src", "action")).lower()
        if not hidden and tag in {"input", "img", "form"} and "captcha" in marker:
            self.captcha = True
        if tag == "form":
            self.current = Form(attrs, hidden=hidden)
            self.forms.append(self.current)
        if (tag == "input" and attrs.get("type", "").lower() == "hidden"
                and attrs.get("name") in {"openid.oa2.authorization_code", "authorization_code"}
                and attrs.get("value")):
            self.authorization_codes.add(attrs["value"])
        if tag == "input" and self.current is not None and attrs.get("name"):
            name, kind = attrs["name"], attrs.get("type", "text").lower()
            if not hidden and "disabled" not in attrs:
                self.current.controls[name] = kind
            if "disabled" not in attrs and kind not in {"submit", "button", "image", "file", "reset"}:
                if kind not in {"checkbox", "radio"} or "checked" in attrs:
                    self.current.values[name] = attrs.get("value") or ""

    def handle_endtag(self, tag):
        if tag == "form":
            self.current = None
        for index in range(len(self.elements) - 1, -1, -1):
            if self.elements[index][0] == tag:
                del self.elements[index:]
                break

    def handle_startendtag(self, tag, attrs):
        self.handle_starttag(tag, attrs)
        if tag not in self.VOID_TAGS:
            self.handle_endtag(tag)

    def handle_data(self, data):
        if self.elements and self.elements[-1][2] and not self.elements[-1][1] and data.strip():
            self.error_text.append(data.strip())


def visible_login_hint(page: Forms, sensitive: list[str]) -> str:
    """Only visible error text; redact inputs before truncating or printing."""
    text = " ".join(page.error_text)
    values = sensitive + [value for form in page.forms for value in form.values.values() if len(value) >= 6]
    for value in sorted(set(filter(None, values)), key=len, reverse=True):
        text = text.replace(value, "[redacted]")
    text = re.sub(r"(?i)\b[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}\b", "[email]", text)
    text = re.sub(r"(?i)https?://\S+", "[url]", text)
    text = re.sub(r"\b\d{6,}\b", "[number]", text)
    text = re.sub(r"[A-Za-z0-9_+./|=-]{24,}", "[identifier]", text)
    return " ".join(text.split())[:400]


def auth_code(url: str) -> str | None:
    checked_url(url, LOGIN_HOSTS, "login_redirect")
    parsed = urllib.parse.urlsplit(url)
    values = urllib.parse.parse_qs(parsed.query).get("openid.oa2.authorization_code", [])
    if values and parsed.path == "/ap/maplanding" and len(values) == 1:
        return values[0]
    return None


def login_exchange(transport, identity: Identity, email: str, password: str, ask_otp) -> str:
    transport.seed_login_cookies()
    url, method, data = signin_url(identity), "GET", None
    headers = dict(LOGIN_HEADERS)
    password_sent, email_sent, mfa_count = False, False, 0
    sensitive = [email, password, identity.device_id, identity.client_id, identity.verifier, identity.challenge]
    for _ in range(24):
        code = auth_code(url)
        if code:
            return code
        response = transport.request("signin" if method == "GET" else "login_form", method, url, headers, data)
        location = next((v for k, v in response.headers.items() if k.lower() == "location"), None)
        if response.status in {301, 302, 303, 307, 308} and location:
            next_url = checked_url(urllib.parse.urljoin(url, location), LOGIN_HOSTS, "login_redirect")
            if response.status in {307, 308} and method == "POST":
                if urllib.parse.urlsplit(next_url).netloc != urllib.parse.urlsplit(url).netloc:
                    raise FlowError("login_redirect", "credential_redirect_changed_origin")
            else:
                method, data, headers = "GET", None, dict(LOGIN_HEADERS)
            url = next_url
            continue
        if response.status != 200:
            raise FlowError("login", "http_error")
        page = Forms(response.body)
        if len(page.authorization_codes) == 1:
            return next(iter(page.authorization_codes))
        if page.authorization_codes:
            raise FlowError("login", "ambiguous_authorization_code")
        if page.captcha:
            raise FlowError("login", "captcha_requires_interactive_browser")
        otp_form = next((f for f in page.forms if not f.hidden and f.controls.get("otpCode") not in (None, "hidden")), None)
        signin_candidates = [f for f in page.forms if not f.hidden and any(
            f.controls.get(name) not in (None, "hidden") for name in ("email", "password"))]
        # Match the reference's signIn form before considering an email-first variant.
        signin_form = next((f for f in signin_candidates if f.attrs.get("name") == "signIn"), None)
        if signin_form is None:
            signin_form = next((f for f in signin_candidates if not {"customerName", "passwordCheck"} & f.controls.keys()), None)
        first_credential_form = signin_form is not None and not email_sent and not password_sent
        report("login_page", step="mfa" if otp_form is not None else "credentials" if signin_form is not None else "unknown",
               error_hint="yes" if page.error_text else "no",
               phase="after_submission" if email_sent or password_sent else "before_submission")
        # The first GET contains validation templates. As in ScriptGod, submit a
        # usable sign-in form once before interpreting its response as rejection.
        if page.error_text and not first_credential_form:
            report("login", amazon_message=json.dumps(visible_login_hint(page, sensitive), ensure_ascii=True))
            # Like ScriptGod: an active MFA form takes precedence over a generic error.
            if otp_form is None:
                raise FlowError("login", "amazon_login_error")
        if otp_form is not None:
            mfa_count += 1
            if mfa_count > 3:
                raise FlowError("login", "mfa_limit")
            form = otp_form
            values = dict(form.values)
            values["otpCode"] = ask_otp().strip()
            sensitive.append(values["otpCode"])
            values["rememberDevice"] = ""
            if not values["otpCode"]:
                raise FlowError("login", "empty_mfa_code")
        elif signin_form is not None:
            form = signin_form
            values = dict(form.values)
            if "password" in form.controls:
                if password_sent:
                    raise FlowError("login", "password_form_returned")
                values["password"] = password
                password_sent = True
            elif email_sent:
                raise FlowError("login", "email_form_returned")
            values["email"] = email
            values.setdefault("create", "0")
            values.setdefault("metadata1", "")
            email_sent = True
        else:
            raise FlowError("login", "unrecognized_login_step")
        target = checked_url(urllib.parse.urljoin(url, form.attrs.get("action") or url), LOGIN_HOSTS, "login_form")
        if form.attrs.get("method", "get").lower() != "post":
            raise FlowError("login_form", "unexpected_form_method")
        # A query may contain one-time login data; keep it out of diagnostics.
        headers = {**LOGIN_HEADERS, "Content-Type": "application/x-www-form-urlencoded",
                   "Origin": "https://" + urllib.parse.urlsplit(target).netloc, "Referer": url}
        url, method, data = target, "POST", urllib.parse.urlencode(values).encode("utf-8")
    raise FlowError("login", "step_limit")


def known_error_code(body: bytes) -> str:
    # Never print an arbitrary message, identifier or entire server response.
    known = {"invalid_grant", "invalid_request", "invalid_client", "invalid_scope", "access_denied",
             "unauthorized_client", "invalidvalue", "invalidparameter", "invalidrequest", "invalidtoken",
             "invalidclient", "invaliddevicetype", "missingparameter", "missingrequiredparameter",
             "invalid_code", "invalid_token", "invalid_device", "too_many_requests", "server_error"}
    try:
        envelope = json.loads(body)
        if not isinstance(envelope, dict):
            return "unclassified"
        inner = envelope.get("response", envelope)
        error = inner.get("error") if isinstance(inner, dict) else None
        values = [error] if isinstance(error, str) else [error.get("code"), error.get("type")] if isinstance(error, dict) else []
        return next((value.lower() for value in values if isinstance(value, str) and value.lower() in known), "unclassified")
    except (ValueError, UnicodeError):
        return "unclassified"


def json_response(response: Response, stage: str) -> dict:
    if not 200 <= response.status < 300:
        report(stage, amazon_error=known_error_code(response.body))
        raise FlowError(stage, "http_error")
    try:
        result = json.loads(response.body)
    except (ValueError, UnicodeError):
        raise FlowError(stage, "invalid_json") from None
    if not isinstance(result, dict):
        raise FlowError(stage, "invalid_response")
    return result


def positive_seconds(value, stage: str) -> int:
    if isinstance(value, bool) or not re.fullmatch(r"[0-9]+", str(value)) or int(value) <= 0:
        raise FlowError(stage, "invalid_expiry")
    return int(value)


def token_value(value, stage: str) -> str:
    if not isinstance(value, str) or not value or any(ord(c) < 33 or ord(c) > 126 for c in value):
        raise FlowError(stage, "invalid_token_response")
    return value


@dataclass(repr=False)
class DeviceSession:
    access_token: str
    refresh_token: str
    device_id: str
    expires_in: int
    expires_at: int
    schema_version: int = 1
    profile: str = PROFILE
    device_type: str = DEVICE_TYPE
    signin_domain: str = "amazon.com"
    marketplace: str | None = None


def register_device(transport, identity: Identity, code: str) -> DeviceSession:
    headers = {**LOGIN_HEADERS, "Accept": "application/json", "Content-Type": "application/json",
               "x-amzn-identity-auth-domain": "api.amazon.com", "x-amzn-requestid": uuid.uuid4().hex}
    response = transport.request("register", "POST", "https://api.amazon.com/auth/register",
                                 headers, json.dumps(registration_payload(identity, code)).encode())
    result = json_response(response, "register")
    try:
        bearer = result["response"]["success"]["tokens"]["bearer"]
        expires = positive_seconds(bearer["expires_in"], "register")
        return DeviceSession(token_value(bearer["access_token"], "register"),
                             token_value(bearer["refresh_token"], "register"), identity.device_id,
                             expires, int(time.time()) + expires)
    except (KeyError, TypeError):
        raise FlowError("register", "missing_bearer_tokens") from None


def refresh_session(transport, session: DeviceSession) -> None:
    domain = "api." + session.signin_domain
    headers = {**BASE_HEADERS, "Accept-Language": "en-US", "Content-Type": "application/x-www-form-urlencoded",
               "x-amzn-identity-auth-domain": domain, "x-amzn-requestid": uuid.uuid4().hex}
    payload = {**device_data(session.device_id), "source_token_type": "refresh_token",
               "requested_token_type": "access_token", "source_token": session.refresh_token}
    response = transport.request("refresh", "POST", f"https://{domain}/auth/token", headers,
                                 urllib.parse.urlencode(payload).encode())
    result = json_response(response, "refresh")
    access = token_value(result.get("access_token"), "refresh")
    expires = positive_seconds(result.get("expires_in"), "refresh")
    # Preserve the registered device and support refresh-token rotation if returned.
    refresh = token_value(result.get("refresh_token", session.refresh_token), "refresh")
    session.access_token, session.refresh_token = access, refresh
    session.expires_in, session.expires_at = expires, int(time.time()) + expires


def read_marketplace(transport, session: DeviceSession) -> None:
    params = {"deviceTypeID": DEVICE_TYPE, "deviceID": session.device_id, "firmware": "1",
              "version": "1", "supportedLocales": SUPPORTED_LOCALES, "format": "json"}
    headers = {**BASE_HEADERS, "X-Requested-With": APP_NAME, "Accept": "application/json",
               "Authorization": "Bearer " + session.access_token}
    result = json_response(transport.request("startup", "GET", STARTUP_URL + "?" + urllib.parse.urlencode(params), headers), "startup")
    territory = result.get("territoryConfig")
    marketplace = territory.get("avMarketplace") if isinstance(territory, dict) else None
    if not isinstance(marketplace, str) or not re.fullmatch(r"[A-Z0-9]{6,32}", marketplace):
        raise FlowError("startup", "marketplace_missing")
    session.marketplace = marketplace
    if marketplace == MARKETPLACE_DE:
        session.signin_domain = "amazon.de"
    report("startup", result="marketplace_received", marketplace=marketplace,
           market="DE" if marketplace == MARKETPLACE_DE else "OTHER")


class LibraryContinuation(dict):
    """Private query values plus their server-selected target, never an export."""

    def __init__(self, parameters, api_path=None, page_type="library"):
        super().__init__(parameters)
        self.api_path = api_path
        self.page_type = page_type


def resolve_library_api_path(api_path: str, current_url: str, parameters: dict):
    """Resolve a server path on the existing API host and separate its query."""
    if not isinstance(api_path, str) or not api_path or any(ord(char) < 33 for char in api_path):
        raise FlowError("library", "invalid_pagination_api_path")
    current = urllib.parse.urlsplit(current_url)
    if api_path.startswith("cdp/"):
        api_path = "/" + api_path
    elif api_path.startswith(("dv-android/", "android/")):
        prefix = next((item for item in CATALOG_TRANSFORM_PREFIXES if current.path.startswith(item)), None)
        if prefix is None:
            raise FlowError("library", "unresolved_pagination_api_path")
        api_path = prefix + api_path
    elif re.fullmatch(r"[A-Za-z][A-Za-z0-9_-]*", api_path):
        # A logical API name is not enough to invent an HTTP endpoint.
        raise FlowError("library", "unresolved_pagination_api_path")
    try:
        target = urllib.parse.urljoin(current_url, api_path)
    except ValueError:
        raise FlowError("library", "invalid_pagination_api_path") from None
    checked_url(target, {urllib.parse.urlsplit(LIBRARY_BASE).hostname}, "library")
    parts = urllib.parse.urlsplit(target)
    if not any(parts.path.startswith(prefix) for prefix in CATALOG_TRANSFORM_PREFIXES):
        raise FlowError("library", "unexpected_pagination_api_path")
    decoded_path = urllib.parse.unquote(parts.path)
    if "\\" in decoded_path or any(part in {".", ".."} for part in decoded_path.split("/")):
        raise FlowError("library", "invalid_pagination_api_path")
    query = {}
    for key, value in urllib.parse.parse_qsl(parts.query, keep_blank_values=True):
        if key in query and query[key] != value:
            raise FlowError("library", "conflicting_pagination_query")
        query[key] = value
    for key, value in parameters.items():
        if key in query and query[key] != value:
            raise FlowError("library", "conflicting_pagination_query")
        query[key] = value
    return parts.path, query


def library_request_url(session: DeviceSession, start_index: int = 0,
                        continuation: dict | None = None, page_type: str = "library") -> str:
    if session.marketplace != MARKETPLACE_DE:
        raise FlowError("library", "unsupported_marketplace")
    if start_index < 0:
        raise FlowError("library", "invalid_start_index")
    params = {
        "deviceTypeID": DEVICE_TYPE, "firmware": "fmw:22-app:3.0.351.3955",
        "softwareVersion": "351", "priorityLevel": "2", "format": "json",
        "featureScheme": "mobile-android-features-v13-hdr", "deviceID": session.device_id,
        "version": "1", "screenWidth": "sw1600dp", "osLocale": "de_DE", "uxLocale": "de_DE",
        "supportsPKMZ": "false", "isLiveEventsV2OverrideEnabled": "true",
        "swiftPriorityLevel": "critical", "supportsCategories": "true",
    }
    base, transform = LIBRARY_BASE, "libraryInitial/v2.js"
    server_path = getattr(continuation, "api_path", None)
    if continuation is not None:
        # Replay the server's context without changing this registered device.
        for key, value in continuation.items():
            if key in params and str(value) != params[key]:
                raise FlowError("library", "pagination_context_conflict")
        params.update(continuation)
        page_type = continuation.get("pageType", page_type)
        if server_path is not None:
            origin = urllib.parse.urlsplit(LIBRARY_BASE)
            return urllib.parse.urlunsplit((origin.scheme, origin.netloc, server_path,
                                            urllib.parse.urlencode(params), ""))
        if page_type == "browse":
            base, transform = LIBRARY_BASE.rsplit("library/", 1)[0], "browse/v2/browseInitial.js"
        # pageType is server-owned query context, not a closed endpoint enum.
        # Without a supplied API path, retain the library operation being paged.
    if start_index > 0:
        transform = transform.replace("Initial", "Next")
        params.setdefault("startIndex", str(start_index))
    return base + transform + "?" + urllib.parse.urlencode(params)


def find_library_parameters(node, path=""):
    """Find the pagination action's parameters, including nested pageContext."""
    if isinstance(node, dict):
        if "parameters" in node:
            return node["parameters"], path + ".parameters"
        for key, value in node.items():
            found, location = find_library_parameters(value, path + "." + key)
            if found:
                return found, location
    elif isinstance(node, list):
        for index, value in enumerate(node):
            found, location = find_library_parameters(value, f"{path}[{index}]")
            if found:
                return found, location
    return None, None


def library_continuation(document: dict, start_index: int, page_type: str = "library",
                         current_url: str = LIBRARY_BASE + "libraryInitial/v2.js"):
    """Return private request parameters separately from serializable diagnostics.

    Kodi getPage takes the title group's paginationModel, recursively reads its
    parameters, supplies model.startIndex/model.id only when the index is absent,
    and sets pageSize. No offset is inferred from locally parsed title counts.
    """
    resource = document.get("resource")
    root = resource if isinstance(resource, dict) else document
    root_path = "resource" if isinstance(resource, dict) else "root"
    titles = root.get("titles")
    candidates = []
    if isinstance(titles, list) and titles and isinstance(titles[0], dict):
        candidates.append((root_path + ".titles[0]", titles[0]))
    candidates.append((root_path, root))
    if root is not document:
        candidates.append(("root", document))
    # A single collection is unambiguous. Do not select one cursor from several
    # separately paginated collections and label the others as fully traversed.
    collections = root.get("collections")
    collection_models = [(f"{root_path}.collections[{index}]", item)
                         for index, item in enumerate(collections or [])
                         if isinstance(item, dict) and "paginationModel" in item] if isinstance(collections, list) else []
    present = [(path, node["paginationModel"]) for path, node in candidates if "paginationModel" in node]
    if not present and len(collection_models) > 1:
        return None, {"state": "invalid", "reason": "multiple_pagination_models"}
    if not present:
        present = [(path, node["paginationModel"]) for path, node in collection_models]
    if not present:
        return None, {"state": "absent"}
    path, model = present[0]
    info = {"state": "invalid", "source": path + ".paginationModel"}
    if model is None or model == {}:
        info["state"] = "end"
        return None, info
    if not isinstance(model, dict):
        return None, {**info, "reason": "invalid_pagination_model"}
    info["api_path_present"] = bool(model.get("apiPath"))
    pagination_type = model.get("paginationType")
    if isinstance(pagination_type, str) and re.fullmatch(r"[A-Za-z][A-Za-z0-9_.-]{0,63}", pagination_type):
        info["pagination_type"] = pagination_type
    raw, parameter_path = find_library_parameters(model)
    if parameter_path is not None and not isinstance(raw, dict):
        return None, {**info, "reason": "invalid_pagination_parameters"}
    raw = raw or {}
    info["parameter_keys"] = shape_keys(raw)
    if any(not isinstance(key, str) or not re.fullmatch(r"[A-Za-z_][A-Za-z0-9_.-]{0,63}", key)
           or not isinstance(value, (str, int, float, bool)) for key, value in raw.items()):
        return None, {**info, "reason": "invalid_pagination_parameters"}
    params = {key: str(value).lower() if isinstance(value, bool) else str(value) for key, value in raw.items()}
    api_path = None
    if model.get("apiPath"):
        try:
            api_path, params = resolve_library_api_path(model["apiPath"], current_url, params)
        except FlowError as error:
            # Routing labels are useful to diagnose a symbolic, non-URL target;
            # never emit a full path/query or arbitrary server field contents.
            for key, value in (("api_path_symbol", model["apiPath"]), ("page_type", params.get("pageType"))):
                if isinstance(value, str) and re.fullmatch(r"[A-Za-z][A-Za-z0-9_.-]{0,63}", value):
                    info[key] = value
            return None, {**info, "reason": error.reason}
    if "startIndex" not in params:
        if "startIndex" not in model or not isinstance(model.get("id"), str) or not model["id"]:
            return None, {**info, "reason": "missing_pagination_position"}
        params["startIndex"], params["swiftId"] = str(model["startIndex"]), model["id"]
    if not re.fullmatch(r"[0-9]{1,12}", params["startIndex"]) or int(params["startIndex"]) <= start_index:
        return None, {**info, "reason": "nonadvancing_pagination_position"}
    next_page_type = params.get("pageType", page_type)
    if isinstance(next_page_type, str) and re.fullmatch(r"[A-Za-z][A-Za-z0-9_.-]{0,63}", next_page_type):
        info["page_type"] = next_page_type
    params["pageSize"] = str(LIBRARY_PAGE_SIZE)
    info.update(state="next", parameter_keys=shape_keys(params), next_start_index=int(params["startIndex"]),
                route_source="server_api_path" if api_path else
                             "browse_endpoint" if next_page_type == "browse" else "library_endpoint")
    return LibraryContinuation(params, api_path, next_page_type), info


def library_text(value) -> str | None:
    if isinstance(value, str) and value.strip():
        return value.strip()
    if isinstance(value, int) and not isinstance(value, bool):
        return str(value)
    return None


def library_item(element) -> dict | None:
    if not isinstance(element, dict):
        return None
    model = element["model"] if isinstance(element.get("model"), dict) else element
    title = library_text(model.get("title"))
    link = model.get("linkAction") if isinstance(model.get("linkAction"), dict) else {}
    candidates = [(key, model.get(key)) for key in ("catalogId", "compactGti", "titleId")]
    candidates += [("linkAction.titleId", link.get("titleId"))]
    candidates += [(key, model.get(key)) for key in ("id", "asin")]
    identifiers = {key: value for key, raw in candidates if (value := library_text(raw)) is not None}
    if not title or not identifiers:
        return None
    source_field = next(iter(identifiers))
    item = {"id": identifiers[source_field], "id_source": source_field,
            "identifiers": identifiers, "title": title}
    # Keep original content types and names. Missing metadata stays missing.
    for key in ("contentType", "seasonNumber", "number", "episodeNumber", "showId", "seriesId",
                "showTitleId", "seasonId", "seasonTitleId"):
        value = library_text(model.get(key))
        if value is not None:
            item[key] = value
    if library_text(link.get("seriesTitleId")) is not None:
        item["linkAction.seriesTitleId"] = library_text(link["seriesTitleId"])
    show = model.get("show")
    if isinstance(show, dict) and library_text(show.get("titleId")) is not None:
        item["show.titleId"] = library_text(show["titleId"])
    return item


def shape_keys(value) -> list[str]:
    if not isinstance(value, dict):
        return []
    return sorted(key for key in value if isinstance(key, str)
                  and re.fullmatch(r"[A-Za-z_][A-Za-z0-9_.-]{0,63}", key))[:40]


def report_library_error(response: Response, session: DeviceSession, continuation: dict | None) -> None:
    """Keep useful server error fields, without echoing credentials or request URLs."""
    try:
        envelope = json.loads(response.body)
    except (ValueError, UnicodeError):
        report("library", error_body_format="non_json")
        return
    if not isinstance(envelope, dict):
        return
    nodes = [envelope]
    for node in list(nodes):
        for key in ("response", "resource"):
            if isinstance(node.get(key), dict):
                nodes.append(node[key])
    for node in list(nodes):
        for key in ("error", "metadata"):
            if isinstance(node.get(key), dict):
                nodes.append(node[key])
    sensitive = [session.access_token, session.refresh_token, session.device_id]
    sensitive += [str(value) for key, value in (continuation or {}).items()
                  if key not in {"startIndex", "pageSize", "pageType"} and len(str(value)) >= 4]
    sensitive = {variant for value in sensitive for variant in
                 (value, urllib.parse.quote(value, safe=""), urllib.parse.quote_plus(value, safe=""))}

    def cleaned(value):
        text = value
        for secret in sorted(sensitive, key=len, reverse=True):
            if secret:
                text = text.replace(secret, "[redacted]")
        text = re.sub(r"https?://\S+|[\w.+-]+@[\w.-]+\.[A-Za-z]{2,}|[A-Za-z0-9_+/=-]{40,}", "[redacted]", text)
        return " ".join(text.split())[:400]

    codes = []
    messages = []
    for node in nodes:
        for key in ("code", "type", "errorCode", "errorId", "__type", "error"):
            value = node.get(key)
            if isinstance(value, str) and re.fullmatch(r"[A-Za-z][A-Za-z0-9_.:#-]{0,119}", value):
                codes.append(cleaned(value))
        for key in ("message", "Message", "error_description", "errorMessage"):
            if isinstance(node.get(key), str):
                messages.append(cleaned(node[key]))
    report("library", error_keys=",".join(sorted({key for node in nodes for key in shape_keys(node)})))
    if codes:
        report("library", amazon_error_detail=json.dumps(list(dict.fromkeys(codes))[:3]))
    if messages:
        report("library", amazon_message=json.dumps(" | ".join(dict.fromkeys(messages))[:500], ensure_ascii=False))


def parse_library_page(document: dict, start_index: int, model_observer=None) -> dict:
    resource = document.get("resource")
    root = resource if isinstance(resource, dict) else document
    root_path = "resource" if isinstance(resource, dict) else "root"
    lists = []
    pagination_shapes = []

    def collect_pagination(node, path):
        if not isinstance(node, dict) or "paginationModel" not in node:
            return
        pagination = node["paginationModel"]
        parameters, _ = find_library_parameters(pagination)
        pagination_shapes.append({"path": path + ".paginationModel", "keys": shape_keys(pagination),
                                  "parameter_keys": shape_keys(parameters)})

    def collect(node, path):
        if not isinstance(node, dict):
            return
        collect_pagination(node, path)
        collections = node.get("collections")
        if isinstance(collections, list):
            for index, collection in enumerate(collections):
                if isinstance(collection, dict) and isinstance(collection.get("collectionItemList"), list):
                    lists.append((f"{path}.collections[{index}].collectionItemList", collection["collectionItemList"]))
                collect_pagination(collection, f"{path}.collections[{index}]")
        titles = node.get("titles")
        if isinstance(titles, list):
            direct = []
            for index, group in enumerate(titles):
                if isinstance(group, dict) and isinstance(group.get("collectionItemList"), list):
                    lists.append((f"{path}.titles[{index}].collectionItemList", group["collectionItemList"]))
                else:
                    direct.append(group)
                collect_pagination(group, f"{path}.titles[{index}]")
            if direct or not titles:
                lists.append((path + ".titles", direct))
        for key in ("collectionItemList", "dataWidgetModels", "seasons", "episodes"):
            if isinstance(node.get(key), list):
                lists.append((path + "." + key, node[key]))

    collect(root, root_path)
    if root is not document:
        collect_pagination(document, "root")
    for key in ("selectedSeason", "show"):
        collect(root.get(key), root_path + "." + key)
    entries, list_shapes, seen = [], [], set()
    raw_nodes = parsed_nodes = 0
    empty_marker = False
    for path, nodes in lists:
        raw_nodes += len(nodes)
        model_keys = set()
        list_parsed = 0
        for index, element in enumerate(nodes):
            model = element.get("model", element) if isinstance(element, dict) else None
            if not isinstance(model, dict):
                model = element if isinstance(element, dict) else {}
            if model_observer is not None:
                suffix = ".model" if isinstance(element, dict) and isinstance(element.get("model"), dict) else ""
                model_observer(model, f"{path}[{index}]" + suffix)
            model_keys.update(shape_keys(model))
            if model.get("textType") == "EMPTY_CUSTOMER_LIST":
                empty_marker = True
            item = library_item(element)
            if item is not None:
                parsed_nodes += 1
                list_parsed += 1
                # Deduplicate identical normalized entries only; retain conflicting
                # metadata for an ID rather than silently discarding an edition.
                fingerprint = json.dumps(item, sort_keys=True)
                if fingerprint not in seen:
                    seen.add(fingerprint)
                    entries.append(item)
        list_shapes.append({"path": path, "raw_nodes": len(nodes), "parsed_nodes": list_parsed,
                            "title_bearing": list_parsed > 0, "model_keys": sorted(model_keys)[:60]})

    # Count parse gaps in one primary source family. Mirrored lists and unrelated
    # widgets must not inflate counts. These counts do not determine pagination.
    def source_family(path):
        for rank, name in enumerate(("titles", "collectionItemList", "collections", "dataWidgetModels")):
            prefix = root_path + "." + name
            if path == prefix or path.startswith(prefix + "["):
                return rank, name
        return 4, path.rsplit(".", 1)[0]

    title_lists = [item for item in list_shapes if item["title_bearing"]]
    primary = min((source_family(item["path"]) for item in title_lists), default=None)
    advance_lists = [item for item in list_shapes if primary is not None and source_family(item["path"]) == primary]
    advance_nodes = sum(item["raw_nodes"] for item in advance_lists)
    # An empty widget-only response is not evidence that the library ended.
    content_lists = [item for item in list_shapes if not item["path"].endswith(".dataWidgetModels")]
    recognized_empty = bool(content_lists) and all(item["raw_nodes"] == 0 for item in content_lists)
    if empty_marker and (entries or any(item["raw_nodes"] > 0 for item in content_lists)):
        outcome = "conflicting_library_response"
    elif entries:
        outcome = "page_received"
    elif empty_marker:
        outcome = "empty_customer_list"
    else:
        outcome = "no_parseable_titles"
    return {
        "schema_version": 1, "scope": "single_requested_page", "start_index": start_index,
        "marketplace": MARKETPLACE_DE, "retrieved_at": int(time.time()), "result": outcome,
        "raw_nodes": raw_nodes, "parsed_nodes": parsed_nodes,
        "advance_nodes": advance_nodes,
        "offset_source": primary[1] if primary else None,
        "offset_source_paths": [item["path"] for item in advance_lists],
        "unparsed_source_nodes": sum(item["raw_nodes"] - item["parsed_nodes"] for item in advance_lists),
        "recognized_empty_content_array": recognized_empty,
        "identical_duplicates": parsed_nodes - len(entries),
        "unique_title_ids": len({item["id"] for item in entries}), "items": entries,
        "shape": {"top_level_keys": shape_keys(document), "resource_keys": shape_keys(root),
                  "lists": list_shapes, "pagination_models": pagination_shapes},
    }


def fetch_library_page(transport, session: DeviceSession, start_index: int = 0,
                       continuation: dict | None = None, page_type: str = "library",
                       observer=None, quiet: bool = False):
    headers = {**BASE_HEADERS, "X-Requested-With": APP_NAME, "Accept": "application/json",
               "Authorization": "Bearer " + session.access_token}
    response = transport.request("library", "GET", library_request_url(session, start_index, continuation, page_type), headers)
    if not quiet and not 200 <= response.status < 300:
        report_library_error(response, session, continuation)
    document = json_response(response, "library")
    for node in (document, document.get("resource")):
        if isinstance(node, dict) and isinstance(node.get("metadata"), dict) and "errorId" in node["metadata"]:
            if not quiet:
                report_library_error(response, session, continuation)
            raise FlowError("library", "service_error")
    if observer is not None:
        observer.begin_page(document, start_index)
    page = parse_library_page(document, start_index,
                              observer.observe_model if observer is not None else None)
    next_params, info = library_continuation(document, start_index, page_type, response.url)
    page["continuation"] = info
    # Values remain separate: only page is ever written to the metadata export.
    return page, next_params


def read_library_page(transport, session: DeviceSession, start_index: int = 0) -> dict:
    return fetch_library_page(transport, session, start_index)[0]


def read_all_library_pages(transport, session: DeviceSession, session_path: Path,
                           max_pages: int = 100, observer=None, quiet: bool = False) -> dict:
    """Follow server pagination parameters, preserving partial results on failure.

    The stopping response is recorded. Reaching it does not independently prove
    that Amazon returned a complete, stable snapshot of account entitlements.
    """
    if max_pages < 1:
        raise FlowError("library", "invalid_max_pages")
    started_at = int(time.time())
    entries, pages = [], []
    seen_items, seen_pages = set(), set()
    start_index = 0
    stop_reason, result = "max_pages", "partial"
    total_parsed = 0
    unparsed_source_nodes = 0
    previous_source_paths = set()
    continuation = None
    page_type = "library"
    seen_continuations = set()
    try:
        for number in range(1, max_pages + 1):
            if session.expires_at <= time.time() + 60:
                refresh_session(transport, session)
                save_session(session_path, session)
                report("refresh", result="tokens_saved")
            page, next_params = fetch_library_page(transport, session, start_index, continuation, page_type,
                                                   observer=observer, quiet=quiet)
            summary = {key: value for key, value in page.items() if key != "items"}
            summary["page_number"] = number
            pages.append(summary)
            total_parsed += page["parsed_nodes"]
            unparsed_source_nodes += page["unparsed_source_nodes"]
            for item in page["items"]:
                fingerprint = json.dumps(item, sort_keys=True)
                if fingerprint not in seen_items:
                    seen_items.add(fingerprint)
                    entries.append(item)
            report("library_page", page=number, start_index=start_index, result=page["result"],
                   entries=len(page["items"]), source_nodes=page["advance_nodes"])
            info = page["continuation"]
            if not quiet:
                report("library_pagination", **info)

            if page["result"] == "empty_customer_list":
                if info["state"] in {"next", "invalid"}:
                    stop_reason = "conflicting_empty_pagination"
                else:
                    stop_reason, result = "empty_customer_list", "enumeration_finished"
                break
            # A source observed carrying titles may later be an empty array,
            # including dataWidgetModels, which otherwise is metadata-ambiguous.
            matching_sources = [item for item in page["shape"]["lists"]
                                if item["path"] in previous_source_paths]
            other_content_nonempty = any(item["raw_nodes"] > 0 for item in page["shape"]["lists"]
                                         if not item["path"].endswith(".dataWidgetModels"))
            known_source_empty = (bool(matching_sources) and not other_content_nonempty
                                  and all(item["raw_nodes"] == 0 for item in matching_sources))
            empty_content = (not page["items"] and page["result"] == "no_parseable_titles"
                             and (page["recognized_empty_content_array"] or known_source_empty))
            if empty_content and info["state"] in {"absent", "end"}:
                stop_reason, result = "empty_content_array", "enumeration_finished"
                break
            if page["result"] != "page_received" and not empty_content:
                stop_reason = page["result"]
                break
            page_fingerprint = tuple(sorted({item["id"] for item in page["items"]}))
            if page_fingerprint and page_fingerprint in seen_pages:
                stop_reason = "repeated_page"
                break
            if page_fingerprint:
                seen_pages.add(page_fingerprint)
            if info["state"] == "end" or (info["state"] == "absent" and continuation is not None):
                stop_reason, result = "no_next_pagination_model", "enumeration_finished"
                break
            if next_params is None:
                stop_reason = info.get("reason", "missing_initial_continuation")
                if not quiet:
                    report("library", response_shape=json.dumps(page["shape"], separators=(",", ":")))
                break
            fingerprint = (next_params.api_path, next_params.page_type, tuple(sorted(next_params.items())))
            if fingerprint in seen_continuations:
                stop_reason = "repeated_continuation"
                break
            seen_continuations.add(fingerprint)
            previous_source_paths = set(page["offset_source_paths"])
            continuation = next_params
            start_index = int(next_params["startIndex"])
            page_type = next_params.page_type
    except FlowError as error:
        stop_reason = error.reason
        pages.append({"page_number": len(pages) + 1, "start_index": start_index,
                      "result": "request_failed", "stage": error.stage, "reason": error.reason})
    except (KeyboardInterrupt, EOFError):
        stop_reason = "cancelled"
    except OSError:
        stop_reason = "local_io_failed"

    if result == "enumeration_finished" and unparsed_source_nodes:
        # Finish traversing the response sequence, but do not replace a prior
        # successful export while source rows remain unparsed.
        stop_reason, result = "unparsed_source_entries", "partial"

    type_ids = {}
    for item in entries:
        type_ids.setdefault(item.get("contentType", "unknown"), set()).add(item["id"])
    return {
        "schema_version": 1, "scope": "server_pagination_enumeration", "marketplace": session.marketplace,
        "started_at": started_at, "retrieved_at": int(time.time()),
        "result": result, "stop_reason": stop_reason,
        "pagination_method": "server_pagination_model",
        "snapshot_completeness": "not_independently_verified",
        "max_pages": max_pages, "next_start_index": start_index, "page_count": len(pages),
        "unique_title_ids": len({item["id"] for item in entries}), "entry_count": len(entries),
        "identical_duplicates": total_parsed - len(entries), "unparsed_source_nodes": unparsed_source_nodes,
        "counts_by_content_type": {key: len(ids) for key, ids in sorted(type_ids.items())},
        "items": entries, "pages": pages,
    }


class LibraryVisibilityProbe:
    """Bounded observations, never a hidden-title classifier or an action client.

    Filters follow the response shapes inspected by Sandmann's getFilter:
    filters/refineCollection, categoryGroups/categories, currentlyApplied and
    isSelected. Parameter values are private even when nested in an action.
    """

    MAX_MATCHES = 100
    MAX_FILTERS = 80
    MAX_FIELDS = 80
    FIELD = re.compile(r"[A-Za-z_][A-Za-z0-9_.-]{0,63}\Z")
    PRIVATE_KEY = re.compile(r"token|cookie|secret|password|credential|authorization|signature|"
                             r"session|device.?id|device.?serial|swift.?id|customer|account|email", re.I)
    STATUS_KEY = re.compile(r"state|status|visib|hidden|hide|suppress|archiv|deleted|owned|ownership|"
                            r"purchas|entitle|available|availability|select|applied|playable|allowed|restricted|blocked", re.I)
    FILTER_KEYS = {"refineModel", "filters", "refineCollection", "categoryGroups", "categories"}

    def __init__(self, titles: list[str], session: DeviceSession):
        self.titles = titles
        self.needles = [title.casefold() for title in titles]
        self.session = session
        self.private_values = set()
        self.initial = {"observed": False, "refine_models": [], "filters": [], "capture_truncated": False}
        self.matches = []
        self.matched_models = 0
        self.query_counts = [0 for _ in titles]
        self.page_number = 0
        self.start_index = 0

    def _remember_private(self, node, private=False, depth=0):
        # Walk the complete JSON for secret *redaction*, without retaining it.
        if depth > 30:
            return
        if isinstance(node, dict):
            for key, value in node.items():
                # Ordinary filter/routing values may also be valid public labels.
                # No parameter values are copied into the report in the first place.
                guarded = private or bool(self.PRIVATE_KEY.search(str(key)))
                self._remember_private(value, guarded, depth + 1)
        elif isinstance(node, list):
            for value in node:
                self._remember_private(value, private, depth + 1)
        elif private and isinstance(node, str) and node:
            self.private_values.update((node, urllib.parse.quote(node, safe=""), urllib.parse.quote_plus(node, safe="")))

    def _safe_text(self, value, limit=200):
        if not isinstance(value, str) or not value.strip() or len(value) > limit:
            return None
        if any(ord(char) < 32 or ord(char) == 127 for char in value):
            return None
        if re.search(r"(?i)https?[:%]|://|www\.|[\w.+-]+@[\w.-]+\.[A-Za-z]{2,}", value):
            return None
        if any(value == secret or (len(secret) >= 4 and secret in value) for secret in self.private_values):
            return None
        return value.strip()

    def _keys(self, node):
        if not isinstance(node, dict):
            return []
        return sorted(key for key in node if isinstance(key, str) and self.FIELD.fullmatch(key)
                      and self._safe_text(key, 64) is not None)[:self.MAX_FIELDS]

    def _walk(self, node, path="", depth=0):
        """Inspect model structure only; skip private containers and parameters."""
        if depth > 12:
            return
        if isinstance(node, dict):
            yield path, node
            for key in self._keys(node):
                if key == "parameters" or self.PRIVATE_KEY.search(key):
                    continue
                yield from self._walk(node[key], path + "." + key, depth + 1)
        elif isinstance(node, list):
            for index, value in enumerate(node):
                yield from self._walk(value, f"{path}[{index}]", depth + 1)

    def _parameter_keys(self, node):
        keys = set()
        for _, child in self._walk(node):
            if isinstance(child.get("parameters"), dict):
                keys.update(self._keys(child["parameters"]))
        return sorted(keys)[:self.MAX_FIELDS]

    @staticmethod
    def _value_type(value):
        if value is None:
            return "null"
        if isinstance(value, bool):
            return "boolean"
        if isinstance(value, dict):
            return "object"
        if isinstance(value, list):
            return "array"
        if isinstance(value, str):
            return "string"
        return "number" if isinstance(value, (int, float)) else "other"

    def _statuses(self, node):
        fields = []

        def collect(value, path="", depth=0):
            if depth > 6 or len(fields) >= self.MAX_FIELDS:
                return
            if isinstance(value, dict):
                for key in self._keys(value):
                    if key == "parameters" or "action" in key.lower() or self.PRIVATE_KEY.search(key):
                        continue
                    child = value[key]
                    location = path + "." + key if path else key
                    if isinstance(child, bool) or self.STATUS_KEY.search(key):
                        observed = {"path": location, "value_type": self._value_type(child)}
                        if isinstance(child, bool) or child is None:
                            observed["value"] = child
                        elif (isinstance(child, str) and re.fullmatch(r"[A-Za-z][A-Za-z _-]{0,47}", child)
                              and self._safe_text(child, 48) is not None):
                            observed["value"] = child
                        elif not isinstance(child, (dict, list)):
                            observed["value_omitted"] = True
                        if not isinstance(child, (dict, list)):
                            fields.append(observed)
                            if len(fields) >= self.MAX_FIELDS:
                                break
                    collect(child, location, depth + 1)
            elif isinstance(value, list):
                for index, child in enumerate(value[:self.MAX_FIELDS]):
                    collect(child, f"{path}[{index}]", depth + 1)

        collect(node)
        return fields

    def _action_shape(self, action):
        shape = {"value_type": self._value_type(action), "keys": self._keys(action),
                 "parameter_keys": self._parameter_keys(action)}
        nodes = []
        for path, child in self._walk(action):
            if len(nodes) == 20:
                shape["structure_truncated"] = True
                break
            nodes.append({"path": path or ".", "keys": self._keys(child)})
        shape["structure"] = nodes
        return shape

    def begin_page(self, document, start_index):
        self.page_number += 1
        self.start_index = start_index
        for secret in (self.session.access_token, self.session.refresh_token, self.session.device_id):
            self._remember_private(secret, True)
        self._remember_private(document)
        if self.page_number != 1:
            return
        root = document.get("resource") if isinstance(document.get("resource"), dict) else document
        self.initial.update(observed=True, top_level_keys=self._keys(document), resource_keys=self._keys(root))
        for path, node in self._walk(document, "root"):
            if path.endswith(".refineModel"):
                if len(self.initial["refine_models"]) < 20:
                    self.initial["refine_models"].append({"path": path, "keys": self._keys(node),
                        "parameter_keys": self._parameter_keys(node), "observed_flags": self._statuses(node)})
                else:
                    self.initial["capture_truncated"] = True
            parts = re.sub(r"\[\d+\]", "", path).split(".")
            if not any(key in self.FILTER_KEYS for key in parts):
                continue
            labels = {key: text for key in ("text", "label", "title", "name")
                      if (text := self._safe_text(node.get(key))) is not None}
            if not labels:
                continue
            if len(self.initial["filters"]) == self.MAX_FILTERS:
                self.initial["capture_truncated"] = True
                continue
            flags = {key: node[key] for key in ("currentlyApplied", "isSelected", "selected")
                     if isinstance(node.get(key), bool)}
            self.initial["filters"].append({"path": path, "labels": labels, "keys": self._keys(node),
                "selection_flags": flags, "parameter_keys": self._parameter_keys(node)})

    def observe_model(self, model, source):
        title = model.get("title")
        if not isinstance(title, str):
            return
        matching = [index for index, needle in enumerate(self.needles) if needle in title.casefold()]
        if not matching:
            return
        self.matched_models += 1
        for index in matching:
            self.query_counts[index] += 1
        if len(self.matches) == self.MAX_MATCHES:
            return
        record = {"page_number": self.page_number, "start_index": self.start_index, "source": source,
                  "match_title_indexes": matching, "model_keys": self._keys(model),
                  "observed_status_fields": self._statuses(model),
                  "remove_action_present": "removeAction" in model}
        title = self._safe_text(title)
        if title is not None:
            record["title"] = title
        identifiers = {}
        for key in ("catalogId", "compactGti", "titleId", "id", "asin"):
            value = self._safe_text(model.get(key), 160)
            if value is not None and re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9._:-]{0,159}", value):
                identifiers[key] = value
        link = model.get("linkAction")
        if isinstance(link, dict):
            value = self._safe_text(link.get("titleId"), 160)
            if value is not None and re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9._:-]{0,159}", value):
                identifiers["linkAction.titleId"] = value
        record["identifiers"] = identifiers
        content_type = self._safe_text(model.get("contentType"), 48)
        if content_type is not None and re.fullmatch(r"[A-Za-z][A-Za-z_ -]{0,47}", content_type):
            record["contentType"] = content_type
        record["actions"] = {key: self._action_shape(model[key]) for key in self._keys(model)
                             if "action" in key.lower() and not self.PRIVATE_KEY.search(key)}
        self.matches.append(record)

    def result(self, traversal):
        summary_keys = ("result", "stop_reason", "pagination_method", "snapshot_completeness", "max_pages",
                        "page_count", "unique_title_ids", "entry_count", "unparsed_source_nodes")
        document = {"schema_version": 1, "scope": "library_visibility_diagnostic", "read_only": True,
                    "retrieved_at": int(time.time()), "match_mode": "casefold_substring",
                    "match_titles": self.titles, "model_observations_by_match_title": self.query_counts,
                    "traversal": {key: traversal[key] for key in summary_keys},
                    "pages_observed": self.page_number, "initial_response": self.initial,
                    "matching_model_observations": self.matched_models, "matches": self.matches,
                    "matches_truncated": self.matched_models > len(self.matches),
                    "limits": {"matching_models": self.MAX_MATCHES, "initial_filters": self.MAX_FILTERS,
                               "keys_and_status_fields_per_model": self.MAX_FIELDS},
                    "interpretation": {"hidden_state": "not_inferred",
                        "remove_action": "action_presence_is_not_hidden_state",
                        "missing_match": "not_observed_in_the_pages_read",
                        "source_values": "observations_only_no_verified_visibility_contract"}}

        def scrub(value):
            # A later page may identify a private value also encountered earlier.
            if isinstance(value, str):
                return value if self._safe_text(value, 2000) is not None else "[redacted]"
            if isinstance(value, list):
                return [scrub(child) for child in value]
            if isinstance(value, dict):
                return {key: scrub(child) for key, child in value.items()}
            return value

        # Keep the fixed report envelope stable, including the scope used when
        # safely replacing an earlier report. Only source-derived text needs this
        # final pass for private values first encountered on a later page.
        for key in ("match_titles", "initial_response", "matches"):
            document[key] = scrub(document[key])
        return document


def check_visibility_output(path: Path, session_path: Path) -> None:
    """Only replace this probe's own report, never a session or catalog export."""
    if path.resolve() == session_path.resolve() or (path.exists() and session_path.exists()
                                                   and path.samefile(session_path)):
        raise FlowError("library_visibility", "output_conflicts_with_session")
    if re.fullmatch(r"library(?:\.partial|-page-\d+)?\.json", path.name, re.I):
        raise FlowError("library_visibility", "output_conflicts_with_library_export")
    if path.is_symlink():
        raise FlowError("library_visibility", "output_must_be_regular_file")
    if path.exists():
        try:
            if not path.is_file() or path.stat().st_size > 2 * 1024 * 1024:
                raise ValueError
            previous = json.loads(path.read_text(encoding="utf-8"))
            if (not isinstance(previous, dict) or previous.get("scope") != "library_visibility_diagnostic"
                    or any(key in previous for key in ("access_token", "refresh_token", "device_id", "items"))):
                raise ValueError
        except (ValueError, UnicodeError):
            raise FlowError("library_visibility", "output_is_not_a_visibility_report") from None


def default_session_path() -> Path:
    if sys.platform == "darwin":
        return Path.home() / "Library/Application Support/PrimeTVPOC/device-session.json"
    return Path(os.environ.get("XDG_STATE_HOME", str(Path.home() / ".local/state"))) / "prime-tvos-poc/device-session.json"


def save_private_json(path: Path, document: dict) -> None:
    path.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
    fd, temporary = tempfile.mkstemp(prefix=".device-session-", dir=path.parent)
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as file:
            os.fchmod(file.fileno(), 0o600)
            json.dump(document, file, indent=2, ensure_ascii=False)
            file.write("\n")
            file.flush()
            os.fsync(file.fileno())
        os.replace(temporary, path)
    finally:
        if os.path.exists(temporary):
            os.unlink(temporary)


def save_session(path: Path, session: DeviceSession) -> None:
    save_private_json(path, asdict(session))


def load_session(path: Path) -> DeviceSession:
    try:
        info = path.lstat()
        if not stat.S_ISREG(info.st_mode) or info.st_mode & 0o077:
            raise FlowError("session", "session_file_permissions")
        data = json.loads(path.read_text(encoding="utf-8"))
        session = DeviceSession(**data)
    except FileNotFoundError:
        raise FlowError("session", "session_not_found_run_login") from None
    except (TypeError, ValueError, UnicodeError):
        raise FlowError("session", "invalid_session_file") from None
    if (session.schema_version != 1 or session.profile != PROFILE or session.device_type != DEVICE_TYPE
            or session.signin_domain not in {"amazon.com", "amazon.de"}
            or not isinstance(session.device_id, str) or not re.fullmatch(r"[a-f0-9]{32}", session.device_id)):
        raise FlowError("session", "session_profile_mismatch")
    token_value(session.access_token, "session")
    token_value(session.refresh_token, "session")
    session.expires_in = positive_seconds(session.expires_in, "session")
    session.expires_at = positive_seconds(session.expires_at, "session")
    return session


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description="Lokaler Prime-Video-Gerätelogin nach ScriptGod (SHIELD-Profil).")
    parser.add_argument("command", choices=("login", "check", "refresh", "library", "library-all", "library-visibility"))
    parser.add_argument("--session", type=Path, default=default_session_path(), help="Lokale Sitzungsdatei (Standard: außerhalb des Repositorys).")
    parser.add_argument("--replace", action="store_true", help="Bei login ausdrücklich eine neue Gerätesitzung anlegen.")
    parser.add_argument("--start-index", type=int, default=0, help="Bibliotheksseite ab diesem Index; 0 lädt die erste Seite.")
    parser.add_argument("--output", type=Path, help="Zieldatei für Bibliotheksdaten oder den Sichtbarkeitsbericht.")
    parser.add_argument("--max-pages", type=int, default=100, help="Maximale Seitenzahl für library-all/library-visibility (Standard: 100).")
    parser.add_argument("--match-title", action="append", default=[],
                        help="Titelteil für library-visibility; mehrfach möglich, ohne Änderung der Bibliothek.")
    args = parser.parse_args(argv)
    if args.replace and args.command != "login":
        parser.error("--replace ist nur mit login möglich")
    if args.start_index < 0 or (args.command != "library" and args.start_index):
        parser.error("--start-index muss nichtnegativ sein und ist nur mit library möglich")
    if args.output and args.command not in {"library", "library-all", "library-visibility"}:
        parser.error("--output ist nur mit einem Bibliotheksbefehl möglich")
    if args.max_pages < 1 or (args.command not in {"library-all", "library-visibility"} and args.max_pages != 100):
        parser.error("--max-pages muss positiv sein und ist nur mit library-all/library-visibility möglich")
    if args.command == "library-visibility":
        args.match_title = [value.strip() for value in args.match_title]
        if (not args.match_title or len(args.match_title) > 20
                or any(not value or len(value) > 160 or any(ord(char) < 32 or ord(char) == 127 for char in value)
                       for value in args.match_title)):
            parser.error("library-visibility benötigt 1 bis 20 nichtleere --match-title Angaben (je maximal 160 Zeichen)")
    elif args.match_title:
        parser.error("--match-title ist nur mit library-visibility möglich")
    try:
        if args.command == "library-visibility":
            output = args.output or args.session.parent / "visibility-report.json"
            partial_output = output.with_name(output.stem + ".partial" + output.suffix)
            check_visibility_output(output, args.session)
            check_visibility_output(partial_output, args.session)
        transport = Transport()
        registered = False
        if args.command == "login" and (args.replace or not args.session.exists()):
            if not sys.stdin.isatty() or not sys.stderr.isatty():
                raise FlowError("login", "interactive_terminal_required")
            print("Amazon-Geräteanmeldung mit dem SHIELD-Referenzprofil. Passwort wird nicht gespeichert.")
            email = input("Amazon-E-Mail: ").strip()
            password = getpass.getpass("Amazon-Passwort: ")
            if not email or not password:
                raise FlowError("login", "empty_credentials")
            identity = Identity.fresh()
            try:
                code = login_exchange(transport, identity, email, password,
                                      lambda: getpass.getpass("Amazon-MFA-Code: "))
            finally:
                password = None
            session = register_device(transport, identity, code)
            code = None
            save_session(args.session, session)
            registered = True
            report("register", result="tokens_saved")
        else:
            session = load_session(args.session)
            report("session", result="loaded")
        if args.command == "refresh" or session.expires_at <= time.time() + 60:
            refresh_session(transport, session)
            save_session(args.session, session)
            report("refresh", result="tokens_saved")
        read_marketplace(transport, session)
        save_session(args.session, session)
        if args.command == "library-visibility":
            probe = LibraryVisibilityProbe(args.match_title, session)
            library = read_all_library_pages(transport, session, args.session, args.max_pages,
                                             observer=probe, quiet=True)
            finished = library["result"] == "enumeration_finished"
            destination = output if finished else partial_output
            check_visibility_output(destination, args.session)
            visibility = probe.result(library)
            save_private_json(destination, visibility)
            report("library_visibility", result=library["result"], stop_reason=library["stop_reason"],
                   pages=library["page_count"], matching_models=probe.matched_models,
                   captured_models=len(probe.matches), hidden_state="not_inferred")
            report("library_visibility", result="saved", path=json.dumps(str(destination), ensure_ascii=False))
            return 0 if finished else 130 if library["stop_reason"] == "cancelled" else 1
        if args.command == "library-all":
            output = args.output or args.session.parent / "library.json"
            partial_output = output.with_name(output.stem + ".partial" + output.suffix)
            if args.session.resolve() in {output.resolve(), partial_output.resolve()}:
                raise FlowError("library", "output_conflicts_with_session")
            library = read_all_library_pages(transport, session, args.session, args.max_pages)
            finished = library["result"] == "enumeration_finished"
            destination = output if finished else partial_output
            save_private_json(destination, library)
            report("library", result=library["result"], stop_reason=library["stop_reason"],
                   pages=library["page_count"], titles=library["unique_title_ids"],
                   entries=library["entry_count"], unparsed_source_nodes=library["unparsed_source_nodes"])
            report("library", counts_by_content_type=json.dumps(library["counts_by_content_type"], ensure_ascii=False))
            report("library", result="saved", path=json.dumps(str(destination), ensure_ascii=False))
            return 0 if finished else 130 if library["stop_reason"] == "cancelled" else 1
        if args.command == "library":
            output = args.output or args.session.parent / f"library-page-{args.start_index}.json"
            if output.resolve() == args.session.resolve():
                raise FlowError("library", "output_conflicts_with_session")
            page = read_library_page(transport, session, args.start_index)
            save_private_json(output, page)
            report("library", result=page["result"], start_index=args.start_index,
                   titles=page["unique_title_ids"], entries=len(page["items"]), raw_nodes=page["raw_nodes"], scope="page")
            for number, item in enumerate(page["items"][:10], 1):
                report("library_title", number=number, title=json.dumps(item["title"][:200], ensure_ascii=False),
                       content_type=json.dumps(item.get("contentType", "unknown"), ensure_ascii=False))
            report("library", result="saved", path=json.dumps(str(output), ensure_ascii=False))
            if page["result"] not in {"page_received", "empty_customer_list"}:
                report("library", response_keys=",".join(page["shape"]["resource_keys"]))
                raise FlowError("library", page["result"])
            report("experiment", result="library_page_read")
            return 0
        report("experiment", result="registration_and_startup_complete" if registered else "session_check_complete")
        return 0
    except FlowError as error:
        report(error.stage, result=error.reason)
        hints = {
            "captcha_requires_interactive_browser": "Amazon verlangt ein CAPTCHA. Dieser Formularversuch stoppt hier.",
            "unrecognized_login_step": "Amazon zeigt einen hier noch nicht implementierten Anmeldeschritt.",
            "amazon_login_error": "Amazon meldet einen Fehler im Anmeldeformular. Keine automatische Wiederholung.",
            "interactive_terminal_required": "Den Befehl direkt in einem interaktiven Terminal starten.",
        }
        if error.reason in hints:
            print(hints[error.reason], file=sys.stderr)
        return 1
    except (KeyboardInterrupt, EOFError):
        report("experiment", result="cancelled")
        return 130
    except OSError:
        report("experiment", result="local_io_failed")
        return 1


if __name__ == "__main__":
    sys.exit(main())

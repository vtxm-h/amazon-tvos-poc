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
API_HOSTS = {"api.amazon.com", "api.amazon.de", "atv-ps.amazon.com"}
MARKETPLACE_DE = "A1PA6795UKMFR9"
STARTUP_URL = "https://atv-ps.amazon.com/cdp/usage/v3/GetAppStartupConfig"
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


def default_session_path() -> Path:
    if sys.platform == "darwin":
        return Path.home() / "Library/Application Support/PrimeTVPOC/device-session.json"
    return Path(os.environ.get("XDG_STATE_HOME", str(Path.home() / ".local/state"))) / "prime-tvos-poc/device-session.json"


def save_session(path: Path, session: DeviceSession) -> None:
    path.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
    fd, temporary = tempfile.mkstemp(prefix=".device-session-", dir=path.parent)
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as file:
            os.fchmod(file.fileno(), 0o600)
            json.dump(asdict(session), file, indent=2)
            file.write("\n")
            file.flush()
            os.fsync(file.fileno())
        os.replace(temporary, path)
    finally:
        if os.path.exists(temporary):
            os.unlink(temporary)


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
    parser.add_argument("command", choices=("login", "check", "refresh"))
    parser.add_argument("--session", type=Path, default=default_session_path(), help="Lokale Sitzungsdatei (Standard: außerhalb des Repositorys).")
    parser.add_argument("--replace", action="store_true", help="Bei login ausdrücklich eine neue Gerätesitzung anlegen.")
    args = parser.parse_args(argv)
    if args.replace and args.command != "login":
        parser.error("--replace ist nur mit login möglich")
    try:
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

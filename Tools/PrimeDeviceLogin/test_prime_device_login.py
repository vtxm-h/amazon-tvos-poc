"""Offline protocol/secret-handling checks. No request reaches Amazon."""
import contextlib
import io
import json
import os
import stat
import tempfile
import time
import unittest
from pathlib import Path
from unittest.mock import patch
from urllib.parse import parse_qs, urlsplit

import prime_device_login as login


class ScriptedTransport:
    def __init__(self, responses):
        self.responses = list(responses)
        self.requests = []
        self.seeded = False

    def seed_login_cookies(self):
        self.seeded = True

    def request(self, stage, method, url, headers=None, data=None):
        self.requests.append((stage, method, url, headers or {}, data))
        if not self.responses:
            raise AssertionError("Unexpected extra request")
        status, response_headers, body = self.responses.pop(0)
        if isinstance(body, dict):
            body = json.dumps(body)
        return login.Response(status, response_headers, body.encode(), url)


SIGNIN = """<form action='/ap/signin?a=1&amp;b=2' method='post' name='signIn'>
<input value='csrf-secret' name='csrf' type='hidden'>
<input name='email'><input name='password' type='password'></form>"""
MFA = """<form method='post' id='auth-mfa-form' action='/ap/cvf/verify'>
<input type='hidden' name='csrf' value='mfa-csrf'>
<input name='otpCode'><input name='rememberDevice' type='checkbox' value='true'></form>"""
LANDING = "https://www.amazon.com/ap/maplanding?openid.oa2.authorization_code=one-time-code-secret"
BEARER = {"response": {"success": {"tokens": {"bearer": {
    "access_token": "access-token-secret", "refresh_token": "refresh-token-secret", "expires_in": "3600"}}}}}
STARTUP = {"territoryConfig": {"avMarketplace": "A1PA6795UKMFR9"}}


class DeviceLoginChecks(unittest.TestCase):
    def test_pkce_matches_rfc7636_vector_and_identity_is_consistent(self):
        identity = login.Identity("0123456789abcdef0123456789abcdef", "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk")
        self.assertEqual(identity.challenge, "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")
        params = parse_qs(urlsplit(login.signin_url(identity)).query)
        payload = login.registration_payload(identity, "code")
        client = payload["auth_data"]["client_id"]
        self.assertEqual(bytes.fromhex(client).decode(), identity.device_id + "#A1MPSLFC7L5AFK")
        self.assertEqual(params["openid.oa2.client_id"], ["device:" + client])
        self.assertEqual(payload["registration_data"]["device_serial"], identity.device_id)
        self.assertEqual(payload["registration_data"]["device_type"], "A43PXU4ZN2AL1")

    def test_full_mfa_registration_refresh_and_persistence_without_secret_output(self):
        transport = ScriptedTransport([(200, {}, SIGNIN), (200, {}, MFA),
            (302, {"Location": LANDING}, ""), (200, {}, BEARER), (200, {}, STARTUP),
            (200, {}, {"access_token": "renewed-access-secret", "expires_in": 3600,
                        "refresh_token": "rotated-refresh-secret"})])
        identity = login.Identity.fresh()
        output = io.StringIO()
        with contextlib.redirect_stdout(output):
            code = login.login_exchange(transport, identity, "ben@example.test", " password-secret ", lambda: "123456")
            self.assertEqual(code, "one-time-code-secret")
            session = login.register_device(transport, identity, code)
            login.read_marketplace(transport, session)
            login.refresh_session(transport, session)
            with tempfile.TemporaryDirectory() as folder:
                path = Path(folder) / "session.json"
                login.save_session(path, session)
                restored = login.load_session(path)
                self.assertEqual(stat.S_IMODE(path.stat().st_mode), 0o600)
                self.assertEqual(restored.device_id, identity.device_id)
                self.assertEqual(restored.refresh_token, "rotated-refresh-secret")
                self.assertGreater(restored.expires_at, time.time())
        self.assertTrue(transport.seeded)
        self.assertEqual(len(transport.requests), 6)  # Landing code is intercepted, not requested.
        posted = parse_qs(transport.requests[1][4].decode(), keep_blank_values=True)
        self.assertEqual(posted["password"], [" password-secret "])
        self.assertEqual(posted["csrf"], ["csrf-secret"])
        self.assertTrue(transport.requests[1][2].endswith("?a=1&b=2"))
        otp = parse_qs(transport.requests[2][4].decode(), keep_blank_values=True)
        self.assertEqual(otp["otpCode"], ["123456"])
        self.assertEqual(otp["csrf"], ["mfa-csrf"])
        refresh_request = transport.requests[-1]
        self.assertEqual(refresh_request[2], "https://api.amazon.de/auth/token")
        self.assertNotIn("X-Requested-With", refresh_request[3])
        self.assertNotIn("x-gasc-enabled", refresh_request[3])
        refresh_fields = parse_qs(refresh_request[4].decode())
        self.assertEqual(refresh_fields["device_serial"], [identity.device_id])
        self.assertEqual(refresh_fields["source_token"], ["refresh-token-secret"])
        for secret in ("password-secret", "one-time-code-secret", "access-token-secret",
                       "refresh-token-secret", "ben@example.test", "123456", "csrf-secret"):
            self.assertNotIn(secret, output.getvalue())

    def test_credentials_do_not_follow_external_form_or_redirect(self):
        cases = [SIGNIN.replace("/ap/signin?a=1&amp;b=2", "https://amazon.com.evil.test/ap/signin"),
                 SIGNIN.replace("/ap/signin?a=1&amp;b=2", "http://www.amazon.com/ap/signin")]
        for body in cases:
            with self.subTest(body=body):
                transport = ScriptedTransport([(200, {}, body)])
                with self.assertRaises(login.FlowError) as raised:
                    login.login_exchange(transport, login.Identity.fresh(), "email", "password", lambda: "123456")
                self.assertEqual(raised.exception.reason, "unexpected_destination")
                self.assertEqual(len(transport.requests), 1)
        transport = ScriptedTransport([(200, {}, SIGNIN), (307, {"Location": "https://www.amazon.de/ap/signin"}, "")])
        with self.assertRaises(login.FlowError) as raised:
            login.login_exchange(transport, login.Identity.fresh(), "email", "password", lambda: "123456")
        self.assertEqual(raised.exception.reason, "credential_redirect_changed_origin")
        self.assertEqual(len(transport.requests), 2)

    def test_captcha_login_rejection_and_unknown_step_stop_without_retry(self):
        cases = [(["<input name='guess' id='captchacharacters'>"], "captcha_requires_interactive_browser"),
                 ([SIGNIN, "<div id='auth-error-message-box'><ul><li>rejected</li></ul></div>" + SIGNIN], "amazon_login_error"),
                 (["<html>Approve this sign-in elsewhere.</html>"], "unrecognized_login_step")]
        for bodies, reason in cases:
            with self.subTest(reason=reason):
                transport = ScriptedTransport([(200, {}, body) for body in bodies])
                with self.assertRaises(login.FlowError) as raised:
                    login.login_exchange(transport, login.Identity.fresh(), "email", "password", lambda: "123456")
                self.assertEqual(raised.exception.reason, reason)
                self.assertEqual(len(transport.requests), len(bodies))

    def test_initial_validation_templates_reach_password_post_then_totp(self):
        placeholders = """<noscript><div id='auth-error-message-box'>
This site requires JavaScript to function correctly. Please enable JavaScript.</div></noscript>
<div class='a-alert-error'>Enter your name Enter your name pronunciation</div>
<div class='a-alert-error'>Enter your password Passwords must be at least 6 characters.</div>
<div id='auth-mfa-otpcode-missing-alert'>Enter your code</div>"""
        self.assertEqual(login.Forms(placeholders.encode()).error_text, [])
        # Even a preexisting server-error hint on the initial form must not be
        # mistaken for a rejection of credentials which have not yet been sent.
        for extra in ("", "<div id='auth-error-message-box'>There was a problem</div>"):
            with self.subTest(preexisting_hint=bool(extra)):
                transport = ScriptedTransport([(200, {}, placeholders + extra + SIGNIN),
                                              (200, {}, placeholders + MFA),
                                              (302, {"Location": LANDING}, "")])
                output = io.StringIO()
                with contextlib.redirect_stdout(output):
                    result = login.login_exchange(transport, login.Identity.fresh(), "ben@example.test", "password-secret", lambda: "123456")
                self.assertEqual(result, "one-time-code-secret")
                self.assertEqual([r[1] for r in transport.requests], ["GET", "POST", "POST"])
                self.assertIn("step=mfa", output.getvalue())
                self.assertNotIn("amazon_message", output.getvalue())
                fields = [parse_qs(r[4].decode()) for r in transport.requests if r[4]]
                self.assertEqual(sum("password" in f for f in fields), 1)

    def test_hidden_error_does_not_block_totp(self):
        for attribute in ("class='aok-hidden'", "hidden", "aria-hidden='true'", "style='display: none'", "style='visibility:hidden'"):
            with self.subTest(attribute=attribute):
                hidden_error = f"<section {attribute}><div id='auth-error-message-box'>Unused error text</div></section>"
                page = login.Forms((hidden_error + MFA).encode())
                self.assertEqual(page.error_text, [])
                transport = ScriptedTransport([(200, {}, SIGNIN), (200, {}, hidden_error + MFA),
                                              (302, {"Location": LANDING}, "")])
                output = io.StringIO()
                with contextlib.redirect_stdout(output):
                    code = login.login_exchange(transport, login.Identity.fresh(), "ben@example.test", "password-secret", lambda: "123456")
                self.assertEqual(code, "one-time-code-secret")
                self.assertIn("operation=login_page step=mfa error_hint=no", output.getvalue())
                self.assertNotIn("Unused error text", output.getvalue())
                self.assertNotIn("123456", output.getvalue())

    def test_visible_totp_error_allows_manual_retry_and_redacts_hint(self):
        error = "<div id='auth-error-message-box'>Invalid code 123456 for ben@example.test. password-secret mfa-csrf</div>"
        transport = ScriptedTransport([(200, {}, SIGNIN), (200, {}, MFA),
                                      (200, {}, error + MFA), (302, {"Location": LANDING}, "")])
        codes = iter(["123456", "654321"])
        output = io.StringIO()
        with contextlib.redirect_stdout(output):
            result = login.login_exchange(transport, login.Identity.fresh(), "ben@example.test", "password-secret", lambda: next(codes))
        self.assertEqual(result, "one-time-code-secret")
        self.assertIn("Invalid code", output.getvalue())
        for secret in ("123456", "654321", "ben@example.test", "password-secret", "mfa-csrf"):
            self.assertNotIn(secret, output.getvalue())
        # A visible login error without an active OTP form still stops before a password retry.
        transport = ScriptedTransport([(200, {}, SIGNIN), (200, {}, error + SIGNIN)])
        with contextlib.redirect_stdout(io.StringIO()), self.assertRaises(login.FlowError) as raised:
            login.login_exchange(transport, login.Identity.fresh(), "ben@example.test", "password-secret", lambda: "654321")
        self.assertEqual(raised.exception.reason, "amazon_login_error")
        self.assertEqual(len(transport.requests), 2)

    def test_registration_error_and_missing_territory_are_not_success(self):
        for response in [(400, {}, {"response": {"error": {"message": "secret server response"}}}),
                         (200, {}, {"response": {"success": {}}})]:
            with self.subTest(status=response[0]):
                with self.assertRaises(login.FlowError) as raised:
                    login.register_device(ScriptedTransport([response]), login.Identity.fresh(), "code")
                self.assertNotIn("secret", str(raised.exception))
        session = login.DeviceSession("access", "refresh", "a" * 32, 3600, int(time.time()) + 3600)
        with self.assertRaises(login.FlowError) as raised:
            login.read_marketplace(ScriptedTransport([(200, {}, {})]), session)
        self.assertEqual(raised.exception.reason, "marketplace_missing")
        self.assertIsNone(session.marketplace)

    def test_hidden_authorization_code_and_bounded_error_code(self):
        for name in ("authorization_code", "openid.oa2.authorization_code"):
            body = f"<input value='hidden-code-secret' name='{name}' type='hidden' />"
            transport = ScriptedTransport([(200, {}, body)])
            self.assertEqual(login.login_exchange(transport, login.Identity.fresh(), "email", "password", lambda: "123456"), "hidden-code-secret")
        self.assertEqual(login.known_error_code(b'{"response":{"error":{"code":"InvalidValue","message":"secret"}}}'), "invalidvalue")
        self.assertEqual(login.known_error_code(b'{"error":"access-token-secret"}'), "unclassified")

    def test_existing_session_reuse_does_not_claim_new_registration(self):
        with tempfile.TemporaryDirectory() as folder:
            path = Path(folder) / "session.json"
            login.save_session(path, login.DeviceSession("access", "refresh", "b" * 32, 3600, int(time.time()) + 3600))
            transport = ScriptedTransport([(200, {}, STARTUP)])
            output = io.StringIO()
            with patch.object(login, "Transport", return_value=transport), contextlib.redirect_stdout(output):
                self.assertEqual(login.main(["login", "--session", str(path)]), 0)
            self.assertEqual(len(transport.requests), 1)
            self.assertIn("result=session_check_complete", output.getvalue())
            self.assertNotIn("registration_and_startup_complete", output.getvalue())


if __name__ == "__main__":
    unittest.main()

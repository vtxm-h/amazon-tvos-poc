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
from urllib.parse import parse_qs, quote, urlsplit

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

    def test_library_request_uses_registered_device_and_reference_parameters(self):
        session = login.DeviceSession("library-access-secret", "refresh-secret", "c" * 32,
                                      3600, int(time.time()) + 3600, marketplace=login.MARKETPLACE_DE)
        body = {"resource": {"collections": [{"collectionItemList": [
            {"model": {"catalogId": "movie-1", "title": "Fixture Movie", "contentType": "Feature"}}]}]}}
        transport = ScriptedTransport([(200, {}, body), (200, {}, body)])
        login.read_library_page(transport, session)
        login.fetch_library_page(transport, session, 20,
                                 {"startIndex": "20", "pageSize": "20", "serviceToken": "cursor+/=&%"})
        initial, following = transport.requests
        self.assertEqual(initial[1], "GET")
        self.assertEqual(urlsplit(initial[2]).hostname, "atv-ps-eu.amazon.de")
        self.assertTrue(urlsplit(initial[2]).path.endswith("library/libraryInitial/v2.js"))
        query = parse_qs(urlsplit(initial[2]).query)
        self.assertEqual(query["deviceID"], ["c" * 32])
        self.assertEqual(query["deviceTypeID"], ["A43PXU4ZN2AL1"])
        self.assertEqual(query["firmware"], ["fmw:22-app:3.0.351.3955"])
        self.assertEqual(query["softwareVersion"], ["351"])
        self.assertEqual(query["featureScheme"], ["mobile-android-features-v13-hdr"])
        self.assertEqual(query["uxLocale"], ["de_DE"])
        for absent in ("startIndex", "serviceToken", "pageSize", "marketplaceID"):
            self.assertNotIn(absent, query)
        self.assertEqual(initial[3]["Authorization"], "Bearer library-access-secret")
        self.assertNotIn("x-gasc-enabled", initial[3])
        self.assertTrue(urlsplit(following[2]).path.endswith("library/libraryNext/v2.js"))
        following_query = parse_qs(urlsplit(following[2]).query)
        self.assertEqual(following_query["startIndex"], ["20"])
        self.assertEqual(following_query["pageSize"], ["20"])
        self.assertEqual(following_query["serviceToken"], ["cursor+/=&%"])

    def test_library_parser_keeps_title_groups_and_identifier_sources(self):
        episode = {"model": {"compactGti": "gti-episode", "asin": "B000TEST01", "title": "Original episode name",
                             "contentType": "Episode", "seasonNumber": 2, "episodeNumber": 4,
                             "linkAction": {"seriesTitleId": "show-1"}, "licenseUrl": "secret-url"}}
        document = {"resource": {"titles": [
            {"collectionItemList": [episode, episode], "paginationModel": {"parameters": {"serviceToken": "secret-cursor"}}},
            {"collectionItemList": [{"titleId": "season-2", "title": "Original season title", "seasonNumber": 2}]}
        ], "dataWidgetModels": [{"widgetType": "header"}]}}
        page = login.parse_library_page(document, 0)
        self.assertEqual(page["result"], "page_received")
        self.assertEqual(page["raw_nodes"], 4)
        self.assertEqual(page["parsed_nodes"], 3)
        self.assertEqual(page["identical_duplicates"], 1)
        self.assertEqual(page["unique_title_ids"], 2)
        first, second = page["items"]
        self.assertEqual(first["id_source"], "compactGti")
        self.assertEqual(first["identifiers"]["asin"], "B000TEST01")
        self.assertEqual(first["title"], "Original episode name")
        self.assertEqual(first["linkAction.seriesTitleId"], "show-1")
        self.assertNotIn("contentType", second)
        self.assertEqual(second["title"], "Original season title")
        self.assertEqual(page["scope"], "single_requested_page")
        self.assertNotIn("secret-url", json.dumps(page))
        self.assertNotIn("secret-cursor", json.dumps(page))

    def test_library_http_and_schema_failure_are_not_empty_library(self):
        session = login.DeviceSession("access", "refresh", "d" * 32, 3600, int(time.time()) + 3600,
                                      marketplace=login.MARKETPLACE_DE)
        with contextlib.redirect_stdout(io.StringIO()), self.assertRaises(login.FlowError) as raised:
            login.read_library_page(ScriptedTransport([(403, {}, {"error": "access_denied"})]), session)
        self.assertEqual(raised.exception.reason, "http_error")
        unknown = login.parse_library_page({"resource": {"unexpected": []}}, 0)
        self.assertEqual(unknown["result"], "no_parseable_titles")
        no_marker = login.parse_library_page({"resource": {"titles": [], "dataWidgetModels": []}}, 0)
        self.assertEqual(no_marker["result"], "no_parseable_titles")
        explicit_empty = login.parse_library_page({"resource": {"titles": [], "dataWidgetModels": [
            {"textType": "EMPTY_CUSTOMER_LIST"}]}}, 0)
        self.assertEqual(explicit_empty["result"], "empty_customer_list")

    def test_library_command_reuses_session_and_exports_only_selected_metadata(self):
        with tempfile.TemporaryDirectory() as folder:
            session_path = Path(folder) / "device-session.json"
            original = login.DeviceSession("access-token-secret", "refresh-token-secret", "e" * 32,
                                           3600, int(time.time()) + 3600, marketplace=login.MARKETPLACE_DE)
            login.save_session(session_path, original)
            transport = ScriptedTransport([(200, {}, STARTUP), (200, {}, {"resource": {"collectionItemList": [
                {"catalogId": "movie-1", "title": "Fixture Movie", "contentType": "Feature",
                 "playbackAction": {"licenseUrl": "secret-signed-url"}}]}})])
            output = io.StringIO()
            with patch.object(login, "Transport", return_value=transport), contextlib.redirect_stdout(output):
                self.assertEqual(login.main(["library", "--session", str(session_path)]), 0)
            saved = Path(folder) / "library-page-0.json"
            self.assertEqual(stat.S_IMODE(saved.stat().st_mode), 0o600)
            page = json.loads(saved.read_text())
            self.assertEqual(page["items"][0]["title"], "Fixture Movie")
            restored = login.load_session(session_path)
            self.assertEqual(restored.device_id, original.device_id)
            self.assertEqual(restored.refresh_token, original.refresh_token)
            self.assertEqual(restored.access_token, original.access_token)
            self.assertEqual(len(transport.requests), 2)
            self.assertIn("result=library_page_read", output.getvalue())
            for secret in ("access-token-secret", "refresh-token-secret", "secret-signed-url", original.device_id):
                self.assertNotIn(secret, saved.read_text())
                self.assertNotIn(secret, output.getvalue())

    def test_library_all_replays_server_context_after_short_pages_and_reports_parse_gap(self):
        a = {"catalogId": "a", "title": "Movie A", "contentType": "MOVIE"}
        b = {"catalogId": "b", "title": "Season B", "contentType": "SEASON"}
        c = {"catalogId": "c", "title": "Movie C", "contentType": "MOVIE"}
        cursor = "opaque-cursor+/=&%"
        swift_id = "opaque-swift-context"
        first = {"resource": {"collectionItemList": [a, a, b, {"title": "Unparsed title slot"}],
                              "dataWidgetModels": [{"widgetType": "heading"}],
                              "paginationModel": {"pageContext": {"parameters": {
                                  "startIndex": 20, "serviceToken": cursor, "pageSize": 99,
                                  "pageType": "browse"}}}}}
        second = {"resource": {"collectionItemList": [c], "paginationModel": {
            "startIndex": 40, "id": swift_id, "pageContext": {"parameters": {"filterLibrary": "ALL"}}}}}
        empty = {"resource": {"collectionItemList": []}}
        transport = ScriptedTransport([(200, {}, first), (200, {}, second), (200, {}, empty)])
        session = login.DeviceSession("access", "refresh", "f" * 32, 3600, int(time.time()) + 3600,
                                      marketplace=login.MARKETPLACE_DE)
        with tempfile.TemporaryDirectory() as folder, contextlib.redirect_stdout(io.StringIO()):
            result = login.read_all_library_pages(transport, session, Path(folder) / "device-session.json")
        self.assertEqual(result["result"], "partial")
        self.assertEqual(result["stop_reason"], "unparsed_source_entries")
        self.assertEqual({item["id"] for item in result["items"]}, {"a", "b", "c"})
        self.assertEqual(len(result["items"]), 3)
        self.assertEqual(result["counts_by_content_type"], {"MOVIE": 2, "SEASON": 1})
        query = [parse_qs(urlsplit(request[2]).query) for request in transport.requests]
        self.assertNotIn("startIndex", query[0])
        self.assertEqual(query[1]["startIndex"], ["20"])
        self.assertEqual(query[1]["serviceToken"], [cursor])
        self.assertEqual(query[1]["pageSize"], ["20"])
        self.assertEqual(query[2]["startIndex"], ["40"])
        self.assertEqual(query[2]["swiftId"], [swift_id])
        self.assertEqual(query[2]["filterLibrary"], ["ALL"])
        self.assertNotIn("serviceToken", query[2])
        self.assertTrue(urlsplit(transport.requests[1][2]).path.endswith("browse/v2/browseNext.js"))
        self.assertTrue(urlsplit(transport.requests[2][2]).path.endswith("browse/v2/browseNext.js"))
        self.assertNotIn(cursor, json.dumps(result))
        self.assertNotIn(swift_id, json.dumps(result))
        self.assertIn("stop_reason", result)
        # With every source row parsed, the same short-page traversal finishes.
        first["resource"]["collectionItemList"] = [a, a, b]
        transport = ScriptedTransport([(200, {}, first), (200, {}, second), (200, {}, empty)])
        with tempfile.TemporaryDirectory() as folder, contextlib.redirect_stdout(io.StringIO()):
            finished = login.read_all_library_pages(transport, session, Path(folder) / "device-session.json")
        self.assertEqual(finished["result"], "enumeration_finished")
        self.assertEqual(finished["stop_reason"], "empty_content_array")
        self.assertEqual(finished["unique_title_ids"], 3)

    def test_empty_previous_source_cannot_hide_a_nonempty_unparsed_content_array(self):
        first = {"resource": {"titles": [{"collectionItemList": [{"catalogId": "a", "title": "A"}],
                                          "paginationModel": {"parameters": {"startIndex": 20}}}]}}
        for marker in ([], [{"textType": "EMPTY_CUSTOMER_LIST"}]):
            last = {"resource": {"titles": [{"collectionItemList": []}],
                                 "collectionItemList": [{"title": "Unparsed title"}], "dataWidgetModels": marker}}
            transport = ScriptedTransport([(200, {}, first), (200, {}, last)])
            session = login.DeviceSession("access", "refresh", "f" * 32, 3600, int(time.time()) + 3600,
                                          marketplace=login.MARKETPLACE_DE)
            with tempfile.TemporaryDirectory() as folder, contextlib.redirect_stdout(io.StringIO()):
                result = login.read_all_library_pages(transport, session, Path(folder) / "device-session.json")
            self.assertEqual(result["result"], "partial")
            self.assertEqual(result["items"][0]["id"], "a")

    def test_library_parser_counts_primary_rows_without_duplicate_mirrors(self):
        rows = [{"catalogId": "a", "title": "A"}, {"catalogId": "b", "title": "B"}]
        body = {"resource": {"collections": [{"collectionItemList": rows}],
                              "titles": [{"collectionItemList": rows}],
                              "dataWidgetModels": [{"widgetType": "heading"}]}}
        page = login.parse_library_page(body, 0)
        self.assertEqual(page["raw_nodes"], 5)
        self.assertEqual(page["advance_nodes"], 2)
        self.assertEqual(page["unique_title_ids"], 2)
        # A sibling group still occupies source positions even if its entries
        # cannot yet be normalized by our item parser.
        body["resource"]["titles"].append({"collectionItemList": [{"title": "Missing identifier"}]})
        grouped = login.parse_library_page(body, 0)
        self.assertEqual(grouped["advance_nodes"], 3)
        self.assertEqual(grouped["unparsed_source_nodes"], 1)

    def test_library_all_repeated_page_http_failure_and_page_limit_remain_partial(self):
        body = {"resource": {"collectionItemList": [{"catalogId": "a", "title": "Movie A"}],
                              "paginationModel": {"parameters": {"startIndex": 20, "serviceToken": "cursor-first"}}}}
        cases = [([(200, {}, body), (200, {}, body)], 100),
                 ([(200, {}, body), (200, {}, {"resource": {"collectionItemList": [
                     {"catalogId": "a", "title": "Updated title, same ID"}],
                     "paginationModel": {"parameters": {"startIndex": 40, "serviceToken": "cursor-rotated"}}}})], 100),
                 ([(200, {}, body), (503, {}, {"error": "server_error"})], 100),
                 ([(200, {}, body)], 1)]
        session = login.DeviceSession("access", "refresh", "f" * 32, 3600, int(time.time()) + 3600,
                                      marketplace=login.MARKETPLACE_DE)
        for responses, limit in cases:
            with self.subTest(limit=limit, response_count=len(responses)):
                transport = ScriptedTransport(responses)
                with tempfile.TemporaryDirectory() as folder, contextlib.redirect_stdout(io.StringIO()):
                    result = login.read_all_library_pages(transport, session, Path(folder) / "device-session.json", max_pages=limit)
                self.assertEqual(result["result"], "partial")
                self.assertEqual(result["items"][0]["id"], "a")
                self.assertLessEqual(len(transport.requests), 2)

    def test_partial_library_all_run_preserves_prior_finished_export(self):
        body = {"resource": {"collectionItemList": [{"catalogId": "a", "title": "Movie A"}],
                              "paginationModel": {"parameters": {"startIndex": 20, "serviceToken": "cursor-secret"}}}}
        with tempfile.TemporaryDirectory() as folder:
            session_path = Path(folder) / "device-session.json"
            login.save_session(session_path, login.DeviceSession("access-secret", "refresh-secret", "a" * 32,
                               3600, int(time.time()) + 3600, marketplace=login.MARKETPLACE_DE))
            existing = Path(folder) / "library.json"
            previous = b'{"previous_export":"keep"}\n'
            existing.write_bytes(previous)
            transport = ScriptedTransport([(200, {}, STARTUP), (200, {}, body), (503, {}, {"error": "server_error"})])
            with patch.object(login, "Transport", return_value=transport), contextlib.redirect_stdout(io.StringIO()):
                self.assertNotEqual(login.main(["library-all", "--session", str(session_path)]), 0)
            self.assertEqual(existing.read_bytes(), previous)
            partial = Path(folder) / "library.partial.json"
            self.assertEqual(stat.S_IMODE(partial.stat().st_mode), 0o600)
            saved = json.loads(partial.read_text())
            self.assertEqual(saved["result"], "partial")
            self.assertEqual(saved["items"][0]["id"], "a")
            self.assertNotIn("access-secret", partial.read_text())
            self.assertNotIn("refresh-secret", partial.read_text())
            self.assertNotIn("cursor-secret", partial.read_text())

    def test_library_continuation_prioritizes_title_group_and_replays_nested_parameters(self):
        cursor = "cursor-secret+/=&%"
        model = {"startIndex": 900, "id": "unused-fallback-id", "unused": {"parameters": {}},
                 "pageContext": {"actions": [
            {"parameters": {"startIndex": 20, "serviceToken": cursor, "pageSize": 200,
                            "includeWatched": False}}]}}
        document = {"paginationModel": {"parameters": {"startIndex": 800}}, "resource": {
            "paginationModel": {"parameters": {"startIndex": 700}},
            "titles": [{"paginationModel": model}]}}
        params, info = login.library_continuation(document, 0)
        self.assertEqual(params["startIndex"], "20")
        self.assertEqual(params["serviceToken"], cursor)
        self.assertEqual(params["pageSize"], "20")
        self.assertEqual(params["includeWatched"], "false")
        self.assertNotIn("swiftId", params)
        self.assertEqual(info["source"], "resource.titles[0].paginationModel")
        self.assertNotIn(cursor, json.dumps(info))
        self.assertNotIn("unused-fallback-id", json.dumps(info))
        # A parameters object on the model itself is authoritative, including
        # when nested pageContext contains another nonempty parameters object.
        model["parameters"] = {"startIndex": 30, "serviceToken": "direct-context"}
        direct, _ = login.library_continuation(document, 0)
        self.assertEqual(direct["startIndex"], "30")
        self.assertEqual(direct["serviceToken"], "direct-context")
        fallback = {"resource": {"paginationModel": {
            "startIndex": 40, "id": "fallback-swift-secret",
            "pageContext": {"parameters": {"serviceToken": cursor, "pageType": "browse"}}}}}
        params, info = login.library_continuation(fallback, 20)
        self.assertEqual(params["startIndex"], "40")
        self.assertEqual(params["swiftId"], "fallback-swift-secret")
        self.assertEqual(params["serviceToken"], cursor)
        session = login.DeviceSession("access", "refresh", "d" * 32, 3600, int(time.time()) + 3600,
                                      marketplace=login.MARKETPLACE_DE)
        url = login.library_request_url(session, 40, params)
        self.assertTrue(urlsplit(url).path.endswith("browse/v2/browseNext.js"))
        self.assertEqual(parse_qs(urlsplit(url).query)["serviceToken"], [cursor])
        with self.assertRaises(login.FlowError) as raised:
            login.library_request_url(session, 40, {**params, "deviceID": "other-device"})
        self.assertEqual(raised.exception.reason, "pagination_context_conflict")

    def test_library_all_never_guesses_offsets_for_absent_or_invalid_initial_pagination(self):
        row = {"catalogId": "a", "title": "Movie A"}
        cases = [("absent", {}), ("wrong_model_type", {"paginationModel": []}),
                 ("wrong_parameters_type", {"paginationModel": {"parameters": []}}),
                 ("missing_fallback", {"paginationModel": {"parameters": {"serviceToken": "cursor"}}}),
                 ("zero_position", {"paginationModel": {"parameters": {"startIndex": 0}}})]
        session = login.DeviceSession("access", "refresh", "e" * 32, 3600, int(time.time()) + 3600,
                                      marketplace=login.MARKETPLACE_DE)
        for name, metadata in cases:
            with self.subTest(case=name):
                document = {"resource": {"collectionItemList": [row], **metadata}}
                transport = ScriptedTransport([(200, {}, document)])
                with tempfile.TemporaryDirectory() as folder, contextlib.redirect_stdout(io.StringIO()):
                    result = login.read_all_library_pages(transport, session, Path(folder) / "device-session.json")
                self.assertEqual(result["result"], "partial")
                self.assertEqual(result["items"], [login.library_item(row)])
                self.assertEqual(len(transport.requests), 1)

    def test_library_all_finished_export_and_console_omit_private_continuation(self):
        cursor = "cursor-secret+/=&%"
        swift_id = "swift-context-secret"
        first = {"resource": {"collectionItemList": [{"catalogId": "a", "title": "A"}],
                              "paginationModel": {"parameters": {
                                  "startIndex": 20, "serviceToken": cursor, "swiftId": swift_id}}}}
        last = {"resource": {"collectionItemList": [{"catalogId": "b", "title": "B"}]}}
        with tempfile.TemporaryDirectory() as folder:
            session_path = Path(folder) / "device-session.json"
            session = login.DeviceSession("access-secret", "refresh-secret", "b" * 32,
                                          3600, int(time.time()) + 3600, marketplace=login.MARKETPLACE_DE)
            login.save_session(session_path, session)
            transport = ScriptedTransport([(200, {}, STARTUP), (200, {}, first), (200, {}, last)])
            output = io.StringIO()
            with patch.object(login, "Transport", return_value=transport), contextlib.redirect_stdout(output):
                self.assertEqual(login.main(["library-all", "--session", str(session_path)]), 0)
            exported = (Path(folder) / "library.json").read_text()
            saved = json.loads(exported)
            self.assertEqual(saved["result"], "enumeration_finished")
            self.assertEqual(saved["stop_reason"], "no_next_pagination_model")
            self.assertEqual(saved["unique_title_ids"], 2)
            self.assertEqual(len(transport.requests), 3)
            self.assertEqual(parse_qs(urlsplit(transport.requests[-1][2]).query)["serviceToken"], [cursor])
            for secret in (cursor, swift_id, session.access_token, session.refresh_token, session.device_id):
                self.assertNotIn(secret, exported)
                self.assertNotIn(secret, output.getvalue())

    def test_library_error_reports_missing_parameter_without_echoing_credentials_or_cursor(self):
        cursor = "cursor-secret+/=&%"
        session = login.DeviceSession("access-secret", "refresh-secret", "c" * 32,
                                      3600, int(time.time()) + 3600, marketplace=login.MARKETPLACE_DE)
        params = {"startIndex": "20", "pageSize": "20", "serviceToken": cursor,
                  "swiftId": "swift-secret"}
        for echoed_cursor in (cursor, quote(cursor, safe="")):
            with self.subTest(encoded=echoed_cursor != cursor):
                body = {"response": {"error": {"code": "MissingRequiredParameter", "message":
                    "Missing swiftId; request serviceToken=" + echoed_cursor + " access=" + session.access_token
                    + " refresh=" + session.refresh_token + " device=" + session.device_id
                    + " context=swift-secret https://example.invalid/?secret=hidden user@example.invalid"}}}
                transport = ScriptedTransport([(400, {}, body)])
                output = io.StringIO()
                with contextlib.redirect_stdout(output), self.assertRaises(login.FlowError) as raised:
                    login.fetch_library_page(transport, session, 20, params)
                self.assertEqual(raised.exception.reason, "http_error")
                diagnostic = output.getvalue()
                self.assertIn("MissingRequiredParameter", diagnostic)
                self.assertIn("Missing swiftId", diagnostic)
                for secret in (cursor, echoed_cursor, session.access_token, session.refresh_token,
                               session.device_id, "swift-secret", "user@example.invalid", "https://example.invalid/"):
                    self.assertNotIn(secret, diagnostic)

    def test_library_all_uses_server_api_path_for_synthetic_unrecognized_page_type_without_secret_export(self):
        # Only the field names below came from the user's response shape.
        # Endpoint, routing labels, token values and titles are synthetic fixtures.
        server_path = "/cdp/mobile/getDataByTransform/v1/dv-android/fixture/owned-next/v1.js"
        route_token = "route-only-secret+/=&%"
        api_path = server_path + "?routeToken=" + quote(route_token, safe="")
        cursor = "service-secret+/=&%"
        model = {"analytics": {}, "apiPath": api_path, "paginationType": "SYNTHETIC_NEXT",
                 "text": "Synthetic next page", "parameters": {
                     "decorationScheme": "SYNTHETIC_DECORATION", "pageId": "synthetic-owned",
                     "pageType": "SYNTHETIC_OWNED_LIBRARY", "serviceToken": cursor,
                     "startIndex": 20, "swiftId": "swift-secret", "widgetScheme": "SYNTHETIC_WIDGET"}}
        first = {"resource": {"titles": [{"collectionItemList": [
            {"catalogId": f"fixture-{number}", "title": f"Synthetic movie {number}"}
            for number in range(20)], "paginationModel": model}]}}
        last = {"resource": {"titles": [{"collectionItemList": [
            {"catalogId": "fixture-20", "title": "Synthetic movie 20"}]}]}}
        with tempfile.TemporaryDirectory() as folder:
            session_path = Path(folder) / "device-session.json"
            session = login.DeviceSession("access-secret", "refresh-secret", "d" * 32,
                                          3600, int(time.time()) + 3600, marketplace=login.MARKETPLACE_DE)
            login.save_session(session_path, session)
            transport = ScriptedTransport([(200, {}, STARTUP), (200, {}, first), (200, {}, last)])
            output = io.StringIO()
            with patch.object(login, "Transport", return_value=transport), contextlib.redirect_stdout(output):
                self.assertEqual(login.main(["library-all", "--session", str(session_path)]), 0)
            self.assertEqual(len(transport.requests), 3)
            following = urlsplit(transport.requests[-1][2])
            self.assertEqual(following.hostname, "atv-ps-eu.amazon.de")
            self.assertEqual(following.path, server_path)
            query = parse_qs(following.query)
            self.assertEqual(query["routeToken"], [route_token])
            self.assertEqual(query["serviceToken"], [cursor])
            self.assertEqual(query["pageType"], ["SYNTHETIC_OWNED_LIBRARY"])
            self.assertEqual(query["startIndex"], ["20"])
            self.assertEqual(query["pageSize"], ["20"])
            exported = (Path(folder) / "library.json").read_text()
            saved = json.loads(exported)
            self.assertEqual(saved["unique_title_ids"], 21)
            self.assertEqual(saved["pages"][0]["continuation"]["route_source"], "server_api_path")
            for secret in (api_path, route_token, quote(route_token, safe=""), cursor,
                           "swift-secret", session.access_token, session.refresh_token, session.device_id):
                self.assertNotIn(secret, exported)
                self.assertNotIn(secret, output.getvalue())

    def test_server_api_path_normalizes_same_host_routes_and_rejects_conflicting_or_external_targets(self):
        # Synthetic endpoints exercise URL handling, not live endpoint discovery.
        origin = "https://atv-ps-eu.amazon.de"
        prefix = "/cdp/mobile/getDataByTransform/v1/"
        current_path = prefix + "dv-android/fixture/list.js"
        current_url = origin + current_path + "?previous=discarded"
        destination = prefix + "dv-android/fixture/next.js"
        token = "query-only+/=&%"
        cases = [(destination, destination), (origin + destination, destination),
                 (destination.lstrip("/"), destination),
                 ("dv-android/fixture/next.js", destination),
                 ("android/fixture/next.js", prefix + "android/fixture/next.js"),
                 ("next.js", destination), ("?routeToken=" + quote(token, safe=""), current_path)]
        for raw, expected in cases:
            if not raw.startswith("?"):
                raw += "?routeToken=" + quote(token, safe="")
            with self.subTest(path_kind=raw.split("?", 1)[0]):
                path, params = login.resolve_library_api_path(raw, current_url, {"startIndex": "20"})
                self.assertEqual(path, expected)
                self.assertEqual(params["routeToken"], token)
                self.assertEqual(params["startIndex"], "20")
                self.assertNotIn("previous", params)
        blocked = ["https://example.invalid" + destination, "//example.invalid" + destination,
                   "http://atv-ps-eu.amazon.de" + destination,
                   "https://user:password@atv-ps-eu.amazon.de" + destination,
                   destination + "?routeToken=one&routeToken=two"]
        for raw in blocked:
            with self.subTest(blocked=raw.split("?", 1)[0]), self.assertRaises(login.FlowError):
                login.resolve_library_api_path(raw, current_url, {"startIndex": "20"})
        with self.assertRaises(login.FlowError) as raised:
            login.resolve_library_api_path(destination + "?startIndex=40", current_url, {"startIndex": "20"})
        self.assertEqual(raised.exception.reason, "conflicting_pagination_query")

    def test_server_api_path_query_cannot_replace_registered_device_before_request(self):
        # A query-only conflicting identity must be checked just like parameters.
        api_path = "/cdp/mobile/getDataByTransform/v1/dv-android/fixture/next.js?deviceID=other-device"
        first = {"resource": {"collectionItemList": [{"catalogId": "fixture", "title": "Synthetic title"}],
                              "paginationModel": {"apiPath": api_path,
                                                  "parameters": {"startIndex": 20, "pageType": "SYNTHETIC"}}}}
        session = login.DeviceSession("access-secret", "refresh-secret", "e" * 32,
                                      3600, int(time.time()) + 3600, marketplace=login.MARKETPLACE_DE)
        transport = ScriptedTransport([(200, {}, first)])
        output = io.StringIO()
        with tempfile.TemporaryDirectory() as folder, contextlib.redirect_stdout(output):
            result = login.read_all_library_pages(transport, session, Path(folder) / "device-session.json")
        self.assertEqual(result["result"], "partial")
        self.assertEqual(result["stop_reason"], "pagination_context_conflict")
        self.assertEqual(len(transport.requests), 1)
        self.assertNotIn("other-device", json.dumps(result))
        self.assertNotIn("other-device", output.getvalue())

    def test_library_next_replays_unknown_page_type_when_api_path_missing_null_or_empty(self):
        # Field names reflect the supplied response shape. All routing labels,
        # token values and titles below are synthetic, not captured live values.
        returned = {"decorationScheme": "SYNTHETIC_DECORATION", "pageId": "synthetic-owned",
                    "pageType": "SYNTHETIC_OWNED_LIBRARY", "serviceToken": "private-cursor+/=&%",
                    "startIndex": 20, "swiftId": "private-swift-context", "widgetScheme": "SYNTHETIC_WIDGET"}
        for path_case, api_path in (("missing", None), ("null", None), ("empty", "")):
            for next_status in (200, 400):
                with self.subTest(api_path=path_case, next_http=next_status):
                    model = {"parameters": dict(returned), "paginationType": "SYNTHETIC_NEXT"}
                    if path_case != "missing":
                        model["apiPath"] = api_path
                    first = {"resource": {"titles": [{"collectionItemList": [
                        {"catalogId": "fixture-a", "title": "Synthetic A"}], "paginationModel": model}]}}
                    last = ({"resource": {"titles": [{"collectionItemList": [
                        {"catalogId": "fixture-b", "title": "Synthetic B"}]}]}}
                            if next_status == 200 else {"error": {"code": "InvalidParameter"}})
                    with tempfile.TemporaryDirectory() as folder:
                        session_path = Path(folder) / "device-session.json"
                        session = login.DeviceSession("private-access", "private-refresh", "f" * 32,
                                                      3600, int(time.time()) + 3600, marketplace=login.MARKETPLACE_DE)
                        login.save_session(session_path, session)
                        finished_path = Path(folder) / "library.json"
                        previous = '{"previous_export":"keep"}\n'
                        if next_status == 400:
                            finished_path.write_text(previous)
                        transport = ScriptedTransport([(200, {}, STARTUP), (200, {}, first), (next_status, {}, last)])
                        output = io.StringIO()
                        with patch.object(login, "Transport", return_value=transport), contextlib.redirect_stdout(output):
                            code = login.main(["library-all", "--session", str(session_path)])
                        self.assertEqual(len(transport.requests), 3)
                        following = transport.requests[-1]
                        self.assertEqual(following[1], "GET")
                        self.assertTrue(urlsplit(following[2]).path.endswith("library/libraryNext/v2.js"))
                        query = parse_qs(urlsplit(following[2]).query)
                        for key, value in returned.items():
                            self.assertEqual(query[key], [str(value)])
                        self.assertEqual(query["pageSize"], ["20"])
                        if next_status == 200:
                            self.assertEqual(code, 0)
                            exported = finished_path.read_text()
                            saved = json.loads(exported)
                            self.assertEqual(saved["unique_title_ids"], 2)
                        else:
                            self.assertNotEqual(code, 0)
                            self.assertEqual(finished_path.read_text(), previous)
                            exported = (Path(folder) / "library.partial.json").read_text()
                            saved = json.loads(exported)
                            self.assertEqual(saved["result"], "partial")
                            self.assertEqual(saved["stop_reason"], "http_error")
                            self.assertEqual(saved["items"][0]["id"], "fixture-a")
                        for secret in (returned["serviceToken"], returned["swiftId"], session.access_token,
                                       session.refresh_token, session.device_id):
                            self.assertNotIn(secret, exported)
                            self.assertNotIn(secret, output.getvalue())


class LibraryVisibilityChecks(unittest.TestCase):
    def session(self, folder, expired=False):
        path = Path(folder) / "device-session.json"
        value = login.DeviceSession("private-access-secret", "private-refresh-secret", "d" * 32,
                                    3600, int(time.time()) + (-1 if expired else 3600),
                                    marketplace=login.MARKETPLACE_DE)
        login.save_session(path, value)
        return path, value

    def run_probe(self, session_path, transport, *extra):
        output = io.StringIO()
        with patch.object(login, "Transport", return_value=transport), contextlib.redirect_stdout(output):
            code = login.main(["library-visibility", "--session", str(session_path),
                               "--match-title", "Die Farbe Lila", *extra])
        return code, output.getvalue()

    def test_reads_all_pages_matches_editions_and_observes_filters_without_hiding(self):
        first = {"resource": {"refineModel": {"filters": [{"refineCollection": [
            {"text": "Alle Titel", "currentlyApplied": True, "isSelected": False,
             "navigationAction": {"pageContext": {"parameters": {"serviceToken": "private-filter-cursor",
                 "filterLibrary": "ALL", "swiftId": "private-filter-id"}}}},
            {"text": "Filme", "isSelected": False, "parameters": {"filterLibrary": "MOVIES"}}]}]},
            "titles": [{"collectionItemList": [
                {"model": {"catalogId": "movie-1985", "title": "Die Farbe Lila (1985)", "contentType": "MOVIE",
                           "visibility": {"state": "VISIBLE", "isHidden": False},
                           "removeAction": {"type": "Remove", "parameters": {"serviceToken": "private-removal"}}}},
                {"catalogId": "unrelated", "title": "Unrelated acquired title", "isHidden": True}],
                "paginationModel": {"parameters": {"startIndex": 20, "serviceToken": "private-page-cursor"}}}]}}
        last = {"resource": {"collectionItemList": [
            {"catalogId": "movie-2023", "compactGti": "amzn1.dv.gti.fixture", "title": "DIE FARBE LILA (2023)",
             "contentType": "MOVIE", "purchaseState": "OWNED", "isBonus": False},
            {"catalogId": "bonus-1", "title": "Star Wars: Box Bonus", "contentType": "MOVIE", "isBonus": True}],
            "categoryGroups": [{"categories": [{"text": "Later page filter must not replace initial filters"}]}],
            "paginationModel": None}}
        with tempfile.TemporaryDirectory() as folder:
            session_path, session = self.session(folder)
            existing_export = Path(folder) / "library.json"
            existing_export.write_text('{"previous_export":"keep"}\n')
            transport = ScriptedTransport([(200, {}, STARTUP), (200, {}, first), (200, {}, last)])
            code, console = self.run_probe(session_path, transport, "--match-title", "Star Wars: Box Bonus")
            path = Path(folder) / "visibility-report.json"
            saved = json.loads(path.read_text())
            self.assertEqual(code, 0)
            self.assertEqual(stat.S_IMODE(path.stat().st_mode), 0o600)
            self.assertEqual(existing_export.read_text(), '{"previous_export":"keep"}\n')
            self.assertEqual(login.load_session(session_path).device_id, session.device_id)
            self.assertEqual(saved["traversal"]["result"], "enumeration_finished")
            self.assertEqual(saved["traversal"]["unique_title_ids"], 4)  # Matching did not filter the traversal.
            self.assertEqual(saved["model_observations_by_match_title"], [2, 1])
            self.assertEqual([item["identifiers"]["catalogId"] for item in saved["matches"]],
                             ["movie-1985", "movie-2023", "bonus-1"])
            self.assertEqual(saved["matches"][0]["source"], "resource.titles[0].collectionItemList[0].model")
            self.assertEqual(saved["matches"][0]["observed_status_fields"], [
                {"path": "visibility.isHidden", "value_type": "boolean", "value": False},
                {"path": "visibility.state", "value_type": "string", "value": "VISIBLE"}])
            filters = saved["initial_response"]["filters"]
            self.assertEqual([item["labels"]["text"] for item in filters], ["Alle Titel", "Filme"])
            self.assertEqual(filters[0]["selection_flags"], {"currentlyApplied": True, "isSelected": False})
            self.assertEqual(filters[0]["parameter_keys"], ["filterLibrary", "serviceToken", "swiftId"])
            self.assertTrue(saved["matches"][0]["remove_action_present"])
            self.assertFalse(saved["matches"][1]["remove_action_present"])
            self.assertEqual(saved["matches"][0]["actions"]["removeAction"]["keys"], ["parameters", "type"])
            self.assertEqual(saved["interpretation"]["hidden_state"], "not_inferred")
            self.assertNotIn("isHidden", saved["matches"][1])
            self.assertNotIn("Unrelated acquired title", path.read_text())
            self.assertEqual([request[1] for request in transport.requests], ["GET", "GET", "GET"])
            self.assertEqual(parse_qs(urlsplit(transport.requests[-1][2]).query)["serviceToken"], ["private-page-cursor"])
            self.assertNotIn("private-page-cursor", console + path.read_text())

    def test_report_and_console_exclude_credentials_urls_and_nested_parameter_values(self):
        cursor = "opaque-query+/=&%"
        cookie = "private-cookie-value"
        private_url = "https://example.test/mutate?serviceToken=opaque-query"
        with tempfile.TemporaryDirectory() as folder:
            session_path, session = self.session(folder)
            first = {"resource": {"refineModel": {"filters": [
                {"text": "Filme", "currentlyApplied": True, "parameters": {"serviceToken": cursor}},
                {"text": "Label " + cookie, "parameters": {"cookie": cookie}}]},
                "collectionItemList": [{"catalogId": "safe-id", "titleId": session.access_token,
                    "title": "Die Farbe Lila", "contentType": private_url,
                    "visibilityState": session.refresh_token, "isHidden": False,
                    "status": quote(cursor, safe=""),
                    "metadata": {"customerId": "private-customer-id", "sessionCookie": cookie},
                    "removeAction": {"apiPath": private_url, "headers": {"Cookie": cookie},
                        "actions": [{"parameters": {"serviceToken": cursor, "swiftId": "private-short-id"}}]},
                    "linkAction": {"titleId": "amzn1.dv.gti.safe", "url": private_url},
                    "playbackAction": {"licenseUrl": private_url, "access_token": session.access_token}}],
                "paginationModel": None}}
            transport = ScriptedTransport([(200, {}, STARTUP), (200, {}, first)])
            code, console = self.run_probe(session_path, transport)
            saved_text = (Path(folder) / "visibility-report.json").read_text()
            saved = json.loads(saved_text)
            self.assertEqual(code, 0)
            model = saved["matches"][0]
            self.assertEqual(model["identifiers"], {"catalogId": "safe-id", "linkAction.titleId": "amzn1.dv.gti.safe"})
            self.assertEqual(model["actions"]["removeAction"]["parameter_keys"], ["serviceToken", "swiftId"])
            self.assertNotIn("contentType", model)
            self.assertTrue(next(item for item in model["observed_status_fields"]
                                 if item["path"] == "visibilityState")["value_omitted"])
            self.assertEqual(len(saved["initial_response"]["filters"]), 1)
            for secret in (cursor, quote(cursor, safe=""), cookie, private_url, session.access_token,
                           session.refresh_token, session.device_id, "private-customer-id", "private-short-id"):
                self.assertNotIn(secret, saved_text + console)
            self.assertNotIn("https://", saved_text + console)

    def test_category_filters_and_raw_hidden_field_do_not_establish_a_visibility_contract(self):
        with tempfile.TemporaryDirectory() as folder:
            session_path, _ = self.session(folder)
            body = {"resource": {"categoryGroups": [{"categories": [
                {"text": "Käufe", "isSelected": True, "action": {"parameters": {"pageId": "private-category"}}}]}],
                "collectionItemList": [{"catalogId": "fixture", "title": "Die Farbe Lila", "isHidden": True}],
                "paginationModel": None}}
            transport = ScriptedTransport([(200, {}, STARTUP), (200, {}, body)])
            self.assertEqual(self.run_probe(session_path, transport)[0], 0)
            result = json.loads((Path(folder) / "visibility-report.json").read_text())
            self.assertEqual(result["initial_response"]["filters"][0]["selection_flags"], {"isSelected": True})
            self.assertEqual(result["matches"][0]["observed_status_fields"],
                             [{"path": "isHidden", "value_type": "boolean", "value": True}])
            self.assertEqual(result["interpretation"]["hidden_state"], "not_inferred")
            self.assertFalse(result["matches"][0]["remove_action_present"])

    def test_ordinary_parameter_values_preserve_labels_and_allow_report_replacement(self):
        first = {"resource": {"filters": [
            {"text": "library", "currentlyApplied": True,
             "parameters": {"pageType": "library", "filterLibrary": "OWNED"}},
            {"text": "OWNED", "isSelected": False, "parameters": {"filterLibrary": "OWNED"}}],
            "collectionItemList": [{"catalogId": "fixture", "title": "Die Farbe Lila", "purchaseState": "OWNED"}],
            "paginationModel": {"parameters": {"startIndex": 20, "pageType": "library", "serviceToken": "private-cursor"}}}}
        last = {"resource": {"collectionItemList": [], "paginationModel": None}}
        with tempfile.TemporaryDirectory() as folder:
            session_path, _ = self.session(folder)
            path = Path(folder) / "visibility-report.json"
            for attempt in range(2):
                with self.subTest(attempt=attempt):
                    transport = ScriptedTransport([(200, {}, STARTUP), (200, {}, first), (200, {}, last)])
                    code, console = self.run_probe(session_path, transport)
                    self.assertEqual(code, 0)
                    saved = json.loads(path.read_text())
                    self.assertEqual(saved["scope"], "library_visibility_diagnostic")
                    self.assertEqual([item["labels"]["text"] for item in saved["initial_response"]["filters"]],
                                     ["library", "OWNED"])
                    self.assertEqual(saved["matches"][0]["observed_status_fields"][0]["value"], "OWNED")
                    self.assertNotIn("private-cursor", console + path.read_text())

    def test_partial_traversal_preserves_prior_report_and_never_treats_no_match_as_hidden(self):
        first = {"resource": {"collectionItemList": [{"catalogId": "other", "title": "Another title"}],
                              "paginationModel": {"parameters": {"startIndex": 20, "serviceToken": "private-cursor"}}}}
        for responses, extra, reason in (
                ([(200, {}, first), (503, {}, {"error": {"message": "Never echo private-error-details"}})], [], "http_error"),
                ([(200, {}, first)], ["--max-pages", "1"], "max_pages"),
                ([(200, {}, {"resource": {"collectionItemList": [
                    {"catalogId": "visible", "title": "Die Farbe Lila"}, {"title": "Unparsed row"}],
                    "paginationModel": None}})], [], "unparsed_source_entries")):
            with self.subTest(reason=reason), tempfile.TemporaryDirectory() as folder:
                session_path, _ = self.session(folder)
                previous = '{"scope":"library_visibility_diagnostic","previous_report":"keep"}\n'
                finished = Path(folder) / "visibility-report.json"
                finished.write_text(previous)
                transport = ScriptedTransport([(200, {}, STARTUP), *responses])
                code, console = self.run_probe(session_path, transport, *extra)
                self.assertEqual(code, 1)
                self.assertEqual(finished.read_text(), previous)
                saved = json.loads((Path(folder) / "visibility-report.partial.json").read_text())
                self.assertEqual(saved["traversal"]["result"], "partial")
                self.assertEqual(saved["traversal"]["stop_reason"], reason)
                self.assertEqual(saved["interpretation"]["missing_match"], "not_observed_in_the_pages_read")
                self.assertEqual(saved["matching_model_observations"], 1 if reason == "unparsed_source_entries" else 0)
                self.assertNotIn("private-error-details", console)
                self.assertNotIn("private-cursor", console + json.dumps(saved))

    def test_refuses_session_export_unrelated_file_and_symlink_outputs_before_network(self):
        with tempfile.TemporaryDirectory() as folder:
            session_path, _ = self.session(folder)
            custom_export = Path(folder) / "custom-export.json"
            custom_export.write_text('{"scope":"server_pagination_enumeration","items":[]}')
            unrelated = Path(folder) / "notes.json"
            unrelated.write_text('{"keep":"unrelated"}')
            alias = Path(folder) / "alias.json"
            alias.symlink_to(session_path)
            hardlink = Path(folder) / "hardlink.json"
            os.link(session_path, hardlink)
            targets = (session_path, Path(folder) / "library.json", Path(folder) / "library-page-20.json",
                       custom_export, unrelated, alias, hardlink)
            for target in targets:
                with self.subTest(target=target.name):
                    previous = target.read_bytes() if target.exists() else None
                    transport = ScriptedTransport([])
                    code, _ = self.run_probe(session_path, transport, "--output", str(target))
                    self.assertEqual(code, 1)
                    self.assertEqual(transport.requests, [])
                    if previous is not None:
                        self.assertEqual(target.read_bytes(), previous)
                    else:
                        self.assertFalse(target.exists())

    def test_renews_existing_session_without_registration_or_action_requests(self):
        with tempfile.TemporaryDirectory() as folder:
            session_path, original = self.session(folder, expired=True)
            body = {"resource": {"collectionItemList": [{"catalogId": "fixture", "title": "Die Farbe Lila",
                "removeAction": {"apiPath": "https://example.test/remove"}}], "paginationModel": None}}
            transport = ScriptedTransport([(200, {}, {"access_token": "new-private-access", "expires_in": 3600,
                "refresh_token": "new-private-refresh"}), (200, {}, STARTUP), (200, {}, body)])
            code, console = self.run_probe(session_path, transport)
            self.assertEqual(code, 0)
            self.assertEqual([(request[0], request[1]) for request in transport.requests],
                             [("refresh", "POST"), ("startup", "GET"), ("library", "GET")])
            restored = login.load_session(session_path)
            self.assertEqual(restored.device_id, original.device_id)
            self.assertEqual(restored.refresh_token, "new-private-refresh")
            text = console + (Path(folder) / "visibility-report.json").read_text()
            self.assertNotIn("new-private-access", text)
            self.assertNotIn("new-private-refresh", text)
            self.assertNotIn("https://example.test/remove", text)

    def test_capture_limits_are_explicit_and_do_not_stop_the_library_traversal(self):
        count = login.LibraryVisibilityProbe.MAX_MATCHES + 1
        body = {"resource": {"filters": [{"text": "Filter " + str(index), "isSelected": False}
            for index in range(login.LibraryVisibilityProbe.MAX_FILTERS + 1)],
            "collectionItemList": [{"catalogId": "id-" + str(index), "title": "Die Farbe Lila " + str(index)}
                                   for index in range(count)], "paginationModel": None}}
        with tempfile.TemporaryDirectory() as folder:
            session_path, _ = self.session(folder)
            transport = ScriptedTransport([(200, {}, STARTUP), (200, {}, body)])
            self.assertEqual(self.run_probe(session_path, transport)[0], 0)
            saved = json.loads((Path(folder) / "visibility-report.json").read_text())
            self.assertEqual(saved["matching_model_observations"], count)
            self.assertEqual(saved["traversal"]["unique_title_ids"], count)
            self.assertEqual(len(saved["matches"]), count - 1)
            self.assertTrue(saved["matches_truncated"])
            self.assertTrue(saved["initial_response"]["capture_truncated"])
            self.assertEqual(saved["traversal"]["result"], "enumeration_finished")


if __name__ == "__main__":
    unittest.main()

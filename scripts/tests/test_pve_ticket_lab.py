import contextlib
import io
import sys
import unittest
from pathlib import Path
from unittest.mock import Mock, patch
from urllib.parse import parse_qs

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import pve_ticket_lab as probe


class TicketLabTest(unittest.TestCase):
    user = "operator@pve"
    args = ["--lab", "--origin", "https://lab.example:8006", "--pve-version",
            "9.2.3", "--username", user]
    challenge = 'PVE:!tfa!{"totp"%3Atrue}:1234ABCD::c2ln'
    full = {"data": {"username": user, "ticket": "PVE:operator@pve:1234ABCD::c2ln",
                     "CSRFPreventionToken": "1234ABCD:Y3NyZg"}}

    def test_exact_totp_form_and_secret_free_summary(self):
        connection, streams, prompts = self.run_cli(
            [(200, {"data": {"username": self.user, "ticket": self.challenge}}),
             (200, self.full)],
            ["private-test-password", "403012"],
            ["--expect", "totp"],
        )
        self.assertEqual(len(connection.request.call_args_list), 2)
        for call in connection.request.call_args_list:
            self.assertEqual(call.args[:2], ("POST", "/api2/json/access/ticket"))
            self.assertNotIn("Cookie", call.kwargs["headers"])
        second = parse_qs(connection.request.call_args.kwargs["body"])
        self.assertEqual(second, {"username": [self.user],
                                  "tfa-challenge": [self.challenge],
                                  "password": ["totp:403012"]})
        self.assertEqual(prompts.call_count, 2)
        for secret in [self.user, "lab.example", self.challenge, "private-test-password",
                       "403012", "1234ABCD:Y3NyZg"]:
            self.assertNotIn(secret, streams)
        self.assertIn('"outcome": "totp_ticket"', streams)

    def test_redirect_and_denial_never_resubmit(self):
        for status, expected, rc in [(302, "password", 1), (401, "denied", 0)]:
            with self.subTest(status=status):
                conn, streams, prompts = self.run_cli(
                    [(status, {"error": "never-output-this"})], ["secret"],
                    ["--expect", expected], rc=rc,
                )
                self.assertEqual(conn.request.call_count, 1)
                self.assertEqual(prompts.call_count, 1)
                self.assertNotIn("never-output-this", streams)

    def test_unsupported_factor_does_not_prompt_or_submit_again(self):
        payload = {"data": {"username": self.user,
                            "ticket": self.challenge.replace('"totp"', '"webauthn"')}}
        conn, streams, prompts = self.run_cli(
            [(200, payload)], ["secret"], ["--expect", "unsupported"],
        )
        self.assertEqual(conn.request.call_count, 1)
        self.assertEqual(prompts.call_count, 1)
        self.assertIn('"outcome": "unsupported_factor"', streams)

    def test_transport_exception_is_not_echoed_or_retried(self):
        conn = Mock()
        conn.request.side_effect = OSError("sensitive exception body")
        out, err = io.StringIO(), io.StringIO()
        with patch.object(probe.http.client, "HTTPSConnection", return_value=conn), \
             patch.object(probe.getpass, "getpass", return_value="secret"), \
             contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
            self.assertEqual(probe.main([*self.args, "--expect", "password"]), 1)
        self.assertEqual(conn.request.call_count, 1)
        conn.close.assert_called_once()
        self.assertNotIn("sensitive exception body", out.getvalue() + err.getvalue())
        self.assertIn('"outcome": "transport_or_input_error"', out.getvalue())

    def test_requires_lab_flag_and_verified_https_origin(self):
        for args in [
            self.args[1:],
            [*self.args, "--origin", "http://lab.example:8006"],
            [*self.args, "--origin", "https://user@lab.example:8006"],
            [*self.args, "--origin", "https://lab.example:8006/proxy"],
        ]:
            with patch.object(probe.getpass, "getpass") as secret, \
                 patch.object(probe.http.client, "HTTPSConnection") as network, \
                 contextlib.redirect_stderr(io.StringIO()), self.assertRaises(SystemExit):
                probe.main([*args, "--expect", "password"])
            secret.assert_not_called()
            network.assert_not_called()

    def run_cli(self, replies, input_secrets, extra, rc=0):
        import json
        responses = []
        for status, payload in replies:
            response = Mock(status=status)
            response.read.return_value = json.dumps(payload).encode()
            responses.append(response)
        connection = Mock()
        connection.getresponse.side_effect = responses
        out, err = io.StringIO(), io.StringIO()
        with patch.object(probe.http.client, "HTTPSConnection", return_value=connection) as https, \
             patch.object(probe.getpass, "getpass", side_effect=input_secrets) as prompts, \
             contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
            self.assertEqual(probe.main([*self.args, *extra]), rc)
        for call in https.call_args_list:
            tls = call.kwargs["context"]
            self.assertTrue(tls.check_hostname)
            self.assertEqual(tls.verify_mode, probe.ssl.CERT_REQUIRED)
            self.assertEqual(call.args, ("lab.example", 8006))
        return connection, out.getvalue() + err.getvalue(), prompts

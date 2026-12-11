#!/usr/bin/env python3
"""Observe a disposable PVE ticket exchange without exporting credentials."""

import argparse
import getpass
import http.client
import json
import re
import ssl
import time
import warnings
from urllib.parse import unquote, urlencode, urlsplit

_PATH = "/api2/json/access/ticket"
_MAX_BODY = 64 * 1024
_USER = re.compile(r"[A-Za-z0-9_.+-]+@[A-Za-z0-9_.-]+")
_TICKET = re.compile(r"PVE:([^:\s\x00-\x1f\x7f]+):[A-F0-9]{8}::[A-Za-z0-9+/]+={0,2}")
_CSRF = re.compile(r"[A-F0-9]{8}:[A-Za-z0-9+/]+={0,2}")
_CASES = {"password": "password_ticket", "totp": "totp_ticket", "denied": "denied",
          "unsupported": "unsupported_factor"}


def _target(value):
    if re.search(r"[\s\x00-\x1f\x7f\\?#]", value):
        raise ValueError
    uri = urlsplit(value)
    port = uri.port if uri.port is not None else 8006
    if (uri.scheme != "https" or not uri.hostname or "@" in uri.netloc
            or uri.path not in ("", "/") or uri.netloc.endswith(":")
            or not 1 <= port <= 65535):
        raise ValueError
    return uri.hostname, port


def _secret(prompt):
    # getpass can otherwise warn and fall back to echoing on a non-TTY.
    with warnings.catch_warnings():
        warnings.simplefilter("error", getpass.GetPassWarning)
        return getpass.getpass(prompt)


def _post(target, tls, fields):
    connection = http.client.HTTPSConnection(*target, context=tls, timeout=10)
    try:
        connection.request("POST", _PATH, body=urlencode(fields), headers={
            "Content-Type": "application/x-www-form-urlencoded",
            "Accept": "application/json",
            "Accept-Encoding": "identity",
            "Connection": "close",
        })
        response = connection.getresponse()
        if response.status != 200:
            return response.status, None
        body = response.read(_MAX_BODY + 1)
        if len(body) > _MAX_BODY:
            return response.status, None
        try:
            return response.status, json.loads(body)
        except (ValueError, RecursionError):
            return response.status, None
    finally:
        connection.close()


def _classify(reply, username):
    if not isinstance(reply, dict) or reply.get("errors") is not None:
        return "invalid_reply", None
    data = reply.get("data")
    if not isinstance(data, dict) or data.get("username") != username:
        return "invalid_reply", None
    ticket = data.get("ticket")
    if not isinstance(ticket, str) or len(ticket) > 8192:
        return "invalid_reply", None
    match = _TICKET.fullmatch(ticket)
    if match is None or re.search(r"%(?![0-9A-Fa-f]{2})", match[1]):
        return "invalid_reply", None
    try:
        payload = unquote(match[1], errors="strict")
        if payload.startswith("!tfa!"):
            flag = data.get("NeedTFA")
            if "NeedTFA" in data and not (flag is True or type(flag) is int and flag == 1):
                return "invalid_reply", None
            factors = json.loads(payload[len("!tfa!"):])
            if not isinstance(factors, dict):
                return "invalid_reply", None
            if "totp" in factors and type(factors["totp"]) is not bool:
                return "invalid_reply", None
            return ("totp_challenge", ticket) if factors.get("totp") else ("unsupported_factor", None)
    except (ValueError, RecursionError):
        return "invalid_reply", None
    csrf = data.get("CSRFPreventionToken")
    if (payload == username and "NeedTFA" not in data and isinstance(csrf, str)
            and len(csrf) <= 256 and _CSRF.fullmatch(csrf)):
        return "ticket", None
    return "invalid_reply", None


def _outcome(status, reply, username):
    if status in (401, 403):
        return "denied", None
    if 300 <= status < 400:
        return "redirect_refused", None
    if status != 200:
        return "unexpected_status", None
    return _classify(reply, username)


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--lab", action="store_true", help="Confirm an authorized disposable lab.")
    parser.add_argument("--origin", required=True, help="Verified HTTPS lab origin.")
    parser.add_argument("--pve-version", required=True, help="Observed major.minor.patch.")
    parser.add_argument("--username", required=True, help="Dedicated non-root lab account with realm.")
    parser.add_argument("--expect", required=True, choices=tuple(_CASES))
    args = parser.parse_args(argv)
    if not args.lab:
        parser.error("Use only an authorized disposable lab and pass --lab.")
    if not re.fullmatch(r"(8\.4|9\.2)\.[0-9]{1,4}", args.pve_version):
        parser.error("Provide an exact PVE 8.4.x or 9.2.x version.")
    if (len(args.username) > 64 or not _USER.fullmatch(args.username)
            or args.username.split("@")[0].casefold() == "root"):
        parser.error("A realm-qualified non-root lab account is required.")
    try:
        target = _target(args.origin)
    except ValueError:
        parser.error("Provide a verified HTTPS origin without credentials or a path.")

    statuses = []
    outcome = "transport_or_input_error"
    try:
        tls = ssl.create_default_context()
        started = time.monotonic()
        status, reply = _post(target, tls, {
            "username": args.username, "password": _secret("Lab account password: "),
        })
        statuses.append(status)
        outcome, challenge = _outcome(status, reply, args.username)
        del reply
        if outcome == "ticket":
            outcome = "password_ticket"
        elif outcome == "totp_challenge" and args.expect == "totp":
            code = _secret("Lab account TOTP: ")
            if not re.fullmatch(r"[0-9]{6}", code):
                outcome = "invalid_totp_input"
            elif time.monotonic() - started >= 120:
                outcome = "local_deadline"
            else:
                status, reply = _post(target, tls, {
                    "username": args.username, "tfa-challenge": challenge,
                    "password": "totp:" + code,
                })
                statuses.append(status)
                outcome, _ = _outcome(status, reply, args.username)
                del reply
                if outcome == "ticket":
                    outcome = "totp_ticket"
                elif outcome == "totp_challenge":
                    outcome = "repeated_challenge"
    except (OSError, ValueError, EOFError, KeyboardInterrupt,
            getpass.GetPassWarning, http.client.HTTPException):
        outcome = "transport_or_input_error"

    matched = outcome == _CASES[args.expect]
    print(json.dumps({"schema": 1, "pve_version": args.pve_version,
                      "case": args.expect, "statuses": statuses,
                      "outcome": outcome, "matched": matched}, sort_keys=True))
    return 0 if matched else 1


if __name__ == "__main__":
    raise SystemExit(main())

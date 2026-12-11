# Disposable PVE ticket lab probe

Use this operator-run probe from a computer already on the authorized lab
network. It is not part of the APK and does not enable ticket login in
VirtHelm. Do not run it against production, with an admin account, or
with a personal password. Use trusted TLS for the lab hostname and a
dedicated non-root account. The script does not offer an insecure mode.

On each of PVE 8.4 and 9.2, get the exact release from `pveversion` on
the test node. Run the password-only and TOTP cases against their
separate lab accounts. If available, also run denied and unsupported
factor cases with dedicated test accounts. Example with placeholders:

```sh
python3 scripts/pve_ticket_lab.py --lab --origin https://pve-lab.example:8006 \
  --pve-version 9.2.3 --username lab-operator@pve --expect totp
```

The password and optional one-time code are entered without echo. The
script aborts if it cannot hide input. It makes at most one password
request and one explicit TOTP request, to the same HTTPS origin, without
redirects, retries, cookies, or session reuse. It does not read inventory,
change server configuration, or open a console. A returned ticket is
discarded, not revoked; it expires according to server policy.

Share only the single JSON output line. It includes the operator-supplied
version, case, HTTP statuses and coarse outcome, never the node address,
account name, password, OTP, response body, ticket, challenge or CSRF
token. A mismatch is a result to investigate, not grounds to repeat
password attempts against an account. Transport errors do not count as
denials. Never send credentials or raw captures in chat.

This compares the live reply shape with the [offline contract](316-validation-pve-ticket-reply-contract.md).
Mock transport tests do not establish live compatibility. This probe does
not verify expiry or revoked-session behavior; validate those separately
in the lab before enabling a memory-only sign-in transport.

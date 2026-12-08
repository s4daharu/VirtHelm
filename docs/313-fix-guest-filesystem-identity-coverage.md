# Withhold disputed guest filesystem readings

Guest filesystem reads check exact mount-point identities across up to
256 returned rows while keeping the existing first-64 display window.
Repeated mount points withhold both readings, even where only the mount
name can be recovered from one row. This avoids showing conflicting
used or total bytes as if either measurement uniquely identified the
mount. Other valid mount measurements are unaffected. Exact mount paths
are not trimmed or otherwise combined.

If the reply is too large to verify, the screen says so and withholds
the readings rather than showing an empty guest. Existing QEMU-only,
explicit GET, session, network and foreground requirements are unchanged.

Synthetic parser tests cover tail conflicts and the exact boundary; a
320dp and double-text widget test verifies the warning and session
redaction. Live QEMU guest-agent and physical Android checks remain open.

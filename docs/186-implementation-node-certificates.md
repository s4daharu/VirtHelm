# Read-only node certificate dates

VirtHelm 0.1.143 adds **Node → Inspect → Certificates**. It shows the UTC
start and expiry dates reported for the cluster CA, node certificate, and
custom proxy certificate if present. These are stored certificates reported
by Proxmox, not proof of which certificate the app saw on its TLS connection.
A reverse proxy or configuration override may present a different one.

The app sends only `GET /nodes/{node}/certificates/info` on opening the page
or pressing Reload. The
[PVE 8.4.22](https://github.com/proxmox/pve-manager/blob/5aee9c094b1d5608e36fec9cf35c6f71c38a1bdc/PVE/API2/Certificates.pm#L49-L84)
and [PVE 9.2.26](https://github.com/proxmox/pve-manager/blob/41a0e2e09b9e6f9da5a19b580a38db2b45ece97b/PVE/API2/Certificates.pm#L49-L84)
handlers allow authenticated users and return an optional reading for each of
the three files. The [8.x](https://github.com/proxmox/pve-common/blob/91962804ffce2cdb70261f03b2df5c0b7a0a2c4d/src/PVE/Certificate.pm)
and [9.x](https://github.com/proxmox/pve-common/blob/54925b0ac565c164355f154b7f97d9cc031005cc/src/PVE/Certificate.pm)
certificate serializers report base filenames and integer UNIX timestamps.

The app projects only those known certificate roles and bounded UTC dates.
Missing dates are shown as not reported, inverted pairs and duplicate
identities do not produce trustworthy dates, and unreadable rows are marked
partial. An omitted row is not proof that a certificate is absent.
The model does not keep subjects, SANs, fingerprints, PEM, raw filenames or
unreviewed fields. No files or credentials are saved, shared or changed.

The read is bound to the exact current node, foreground connection and a fresh
inventory snapshot. Late data is discarded if that scope changes. Existing
certificate validation and per-profile trust are unchanged. There is no
automatic polling, trust enrollment, pinning, renewal, ACME or certificate
upload/removal flow.

Synthetic checks cover the exact GET, denied and invalid responses, expiry
parsing and bounds, duplicates, and UI/session redaction at 320 dp / 200%
text. Live PVE 8.4/9.2 certificate inventory and physical Android/TalkBack
acceptance remain open.

## Review a stored certificate's expiry window

Choose **Node → Inspect → Certificates → Review expiry window**. Select
7, 30, or 90 days to find which returned certificate roles have a reported
end date before, inside, or after that window. The window starts when this
particular foreground read was accepted, includes that instant, and excludes
the displayed UTC end. Changing the window does not request another read.
A missing end date stays unknown. A reported start after the read is called
out independently; it does not cancel or move the reported end date.

The review uses only complete, unambiguous certificate lists for the exact
selected node. A partial list can still be inspected normally. Covering the
page cancels the review; explicitly reload for a new observation. Changing
the source node/tab or connection, losing access, or expiration of the
foreground inventory invalidates the applicable review. System Back from the
worksheet returns to the stored list. No background reminder is scheduled;
no certificate, trust rule, profile, credential or server setting changes.
This worksheet does not prove endpoint validity, TLS identity or renewal.

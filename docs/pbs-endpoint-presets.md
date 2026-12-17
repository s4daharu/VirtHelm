# Local PBS address presets

In **Browse Backup Server**, while disconnected, enter an HTTPS address and
choose **Save address on this device**. Give it a short label and confirm.
Later, **Use address** fills only that address. Enter the PBS token ID and
secret manually and choose **Connect to PBS**. **Remove** forgets the local
entry. None of these preset actions checks a connection or requests backup
metadata. The form never chooses a preset automatically.

At most eight entries are saved on this device. Each entry holds only its
label and canonical HTTPS address with the effective port explicitly shown.
Omitting the port while entering an address still means PBS port 8007; an
explicit port 443 remains 443 when saved and used later. IPv6 keeps its
brackets. User information, paths, query strings and fragments are not
accepted. The original strict certificate validation and redirect rejection
do not change; a preset is not a trusted-server record.

Only the separate local preference holds the labels and addresses, which
may identify private infrastructure. PBS presets are not in PVE profiles,
credential storage, portable appearance settings, backup responses or
notifications. Existing Android backup restrictions remain unchanged; the
preset setting is not a guarantee against an external or rooted-device
copy. Use **Remove** to forget an address you no longer want shown.

Changing or selecting an address clears both credential inputs. App
backgrounding, covering the browser route, or closing it retires typed
credentials, pending local controls and active browsing; returning does not
restore the previous form. Unconfirmed local changes are not reported as
successful. A failed reload or unusable preset file does not block manually
entering an address. An acknowledged local save that was already under way
can finish while the route is away; it never pre-fills or reconnects when
you return.

The existing [read-only PBS browser](180-implementation-pbs-browser-preview.md)
still checks the PBS 4.2 version without credentials before sending the
operator-entered token to the exact HTTPS origin. The presets add no network
requests, permissions, server actions, auto-connects or durable sessions.
Synthetic tests include exact ports, storage privacy, concurrent preferences
readback and count/size bounds, no gateway activity for preset operations,
and protected route/foreground transitions at 320 dp and 200% text. Live
PBS 4.2 and physical Android acceptance were not performed.

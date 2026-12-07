# Distinguish incomplete archive reads from empty results

VirtHelm 0.1.229 shows **Archive list incomplete** in Backups and
**Incomplete evidence** in Recovery evidence if a response was truncated
or contained unusable records and no matching archive was confirmed.
In that case VirtHelm cannot establish that a backup is absent.

A complete response with no matching archive still shows **Insufficient
evidence**; one with a visible matching archive still shows only
**Partial evidence**. Successful task history cannot change those
classifications or verify recovery.

Model fixtures cover truncation and unusable records, and a widget fixture
exercises both screens without contacting Proxmox. Archive parsing,
restore access and verification behavior did not change. Live and
physical acceptance remain open.

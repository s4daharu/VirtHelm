# Read-only node package versions

VirtHelm 0.1.146 adds **Node → Overview → Package versions**. It shows a
selection of installed Proxmox package versions from that node, with the
running manager and kernel reported separately. It is not an update check
or a complete package inventory. A newer installed package on its own does
not prove that a reboot is needed.

Opening the page or pressing Reload uses only
`GET /nodes/{node}/apt/versions`. The
[PVE 8.4.22 handler](https://github.com/proxmox/pve-manager/blob/5aee9c094b1d5608e36fec9cf35c6f71c38a1bdc/PVE/API2/APT.pm#L728-L874)
and [PVE 9.2.26 handler](https://github.com/proxmox/pve-manager/blob/41a0e2e09b9e6f9da5a19b580a38db2b45ece97b/PVE/API2/APT.pm#L777-L953)
check node-scoped `Sys.Audit`. Their shared
[package builder](https://github.com/proxmox/pve-manager/blob/41a0e2e09b9e6f9da5a19b580a38db2b45ece97b/PVE/API2/APT.pm#L95-L122)
uses `OldVersion` for the installed version and `Version` for the candidate.

VirtHelm shows only rows with `CurrentState=Installed` and uses only
`OldVersion` for their displayed versions. It does not fall back to the
candidate when installed evidence is missing. Running strings come only
from the unique `pve-manager` and `proxmox-ve` rows. As of 0.1.239, the app
checks up to 1,024 response rows for conflicting identities before showing
up to 192 installed packages. It withholds the list and running strings
when the response is too large to inspect.
Package origin, descriptions, candidate versions and other fields are not
shown or saved. The app does not request `Sys.Modify` or use the separate
APT update endpoint, package installation, host shell or reboot controls.

The authenticated read is scoped to one current online node and a fresh
foreground inventory observation. Scope loss clears the page and discards
an in-flight response. No background reads or persistence are added.

The [two-node comparison](node-package-comparison.md) reuses this same read
for one manually selected peer and keeps the two observation times separate.

Synthetic tests cover exact request scope, denial, bounded package parsing,
the installed/candidate distinction, and the route at 320 dp / 200% text.
Live 8.4/9.2 package/ACL fixtures and physical Android/TalkBack validation
remain open.

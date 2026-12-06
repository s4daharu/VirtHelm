# Withhold ambiguous Ceph pool and OSD observations

VirtHelm 0.1.217 treats a repeated pool name as ambiguous even when one
row's numeric ID is malformed. A readable ID also still counts as a
claim when its name is unreadable. Neither order of the conflicting
rows can leave a misleading pool observation behind.

When an OSD supplies a name, it must agree with the numeric ID
(`osd.N`). A disagreement withholds both claimed OSDs, not just the
malformed row. Independent observations remain available and the
lists are marked partial. The [existing read-only Ceph contract](184-implementation-ceph-detail.md)
and [upstream OSD tree fields](https://github.com/proxmox/pve-manager/blob/e14bdc9a7d367b9e73dbec9456b4cd46f4f90753/PVE/API2/Ceph/OSD.pm#L192-L209)
remain unchanged, including explicit loading and the existing limits.
No repair or placement action is enabled.

Synthetic fixtures cover both response orders, older decimal IDs,
independent rows, and an invalid numeric ID accompanied by a valid
OSD name. Live Ceph, ACL and physical Android validation remain open.

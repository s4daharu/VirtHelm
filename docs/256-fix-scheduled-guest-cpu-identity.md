# Verify guest identity before scheduled CPU checks

VirtHelm 0.1.213 treats a malformed guest inventory as incomplete. A
scheduled CPU reading must identify an exact QEMU or LXC guest, with a
valid node name and numeric VMID. If present, the resource ID must match
the [kind and VMID reported by Proxmox](https://github.com/proxmox/pve-manager/blob/e14bdc9a7d367b9e73dbec9456b4cd46f4f90753/PVE/API2Tools.pm#L925-L941).
A malformed row cannot be silently skipped to make a conflicting
reading appear unique. Repeated VMIDs still exclude all competing
samples for that VMID without excluding independent samples from a
well-formed inventory.

Rejected inventories do not clear prior active CPU incidents or
advance a pending threshold. Missing metrics remain separate from
malformed identities. The worker schedule, permissions, network
requests and foreground behavior are unchanged. Native fixtures cover
malformed rows in both orders, inconsistent resource IDs, duplicate
VMIDs, and independent valid samples. Live PVE ACL and physical
WorkManager tests remain open (AC-10/11).

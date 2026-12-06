# Reject conflicting HA status identities

VirtHelm 0.1.216 checks HA record identities before projecting their
status. A malformed row with an ID that disagrees with its node or
service field can no longer make an otherwise valid-looking row appear
unique. Both claimed identities are withheld when they conflict with
other rows. The HA view and node Maintenance review show partial
evidence instead of a misleading service state, fencing state, or
maintenance flag. Independent records in the inspected prefix remain
available, and the existing 512-row cap is unchanged.

This follows the [Proxmox HA status schema](https://github.com/proxmox/pve-ha-manager/blob/c86bca477f4e10763c470526ca33f8e2d656593b/src/PVE/API2/HA/Status.pm#L60-L398).
It adds no requests or permissions and does not enable maintenance,
fencing, placement or failover actions. Synthetic fixtures cover
malformed duplicates in both orders, unaffected services, and hidden
maintenance flags. Live HA and physical Android validation remain open.

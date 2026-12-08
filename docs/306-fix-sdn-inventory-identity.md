# Withhold disputed SDN inventory identities

Applied and pending SDN review still display only independent, bounded
read-only zone and virtual-network projections. Previously a duplicate
after row 512, or a duplicate virtual network with invalid details, could
leave the first row visible as though its identity were unambiguous.

Each list can still show entries only from its first 512 rows. The app
checks exact identifiers across the complete list when it has up to 1,024
rows, including unchanged pending rows and rows with malformed details.
All entries for a disputed identifier are withheld; independent entries
remain visible. A larger response is withheld as unverified, not reported
as an empty successful list, and does not hide the other list.

Synthetic parser tests cover malformed duplicates, conflicts past the
display cutoff, the exact scan limit, and oversized lists in both modes.
The existing narrow, large-text pending-route test also distinguishes an
oversized zone list from no readable changes and retains the VNet result.
No request path, ACL, SDN write or persistence behavior changes. Live PVE
8.4/9.2 ACL and physical Android acceptance remain open.

# Omit ambiguous PBS group counts

VirtHelm 0.1.187 keeps one navigable PBS group per backup type and ID
in the selected namespace, but omits its reported snapshot count when
the same identity occurs twice in the bounded response. Previously the
first row's count could be presented as evidence even if another row
disagreed. An explicitly different namespace does not contribute to a
group. A VM and container with the same ID remain separate groups.

The existing partial-response warning still counts extra rows. Snapshot
deduplication uses the same mechanism and continues to omit ambiguous
protection, size and verification metadata. Opening a group still sends
the same exact namespace, backup type and ID to the read-only endpoint.
No new queries, access, persistence or operations are added.

Synthetic adapter tests cover duplicate counts in both orders, repeated
copies, same-ID disjoint types, wrong namespaces and exact child navigation.
This is not live PBS or physical Android evidence. See the
[original PBS preview](180-implementation-pbs-browser-preview.md).

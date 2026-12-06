# Open resources directly from capacity readings

VirtHelm 0.1.193 makes the readings under **Home → Capacity review**
tappable. A reading opens the existing details screen for that specific
node, guest, or storage location. A shared storage name on two nodes
does not merge the entries or select the other location.

Before opening, the app rechecks the displayed inventory, connection
generation and unique resource identity. Storage additionally requires the
exact current storage read. If the view was replaced or lost freshness,
the old tap does nothing. Opening details is navigation only; it does
not run actions, read a new endpoint, or change existing authorization.

Widget tests cover exact shared-storage identity, no storage action when
its reading is unavailable, and Home opening a current node and guest but rejecting
a tap from a replaced observation. Physical Android and live PVE were not
tested.

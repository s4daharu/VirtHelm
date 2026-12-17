# Filter the Storage browser by reported content

The Storage browser can show All storage or just entries reporting Backup
archives, VM disks, Container volumes, ISO images, or Container templates.
Those choices match the existing content tokens exactly: `backup`, `images`,
`rootdir`, `iso`, and `vztmpl`. An empty content report is not a match
for a specific category. The current text search combines with the selection;
choosing **All storage** clears only the content filter.

Filtering is local to the active profile and connection. It doesn't refresh
storage or infer current capacity, availability, or operation compatibility.
Storage entries stay separate by node, even when IDs match. Existing
incomplete or last-observed notices remain visible without implying that an
empty filtered view is a complete inventory. A queued row tap must still
refer to the current displayed row in the current Storage browser.

Synthetic widget fixtures cover content-token collisions, combined search
and filter counts, same-named entries on separate nodes, stale callbacks,
incomplete evidence, and scope expiry. No new API endpoint, live server
test, or physical Android acceptance was added.

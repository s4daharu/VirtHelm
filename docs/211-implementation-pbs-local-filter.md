# Find items in the Backup Server browser

VirtHelm 0.1.168 adds **Filter loaded results** to each level of the
[read-only PBS browser](180-implementation-pbs-browser-preview.md). Find
a datastore by name, a namespace by path, a group by type/ID, or a
snapshot by its displayed UTC date or time.

The filter appears when a list has multiple loaded rows or an active filter.
The case-insensitive filter searches the entire loaded response, including
rows not yet revealed by **Show more**. It sends no server request,
does not expand the existing 250-row response limit, and preserves
warnings when the response was partial. “No matches in the loaded
results” is distinct from an empty or denied server response. Reload
preserves the filter for the current level. Since [0.1.178](221-implementation-pbs-parent-browse-position.md),
entering a child starts a fresh filter and returning restores the parent’s
filter. Disconnecting or backgrounding clears all filters. The filter is neither saved
nor sent to PBS, and its input disables keyboard personalization.

Synthetic tests at 320dp and 200% text verify a match beyond the visible
page, partial results, no-match recovery, reload, and clearing on level
change or background. The API, session-only credentials, permission scope
and live PBS acceptance gates are unchanged. No physical phone or live
PBS server was used.

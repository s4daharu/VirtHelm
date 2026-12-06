# Keep your place in the Backup Server browser

VirtHelm 0.1.178 keeps the parent’s filter and number of revealed rows when
you open its child and go back. Each child still starts unfiltered. Android
Back and Up one level both re-read the exact parent scope, so removed or
no-longer-visible rows don’t come back from an old response. Returning
does not add any requests compared with the previous browser.

The app saves only this browsing context in the current screen’s memory,
not the response rows or credentials. Disconnecting, backgrounding, or
closing the screen discards it. Pending child responses still cannot
overwrite the parent. Permissions and API routes are unchanged.

A 320dp / 200% text test opens a result beyond the first page and returns
through Android Back after the server fixture removes it. The original
filter and expanded page apply to the new response. This is synthetic
evidence, not a physical Android or live PBS compatibility claim.

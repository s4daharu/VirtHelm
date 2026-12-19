# Saved observations by site

In **Settings → Connections**, select a named site in the site filter, then choose **Site overview**. A site is a label you assigned on this device, not a Proxmox cluster or a discovered location. Each row is one saved connection; two connections can observe the same infrastructure with different access.

Choose **Show saved counts** on the row you want. If that connection already has a confirmed, opted-in counts observation from this app session, its row shows the original UTC observation time, age at reveal, visible nodes (including the reported online count), and visible workloads with reported running/stopped counts. Dates belong to the individual read, not to the site. There are no site totals, rankings, reachability checks, or health assessments.

Opening this view does not connect to a server, switch profiles, open the credential vault, start saving counts, or perform a refresh. If counts are off, the consent change is unconfirmed, the observation is missing or older than seven days, or it cannot be tied to the exact saved connection, the view does not substitute another source. After an app restart, a persisted snapshot alone is not enough. Group membership must be complete and unambiguous; up to 16 members and 128 saved connections are supported. Other Connections workflows remain available when this review is unavailable.

Leaving or covering the view, leaving the foreground, changing the source connection or local grouping, or losing eligibility for a revealed observation closes the review. Reopen it from Connections for a fresh review; no selections or revealed counts are retained by the page.

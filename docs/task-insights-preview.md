# Read-only hints in Task Details

Open **Task insights** to see the current worker status, the scope of
the available log page, and a suggested next check. An unavailable status
and an empty, unavailable, or incomplete log page are separate observations.
The header and the insights use the same status interpretation. An ambiguous
or unusable exit remains unknown and is not shown verbatim. A successful HA
worker confirms request acceptance, not guest placement.

For a stopped worker with a usable non-OK result, VirtHelm checks the
current reliable page for a small set of explicit error messages about
storage space, permissions, connection failures, or locks. Lines without a
recognized error marker are ignored. One matched line is only a clue, not
a diagnosis; multiple types lead to a general review suggestion. No
recognized clue does not rule out an error elsewhere in the log.
VirtHelm does not interpret incomplete pages or retain clues across pages,
tasks, or foreground sessions.

Opening the panel does not fetch status or logs, run a task, or change a
resource. It does not copy log lines, identities, or raw errors into the
summary or store anything. Existing Task Details reads and limits are
unchanged. Synthetic tests do not establish live server or device
acceptance.

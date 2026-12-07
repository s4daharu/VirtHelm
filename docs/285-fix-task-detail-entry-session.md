# Bind task details to the connection that showed the row

Task rows in **This session** and **Recent server tasks** now keep the
read session that rendered them. A queued tap is ignored if the
connection changed, access was interrupted, or the displayed row was
replaced. A task identifier can appear on more than one profile; a tap
from one profile must not open a matching identifier on another.
Task links in **Incidents** likewise use their displayed connection
and read session. The detail page checks that original session again
before starting its first status or log request.

Widget regressions cover both task lists, a stale incident tap, and a
detail route mounted after its session expired. A current tap still
opens the task. There is no change to task APIs, permissions, log
retention or mutation handling. Physical Android and live PVE remain
separate acceptance checks.

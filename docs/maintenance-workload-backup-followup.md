# Checking a workload’s backup before maintenance

In **Nodes → Inspect → Maintenance review → Workload checklist**, use **Check backup storage** on a running or stopped workload. Choose **Read archives** for one named storage location. Opening the check or paging through storage choices does not read any archives. Each request checks only the selected storage for that workload.

The result is limited to what this connection can see. The newest date is the most recent reported archive creation time, not proof of integrity, restore success or readiness for maintenance. If the response is complete but empty, the check reports no matching archive *on that storage*. An incomplete or ambiguous response, denied access or a failed request is not treated as an empty list. Other locations may exist even if discovery lists only one.

Back returns to the checklist without retaining the archive result or changing the workload plan. Closing or replacing the originating node screen, switching connections, replacing the inventory or storage observation, covering the check or reaching the inventory freshness deadline invalidates the check, including unfinished reads. Templates, known pending guest operations, ambiguous guest identities and uncertain locations are not suitable for this handoff. There is no automatic scan, persisted receipt, restore or server-side change.

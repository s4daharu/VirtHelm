# Explain a foreground threshold rule

Open **Incidents → Manage threshold rules → Explain this foreground rule** after a foreground refresh. The report shows the exact saved node CPU, guest CPU or storage-usage rule, inventory observation time in UTC, the reading if usable, and the decision the alert engine actually took. Opening or reopening the report never evaluates the rule, performs a server read, fires a notification or changes an incident.

- The trigger is inclusive. Zero hysteresis clears only below the trigger; a positive hysteresis clears at or below the lower boundary.
- Pending or newly confirmed observations show the engine's actual count (capped at the configured requirement) and time span. Equal sample timestamps do not count twice. The elapsed interval does **not** show continuous usage between samples.
- An earlier confirmed occurrence may remain active even if the current sample is missing. Missing is not a low reading, a second confirmation or an all-clear.
- Only matching current rule configuration and unambiguous target evidence are presented. A retained or pending occurrence inherited across an edit, ambiguity or interrupted observation is not attributed to the new settings. This does not change the normal alert engine.
- Only one current accepted foreground result per rule is held in memory. Its two-minute lifetime starts when the controller adopts the inventory, not after supplemental reads finish, and elapsed expiry does not rely on wall-clock progress. Covering the report, replacing or removing its launching screen, interrupting the foreground session, reloading, losing access, or changing a rule retires that report rather than silently rebinding it. Return to the rule list for new evidence.
- Scheduled/background evaluation, notification delivery, alert history, external monitoring and live acceptance are out of scope.

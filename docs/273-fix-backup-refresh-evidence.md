# Withdraw old archive evidence during refresh

VirtHelm 0.1.230 clears the previous archive rows and timestamp when an
explicit archive refresh begins. The Backups and Recovery Evidence
sections show **Checking archives…** until the current response returns.
A successful empty response and an incomplete response retain their
separate meanings. Existing restore review expiry is unchanged.

A held-response widget regression checks both sections and confirms
that no restore request is made. There are no new API calls or
permissions. Live and physical Android acceptance remain open.

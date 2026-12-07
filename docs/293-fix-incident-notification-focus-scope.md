# Bound notification focus to the original incident observation

Android notification taps still open the unlocked Incidents inbox.
A native lookup may narrow the inbox only to an offered, currently
visible occurrence from the foreground review session that submitted
the candidate. If the connection, network/authentication or
foreground session changes, or the signal is replaced, a late match
cannot select another occurrence with the same display key.
An already applied focus stops filtering the inbox when it expires.

The payload and native digest format are unchanged. A match remains a
presentation hint only; it cannot open a resource, acknowledge an
incident or authorize a read or mutation. Conditionally showing the
full inbox does not edit saved history.

Synthetic controller and widget tests cover delayed matches across
background/resume, recurrence while a lookup is pending, and expiration
of applied focus. Physical Android notification delivery remains open.

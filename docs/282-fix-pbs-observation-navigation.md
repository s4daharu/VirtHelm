# PBS navigation stays with the loaded result

A datastore, namespace or backup group row now opens only from the exact
completed list that produced it. A queued tap cannot reopen a row from
before a reload, navigate under a different datastore or reuse a callback
from a disconnected session. Current rows retain the existing Back,
filter and pagination behavior.

A compact 200% text widget test retains an old namespace callback, moves
to another datastore and checks that the callback sends no request.
A current row still opens the exact visible datastore and namespace.
No PBS API, permission, body limits or persisted data changed. Live PBS
and Android accessibility acceptance remain open.

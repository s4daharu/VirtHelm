# Expire backup archive and restore preflight reads on background

VirtHelm 0.1.227 binds the selected backup archive list to the same
foreground read session as other on-demand inspections. When the app
leaves the foreground, loaded archives and restore preflight evidence
clear, open restore reviews expire, and resume does not reload archives.
The next explicit archive read uses a fresh foreground session.

Each restore preflight read now checks that its original foreground
session and inventory are still current before using a response. A late
401 from an expired preflight cannot invalidate the connection. A 401
in the current session still revokes read evidence and write safety.

Synthetic tests cover a late archive response across background and
resume, a late preflight 401, and fresh explicit reads after resume.
No endpoint, restore capability, or permission was added. Physical
Android lifecycle and live PVE acceptance remain open.

# Clarify restore preflight evidence

VirtHelm 0.1.226 states at the top of the restore preflight result that
nothing was submitted and neither archive integrity nor recoverability
was tested. Archive visibility and whether the source storage is usable
remain distinct from validating the contents of the backup. Archive
size still does not estimate restored disk size.

Widget checks exercise both a complete preflight and a blocked result
with synthetic evidence. This advances the no-false-recoverability
portion of AC-08. It does not change the endpoints, permissions, scope,
or the read-only policy. Live restore and verification remain gated.

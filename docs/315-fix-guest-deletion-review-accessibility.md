# Narrow-screen guest deletion review

At 320 dp and 200% text, the permanent-delete review could overflow
because the title was outside the scrollable content. The title and
confirmation now scroll together, while Cancel and Delete permanently
remain in the dialog's action area. The warning, connection context,
typed confirmation, backup acknowledgment and exact-guest revalidation
are unchanged.

Local widget coverage opens backup, snapshot, migration and deletion
reviews at 320 × 640 dp and 200% text. Each Cancel action exposes its
label and a touch target at least 48 dp square; tapping it dismisses the
review without invoking a mutation. The deletion case reproduced a
32 px layout overflow before the fix. Existing deletion tests still
cover warning order, typed confirmation and session expiry.

This is source-level accessibility evidence for AND-H02. It does not
verify TalkBack speech, OEM keyboard behavior or physical Android
layout, and does not close the live deletion gate.

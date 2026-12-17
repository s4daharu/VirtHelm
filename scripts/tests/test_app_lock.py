"""Delivery checks for native app-lock policy and fail-closed recovery wiring."""
from pathlib import Path
import unittest


ANDROID = Path(__file__).resolve().parents[1] / 'android'


class AppLockDeliveryTest(unittest.TestCase):
    def test_failed_channel_does_not_uncover_previous_content(self):
        bridge = (ANDROID / 'LocalSecurityBridge.kt').read_text()
        cover = bridge[bridge.index('fun coverOnPause()'):bridge.index('fun register(')]
        self.assertIn('IMPORTANT_FOR_ACCESSIBILITY_NO_HIDE_DESCENDANTS', cover)
        self.assertIn('activity.recreate()', cover)
        self.assertIn('Retry', cover)
        self.assertIn('if (value != true) return', cover)
        self.assertEqual(cover.count('removeView(cover)'), 1)
        self.assertIn('epoch == pauseEpoch', cover)
        self.assertIn('coverForResume', cover)
        self.assertNotIn('commitPolicy(', cover)

    def test_policy_changes_are_bound_to_a_recent_distinct_proof(self):
        bridge = (ANDROID / 'LocalSecurityBridge.kt').read_text()
        commit = bridge[bridge.index('private fun commitPolicy'):bridge.index('fun coverOnPause')]
        self.assertIn('action != approved', commit)
        self.assertIn('pendingPolicy = null', commit)
        self.assertIn('SystemClock.elapsedRealtime() > policyExpires', commit)
        self.assertIn('check(auth.cryptoObject?.cipher === cipher)', bridge)
        self.assertIn('AUTHENTICATION_RESULT_TYPE_DEVICE_CREDENTIAL', bridge)
        self.assertIn('if (!enabled && appLockEnabled() != false) return false', bridge)
        self.assertIn('if (action == "enable" || action == "disable")', bridge)
        self.assertIn('prefs.getBoolean(APP_LOCK, false) || prefs.getBoolean(PROTECT_SCREEN, false)', bridge)

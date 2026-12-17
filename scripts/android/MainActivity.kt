package com.s4daharu.virthelm

import android.Manifest
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.content.ClipData
import android.content.ClipDescription
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.ConnectivityManager
import android.net.Network
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.PersistableBundle
import android.system.Os
import android.system.OsConstants
import android.view.WindowManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel

// Native Android hints and foreground notification delivery. WorkManager
// registration lives in BackgroundIncidentWorker.kt; neither path is proof
// that Proxmox is continuously reachable.
class MainActivity : FlutterActivity() {
    private var localSecurity: LocalSecurityBridge? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        LocalSecurityBridge.restoreScreenProtection(this)
        super.onCreate(savedInstanceState)
    }

    private var closeHealthWidget: (() -> Unit)? = null
    private var networkEvents: NetworkEvents? = null
    private var notificationPermissionResult: MethodChannel.Result? = null
    private var guestClipboardChannel: MethodChannel? = null
    private var incidentNavigationChannel: MethodChannel? = null
    private var pendingIncidentNavigation = false
    private var pendingIncidentTargetHash: String? = null
    private var incidentNavigationSequence = 0L

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        localSecurity?.close()
        localSecurity = LocalSecurityBridge(this).also {
            it.register(flutterEngine.dartExecutor.binaryMessenger)
        }
        val manager = getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
        val observer = NetworkEvents(manager)
        networkEvents = observer
        EventChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "com.s4daharu.virthelm/device_network",
        ).setStreamHandler(observer)

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            NOTIFICATION_METHOD_CHANNEL,
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "requestPermission" -> requestNotificationPermission(result)
                "setLockScreenPrivacy" -> result.success(
                    IncidentNotificationPrivacy.set(
                        applicationContext,
                        call.argument<String>("privacy"),
                    ),
                )
                "setMaintenanceUntil" -> result.success(
                    setIncidentMaintenanceUntil(
                        profileId = call.argument<String>("profileId"),
                        untilMs = call.argument<Number>("untilMs")?.toLong(),
                    ),
                )
                "showIncidentSummary" -> result.success(
                    showIncidentSummary(
                        critical = call.argument<Boolean>("critical") == true,
                        profileId = call.argument<String>("profileId"),
                        cooldownMinutes = call.argument<Int>("cooldownMinutes"),
                        incidentKey = call.argument<String>("incidentKey"),
                    ),
                )
                else -> result.notImplemented()
            }
        }

        guestClipboardChannel?.setMethodCallHandler(null)
        guestClipboardChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "com.s4daharu.virthelm/guest_address_clipboard",
        ).also { channel ->
            channel.setMethodCallHandler { call, result ->
                if (call.method != "copyAddress") {
                    result.notImplemented()
                } else {
                    result.success(copyGuestAddress(call.arguments as? String))
                }
            }
        }

        val navigationChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            INCIDENT_NAVIGATION_CHANNEL,
        )
        incidentNavigationChannel = navigationChannel
        navigationChannel.setMethodCallHandler { call, result ->
            when (call.method) {
                "takePendingIncidentIntent" ->
                    result.success(takePendingIncidentNavigation())
                "resolveIncidentTarget" -> {
                    val profileId = call.argument<String>("profileId")
                    val targetHash = call.argument<String>("targetHash")
                    val candidates =
                        call.argument<List<*>>("candidates")
                            ?: call.argument<List<*>>("incidentKeys")?.map {
                                mapOf("key" to it)
                            }
                    val resolved = runCatching {
                        if (profileId.isNullOrBlank() ||
                            targetHash.isNullOrBlank() ||
                            candidates == null
                        ) {
                            null
                        } else {
                            IncidentNotificationNavigation.resolveTarget(
                                profileId = profileId,
                                targetHash = targetHash,
                                rawCandidates = candidates,
                            )
                        }
                    }.getOrNull()
                    result.success(resolved)
                }
                else -> result.notImplemented()
            }
        }

        closeHealthWidget?.invoke()
        closeHealthWidget = HealthWidgetProvider.register(
            applicationContext, flutterEngine.dartExecutor.binaryMessenger,
        )
        BackgroundCheckBridge.register(applicationContext, flutterEngine)
    }

    private fun copyGuestAddress(address: String?): String {
        if (!hasWindowFocus() || isFinishing || isDestroyed) return "unavailable"
        if ((window.attributes.flags and WindowManager.LayoutParams.FLAG_SECURE) != 0) {
            return "protected"
        }
        if (address == null || !GUEST_IP_LITERAL.matches(address)) return "unavailable"

        return runCatching {
            val family = if (':' in address) OsConstants.AF_INET6 else OsConstants.AF_INET
            val numeric = Os.inet_pton(family, address)
            if (numeric == null || numeric.isAnyLocalAddress || numeric.isLoopbackAddress) {
                return@runCatching "unavailable"
            }
            val clipboard = getSystemService(ClipboardManager::class.java)
                ?: return@runCatching "unavailable"
            val clip = ClipData.newPlainText("Guest IP address", address)
            clip.description.extras = PersistableBundle().apply {
                putBoolean(ClipDescription.EXTRA_IS_SENSITIVE, true)
            }
            clipboard.setPrimaryClip(clip)
            if (Build.VERSION.SDK_INT >= 33) "systemFeedback" else "copied"
        }.getOrDefault("unavailable")
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        if (!IncidentNotificationNavigation.targetsIncidents(intent)) return
        val targetHash = IncidentNotificationNavigation.targetHashFromIntent(intent)
        intent.action = null
        IncidentNotificationNavigation.clearTarget(intent)
        incidentNavigationSequence += 1
        val sequence = incidentNavigationSequence
        pendingIncidentNavigation = true
        pendingIncidentTargetHash = targetHash
        incidentNavigationChannel?.invokeMethod(
            "openIncidents",
            incidentNavigationPayload(targetHash),
            // An unhandled result stays pending for the Dart resume fallback.
            object : MethodChannel.Result {
                override fun success(result: Any?) {
                    if (incidentNavigationSequence == sequence) {
                        pendingIncidentNavigation = false
                        pendingIncidentTargetHash = null
                    }
                }

                override fun error(
                    errorCode: String,
                    errorMessage: String?,
                    errorDetails: Any?,
                ) {}

                override fun notImplemented() {}
            },
        )
    }

    private fun incidentNavigationPayload(targetHash: String?): Map<String, Any?> =
        mapOf(
            "open" to true,
            "targetHash" to targetHash,
        )

    private fun takePendingIncidentNavigation(): Map<String, Any?>? {
        val currentIntentTargetsIncidents =
            IncidentNotificationNavigation.targetsIncidents(intent)
        val currentTarget = if (currentIntentTargetsIncidents) {
            IncidentNotificationNavigation.targetHashFromIntent(intent)
        } else {
            null
        }
        if (currentIntentTargetsIncidents) {
            intent?.action = null
            IncidentNotificationNavigation.clearTarget(intent)
        }
        val shouldOpen = pendingIncidentNavigation || currentIntentTargetsIncidents
        val targetHash =
            if (currentIntentTargetsIncidents) currentTarget else pendingIncidentTargetHash
        pendingIncidentNavigation = false
        pendingIncidentTargetHash = null
        return if (shouldOpen) incidentNavigationPayload(targetHash) else null
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        if (requestCode == NOTIFICATION_PERMISSION_REQUEST) {
            val pending = notificationPermissionResult
            notificationPermissionResult = null
            pending?.success(
                grantResults.isNotEmpty() &&
                    grantResults[0] == PackageManager.PERMISSION_GRANTED,
            )
            return
        }
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
    }

    private fun requestNotificationPermission(result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) {
            result.success(true)
            return
        }
        if (checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) ==
            PackageManager.PERMISSION_GRANTED
        ) {
            result.success(true)
            return
        }
        if (notificationPermissionResult != null) {
            result.error(
                "permission_in_progress",
                "A notification permission request is already active.",
                null,
            )
            return
        }
        notificationPermissionResult = result
        requestPermissions(
            arrayOf(Manifest.permission.POST_NOTIFICATIONS),
            NOTIFICATION_PERMISSION_REQUEST,
        )
    }

    private fun setIncidentMaintenanceUntil(
        profileId: String?,
        untilMs: Long?,
    ): Boolean {
        if (profileId.isNullOrBlank() || profileId.length > 256 || untilMs == null) {
            return false
        }
        val profileKey = runCatching {
            IncidentNotificationDeliveryLedger.profileKey(profileId)
        }.getOrNull() ?: return false
        return runCatching {
            IncidentNotificationDeliveryLedger.setMaintenanceUntil(
                context = applicationContext,
                profileKey = profileKey,
                untilMs = untilMs,
            )
        }.getOrDefault(false)
    }

    private fun showIncidentSummary(
        critical: Boolean,
        profileId: String?,
        cooldownMinutes: Int?,
        incidentKey: String?,
    ): Boolean {
        if (profileId.isNullOrBlank() ||
            profileId.length > 256 ||
            cooldownMinutes == null ||
            cooldownMinutes !in 0..24 * 60
        ) {
            return false
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
            checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) !=
                PackageManager.PERMISSION_GRANTED
        ) {
            return false
        }
        val profileKey = runCatching {
            IncidentNotificationDeliveryLedger.profileKey(profileId)
        }.getOrNull() ?: return false
        val targetHash = if (incidentKey == null) {
            null
        } else {
            runCatching {
                IncidentNotificationNavigation.targetHash(profileId, incidentKey)
            }.getOrNull() ?: return false
        }
        return IncidentNotificationDeliveryLedger.deliver(
            context = applicationContext,
            profileKey = profileKey,
            cooldownMinutes = cooldownMinutes,
        ) {
            val manager =
                getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            val visibility = IncidentNotificationPrivacy.visibility(this)
            val channel = NotificationChannel(
                INCIDENT_CHANNEL_ID,
                "Incident alerts",
                NotificationManager.IMPORTANCE_DEFAULT,
            ).apply {
                description = "Foreground VirtHelm incident summaries"
                lockscreenVisibility = visibility
            }
            manager.createNotificationChannel(channel)

            val contentIntent =
                IncidentNotificationNavigation.contentIntent(this, targetHash)
            val notification = Notification.Builder(this, INCIDENT_CHANNEL_ID)
                .setSmallIcon(R.drawable.virthelm_notification)
                .setContentTitle(
                    if (critical) "VirtHelm critical incident" else "VirtHelm incident",
                )
                .setContentText("Open VirtHelm to review current incidents.")
                .setContentIntent(contentIntent)
                .setAutoCancel(true)
                .setCategory(Notification.CATEGORY_STATUS)
                .setVisibility(visibility)
                .build()
            manager.notify(INCIDENT_NOTIFICATION_ID, notification)
            true
        }
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        closeHealthWidget?.invoke()
        closeHealthWidget = null
        super.cleanUpFlutterEngine(flutterEngine)
    }

    override fun onPause() {
        localSecurity?.coverOnPause()
        super.onPause()
    }

    override fun onResume() {
        super.onResume()
        localSecurity?.revealAfterFlutterFrame()
    }

    override fun onDestroy() {
        localSecurity?.close()
        localSecurity = null
        networkEvents?.onCancel(null)
        networkEvents = null
        notificationPermissionResult?.success(false)
        notificationPermissionResult = null
        guestClipboardChannel?.setMethodCallHandler(null)
        guestClipboardChannel = null
        incidentNavigationChannel?.setMethodCallHandler(null)
        incidentNavigationChannel = null
        super.onDestroy()
    }

    private class NetworkEvents(
        private val manager: ConnectivityManager,
    ) : EventChannel.StreamHandler {
        private val main = Handler(Looper.getMainLooper())
        private var sink: EventChannel.EventSink? = null
        private var callback: ConnectivityManager.NetworkCallback? = null

        override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
            onCancel(null)
            sink = events
            val next = object : ConnectivityManager.NetworkCallback() {
                override fun onAvailable(network: Network) { emit() }
                override fun onLost(network: Network) { emit() }
            }
            try {
                manager.registerDefaultNetworkCallback(next)
                callback = next
                emit()
            } catch (_: RuntimeException) {
                // Permission/system failures must be UNKNOWN, not "offline".
                main.post { sink?.success(null) }
            }
        }

        private fun emit() {
            main.post {
                try {
                    sink?.success(manager.activeNetwork != null)
                } catch (_: RuntimeException) {
                    sink?.success(null)
                }
            }
        }

        override fun onCancel(arguments: Any?) {
            val previous = callback
            callback = null
            sink = null
            if (previous != null) {
                try {
                    manager.unregisterNetworkCallback(previous)
                } catch (_: RuntimeException) {
                    // Local state is cleared even if native unregister fails.
                }
            }
        }
    }

    companion object {
        private val GUEST_IP_LITERAL = Regex("[0-9A-Fa-f:.]{2,45}")
        private const val NOTIFICATION_METHOD_CHANNEL =
            "com.s4daharu.virthelm/incident_notifications"
        private const val NOTIFICATION_PERMISSION_REQUEST = 4107
        private const val INCIDENT_NAVIGATION_CHANNEL =
            "com.s4daharu.virthelm/incident_navigation"
        private const val INCIDENT_CHANNEL_ID = "virthelm_incidents"
        private const val INCIDENT_NOTIFICATION_ID = 4108
    }
}

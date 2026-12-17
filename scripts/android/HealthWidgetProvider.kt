package com.s4daharu.virthelm

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.widget.RemoteViews
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.time.Instant
import java.time.ZoneOffset
import java.time.format.DateTimeFormatter
import java.util.Locale

/** Android and the Flutter platform channel both call us on the main thread. */
class HealthWidgetProvider : AppWidgetProvider() {
    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) {
        render(context.applicationContext)
    }

    companion object {
        private val handler = Handler(Looper.getMainLooper())
        private var owner: MethodChannel? = null
        private var snapshot: HealthWidgetSnapshot? = null
        private var expiry: Runnable? = null
        private val stamp = DateTimeFormatter.ofPattern("dd MMM, HH:mm 'UTC'", Locale.ENGLISH)
            .withZone(ZoneOffset.UTC)

        fun register(context: Context, messenger: BinaryMessenger): () -> Unit {
            // A new engine has no opt-in. Revoke the previous engine's channel first.
            owner?.setMethodCallHandler(null)
            val channel = MethodChannel(messenger, "com.s4daharu.virthelm/health_widget")
            owner = channel
            snapshot = null
            render(context)
            channel.setMethodCallHandler { call, result ->
                if (owner !== channel) {
                    result.success(false)
                    return@setMethodCallHandler
                }
                when (call.method) {
                    "publish" -> {
                        snapshot = HealthWidgetSnapshot.parse(
                            call.arguments, System.currentTimeMillis(), SystemClock.elapsedRealtime(),
                        )
                        result.success(render(context) && snapshot != null)
                    }
                    "clear" -> {
                        snapshot = null
                        result.success(render(context))
                    }
                    else -> result.notImplemented()
                }
            }
            return {
                if (owner === channel) {
                    owner = null
                    channel.setMethodCallHandler(null)
                    snapshot = null
                    render(context)
                }
            }
        }

        private fun render(context: Context): Boolean {
            expiry?.let { handler.removeCallbacks(it) }
            expiry = null
            val remaining = snapshot?.remainingMs(
                System.currentTimeMillis(), SystemClock.elapsedRealtime(),
            ) ?: 0L
            if (remaining == 0L) {
                snapshot = null
            } else {
                expiry = Runnable { render(context) }.also {
                    handler.postDelayed(it, remaining)
                }
            }
            val current = snapshot
            return runCatching {
                val manager = AppWidgetManager.getInstance(context)
                val component = ComponentName(context, HealthWidgetProvider::class.java)
                val ids = manager.getAppWidgetIds(component)
                if (ids.isNotEmpty()) {
                    val views = RemoteViews(context.packageName, R.layout.virthelm_health_widget)
                    val open = Intent(context, MainActivity::class.java)
                        .setAction(Intent.ACTION_MAIN)
                        .addCategory(Intent.CATEGORY_LAUNCHER)
                        .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_RESET_TASK_IF_NEEDED)
                    views.setOnClickPendingIntent(
                        R.id.health_widget,
                        PendingIntent.getActivity(context, 3107, open, PendingIntent.FLAG_IMMUTABLE),
                    )
                    // Replace every field, including on empty updates: hosts can reuse a view.
                    views.setTextViewText(
                        R.id.health_summary,
                        if (current == null) "No recent summary"
                        else "Nodes online  ${current.onlineNodes}/${current.totalNodes}\n" +
                            "Guests running  ${current.runningGuests}/${current.totalGuests}",
                    )
                    views.setTextViewText(
                        R.id.health_time,
                        if (current == null) "Open Settings → Refresh & Home"
                        else "Seen " + stamp.format(Instant.ofEpochMilli(current.observedAtMs)),
                    )
                    manager.updateAppWidget(ids, views)
                }
            }.onFailure { snapshot = null }.isSuccess
        }
    }
}

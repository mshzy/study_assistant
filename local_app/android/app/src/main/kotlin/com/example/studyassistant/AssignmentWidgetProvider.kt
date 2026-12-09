package com.example.studyassistant

import android.app.AlarmManager
import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.widget.RemoteViews
import org.json.JSONObject
import java.time.Duration
import java.time.Instant

class AssignmentWidgetProvider : AppWidgetProvider() {
    private val refreshAction = "com.example.studyassistant.REFRESH_WIDGET_DEADLINE"

    override fun onReceive(context: Context, intent: Intent) {
        when (intent.action) {
            refreshAction, Intent.ACTION_MY_PACKAGE_REPLACED, Intent.ACTION_TIME_CHANGED, Intent.ACTION_TIMEZONE_CHANGED -> {
                val manager = AppWidgetManager.getInstance(context)
                onUpdate(context, manager, manager.getAppWidgetIds(ComponentName(context, javaClass)))
            }
            else -> super.onReceive(context, intent)
        }
    }

    override fun onUpdate(context: Context, appWidgetManager: AppWidgetManager, appWidgetIds: IntArray) {
        if (appWidgetIds.isEmpty()) return
        val now = Instant.now()
        val prefs = context.getSharedPreferences("HomeWidgetPreferences", Context.MODE_PRIVATE)
        val rows = upcomingWidgetRows(prefs.getString("assignment_snapshot", null), now)
        val views = buildViews(context, rows, now)
        for (appWidgetId in appWidgetIds) {
            appWidgetManager.updateAppWidget(appWidgetId, views)
        }
        scheduleRefresh(context, rows.mapNotNull { it.visibleUntil }.minOrNull())
    }

    override fun onDisabled(context: Context) {
        scheduleRefresh(context, null)
        super.onDisabled(context)
    }

    private fun scheduleRefresh(context: Context, next: Instant?) {
        val alarms = context.getSystemService(AlarmManager::class.java)
        val intent = Intent(context, javaClass).setAction(refreshAction)
        val pending = PendingIntent.getBroadcast(context, 0, intent, PendingIntent.FLAG_IMMUTABLE)
        if (next == null) {
            alarms.cancel(pending)
            return
        }
        // No wake-up is needed for a launcher view while the screen is asleep.
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S || alarms.canScheduleExactAlarms()) {
            try {
                alarms.setExact(AlarmManager.RTC, next.toEpochMilli(), pending)
                return
            } catch (_: SecurityException) {
                // The user can revoke exact-alarm access between the check and scheduling.
            }
        }
        alarms.set(AlarmManager.RTC, next.toEpochMilli(), pending)
    }

    private fun buildViews(context: Context, rows: List<WidgetRow>, now: Instant): RemoteViews {
        val views = RemoteViews(context.packageName, R.layout.assignment_widget)
        val slots = listOf(R.id.assignment_title_1 to R.id.assignment_meta_1, R.id.assignment_title_2 to R.id.assignment_meta_2)
        for ((index, slot) in slots.withIndex()) {
            val (title, meta) = slot
            val row = rows.getOrNull(index)
            if (row == null) {
                views.setTextViewText(title, if (index == 0) "暂无作业" else "")
                views.setTextViewText(meta, if (index == 0) "打开 App 同步学习通" else "")
                views.setOnClickPendingIntent(title, null)
                views.setOnClickPendingIntent(meta, null)
                continue
            }
            views.setTextViewText(title, row.data.optString("title"))
            views.setTextViewText(meta, metaText(row, now))
            setAssignmentClick(context, views, title, row.data, 2 * index + 1)
            setAssignmentClick(context, views, meta, row.data, 2 * index + 2)
        }

        val target = rows.firstOrNull()?.data?.optString("deepLinkUrl") ?: "studyassistant://assignments"
        val intent = Intent(Intent.ACTION_VIEW, normalizeDeepLink(target)).setPackage(context.packageName)
        val pendingIntent = PendingIntent.getActivity(context, 0, intent, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        views.setOnClickPendingIntent(R.id.assignment_widget_root, pendingIntent)
        return views
    }

    private fun metaText(row: WidgetRow, now: Instant): String {
        val remaining = row.deadline?.let {
            remainingText(Duration.between(now, it).toMillis(), row.data.optString("elapsedText", "已截止"))
        } ?: row.data.optString("remainingText")
        return "${row.data.optString("courseName")} · $remaining"
    }

    private fun remainingText(millis: Long, elapsedText: String): String {
        if (millis <= 0) return elapsedText
        val minutes = (millis + 59999) / 60000
        if (minutes < 60) return "${minutes}分钟"
        val hours = (minutes + 59) / 60
        if (hours < 24) return "${hours}小时"
        return "${(hours + 23) / 24}天"
    }

    private fun setAssignmentClick(
        context: Context,
        views: RemoteViews,
        viewId: Int,
        item: JSONObject,
        requestCode: Int,
    ) {
        val target = item.optString("deepLinkUrl", "studyassistant://assignments")
        val intent = Intent(Intent.ACTION_VIEW, normalizeDeepLink(target)).setPackage(context.packageName)
        val pendingIntent = PendingIntent.getActivity(
            context,
            requestCode,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        views.setOnClickPendingIntent(viewId, pendingIntent)
    }

    private fun normalizeDeepLink(target: String): Uri {
        if (target.startsWith("studyassistant://assignments/")) {
            return Uri.parse(target.replaceFirst("studyassistant://assignments/", "studyassistant:///assignments/"))
        }
        if (target == "studyassistant://assignments") {
            return Uri.parse("studyassistant:///assignments")
        }
        return Uri.parse(target)
    }

}

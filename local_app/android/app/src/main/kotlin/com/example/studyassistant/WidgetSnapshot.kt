package com.example.studyassistant

import org.json.JSONArray
import org.json.JSONObject
import java.time.Instant
import java.time.LocalDateTime
import java.time.OffsetDateTime
import java.time.ZoneId

internal data class WidgetRow(val data: JSONObject, val deadline: Instant?, val visibleUntil: Instant?)

internal fun upcomingWidgetRows(raw: String?, now: Instant): List<WidgetRow> {
    if (raw == null) return emptyList()
    val items = runCatching { JSONArray(raw) }.getOrNull() ?: return emptyList()
    return buildList {
        for (index in 0 until items.length()) {
            val item = items.optJSONObject(index) ?: continue
            val rawDate = item.optString("deadlineAt")
            val deadline = runCatching { OffsetDateTime.parse(rawDate).toInstant() }.getOrNull()
                ?: runCatching { LocalDateTime.parse(rawDate).atZone(ZoneId.systemDefault()).toInstant() }.getOrNull()
            val id = item.optString("assignmentId")
            // In older snapshots an exam's deadline could be its start.
            val legacyEnd = if (id.startsWith("cx:exam:") || id.startsWith("cx-exam:")) null else deadline
            val expiry = item.opt("visibleUntilMillis") as? Number
            val end = expiry?.toLong()?.let(Instant::ofEpochMilli) ?: legacyEnd
            if (end != null && !end.isAfter(now)) continue
            add(WidgetRow(item, deadline, end))
            if (size == 2) break
        }
    }
}

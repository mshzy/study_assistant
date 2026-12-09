package com.example.studyassistant

import org.junit.Assert.assertEquals
import org.junit.Test
import java.time.Instant

class WidgetSnapshotTest {
    private val due = Instant.parse("2026-12-09T12:00:00Z")

    @Test
    fun legacyAndCurrentHomeworkLeaveBothWidgetSlotsAtTheDeadline() {
        val json = """
            [
              {"assignmentId":"legacy","deadlineAt":"2026-12-09T20:00:00+08:00"},
              {"assignmentId":"now","deadlineAt":"$due","visibleUntilMillis":${due.toEpochMilli()}},
              {"assignmentId":"future","deadlineAt":"2026-12-09T13:00:00Z"}
            ]"""
        fun ids(at: Instant) = upcomingWidgetRows(json, at).map { it.data.getString("assignmentId") }
        assertEquals(listOf("legacy", "now"), ids(due.minusMillis(1)))
        assertEquals(listOf("future"), ids(due))
        assertEquals(emptyList<String>(), ids(due.plusSeconds(3600)))
    }

    @Test
    fun examStartAndEndAreIndependentOfTheHomeworkCutoff() {
        val end = due.plusSeconds(7200)
        val json = """
            [
              {"assignmentId":"cx:exam:a","deadlineAt":"$due","visibleUntilMillis":${end.toEpochMilli()}},
              {"assignmentId":"cx:exam:legacy","deadlineAt":"$due","elapsedText":"已开考"}
            ]"""
        assertEquals(2, upcomingWidgetRows(json, due).size)
        assertEquals("cx:exam:legacy", upcomingWidgetRows(json, end).single().data.getString("assignmentId"))
    }
}

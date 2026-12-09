import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/assignment.dart';
import 'chaoxing_homework.dart';
import 'homework_status.dart';

class LocalAssignmentRepository {
  static const _assignmentsKey = 'local_assignments';
  static const _lastSyncKey = 'local_last_sync_at';
  static const _completedIdsKey = 'local_hidden_completed_assignment_ids';

  Future<List<Assignment>> loadAssignments() async {
    final prefs = await SharedPreferences.getInstance();
    final assignments = await _loadRawAssignments(prefs);
    await _migrateCompletedAssignments(prefs, assignments);
    final hiddenCompletedIds = _loadCompletedIds(prefs);
    return assignments
        .where(
          (assignment) =>
              (!hiddenCompletedIds.contains(assignment.id) ||
                  assignment.isCompleted) &&
              !_isCompletedPeerReview(assignment),
        )
        .toList();
  }

  Future<List<Assignment>> mergeAndSave(List<Assignment> incoming) async {
    final prefs = await SharedPreferences.getInstance();
    final existing = await loadAssignments();
    final hiddenCompletedIds = _loadCompletedIds(prefs);
    final merged = mergeAssignments(
      existing,
      incoming,
      hiddenCompletedIds: hiddenCompletedIds,
    );
    await prefs.setString(
      _assignmentsKey,
      jsonEncode(merged.map((item) => item.toJson()).toList()),
    );
    await prefs.setString(_lastSyncKey, DateTime.now().toIso8601String());
    return merged;
  }

  Future<List<Assignment>> updateCompletion(
    String assignmentId,
    bool completed, {
    String? linkedId,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final allAssignments = await _loadRawAssignments(prefs);
    final hiddenCompletedIds = _loadCompletedIds(prefs);
    final ids = {assignmentId, if (linkedId != null) linkedId};
    if (completed) {
      hiddenCompletedIds.addAll(ids);
    } else {
      hiddenCompletedIds.removeAll(ids);
    }
    await _saveCompletedIds(prefs, hiddenCompletedIds);

    final updated = allAssignments.map((assignment) {
      if (!ids.contains(assignment.id)) {
        return assignment;
      }
      if (completed) {
        return assignment.copyWith(
          status: 'completed',
          completedAt: DateTime.now(),
        );
      } else {
        return assignment.copyWith(
          status: _statusFor(assignment),
          clearCompletedAt: true,
        );
      }
    }).toList();
    await prefs.setString(
      _assignmentsKey,
      jsonEncode(updated.map((item) => item.toJson()).toList()),
    );
    return updated;
  }

  Future<DateTime?> lastSyncAt() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_lastSyncKey);
    return raw == null ? null : DateTime.tryParse(raw);
  }

  Future<void> clear() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_assignmentsKey);
    await prefs.remove(_lastSyncKey);
    await prefs.remove(_completedIdsKey);
  }

  Future<void> removePlatform(
      bool Function(String id) belongsToPlatform) async {
    final prefs = await SharedPreferences.getInstance();
    final retained = await _loadRawAssignments(prefs)
      ..removeWhere((item) => belongsToPlatform(item.id));
    await prefs.setString(_assignmentsKey,
        jsonEncode(retained.map((item) => item.toJson()).toList()));
    final hidden = _loadCompletedIds(prefs)..removeWhere(belongsToPlatform);
    await _saveCompletedIds(prefs, hidden);
    await prefs.remove(_lastSyncKey);
  }

  static List<Assignment> mergeAssignments(
    List<Assignment> existing,
    List<Assignment> incoming, {
    Set<String> hiddenCompletedIds = const {},
  }) {
    final byId = <String, Assignment>{};
    for (final assignment in existing) {
      if (assignment.isCompleted) {
        byId[assignment.id] = assignment;
      }
    }
    for (final assignment in incoming) {
      if (_isCompletedPeerReview(assignment)) {
        continue;
      }
      if (assignment.isCompleted) {
        byId[assignment.id] = assignment;
        continue;
      }
      final previous = byId[assignment.id];
      if (previous != null && previous.isCompleted) {
        if (!assignment.isExam) {
          // Keep completion history, but use the current submission window.
          byId[assignment.id] = previous.copyWith(
            deadlineAt: assignment.deadlineAt,
            clearDeadlineAt: assignment.deadlineAt == null,
            closedByPlatform:
                assignment.closedByPlatform || assignment.status == 'overdue',
          );
        }
        continue;
      }
      if (hiddenCompletedIds.contains(assignment.id)) continue;
      byId[assignment.id] = assignment.copyWith(
        status: _statusFor(assignment),
        clearCompletedAt: true,
      );
    }
    final merged = byId.values.toList()..sort(Assignment.compareByTime);
    return merged;
  }

  static Future<List<Assignment>> _loadRawAssignments(
      SharedPreferences prefs) async {
    final raw = prefs.getString(_assignmentsKey);
    if (raw == null || raw.isEmpty) {
      return [];
    }
    final assignments = <Assignment>[];
    final obsoleteMarkers = <String>{};
    var repair = false;
    try {
      final rows = jsonDecode(raw) as List;
      for (final row in rows) {
        try {
          final json = row as Map<String, dynamic>;
          var item = Assignment.fromJson(json);
          if (item.id.startsWith('cx:') && isChaoxingNoticeTitle(item.title)) {
            obsoleteMarkers.add(item.id);
            repair = true;
            continue;
          }
          // Older HTML snapshots kept the closed label in the card text even
          // when the saved status only described the student's submission.
          if (!item.closedByPlatform &&
              (item.id.startsWith('cx:default:') ||
                  item.id.startsWith('cx:manual:')) &&
              item.requirementsText.startsWith('${item.title} ')) {
            final metadata =
                item.requirementsText.substring(item.title.length).trim();
            final label =
                ' $metadata '.replaceFirst(' ${item.courseName} ', ' ').trim();
            if (homeworkClosed([label])) {
              item = item.copyWith(closedByPlatform: true);
              repair = true;
            }
          }
          // Older builds marked exams completed at exactly their scheduled start.
          if (item.isExam &&
              !json.containsKey('examStartsAt') &&
              item.status == 'completed' &&
              item.completedAt != null &&
              item.completedAt == item.deadlineAt) {
            obsoleteMarkers.add(item.id);
            item = item.copyWith(status: 'pending', clearCompletedAt: true);
            repair = true;
          }
          assignments.add(item);
        } on Object {
          repair = true;
        }
      }
    } on Object {
      repair = true;
    }
    if (repair) {
      if (obsoleteMarkers.isNotEmpty) {
        await _saveCompletedIds(
            prefs, _loadCompletedIds(prefs)..removeAll(obsoleteMarkers));
      }
      if (assignments.isEmpty) {
        await prefs.remove(_assignmentsKey);
        await prefs.remove(_lastSyncKey);
      } else {
        await prefs.setString(_assignmentsKey,
            jsonEncode(assignments.map((item) => item.toJson()).toList()));
      }
    }
    return assignments;
  }

  static Set<String> _loadCompletedIds(SharedPreferences prefs) {
    return (prefs.getStringList(_completedIdsKey) ?? const <String>[])
        .where((id) => id.isNotEmpty)
        .toSet();
  }

  static Future<void> _saveCompletedIds(
    SharedPreferences prefs,
    Set<String> ids,
  ) {
    final sorted = ids.toList()..sort();
    return prefs.setStringList(_completedIdsKey, sorted);
  }

  static Future<void> _migrateCompletedAssignments(
    SharedPreferences prefs,
    List<Assignment> assignments,
  ) async {
    final completedIds = assignments
        .where((assignment) => assignment.isCompleted)
        .map((assignment) => assignment.id)
        .toSet();
    if (completedIds.isEmpty) {
      return;
    }
    final hiddenCompletedIds = _loadCompletedIds(prefs);
    if (!hiddenCompletedIds.containsAll(completedIds)) {
      await _saveCompletedIds(prefs, hiddenCompletedIds..addAll(completedIds));
    }
  }

  static String _statusFor(Assignment assignment) {
    if (assignment.status == 'ended') return 'ended';
    if (assignment.isExam) {
      return 'pending';
    }
    return assignment.status == 'overdue' ||
            assignment.deadlineAt?.isAfter(DateTime.now()) == false
        ? 'overdue'
        : 'pending';
  }

  static bool _isCompletedPeerReview(Assignment assignment) {
    final text =
        '${assignment.title} ${assignment.requirementsText} ${assignment.status}';
    if (!text.contains('互评')) {
      return false;
    }
    if (RegExp(r'(未完成|未提交|待互评|待评价|进行中)').hasMatch(text)) {
      return false;
    }
    return RegExp(r'(已互评|已完成|已提交|已评价|评价完成|互评完成|completed)').hasMatch(text);
  }
}

import 'dart:convert';

import 'package:home_widget/home_widget.dart';

import '../app/app_deep_links.dart';
import '../models/widget_snapshot.dart';
import '../models/assignment.dart';

class WidgetSnapshotService {
  static const _groupId = 'group.com.example.studyassistant';
  static const _snapshotKey = 'assignment_snapshot';

  Future<void> saveSnapshot(List<WidgetSnapshotItem> items) async {
    await HomeWidget.setAppGroupId(_groupId);
    await HomeWidget.saveWidgetData<String>(
      _snapshotKey,
      jsonEncode(items.map((item) => item.toJson()).toList()),
    );
    await HomeWidget.updateWidget(
      iOSName: 'AssignmentWidget',
      androidName: 'AssignmentWidgetProvider',
    );
  }

  Future<void> saveAssignments(List<Assignment> assignments) {
    final now = DateTime.now();
    final items = assignments
        .where((assignment) =>
            assignment.deadlineAt != null && assignment.isVisibleAt(now))
        .map(
          (assignment) => WidgetSnapshotItem(
            assignmentId: assignment.id,
            title: assignment.isExam
                ? '考试 · ${assignment.title}'
                : assignment.title,
            courseName: assignment.courseName,
            deadlineAt: assignment.deadlineAt!,
            visibleUntilMillis: assignment.visibleUntil?.millisecondsSinceEpoch,
            remainingText: _remainingText(assignment, now),
            elapsedText: assignment.examStartsAt == null ? '已截止' : '已开考',
            urgencyLevel: _urgencyLevel(assignment.deadlineAt!, now),
            deepLinkUrl: AppDeepLinks.assignmentUri(assignment.id),
          ),
        )
        .toList();
    return saveSnapshot(items);
  }

  String _remainingText(Assignment item, DateTime now) {
    final remaining = item.deadlineAt!.difference(now);
    if (remaining <= Duration.zero) {
      return item.examStartsAt == null ? '已截止' : '已开考';
    }
    final minutes =
        (remaining.inMilliseconds / Duration.millisecondsPerMinute).ceil();
    if (minutes < 60) {
      return '$minutes分钟';
    }
    final hours = (minutes / 60).ceil();
    if (hours < 24) {
      return '$hours小时';
    }
    return '${(hours / 24).ceil()}天';
  }

  String _urgencyLevel(DateTime deadlineAt, DateTime now) {
    final hours = deadlineAt.difference(now).inHours;
    if (hours <= 3) {
      return 'critical';
    }
    if (hours <= 24) {
      return 'soon';
    }
    return 'normal';
  }
}

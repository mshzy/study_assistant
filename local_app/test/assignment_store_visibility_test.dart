import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:study_assistant_mobile/src/models/assignment.dart';
import 'package:study_assistant_mobile/src/services/assignment_store.dart';
import 'package:study_assistant_mobile/src/services/local_notification_service.dart';
import 'package:study_assistant_mobile/src/services/secure_session_store.dart';
import 'package:study_assistant_mobile/src/services/widget_snapshot_service.dart';

void main() {
  test('offline restore removes cached registration notices and their markers',
      () async {
    final notice = _assignment(id: 'cx:activity:notice', status: 'completed')
        .copyWith(title: '大赛报名截至倒计时10天！');
    final real =
        _assignment(id: 'cx:activity:work').copyWith(title: '设计竞赛报名系统');
    SharedPreferences.setMockInitialValues({
      'local_assignments': jsonEncode([
        notice.toJson(),
        notice
            .copyWith(
                id: 'cx:activity:pending',
                title: '设计大赛报名截至倒计时10天！',
                status: 'pending',
                deadlineAt: DateTime.now().add(const Duration(days: 1)))
            .toJson(),
        real.toJson(),
      ]),
      'local_hidden_completed_assignment_ids': [notice.id, 'unrelated'],
    });
    final store = AssignmentStore(
        sessionStore: SecureSessionStore(),
        notificationService: _NoopNotificationService(),
        widgetSnapshotService: _NoopWidgetSnapshotService());
    addTearDown(store.dispose);
    await store.refreshAssignments();
    expect(store.findAssignment(notice.id), isNull);
    expect(store.visibleAssignments.single.id, real.id);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('local_assignments'), isNot(contains(notice.id)));
    expect(prefs.getStringList('local_hidden_completed_assignment_ids'),
        ['unrelated']);
  });

  test('pending lists exclude expired homework from either platform', () {
    final store = AssignmentStore(
      sessionStore: SecureSessionStore(),
      notificationService: _NoopNotificationService(),
      widgetSnapshotService: _NoopWidgetSnapshotService(),
    );
    addTearDown(store.dispose);
    final now = DateTime.now();
    final past = now.subtract(const Duration(minutes: 1));
    final future = now.add(const Duration(days: 1));
    store.replaceAssignmentsForTest([
      _assignment(id: 'cx:activity:past', deadline: past),
      _assignment(id: 'snzl:past', deadline: past),
      _assignment(id: 'overdue', status: 'overdue'),
      _assignment(id: 'pending', deadline: future),
      _assignment(id: 'undated'),
      _assignment(id: 'completed', status: 'completed', deadline: future),
    ]);

    expect(store.visibleAssignments.map((item) => item.id), [
      'pending',
      'undated',
    ]);
    expect(store.findAssignment('completed')?.id, 'completed');
    expect(store.findAssignment('cx:activity:past')?.isCompleted, isFalse);
  });

  test('homework expires exactly at its deadline, including UTC timestamps',
      () {
    final deadline = DateTime.utc(2026, 12, 9, 10);
    final task = _assignment(id: 'work', deadline: deadline);
    expect(task.isVisibleAt(deadline.subtract(const Duration(microseconds: 1))),
        isTrue);
    expect(task.isVisibleAt(deadline.toLocal()), isFalse);
    expect(task.isVisibleAt(deadline.add(const Duration(microseconds: 1))),
        isFalse);
  });

  test(
      'restoring old homework hides it immediately and a synced extension reopens it',
      () async {
    final legacy = _assignment(id: 'cx:default:legacy')
        .copyWith(title: '章节练习', requirementsText: '章节练习 未提交 大学英语 作业已截止');
    final active = _assignment(id: 'cx:default:active')
        .copyWith(title: '章节练习二', requirementsText: '章节练习二 说明上次作业已截止的原因');
    SharedPreferences.setMockInitialValues({
      'local_assignments': jsonEncode([legacy.toJson(), active.toJson()]),
    });
    final store = AssignmentStore(
        sessionStore: SecureSessionStore(),
        notificationService: _NoopNotificationService(),
        widgetSnapshotService: _NoopWidgetSnapshotService());
    addTearDown(store.dispose);
    await store.refreshAssignments();
    expect(store.visibleAssignments.single.id, active.id);
    expect(store.findAssignment(legacy.id)?.status, 'ended');
    final now = DateTime.now();
    final past = _assignment(
        id: 'cx:activity:1', deadline: now.subtract(const Duration(days: 1)));
    final closed = _assignment(id: 'cx:activity:2', status: 'ended');
    await store.repository.mergeAndSave([past, closed]);
    await store.refreshAssignments();
    expect(store.visibleAssignments, isEmpty);
    expect(store.findAssignment(closed.id)?.isCompleted, isFalse);

    final extended =
        past.copyWith(deadlineAt: now.add(const Duration(days: 1)));
    await store.repository.mergeAndSave([extended, closed]);
    await store.refreshAssignments();
    expect(store.visibleAssignments.single.id, extended.id);
    expect(store.findAssignment(closed.id)?.status, 'ended');
  });
}

Assignment _assignment(
    {required String id, String status = 'pending', DateTime? deadline}) {
  return Assignment(
    id: id,
    courseName: '大学英语',
    title: id,
    deadlineAt: deadline,
    requirementsText: '完成后提交',
    status: status,
    lastSyncedAt: DateTime(2026, 5, 5, 8),
  );
}

class _NoopNotificationService extends LocalNotificationService {
  @override
  Future<void> rescheduleAssignments(
    List<Assignment> assignments, {
    List<int>? offsetsMinutes,
  }) async {}
}

class _NoopWidgetSnapshotService extends WidgetSnapshotService {
  @override
  Future<void> saveAssignments(List<Assignment> assignments) async {}
}

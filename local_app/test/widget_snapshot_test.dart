import 'package:flutter_test/flutter_test.dart';
import 'package:study_assistant_mobile/src/models/assignment.dart';
import 'package:study_assistant_mobile/src/models/widget_snapshot.dart';
import 'package:study_assistant_mobile/src/services/widget_snapshot_service.dart';

void main() {
  test('widget deadline is an unambiguous instant for native parsers', () {
    final deadline = DateTime(2026, 10, 28, 20, 30);
    final item = WidgetSnapshotItem(
      assignmentId: 'cx:1',
      title: '作业',
      courseName: '课程',
      deadlineAt: deadline,
      remainingText: '1小时',
      urgencyLevel: 'soon',
      deepLinkUrl: 'studyassistant:///assignments/cx%3A1',
    );

    final json = item.toJson();
    final encodedDeadline = json['deadlineAt'] as String;

    expect(encodedDeadline, endsWith('Z'));
    expect(DateTime.parse(encodedDeadline).isAtSameMomentAs(deadline), isTrue);
    expect(
      WidgetSnapshotItem.fromJson(json).deadlineAt.isAtSameMomentAs(deadline),
      isTrue,
    );
  });

  test(
      'widget keeps upcoming replacements and expires an ongoing exam at its end',
      () async {
    final now = DateTime.now();
    final past = now.subtract(const Duration(hours: 1));
    final future = now.add(const Duration(hours: 1));
    Assignment item(String id, DateTime deadline,
            {DateTime? start, DateTime? end}) =>
        Assignment(
            id: id,
            courseName: '数学',
            title: id,
            deadlineAt: deadline,
            examStartsAt: start,
            examEndsAt: end,
            status: 'pending',
            requirementsText: '',
            lastSyncedAt: now);
    final service = _RecordingSnapshot();
    await service.saveAssignments([
      item('work-past', past),
      item('cx:exam:ongoing', past, start: past, end: future),
      for (var i = 0; i < 8; i++)
        item('future-$i', future.add(Duration(days: i))),
    ]);
    expect(service.items.map((item) => item.assignmentId),
        ['cx:exam:ongoing', for (var i = 0; i < 8; i++) 'future-$i']);
    final exam = WidgetSnapshotItem.fromJson(service.items.first.toJson());
    expect(exam.deadlineAt.isAtSameMomentAs(past), isTrue);
    expect(exam.visibleUntilMillis, future.millisecondsSinceEpoch);
    expect(service.items[1].visibleUntilMillis, future.millisecondsSinceEpoch);
  });
}

class _RecordingSnapshot extends WidgetSnapshotService {
  List<WidgetSnapshotItem> items = [];
  @override
  Future<void> saveSnapshot(List<WidgetSnapshotItem> items) async {
    this.items = items;
  }
}

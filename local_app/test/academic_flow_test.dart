import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:study_assistant_mobile/main.dart';
import 'package:study_assistant_mobile/src/features/assignment_list_screen.dart';
import 'package:study_assistant_mobile/src/features/calendar_screen.dart';
import 'package:study_assistant_mobile/src/features/stats_screen.dart';
import 'package:study_assistant_mobile/src/features/exam_screen.dart';
import 'package:study_assistant_mobile/src/features/timetable_screen.dart';
import 'package:study_assistant_mobile/src/local/chaoxing_local_client.dart';
import 'package:study_assistant_mobile/src/local/chaoxing_timetable_parser.dart';
import 'package:study_assistant_mobile/src/models/assignment.dart';
import 'package:study_assistant_mobile/src/models/timetable_week.dart';
import 'package:study_assistant_mobile/src/models/widget_snapshot.dart';
import 'package:study_assistant_mobile/src/services/app_update_service.dart';
import 'package:study_assistant_mobile/src/services/assignment_store.dart';
import 'package:study_assistant_mobile/src/services/local_notification_service.dart';
import 'package:study_assistant_mobile/src/services/secure_session_store.dart';
import 'package:study_assistant_mobile/src/services/widget_snapshot_service.dart';

void main() {
  late _Feeds feeds;
  late _Notifications notifications;
  late AssignmentStore store;
  late DateTime Function() agendaNow;
  setUpAll(() => initializeDateFormatting('zh_CN'));
  setUp(() async {
    SharedPreferences.setMockInitialValues({'auto_sync_interval_minutes': 0});
    FlutterSecureStorage.setMockInitialValues(
        {'chaoxingAccount': 'a', 'chaoxingPassword': 'test'});
    feeds = _Feeds();
    notifications = _Notifications();
    agendaNow = DateTime.now;
    store = AssignmentStore(
        now: () => agendaNow(),
        sessionStore: SecureSessionStore(),
        notificationService: notifications,
        widgetSnapshotService: _WidgetSnapshot(),
        chaoxingClient: feeds);
    await store.restoreSession();
  });
  tearDown(() => store.dispose());

  testWidgets(
      'home shows the remaining items today and groups later work separately',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(800, 2200);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final now = DateTime(2026, 12, 9, 8, 2);
    agendaNow = () => now;
    Assignment task(int n, DateTime due) => Assignment(
        id: 'task-$n',
        title: '任务 $n',
        courseName: '数学',
        deadlineAt: due,
        status: 'pending',
        requirementsText: '复习',
        lastSyncedAt: now);
    final future = task(5, DateTime(now.year, now.month, now.day + 1, 8));
    store.replaceAssignmentsForTest([
      for (var i = 1; i <= 4; i++)
        task(i, DateTime(now.year, now.month, now.day, 8, i)),
      future,
    ]);
    await tester.pumpWidget(
        MaterialApp(home: Scaffold(body: AssignmentListScreen(store: store))));
    expect(find.text('任务 4'), findsOneWidget);
    expect(find.text('任务 1'), findsNothing);
    expect(find.text('任务 2'), findsNothing);
    expect(find.text('08:04'), findsOneWidget);
    store.replaceAssignmentsForTest([future]);
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            key: UniqueKey(), body: AssignmentListScreen(store: store))));
    expect(find.text('0'), findsOneWidget);
    expect(find.text('明天截止'), findsOneWidget);
    expect(tester.getTopLeft(find.text('任务 5')).dy,
        greaterThan(tester.getTopLeft(find.text('其他待办')).dy));
  });

  for (final calendar in [false, true]) {
    testWidgets(
        'open ${calendar ? "calendar" : "home"} drops homework at its deadline without a sync',
        (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(800, 2000);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final month = DateTime.now();
      final start = DateTime(month.year, month.month, 15, 12);
      final testStart = tester.binding.clock.now();
      agendaNow =
          () => start.add(tester.binding.clock.now().difference(testStart));
      Assignment work(String id, int seconds, {String status = 'pending'}) =>
          Assignment(
              id: id,
              courseName: '课程 $id',
              title: id,
              status: status,
              deadlineAt: start.add(Duration(seconds: seconds)),
              requirementsText: '',
              lastSyncedAt: start);
      store.replaceAssignmentsForTest([
        work('之前已截止', -1),
        work('马上截止', 10),
        work('仍可提交', 120),
        work('已经交过', -1, status: 'submitted'),
        work('提前提交', 60, status: 'submitted'),
        work('平台已关闭', 3600, status: 'ended'),
        work('cx:exam:future', 3600),
      ]);
      await tester.pumpWidget(MaterialApp(
          home: Scaffold(
              body: calendar
                  ? CalendarScreen(store: store)
                  : AssignmentListScreen(store: store))));
      await tester.pump(const Duration(milliseconds: 9999));
      expect(find.text('马上截止'), findsOneWidget);
      expect(find.text('之前已截止'), findsNothing);
      await tester.pump(const Duration(milliseconds: 1));
      expect(find.text('马上截止'), findsNothing);
      expect(find.text('仍可提交'), findsOneWidget);
      expect(feeds.examCalls, 0);
      await tester.pumpWidget(
          MaterialApp(home: Scaffold(body: StatsScreen(store: store))));
      for (final (label, value) in [('待完成', '1'), ('已完成', '1'), ('总计', '2')]) {
        final row = find
            .ancestor(of: find.text(label), matching: find.byType(Row))
            .first;
        expect(find.descendant(of: row, matching: find.text(value)),
            findsOneWidget);
      }
      expect(find.text('课程 马上截止'), findsNothing);
      expect(find.text('已过期'), findsNothing);
      expect(find.text('50%'), findsOneWidget);
      // A completed item still has a deadline while the statistics page is open.
      await tester.pump(const Duration(seconds: 50));
      expect(find.text('0%'), findsOneWidget);
      await tester.pump(const Duration(seconds: 60));
      expect(find.text('0%'), findsOneWidget);
      expect(find.text('暂无待完成课程'), findsOneWidget);
      final totalRow =
          find.ancestor(of: find.text('总计'), matching: find.byType(Row)).first;
      expect(find.descendant(of: totalRow, matching: find.text('0')),
          findsOneWidget);
    });
  }

  testWidgets(
      'returning from background rechecks elapsed deadlines with sync disabled',
      (tester) async {
    var time = DateTime.now();
    agendaNow = () => time;
    final due = time.add(const Duration(hours: 2));
    store.replaceAssignmentsForTest([
      Assignment(
          id: 'snzl:resumed',
          courseName: '数学',
          title: '后台期间截止',
          deadlineAt: due,
          status: 'pending',
          requirementsText: '',
          lastSyncedAt: time)
    ]);
    await tester.pumpWidget(StudyAssistantApp(
        assignmentStore: store,
        notificationService: notifications,
        updateService: _NoUpdate()));
    await tester.pumpAndSettle();
    expect(find.text('后台期间截止'), findsOneWidget);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    time = due;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(find.text('后台期间截止'), findsNothing);
    expect(feeds.examCalls, 0);
  });

  test('one reminder and detail for a two-source exam, including after re-sync',
      () async {
    await Future.wait([store.syncAssignments(), store.syncAssignments()]);
    expect(feeds.examCalls, 1);
    expect(notifications.tasks, hasLength(1));
    final otherId = '${Assignment.examListPrefix}b';
    expect(store.findAssignment(otherId)?.id, 'cx:exam:a');
    expect(store.findAssignment(otherId)?.requirementsText, contains('A201'));
    await store.updateCompletion(otherId, true);
    await store.syncAssignments();
    expect(store.visibleAssignments, isEmpty);
    expect(
        (await store.repository.loadAssignments()).every((e) => e.isCompleted),
        isTrue);
  });

  test(
      'exam endpoint failure preserves exams; a verified empty feed removes pending rows',
      () async {
    feeds.activity = false;
    await store.syncAssignments();
    feeds.examFails = true;
    await store.syncAssignments();
    expect(store.error, contains('部分平台同步失败'));
    expect(store.visibleAssignments.single.id, '${Assignment.examListPrefix}b');
    feeds.examFails = false;
    feeds.listed = false;
    await store.syncAssignments();
    expect(store.visibleAssignments, isEmpty);
    expect(store.error, isNull);
  });

  test(
      'a different account cannot inherit cached lessons, past exams or completion markers',
      () async {
    await store.syncAssignments();
    await store.updateCompletion('cx:exam:a', true);
    await store.syncTimetable();
    feeds.activity = false;
    feeds.listed = false;
    expect(
        await store.loginChaoxing(
            account: 'b', password: 'test', agreementAccepted: true),
        isTrue);
    expect(store.assignments, isEmpty);
    expect(await store.cachedTimetable(), isNull);
    feeds.activity = true;
    await store.syncAssignments();
    expect(store.visibleAssignments.single.id, 'cx:exam:a');
  });

  test('late timetable response cannot recreate a logged-out cache', () async {
    final delayed = Completer<TimetableWeek>();
    feeds.delayed = delayed;
    final pending = store.syncTimetable();
    await feeds.requestStarted.future;
    await store.logout();
    delayed.complete(_week(2));
    await expectLater(pending, throwsStateError);
    expect(
        (await SharedPreferences.getInstance())
            .containsKey('chaoxing_timetable_v1'),
        isFalse);
  });

  testWidgets(
      'calendar opens exam details and navigates cached, failed and empty timetable weeks',
      (tester) async {
    await tester.runAsync(store.syncAssignments);
    await tester.pumpWidget(StudyAssistantApp(
        assignmentStore: store,
        notificationService: notifications,
        updateService: _NoUpdate()));
    await tester.tap(find.text('日历'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('考试安排'));
    await tester.pumpAndSettle();
    expect(find.text('最近一场'), findsOneWidget);
    expect(find.text('A201'), findsOneWidget);
    await tester.tap(find.text('期末考试'));
    await tester.pumpAndSettle();
    expect(find.textContaining('A201'), findsWidgets);
    await tester.tap(find.text('返回'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    await tester.tap(find.text('课表'));
    await tester.pumpAndSettle();
    expect(find.text('第 2 周 / 共 3 周'), findsOneWidget);
    expect(find.textContaining('08:00–09:40'), findsOneWidget);
    await tester.tap(find.text('二'));
    await tester.pumpAndSettle();
    expect(find.text('当天没有课程'), findsOneWidget);
    expect(find.text('高等数学'), findsNothing);
    await tester.tap(find.text('查看全周'));
    await tester.pumpAndSettle();
    expect(find.text('高等数学'), findsOneWidget);
    await tester.tap(find.text('一'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('下一周'));
    await tester.pumpAndSettle();
    expect(find.text('本周没有课程'), findsOneWidget);
    feeds.timetableFails = true;
    await tester.tap(find.byTooltip('上一周'));
    await tester.pumpAndSettle();
    expect(find.textContaining('本地记录'), findsOneWidget);
    expect(find.text('高等数学'), findsOneWidget);
    expect(feeds.weeks, [null, 3, 2]);
    await tester.tap(find.text('回到本周'));
    await tester.pumpAndSettle();
    expect(find.text('第 2 周 / 共 3 周'), findsOneWidget);
    expect(find.text('高等数学'), findsOneWidget);
    expect(feeds.weeks, [null, 3, 2, null]);
  });

  for (final offline in [false, true]) {
    testWidgets(
        'returning to today restores both lessons ${offline ? 'from the v1.2.3 cache' : 'from the school timetable'}',
        (tester) async {
      // Thursday just after midnight in China, still Wednesday in UTC.
      agendaNow = () => DateTime.utc(2026, 12, 30, 16, 5);
      final week = ChaoxingTimetableParser.parse({
        'result': 1,
        'data': {
          'curriculum': {
            'uuid': 'test-term',
            'firstWeekDate': '2026-12-28T00:00:00+08:00',
            'currentWeek': 1,
            'maxWeek': 16,
          },
          'lessonArray': [
            for (final (name, day, section) in [
              ('今日早课', DateTime.thursday, 1),
              ('今日午课', DateTime.thursday, 5),
              ('另一天的课', DateTime.tuesday, 3),
            ])
              {
                'name': name,
                'dayOfWeek': day,
                'beginNumber': section,
                'length': 2
              },
          ],
        }
      });
      if (offline) {
        // v1.2.3 took the UTC date of Monday at midnight in China (Sunday).
        final oldFirst = DateTime(2026, 12, 27).toIso8601String();
        final oldTerm = 'test-term/$oldFirst';
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(
            'chaoxing_timetable_v1',
            jsonEncode({
              'owner': 'a',
              'term': oldTerm,
              'current': 1,
              'weeks': {
                '1': {...week.toJson(), 'term': oldTerm, 'first': oldFirst}
              },
            }));
        feeds.timetableFails = true;
      } else {
        feeds.delayed = Completer<TimetableWeek>()..complete(week);
      }

      await tester.pumpWidget(
          MaterialApp(home: Scaffold(body: TimetableScreen(store: store))));
      await tester.pumpAndSettle();
      expect(find.text('今日早课'), findsOneWidget);
      final other = find.bySemanticsLabel(RegExp('^星期二，'));
      await tester.tap(other);
      await tester.pumpAndSettle();
      expect(find.text('另一天的课'), findsOneWidget);
      expect(find.text('今日早课'), findsNothing);
      await tester.tap(find.text('今天'));
      await tester.pumpAndSettle();
      expect(find.text('当天没有课程'), findsNothing);
      expect(find.text('今日早课'), findsOneWidget);
      expect(find.text('今日午课'), findsOneWidget);
      expect(find.text('另一天的课'), findsNothing);
      // An empty neighbouring day must not clear the underlying week either.
      await tester.tap(find.bySemanticsLabel(RegExp('^星期五，')));
      await tester.pumpAndSettle();
      expect(find.text('当天没有课程'), findsOneWidget);
      expect(find.text('今日午课'), findsNothing);
      await tester.tap(find.text('今天'));
      await tester.pumpAndSettle();
      expect(find.text('今日早课'), findsOneWidget);
      expect(find.text('今日午课'), findsOneWidget);
      expect(feeds.weeks, [null]);
      if (offline) {
        // A fresh copy of the same week must not undo a selection made
        // while the corrected offline copy is still on screen.
        feeds.timetableFails = false;
        final refresh = Completer<TimetableWeek>();
        feeds.delayed = refresh;
        await tester.tap(find.byTooltip('刷新课表'));
        await tester.pump();
        await tester.tap(other);
        await tester.pump();
        await tester.tap(find.text('今天'));
        await tester.pump();
        refresh.complete(week);
        await tester.pumpAndSettle();
        expect(find.text('今日早课'), findsOneWidget);
        expect(find.text('今日午课'), findsOneWidget);
        expect(find.text('另一天的课'), findsNothing);
        expect(feeds.weeks, [null, null]);
      }
    });
  }

  testWidgets(
      'returning to a genuinely free today keeps the rest of the week visible',
      (tester) async {
    // The fixture has one Monday lesson in week 2. Today is Thursday.
    agendaNow = () => DateTime.utc(2026, 9, 17, 4);
    await tester.pumpWidget(
        MaterialApp(home: Scaffold(body: TimetableScreen(store: store))));
    await tester.pumpAndSettle();
    expect(find.text('高等数学'), findsOneWidget);
    await tester.tap(find.bySemanticsLabel(RegExp('^星期一，')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('今天'));
    await tester.pumpAndSettle();
    expect(find.text('今天没有课程，以下是本周其他日期的课。'), findsOneWidget);
    expect(find.text('星期一'), findsOneWidget);
    expect(find.text('高等数学'), findsOneWidget);
    expect(feeds.weeks, [null]);
  });

  testWidgets(
      'system back from academic pages keeps the selected calendar month',
      (tester) async {
    await tester.pumpWidget(StudyAssistantApp(
        assignmentStore: store,
        notificationService: notifications,
        updateService: _NoUpdate()));
    await tester.tap(find.text('日历'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('下个月'));
    await tester.pumpAndSettle();
    final now = DateTime.now();
    final month = DateFormat('yyyy年M月', 'zh_CN')
        .format(DateTime(now.year, now.month + 1));
    for (final page in ['考试安排', '课表']) {
      await tester.tap(find.text(page));
      await tester.pumpAndSettle();
      expect(find.byType(BackButton), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text(month), findsOneWidget);
    }
  });

  testWidgets(
      'large text and long exam titles fit a narrow phone; ongoing, undated and historical exams stay distinct',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 1800);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final now = DateTime.now();
    Assignment exam(String title, {DateTime? start, DateTime? end}) =>
        Assignment(
            id: 'cx:exam:$title',
            title: title,
            courseName: '信息技术基础',
            deadlineAt: start ?? end,
            examStartsAt: start,
            examEndsAt: end,
            requirementsText: '地点：大学城校区教学楼二号楼第五层实验室',
            status: 'pending',
            lastSyncedAt: now);
    final ongoing = exam('计算机科学与技术专业综合实验实践期末考试',
        start: now.subtract(const Duration(minutes: 5)),
        end: now.add(const Duration(hours: 2)));
    store.replaceAssignmentsForTest([
      ongoing,
      exam('口试'),
      exam('笔试', end: now.subtract(const Duration(days: 1)))
    ]);
    Widget page(Widget child) => MaterialApp(
        home: MediaQuery(
            data: const MediaQueryData(textScaler: TextScaler.linear(1.7)),
            child: Scaffold(body: child)));
    await tester.pumpWidget(page(ExamScreen(store: store)));
    expect(find.text('正在进行'), findsOneWidget);
    expect(find.text(ongoing.title), findsOneWidget);
    expect(find.text('时间待定'), findsOneWidget);
    expect(find.text('已结束'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(page(TimetableScreen(store: store)));
    await tester.pumpAndSettle();
    expect(find.text('孙老师'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

TimetableWeek _week(int n) => TimetableWeek(
    number: n,
    maxWeek: 3,
    term: 'autumn',
    firstMonday: DateTime(2026, 9, 7),
    updatedAt: DateTime(2026, 9, 14),
    lessons: n == 3
        ? []
        : const [
            TimetableLesson(
                name: '高等数学',
                weekday: 1,
                firstSection: 1,
                sections: 2,
                room: 'A201',
                teacher: '孙老师',
                hours: '08:00–09:40')
          ]);

class _Feeds extends ChaoxingLocalClient {
  final start = DateTime.now().add(const Duration(days: 5));
  bool activity = true;
  bool listed = true;
  bool examFails = false;
  bool timetableFails = false;
  int examCalls = 0;
  final weeks = <int?>[];
  Completer<TimetableWeek>? delayed;
  final requestStarted = Completer<void>();

  @override
  bool get hasSession => true;
  @override
  Future<ChaoxingLoginResult> login(
          {required String account, required String password}) async =>
      const ChaoxingLoginResult(success: true);

  Assignment _exam(String id) => Assignment(
      id: id,
      title: '期末考试',
      courseName: '数学',
      deadlineAt: start,
      examStartsAt: start,
      examEndsAt: start.add(const Duration(hours: 2)),
      requirementsText: id.startsWith('cx:') ? '地点：A201' : '考试状态：未开始',
      status: 'pending',
      lastSyncedAt: start);
  @override
  Future<List<Assignment>> fetchAssignments() async =>
      [if (activity) _exam('cx:exam:a')];
  @override
  Future<List<Assignment>> fetchExamList() async {
    examCalls++;
    if (examFails) throw const FormatException('invalid page');
    return [if (listed) _exam('${Assignment.examListPrefix}b')];
  }

  @override
  Future<TimetableWeek> fetchTimetable({int? week}) async {
    weeks.add(week);
    if (!requestStarted.isCompleted) requestStarted.complete();
    if (timetableFails) throw const FormatException('offline');
    return delayed?.future ?? Future.value(_week(week ?? 2));
  }
}

class _Notifications extends LocalNotificationService {
  List<Assignment> tasks = [];
  @override
  Future<void> rescheduleAssignments(List<Assignment> assignments,
      {List<int>? offsetsMinutes}) async {
    tasks = assignments;
  }
}

class _WidgetSnapshot extends WidgetSnapshotService {
  @override
  Future<void> saveAssignments(List<Assignment> assignments) async {}
  @override
  Future<void> saveSnapshot(List<WidgetSnapshotItem> items) async {}
}

class _NoUpdate extends AppUpdateService {
  @override
  Future<AppUpdateInfo?> checkForUpdate(
          {required String currentVersionName,
          required int currentVersionCode}) async =>
      null;
}

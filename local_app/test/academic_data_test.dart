import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:study_assistant_mobile/src/local/chaoxing_api_parser.dart';
import 'package:study_assistant_mobile/src/local/chaoxing_assignment_parser.dart';
import 'package:study_assistant_mobile/src/local/chaoxing_exam_parser.dart';
import 'package:study_assistant_mobile/src/local/chaoxing_local_client.dart';
import 'package:study_assistant_mobile/src/local/chaoxing_timetable_parser.dart';
import 'package:study_assistant_mobile/src/local/local_assignment_repository.dart';
import 'package:study_assistant_mobile/src/local/shuni_zuiling_assignment_parser.dart';
import 'package:study_assistant_mobile/src/local/timetable_cache.dart';
import 'package:study_assistant_mobile/src/models/assignment.dart';

const course =
    ChaoxingCourseRef(courseId: '10', clazzId: '20', courseName: '数学');
const examHtml = '''
<table><tr><th>编号</th><th>考试名称</th><th>考试时间</th><th>时长</th><th>考试状态</th><th>作答状态</th></tr>
<tr class="dataTr"><td>101</td><td>期末 &amp; 实验</td><td>2026-12-10 08:30 至 10:30</td><td>120分钟</td><td>未开始</td><td>未作答</td></tr>
<tr class="dataTr"><td>102</td><td>口试</td><td>待定</td><td></td><td>未开始</td><td>未作答</td></tr></table>
''';

Map<String, dynamic> timetableData({String term = 'autumn'}) => {
      'result': 1,
      'data': {
        'curriculum': {
          'uuid': term,
          'currentWeek': 2,
          'maxWeek': 16,
          'firstWeekDate': DateTime.utc(2026, 9, 6, 16).millisecondsSinceEpoch,
          'earlyMorningSection': 1,
          'lessonTimeConfigArray': ['7:00-7:50', '8:00-8:50', '9:00-9:50']
        },
        'lessonArray': [
          {
            'name': '数学',
            'dayOfWeek': 1,
            'beginNumber': 1,
            'length': 2,
            'location': 'A201',
            'teacherName': '李老师'
          },
          {
            'name': '实验',
            'dayOfWeek': 2,
            'beginNumber': 8,
            'length': 1,
            'location': '实验楼'
          },
        ],
      }
    };

void main() {
  test('platform closure excludes even submitted work across sync and restart',
      () {
    final now = DateTime(2026, 12, 9);
    final activity = ChaoxingApiParser.parseActivityAssignments({
      'activeList': [
        {
          'id': 'one',
          'activeTypeName': '作业',
          'name': '阅读',
          'statusName': '已提交',
          'state': '已关闭'
        }
      ]
    }, course, now: now)
        .single;
    final shuni = ShuniZuilingAssignmentParser.parseJson({
      'list': [
        {
          'id': 'two',
          'title': '预习',
          'endTime': '2026-12-20 18:00:00',
          'submission_status': 'submitted',
          'statusName': '已截止'
        }
      ]
    }, now: now)
        .single;
    for (final item in [activity, shuni]) {
      final cached = Assignment.fromJson(item.toJson());
      expect(cached.isCompleted, isTrue);
      expect(cached.hasEndedAt(now), isTrue);
      final reopened =
          item.copyWith(status: 'pending', closedByPlatform: false);
      final saved =
          LocalAssignmentRepository.mergeAssignments([cached], [reopened])
              .single;
      expect(saved.isCompleted, isTrue);
      expect(saved.hasEndedAt(now), isFalse);
      final closedAgain = LocalAssignmentRepository.mergeAssignments(
          [saved], [reopened.copyWith(closedByPlatform: true)]).single;
      expect(closedAgain.isCompleted, isTrue);
      expect(closedAgain.hasEndedAt(now), isTrue);
    }
  });

  test(
      'platform closure beats pending status even if a deadline is missing or later',
      () {
    final now = DateTime(2026, 12, 9, 9);
    final html = ChaoxingAssignmentParser.parseWorkHtml('''
      <li class="work-item" data-id="closed"><p>实验作业</p><span class="status">未提交</span><span class="fr">作业已截止</span></li>
      <li class="work-item" data-id="open"><p>作业二</p><span class="status">未提交</span><p class="desc">分析已截止的项目。</p></li>
    ''',
        fallbackCourseName: '实验',
        sourcePrefix: 'default',
        baseUri: Uri.parse('https://mooc1.chaoxing.com'),
        now: now);
    expect(html.first.deadlineAt, isNull);
    expect(html.first.isVisibleAt(now), isFalse);
    expect(html.last.isVisibleAt(now), isTrue);
    final activity = ChaoxingApiParser.parseActivityAssignments({
      'activeList': [
        {
          'activeType': 47,
          'id': 'a',
          'name': '实验作业',
          'statusName': '已截止',
          'state': '未提交'
        }
      ],
    }, course, now: now)
        .single;
    final shuni = ShuniZuilingAssignmentParser.parseJson({
      'list': [
        {
          'id': 'b',
          'title': '实验作业',
          'endTime': '2026-12-20 09:00:00',
          'submission_status': 'not_submitted',
          'statusName': '已结束'
        }
      ],
    }, now: now)
        .single;
    for (final item in [html.first, activity, shuni]) {
      expect(item.isCompleted, isFalse);
      expect(item.isVisibleAt(now), isFalse);
    }
  });

  test(
      'nested homework list retains separate cards with single-quoted attributes',
      () {
    final parsed = ChaoxingAssignmentParser.parseWorkHtml(
        """<div class='homework-list'><li data-id='a'><p>阅读一</p></li>
         <li data-id='b'><p>阅读二</p></li></div>""",
        fallbackCourseName: '语文',
        sourcePrefix: 'default',
        baseUri: Uri.parse('https://mooc1.chaoxing.com'));
    expect(parsed.map((e) => e.id), ['cx:default:a', 'cx:default:b']);
  });
  test('exam list distinguishes pending, undated and authenticated empty pages',
      () {
    final exams = ChaoxingExamParser.parse(examHtml);
    expect(exams.first.id, '${Assignment.examListPrefix}101');
    expect(exams.first.title, '期末 & 实验');
    expect(exams.first.examEndsAt, DateTime(2026, 12, 10, 10, 30));
    expect(exams.first.isVisibleAt(DateTime(2026, 12, 10, 9)), isTrue);
    expect(exams.first.isVisibleAt(DateTime(2026, 12, 10, 10, 30)), isFalse);
    expect(exams.last.deadlineAt, isNull);
    expect(exams.last.isVisibleAt(DateTime(2027)), isTrue);
    expect(ChaoxingExamParser.parse('<p>暂无考试</p>'), isEmpty);
    expect(() => ChaoxingExamParser.parse('<h1>登录学习通</h1>'),
        throwsFormatException);
  });

  test(
      'exam start falls back past invalid fields and remains visible during its window',
      () {
    final start = DateTime(2026, 12, 10, 8, 30);
    final incoming = {
      'activeList': [
        {
          'id': '2',
          'activeType': 49,
          'name': '笔试',
          'examStartTime': '0',
          'startTime': start.millisecondsSinceEpoch ~/ 1000,
          'examDuration': 120
        },
        {
          'id': '3',
          'activeType': 47,
          'name': '期末复习作业',
          'endTime': start.millisecondsSinceEpoch
        },
      ]
    };
    final exam = ChaoxingApiParser.parseActivityExamAssignments(
            incoming, course,
            now: start)
        .single;
    expect(exam.examStartsAt, start);
    expect(exam.examEndsAt, start.add(const Duration(hours: 2)));
    expect(
        Assignment.fromJson(exam.toJson())
            .isVisibleAt(start.add(const Duration(minutes: 10))),
        isTrue);
    expect(
        ChaoxingApiParser.parseActivityAssignments(incoming, course)
            .single
            .isExam,
        isFalse);
  });

  test(
      'work pages use the labelled deadline and retain undated tasks without inventing alarms',
      () {
    final items = ChaoxingAssignmentParser.parseWorkHtml('''
    <li class="work-item" data-id="w1"><p>阅读</p>开始时间：2026-12-01 08:00 截止时间：2026-12-10 18:00</li>
    <li class="work-item" data-id="w2"><p>讨论</p></li>''',
        fallbackCourseName: '语文',
        sourcePrefix: 'default',
        baseUri: Uri.parse('https://mooc1.chaoxing.com'));
    expect(items.first.deadlineAt, DateTime(2026, 12, 10, 18));
    expect(items.last.deadlineAt, isNull);
    expect(items.last.isOverdue, isFalse);
    expect(
        ChaoxingAssignmentParser.parseWorkHtml('<p>暂无作业</p>',
            fallbackCourseName: '语文',
            sourcePrefix: 'default',
            baseUri: Uri.parse('https://mooc1.chaoxing.com')),
        isEmpty);
  });

  test('a work start time neither sets a deadline nor masks a countdown', () {
    final now = DateTime(2026, 12, 9, 12);
    final items = ChaoxingAssignmentParser.parseWorkHtml('''
    <li class="work-item" data-id="a"><p>预习</p>开始时间：2026-12-01 08:00</li>
    <li class="work-item" data-id="b"><p>复习</p>发布时间：2026-12-02 09:00 剩余 2 小时</li>''',
        fallbackCourseName: '语文',
        sourcePrefix: 'default',
        baseUri: Uri.parse('https://mooc1.chaoxing.com'),
        now: now);
    expect(items, hasLength(2));
    expect(items.first.deadlineAt, isNull);
    expect(items.last.deadlineAt, now.add(const Duration(hours: 2)));
  });

  test(
      'timetable uses the requested week, school clock and early-section offset',
      () {
    final week = ChaoxingTimetableParser.parse(timetableData(), week: 3);
    expect(week.number, 3);
    expect(week.dateForDay(1), DateTime(2026, 9, 21));
    expect(week.lessons.first.hours, '08:00–09:50');
    expect(week.lessons.first.sectionLabel, '第 1–2 节');
    expect(week.lessons.first.teacher, '李老师');
    expect(week.lessons.last.hours, isEmpty);
    final empty = timetableData();
    empty['data']['lessonArray'] = [];
    expect(ChaoxingTimetableParser.parse(empty).lessons, isEmpty);
    expect(() => ChaoxingTimetableParser.parse({'result': 0}),
        throwsFormatException);
  });

  test('all school date formats put lessons on the same local calendar day',
      () {
    for (final first in [
      '2026-09-07',
      '2026-09-07T00:00:00+08:00',
      '2026-09-06T16:00:00Z',
      DateTime.utc(2026, 9, 6, 16).millisecondsSinceEpoch,
      DateTime.utc(2026, 9, 6, 16).millisecondsSinceEpoch ~/ 1000,
    ]) {
      final data = timetableData();
      data['data']['curriculum']['firstWeekDate'] = first;
      final week = ChaoxingTimetableParser.parse(data);
      expect(week.dateForDay(DateTime.monday), DateTime(2026, 9, 14),
          reason: '$first');
      expect(week.dateForDay(DateTime.sunday), DateTime(2026, 9, 20),
          reason: '$first');
    }
    final fallback = timetableData();
    final curriculum = fallback['data']['curriculum'] as Map;
    curriculum['firstWeekDate'] = '';
    curriculum['firstWeekDateReal'] = '2026-09-09';
    expect(
        ChaoxingTimetableParser.parse(fallback).dateForDay(DateTime.wednesday),
        DateTime(2026, 9, 16));
  });

  test(
      'refresh after correcting a cached term keeps the other week and current pointer',
      () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final corrected = ChaoxingTimetableParser.parse(timetableData());
    final oldFirst = DateTime(2026, 9, 6).toIso8601String();
    final oldTerm = 'autumn/$oldFirst';
    await prefs.setString(
        'chaoxing_timetable_v1',
        jsonEncode({
          'owner': 'a',
          'term': oldTerm,
          'current': 2,
          'weeks': {
            for (final n in [2, 3])
              '$n': {
                ...corrected.toJson(),
                'week': n,
                'term': oldTerm,
                'first': oldFirst
              }
          }
        }));
    expect(TimetableCache.get(prefs, 'a', null)?.term, corrected.term);
    await TimetableCache.save(prefs, 'a', corrected, current: true);
    expect(TimetableCache.get(prefs, 'a', 3)?.dateForDay(1),
        DateTime(2026, 9, 21));
    expect(TimetableCache.get(prefs, 'a', null)?.dateForDay(1),
        DateTime(2026, 9, 14));
  });

  test('weekly cache is isolated by account and invalidated across terms',
      () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final first = ChaoxingTimetableParser.parse(timetableData());
    await TimetableCache.save(prefs, 'a', first, current: true);
    await TimetableCache.save(
        prefs, 'a', ChaoxingTimetableParser.parse(timetableData(), week: 3),
        current: false);
    expect(TimetableCache.get(prefs, 'a', null)?.number, 2);
    expect(TimetableCache.get(prefs, 'a', 3)?.lessons.first.room, 'A201');
    expect(TimetableCache.get(prefs, 'b', 3), isNull);
    await TimetableCache.save(prefs, 'a',
        ChaoxingTimetableParser.parse(timetableData(term: 'spring')),
        current: true);
    expect(TimetableCache.get(prefs, 'a', 3), isNull);
    // Browsing another term's week does not establish which week is "本周".
    await TimetableCache.save(prefs, 'a',
        ChaoxingTimetableParser.parse(timetableData(term: 'next'), week: 4),
        current: false);
    expect(TimetableCache.get(prefs, 'a', null), isNull);
    expect(TimetableCache.get(prefs, 'a', 4)?.number, 4);
  });

  test('a damaged cached week can be replaced by the next refresh', () async {
    const key = 'chaoxing_timetable_v1';
    SharedPreferences.setMockInitialValues({key: false});
    final prefs = await SharedPreferences.getInstance();
    expect(TimetableCache.get(prefs, 'a', null), isNull);
    final week = ChaoxingTimetableParser.parse(timetableData());
    final broken = week.toJson();
    broken['lessons'][0]['day'] = 8;
    await prefs.setString(
        key,
        jsonEncode({
          'owner': 'a',
          'term': week.term,
          'current': 2,
          'weeks': {'2': broken},
        }));
    expect(TimetableCache.get(prefs, 'a', null), isNull);
    await TimetableCache.save(prefs, 'a', week, current: true);
    expect(TimetableCache.get(prefs, 'a', null)?.lessons.first.weekday,
        DateTime.monday);
  });

  test('campus and week-specific clock tables use their own section offsets',
      () {
    final data = timetableData();
    final curriculum = data['data']['curriculum'] as Map;
    curriculum['campusLessonTimeConfigArray'] = [
      {
        'timeConfig': ['08:10-08:55', '09:05-09:50']
      }
    ];
    curriculum['weeksLessonTimeConfigArray'] = [
      {
        'weeks': '3,4',
        'earlyMorningSection': 1,
        'timeConfig': ['07:10-07:55', '08:15-09:00', '09:10-09:55']
      }
    ];
    expect(ChaoxingTimetableParser.parse(data, week: 2).lessons.first.hours,
        '08:10–09:50');
    expect(ChaoxingTimetableParser.parse(data, week: 3).lessons.first.hours,
        '08:15–09:55');
  });

  test(
      'authenticated client reads both academic feeds and ignores external SSO redirects',
      () async {
    final requests = <RequestOptions>[];
    final dio = Dio()
      ..interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
        requests.add(options);
        final path = options.uri.path;
        final data = switch (path) {
          '/v11/loginregister' => {
              'status': true,
              'url': 'https://unrelated.example/login'
            },
          '/pc/curriculum/getMyLessons' => timetableData(),
          '/exam-ans/exam/test/examcode/examlist' => examHtml,
          _ => '',
        };
        handler.resolve(Response(
            requestOptions: options,
            statusCode: 200,
            data: data,
            headers: path == '/v11/loginregister'
                ? Headers.fromMap({
                    'set-cookie': ['UID=42; Path=/']
                  })
                : null));
      }));
    final client = ChaoxingLocalClient(dio: dio);
    expect((await client.login(account: 'student', password: 'test')).success,
        isTrue);
    expect((await client.fetchTimetable(week: 3)).number, 3);
    expect((await client.fetchExamList()).length, 2);
    final request =
        requests.singleWhere((r) => r.uri.host == 'kb.chaoxing.com');
    expect(request.method, 'GET');
    expect(request.uri.queryParameters['week'], '3');
    expect(request.headers['Cookie'], 'UID=42');
    expect(requests.any((r) => r.uri.host == 'unrelated.example'), isFalse);
    client.clearSession();
    await expectLater(client.fetchTimetable(), throwsStateError);
  });

  test(
      'migrates old auto-completed exams and preserves healthy rows in a mixed cache',
      () async {
    final start = DateTime(2026, 12, 10);
    final json = Assignment(
            id: 'cx:exam:42',
            courseName: '数学',
            title: '期末考试',
            deadlineAt: start,
            status: 'completed',
            completedAt: start,
            lastSyncedAt: start,
            requirementsText: '')
        .toJson()
      ..remove('examStartsAt')
      ..remove('examEndsAt');
    SharedPreferences.setMockInitialValues({
      'local_assignments': jsonEncode([
        json,
        {'id': 'broken'}
      ]),
      'local_hidden_completed_assignment_ids': ['cx:exam:42', 'unrelated']
    });
    final repository = LocalAssignmentRepository();
    expect((await repository.loadAssignments()).single.isCompleted, isFalse);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getStringList('local_hidden_completed_assignment_ids'),
        ['unrelated']);
    expect((await repository.loadAssignments()).single.id, 'cx:exam:42');
  });
}

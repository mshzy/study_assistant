import 'package:flutter_test/flutter_test.dart';
import 'package:study_assistant_mobile/src/local/chaoxing_api_parser.dart';

void main() {
  test('mixed course activities need homework evidence', () {
    const course =
        ChaoxingCourseRef(courseId: '1', clazzId: '2', courseName: '竞赛交流');
    final feed = {
      'activeList': [
        {
          'id': 1,
          'nameOne': '蓝桥杯软件赛、电子赛、人工智能赛、专项赛（鸿蒙应用开发）报名截至倒计时10天！',
          'activeType': 47,
          'content': '{"creatorRealName":"示例","idCode":"sample"}',
          'endTime': '2026-12-10 09:44:00',
        },
        {'id': 2, 'nameOne': '班级交流活动', 'activeType': 43},
        {'id': 3, 'nameOne': '作业反馈', 'activeType': 47, 'activeTypeName': '问卷'},
        {'id': 4, 'nameOne': '作业讲评签到', 'activeType': 2},
        {'id': 5, 'nameOne': '设计竞赛报名系统', 'activeTypeName': '作业'},
        {'id': 6, 'nameOne': '阅读第三章', 'workId': 123},
        {'id': 7, 'nameOne': '章节作业', 'activeType': 47},
        {'id': 8, 'nameOne': '期末考试报名通知', 'activeTypeName': '通知'},
        {'id': 9, 'nameOne': '作业：撰写竞赛报名通知', 'activeTypeName': '作业'},
        {'id': 10, 'nameOne': '作业发布时间调整', 'activeType': 47},
        {
          'id': 11,
          'nameOne': '实验报告',
          'activeUrl': '/work/doHomeWorkNew?workId=135'
        },
      ],
    };
    expect(
        ChaoxingApiParser.parseActivityAssignments(feed, course)
            .map((item) => item.title),
        ['设计竞赛报名系统', '阅读第三章', '章节作业', '作业：撰写竞赛报名通知', '实验报告']);
    expect(
        ChaoxingApiParser.parseActivityExamAssignments(feed, course), isEmpty);
  });

  test('parses backclazzdata course list', () {
    final courses = ChaoxingApiParser.parseCourseRefs({
      'channelList': [
        {
          'key': 'fallback-class',
          'content': {
            'cpi': 789,
            'clazz': {
              'data': [
                {'id': 222},
              ],
            },
            'course': {
              'data': [
                {'id': 111, 'name': '大学英语'},
              ],
            },
          },
        },
      ],
    });

    expect(courses, hasLength(1));
    expect(courses.first.courseId, '111');
    expect(courses.first.clazzId, '222');
    expect(courses.first.courseName, '大学英语');
    expect(courses.first.cpi, '789');
  });

  test('parses active list homework items into assignments', () {
    final assignments = ChaoxingApiParser.parseActivityAssignments(
      {
        'data': {
          'activeList': [
            {
              'id': 333,
              'nameOne': '章节作业',
              'activeType': 47,
              'status': 1,
              'endTime': '2026-05-07 08:00:00',
            },
            {
              'id': 444,
              'nameOne': '课堂签到',
              'activeType': 2,
              'status': 1,
              'endTime': '2026-05-07 08:00:00',
            },
            {
              'id': 445,
              'nameOne': '课程投票',
              'activeType': 6,
              'status': 1,
              'endTime': '2026-05-07 08:00:00',
            },
          ],
        },
      },
      ChaoxingCourseRef(
        courseId: '111',
        clazzId: '222',
        courseName: '大学英语',
        cpi: '789',
      ),
      now: DateTime(2026, 5, 5, 8),
    );

    expect(assignments, hasLength(1));
    expect(assignments.first.id, 'cx:activity:333');
    expect(assignments.first.title, '章节作业');
    expect(assignments.first.courseName, '大学英语');
    expect(assignments.first.deadlineAt, DateTime(2026, 5, 7, 8));
    expect(assignments.first.submitUrl, contains('courseid=111'));
  });

  test('parses active list exams into assignment items', () {
    final assignments = ChaoxingApiParser.parseActivityExamAssignments(
      {
        'data': {
          'activeList': [
            {
              'id': 777,
              'nameOne': '期末考试',
              'activeType': 49,
              'endTime': '2026-06-20 09:30:00',
              'examPlace': '教学楼 A201',
              'examDuration': '120',
            },
            {
              'id': 778,
              'nameOne': '课堂签到',
              'activeType': 2,
              'endTime': '2026-06-20 09:30:00',
            },
          ],
        },
      },
      ChaoxingCourseRef(
        courseId: '111',
        clazzId: '222',
        courseName: '大学英语',
        cpi: '789',
      ),
      now: DateTime(2026, 5, 5, 8),
    );

    expect(assignments, hasLength(1));
    expect(assignments.first.id, 'cx:exam:777');
    expect(assignments.first.title, '期末考试');
    expect(assignments.first.courseName, '大学英语');
    expect(assignments.first.deadlineAt, DateTime(2026, 6, 20, 9, 30));
    expect(assignments.first.requirementsText, contains('教学楼 A201'));
    expect(assignments.first.requirementsText, contains('120 分钟'));
    expect(assignments.first.status, 'pending');
    expect(assignments.first.submitUrl, contains('activeId=777'));
  });

  test(
    'keeps unfinished peer review homework and skips completed peer review homework',
    () {
      final assignments = ChaoxingApiParser.parseActivityAssignments(
        {
          'data': {
            'activeList': [
              {
                'id': 555,
                'nameOne': '互评作业',
                'activeType': 47,
                'status': 2,
                'statusName': '已互评',
                'endTime': '2026-05-07 08:00:00',
              },
              {
                'id': 556,
                'nameOne': '互评作业',
                'activeType': 47,
                'status': 1,
                'statusName': '未完成',
                'endTime': '2026-05-08 08:00:00',
              },
            ],
          },
        },
        ChaoxingCourseRef(
          courseId: '111',
          clazzId: '222',
          courseName: '大学英语',
          cpi: '789',
        ),
        now: DateTime(2026, 5, 5, 8),
      );

      expect(assignments, hasLength(1));
      expect(assignments.first.id, 'cx:activity:556');
    },
  );

  test('does not treat numeric activity status as submission status', () {
    final assignments = ChaoxingApiParser.parseActivityAssignments(
      {
        'data': {
          'activeList': [
            {
              'id': 888,
              'nameOne': '章节作业',
              'activeType': 47,
              'status': 2,
              'endTime': '2026-05-07 08:00:00',
            },
          ],
        },
      },
      const ChaoxingCourseRef(
        courseId: '111',
        clazzId: '222',
        courseName: '大学英语',
      ),
      now: DateTime(2026, 5, 5, 8),
    );

    expect(assignments.single.status, 'pending');
    expect(assignments.single.isCompleted, isFalse);
  });

  test('keeps peer review homework when description asks to complete review',
      () {
    final assignments = ChaoxingApiParser.parseActivityAssignments(
      {
        'data': {
          'activeList': [
            {
              'id': 889,
              'nameOne': '互评作业',
              'activeType': 47,
              'status': 1,
              'description': '请在截止前完成互评',
              'endTime': '2026-05-07 08:00:00',
            },
          ],
        },
      },
      const ChaoxingCourseRef(
        courseId: '111',
        clazzId: '222',
        courseName: '大学英语',
      ),
      now: DateTime(2026, 5, 5, 8),
    );

    expect(assignments.single.id, 'cx:activity:889');
    expect(assignments.single.status, 'pending');
  });

  test('parses ISO UTC homework deadline as local time', () {
    final assignments = ChaoxingApiParser.parseActivityAssignments(
      {
        'data': {
          'activeList': [
            {
              'id': 890,
              'nameOne': '章节作业',
              'activeType': 47,
              'status': 1,
              'endTime': '2026-06-01T15:59:10.900Z',
            },
          ],
        },
      },
      const ChaoxingCourseRef(
        courseId: '111',
        clazzId: '222',
        courseName: '大学英语',
      ),
      now: DateTime(2026, 5, 5, 8),
    );

    expect(
        assignments.single.deadlineAt, DateTime(2026, 6, 1, 23, 59, 10, 900));
  });

  test('parses exams that only provide start time', () {
    final assignments = ChaoxingApiParser.parseActivityExamAssignments(
      {
        'data': {
          'activeList': [
            {
              'id': 891,
              'nameOne': '期末考试',
              'activeType': 49,
              'startTime': '2026-06-20 09:30:00',
              'examDuration': '120',
            },
          ],
        },
      },
      const ChaoxingCourseRef(
        courseId: '111',
        clazzId: '222',
        courseName: '大学英语',
      ),
      now: DateTime(2026, 5, 5, 8),
    );

    expect(assignments.single.id, 'cx:exam:891');
    expect(assignments.single.deadlineAt, DateTime(2026, 6, 20, 9, 30));
  });
}

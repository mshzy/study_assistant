import '../models/assignment.dart';
import 'chaoxing_homework.dart';
import 'homework_status.dart';

enum _ActivityKind { homework, exam, other }

class ChaoxingCourseRef {
  const ChaoxingCourseRef({
    required this.courseId,
    required this.clazzId,
    required this.courseName,
    this.cpi,
  });

  final String courseId;
  final String clazzId;
  final String courseName;
  final String? cpi;
}

class ChaoxingApiParser {
  static List<ChaoxingCourseRef> parseCourseRefs(dynamic payload) {
    final roots = _asMap(payload);
    if (roots == null) {
      return [];
    }

    final channels = _asList(roots['channelList']) ??
        _asList(roots['data']) ??
        _asList(roots['courses']) ??
        const [];
    final courses = <ChaoxingCourseRef>[];
    for (final item in channels) {
      final channel = _asMap(item);
      if (channel == null) {
        continue;
      }
      final content = _asMap(channel['content']) ?? channel;
      final courseData = _firstMapFrom(content['course']) ??
          _asMap(content['course']) ??
          content;
      final clazzData = _firstMapFrom(content['clazz']) ??
          _asMap(content['clazz']) ??
          content;

      final courseId = _stringValue(
        courseData['id'] ?? content['courseId'] ?? content['courseid'],
      );
      final clazzId = _stringValue(
        clazzData['id'] ??
            channel['key'] ??
            content['clazzId'] ??
            content['clazzid'],
      );
      final courseName = _stringValue(
        courseData['name'] ??
            courseData['courseName'] ??
            content['name'] ??
            content['courseName'] ??
            channel['name'],
      );
      if (courseId == null ||
          clazzId == null ||
          courseName == null ||
          courseName.isEmpty) {
        continue;
      }

      courses.add(
        ChaoxingCourseRef(
          courseId: courseId,
          clazzId: clazzId,
          courseName: courseName,
          cpi: _stringValue(content['cpi'] ?? channel['cpi']),
        ),
      );
    }
    return courses;
  }

  static List<Assignment> parseActivityAssignments(
    dynamic payload,
    ChaoxingCourseRef course, {
    DateTime? now,
  }) {
    final parsedAt = now ?? DateTime.now();
    final root = _asMap(payload);
    if (root == null) {
      return [];
    }

    final data = _asMap(root['data']) ?? root;
    final activities = _asList(data['activeList']) ??
        _asList(data['list']) ??
        _asList(data['activities']) ??
        const [];
    final assignments = <Assignment>[];
    for (final item in activities) {
      final activity = _asMap(item);
      if (activity == null) continue;
      final title = _activityTitle(activity);
      if (title == null ||
          _activityKind(activity, title) != _ActivityKind.homework) {
        continue;
      }
      final id = _stringValue(
        activity['id'] ?? activity['activeId'] ?? activity['aid'],
      );
      if (_isCompletedPeerReview(activity, title)) {
        continue;
      }
      if (_isInvalidTitle(title)) {
        continue;
      }
      final deadline = _deadlineFrom(activity);
      if (id == null) {
        continue;
      }

      final statusName =
          _stringValue(activity['statusName'] ?? activity['stateName']);
      final state = _stringValue(activity['status'] ?? activity['state']);
      assignments.add(
        Assignment(
          id: 'cx:activity:$id',
          courseName: course.courseName,
          title: title,
          deadlineAt: deadline,
          requirementsText: _stringValue(
                activity['description'] ??
                    activity['content'] ??
                    activity['remark'],
              ) ??
              title,
          status: Assignment.statusFromChaoxing(statusName, state),
          closedByPlatform: homeworkClosed(
              [statusName, state, _stringValue(activity['statusText'])]),
          submitUrl: _activityUrl(course, id),
          lastSyncedAt: parsedAt,
        ),
      );
    }
    return assignments;
  }

  // ---------- Exam parsing ----------

  static List<Assignment> parseActivityExamAssignments(
    dynamic payload,
    ChaoxingCourseRef course, {
    DateTime? now,
  }) {
    final parsedAt = now ?? DateTime.now();
    final root = _asMap(payload);
    if (root == null) {
      return [];
    }

    final data = _asMap(root['data']) ?? root;
    final activities = _asList(data['activeList']) ??
        _asList(data['list']) ??
        _asList(data['activities']) ??
        const [];
    final assignments = <Assignment>[];
    for (final item in activities) {
      final activity = _asMap(item);
      if (activity == null) continue;
      final title = _activityTitle(activity);
      if (title == null ||
          _activityKind(activity, title) != _ActivityKind.exam) {
        continue;
      }
      final id = _stringValue(
        activity['id'] ?? activity['activeId'] ?? activity['aid'],
      );
      final start = _firstTime(activity, const [
        'examStartTime',
        'examTime',
        'startTime',
        'beginTime',
        'startDate'
      ]);
      final reportedEnd = _firstTime(activity, const ['examEndTime']) ??
          _deadlineFrom(activity);
      final examDate = start ?? reportedEnd;
      if (id == null) {
        continue;
      }

      final location = _stringValue(
        activity['location'] ??
            activity['address'] ??
            activity['place'] ??
            activity['examPlace'],
      );

      final durationStr = _stringValue(
        activity['duration'] ??
            activity['examDuration'] ??
            activity['timeLong'],
      );
      final durationMinutes =
          durationStr != null ? int.tryParse(durationStr) : null;

      final end =
          reportedEnd != null && (start == null || reportedEnd.isAfter(start))
              ? reportedEnd
              : start != null && durationMinutes != null && durationMinutes > 0
                  ? start.add(Duration(minutes: durationMinutes))
                  : null;
      if ((end ?? examDate)
              ?.isBefore(parsedAt.subtract(const Duration(days: 30))) ==
          true) {
        continue;
      }
      final examState =
          _stringValue(activity['statusName'] ?? activity['stateName']);
      final answerState = _stringValue(
          activity['answerStatusName'] ?? activity['answerStatus']);
      final answer =
          Assignment.statusFromChaoxing(answerState ?? examState, null);

      assignments.add(
        Assignment(
          id: 'cx:exam:$id',
          courseName: course.courseName,
          title: title,
          deadlineAt: examDate,
          examStartsAt: start,
          examEndsAt: end,
          requirementsText: _examRequirementsText(
            title: title,
            location: location,
            durationMinutes: durationMinutes,
            notes: _stringValue(activity['remark'] ?? activity['description']),
          ),
          status: answer == 'pending' && examState?.contains('已结束') == true
              ? 'ended'
              : answer,
          submitUrl: _activityUrl(course, id),
          lastSyncedAt: parsedAt,
        ),
      );
    }
    return assignments;
  }

  static String? _activityTitle(Map<String, dynamic> activity) =>
      _stringValue(activity['nameOne'] ??
          activity['name'] ??
          activity['title'] ??
          activity['activeName']);

  static final _otherKind = RegExp(
      r'^(?:(?:课堂|班级|课程|活动|竞赛)?(?:通知|公告|签到|报名|投票|问卷(?:调查)?|抢答|选人|讨论)|notice|announcement|poll|survey|registration)$',
      caseSensitive: false);
  static final _homeworkKind = RegExp(
      r'^(?:(?:课堂|课程|班级|小组|分组|在线|章节|互评)?(?:作业|测验)|homework|assignment|quiz)$',
      caseSensitive: false);
  static final _homeworkTitle = RegExp(
      r'(?:作业|测验)\s*(?:[0-9一二三四五六七八九十]+)?(?:$|[:：（(【\[])|^(?:homework|assignment|quiz)\b',
      caseSensitive: false);
  static final _examKind = RegExp(r'^(?:(?:在线|课程|期末|期中)?考试|exam(?:ination)?)$',
      caseSensitive: false);
  static final _examTitle =
      RegExp(r'考试|考核|期末考|期中考|\bexam(?:ination)?\b', caseSensitive: false);

  static _ActivityKind _activityKind(
      Map<String, dynamic> activity, String title) {
    final type = _stringValue(activity['activeType'] ?? activity['type']);
    final labels = [
      activity['activeTypeName'],
      activity['typeName'],
      activity['nameTwo'],
      type
    ].whereType<String>().map((label) => label.trim());
    if (isChaoxingNoticeTitle(title) ||
        const {'2', '6'}.contains(type) ||
        labels.any(_otherKind.hasMatch)) {
      return _ActivityKind.other;
    }
    if (const {'49', '50'}.contains(type) || labels.any(_examKind.hasMatch)) {
      return _ActivityKind.exam;
    }
    final hasWorkId =
        ['workId', 'workid', 'homeworkId', 'taskrefId'].any((key) {
      final raw = activity[key];
      if (raw is num) return raw > 0;
      if (raw is! String) return false;
      final value = raw.trim();
      return value.isNotEmpty && !const {'0', '-1', 'null'}.contains(value);
    });
    if (labels.any(_homeworkKind.hasMatch) ||
        hasWorkId ||
        ['url', 'activeUrl', 'detailUrl', 'workUrl']
            .any((key) => isChaoxingWorkLink(_stringValue(activity[key])))) {
      return _ActivityKind.homework;
    }
    // The mixed activity feed also uses these codes for non-homework events.
    // A bare code or an end time cannot identify an assignment.
    const legacyCodes = {'42', '43', '44', '45', '46', '47'};
    if ((type == null || legacyCodes.contains(type)) &&
        _homeworkTitle.hasMatch(title)) {
      return _ActivityKind.homework;
    }
    if (!legacyCodes.contains(type) && _examTitle.hasMatch(title)) {
      return _ActivityKind.exam;
    }
    return _ActivityKind.other;
  }

  static bool _isInvalidTitle(String title) {
    if (title.isEmpty) return false;
    final lower = title.toLowerCase();
    if (lower.contains('??') ||
        lower.contains('error') ||
        lower.contains('invalid') ||
        lower.contains('function ') ||
        lower.contains('window.')) {
      return true;
    }
    return false;
  }

  static bool _isCompletedPeerReview(
    Map<String, dynamic> activity,
    String title,
  ) {
    final combined = [
      title,
      _stringValue(activity['description']),
      _stringValue(activity['content']),
      _stringValue(activity['remark']),
      _stringValue(activity['statusName']),
      _stringValue(activity['stateName']),
      _stringValue(activity['statusText']),
    ].whereType<String>().join(' ');
    if (!combined.contains('互评')) {
      return false;
    }
    if (RegExp(r'(未完成|未提交|待互评|待评价|进行中)').hasMatch(combined)) {
      return false;
    }
    if (RegExp(r'(已互评|已完成|已提交|已评价|评价完成|互评完成)').hasMatch(combined)) {
      return true;
    }
    final status = _stringValue(
      activity['status'] ?? activity['state'] ?? activity['completeStatus'],
    );
    return const {
      '2',
      '3',
      '4',
      'finished',
      'done',
      'complete',
      'completed',
    }.contains(status?.toLowerCase());
  }

  static DateTime? _deadlineFrom(Map<String, dynamic> activity) {
    return _firstTime(activity, const [
      'endTime',
      'deadline',
      'deadlineAt',
      'endtime',
      'endTimeStr',
      'endDate'
    ]);
  }

  static DateTime? _firstTime(
      Map<String, dynamic> activity, List<String> keys) {
    for (final key in keys) {
      final raw = _stringValue(activity[key]);
      if (raw == null || raw == '0') continue;
      final parsed = _parseDateTime(raw);
      if (parsed != null) return parsed;
    }
    return null;
  }

  static DateTime? _parseDateTime(String raw) {
    if (RegExp(r'^\d{10}(?:\d{3})?$').hasMatch(raw)) {
      final value = int.parse(raw);
      return DateTime.fromMillisecondsSinceEpoch(
          raw.length == 10 ? value * 1000 : value);
    }
    final iso = DateTime.tryParse(raw);
    if (iso != null) return iso.toLocal();
    final normalized = raw
        .replaceAll('年', '-')
        .replaceAll('月', '-')
        .replaceAll('日', '')
        .replaceAll('/', '-')
        .trim();
    final match = RegExp(
      r'(20\d{2})-(\d{1,2})-(\d{1,2})(?:\s+|T)(\d{1,2}):(\d{2})(?::(\d{2}))?',
    ).firstMatch(normalized);
    if (match == null) {
      return null;
    }
    return DateTime(
      int.parse(match.group(1)!),
      int.parse(match.group(2)!),
      int.parse(match.group(3)!),
      int.parse(match.group(4)!),
      int.parse(match.group(5)!),
      int.parse(match.group(6) ?? '0'),
    );
  }

  static String _activityUrl(ChaoxingCourseRef course, String activeId) {
    return Uri.https('mobilelearn.chaoxing.com', '/widget/pcpick/stu/index', {
      'courseid': course.courseId,
      'jclassId': course.clazzId,
      'activeId': activeId,
      if (course.cpi != null) 'cpi': course.cpi!,
    }).toString();
  }

  static String _examRequirementsText({
    required String title,
    String? location,
    int? durationMinutes,
    String? notes,
  }) {
    final parts = <String>[
      '考试：$title',
      if (location != null && location.isNotEmpty) '地点：$location',
      if (durationMinutes != null) '时长：$durationMinutes 分钟',
      if (notes != null && notes.isNotEmpty) notes,
    ];
    return parts.join('\n');
  }

  static Map<String, dynamic>? _firstMapFrom(dynamic value) {
    final map = _asMap(value);
    if (map != null) {
      final data = _asList(map['data']);
      if (data != null && data.isNotEmpty) {
        return _asMap(data.first);
      }
      return map;
    }
    final list = _asList(value);
    if (list != null && list.isNotEmpty) {
      return _asMap(list.first);
    }
    return null;
  }

  static Map<String, dynamic>? _asMap(dynamic value) {
    if (value is Map<String, dynamic>) {
      return value;
    }
    if (value is Map) {
      return value.map((key, value) => MapEntry(key.toString(), value));
    }
    return null;
  }

  static List<dynamic>? _asList(dynamic value) => value is List ? value : null;

  static String? _stringValue(dynamic value) {
    if (value == null) {
      return null;
    }
    final text = value.toString().trim();
    return text.isEmpty ? null : text;
  }
}

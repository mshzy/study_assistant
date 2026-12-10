import '../models/timetable_week.dart';

class ChaoxingTimetableParser {
  static TimetableWeek parse(dynamic payload, {int? week, DateTime? now}) {
    if (payload is! Map ||
        payload['result'].toString() != '1' ||
        payload['data'] is! Map) {
      throw const FormatException('学习通未返回课表，请确认登录状态和学校课表');
    }
    final data = payload['data'] as Map;
    final curriculum = data['curriculum'];
    final lessons = data['lessonArray'];
    if (curriculum is! Map || lessons is! List) {
      throw const FormatException('学习通课表格式异常');
    }
    final maxWeek = _int(curriculum['maxWeek']);
    final requested = week ?? _int(curriculum['currentWeek']);
    if (maxWeek == null || maxWeek < 1 || requested == null) {
      throw const FormatException('课表缺少学期周次信息');
    }
    final number = requested.clamp(1, maxWeek);
    final start = _firstDate(curriculum['firstWeekDate']) ??
        _firstDate(curriculum['firstWeekDateReal']);
    final firstMonday = start == null ? null : TimetableWeek.mondayOf(start);
    var clocks = curriculum['lessonTimeConfigArray'];
    var early = _int(curriculum['earlyMorningSection']) ?? 0;
    final campuses = curriculum['campusLessonTimeConfigArray'];
    // The web timetable defaults to the first campus when none was selected.
    if (campuses is List && campuses.isNotEmpty && campuses.first is Map) {
      final campus = campuses.first as Map;
      clocks = campus['timeConfig'];
      early = _int(campus['earlyMorningSection']) ?? 0;
    }
    final weeklyClocks = curriculum['weeksLessonTimeConfigArray'];
    if (weeklyClocks is List) {
      for (final config in weeklyClocks.whereType<Map>()) {
        if (config['weeks']
            .toString()
            .split(',')
            .map((s) => s.trim())
            .contains('$number')) {
          clocks = config['timeConfig'];
          early = _int(config['earlyMorningSection']) ?? 0;
          break;
        }
      }
    }
    final entries = <TimetableLesson>[];
    for (final lesson in lessons.whereType<Map>()) {
      final name = lesson['name']?.toString().trim() ?? '';
      final day = _int(lesson['dayOfWeek']);
      final first = _int(lesson['beginNumber']);
      final length = _int(lesson['length']);
      if (name.isEmpty ||
          day == null ||
          day < 1 ||
          day > 7 ||
          first == null ||
          length == null ||
          length < 1) {
        continue;
      }
      entries.add(TimetableLesson(
          name: name,
          weekday: day,
          firstSection: first,
          sections: length,
          room: lesson['location']?.toString().trim() ?? '',
          teacher: lesson['teacherName']?.toString().trim() ?? '',
          hours: _hours(clocks, first + early - 1, length)));
    }
    if (lessons.isNotEmpty && entries.isEmpty) {
      throw const FormatException('未能识别本周课程');
    }
    entries.sort((a, b) {
      final day = a.weekday.compareTo(b.weekday);
      return day != 0 ? day : a.firstSection.compareTo(b.firstSection);
    });
    return TimetableWeek(
        number: number,
        maxWeek: maxWeek,
        term: [
          curriculum['uuid'],
          curriculum['schoolYear'],
          curriculum['semester'],
          firstMonday?.toIso8601String()
        ].whereType<Object>().join('/'),
        firstMonday: firstMonday,
        lessons: entries,
        updatedAt: now ?? DateTime.now());
  }

  static int? _int(dynamic value) => int.tryParse(value?.toString() ?? '');

  static DateTime? _firstDate(dynamic value) {
    final raw = value?.toString().trim() ?? '';
    final stamp = int.tryParse(raw);
    if (stamp != null && (raw.length == 13 || raw.length == 10)) {
      return TimetableWeek.schoolDate(DateTime.fromMillisecondsSinceEpoch(
          raw.length == 10 ? stamp * 1000 : stamp,
          isUtc: true));
    }
    final date = DateTime.tryParse(raw);
    if (date == null) return null;
    // Dart converts a timestamp with Z or an explicit offset to UTC. An
    // unzoned date already contains the school's year, month and day.
    return date.isUtc
        ? TimetableWeek.schoolDate(date)
        : DateTime(date.year, date.month, date.day);
  }

  static String _hours(dynamic clocks, int start, int length) {
    final last = start + length - 1;
    if (clocks is! List || start < 0 || last >= clocks.length) return '';
    final pattern = RegExp(r'^\s*(\d{1,2}:\d{2})\s*[-–]\s*(\d{1,2}:\d{2})\s*$');
    final a = pattern.firstMatch(clocks[start].toString());
    final b = pattern.firstMatch(clocks[last].toString());
    if (a == null || b == null) return '';
    return '${a[1]!.padLeft(5, '0')}–${b[2]!.padLeft(5, '0')}';
  }
}

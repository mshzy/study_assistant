class TimetableLesson {
  const TimetableLesson({
    required this.name,
    required this.weekday,
    required this.firstSection,
    required this.sections,
    required this.room,
    required this.teacher,
    required this.hours,
  });

  final String name;
  final int weekday;
  final int firstSection;
  final int sections;
  final String room;
  final String teacher;
  final String hours;

  String get sectionLabel {
    String label(int n) => n <= 0 ? '早读' : '$n';
    if (sections == 1 && firstSection <= 0) return '早读';
    final last = firstSection + sections - 1;
    return sections == 1
        ? '第 $firstSection 节'
        : '第 ${label(firstSection)}–${label(last)} 节';
  }

  Map<String, dynamic> toJson() => {
        'name': name,
        'day': weekday,
        'first': firstSection,
        'sections': sections,
        'room': room,
        'teacher': teacher,
        'hours': hours
      };

  factory TimetableLesson.fromJson(Map<String, dynamic> json) =>
      TimetableLesson(
        name: json['name'] as String,
        weekday: json['day'] as int,
        firstSection: json['first'] as int,
        sections: json['sections'] as int,
        room: json['room'] as String,
        teacher: json['teacher'] as String,
        hours: json['hours'] as String,
      );
}

class TimetableWeek {
  const TimetableWeek(
      {required this.number,
      required this.maxWeek,
      required this.term,
      required this.firstMonday,
      required this.lessons,
      required this.updatedAt});

  final int number;
  final int maxWeek;
  final String term;
  final DateTime? firstMonday;
  final List<TimetableLesson> lessons;
  final DateTime updatedAt;

  // Course weekdays and period dates refer to the school's civil calendar.
  static DateTime schoolDate(DateTime instant) {
    final china = instant.toUtc().add(const Duration(hours: 8));
    return DateTime(china.year, china.month, china.day);
  }

  static DateTime mondayOf(DateTime date) => DateTime(
      date.year, date.month, date.day - date.weekday + DateTime.monday);

  DateTime? dateForDay(int weekday) {
    final first = firstMonday;
    if (first == null) return null;
    return DateTime(
        first.year, first.month, first.day + (number - 1) * 7 + weekday - 1);
  }

  Map<String, dynamic> toJson() => {
        'week': number,
        'max': maxWeek,
        'term': term,
        'first': firstMonday?.toIso8601String(),
        'updated': updatedAt.toUtc().toIso8601String(),
        'lessons': lessons.map((e) => e.toJson()).toList()
      };

  factory TimetableWeek.fromJson(Map<String, dynamic> json) => TimetableWeek(
        number: json['week'] as int,
        maxWeek: json['max'] as int,
        term: json['term'] as String,
        firstMonday: DateTime.tryParse(json['first'] as String? ?? ''),
        updatedAt: DateTime.parse(json['updated'] as String).toLocal(),
        lessons: (json['lessons'] as List)
            .map((e) => TimetableLesson.fromJson(e as Map<String, dynamic>))
            .toList(),
      );
}

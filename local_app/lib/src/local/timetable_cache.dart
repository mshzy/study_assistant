import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/timetable_week.dart';

class TimetableCache {
  static const _key = 'chaoxing_timetable_v1';

  static Map<String, dynamic> _read(SharedPreferences prefs, String owner) {
    final raw = prefs.get(_key);
    if (raw is! String) return {};
    try {
      final cache = jsonDecode(raw);
      if (cache is Map<String, dynamic> &&
          cache['owner'] == owner &&
          cache['weeks'] is Map) {
        _repairWeekStarts(cache);
        return cache;
      }
    } on FormatException {
      // An unreadable cache can be replaced on the next successful refresh.
    }
    return {};
  }

  // Up to v1.2.3, a Monday at midnight with a zone offset could be stored as
  // Sunday. The old start was also included in the term key of every week.
  // Repair both before selecting a week or merging a fresh server response.
  static void _repairWeekStarts(Map<String, dynamic> cache) {
    for (final week in (cache['weeks'] as Map).values.whereType<Map>()) {
      final raw = week['first'];
      if (raw is! String) continue;
      final date = DateTime.tryParse(raw);
      if (date == null || date.weekday == DateTime.monday) continue;
      final monday = date.weekday == DateTime.sunday
          ? DateTime(date.year, date.month, date.day + 1)
          : TimetableWeek.mondayOf(date);
      final first = monday.toIso8601String();
      week['first'] = first;
      final term = week['term'];
      if (term is String && (term == raw || term.endsWith('/$raw'))) {
        final corrected = term.substring(0, term.length - raw.length) + first;
        week['term'] = corrected;
        if (cache['term'] == term) cache['term'] = corrected;
      }
    }
  }

  static TimetableWeek? get(SharedPreferences prefs, String owner, int? week) {
    final cache = _read(prefs, owner);
    final weeks = cache['weeks'];
    if (weeks is! Map) return null;
    final number = week ?? cache['current'];
    final snapshot = weeks['$number'];
    if (snapshot is! Map<String, dynamic>) return null;
    try {
      final result = TimetableWeek.fromJson(snapshot);
      if (result.number != number ||
          result.number < 1 ||
          result.number > result.maxWeek ||
          result.lessons.any((lesson) =>
              lesson.weekday < DateTime.monday ||
              lesson.weekday > DateTime.sunday ||
              lesson.sections < 1)) {
        return null;
      }
      return result;
    } on Object {
      return null;
    }
  }

  static Future<bool> save(
      SharedPreferences prefs, String owner, TimetableWeek value,
      {required bool current}) {
    final previous = _read(prefs, owner);
    final sameTerm = previous['term'] == value.term;
    final weeks = sameTerm
        ? Map<String, dynamic>.from(previous['weeks'] as Map)
        : <String, dynamic>{};
    weeks['${value.number}'] = value.toJson();
    return prefs.setString(
        _key,
        jsonEncode({
          'owner': owner,
          'term': value.term,
          if (current)
            'current': value.number
          else if (sameTerm)
            'current': previous['current'],
          'weeks': weeks
        }));
  }

  static Future<bool> clear(SharedPreferences prefs) => prefs.remove(_key);
}

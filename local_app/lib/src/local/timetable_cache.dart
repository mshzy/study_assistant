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
        return cache;
      }
    } on FormatException {
      // An unreadable cache can be replaced on the next successful refresh.
    }
    return {};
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
          'current': current || !sameTerm ? value.number : previous['current'],
          'weeks': weeks
        }));
  }

  static Future<bool> clear(SharedPreferences prefs) => prefs.remove(_key);
}

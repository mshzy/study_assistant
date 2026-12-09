import 'package:html/parser.dart' as html;

import '../models/assignment.dart';

/// The student exam list is a server-rendered table; an SSO page is not an empty list.
class ChaoxingExamParser {
  static const listUrl =
      'https://mooc1-api.chaoxing.com/exam-ans/exam/test/examcode/examlist';
  static final _date = RegExp(
      r'(20\d{2})[-/](\d{1,2})[-/](\d{1,2})\s+(\d{1,2}):(\d{2})(?::(\d{2}))?');

  static List<Assignment> parse(String page, {DateTime? now}) {
    final document = html.parse(page);
    if (document.querySelector('input[type="password"]') != null) {
      throw StateError('学习通登录已失效');
    }
    final rows = document.querySelectorAll('tr.dataTr');
    final headings =
        document.querySelectorAll('th').map((e) => e.text.trim()).toList();
    if (rows.isEmpty) {
      final body = document.body?.text ?? '';
      if ((headings.any((s) => s.contains('考试')) &&
              headings.any((s) => s.contains('作答'))) ||
          RegExp(r'暂无考试|没有考试安排|暂无相关考试').hasMatch(body)) {
        return [];
      }
      throw const FormatException('未能识别学习通考试列表');
    }
    final result = <String, Assignment>{};
    final synced = now ?? DateTime.now();
    for (final row in rows) {
      final cells = row
          .querySelectorAll('td')
          .map((cell) => cell.text.replaceAll(RegExp(r'\s+'), ' ').trim())
          .toList();
      if (cells.length < 6 || cells[1].isEmpty) continue;
      final times = _date
          .allMatches(cells[2])
          .map((m) => DateTime(
                int.parse(m[1]!),
                int.parse(m[2]!),
                int.parse(m[3]!),
                int.parse(m[4]!),
                int.parse(m[5]!),
                int.parse(m[6] ?? '0'),
              ))
          .toList();
      final start = times.firstOrNull;
      var end = start != null && times.length > 1 && !times.last.isBefore(start)
          ? times.last
          : null;
      if (end == null && start != null) {
        final shortEnd = RegExp(r'(?:至|~|～|–|—|\s-\s)\s*(\d{1,2}):(\d{2})\s*$')
            .firstMatch(cells[2]);
        if (shortEnd != null) {
          final sameDay = DateTime(start.year, start.month, start.day,
              int.parse(shortEnd[1]!), int.parse(shortEnd[2]!));
          if (sameDay.isAfter(start)) end = sameDay;
        }
      }
      final number = row.attributes['data-id'] ??
          ((headings.firstOrNull ?? '').contains('编号') ? cells[0] : '');
      final key = number.isEmpty
          ? '${cells[1]}@${start?.toIso8601String() ?? cells[2]}'
          : number;
      final id = '${Assignment.examListPrefix}$key';
      final submitted = RegExp(r'已作答|已交卷|已提交|已完成').hasMatch(cells[5]);
      result[id] = Assignment(
        id: id,
        courseName: '学习通考试',
        title: cells[1],
        deadlineAt: start,
        examStartsAt: start,
        examEndsAt: end,
        requirementsText: [
          if (cells[3].isNotEmpty) '时长：${cells[3]}',
          if (cells[4].isNotEmpty) '考试状态：${cells[4]}',
          if (cells[5].isNotEmpty) '作答状态：${cells[5]}',
          if (cells.length > 7 && cells[7].isNotEmpty) '方式：${cells[7]}',
        ].join('\n'),
        status: submitted
            ? 'submitted'
            : cells[4].contains('已结束')
                ? 'ended'
                : 'pending',
        lastSyncedAt: synced,
        submitUrl: listUrl,
      );
    }
    if (result.isEmpty) throw const FormatException('考试列表格式异常');
    return result.values.toList();
  }
}

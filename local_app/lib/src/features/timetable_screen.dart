import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../models/timetable_week.dart';
import '../services/assignment_store.dart';

class TimetableScreen extends StatefulWidget {
  const TimetableScreen({super.key, required this.store});
  final AssignmentStore store;

  @override
  State<TimetableScreen> createState() => _TimetableScreenState();
}

class _TimetableScreenState extends State<TimetableScreen> {
  TimetableWeek? _snapshot;
  String? _error;
  int? _requested;
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    if (widget.store.chaoxingAccount != null) _load(null);
  }

  Future<void> _load(int? week) async {
    if (_loading) return;
    setState(() {
      _loading = true;
      _error = null;
      _requested = week;
    });
    try {
      final cached = await widget.store.cachedTimetable(week: week);
      if (!mounted) return;
      if (cached != null) setState(() => _snapshot = cached);
      final updated = await widget.store.syncTimetable(week: week);
      if (mounted) setState(() => _snapshot = updated);
    } catch (_) {
      if (mounted) {
        setState(() {
          final target = week == null ? '本周' : '第 $week 周';
          final shown = _snapshot;
          _error =
              '$target课表刷新失败。${shown == null ? '请检查网络或学习通账号后重试。' : '下方显示第 ${shown.number} 周的本地记录。'}';
        });
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final week = _snapshot;
    final bound = widget.store.chaoxingAccount != null;
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      children: [
        Row(children: [
          BackButton(onPressed: () => context.go('/calendar')),
          Expanded(
              child: Text('课表',
                  style: Theme.of(context).textTheme.headlineMedium)),
          if (bound)
            TextButton.icon(
                onPressed: _loading ? null : () => _load(null),
                icon: const Icon(Icons.today),
                label: const Text('本周')),
          if (bound)
            IconButton(
                tooltip: '刷新课表',
                onPressed: _loading ? null : () => _load(_requested),
                icon: const Icon(Icons.refresh)),
        ]),
        if (!bound)
          ListTile(
              title: const Text('绑定学习通后查看课表'),
              trailing: TextButton(
                  onPressed: () => context.go('/login?addPlatform=1'),
                  child: const Text('绑定账号'))),
        if (_loading) const LinearProgressIndicator(),
        if (_error != null)
          ListTile(
              title: Text(_error!),
              trailing: TextButton(
                  onPressed: _loading ? null : () => _load(_requested),
                  child: const Text('重试'))),
        if (week != null) ...[
          Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
            IconButton(
                tooltip: '上一周',
                onPressed: _loading || week.number <= 1
                    ? null
                    : () => _load(week.number - 1),
                icon: const Icon(Icons.chevron_left)),
            Text('第 ${week.number} 周 / 共 ${week.maxWeek} 周',
                style: Theme.of(context).textTheme.titleMedium),
            IconButton(
                tooltip: '下一周',
                onPressed: _loading || week.number >= week.maxWeek
                    ? null
                    : () => _load(week.number + 1),
                icon: const Icon(Icons.chevron_right)),
          ]),
          if (week.lessons.isEmpty)
            const Card(child: ListTile(title: Text('本周没有课程'))),
          for (final day in week.lessons.map((e) => e.weekday).toSet()) ...[
            Padding(
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: Text(
                    [
                      '星期${'一二三四五六日'[day - 1]}',
                      if (week.dateForDay(day) case final date?)
                        DateFormat('M月d日').format(date)
                    ].join('　'),
                    style: Theme.of(context).textTheme.titleMedium)),
            for (final lesson in week.lessons.where((e) => e.weekday == day))
              Card(
                  child: ListTile(
                      title: Text(lesson.name),
                      subtitle: Text([
                        lesson.sectionLabel,
                        lesson.hours,
                        lesson.room,
                        lesson.teacher
                      ].where((s) => s.isNotEmpty).join(' · ')))),
          ],
          const SizedBox(height: 12),
          Text('上次更新 ${DateFormat('M月d日 HH:mm').format(week.updatedAt)}',
              style: Theme.of(context).textTheme.bodySmall),
        ],
      ],
    );
  }
}

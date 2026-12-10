import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../models/timetable_week.dart';
import '../services/assignment_store.dart';
import 'academic_widgets.dart';

const _weekdays = '一二三四五六日';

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
  int? _day;
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    if (widget.store.chaoxingAccount != null) _load(null);
  }

  void _show(TimetableWeek week) {
    setState(() {
      if (week.number != _snapshot?.number || week.term != _snapshot?.term) {
        _day = null;
      }
      _snapshot = week;
    });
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
      if (cached != null) _show(cached);
      final updated = await widget.store.syncTimetable(week: week);
      if (mounted) _show(updated);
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
    final byDay = <int, List<TimetableLesson>>{};
    for (final lesson in week?.lessons ?? const <TimetableLesson>[]) {
      (byDay[lesson.weekday] ??= []).add(lesson);
    }
    final today = TimetableWeek.schoolDate(widget.store.now());
    final todayWeekday =
        DateUtils.isSameDay(week?.dateForDay(today.weekday), today)
            ? today.weekday
            : null;
    final selected = _day;
    final showOtherDays = selected != null &&
        selected == todayWeekday &&
        byDay.isNotEmpty &&
        !byDay.containsKey(selected);
    final days = selected == null || showOtherDays
        ? (byDay.keys.toList()..sort())
        : [selected];
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 18, 16, 24),
      children: [
        AcademicHeader('课表',
            refreshLabel: bound ? '刷新课表' : null,
            onRefresh: _loading ? null : () => _load(_requested)),
        const SizedBox(height: 18),
        if (!bound)
          AcademicNotice('绑定学习通后查看课表',
              icon: Icons.school_outlined,
              action: '绑定账号',
              onPressed: () => context.go('/login?addPlatform=1')),
        if (_loading)
          const Padding(
              padding: EdgeInsets.only(bottom: 12),
              child: LinearProgressIndicator()),
        if (_error != null) ...[
          AcademicNotice(_error!,
              icon: Icons.cloud_off_outlined,
              isError: true,
              action: '重试',
              onPressed: _loading ? null : () => _load(_requested)),
          const SizedBox(height: 12),
        ],
        if (week != null) ...[
          _WeekPicker(
              week: week,
              todayWeekday: todayWeekday,
              byDay: byDay,
              selectedDay: _day,
              onSelect: (day) =>
                  setState(() => _day = day == _day ? null : day),
              onShowAll: () => setState(() => _day = null),
              onPrevious: _loading || week.number <= 1
                  ? null
                  : () => _load(week.number - 1),
              onNext: _loading || week.number >= week.maxWeek
                  ? null
                  : () => _load(week.number + 1),
              showCurrentAction: _requested != null,
              onCurrent: _loading
                  ? null
                  : () {
                      setState(() => _day = null);
                      _load(null);
                    }),
          if (showOtherDays) ...[
            const SizedBox(height: 16),
            const AcademicNotice('今天没有课程，以下是本周其他日期的课。',
                icon: Icons.event_available_outlined),
          ] else if (days.isEmpty) ...[
            const SizedBox(height: 16),
            const AcademicNotice('本周没有课程',
                icon: Icons.event_available_outlined),
          ],
          for (final day in days) ...[
            AcademicSection('星期${_weekdays[day - 1]}',
                date: switch (week.dateForDay(day)) {
                  final date? => DateFormat('M月d日').format(date),
                  null => null,
                },
                count:
                    byDay.containsKey(day) ? '${byDay[day]!.length} 门课' : null),
            if (byDay[day] case final lessons?)
              Card(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                    for (var index = 0; index < lessons.length; index++) ...[
                      if (index > 0)
                        Divider(
                            height: 1,
                            indent: 14,
                            endIndent: 14,
                            color: Theme.of(context)
                                .colorScheme
                                .outlineVariant
                                .withValues(alpha: .45)),
                      _LessonRow(lessons[index]),
                    ],
                  ]))
            else
              const AcademicNotice('当天没有课程',
                  icon: Icons.event_available_outlined),
          ],
          const SizedBox(height: 20),
          Center(
              child: AcademicMeta(Icons.history,
                  '上次更新 ${DateFormat('M月d日 HH:mm').format(week.updatedAt)}')),
        ],
      ],
    );
  }
}

class _WeekPicker extends StatelessWidget {
  const _WeekPicker(
      {required this.week,
      required this.todayWeekday,
      required this.byDay,
      required this.selectedDay,
      required this.onSelect,
      required this.onShowAll,
      required this.onPrevious,
      required this.onNext,
      required this.showCurrentAction,
      required this.onCurrent});

  final TimetableWeek week;
  final int? todayWeekday;
  final Map<int, List<TimetableLesson>> byDay;
  final int? selectedDay;
  final ValueChanged<int> onSelect;
  final VoidCallback onShowAll;
  final bool showCurrentAction;
  final VoidCallback? onPrevious, onNext, onCurrent;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final start = week.dateForDay(1);
    final end = week.dateForDay(7);
    final dates = DateFormat('M月d日');
    final markerSize =
        math.max(34.0, MediaQuery.textScalerOf(context).scale(14) * 1.45 + 14);
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
        child: Column(children: [
          CalendarPeriodHeader(
            title: '第 ${week.number} 周',
            detail: ' / 共 ${week.maxWeek} 周',
            previousLabel: '上一周',
            nextLabel: '下一周',
            onPrevious: onPrevious,
            onNext: onNext,
          ),
          if (start != null && end != null)
            Text('${dates.format(start)} – ${dates.format(end)}',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall
                    ?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
          const SizedBox(height: 12),
          LayoutBuilder(builder: (context, constraints) {
            final width = math.max(constraints.maxWidth / 7, markerSize + 2);
            return SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(children: [
                  for (var day = 1; day <= 7; day++)
                    _DayButton(
                        day: day,
                        date: week.dateForDay(day),
                        isToday: day == todayWeekday,
                        width: width,
                        markerSize: markerSize,
                        selected: selectedDay == day,
                        lessons: byDay[day]?.length ?? 0,
                        onTap: () => onSelect(day)),
                ]));
          }),
          if (selectedDay != null || showCurrentAction)
            Align(
                alignment: Alignment.centerRight,
                child: Wrap(children: [
                  if (selectedDay != null)
                    TextButton(onPressed: onShowAll, child: const Text('查看全周')),
                  if (showCurrentAction)
                    TextButton(onPressed: onCurrent, child: const Text('回到本周')),
                ])),
        ]),
      ),
    );
  }
}

class _DayButton extends StatelessWidget {
  const _DayButton(
      {required this.day,
      required this.date,
      required this.isToday,
      required this.width,
      required this.markerSize,
      required this.selected,
      required this.lessons,
      required this.onTap});
  final int day;
  final DateTime? date;
  final bool isToday;
  final double width;
  final double markerSize;
  final bool selected;
  final int lessons;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final weekday = _weekdays[day - 1];
    return Semantics(
      button: true,
      selected: selected,
      excludeSemantics: true,
      onTap: onTap,
      label: [
        '星期$weekday',
        if (date != null) DateFormat('M月d日').format(date!),
        if (isToday) '今天',
        '$lessons 门课'
      ].join('，'),
      child: SizedBox(
        width: width,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(12),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child:
                Column(mainAxisAlignment: MainAxisAlignment.center, children: [
              if (date != null) ...[
                Text(isToday ? '今天' : weekday,
                    style: theme.textTheme.bodySmall?.copyWith(
                        color: isToday
                            ? theme.colorScheme.primary
                            : theme.colorScheme.onSurfaceVariant,
                        fontWeight: FontWeight.w700)),
                const SizedBox(height: 2),
              ],
              SizedBox.square(
                  dimension: markerSize,
                  child: CalendarDateMarker(
                    date == null ? weekday : '${date!.day}',
                    isToday: isToday,
                    selected: selected,
                    hasEvent: lessons > 0,
                  )),
            ]),
          ),
        ),
      ),
    );
  }
}

class _LessonRow extends StatelessWidget {
  const _LessonRow(this.lesson);
  final TimetableLesson lesson;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.all(14),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Wrap(
            spacing: 8,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(lesson.name,
                  style:
                      theme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
              AcademicTag(lesson.sectionLabel),
            ]),
        if (lesson.hours.isNotEmpty ||
            lesson.room.isNotEmpty ||
            lesson.teacher.isNotEmpty) ...[
          const SizedBox(height: 8),
          Wrap(spacing: 14, runSpacing: 6, children: [
            if (lesson.hours.isNotEmpty)
              AcademicMeta(Icons.schedule, lesson.hours),
            if (lesson.room.isNotEmpty)
              AcademicMeta(Icons.place_outlined, lesson.room),
            if (lesson.teacher.isNotEmpty)
              AcademicMeta(Icons.person_outline_rounded, lesson.teacher),
          ]),
        ],
      ]),
    );
  }
}

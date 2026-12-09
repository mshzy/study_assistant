import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../app/app_deep_links.dart';
import '../models/assignment.dart';
import '../services/assignment_store.dart';
import 'academic_widgets.dart';

class ExamScreen extends StatelessWidget {
  const ExamScreen({super.key, required this.store});
  final AssignmentStore store;

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: store,
        builder: (context, _) {
          final now = DateTime.now();
          final exams = store.assignments.where((e) => e.isExam).toList()
            ..sort(Assignment.compareByTime);
          final started = <Assignment>[];
          final planned = <Assignment>[];
          final undated = <Assignment>[];
          final history = <Assignment>[];
          for (final exam in exams) {
            if (!exam.isVisibleAt(now)) {
              history.add(exam);
            } else if (exam.examStartsAt?.isAfter(now) == false) {
              started.add(exam);
            } else if (exam.deadlineAt == null) {
              undated.add(exam);
            } else {
              planned.add(exam);
            }
          }
          final ongoing = started.isNotEmpty;
          final featured = ongoing
              ? started.removeAt(0)
              : planned.isNotEmpty
                  ? planned.removeAt(0)
                  : null;
          final bound = store.chaoxingAccount != null;
          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 18, 16, 24),
            children: [
              AcademicHeader('考试安排',
                  refreshLabel: bound ? '刷新考试' : null,
                  onRefresh: store.isLoading ? null : store.syncAssignments),
              const SizedBox(height: 18),
              if (store.isLoading)
                const Padding(
                    padding: EdgeInsets.only(bottom: 12),
                    child: LinearProgressIndicator()),
              if (store.error != null) ...[
                AcademicNotice(store.error!,
                    icon: Icons.cloud_off_outlined, isError: true),
                const SizedBox(height: 12),
              ],
              if (!bound)
                AcademicNotice('绑定学习通后查看考试',
                    icon: Icons.school_outlined,
                    action: '绑定账号',
                    onPressed: () => context.go('/login?addPlatform=1'))
              else if (featured == null &&
                  undated.isEmpty &&
                  !store.isLoading &&
                  store.error == null)
                const AcademicNotice('暂无待参加的考试',
                    icon: Icons.event_available_outlined),
              if (featured != null)
                _ExamCard(
                    exam: featured,
                    featuredLabel: !ongoing
                        ? '最近一场'
                        : featured.examEndsAt == null
                            ? '已开考'
                            : '正在进行'),
              for (final (label, items) in [
                ('已开考', started),
                (ongoing ? '待参加' : '其他待参加', planned),
                ('时间待定', undated),
                ('历史考试', history.reversed.toList()),
              ])
                if (items.isNotEmpty) ...[
                  AcademicSection(label, count: '${items.length} 场'),
                  for (final exam in items)
                    Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: _ExamCard(exam: exam, history: label == '历史考试')),
                ],
            ],
          );
        },
      );
}

class _ExamCard extends StatelessWidget {
  const _ExamCard(
      {required this.exam, this.featuredLabel, this.history = false});

  final Assignment exam;
  final String? featuredLabel;
  final bool history;

  static final _location = RegExp(r'^地点[：:][ \t]*([^\r\n]+)', multiLine: true);
  static final _clock = DateFormat('HH:mm');

  String get _time {
    final date = exam.deadlineAt;
    if (date == null) return '考试时间待定';
    final end = exam.examEndsAt;
    if (exam.examStartsAt != null && end != null) {
      final endFormat = DateUtils.isSameDay(date, end)
          ? _clock
          : DateFormat(
              date.year == end.year ? 'M月d日 HH:mm' : 'yyyy年M月d日 HH:mm');
      return '${_clock.format(date)}–${endFormat.format(end)}';
    }
    return '${_clock.format(date)} ${exam.timeLabel}';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final location =
        _location.firstMatch(exam.requirementsText)?.group(1)?.trim();
    final date = exam.deadlineAt;
    final details = <Widget>[
      if (date != null && date.year != DateTime.now().year)
        AcademicMeta(Icons.calendar_today_outlined, '${date.year}年'),
      if (date != null || history) AcademicMeta(Icons.schedule, _time),
      if (location != null && location.isNotEmpty)
        AcademicMeta(Icons.place_outlined, location),
      if (history)
        AcademicMeta(
            exam.isCompleted
                ? Icons.check_circle_outline
                : Icons.event_busy_outlined,
            exam.isCompleted ? '已完成' : '已结束'),
    ];
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => context.push(AppDeepLinks.assignmentLocation(exam.id)),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            if (featuredLabel != null) ...[
              Row(children: [
                Icon(Icons.event_note, size: 18, color: colors.primary),
                const SizedBox(width: 8),
                Expanded(
                    child: Text(featuredLabel!,
                        style: theme.textTheme.titleSmall?.copyWith(
                            color: colors.primary,
                            fontWeight: FontWeight.w700))),
              ]),
              const SizedBox(height: 12),
            ],
            Row(children: [
              if (date != null) ...[
                AgendaDateLabel(date),
                const SizedBox(width: 12),
              ],
              Expanded(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                    Text(exam.title,
                        style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: featuredLabel == null
                                ? FontWeight.w700
                                : FontWeight.w900)),
                    if (exam.courseName.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(exam.courseName,
                          style: theme.textTheme.bodySmall
                              ?.copyWith(color: colors.onSurfaceVariant)),
                    ],
                  ])),
              Icon(Icons.chevron_right,
                  size: 20, color: colors.onSurfaceVariant),
            ]),
            if (details.isNotEmpty) ...[
              const SizedBox(height: 10),
              Wrap(spacing: 16, runSpacing: 6, children: details),
            ],
          ]),
        ),
      ),
    );
  }
}

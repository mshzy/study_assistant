import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../app/app_deep_links.dart';
import '../models/assignment.dart';
import '../services/assignment_store.dart';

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
          final active = exams.where((e) => e.isVisibleAt(now)).toList();
          final started = active
              .where((e) => e.examStartsAt?.isAfter(now) == false)
              .toList();
          final upcoming = active
              .where((e) => e.examStartsAt?.isAfter(now) != false)
              .toList();
          final history =
              exams.reversed.where((e) => !e.isVisibleAt(now)).toList();
          return ListView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
              children: [
                Row(children: [
                  BackButton(onPressed: () => context.go('/calendar')),
                  Expanded(
                      child: Text('考试安排',
                          style: Theme.of(context).textTheme.headlineMedium)),
                  if (store.chaoxingAccount != null)
                    IconButton(
                        tooltip: '刷新考试',
                        onPressed:
                            store.isLoading ? null : store.syncAssignments,
                        icon: const Icon(Icons.refresh)),
                ]),
                if (store.isLoading) const LinearProgressIndicator(),
                if (store.error != null) ListTile(title: Text(store.error!)),
                if (store.chaoxingAccount == null)
                  ListTile(
                      title: const Text('绑定学习通后查看考试'),
                      trailing: TextButton(
                          onPressed: () => context.go('/login?addPlatform=1'),
                          child: const Text('绑定账号')))
                else if (active.isEmpty &&
                    !store.isLoading &&
                    store.error == null)
                  const ListTile(title: Text('暂无待参加的考试')),
                for (final group in [
                  ('已开考', started),
                  ('待参加', upcoming),
                  ('历史考试', history)
                ])
                  if (group.$2.isNotEmpty) ...[
                    Padding(
                        padding: const EdgeInsets.symmetric(vertical: 10),
                        child: Text(group.$1,
                            style: Theme.of(context).textTheme.titleMedium)),
                    for (final exam in group.$2)
                      Card(
                          child: ListTile(
                              title: Text(exam.title),
                              subtitle: Text([
                                exam.courseName,
                                if (exam.deadlineAt case final time?)
                                  '${DateFormat('M月d日 HH:mm').format(time)} ${exam.timeLabel}'
                                else
                                  '考试时间待定'
                              ].join(' · ')),
                              trailing: const Icon(Icons.chevron_right),
                              onTap: () => context.push(
                                  AppDeepLinks.assignmentLocation(exam.id)))),
                  ],
              ]);
        },
      );
}

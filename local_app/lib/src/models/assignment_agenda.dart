import 'assignment.dart';

/// Keep the source records independent for partial/offline sync while presenting
/// one appointment when both Chaoxing feeds unambiguously describe the same exam.
class AssignmentAgenda {
  AssignmentAgenda(List<Assignment> records) {
    final exams = <(String, DateTime), List<Assignment>>{};
    for (final item in records) {
      byId[item.id] = item;
      final start = item.examStartsAt;
      if (item.isExam && start != null) {
        exams.putIfAbsent(
            (item.title.trim(), start.toUtc()), () => []).add(item);
      }
    }
    for (final pair in exams.values.where((items) => items.length == 2)) {
      final activity =
          pair.where((e) => e.id.startsWith('cx:exam:')).firstOrNull;
      final listed = pair
          .where((e) => e.id.startsWith(Assignment.examListPrefix))
          .firstOrNull;
      if (activity == null || listed == null) continue;
      final status = activity.isCompleted ||
              (!listed.isCompleted && activity.status == 'ended')
          ? activity.status
          : listed.status;
      final combined = activity.copyWith(
          status: status,
          completedAt: activity.completedAt ?? listed.completedAt,
          examEndsAt: listed.examEndsAt ?? activity.examEndsAt,
          requirementsText: {
            ...activity.requirementsText.split('\n'),
            ...listed.requirementsText.split('\n')
          }.where((line) => line.isNotEmpty).join('\n'));
      byId[activity.id] = combined;
      byId[listed.id] = combined;
      linkedId[activity.id] = listed.id;
      linkedId[listed.id] = activity.id;
    }
    items = List.unmodifiable(
        byId.entries.where((e) => e.key == e.value.id).map((e) => e.value));
  }

  final byId = <String, Assignment>{};
  final linkedId = <String, String>{};
  late final List<Assignment> items;
}

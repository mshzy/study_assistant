class Assignment {
  Assignment({
    required this.id,
    required this.courseName,
    required this.title,
    required this.deadlineAt,
    required this.requirementsText,
    required String status,
    bool closedByPlatform = false,
    required this.lastSyncedAt,
    this.submitUrl,
    this.completedAt,
    this.examStartsAt,
    this.examEndsAt,
  })  : status = closedByPlatform && status == 'pending' ? 'ended' : status,
        closedByPlatform = closedByPlatform || status == 'ended';

  final String id;
  final String courseName;
  final String title;
  final DateTime? deadlineAt;
  final String requirementsText;
  final String status;
  // Submission and platform closure are independent.
  final bool closedByPlatform;
  final String? submitUrl;
  final DateTime? completedAt;
  final DateTime lastSyncedAt;
  final DateTime? examStartsAt;
  final DateTime? examEndsAt;

  static const examListPrefix = 'cx-exam:';
  bool get isExam => id.startsWith('cx:exam:') || id.startsWith(examListPrefix);
  String get typeLabel => isExam ? '考试' : '作业';
  String get timeLabel {
    if (!isExam) return '截止';
    if (examStartsAt != null) return '开考';
    return examEndsAt != null ? '考试截止' : '考试时间';
  }

  /// The exclusive end of this item's time on the pending agenda.
  DateTime? get visibleUntil {
    if (!isExam) return deadlineAt;
    if (examEndsAt != null) return examEndsAt;
    // With only a start time, keep the exam on the agenda for that day.
    final date = deadlineAt?.toLocal();
    return date == null ? null : DateTime(date.year, date.month, date.day + 1);
  }

  bool hasEndedAt(DateTime now) =>
      closedByPlatform ||
      (!isExam && status == 'overdue') ||
      (visibleUntil?.isAfter(now) == false);

  bool examHasEnded(DateTime now) => isExam && hasEndedAt(now);

  bool isVisibleAt(DateTime now) => !isCompleted && !hasEndedAt(now);

  static int compareByTime(Assignment a, Assignment b) {
    final first = a.deadlineAt;
    final second = b.deadlineAt;
    if (first == null && second == null) return a.title.compareTo(b.title);
    if (first == null) return 1;
    if (second == null) return -1;
    return first.compareTo(second);
  }

  factory Assignment.fromJson(Map<String, dynamic> json) {
    return Assignment(
      id: json['id'] as String,
      courseName: json['courseName'] as String,
      title: json['title'] as String,
      deadlineAt: json['deadlineAt'] == null
          ? null
          : DateTime.parse(json['deadlineAt'] as String).toLocal(),
      requirementsText: json['requirementsText'] as String,
      status: json['status'] as String,
      closedByPlatform: json['closedByPlatform'] == true,
      submitUrl: json['submitUrl'] as String?,
      completedAt: json['completedAt'] == null
          ? null
          : DateTime.parse(json['completedAt'] as String).toLocal(),
      lastSyncedAt: DateTime.parse(json['lastSyncedAt'] as String).toLocal(),
      examStartsAt:
          DateTime.tryParse(json['examStartsAt'] as String? ?? '')?.toLocal(),
      examEndsAt:
          DateTime.tryParse(json['examEndsAt'] as String? ?? '')?.toLocal(),
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'courseName': courseName,
        'title': title,
        'deadlineAt': deadlineAt?.toUtc().toIso8601String(),
        'requirementsText': requirementsText,
        'status': status,
        if (closedByPlatform && status != 'ended') 'closedByPlatform': true,
        'submitUrl': submitUrl,
        'completedAt': completedAt?.toIso8601String(),
        'lastSyncedAt': lastSyncedAt.toIso8601String(),
        if (isExam) 'examStartsAt': examStartsAt?.toUtc().toIso8601String(),
        if (isExam) 'examEndsAt': examEndsAt?.toUtc().toIso8601String(),
      };

  Assignment copyWith({
    String? id,
    String? courseName,
    String? title,
    DateTime? deadlineAt,
    String? requirementsText,
    String? status,
    bool? closedByPlatform,
    String? submitUrl,
    DateTime? completedAt,
    DateTime? lastSyncedAt,
    DateTime? examEndsAt,
    bool clearCompletedAt = false,
    bool clearDeadlineAt = false,
  }) {
    return Assignment(
      id: id ?? this.id,
      courseName: courseName ?? this.courseName,
      title: title ?? this.title,
      deadlineAt: clearDeadlineAt ? null : deadlineAt ?? this.deadlineAt,
      requirementsText: requirementsText ?? this.requirementsText,
      status: status ?? this.status,
      closedByPlatform: closedByPlatform ?? this.closedByPlatform,
      submitUrl: submitUrl ?? this.submitUrl,
      completedAt: clearCompletedAt ? null : completedAt ?? this.completedAt,
      lastSyncedAt: lastSyncedAt ?? this.lastSyncedAt,
      examStartsAt: examStartsAt,
      examEndsAt: examEndsAt ?? this.examEndsAt,
    );
  }

  /// 已提交、待批阅、已完成都视为完成状态
  bool get isCompleted =>
      status == 'completed' || status == 'submitted' || status == 'reviewing';

  bool get isOverdue => !isExam && !isCompleted && hasEndedAt(DateTime.now());

  /// 从学习通返回的状态文本推断内部状态
  static String statusFromChaoxing(String? statusName, String? stateText) {
    final text = [
      statusName ?? '',
      stateText ?? '',
    ].join(' ').toLowerCase();
    if (RegExp(
            r'(未完成|未提交|未交卷|未作答|待作答|待完成|未开始|进行中|not[_\s-]?(?:submitted|completed)|incomplete|pending)')
        .hasMatch(text)) {
      return 'pending';
    }
    // 待批阅、已提交、已完成 → completed
    if (RegExp(
            r'(待批阅|已提交|已完成|已交卷|已作答|已做完|待批改|已批阅|已批改|已评价|通过|submitted|graded|reviewed|done|complete)')
        .hasMatch(text)) {
      return 'submitted';
    }
    return 'pending';
  }
}

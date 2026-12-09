class WidgetSnapshotItem {
  WidgetSnapshotItem({
    required this.assignmentId,
    required this.title,
    required this.courseName,
    required this.deadlineAt,
    required this.remainingText,
    required this.urgencyLevel,
    required this.deepLinkUrl,
    this.elapsedText = '已截止',
    this.visibleUntilMillis,
  });

  final String assignmentId;
  final String title;
  final String courseName;
  final DateTime deadlineAt;
  final String remainingText;
  final String urgencyLevel;
  final String deepLinkUrl;
  final String elapsedText;
  final int? visibleUntilMillis;

  factory WidgetSnapshotItem.fromJson(Map<String, dynamic> json) {
    return WidgetSnapshotItem(
      assignmentId: json['assignmentId'] as String,
      title: json['title'] as String,
      courseName: json['courseName'] as String,
      deadlineAt: DateTime.parse(json['deadlineAt'] as String).toLocal(),
      remainingText: json['remainingText'] as String,
      urgencyLevel: json['urgencyLevel'] as String,
      deepLinkUrl: json['deepLinkUrl'] as String,
      elapsedText: json['elapsedText'] as String? ?? '已截止',
      visibleUntilMillis: json['visibleUntilMillis'] as int?,
    );
  }

  Map<String, dynamic> toJson() => {
        'assignmentId': assignmentId,
        'title': title,
        'courseName': courseName,
        // Native widgets parse this value independently of the device timezone.
        'deadlineAt': deadlineAt.toUtc().toIso8601String(),
        'remainingText': remainingText,
        'urgencyLevel': urgencyLevel,
        'deepLinkUrl': deepLinkUrl,
        'elapsedText': elapsedText,
        if (visibleUntilMillis != null)
          'visibleUntilMillis': visibleUntilMillis,
      };
}

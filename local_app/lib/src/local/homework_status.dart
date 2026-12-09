import 'package:html/dom.dart';
import 'package:html/parser.dart' as html;

const _closed =
    r'(?:(?:作业|任务|活动)?已(?:截止|结束|过期|关闭|逾期)|逾期未交|过期未交|expired|closed|overdue|ended|past[_ -]due)';
const _separators = r'[\s，,、·/（()）:：-]*';
const _unsubmitted = r'未(?:提交|完成|交)';
final _closedHint = RegExp(_closed, caseSensitive: false);
final _closedLabel = RegExp(
  r'^(?:(?:作业|任务|活动)?状态\s*[:：]\s*)?'
  '(?:$_unsubmitted$_separators)?$_closed$_separators(?:$_unsubmitted$_separators)?'
  r'$',
  caseSensitive: false,
);

String homeworkStatus(String submission, Iterable<String?> labels) {
  if (submission != 'pending') return submission;
  return labels.whereType<String>().any((s) => _closedLabel.hasMatch(s.trim()))
      ? 'ended'
      : submission;
}

String homeworkStatusFromHtml(String submission, String card) {
  if (submission != 'pending' ||
      (!_closedHint.hasMatch(card) && !card.contains('&#'))) {
    return submission;
  }
  final fragment = html.parseFragment(card);
  // Match whole status labels. A deadline mentioned in the instructions or
  // the title of another activity does not close this assignment.
  return homeworkStatus(submission, [
    for (final el in fragment.querySelectorAll(
        'span, time, .status, .state, .fr, [class*="Status"], [class*="status"]'))
      el.text,
    for (final el in fragment.querySelectorAll('li, div'))
      for (final node in el.nodes.whereType<Text>()) node.data,
  ]);
}

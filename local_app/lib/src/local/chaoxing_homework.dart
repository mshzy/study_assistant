// Match announcement headings, rather than course names or the subject of an
// exercise such as “设计竞赛报名系统”.
final _noticeHeading = RegExp(
  r'^(?:【(?:通知|公告|报名提醒)】|\[(?:通知|公告|报名提醒)\]|(?:通知|公告)[:：])'
  r'|(?:关于.+的(?:通知|公告)|(?:报名|报考)(?:的?(?:须知|通知|公告|提醒)|'
  r'(?:即将)?(?:截[止至](?:倒计时)?|倒计时)(?:[仅还剩余]*[0-9一二三四五六七八九十]+\s*(?:天|日|小时|分钟))?))[!！。]*$',
);

final _exerciseHeading = RegExp(
    r'^(?:(?:课后|课堂|课程)?(?:作业|测验|练习|实验)[:：]|【(?:作业|测验|练习|实验)】|(?:撰写|编写|翻译|解读))');

bool isChaoxingNoticeTitle(String title) {
  final heading = title.replaceAll(RegExp(r'\s+'), '');
  return _noticeHeading.hasMatch(heading) &&
      !_exerciseHeading.hasMatch(heading);
}

bool isChaoxingWorkLink(String? value) {
  if (value == null || value.isEmpty) return false;
  final uri = Uri.tryParse(value.replaceAll('&amp;', '&'));
  if (uri == null) return false;
  final segments = uri.path.toLowerCase().split('/');
  if (segments.last.startsWith('dohomework')) return true;
  final work = segments.indexOf('work');
  if (work >= 0 && work + 1 < segments.length) {
    final page = segments[work + 1];
    if (page.isNotEmpty && page != 'list' && page != 'stu-work') return true;
  }
  return _workIdParam.hasMatch(uri.query);
}

final _workIdParam = RegExp(
    r'(?:^|&)(?:workid|taskrefid)=(?!0(?:&|$))[\w-]+(?:&|$)',
    caseSensitive: false);

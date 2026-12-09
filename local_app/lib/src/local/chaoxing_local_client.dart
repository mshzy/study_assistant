import 'dart:convert';

import 'package:dio/dio.dart';

import '../models/assignment.dart';
import 'chaoxing_api_parser.dart';
import 'chaoxing_assignment_parser.dart';
import 'chaoxing_exam_parser.dart';
import 'chaoxing_timetable_parser.dart';
import '../models/timetable_week.dart';

class ChaoxingLoginResult {
  const ChaoxingLoginResult({
    required this.success,
    this.message,
    this.displayName,
    this.avatarUrl,
  });

  final bool success;
  final String? message;
  final String? displayName;
  final String? avatarUrl;
}

/// A recognized feed was available, but another part could not be read.
class PartialChaoxingAssignments implements Exception {
  PartialChaoxingAssignments(this.items,
      {required this.workPagesUnavailable,
      required this.coursesUnavailable,
      required this.failedCourses});
  final List<Assignment> items;
  final bool workPagesUnavailable;
  final bool coursesUnavailable;
  final Set<String> failedCourses;

  bool keeps(Assignment item) {
    if (item.id.startsWith('cx:default:')) return workPagesUnavailable;
    if (item.id.startsWith('cx:activity:') || item.id.startsWith('cx:exam:')) {
      return coursesUnavailable || failedCourses.contains(item.courseName);
    }
    return false;
  }
}

class ChaoxingLocalClient {
  ChaoxingLocalClient({Dio? dio})
      : _dio = dio ??
            Dio(
              BaseOptions(
                connectTimeout: const Duration(seconds: 12),
                receiveTimeout: const Duration(seconds: 20),
                followRedirects: false,
                validateStatus: (status) => status != null && status < 500,
                headers: {
                  'User-Agent':
                      'Mozilla/5.0 (Linux; Android 12) AppleWebKit/537.36 Chrome/120 Mobile Safari/537.36 SuperStarStudyHelper/0.1',
                  'Accept':
                      'application/json,text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8',
                  'Referer': 'https://i.chaoxing.com/',
                },
              ),
            );

  final Dio _dio;
  final Map<String, String> _cookies = {};

  bool get hasSession => _cookies.isNotEmpty;

  int _sessionGeneration = 0;

  void clearSession() {
    _sessionGeneration++;
    _cookies.clear();
  }

  Future<TimetableWeek> fetchTimetable({int? week}) async {
    if (!hasSession) throw StateError('学习通未登录');
    final response = await _dio.get<dynamic>(
      'https://kb.chaoxing.com/pc/curriculum/getMyLessons',
      queryParameters: {if (week != null) 'week': week},
      options: Options(
          headers: _headers({
        'Accept': 'application/json',
        'Referer': 'https://kb.chaoxing.com/res/pc/curriculum/schedule.html'
      })),
    );
    final payload = _decodeJsonPayload(response.data);
    if (response.statusCode != 200 ||
        (payload is Map && payload['msg'].toString().contains('登录'))) {
      throw StateError('学习通课表暂不可用');
    }
    return ChaoxingTimetableParser.parse(payload, week: week);
  }

  Future<List<Assignment>> fetchExamList() async {
    if (!hasSession) throw StateError('学习通未登录');
    final response = await _dio.get<String>(
      ChaoxingExamParser.listUrl,
      options: Options(
          headers: _headers({'Accept': 'text/html'}),
          responseType: ResponseType.plain),
    );
    if (response.statusCode != 200) throw StateError('学习通考试列表暂不可用');
    return ChaoxingExamParser.parse(response.data ?? '');
  }

  Future<ChaoxingLoginResult> login({
    required String account,
    required String password,
  }) async {
    if (account.trim().isEmpty || password.isEmpty) {
      return const ChaoxingLoginResult(success: false, message: '请输入账号和密码');
    }

    final generation = ++_sessionGeneration;
    final response = await _dio.post<dynamic>(
      'https://passport2-api.chaoxing.com/v11/loginregister',
      data: FormData.fromMap({
        'uname': account.trim(),
        'code': password,
        'loginType': '1',
        'roleSelect': 'true',
      }),
    );
    final status = response.statusCode ?? 0;
    final success = status >= 200 &&
        status < 300 &&
        _isSuccessfulLoginPayload(response.data);
    if (!success) {
      return ChaoxingLoginResult(
        success: false,
        message: _extractMessage(response.data) ?? '学习通登录失败，请检查账号和密码',
      );
    }
    if (generation != _sessionGeneration) {
      return const ChaoxingLoginResult(success: false, message: '登录已取消');
    }
    _cookies.clear();
    _rememberCookies(response);
    final sessionProfile = await _completeLoginSession(response.data);
    if (generation != _sessionGeneration) {
      return const ChaoxingLoginResult(success: false, message: '登录已取消');
    }
    final profile = await _fetchProfile(response.data, sessionProfile);
    final avatarUrl = await _resolveAvatarUrl(profile.avatarUrl);
    if (generation != _sessionGeneration) {
      return const ChaoxingLoginResult(success: false, message: '登录已取消');
    }
    return ChaoxingLoginResult(
      success: true,
      displayName: profile.displayName,
      avatarUrl: avatarUrl,
    );
  }

  Future<List<Assignment>> fetchAssignments() async {
    final failedCourses = <String>{};
    final activities = await _fetchActivityAssignments(failedCourses);
    final work = await _fetchWorkPages();
    if (activities == null && work == null) throw StateError('未能读取学习通作业列表');
    final deduped = _dedupeAssignments([...?activities, ...?work]);
    if ((activities == null && hasSession) ||
        work == null ||
        failedCourses.isNotEmpty) {
      throw PartialChaoxingAssignments(deduped,
          workPagesUnavailable: work == null,
          coursesUnavailable: activities == null,
          failedCourses: failedCourses);
    }
    return deduped;
  }

  // ---------- Assignment fetching ----------

  Future<List<Assignment>?> _fetchActivityAssignments(
      Set<String> failedCourses) async {
    final mcode =
        _readCookie('UID') ?? _readCookie('uid') ?? _readCookie('_uid');
    if (mcode == null || mcode.isEmpty) {
      return null;
    }

    final courseResponse = await _safeGet<dynamic>(
      'https://mooc1-api.chaoxing.com/mycourse/backclazzdata',
      queryParameters: {'view': 'json', 'mcode': mcode},
      headers: {'Accept': 'application/json'},
    );
    final payload = _decodeJsonPayload(courseResponse?.data);
    if (payload is! Map) return null;
    final channels =
        payload['channelList'] ?? payload['data'] ?? payload['courses'];
    if (channels is! List) return null;
    final courses = ChaoxingApiParser.parseCourseRefs(payload);
    if (courses.isEmpty && channels.isNotEmpty) return null;

    final assignments = <Assignment>[];
    for (final course in courses) {
      final response = await _safeGet<dynamic>(
        'https://mobilelearn.chaoxing.com/v2/apis/active/student/activelist',
        queryParameters: {
          'fid': '0',
          'courseId': course.courseId,
          'classId': course.clazzId,
          if (course.cpi != null) 'cpi': course.cpi,
        },
        headers: {'Accept': 'application/json'},
      );
      final data = _decodeJsonPayload(response?.data);
      final body = data is Map ? data['data'] ?? data : null;
      if (body is! Map ||
          (body['activeList'] ?? body['list'] ?? body['activities']) is! List) {
        failedCourses.add(course.courseName);
        continue;
      }
      assignments.addAll(
        ChaoxingApiParser.parseActivityAssignments(data, course),
      );
      assignments.addAll(
        ChaoxingApiParser.parseActivityExamAssignments(data, course),
      );
    }
    return assignments;
  }

  Future<List<Assignment>?> _fetchWorkPages() async {
    final pages = <_CourseWorkPage>[
      const _CourseWorkPage(
        courseName: '学习通课程',
        sourcePrefix: 'default',
        uri: 'https://mooc1-api.chaoxing.com/work/stu-work',
      ),
      const _CourseWorkPage(
        courseName: '学习通课程',
        sourcePrefix: 'default',
        uri: 'https://mooc1.chaoxing.com/mooc2/work/list',
      ),
    ];

    final assignments = <Assignment>[];
    var recognized = false;
    for (final page in pages) {
      final response = await _safeGet<dynamic>(
        page.uri,
        headers: {'Accept': 'text/html,application/xhtml+xml'},
      );
      if (response == null) {
        continue;
      }
      final html = response.data?.toString() ?? '';
      final parsed = ChaoxingAssignmentParser.parseWorkHtml(
        html,
        fallbackCourseName: page.courseName,
        sourcePrefix: page.sourcePrefix,
        baseUri: Uri.parse(page.uri),
      );
      if (parsed.isNotEmpty || RegExp('暂无(?:待完成)?作业|没有待完成的作业').hasMatch(html)) {
        recognized = true;
      }
      assignments.addAll(parsed);
    }
    return recognized ? assignments : null;
  }

  // ---------- Shared ----------

  Future<Response<T>?> _safeGet<T>(
    String uri, {
    Map<String, dynamic>? queryParameters,
    Map<String, String>? headers,
  }) async {
    final generation = _sessionGeneration;
    try {
      final response = await _dio.get<T>(
        uri,
        queryParameters: queryParameters,
        options: Options(headers: _headers(headers)),
      );
      if (generation != _sessionGeneration) return null;
      _rememberCookies(response);
      final status = response.statusCode ?? 0;
      if (status >= 200 && status < 300) {
        return response;
      }
    } catch (_) {
      // Chaoxing endpoints differ by school/session. Keep the sync pipeline best-effort.
    }
    return null;
  }

  Map<String, String> _headers([Map<String, String>? extra]) {
    return {
      if (_cookies.isNotEmpty)
        'Cookie': _cookies.entries
            .map((entry) => '${entry.key}=${entry.value}')
            .join('; '),
      if (extra != null) ...extra,
    };
  }

  void _rememberCookies(Response<dynamic> response) {
    final raw = response.headers['set-cookie'];
    if (raw == null) {
      return;
    }
    for (final header in raw) {
      final pair = header.split(';').first;
      final separator = pair.indexOf('=');
      if (separator <= 0) {
        continue;
      }
      _cookies[pair.substring(0, separator).trim()] =
          pair.substring(separator + 1).trim();
    }
  }

  String? _readCookie(String name) => _cookies[name];

  List<Assignment> _dedupeAssignments(List<Assignment> assignments) {
    final byId = <String, Assignment>{};
    for (final assignment in assignments) {
      byId[assignment.id] = assignment;
    }
    return byId.values.toList()..sort(Assignment.compareByTime);
  }

  String? _extractMessage(dynamic payload) {
    final decoded = _decodeJsonPayload(payload);
    if (decoded is Map) {
      final message = decoded['msg'] ?? decoded['message'];
      if (message != null && message.toString().trim().isNotEmpty) {
        return message.toString().trim();
      }
    }
    final body = payload?.toString() ?? '';
    final match = RegExp(r'"(?:msg|message)"\s*:\s*"([^"]+)"').firstMatch(body);
    return match?.group(1);
  }

  bool _isSuccessfulLoginPayload(dynamic payload) {
    final decoded = _decodeJsonPayload(payload);
    if (decoded is! Map) {
      return false;
    }
    return _isTrueValue(decoded['status']) || _isTrueValue(decoded['result']);
  }

  bool _isTrueValue(dynamic value) {
    if (value == true || value == 1) {
      return true;
    }
    final normalized = value?.toString().trim().toLowerCase();
    return normalized == 'true' || normalized == '1';
  }

  Future<_ChaoxingProfile> _completeLoginSession(dynamic payload) async {
    final redirectUrl = _extractLoginRedirectUrl(payload);
    if (redirectUrl == null || !_isChaoxingUrl(redirectUrl)) {
      return const _ChaoxingProfile();
    }
    final response = await _safeGet<dynamic>(
      redirectUrl,
      headers: {'Accept': 'text/html,application/xhtml+xml,*/*'},
    );
    return _extractProfile(response?.data, useCookieAvatar: false);
  }

  Future<_ChaoxingProfile> _fetchProfile(
    dynamic loginPayload,
    _ChaoxingProfile sessionProfile,
  ) async {
    final fromLogin = _extractProfile(loginPayload);
    final fallback = _ChaoxingProfile(
      displayName: sessionProfile.displayName ?? fromLogin.displayName,
      avatarUrl: sessionProfile.avatarUrl ?? fromLogin.avatarUrl,
    );
    final candidates = ['https://i.chaoxing.com/base'];
    for (final uri in candidates) {
      final response = await _safeGet<dynamic>(
        uri,
        headers: {'Accept': 'application/json,text/html,*/*'},
      );
      final status = response?.statusCode ?? 0;
      final fromResponse = response == null || status < 200 || status >= 300
          ? const _ChaoxingProfile()
          : _extractProfile(response.data, useCookieAvatar: false);
      final merged = _ChaoxingProfile(
        displayName: fromResponse.displayName ?? fallback.displayName,
        avatarUrl: fromResponse.avatarUrl ?? fallback.avatarUrl,
      );
      if (merged.displayName != null || merged.avatarUrl != null) {
        return merged;
      }
    }
    return fallback;
  }

  _ChaoxingProfile _extractProfile(
    dynamic payload, {
    bool useCookieAvatar = true,
  }) {
    final decoded = _decodeJsonPayload(payload);
    final displayName = _extractDisplayName(decoded);
    final avatarFromPayload = _extractAvatarUrl(decoded);
    return _ChaoxingProfile(
      displayName: displayName,
      avatarUrl: avatarFromPayload ??
          (useCookieAvatar ? _avatarUrlFromCookie() : null),
    );
  }

  dynamic _decodeJsonPayload(dynamic payload) {
    if (payload is! String) {
      return payload;
    }
    final trimmed = payload.trim();
    if (!trimmed.startsWith('{') && !trimmed.startsWith('[')) {
      return payload;
    }
    try {
      return jsonDecode(trimmed);
    } catch (_) {
      return payload;
    }
  }

  String? _extractLoginRedirectUrl(dynamic payload) {
    final decoded = _decodeJsonPayload(payload);
    if (decoded is Map) {
      for (final key in ['url', 'loginUrl', 'redirectUrl', 'location']) {
        final normalized = _normalizeUrl(decoded[key]?.toString());
        if (normalized != null) {
          return normalized;
        }
      }
    }
    final body = payload?.toString() ?? '';
    final match = RegExp(
      r'"(?:url|loginUrl|redirectUrl|location)"\s*:\s*"([^"]+)"',
      caseSensitive: false,
    ).firstMatch(body);
    return _normalizeUrl(match?.group(1));
  }

  String? _extractDisplayName(dynamic payload) {
    final direct = _extractDisplayNameFromJson(payload);
    if (direct != null) {
      return direct;
    }
    final body = payload?.toString() ?? '';
    if (body.isEmpty) {
      return null;
    }
    final userNameElement = RegExp(
      r'''class=["'][^"']*user-name[^"']*["'][^>]*>(.*?)</[^>]+>''',
      caseSensitive: false,
      dotAll: true,
    ).firstMatch(body);
    final fromElement =
        _normalizeDisplayName(_stripTags(userNameElement?.group(1)));
    if (fromElement != null) {
      return fromElement;
    }
    final jsonLike = RegExp(
      r'"(?:realName|realname|name|nickName|nickname|uname|userName|username)"\s*:\s*"([^"]+)"',
      caseSensitive: false,
    ).firstMatch(body);
    return _normalizeDisplayName(jsonLike?.group(1));
  }

  String? _extractDisplayNameFromJson(dynamic payload) {
    if (payload is Map) {
      final candidates = [
        payload['realName'],
        payload['realname'],
        payload['name'],
        payload['nickName'],
        payload['nickname'],
        payload['uname'],
        payload['userName'],
        payload['username'],
      ];
      for (final candidate in candidates) {
        final normalized = _normalizeDisplayName(candidate?.toString());
        if (normalized != null) {
          return normalized;
        }
      }
      for (final key in ['msg', 'data', 'user', 'userInfo', 'accountInfo']) {
        final nested = _extractDisplayNameFromJson(payload[key]);
        if (nested != null) {
          return nested;
        }
      }
    }
    if (payload is List) {
      for (final item in payload) {
        final nested = _extractDisplayNameFromJson(item);
        if (nested != null) {
          return nested;
        }
      }
    }
    return null;
  }

  String? _extractAvatarUrl(dynamic payload) {
    final direct = _extractAvatarUrlFromJson(payload);
    if (direct != null) {
      return direct;
    }
    final body = payload?.toString() ?? '';
    if (body.isEmpty) {
      return null;
    }
    final imageLike = RegExp(
      r'''(?:avatar|avatarUrl|avatarurl|photo|photoUrl|pic|picUrl|headPic|headimgurl)["']?\s*[:=]\s*["']?([^"',}\s]+)''',
      caseSensitive: false,
    ).firstMatch(body);
    return _normalizeUrl(imageLike?.group(1));
  }

  String? _extractAvatarUrlFromJson(dynamic payload) {
    if (payload is Map) {
      final candidates = [
        payload['avatar'],
        payload['avatarUrl'],
        payload['avatarurl'],
        payload['photo'],
        payload['photoUrl'],
        payload['pic'],
        payload['picUrl'],
        payload['headPic'],
        payload['headimgurl'],
      ];
      for (final candidate in candidates) {
        final normalized = _normalizeUrl(candidate?.toString());
        if (normalized != null) {
          return normalized;
        }
      }
      final puidAvatar = _avatarUrlFromId(payload['puid']);
      if (puidAvatar != null) {
        return puidAvatar;
      }
      final uidAvatar = _avatarUrlFromId(
        payload['uid'] ?? payload['UID'] ?? payload['_uid'],
      );
      if (uidAvatar != null) {
        return uidAvatar;
      }
      for (final key in ['msg', 'data', 'user', 'userInfo', 'accountInfo']) {
        final nested = _extractAvatarUrlFromJson(payload[key]);
        if (nested != null) {
          return nested;
        }
      }
    }
    if (payload is List) {
      for (final item in payload) {
        final nested = _extractAvatarUrlFromJson(item);
        if (nested != null) {
          return nested;
        }
      }
    }
    return null;
  }

  String? _normalizeDisplayName(String? value) {
    final normalized = _decodeHtmlEntities(value ?? '').trim();
    if (normalized.isEmpty) {
      return null;
    }
    if (normalized.contains('@') || normalized.length > 24) {
      return null;
    }
    return normalized;
  }

  String? _avatarUrlFromCookie() {
    final id = _readCookie('puid') ??
        _readCookie('PUID') ??
        _readCookie('sso_puid') ??
        _readCookie('UID') ??
        _readCookie('uid') ??
        _readCookie('_uid');
    return _avatarUrlFromId(id);
  }

  String? _avatarUrlFromId(Object? id) {
    final raw = id?.toString().trim();
    if (raw == null || raw.isEmpty || !RegExp(r'^\d+$').hasMatch(raw)) {
      return null;
    }
    return 'https://photo.chaoxing.com/p/${Uri.encodeComponent(raw)}_160?ts=$raw';
  }

  Future<String?> _resolveAvatarUrl(String? avatarUrl) async {
    final normalized = _normalizeChaoxingAvatarUrl(avatarUrl);
    if (normalized == null ||
        !normalized.startsWith('https://photo.chaoxing.com/')) {
      return normalized;
    }
    try {
      final response = await _dio.get<dynamic>(
        normalized,
        options: Options(
          followRedirects: false,
          validateStatus: (status) => status != null && status < 400,
          headers: _headers(
              {'Accept': 'image/avif,image/webp,image/apng,image/*,*/*'}),
        ),
      );
      final location = response.headers.value('location');
      return _normalizeUrl(location) ?? normalized;
    } catch (_) {
      return normalized;
    }
  }

  String? _normalizeChaoxingAvatarUrl(String? avatarUrl) {
    final normalized = _normalizeUrl(avatarUrl);
    if (normalized == null ||
        !normalized.startsWith('https://photo.chaoxing.com/')) {
      return normalized;
    }
    final uri = Uri.tryParse(normalized);
    if (uri == null) {
      return normalized;
    }
    final query = Map<String, String>.from(uri.queryParameters)
      ..['psize'] = '160_160c'
      ..['ext'] = 'png';
    return uri.replace(queryParameters: query).toString();
  }

  String? _normalizeUrl(String? value) {
    var normalized = value?.trim();
    if (normalized == null || normalized.isEmpty) {
      return null;
    }
    normalized = normalized.replaceAll(r'\/', '/');
    if (normalized.startsWith('//')) {
      return 'https:$normalized';
    }
    if (normalized.startsWith('http://')) {
      return normalized.replaceFirst('http://', 'https://');
    }
    if (!normalized.startsWith('https://')) {
      return null;
    }
    return normalized;
  }

  bool _isChaoxingUrl(String value) {
    final uri = Uri.tryParse(value);
    return uri != null &&
        uri.scheme == 'https' &&
        uri.userInfo.isEmpty &&
        uri.port == 443 &&
        (uri.host == 'chaoxing.com' || uri.host.endsWith('.chaoxing.com'));
  }

  String _stripTags(String? html) {
    if (html == null || html.isEmpty) {
      return '';
    }
    return html.replaceAll(RegExp(r'<[^>]+>'), ' ');
  }

  String _decodeHtmlEntities(String value) {
    return value
        .replaceAll('&nbsp;', ' ')
        .replaceAll('&amp;', '&')
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&quot;', '"')
        .replaceAll('&#39;', "'");
  }
}

class _ChaoxingProfile {
  const _ChaoxingProfile({this.displayName, this.avatarUrl});

  final String? displayName;
  final String? avatarUrl;
}

class _CourseWorkPage {
  const _CourseWorkPage({
    required this.courseName,
    required this.sourcePrefix,
    required this.uri,
  });

  final String courseName;
  final String sourcePrefix;
  final String uri;
}

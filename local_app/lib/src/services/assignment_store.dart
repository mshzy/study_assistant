import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../local/chaoxing_assignment_parser.dart';
import '../local/chaoxing_local_client.dart';
import '../local/local_assignment_repository.dart';
import '../local/timetable_cache.dart';
import '../local/shuni_zuiling_local_client.dart';
import '../models/assignment.dart';
import '../models/assignment_agenda.dart';
import '../models/timetable_week.dart';
import 'local_notification_service.dart';
import 'profile_avatar_cache.dart';
import 'reminder_rule_store.dart';
import 'secure_session_store.dart';
import 'widget_snapshot_service.dart';

class AssignmentStore extends ChangeNotifier {
  static const defaultAutoSyncIntervalMinutes = 30;
  static const _autoSyncIntervalKey = 'auto_sync_interval_minutes';

  AssignmentStore({
    required this.sessionStore,
    required this.notificationService,
    required this.widgetSnapshotService,
    LocalAssignmentRepository? repository,
    ChaoxingLocalClient? chaoxingClient,
    ShuniZuilingLocalClient? shuniZuilingClient,
    ReminderRuleStore? reminderRuleStore,
    ProfileAvatarCache? profileAvatar,
    this.now = DateTime.now,
  })  : repository = repository ?? LocalAssignmentRepository(),
        chaoxingClient = chaoxingClient ?? ChaoxingLocalClient(),
        shuniZuilingClient = shuniZuilingClient ?? ShuniZuilingLocalClient(),
        reminderRuleStore = reminderRuleStore ?? ReminderRuleStore(),
        profileAvatar = profileAvatar ?? ProfileAvatarCache();

  final SecureSessionStore sessionStore;
  final LocalNotificationService notificationService;
  final WidgetSnapshotService widgetSnapshotService;
  final LocalAssignmentRepository repository;
  final ChaoxingLocalClient chaoxingClient;
  final ShuniZuilingLocalClient shuniZuilingClient;
  final ReminderRuleStore reminderRuleStore;
  final ProfileAvatarCache profileAvatar;
  final DateTime Function() now;

  bool _authenticated = false;
  final _busyActions = <Object>{};
  bool _agreementAccepted = false;
  String? _error;
  String? _account;
  String? _chaoxingDisplayName;
  String? _chaoxingAvatarUrl;
  String? _shuniZuilingAccount;
  String? _shuniZuilingSchoolCode;
  DateTime? _lastSyncAt;
  List<int> _reminderOffsetsMinutes = ReminderRuleStore.defaultOffsetsMinutes;
  int _autoSyncIntervalMinutes = defaultAutoSyncIntervalMinutes;
  final List<Assignment> _assignments = [];
  var _agenda = AssignmentAgenda([]);
  final List<ShuniZuilingSchool> _shuniZuilingSchools = [];
  Timer? _autoSyncTimer;
  Timer? _deadlineTimer;
  bool _autoSyncRunning = false;
  int _sessionGeneration = 0;
  Future<void>? _syncOperation;
  Future<void> _pendingWrite = Future.value();
  Future<void>? _chaoxingRefresh;

  bool get isAuthenticated => _authenticated;
  bool get isLoading => _busyActions.isNotEmpty;
  bool get agreementAccepted => _agreementAccepted;
  String? get error => _error;
  String? get account {
    if (_account != null && _shuniZuilingAccount == null) {
      return _account;
    }
    final labels = <String>[
      if (_account != null) '学习通：$_account',
      if (_shuniZuilingAccount != null) '数你最灵：$_shuniZuilingAccount',
    ];
    if (labels.isEmpty) {
      return null;
    }
    return labels.join('\n');
  }

  String? get chaoxingAccount => _account;
  String? get profileAvatarUrl => _chaoxingAvatarUrl;
  Future<void> loadProfileAvatar() =>
      profileAvatar.load(_account, _chaoxingAvatarUrl);

  String get profileDisplayName {
    final name = _chaoxingDisplayName?.trim();
    if (name != null && name.isNotEmpty) {
      return name;
    }
    final account = _account?.trim();
    if (account != null && account.isNotEmpty) {
      return account;
    }
    final shuniAccount = _shuniZuilingAccount?.trim();
    if (shuniAccount != null && shuniAccount.isNotEmpty) {
      return shuniAccount;
    }
    return '同学';
  }

  String? get shuniZuilingAccount => _shuniZuilingAccount;
  List<ShuniZuilingSchool> get shuniZuilingSchools =>
      List.unmodifiable(_shuniZuilingSchools);
  DateTime? get lastSyncAt => _lastSyncAt;
  int get autoSyncIntervalMinutes => _autoSyncIntervalMinutes;
  List<int> get reminderOffsetsMinutes =>
      List.unmodifiable(_reminderOffsetsMinutes);
  List<Assignment> get assignments => _agenda.items;
  List<Assignment> get currentHomework {
    final time = now();
    return assignments
        .where((item) => !item.isExam && !item.hasEndedAt(time))
        .toList(growable: false);
  }

  List<Assignment> get visibleAssignments => visibleAssignmentsAt(now());
  List<Assignment> visibleAssignmentsAt(DateTime time) => assignments
      .where((item) => item.isVisibleAt(time))
      .toList(growable: false);

  Map<String, dynamic>? get syncStatus => {
        'localOnly': true,
        'lastSyncedAt': _lastSyncAt?.toIso8601String(),
        'stale': _lastSyncAt == null ||
            DateTime.now().difference(_lastSyncAt!).inHours >= 24,
      };

  Assignment? findAssignment(String assignmentId) => _agenda.byId[assignmentId];

  Future<void> restoreSession() async {
    _account = await sessionStore.readChaoxingAccount();
    _chaoxingDisplayName = await sessionStore.readChaoxingDisplayName();
    _chaoxingAvatarUrl = await sessionStore.readChaoxingAvatarUrl();
    if (_account != null) {
      unawaited(loadProfileAvatar());
    } else {
      unawaited(profileAvatar.clear());
    }
    _shuniZuilingAccount = await sessionStore.readShuniZuilingAccount();
    _shuniZuilingSchoolCode = await sessionStore.readShuniZuilingSchoolCode();
    _authenticated = _account != null || _shuniZuilingAccount != null;
    if (!_authenticated) {
      await repository.clear();
      await TimetableCache.clear(await SharedPreferences.getInstance());
    }
    _reminderOffsetsMinutes = await reminderRuleStore.loadOffsetsMinutes();
    _autoSyncIntervalMinutes = await _loadAutoSyncIntervalMinutes();
    _assignments
      ..clear()
      ..addAll(await repository.loadAssignments());
    _lastSyncAt = await repository.lastSyncAt();
    await _afterAssignmentsChanged();
    _restartAutoSyncTimer();
    notifyListeners();
  }

  Future<bool> loginChaoxing({
    required String account,
    required String password,
    required bool agreementAccepted,
  }) async {
    if (!agreementAccepted) {
      _error = '请先阅读并同意服务协议和隐私协议';
      notifyListeners();
      return false;
    }
    var loginSucceeded = false;
    await _run(() async {
      final beforeLogin = _sessionGeneration;
      final normalizedAccount = account.trim();
      final result = await chaoxingClient.login(
        account: normalizedAccount,
        password: password,
      );
      if (beforeLogin != _sessionGeneration) return;
      if (!result.success) {
        throw StateError(result.message ?? '登录失败');
      }
      final generation = _invalidateRequests();
      await _writeLocal(() async {
        if (generation != _sessionGeneration) return;
        if (_account != null && _account != normalizedAccount) {
          await profileAvatar.clear();
          await _discardPlatform((id) =>
              id.startsWith('cx:') || id.startsWith(Assignment.examListPrefix));
          await TimetableCache.clear(await SharedPreferences.getInstance());
        }
        final avatarUrl = result.avatarUrl ??
            (_account == normalizedAccount ? _chaoxingAvatarUrl : null);
        await sessionStore.saveChaoxingAccount(
            account: normalizedAccount,
            password: password,
            displayName: result.displayName,
            avatarUrl: avatarUrl);
        if (generation != _sessionGeneration) return;
        _account = normalizedAccount;
        _chaoxingDisplayName = result.displayName;
        _chaoxingAvatarUrl = avatarUrl;
        unawaited(loadProfileAvatar());
        _agreementAccepted = true;
        _authenticated = true;
        loginSucceeded = true;
        _restartAutoSyncTimer();
      });
      if (!loginSucceeded || generation != _sessionGeneration) return;
      try {
        await _syncAssignmentsBody(restoreChaoxingSession: false);
      } catch (error) {
        if (generation == _sessionGeneration) _error = _friendlyError(error);
      }
    });
    return loginSucceeded;
  }

  Future<bool> loginShuniZuiling({
    required String schoolUserLocalId,
    required String password,
    required String schoolCode,
    required bool agreementAccepted,
  }) async {
    if (!agreementAccepted) {
      _error = '请先阅读并同意服务协议和隐私协议';
      notifyListeners();
      return false;
    }
    var loginSucceeded = false;
    await _run(() async {
      final beforeLogin = _sessionGeneration;
      final normalizedAccount = schoolUserLocalId.trim();
      final normalizedSchoolCode = schoolCode.trim();
      final result = await shuniZuilingClient.login(
        schoolUserLocalId: normalizedAccount,
        password: password,
        schoolCode: normalizedSchoolCode,
      );
      if (beforeLogin != _sessionGeneration) return;
      if (!result.success) {
        throw StateError(result.message ?? '数你最灵登录失败');
      }
      final generation = _invalidateRequests();
      await _writeLocal(() async {
        if (generation != _sessionGeneration) return;
        if (_shuniZuilingAccount != null &&
            (_shuniZuilingAccount != normalizedAccount ||
                _shuniZuilingSchoolCode != normalizedSchoolCode)) {
          await _discardPlatform((id) => id.startsWith('snzl:'));
        }
        await sessionStore.saveShuniZuilingAccount(
            schoolUserLocalId: normalizedAccount,
            password: password,
            schoolCode: normalizedSchoolCode);
        if (generation != _sessionGeneration) return;
        _shuniZuilingAccount = normalizedAccount;
        _shuniZuilingSchoolCode = normalizedSchoolCode;
        _agreementAccepted = true;
        _authenticated = true;
        loginSucceeded = true;
        _restartAutoSyncTimer();
      });
      if (!loginSucceeded || generation != _sessionGeneration) return;
      try {
        await _syncAssignmentsBody();
      } catch (error) {
        if (generation == _sessionGeneration) _error = _friendlyError(error);
      }
    });
    return loginSucceeded;
  }

  Future<void> loadShuniZuilingSchools() async {
    if (_shuniZuilingSchools.isNotEmpty) {
      return;
    }
    try {
      final schools = await shuniZuilingClient.fetchSchools();
      _shuniZuilingSchools
        ..clear()
        ..addAll(schools);
      notifyListeners();
    } catch (_) {
      // Manual retries are enough here; school loading should not block login UI.
    }
  }

  Future<void> syncAssignments() async {
    await _run(() async {
      await _syncAssignmentsBody();
    });
  }

  Future<TimetableWeek?> cachedTimetable({int? week}) async {
    final prefs = await SharedPreferences.getInstance();
    final owner = _account;
    return owner == null ? null : TimetableCache.get(prefs, owner, week);
  }

  Future<TimetableWeek> syncTimetable({int? week}) async {
    final owner = _account;
    if (owner == null) throw StateError('请先绑定学习通账号');
    final generation = _sessionGeneration;
    void checkAccount() {
      if (generation != _sessionGeneration || owner != _account) {
        throw StateError('学习通账号已变更');
      }
    }

    final hadSession = chaoxingClient.hasSession;
    if (!hadSession) {
      await _refreshChaoxingSession(generation);
      checkAccount();
    }
    late final TimetableWeek snapshot;
    try {
      snapshot = await chaoxingClient.fetchTimetable(week: week);
    } on StateError {
      checkAccount();
      if (!hadSession) rethrow;
      await _refreshChaoxingSession(generation);
      checkAccount();
      snapshot = await chaoxingClient.fetchTimetable(week: week);
    }
    final prefs = await SharedPreferences.getInstance();
    checkAccount();
    await TimetableCache.save(prefs, owner, snapshot, current: week == null);
    return snapshot;
  }

  Future<void> importAssignmentsFromHtml(String html) async {
    await _run(() => _writeLocal(() async {
          final incoming = ChaoxingAssignmentParser.parseWorkHtml(
            html,
            fallbackCourseName: '学习通课程',
            sourcePrefix: 'manual',
            baseUri: Uri.parse('https://mooc1.chaoxing.com'),
          );
          if (incoming.isEmpty) throw StateError('未能识别导入的作业');
          final importedIds = incoming.map((item) => item.id).toSet();
          final merged = await repository.mergeAndSave([
            ..._assignments.where((item) => !importedIds.contains(item.id)),
            ...incoming,
          ]);
          _assignments
            ..clear()
            ..addAll(merged);
          _lastSyncAt = await repository.lastSyncAt();
          await _afterAssignmentsChanged();
        }));
  }

  Future<void> refreshAssignments() async {
    await _writeLocal(() async {
      _assignments
        ..clear()
        ..addAll(await repository.loadAssignments());
      _lastSyncAt = await repository.lastSyncAt();
      await _afterAssignmentsChanged();
    });
    notifyListeners();
  }

  Future<void> updateCompletion(String assignmentId, bool completed) async {
    await _run(() => _writeLocal(() async {
          final updated = await repository.updateCompletion(
            assignmentId,
            completed,
            linkedId: _agenda.linkedId[assignmentId],
          );
          _assignments
            ..clear()
            ..addAll(updated);
          await _afterAssignmentsChanged();
        }));
  }

  Future<void> saveReminderRule(List<int> offsetsMinutes) async {
    await _writeLocal(() async {
      final normalized = await reminderRuleStore.saveOffsetsMinutes(
        offsetsMinutes,
      );
      _reminderOffsetsMinutes = normalized;
      await notificationService.rescheduleAssignments(
        assignments,
        offsetsMinutes: _reminderOffsetsMinutes,
      );
    });
    notifyListeners();
  }

  Future<void> saveAutoSyncIntervalMinutes(int minutes) async {
    final normalized = normalizeAutoSyncIntervalMinutes(minutes);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_autoSyncIntervalKey, normalized);
    _autoSyncIntervalMinutes = normalized;
    _restartAutoSyncTimer();
    notifyListeners();
  }

  Future<bool> runDueAutoSync({DateTime? now}) async {
    if (!_authenticated ||
        _autoSyncIntervalMinutes <= 0 ||
        isLoading ||
        _autoSyncRunning) {
      return false;
    }
    final currentNow = now ?? DateTime.now();
    final lastSyncAt = _lastSyncAt;
    if (lastSyncAt != null &&
        currentNow.difference(lastSyncAt).inMinutes <
            _autoSyncIntervalMinutes) {
      return false;
    }

    _autoSyncRunning = true;
    try {
      await syncAssignments();
      return _error == null;
    } finally {
      _autoSyncRunning = false;
    }
  }

  int _invalidateRequests() {
    _syncOperation = null;
    _chaoxingRefresh = null;
    return ++_sessionGeneration;
  }

  Future<void> _discardPlatform(bool Function(String) belongsToPlatform) async {
    await repository.removePlatform(belongsToPlatform);
    _assignments.removeWhere((item) => belongsToPlatform(item.id));
    _lastSyncAt = null;
    await _afterAssignmentsChanged();
  }

  Future<void> logout() async {
    _invalidateRequests();
    _busyActions.clear();
    chaoxingClient.clearSession();
    shuniZuilingClient.clearSession();
    _authenticated = false;
    _account = null;
    final clearAvatar = profileAvatar.clear();
    _chaoxingDisplayName = null;
    _chaoxingAvatarUrl = null;
    _shuniZuilingAccount = null;
    _shuniZuilingSchoolCode = null;
    _error = null;
    _assignments.clear();
    _agenda = AssignmentAgenda([]);
    _deadlineTimer?.cancel();
    _lastSyncAt = null;
    _reminderOffsetsMinutes = ReminderRuleStore.defaultOffsetsMinutes;
    _restartAutoSyncTimer();

    await _writeLocal(() async {
      await clearAvatar;
      await sessionStore.clear();
      await repository.clear();
      await TimetableCache.clear(await SharedPreferences.getInstance());
      await reminderRuleStore.clear();
      await notificationService.rescheduleAssignments(
        const <Assignment>[],
        offsetsMinutes: _reminderOffsetsMinutes,
      );
      await widgetSnapshotService.saveSnapshot([]);
    });
    notifyListeners();
  }

  @visibleForTesting
  void replaceAssignmentsForTest(List<Assignment> assignments) {
    _assignments
      ..clear()
      ..addAll(assignments);
    _agenda = AssignmentAgenda(_assignments);
    _scheduleNextDeadline();
  }

  Future<void> _afterAssignmentsChanged() async {
    _agenda = AssignmentAgenda(_assignments);
    _scheduleNextDeadline();
    await notificationService.rescheduleAssignments(
      assignments,
      offsetsMinutes: _reminderOffsetsMinutes,
    );
    await widgetSnapshotService.saveAssignments(assignments);
  }

  Future<void> _syncAssignmentsBody({bool restoreChaoxingSession = true}) {
    final current = _syncOperation;
    if (current != null) return current;
    late Future<void> operation;
    operation = _performSyncAssignmentsBody(
      restoreChaoxingSession: restoreChaoxingSession,
    ).whenComplete(() {
      if (identical(_syncOperation, operation)) {
        _syncOperation = null;
      }
    });
    _syncOperation = operation;
    return operation;
  }

  // A single timer updates all open agenda views, even with auto-sync disabled.
  @override
  void addListener(VoidCallback listener) {
    final first = !hasListeners;
    super.addListener(listener);
    if (first) _scheduleNextDeadline();
  }

  @override
  void removeListener(VoidCallback listener) {
    super.removeListener(listener);
    if (!hasListeners) _deadlineTimer?.cancel();
  }

  void refreshAgendaTime() {
    _scheduleNextDeadline();
    notifyListeners();
  }

  void _scheduleNextDeadline() {
    _deadlineTimer?.cancel();
    if (!hasListeners) return;
    final current = now();
    DateTime? next;
    for (final item in assignments) {
      final end = item.visibleUntil;
      if (end != null &&
          !item.hasEndedAt(current) &&
          (next == null || end.isBefore(next))) {
        next = end;
      }
    }
    if (next == null) return;
    // Timer resolution is milliseconds. Round up so the boundary has passed.
    final micros = next.difference(current).inMicroseconds;
    _deadlineTimer = Timer(
        Duration(milliseconds: (micros + 999) ~/ 1000), refreshAgendaTime);
  }

  Future<void> _performSyncAssignmentsBody(
      {required bool restoreChaoxingSession}) async {
    final sessionGeneration = _sessionGeneration;
    final incoming = <Assignment>[];
    final failedPrefixes = <String>{};
    final errors = <Object>[];
    final sources = <_AssignmentSyncSource>[];
    var successfulSourceCount = 0;
    if (_account != null) {
      if (restoreChaoxingSession && !chaoxingClient.hasSession) {
        try {
          await _refreshChaoxingSession(sessionGeneration);
        } catch (_) {
          // Missing profile details should not block assignment sync.
        }
      }
      sources.add(
        _AssignmentSyncSource(
          prefix: 'cx:',
          refresh: () => _refreshChaoxingSession(sessionGeneration),
          fetch: () async {
            try {
              return await chaoxingClient.fetchAssignments();
            } on PartialChaoxingAssignments catch (partial) {
              final cached = _assignments.where(partial.keeps).toList();
              if (partial.failedCourses.isNotEmpty || cached.isNotEmpty) {
                errors.add(StateError('部分学习通课程暂不可用'));
              }
              return [...cached, ...partial.items];
            }
          },
        ),
      );
      sources.add(_AssignmentSyncSource(
        prefix: Assignment.examListPrefix,
        refresh: () => _refreshChaoxingSession(sessionGeneration),
        fetch: chaoxingClient.fetchExamList,
      ));
    }
    final shuniStudentId = _shuniZuilingStudentId;
    if (shuniStudentId != null) {
      sources.add(
        _AssignmentSyncSource(
          prefix: 'snzl:',
          refresh: () => _refreshShuniZuilingSession(sessionGeneration),
          fetch: () => shuniZuilingClient.fetchAssignments(
            studentId: shuniStudentId,
          ),
        ),
      );
    }
    for (final source in sources) {
      if (sessionGeneration != _sessionGeneration) return;
      try {
        incoming.addAll(await _fetchSource(source, sessionGeneration));
        successfulSourceCount += 1;
      } catch (error) {
        failedPrefixes.add(source.prefix);
        errors.add(error);
      }
    }
    if (sessionGeneration != _sessionGeneration) {
      return;
    }
    if (successfulSourceCount == 0 && errors.isNotEmpty) {
      throw errors.first;
    }
    if (sources.isEmpty) {
      throw StateError('没有获取到作业。学习通或数你最灵当前可能没有未完成作业，或学校接口暂时不可用。');
    }
    await _writeLocal(() => _finalizeAssignmentSync(
          sessionGeneration: sessionGeneration,
          incoming: incoming,
          failedPrefixes: failedPrefixes,
          partial: errors.isNotEmpty,
        ));
  }

  Future<List<Assignment>> _fetchSource(
      _AssignmentSyncSource source, int generation) async {
    try {
      return await source.fetch();
    } on FormatException {
      rethrow;
    } on DioException catch (error) {
      if (error.response?.statusCode != 401 &&
          error.response?.statusCode != 403) {
        rethrow;
      }
    } on StateError {
      // Expired platform sessions can also be reported as application errors.
    }
    if (generation != _sessionGeneration) return [];
    await source.refresh();
    if (generation != _sessionGeneration) return [];
    return source.fetch();
  }

  Future<void> _finalizeAssignmentSync({
    required int sessionGeneration,
    required List<Assignment> incoming,
    required Set<String> failedPrefixes,
    required bool partial,
  }) async {
    if (sessionGeneration != _sessionGeneration) {
      return;
    }
    final merged = await repository.mergeAndSave([
      ..._assignments.where((item) =>
          item.id.startsWith('cx:manual:') ||
          failedPrefixes.any(item.id.startsWith)),
      ...incoming,
    ]);
    if (sessionGeneration != _sessionGeneration) {
      return;
    }
    final lastSyncAt = await repository.lastSyncAt();
    if (sessionGeneration != _sessionGeneration) {
      return;
    }
    _assignments
      ..clear()
      ..addAll(merged);
    _lastSyncAt = lastSyncAt;
    await _afterAssignmentsChanged();
    if (sessionGeneration != _sessionGeneration) {
      return;
    }
    if (partial) {
      final names = [
        if (failedPrefixes.contains('cx:')) '学习通课程活动和作业',
        if (failedPrefixes.contains(Assignment.examListPrefix)) '学习通考试列表',
        if (failedPrefixes.contains('snzl:')) '数你最灵作业',
        if (failedPrefixes.isEmpty) '部分学习通课程',
      ];
      _error = '部分平台同步失败（${names.join('、')}），已保留对应的本地记录。';
    }
  }

  Future<void> _refreshChaoxingSession(int sessionGeneration) {
    if (sessionGeneration != _sessionGeneration) return Future.value();
    final current = _chaoxingRefresh;
    if (current != null) return current;
    late Future<void> operation;
    operation = _performChaoxingRefresh(sessionGeneration).whenComplete(() {
      if (identical(_chaoxingRefresh, operation)) _chaoxingRefresh = null;
    });
    _chaoxingRefresh = operation;
    return operation;
  }

  Future<void> _performChaoxingRefresh(int sessionGeneration) async {
    final account = _account ?? await sessionStore.readChaoxingAccount();
    final password = await sessionStore.readChaoxingPassword();
    if (sessionGeneration != _sessionGeneration ||
        account == null ||
        account.trim().isEmpty ||
        password == null ||
        password.isEmpty) {
      return;
    }
    final result = await chaoxingClient.login(
      account: account,
      password: password,
    );
    if (!result.success) {
      throw StateError(result.message ?? '登录失败');
    }
    if (sessionGeneration != _sessionGeneration) {
      return;
    }
    _account = account;
    if (result.displayName != null || result.avatarUrl != null) {
      final displayName = result.displayName ??
          _chaoxingDisplayName ??
          await sessionStore.readChaoxingDisplayName();
      final avatarUrl = result.avatarUrl ??
          _chaoxingAvatarUrl ??
          await sessionStore.readChaoxingAvatarUrl();
      await _writeLocal(() async {
        if (sessionGeneration != _sessionGeneration) return;
        await sessionStore.saveChaoxingAccount(
            account: account,
            password: password,
            displayName: displayName,
            avatarUrl: avatarUrl);
        if (sessionGeneration != _sessionGeneration) return;
        _chaoxingDisplayName = displayName;
        _chaoxingAvatarUrl = avatarUrl;
        unawaited(loadProfileAvatar());
      });
    }
  }

  Future<void> _refreshShuniZuilingSession(int sessionGeneration) async {
    final account =
        _shuniZuilingAccount ?? await sessionStore.readShuniZuilingAccount();
    final password = await sessionStore.readShuniZuilingPassword();
    final schoolCode = _shuniZuilingSchoolCode ??
        await sessionStore.readShuniZuilingSchoolCode();
    if (sessionGeneration != _sessionGeneration ||
        account == null ||
        account.trim().isEmpty ||
        password == null ||
        password.isEmpty ||
        schoolCode == null ||
        schoolCode.trim().isEmpty) {
      return;
    }
    final result = await shuniZuilingClient.login(
      schoolUserLocalId: account,
      password: password,
      schoolCode: schoolCode,
    );
    if (!result.success) {
      throw StateError(result.message ?? '数你最灵登录失败');
    }
    if (sessionGeneration != _sessionGeneration) {
      return;
    }
  }

  String? get _shuniZuilingStudentId {
    final account = _shuniZuilingAccount;
    final schoolCode = _shuniZuilingSchoolCode;
    if (account == null ||
        account.trim().isEmpty ||
        schoolCode == null ||
        schoolCode.trim().isEmpty) {
      return null;
    }
    return '${schoolCode.trim()}-${account.trim()}';
  }

  Future<int> _loadAutoSyncIntervalMinutes() async {
    final prefs = await SharedPreferences.getInstance();
    return normalizeAutoSyncIntervalMinutes(
      prefs.getInt(_autoSyncIntervalKey) ?? defaultAutoSyncIntervalMinutes,
    );
  }

  void _restartAutoSyncTimer() {
    _autoSyncTimer?.cancel();
    _autoSyncTimer = null;
    if (!_authenticated || _autoSyncIntervalMinutes <= 0) {
      return;
    }
    _autoSyncTimer = Timer.periodic(
      Duration(minutes: _autoSyncIntervalMinutes),
      (_) => unawaited(runDueAutoSync()),
    );
  }

  static int normalizeAutoSyncIntervalMinutes(int minutes) {
    if (minutes <= 0) {
      return 0;
    }
    if (minutes > 1440) {
      return 1440;
    }
    return minutes;
  }

  Future<void> _run(Future<void> Function() action) async {
    final token = Object();
    _busyActions.add(token);
    _error = null;
    notifyListeners();
    try {
      await action();
    } catch (error) {
      if (_busyActions.contains(token)) _error = _friendlyError(error);
    } finally {
      _busyActions.remove(token);
      notifyListeners();
    }
  }

  // Serialize local commits, including their notification and widget updates.
  // Network requests stay outside the queue so sign-out can invalidate them immediately.
  Future<void> _writeLocal(Future<void> Function() action) {
    final write = _pendingWrite.then((_) => action());
    _pendingWrite =
        write.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return write;
  }

  String _friendlyError(Object error) {
    final raw = error.toString().replaceFirst('Bad state: ', '');
    if (raw.contains('SocketException') ||
        raw.contains('Failed host lookup') ||
        raw.contains('Connection') ||
        raw.contains('timeout')) {
      return '作业刷新失败，请检查网络后再试。';
    }
    if (raw.contains('没有获取到作业')) {
      return '暂时没有刷新到作业。如果你确认平台里有未完成作业，请稍后再试。';
    }
    if (raw.contains('登录失败')) {
      return '登录失败，请检查账号和密码。';
    }
    if (raw.contains('同步失败')) {
      return '平台数据同步失败，请稍后在同步页重试。';
    }
    return raw.isEmpty ? '操作没有完成，请稍后再试。' : raw;
  }

  @override
  void dispose() {
    _deadlineTimer?.cancel();
    _autoSyncTimer?.cancel();
    profileAvatar.dispose();
    super.dispose();
  }
}

class _AssignmentSyncSource {
  const _AssignmentSyncSource({
    required this.prefix,
    required this.refresh,
    required this.fetch,
  });

  final String prefix;
  final Future<void> Function() refresh;
  final Future<List<Assignment>> Function() fetch;
}

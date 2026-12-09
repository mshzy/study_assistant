import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/date_symbol_data_local.dart';

import 'src/app/app_deep_links.dart';
import 'src/app/app_platform_capabilities.dart';
import 'src/app/app_shell.dart';
import 'src/app/app_update_download_dialog.dart';
import 'src/features/assignment_detail_screen.dart';
import 'src/features/assignment_list_screen.dart';
import 'src/features/calendar_screen.dart';
import 'src/features/exam_screen.dart';
import 'src/features/timetable_screen.dart';
import 'src/features/login_screen.dart';
import 'src/features/profile_screen.dart';
import 'src/features/reminder_settings_screen.dart';
import 'src/features/stats_screen.dart';
import 'src/features/sync_status_screen.dart';
import 'src/services/app_update_service.dart';
import 'src/services/external_link_service.dart';
import 'src/app/app_version.dart';
import 'src/services/assignment_store.dart';
import 'src/services/local_notification_service.dart';
import 'src/services/reminder_rule_store.dart';
import 'src/services/secure_session_store.dart';
import 'src/services/widget_snapshot_service.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await initializeDateFormatting('zh_CN');

  final sessionStore = SecureSessionStore();
  final notificationService = LocalNotificationService();
  final widgetSnapshotService = WidgetSnapshotService();
  final reminderRuleStore = ReminderRuleStore();

  final assignmentStore = AssignmentStore(
    sessionStore: sessionStore,
    notificationService: notificationService,
    widgetSnapshotService: widgetSnapshotService,
    reminderRuleStore: reminderRuleStore,
  );

  await notificationService.initializeSafely();
  try {
    await assignmentStore.restoreSession();
  } catch (error, stack) {
    // A restored secure-storage key can be invalid after device migration.
    // Start with a clean unauthenticated state instead of leaving the app on
    // the splash screen.
    debugPrint('[SessionRestore] failed: $error');
    debugPrint('$stack');
  }

  runApp(StudyAssistantApp(
    assignmentStore: assignmentStore,
    notificationService: notificationService,
  ));
}

class StudyAssistantApp extends StatefulWidget {
  const StudyAssistantApp({
    super.key,
    required this.assignmentStore,
    required this.notificationService,
    this.updateService,
  });

  final AssignmentStore assignmentStore;
  final LocalNotificationService notificationService;
  final AppUpdateService? updateService;

  @override
  State<StudyAssistantApp> createState() => _StudyAssistantAppState();
}

class _StudyAssistantAppState extends State<StudyAssistantApp>
    with WidgetsBindingObserver {
  AssignmentStore get assignmentStore => widget.assignmentStore;
  final _navigatorKey = GlobalKey<NavigatorState>();
  late final GoRouter _router;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _router = _buildRouter();
    widget.notificationService.setPayloadHandler(_handleNotificationPayload);
    if (AppPlatformCapabilities.supportsApkUpdates(defaultTargetPlatform)) {
      WidgetsBinding.instance
          .addPostFrameCallback((_) => _checkUpdateOnStartup());
    }
  }

  Future<void> _checkUpdateOnStartup() async {
    debugPrint(
        '[UpdateCheck] _checkUpdateOnStartup START, version=${AppVersion.name}');
    for (var attempt = 0; attempt < 2; attempt++) {
      try {
        debugPrint('[UpdateCheck] Attempt $attempt...');
        final update =
            await (widget.updateService ?? AppUpdateService()).checkForUpdate(
          currentVersionName: AppVersion.name,
          currentVersionCode: AppVersion.code,
        );
        debugPrint('[UpdateCheck] checkForUpdate result: $update');
        if (update == null || !mounted) return;
        _showUpdateDialog(update);
        return;
      } catch (e, stack) {
        debugPrint('[UpdateCheck] Attempt $attempt failed: $e');
        debugPrint('[UpdateCheck] Stack: $stack');
        if (attempt < 1) {
          await Future.delayed(const Duration(seconds: 3));
        }
      }
    }
  }

  void _showUpdateDialog(AppUpdateInfo update) {
    if (!mounted) return;
    final navigatorContext = _navigatorKey.currentContext;
    if (navigatorContext == null) return;
    showDialog<void>(
      context: navigatorContext,
      builder: (ctx) => AlertDialog(
        title: const Text('发现新版本'),
        content:
            Text('v${update.versionName} 已发布，是否更新？\n\n${update.releaseNotes}'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('稍后'),
          ),
          FilledButton(
            onPressed: () {
              Navigator.of(ctx).pop();
              _downloadAndInstall(update);
            },
            child: const Text('立即更新'),
          ),
        ],
      ),
    );
  }

  Future<void> _downloadAndInstall(AppUpdateInfo update) async {
    final navigatorContext = _navigatorKey.currentContext;
    if (navigatorContext == null) return;

    final file = await showDialog<File>(
      context: navigatorContext,
      barrierDismissible: false,
      builder: (_) => AppUpdateDownloadDialog(
        download: (onProgress) =>
            (widget.updateService ?? AppUpdateService()).downloadApk(
          update,
          onProgress: onProgress,
        ),
      ),
    );
    if (file == null || !mounted) {
      return;
    }
    try {
      final success = await ExternalLinkService().installApk(file.path);
      final mc = _navigatorKey.currentContext;
      if (!success && mc != null && mc.mounted) {
        ScaffoldMessenger.of(mc).showSnackBar(
          const SnackBar(
              content: Text(
                  '\u65e0\u6cd5\u6253\u5f00\u7cfb\u7edf\u5b89\u88c5\u5668')),
        );
      }
    } catch (_) {
      final mc = _navigatorKey.currentContext;
      if (mc != null && mc.mounted) {
        ScaffoldMessenger.of(mc).showSnackBar(
          const SnackBar(
              content: Text(
                  '\u65e0\u6cd5\u6253\u5f00\u7cfb\u7edf\u5b89\u88c5\u5668')),
        );
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.notificationService.setPayloadHandler(null);
    _router.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      assignmentStore.refreshAgendaTime();
      unawaited(assignmentStore.loadProfileAvatar());
      assignmentStore.runDueAutoSync();
    }
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp.router(
      title: '学习通作业提醒',
      debugShowCheckedModeBanner: false,
      theme: StudyAssistantTheme.light,
      routerConfig: _router,
    );
  }

  GoRouter _buildRouter() {
    return GoRouter(
      navigatorKey: _navigatorKey,
      refreshListenable: assignmentStore,
      initialLocation:
          assignmentStore.isAuthenticated ? '/assignments' : '/login',
      routes: [
        GoRoute(
          path: '/login',
          builder: (_, state) => LoginScreen(
            store: assignmentStore,
            addPlatformMode: state.uri.queryParameters['addPlatform'] == '1',
          ),
        ),
        ShellRoute(
          builder: (_, __, child) => AppShell(
            assignmentStore: assignmentStore,
            child: child,
          ),
          routes: [
            GoRoute(
              path: '/assignments',
              builder: (_, __) => AssignmentListScreen(store: assignmentStore),
            ),
            GoRoute(
              path: '/assignments/:id',
              builder: (_, state) => AssignmentDetailScreen(
                store: assignmentStore,
                assignmentId: state.pathParameters['id']!,
              ),
            ),
            GoRoute(
              path: '/calendar',
              builder: (_, __) => CalendarScreen(store: assignmentStore),
              routes: [
                GoRoute(
                  path: 'exams',
                  builder: (_, __) => ExamScreen(store: assignmentStore),
                ),
                GoRoute(
                  path: 'timetable',
                  builder: (_, __) => TimetableScreen(
                    key: ValueKey(assignmentStore.chaoxingAccount),
                    store: assignmentStore,
                  ),
                ),
              ],
            ),
            GoRoute(
              path: '/stats',
              builder: (_, __) => StatsScreen(store: assignmentStore),
            ),
            GoRoute(
              path: '/sync',
              builder: (_, __) => SyncStatusScreen(store: assignmentStore),
            ),
            GoRoute(
              path: '/reminders',
              builder: (_, __) => ReminderSettingsScreen(
                assignmentStore: assignmentStore,
              ),
            ),
            GoRoute(
              path: '/profile',
              builder: (_, __) => ProfileScreen(store: assignmentStore),
            ),
          ],
        ),
      ],
      redirect: (_, state) {
        final normalizedLocation =
            AppDeepLinks.normalizeIncomingLocation(state.uri);
        if (normalizedLocation != null) {
          return normalizedLocation;
        }

        final loggedIn = assignmentStore.isAuthenticated;
        final loggingIn = state.matchedLocation == '/login';
        final addingPlatform =
            loggingIn && state.uri.queryParameters['addPlatform'] == '1';
        if (!loggedIn && !loggingIn) {
          return '/login';
        }
        if (loggedIn && loggingIn && !addingPlatform) {
          return '/assignments';
        }
        return null;
      },
    );
  }

  void _handleNotificationPayload(String payload) {
    final location = AppDeepLinks.normalizeIncomingLocation(
      Uri.parse(payload),
    );
    if (location != null) {
      _router.go(location);
    }
  }
}

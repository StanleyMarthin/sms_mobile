/*
Tujuan: Entry point aplikasi mobile SM Workshop dan inisialisasi runtime global.
Caller: Android/iOS Flutter runner.
Dependensi: DI, router, SessionManager, FCMService, NotificationInboxService, AppTheme.
Main Functions: main(), initializeAppRuntime(), initFcmOrExit(), SmWorkshopApp.
Side Effects: Init session lokal, FCM permission/token, notification inbox, wakelock, runApp.
*/

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import 'core/di/injection.dart';
import 'core/constants/app_colors.dart';
import 'core/presentation/connectivity_guard.dart';
import 'core/router/app_router.dart';
import 'core/services/connectivity_monitor.dart';
import 'core/services/fcm_service.dart';
import 'core/services/notification_inbox_service.dart';
import 'core/session/session_manager.dart';
import 'core/theme/app_theme.dart';
import 'core/theme/theme_controller.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  initDependencies();
  runApp(const SmWorkshopApp());
}

Future<void> initializeAppRuntime() async {
  await initializeDateFormatting('id_ID', null);
  await sl<SessionManager>().init();
  await ThemeController.load();
  await sl<NotificationInboxService>().init();
  await sl<ConnectivityMonitor>().init();
  unawaited(_startPostRenderServices());
}

Future<void> _startPostRenderServices() async {
  await initFcmOrExit(
    init: () => FCMService().init(),
    exit: SystemNavigator.pop,
  );
  unawaited(WakelockPlus.enable());
}

@visibleForTesting
Future<void> initFcmOrExit({
  required Future<void> Function() init,
  required Future<void> Function() exit,
}) async {
  try {
    await init();
  } catch (e) {
    if (e == 'NOTIFICATION_PERMISSION_DENIED') {
      await exit();
    }
  }
}

class SmWorkshopApp extends StatefulWidget {
  const SmWorkshopApp({
    super.key,
    this.initializeRuntime = initializeAppRuntime,
  });

  final Future<void> Function() initializeRuntime;

  @override
  State<SmWorkshopApp> createState() => _SmWorkshopAppState();
}

class _SmWorkshopAppState extends State<SmWorkshopApp> {
  late final _router = createRouter(initializeRuntime: _initializeRuntime);
  Future<void>? _runtime;

  Future<void> _initializeRuntime() async {
    try {
      await (_runtime ??= widget.initializeRuntime());
    } catch (_) {
      _runtime = null;
      rethrow;
    }
  }

  @override
  void dispose() {
    _router.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<String>(
      valueListenable: ThemeController.mode,
      builder: (context, _, __) {
        final brightness =
            WidgetsBinding.instance.platformDispatcher.platformBrightness;
        AppColors.isLight = ThemeController.effectiveIsLight(brightness);
        return MaterialApp.router(
          title: 'Stanley Marthin System',
          debugShowCheckedModeBanner: false,
          theme: buildAppTheme(),
          darkTheme: buildAppTheme(),
          themeMode: ThemeController.themeMode,
          routerConfig: _router,
          builder: (context, child) =>
              ConnectivityGuard(child: child ?? const SizedBox.shrink()),
        );
      },
    );
  }
}

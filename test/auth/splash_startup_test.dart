/*
Tujuan: Mengunci opening sebelum bootstrap siap, ending cepat dan retry startup.
Caller: Flutter test runner.
Dependensi: SplashPage, GoRouter, SessionManager dan AuthBloc tanpa HTTP.
Main Functions: main().
Side Effects: Membaca/menulis storage in-memory pada fixture.
*/
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart';
import 'package:go_router/go_router.dart';
import 'package:sm_system/core/di/injection.dart';
import 'package:sm_system/core/errors/failures.dart';
import 'package:sm_system/core/session/session_manager.dart';
import 'package:sm_system/core/services/connectivity_monitor.dart';
import 'package:sm_system/core/router/app_router.dart' as navigation;
import 'package:sm_system/core/theme/theme_controller.dart';
import 'package:sm_system/main.dart' as app;
import 'package:sm_system/features/auth/domain/entities/device_init_result.dart';
import 'package:sm_system/features/auth/domain/entities/login_result.dart';
import 'package:sm_system/features/auth/domain/repositories/auth_repository.dart';
import 'package:sm_system/features/auth/domain/usecases/device_init_usecase.dart';
import 'package:sm_system/features/auth/domain/usecases/login_usecase.dart';
import 'package:sm_system/features/auth/presentation/bloc/auth_bloc.dart';
import 'package:sm_system/features/auth/presentation/pages/splash_page.dart';
import 'package:sm_system/features/auth/presentation/widgets/stanley_intro.dart';

class _Storage {
  final values = <String, String>{SessionManager.keyToken: 'restored-session'};
  Future<String?> read({required String key}) async => values[key];
  Future<void> write({required String key, required String value}) async {
    values[key] = value;
  }
}

class _NoAuthCalls implements AuthRepository {
  @override
  Future<Either<Failure, DeviceInitResult>> deviceInit({
    required Map<String, dynamic> deviceInfo,
  }) => throw StateError('Logged-in startup must not call device init');
  @override
  Future<Either<Failure, LoginResult>> login({
    required String employeeId,
    required String password,
    String? fcmToken,
  }) => throw StateError('Startup must not call login');
}

GoRouter router(Future<void> Function() initialize) => GoRouter(
  initialLocation: '/splash',
  routes: [
    GoRoute(
      path: '/splash',
      builder: (_, _) => SplashPage(initializeRuntime: initialize),
    ),
    GoRoute(
      path: '/home',
      builder: (_, _) => const Scaffold(body: Text('Home ready')),
    ),
    GoRoute(
      path: '/login',
      builder: (_, _) => const Scaffold(body: Text('Login ready')),
    ),
  ],
);

void main() {
  late SessionManager session;
  setUp(() {
    session = SessionManager(storage: _Storage());
    sl.registerSingleton<SessionManager>(session);
    sl.registerFactory<AuthBloc>(
      () => AuthBloc(
        deviceInitUseCase: DeviceInitUseCase(repository: _NoAuthCalls()),
        loginUseCase: LoginUseCase(repository: _NoAuthCalls()),
      ),
    );
  });
  tearDown(sl.reset);

  testWidgets(
    'app keeps one startup across theme changes and splash reentry, while failures can retry',
    (tester) async {
      sl.registerSingleton<ConnectivityMonitor>(ConnectivityMonitor());
      await session.setDeviceAttestation(
        tempToken: 'existing-temp',
        deviceId: 'device',
      );
      final ready = Completer<void>();
      var starts = 0;
      await tester.pumpWidget(
        app.SmWorkshopApp(
          initializeRuntime: () async {
            if (++starts == 1) throw StateError('Temporary startup failure');
            await ready.future;
          },
        ),
      );
      await tester.pump();
      expect(find.text('Coba Lagi'), findsOneWidget);
      await tester.tap(find.text('Coba Lagi'));
      await tester.pump();
      expect(starts, 2);
      ThemeController.mode.value = 'light';
      await tester.pump();
      expect(starts, 2);
      navigation.appRouter.go('/login');
      await tester.pumpAndSettle();
      navigation.appRouter.go('/splash');
      await tester.pump();
      expect(starts, 2);
      await tester.pumpWidget(const SizedBox());
      ready.complete();
      await tester.pump();
      ThemeController.mode.value = 'system';
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'render opening before runtime completes then finish and navigate once',
    (tester) async {
      final ready = Completer<void>();
      final routes = router(() async {
        await ready.future;
        await session.init();
      });
      await tester.pumpWidget(MaterialApp.router(routerConfig: routes));
      await tester.pump(const Duration(seconds: 2));
      expect(find.byType(StanleyIntro), findsOneWidget);
      expect(find.text('Home ready'), findsNothing);
      ready.complete();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 450));
      await tester.pumpAndSettle();
      expect(find.text('Home ready'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      routes.dispose();
    },
  );

  testWidgets(
    'startup error exposes an accessible retry and successful retry enters home',
    (tester) async {
      var attempts = 0;
      final routes = router(() async {
        if (++attempts == 1) throw StateError('Storage unavailable');
        await session.init();
      });
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp.router(
          routerConfig: routes,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(2)),
            child: child!,
          ),
        ),
      );
      await tester.pump();
      expect(find.text('Coba Lagi'), findsOneWidget);
      expect(
        tester.getSize(find.widgetWithText(OutlinedButton, 'Coba Lagi')).height,
        greaterThanOrEqualTo(44),
      );
      await tester.ensureVisible(find.text('Coba Lagi'));
      await tester.tap(find.text('Coba Lagi'));
      await tester.pumpAndSettle();
      expect(attempts, 2);
      expect(find.text('Home ready'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      routes.dispose();
    },
  );

  testWidgets(
    'disposing during startup does not navigate or update a dead page',
    (tester) async {
      final ready = Completer<void>();
      final routes = router(() => ready.future);
      await tester.pumpWidget(MaterialApp.router(routerConfig: routes));
      await tester.pumpWidget(const SizedBox());
      ready.complete();
      await tester.pump(const Duration(seconds: 10));
      expect(tester.takeException(), isNull);
      routes.dispose();
    },
  );
}

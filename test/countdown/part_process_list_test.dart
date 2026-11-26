/*
Tujuan: Menguji daftar proses Part, pembatasan KD, resolusi ID, dan state pemuatan.
Caller: flutter test.
Dependensi: PartProcessList, CountdownRepository, SessionManager.
Main Functions: main.
Side Effects: Tidak ada; memakai repository dan storage memory.
*/

import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sm_system/core/constants/app_colors.dart';
import 'package:sm_system/core/di/injection.dart';
import 'package:sm_system/core/session/session_manager.dart';
import 'package:sm_system/core/network/api_client.dart';
import 'package:sm_system/features/countdown/domain/entities/countdown_entities.dart';
import 'package:sm_system/features/countdown/domain/repositories/countdown_repository.dart';
import 'package:sm_system/features/countdown/presentation/widgets/part_process_list.dart';
import 'package:sm_system/features/countdown/presentation/widgets/countdown_detail_sheet.dart';
import 'package:sm_system/features/job_plan/domain/repositories/job_plan_repository.dart';
import 'package:sm_system/features/pr/presentation/pages/pr_detail_page.dart';
import 'package:sm_system/features/wov/presentation/pages/wov_detail_page.dart';

class _Storage {
  Future<String?> read({required String key}) async => null;
  Future<void> write({required String key, required String value}) async {}
  Future<void> delete({required String key}) async {}
}

class _Repository implements CountdownRepository {
  int calls = 0;
  Object? error;
  Completer<MasterPanelDetail>? completer;
  final requests = <String>[];
  final jobRequests = <String>[];
  List<CountdownJobdesc> jobs = [_job('same-name-wrong-id'), _job('cd-own')];

  @override
  Future<List<CountdownUnit>> getUnits({
    required String? role,
    required String? division,
  }) async => [
    CountdownUnit(
      carId: '220S',
      unitName: 'MB 220S',
      owner: 'Owner',
      progress: 50,
      status: 'ACTIVE',
      division: 'Interior',
    ),
  ];

  @override
  Future<List<CountdownJobdesc>> getJobdescs({
    required String carId,
    required int divisionId,
    required int panelId,
    String? search,
    String? status,
    bool plannable = false,
  }) async {
    jobRequests.add('$carId/$divisionId/$panelId/plannable=$plannable');
    return jobs;
  }

  @override
  Future<MasterPanelDetail> getMasterPanelDetail({
    required String unitId,
    required int panelId,
  }) async {
    calls++;
    requests.add('$unitId/$panelId');
    if (error != null) throw error!;
    return completer?.future ?? _detail();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _JobPlans implements JobPlanRepository {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Adapter implements HttpClientAdapter {
  final requests = <RequestOptions>[];
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    final wov = options.path.contains('/wov/');
    return ResponseBody.fromString(
      jsonEncode({
        'success': true,
        'data': {
          'reqId': wov ? 'wov-exact' : 'pr-exact',
          'pr_number': 'PR/001',
          'wov_number': 'WOV/001',
          'acc_tracking': 'APPROVED',
          'status': 'OPEN',
          'items': [],
        },
      }),
      200,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

CountdownJobdesc _job(String id) => CountdownJobdesc(
  id: id,
  carId: '220S',
  divisionId: '12',
  panelName: 'Fog Lamp',
  sectionName: 'BODY',
  jobdesc: 'Pekerjaan sendiri',
  taskCategory: 'MAIN',
  progress: 100,
  status: 'DONE',
  targetHoursInitial: 4,
  timeExtensionHours: 0,
  targetHoursRevised: 4,
  totalActualHours: 4,
  remainingHours: 0,
  startDate: '2026-11-03',
  deadlineDate: '2026-11-03',
  qcLastStatus: null,
  qcValidationStatus: null,
  qcResultStatus: null,
  qcEstimatedReworkHours: null,
  qcReworkDeadlineDate: null,
  qcAdvisorNotes: null,
);

MasterPanelDetail _detail({
  bool wovAllowed = false,
  bool legacyAccess = false,
  bool includeWo = false,
}) => MasterPanelDetail(
  id: 11,
  name: 'Harness Fog Lamp',
  componentName: 'BODY',
  panelName: 'Fog Lamp',
  partNumber: null,
  qty: 1,
  initialCondition: 'RESTORE',
  currentStatus: 'WAITING',
  notes: null,
  images: [],
  countdownCount: 3,
  countdownActivities: [
    MasterPanelCountdownActivity(
      id: 'cd-own',
      label: 'Pekerjaan sendiri',
      status: 'PLAN',
      divisionId: 12,
      divisionName: 'Interior',
      canOpen: legacyAccess ? null : true,
    ),
    MasterPanelCountdownActivity(
      id: 'cd-other',
      label: 'Pekerjaan divisi lain',
      status: 'DONE',
      divisionId: 3,
      divisionName: 'Body',
      canOpen: legacyAccess ? null : false,
      blockedReason: 'Divisi lain',
    ),
    MasterPanelCountdownActivity(
      id: 'cd-child',
      label: 'Pekerjaan sub divisi',
      status: 'PLAN',
      divisionId: 121,
      divisionName: 'Interior team',
      canOpen: legacyAccess ? null : true,
    ),
  ],
  prActivities: [
    MasterPanelPrActivity(
      reqId: 'pr-exact',
      prNumber: 'PR/001',
      accTracking: 'APPROVED',
      status: 'OPEN',
      priority: 'NORMAL',
      qty: 1,
      divisionId: 12,
      divisionName: 'Interior',
      canOpen: legacyAccess ? null : true,
    ),
  ],
  woActivities: [
    if (includeWo)
      MasterPanelWoActivity(
        reqId: 'wo-legacy',
        woNumber: 'WO/001',
        status: 'OPEN',
        jobDetail: 'Existing WO',
      ),
  ],
  wovActivities: [
    MasterPanelWovActivity(
      reqId: 'wov-exact',
      wovNumber: 'WOV/001',
      accTracking: 'PENDING',
      status: 'OPEN',
      vendorName: 'Vendor',
      itemName: 'Harness',
      divisionId: 3,
      divisionName: 'Body',
      canOpen: legacyAccess ? null : wovAllowed,
      blockedReason: wovAllowed ? null : 'Divisi lain',
    ),
  ],
);

void main() {
  late _Repository repository;

  setUp(() async {
    await sl.reset();
    final session = SessionManager(storage: _Storage());
    await session.login(
      token: 'test',
      refreshToken: 'test',
      userId: 'kd',
      employeeId: 'kd',
      fullName: 'KD',
      role: 'kd',
      divisionName: 'Interior',
      divisionId: 12,
      jabatan: 'KD',
      mobileEnabled: true,
      permissions: [Perms.countdownDetailView, Perms.prView, Perms.vendorView],
      accessBucket: 'KD',
      managedDivisionIds: [12],
    );
    sl.registerSingleton<SessionManager>(session);
    sl.registerSingleton<JobPlanRepository>(_JobPlans());
    repository = _Repository();
  });

  tearDown(() async {
    AppColors.isLight = false;
    await sl.reset();
  });

  testWidgets('all divisions stay visible; server scope locks foreign rows', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: PartProcessList(
              unitId: '220S',
              detail: _detail(),
              repository: repository,
            ),
          ),
        ),
      ),
    );
    expect(find.text('Pekerjaan sendiri'), findsOneWidget);
    expect(find.text('Pekerjaan divisi lain'), findsOneWidget);
    expect(find.text('Pekerjaan sub divisi'), findsOneWidget);
    expect(find.textContaining('Interior team'), findsOneWidget);
    expect(find.text('Divisi lain'), findsNWidgets(2));
    expect(
      tester
          .widget<InkWell>(find.byKey(const ValueKey('process-jobdesc-cd-own')))
          .onTap,
      isNotNull,
    );
    expect(
      tester
          .widget<InkWell>(
            find.byKey(const ValueKey('process-jobdesc-cd-child')),
          )
          .onTap,
      isNotNull,
    );
    expect(
      tester
          .widget<InkWell>(
            find.byKey(const ValueKey('process-jobdesc-cd-other')),
          )
          .onTap,
      isNull,
    );
    expect(
      tester
          .widget<InkWell>(find.byKey(const ValueKey('process-wov-wov-exact')))
          .onTap,
      isNull,
    );
    await tester.tap(find.byKey(const ValueKey('process-jobdesc-cd-other')));
    expect(repository.requests, isEmpty);
  });

  testWidgets('unpromoted Part does not fetch operational detail', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PartProcessSection(
            unitId: '220S',
            panelId: null,
            repository: repository,
          ),
        ),
      ),
    );
    expect(find.text('Belum ada proses terkait.'), findsOneWidget);
    expect(repository.calls, 0);
  });

  testWidgets(
    'allowed Jobdesc tap opens exact completed ID; same name is ignored',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: PartProcessList(
                unitId: '220S',
                detail: _detail(),
                repository: repository,
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.byKey(const ValueKey('process-jobdesc-cd-own')));
      await tester.pumpAndSettle();
      final sheet = tester.widget<CountdownDetailSheet>(
        find.byType(CountdownDetailSheet),
      );
      expect(sheet.item.id, 'cd-own');
      expect(sheet.item.status, 'DONE');
      expect(sheet.unit.carId, '220S');
      expect(repository.jobRequests, ['220S/12/11/plannable=false']);
      expect(find.text('Buat Job Plan'), findsNothing);
    },
  );

  testWidgets(
    'missing exact Jobdesc reports failure without opening same-name record',
    (tester) async {
      repository.jobs = [_job('same-name-wrong-id')];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: PartProcessList(
                unitId: '220S',
                detail: _detail(),
                repository: repository,
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.byKey(const ValueKey('process-jobdesc-cd-own')));
      await tester.pumpAndSettle();
      expect(find.byType(CountdownDetailSheet), findsNothing);
      expect(find.byType(SnackBar), findsOneWidget);
    },
  );

  testWidgets(
    'keyboard skips locked rows, opens exact ID and dismisses detail',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: PartProcessList(
                unitId: '220S',
                detail: _detail(),
                repository: repository,
              ),
            ),
          ),
        ),
      );
      Key? focusedRow() => FocusManager.instance.primaryFocus?.context
          ?.findAncestorWidgetOfExactType<InkWell>()
          ?.key;
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      expect(focusedRow(), const ValueKey('process-jobdesc-cd-own'));
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      expect(focusedRow(), const ValueKey('process-jobdesc-cd-child'));
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pump();
      expect(focusedRow(), const ValueKey('process-jobdesc-cd-own'));
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<CountdownDetailSheet>(find.byType(CountdownDetailSheet))
            .item
            .id,
        'cd-own',
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byType(CountdownDetailSheet), findsNothing);
      expect(find.text('Pekerjaan divisi lain'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  for (final wov in [false, true]) {
    testWidgets(
      '${wov ? 'WOV' : 'PR'} tap opens exact request and sends session userId',
      (tester) async {
        final adapter = _Adapter();
        final dio = Dio()..httpClientAdapter = adapter;
        sl.registerSingleton<ApiClient>(
          ApiClient(sessionManager: sl(), dio: dio),
        );
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: PartProcessList(
                  unitId: '220S',
                  detail: _detail(wovAllowed: true),
                  repository: repository,
                ),
              ),
            ),
          ),
        );
        final key = ValueKey(
          wov ? 'process-wov-wov-exact' : 'process-pr-pr-exact',
        );
        await tester.ensureVisible(find.byKey(key));
        await tester.tap(find.byKey(key));
        await tester.pumpAndSettle();
        if (wov) {
          expect(
            tester.widget<WovDetailPage>(find.byType(WovDetailPage)).reqId,
            'wov-exact',
          );
        } else {
          expect(
            tester.widget<PrDetailPage>(find.byType(PrDetailPage)).reqId,
            'pr-exact',
          );
        }
        expect(
          adapter.requests.single.uri.path,
          endsWith(wov ? '/sm/wov/wov-exact' : '/sm/pr/pr-exact'),
        );
        expect(adapter.requests.single.queryParameters['userId'], 'kd');
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('legacy response requires module permission', (tester) async {
    final session = sl<SessionManager>();
    await session.login(
      token: 'test',
      refreshToken: 'test',
      userId: 'kd',
      employeeId: 'kd',
      fullName: 'KD',
      role: 'kd',
      divisionName: 'Interior',
      divisionId: 12,
      jabatan: 'KD',
      mobileEnabled: true,
      permissions: [],
      accessBucket: 'KD',
      managedDivisionIds: [12],
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: PartProcessList(
              unitId: '220S',
              detail: _detail(legacyAccess: true),
              repository: repository,
            ),
          ),
        ),
      ),
    );
    expect(
      tester
          .widget<InkWell>(find.byKey(const ValueKey('process-pr-pr-exact')))
          .onTap,
      isNull,
    );
    expect(
      tester
          .widget<InkWell>(find.byKey(const ValueKey('process-wov-wov-exact')))
          .onTap,
      isNull,
    );
    expect(
      tester
          .widget<InkWell>(find.byKey(const ValueKey('process-jobdesc-cd-own')))
          .onTap,
      isNull,
    );
  });

  testWidgets(
    'DB global scope opens legacy process rows independent of KD label',
    (tester) async {
      final session = sl<SessionManager>();
      await session.login(
        token: 'test',
        refreshToken: 'test',
        userId: 'kd',
        employeeId: 'kd',
        fullName: 'KD',
        role: 'kd',
        divisionName: 'Interior',
        divisionId: 12,
        jabatan: 'KD',
        mobileEnabled: true,
        permissions: [
          Perms.countdownDetailView,
          Perms.prView,
          Perms.vendorView,
          Perms.woView,
          Perms.viewAllUnits,
        ],
        accessBucket: 'KD',
        managedDivisionIds: [12],
        canViewAllUnits: true,
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: PartProcessList(
                unitId: '220S',
                detail: _detail(legacyAccess: true, includeWo: true),
                repository: repository,
              ),
            ),
          ),
        ),
      );
      expect(
        tester
            .widget<InkWell>(
              find.byKey(const ValueKey('process-jobdesc-cd-own')),
            )
            .onTap,
        isNotNull,
      );
      expect(
        tester
            .widget<InkWell>(
              find.byKey(const ValueKey('process-jobdesc-cd-other')),
            )
            .onTap,
        isNotNull,
      );
      expect(
        tester
            .widget<InkWell>(
              find.byKey(const ValueKey('process-jobdesc-cd-child')),
            )
            .onTap,
        isNotNull,
      );
      expect(
        tester
            .widget<InkWell>(
              find.byKey(const ValueKey('process-wov-wov-exact')),
            )
            .onTap,
        isNotNull,
      );
      expect(
        tester
            .widget<InkWell>(find.byKey(const ValueKey('process-wo-wo-legacy')))
            .onTap,
        isNotNull,
      );
    },
  );

  testWidgets('loading, failure, retry use exact unit and promoted panel ID', (
    tester,
  ) async {
    repository.error = StateError('offline');
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: PartProcessSection(
              unitId: '220S',
              panelId: 11,
              repository: repository,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Coba lagi'), findsOneWidget);
    repository.error = null;
    repository.completer = Completer<MasterPanelDetail>();
    await tester.tap(find.text('Coba lagi'));
    await tester.pump();
    expect(find.text('Memuat proses terkait...'), findsOneWidget);
    repository.completer!.complete(_detail());
    await tester.pumpAndSettle();
    expect(find.text('Pekerjaan sendiri'), findsOneWidget);
    expect(repository.requests, ['220S/11', '220S/11']);
  });

  for (final light in [false, true]) {
    for (final width in [320.0, 390.0]) {
      testWidgets('process rows fit $width with large text, light=$light', (
        tester,
      ) async {
        AppColors.isLight = light;
        tester.view.physicalSize = Size(width, 800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData(
              brightness: light ? Brightness.light : Brightness.dark,
            ),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: const TextScaler.linear(2)),
              child: child!,
            ),
            home: Scaffold(
              body: SingleChildScrollView(
                child: PartProcessList(
                  unitId: '220S',
                  detail: _detail(),
                  repository: repository,
                ),
              ),
            ),
          ),
        );
        expect(tester.takeException(), isNull);
        await tester.scrollUntilVisible(find.text('WOV/001'), 200);
        expect(tester.takeException(), isNull);
      });
    }
  }
}

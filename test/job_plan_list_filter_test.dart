/*
Tujuan: Mengunci flow mobile Job Plan agar UI lama tetap dipakai dan list read model tidak memanggil dropdown V2.
Caller: Flutter test runner.
Dependensi: JobPlanPage, JobPlanList, JobPlanRepository fake, JobPlanOptions.
Main Functions: main().
Side Effects: Tidak ada.
*/

import 'package:fpdart/fpdart.dart' as fp;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sm_system/core/widgets/duration_input.dart';
import 'package:sm_system/core/widgets/clock_time_input.dart';
import 'package:go_router/go_router.dart';
import 'package:sm_system/core/di/injection.dart';
import 'package:sm_system/core/errors/failures.dart';
import 'package:sm_system/core/session/session_manager.dart';
import 'package:sm_system/features/countdown/domain/entities/countdown_entities.dart';
import 'package:sm_system/features/countdown/domain/repositories/countdown_repository.dart';
import 'package:sm_system/features/job_plan/presentation/pages/job_plan_page.dart';
import 'package:sm_system/features/job_plan/presentation/widgets/supplemental_job_plan_button.dart';
import 'package:sm_system/features/job_plan/domain/entities/job_plan.dart';
import 'package:sm_system/features/job_plan/domain/entities/job_plan_options.dart';
import 'package:sm_system/features/job_plan/data/models/job_plan_api_model.dart';
import 'package:sm_system/features/job_plan/domain/repositories/job_plan_repository.dart';
import 'package:sm_system/features/job_plan/presentation/widgets/job_plan_list.dart';

class _FakeRepository implements JobPlanRepository {
  _FakeRepository({
    List<JobPlan>? operationalPlans,
    List<JobPlan>? approvalPlans,
    this.approvalPages,
    this.persistDraft = false,
  }) : operationalPlans = operationalPlans ?? [_defaultPlan()],
       approvalPlans = approvalPlans ?? const [];

  final bool persistDraft;
  final calls = <Map<String, String?>>[];
  final savedDrafts = <List<Map<String, dynamic>>>[];
  final submittedDrafts = <List<Map<String, dynamic>>>[];
  final approvalMutations = <Map<String, Object?>>[];
  final List<JobPlan> operationalPlans;
  final List<JobPlan> approvalPlans;
  final List<List<JobPlan>>? approvalPages;
  final approvalOffsets = <int>[];
  int optionCalls = 0;
  int dropdownUserCalls = 0;
  Object? nextSubmissionError;
  final requestedDivisions = <String>[];

  static JobPlan _defaultPlan() {
    return JobPlan(
      planId: 'PLAN-1',
      coreId: 'CORE-1',
      carId: 'UNIT-1',
      unitId: 'UNIT-1',
      divisionId: 'DIV-1',
      sourceType: 'COUNTDOWN',
      sourceRefId: 'CORE-1',
      unitName: 'MB220S',
      panelName: 'Door RH',
      assignedDivision: 'Interior',
      assignedUserId: 'EMP-1',
      assignedTo: 'Budi',
      description: 'Painting Door RH',
      countdownName: 'Painting Door RH',
      targetHours: 4,
      workDate: '2026-09-21',
      taskDate: '2026-09-21',
      startTime: '08:00',
      finishTime: '12:00',
      isOvertime: false,
      deadline: '',
      status: 'APPROVED',
      note: '',
      approvalState: 'APPROVED',
    );
  }

  @override
  Future<List<JobPlan>> getPlans() async => const [];

  @override
  Future<Map<String, dynamic>?> getDraft({required String userId}) async =>
      persistDraft && savedDrafts.isNotEmpty
      ? {'items': savedDrafts.last}
      : null;

  @override
  Future<List<Map<String, dynamic>>> getDropdownUsers({
    required String divisionId,
    String? search,
    int limit = 200,
  }) async {
    dropdownUserCalls++;
    requestedDivisions.add(divisionId);
    return const [
      {
        'id': 'EMP-1',
        'employee_id': 'EMP-1',
        'name': 'Budi',
        'full_name': 'Budi',
        'division_id': 1,
      },
    ];
  }

  @override
  Future<void> saveDraft({
    required String userId,
    required List<Map<String, dynamic>> items,
    required String sourceType,
    bool replaceItems = true,
    String? note,
  }) async {
    savedDrafts.add(items);
  }

  @override
  Future<List<String>> submitDraft({
    required String userId,
    required List<Map<String, dynamic>> items,
    required String sourceType,
    String? note,
  }) async {
    submittedDrafts.add(items);
    final failure = nextSubmissionError;
    nextSubmissionError = null;
    if (failure != null) throw failure;
    return ['PLAN-SUPPLEMENTAL'];
  }

  @override
  Future<fp.Either<Failure, Map<String, dynamic>>> getApprovalRaw({
    String? divisionId,
    String? unitId,
    String? taskDate,
    int limit = 100,
    int offset = 0,
  }) async {
    return const fp.Right({'items': <Map<String, dynamic>>[]});
  }

  @override
  Future<fp.Either<Failure, List<JobPlan>>> getApprovalQueue({
    String? divisionId,
    String? unitId,
    String? taskDate,
    int limit = 100,
    int offset = 0,
  }) async {
    approvalOffsets.add(offset);
    if (approvalPages != null) {
      final index = offset ~/ limit;
      return fp.Right(
        index < approvalPages!.length ? approvalPages![index] : <JobPlan>[],
      );
    }
    return fp.Right(approvalPlans);
  }

  @override
  Future<JobPlan> mutateApproval({
    required String planId,
    required String action,
    required CommandMetadata metadata,
    String? employeeId,
    String? taskDate,
    int? plannedStartMinute,
    int? plannedWorkMinutes,
    String? note,
    String? rejectReason,
  }) async {
    approvalMutations.add({
      'planId': planId,
      'action': action,
      'commandId': metadata.commandId,
      'expectedVersion': metadata.expectedVersion,
      'rejectReason': rejectReason,
    });
    return approvalPlans.firstWhere((plan) => plan.planId == planId);
  }

  @override
  Future<List<JobPlan>> listOperationalPlans({
    String view = 'browse',
    int page = 1,
    int limit = 20,
    String? unitId,
    String? employeeId,
    String? date,
    String? divisionId,
    String? approvalState,
    String? executionState,
  }) async {
    calls.add({
      'date': date,
      'divisionId': divisionId,
      'unitId': unitId,
      'employeeId': employeeId,
    });
    return operationalPlans;
  }

  @override
  Future<JobPlanOptions> getOptions({
    String? divisionId,
    String? unitId,
    String? coreId,
  }) async {
    optionCalls++;
    return const JobPlanOptions(
      divisions: [JobPlanOption(id: 'DIV-1', label: 'Interior')],
      units: [JobPlanOption(id: 'UNIT-1', label: 'MB220S')],
      employees: [JobPlanOption(id: 'EMP-1', label: 'Budi')],
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeCountdownRepository implements CountdownRepository {
  _FakeCountdownRepository({this.hours = 4, this.twoDivisions = false});
  final bool twoDivisions;
  final double hours;
  @override
  Future<List<CountdownUnit>> getUnits({
    required String? role,
    required String? division,
  }) async {
    return [
      CountdownUnit(
        carId: 'UNIT-1',
        unitName: 'MB220S',
        owner: 'Workshop',
        progress: 10,
        status: 'PROSES',
        division: 'Interior',
      ),
    ];
  }

  @override
  Future<List<CountdownDivision>> getDivisions(String carId) async {
    return [
      CountdownDivision(
        divisionId: 1,
        divisionName: 'Interior',
        code: 'INT',
        divisionProgress: 10,
      ),
      if (twoDivisions)
        CountdownDivision(
          divisionId: 2,
          divisionName: 'Electrical',
          code: 'ELE',
          divisionProgress: 0,
        ),
    ];
  }

  @override
  Future<List<CountdownSection>> getSections({
    required String carId,
    required int divisionId,
    String? search,
    String? status,
    bool plannable = false,
  }) async {
    return [
      CountdownSection(
        panelId: 10,
        sectionName: 'Door RH',
        section: 'Door',
        totalJobdesc: 1,
        totalRemainingHours: hours,
        totalTargetHours: hours,
        sectionProgress: 0,
        sectionStatus: 'PROSES',
      ),
    ];
  }

  @override
  Future<List<CountdownJobdesc>> getJobdescs({
    required String carId,
    required int divisionId,
    required int panelId,
    String? search,
    String? status,
    bool plannable = false,
  }) async {
    return [
      CountdownJobdesc(
        id: 'CORE-1',
        carId: 'UNIT-1',
        divisionId: '1',
        panelName: 'Door RH',
        sectionName: 'Door RH',
        jobdesc: 'Painting Door RH',
        taskCategory: 'MAIN',
        progress: 0,
        status: 'PROSES',
        targetHoursInitial: hours,
        timeExtensionHours: 0,
        targetHoursRevised: hours,
        totalActualHours: 0,
        remainingHours: hours,
        startDate: '2026-09-21',
        deadlineDate: '2026-09-30',
        qcLastStatus: null,
        qcValidationStatus: null,
        qcResultStatus: null,
        qcEstimatedReworkHours: null,
        qcReworkDeadlineDate: null,
        qcAdvisorNotes: null,
        availablePlanHours: hours,
      ),
    ];
  }

  @override
  Future<CountdownCreateOptions> getCountdownCreateOptions(
    String unitId,
  ) async {
    throw StateError('create flow must not call countdown options for PIC');
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _PlannerSession extends SessionManager {
  bool grantedCreate = true;
  @override
  String get scopeBasis => 'OWN_DIVISION';
  @override
  bool canAccessDivision(String? id) => id == '1';

  @override
  String? get employeeId => 'KD-1';
  @override
  String? get divisionName => 'Interior';
  @override
  String? get role => 'KETUA DIVISI';
  @override
  bool get isKdAccess => true;
  @override
  bool get mobileEnabled => true;
  @override
  bool hasPerm(String permission) => grantedCreate && permission == Perms.jobPlanCreate;
  @override
  bool hasAnyPerm(List<String> permissions) => permissions.any(hasPerm);
}

class _ManagementSession extends _PlannerSession {
  @override
  String get scopeBasis => 'ASSIGNED_UNITS';

  @override
  bool get isKdAccess => false;
  @override
  String? get accessBucket => 'KP';
  @override
  String? get rawRoleName => 'KP';
}

class _MemberSession extends _PlannerSession {
  @override
  String get scopeBasis => 'SELF_ONLY';

  @override
  String? get employeeId => 'EMP-1';
  @override
  bool get isKdAccess => false;
  @override
  bool get isFieldExecution => true;
  @override
  String? get accessBucket => 'FIELD';
  @override
  bool hasPerm(String permission) => permission == Perms.taskExecute;
}

class _AdvisorSession extends SessionManager {
  @override
  String? get employeeId => 'ADV-1';
  @override
  String? get divisionName => 'Interior';
  @override
  String? get role => 'ADVISOR';
  @override
  String? get accessBucket => 'ADV';
  @override
  bool get mobileEnabled => true;
  @override
  bool hasPerm(String permission) => permission == Perms.jobPlanReview;
  @override
  bool hasAnyPerm(List<String> permissions) => permissions.any(hasPerm);
}

JobPlan _v2ApprovalPlan() {
  return JobPlan(
    planId: 'v2-plan-1',
    availableActions: ['approve', 'reject'],
    coreId: 'CORE-1',
    carId: 'UNIT-1',
    unitId: 'UNIT-1',
    divisionId: 'DIV-1',
    sourceType: 'COUNTDOWN',
    sourceRefId: 'CORE-1',
    unitName: 'MB220S',
    panelName: 'Door RH',
    assignedDivision: 'Interior',
    assignedUserId: 'EMP-1',
    assignedTo: 'Budi',
    employeeId: 'EMP-1',
    employeeName: 'Budi',
    description: 'Painting Door RH',
    countdownName: 'Painting Door RH',
    targetHours: 4,
    workDate: '2026-09-21',
    taskDate: '2026-09-21',
    startTime: '08:00',
    finishTime: '12:00',
    isOvertime: false,
    deadline: '',
    status: 'PENDING_ADV',
    note: 'Cat warna sesuai sample',
    approvalState: 'DIVISION_REVIEW',
    version: 4,
    readSource: 'v2',
  );
}

void main() {
  testWidgets('supplemental entry validates reason on narrow screen', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    sl.registerSingleton<SessionManager>(_MemberSession());
    sl.registerSingleton<JobPlanRepository>(_FakeRepository());
    addTearDown(sl.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SupplementalJobPlanButton(
            date: DateTime(2026, 11, 14),
            onSubmitted: () {},
          ),
        ),
      ),
    );
    await tester.tap(find.text('Tambah jobdesc'));
    await tester.pumpAndSettle();
    expect(find.text('Jenis tugas'), findsNothing);
    expect(find.text('Sumber jobdesc'), findsOneWidget);
    await tester.tap(find.text('Lanjut'));
    await tester.pumpAndSettle();
    expect(find.text('Isi alasan perubahan tugas.'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('Batal'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
  });

  testWidgets('management supplemental Countdown can choose another division', (
    tester,
  ) async {
    final repository = _FakeRepository();
    sl.registerSingleton<JobPlanRepository>(repository);
    sl.registerSingleton<CountdownRepository>(
      _FakeCountdownRepository(twoDivisions: true),
    );
    sl.registerSingleton<SessionManager>(_ManagementSession());
    addTearDown(sl.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => openSupplementalJobPlanForm(
                context,
                initialDate: DateTime(2026, 11, 14),
                fromCountdown: true,
                reason: '[Peralihan] Arahan produksi',
              ),
              child: const Text('Buka'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Buka'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cari Unit Countdown'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('MB220S').last);
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('Pilih Divisi Tugas'), findsOneWidget);
    await tester.tap(find.text('Electrical'));
    await tester.pumpAndSettle();
    expect(repository.requestedDivisions, ['2']);
    expect(find.text('Divisi: Electrical'), findsOneWidget);
  });

  testWidgets('member can inspect submitted request status from Tasks entry', (
    tester,
  ) async {
    sl.registerSingleton<SessionManager>(_MemberSession());
    sl.registerSingleton<JobPlanRepository>(_FakeRepository());
    addTearDown(sl.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SupplementalJobPlanButton(
            date: DateTime(2026, 11, 14),
            onSubmitted: () {},
          ),
        ),
      ),
    );
    await tester.tap(find.text('Lihat pengajuan saya'));
    await tester.pumpAndSettle();
    expect(find.text('Pengajuan tugas saya'), findsOneWidget);
    expect(
      find.text('Belum ada pengajuan tugas pada tanggal ini.'),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('planner retains Rencana and the existing create source sheet', (
    tester,
  ) async {
    sl.registerSingleton<JobPlanRepository>(_FakeRepository());
    sl.registerSingleton<SessionManager>(_PlannerSession());
    addTearDown(sl.reset);

    await tester.pumpWidget(const MaterialApp(home: JobPlanPage()));
    await tester.pumpAndSettle();
    expect(find.text('Rencana'), findsOneWidget);
    await tester.tap(find.byType(FloatingActionButton));
    await tester.pumpAndSettle();
    expect(find.text('Buat Rencana Kerja Dari:'), findsOneWidget);
    expect(find.text('Jobdesc List'), findsOneWidget);
    expect(find.text('Work Order / WOV'), findsOneWidget);
    expect(find.text('Additional Task'), findsOneWidget);
    expect(find.text('Core ID'), findsNothing);
  });

  testWidgets(
    'non-KD CREATE_TASK grant opens the planner and existing source form',
    (tester) async {
      sl.registerSingleton<JobPlanRepository>(_FakeRepository());
      sl.registerSingleton<SessionManager>(_ManagementSession());
      addTearDown(sl.reset);

      await tester.pumpWidget(const MaterialApp(home: JobPlanPage()));
      await tester.pumpAndSettle();
      expect(find.text('Rencana'), findsOneWidget);
      await tester.tap(find.byType(FloatingActionButton));
      await tester.pumpAndSettle();
      expect(find.text('Buat Rencana Kerja Dari:'), findsOneWidget);
      expect(find.text('Jobdesc List'), findsOneWidget);
      expect(find.text('Work Order / WOV'), findsOneWidget);
      expect(find.text('Additional Task'), findsOneWidget);
      expect(find.text('Core ID'), findsNothing);
    },
  );

  testWidgets('revoking CREATE_TASK removes planner tab and create action safely', (tester) async {
    final session = _ManagementSession();
    sl.registerSingleton<JobPlanRepository>(_FakeRepository());
    sl.registerSingleton<SessionManager>(session);
    addTearDown(sl.reset);
    await tester.pumpWidget(const MaterialApp(home: JobPlanPage()));
    await tester.pumpAndSettle();
    expect(find.text('Rencana'), findsOneWidget);
    session.grantedCreate = false;
    session.notifyListeners();
    await tester.pumpAndSettle();
    expect(find.text('Rencana'), findsNothing);
    expect(find.byType(FloatingActionButton), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('planner can create a draft from existing Jobdesc flow', (
    tester,
  ) async {
    final repository = _FakeRepository();
    sl.registerSingleton<JobPlanRepository>(repository);
    sl.registerSingleton<CountdownRepository>(_FakeCountdownRepository());
    sl.registerSingleton<SessionManager>(_PlannerSession());
    addTearDown(sl.reset);

    await tester.pumpWidget(const MaterialApp(home: JobPlanPage()));
    await tester.pumpAndSettle();

    await tester.tap(find.byType(FloatingActionButton));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Jobdesc List'));
    await tester.pumpAndSettle();

    expect(find.text('Job Plan dari Countdown'), findsOneWidget);
    await tester.tap(find.text('Cari Unit Countdown'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('MB220S').last);
    await tester.pumpAndSettle();

    await tester.tap(find.text('Pilih Panel di Unit ini'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Door RH • Door'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Pilih Tugas di Panel ini'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Painting Door RH').last);
    await tester.tap(find.text('PILIH PEKERJAAN'));
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.text('Pilih Anggota'),
      400,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('Pilih Anggota'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Budi').last);
    await tester.pumpAndSettle();

    await tester.tap(find.text('SIMPAN KE DRAFT'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 4));

    expect(repository.savedDrafts, hasLength(1));
    expect(repository.savedDrafts.single.single['coreId'], 'CORE-1');
    expect(repository.savedDrafts.single.single['assignedUserId'], 'EMP-1');
    expect(
      repository.savedDrafts.single.single['jobDescription'],
      'Painting Door RH',
    );
    expect(repository.dropdownUserCalls, 1);
  });

  testWidgets('daily 2h survives later selection of an 8h jobdesc', (
    tester,
  ) async {
    final repository = _FakeRepository();
    sl.registerSingleton<JobPlanRepository>(repository);
    sl.registerSingleton<CountdownRepository>(
      _FakeCountdownRepository(hours: 8),
    );
    sl.registerSingleton<SessionManager>(_PlannerSession());
    addTearDown(sl.reset);

    await tester.pumpWidget(const MaterialApp(home: JobPlanPage()));
    await tester.pumpAndSettle();

    await tester.tap(find.byType(FloatingActionButton));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Jobdesc List'));
    await tester.pumpAndSettle();

    expect(find.text('Job Plan dari Countdown'), findsOneWidget);
    await tester.tap(find.text('Cari Unit Countdown'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('MB220S').last);
    await tester.pumpAndSettle();

    await tester.tap(find.text('Pilih Panel di Unit ini'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Door RH • Door'));
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.text('Target Jam Hari Ini'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    final daily = find.descendant(
      of: find.widgetWithText(DurationInput, 'Target Jam Hari Ini'),
      matching: find.byType(TextField),
    );
    await tester.enterText(daily, '02:00');
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Pilih Tugas di Panel ini'),
      -300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('Pilih Tugas di Panel ini'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Painting Door RH').last);
    await tester.tap(find.text('PILIH PEKERJAAN'));
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.text('Pilih Anggota'),
      400,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('Pilih Anggota'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Budi').last);
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.text('Target Jam Hari Ini'),
      250,
      scrollable: find.byType(Scrollable).first,
    );
    final targetField = find.descendant(
      of: find.widgetWithText(DurationInput, 'Target Jam Hari Ini'),
      matching: find.byType(TextField),
    );
    expect(tester.widget<TextField>(targetField).controller!.text, '02:00');
    final finish = find.descendant(
      of: find.widgetWithText(ClockTimeInput, 'Selesai'),
      matching: find.byType(TextField),
    );
    expect(tester.widget<TextField>(finish.first).controller!.text, '10');
    expect(tester.widget<TextField>(finish.last).controller!.text, '00');
    await tester.tap(find.text('SIMPAN KE DRAFT'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 4));

    expect(repository.savedDrafts, hasLength(1));
    expect(repository.savedDrafts.single.single['coreId'], 'CORE-1');
    expect(repository.savedDrafts.single.single['assignedUserId'], 'EMP-1');
    expect(
      repository.savedDrafts.single.single['jobDescription'],
      'Painting Door RH',
    );
    expect(repository.savedDrafts.single.single['targetHours'], 2);
    expect(repository.savedDrafts.single.single['startTime'], '08:00');
    expect(repository.savedDrafts.single.single['finishTime'], '10:00');
    expect(repository.dropdownUserCalls, 1);
  });

  testWidgets(
    'supplemental Countdown submits only new daily target with reason',
    (tester) async {
      final repository = _FakeRepository();
      sl.registerSingleton<JobPlanRepository>(repository);
      sl.registerSingleton<CountdownRepository>(
        _FakeCountdownRepository(hours: 8),
      );
      sl.registerSingleton<SessionManager>(_PlannerSession());
      addTearDown(sl.reset);

      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => openSupplementalJobPlanForm(
                  context,
                  initialDate: DateTime(2026, 11, 14),
                  fromCountdown: true,
                  reason: '[Penggantian] Unit awal ditahan',
                ),
                child: const Text('Buka tambahan'),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Buka tambahan'));
      await tester.pumpAndSettle();

      expect(find.text('Job Plan dari Countdown'), findsOneWidget);
      await tester.tap(find.text('Cari Unit Countdown'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('MB220S').last);
      await tester.pumpAndSettle();

      await tester.tap(find.text('Pilih Panel di Unit ini'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Door RH • Door'));
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.text('Target Jam Hari Ini'),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      final daily = find.descendant(
        of: find.widgetWithText(DurationInput, 'Target Jam Hari Ini'),
        matching: find.byType(TextField),
      );
      await tester.enterText(daily, '02:00');
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('Pilih Tugas di Panel ini'),
        -300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(find.text('Pilih Tugas di Panel ini'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Painting Door RH').last);
      await tester.tap(find.text('PILIH PEKERJAAN'));
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.text('Pilih Anggota'),
        400,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(find.text('Pilih Anggota'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Budi').last);
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.text('Target Jam Hari Ini'),
        250,
        scrollable: find.byType(Scrollable).first,
      );
      final targetField = find.descendant(
        of: find.widgetWithText(DurationInput, 'Target Jam Hari Ini'),
        matching: find.byType(TextField),
      );
      expect(tester.widget<TextField>(targetField).controller!.text, '02:00');
      final finish = find.descendant(
        of: find.widgetWithText(ClockTimeInput, 'Selesai'),
        matching: find.byType(TextField),
      );
      expect(tester.widget<TextField>(finish.first).controller!.text, '10');
      expect(tester.widget<TextField>(finish.last).controller!.text, '00');
      await tester.tap(find.text('AJUKAN TUGAS'));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 4));

      expect(repository.savedDrafts, hasLength(1));
      expect(repository.savedDrafts.single.single['coreId'], 'CORE-1');
      expect(repository.savedDrafts.single.single['assignedUserId'], 'EMP-1');
      expect(
        repository.savedDrafts.single.single['jobDescription'],
        'Painting Door RH',
      );
      expect(repository.savedDrafts.single.single['targetHours'], 2);
      expect(repository.savedDrafts.single.single['startTime'], '08:00');
      expect(repository.savedDrafts.single.single['finishTime'], '10:00');
      expect(repository.dropdownUserCalls, 1);
      expect(repository.submittedDrafts, hasLength(1));
      expect(repository.submittedDrafts.single.single['urgent'], true);
      expect(
        repository.submittedDrafts.single.single['note'],
        contains('[Penggantian] Unit awal ditahan'),
      );
      expect(repository.submittedDrafts.single.single['targetHours'], 2);
    },
  );

  testWidgets(
    'single supplemental rejection can correct target without new draft identity',
    (tester) async {
      final repository = _FakeRepository(persistDraft: true)
        ..nextSubmissionError = const ClientFailure(
          errorCode: 'ERR_COUNTDOWN_CAPACITY',
          message: 'Kapasitas belum cukup',
        );
      sl.registerSingleton<JobPlanRepository>(repository);
      sl.registerSingleton<CountdownRepository>(
        _FakeCountdownRepository(hours: 8),
      );
      sl.registerSingleton<SessionManager>(_PlannerSession());
      addTearDown(sl.reset);

      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => openSupplementalJobPlanForm(
                  context,
                  initialDate: DateTime(2026, 11, 14),
                  fromCountdown: true,
                  reason: '[Penggantian] Unit awal ditahan',
                ),
                child: const Text('Buka tambahan'),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Buka tambahan'));
      await tester.pumpAndSettle();

      expect(find.text('Job Plan dari Countdown'), findsOneWidget);
      await tester.tap(find.text('Cari Unit Countdown'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('MB220S').last);
      await tester.pumpAndSettle();

      await tester.tap(find.text('Pilih Panel di Unit ini'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Door RH • Door'));
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.text('Target Jam Hari Ini'),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      final daily = find.descendant(
        of: find.widgetWithText(DurationInput, 'Target Jam Hari Ini'),
        matching: find.byType(TextField),
      );
      await tester.enterText(daily, '02:00');
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('Pilih Tugas di Panel ini'),
        -300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(find.text('Pilih Tugas di Panel ini'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Painting Door RH').last);
      await tester.tap(find.text('PILIH PEKERJAAN'));
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.text('Pilih Anggota'),
        400,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(find.text('Pilih Anggota'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Budi').last);
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.text('Target Jam Hari Ini'),
        250,
        scrollable: find.byType(Scrollable).first,
      );
      final targetField = find.descendant(
        of: find.widgetWithText(DurationInput, 'Target Jam Hari Ini'),
        matching: find.byType(TextField),
      );
      expect(tester.widget<TextField>(targetField).controller!.text, '02:00');
      final finish = find.descendant(
        of: find.widgetWithText(ClockTimeInput, 'Selesai'),
        matching: find.byType(TextField),
      );
      expect(tester.widget<TextField>(finish.first).controller!.text, '10');
      expect(tester.widget<TextField>(finish.last).controller!.text, '00');
      await tester.tap(find.text('AJUKAN TUGAS'));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 4));
      expect(find.text('AJUKAN TUGAS'), findsOneWidget);
      await tester.enterText(targetField, '01:00');
      await tester.pumpAndSettle();
      await tester.tap(find.text('AJUKAN TUGAS'));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 4));
      expect(repository.savedDrafts, hasLength(2));
      expect(
        repository.savedDrafts.first.single['draftItemId'],
        repository.savedDrafts.last.single['draftItemId'],
      );
      expect(repository.savedDrafts.last.single['targetHours'], 1);
      expect(repository.savedDrafts.last.single['startTime'], '08:00');
      expect(repository.savedDrafts.last.single['finishTime'], '09:00');
      expect(repository.submittedDrafts, hasLength(2));
      expect(repository.submittedDrafts.last.single['targetHours'], 1);

      expect(repository.savedDrafts.first.single['coreId'], 'CORE-1');
      expect(repository.savedDrafts.first.single['assignedUserId'], 'EMP-1');
      expect(
        repository.savedDrafts.first.single['jobDescription'],
        'Painting Door RH',
      );
      expect(repository.savedDrafts.first.single['targetHours'], 2);
      expect(repository.savedDrafts.first.single['startTime'], '08:00');
      expect(repository.savedDrafts.first.single['finishTime'], '10:00');
      expect(repository.dropdownUserCalls, 1);
      expect(repository.submittedDrafts, hasLength(2));
      expect(repository.submittedDrafts.first.single['urgent'], true);
      expect(
        repository.submittedDrafts.first.single['note'],
        contains('[Penggantian] Unit awal ditahan'),
      );
      expect(repository.submittedDrafts.first.single['targetHours'], 2);
    },
  );

  testWidgets(
    'member supplemental Countdown fixes PIC to self and submits for approval',
    (tester) async {
      final repository = _FakeRepository();
      sl.registerSingleton<JobPlanRepository>(repository);
      sl.registerSingleton<CountdownRepository>(
        _FakeCountdownRepository(hours: 8),
      );
      sl.registerSingleton<SessionManager>(_MemberSession());
      addTearDown(sl.reset);

      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => openSupplementalJobPlanForm(
                  context,
                  initialDate: DateTime(2026, 11, 14),
                  fromCountdown: true,
                  reason: '[Penggantian] Unit awal ditahan',
                ),
                child: const Text('Buka tambahan'),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Buka tambahan'));
      await tester.pumpAndSettle();

      expect(find.text('Job Plan dari Countdown'), findsOneWidget);
      await tester.tap(find.text('Cari Unit Countdown'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('MB220S').last);
      await tester.pumpAndSettle();

      await tester.tap(find.text('Pilih Panel di Unit ini'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Door RH • Door'));
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.text('Target Jam Hari Ini'),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      final daily = find.descendant(
        of: find.widgetWithText(DurationInput, 'Target Jam Hari Ini'),
        matching: find.byType(TextField),
      );
      await tester.enterText(daily, '02:00');
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('Pilih Tugas di Panel ini'),
        -300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(find.text('Pilih Tugas di Panel ini'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Painting Door RH').last);
      await tester.tap(find.text('PILIH PEKERJAAN'));
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.text('Target Jam Hari Ini'),
        250,
        scrollable: find.byType(Scrollable).first,
      );
      final targetField = find.descendant(
        of: find.widgetWithText(DurationInput, 'Target Jam Hari Ini'),
        matching: find.byType(TextField),
      );
      expect(tester.widget<TextField>(targetField).controller!.text, '02:00');
      final finish = find.descendant(
        of: find.widgetWithText(ClockTimeInput, 'Selesai'),
        matching: find.byType(TextField),
      );
      expect(tester.widget<TextField>(finish.first).controller!.text, '10');
      expect(tester.widget<TextField>(finish.last).controller!.text, '00');
      await tester.tap(find.text('AJUKAN TUGAS'));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 4));

      expect(repository.savedDrafts, hasLength(1));
      expect(repository.savedDrafts.single.single['coreId'], 'CORE-1');
      expect(repository.savedDrafts.single.single['assignedUserId'], 'EMP-1');
      expect(
        repository.savedDrafts.single.single['jobDescription'],
        'Painting Door RH',
      );
      expect(repository.savedDrafts.single.single['targetHours'], 2);
      expect(repository.savedDrafts.single.single['startTime'], '08:00');
      expect(repository.savedDrafts.single.single['finishTime'], '10:00');
      expect(repository.dropdownUserCalls, 1);
      expect(repository.submittedDrafts, hasLength(1));
      expect(repository.submittedDrafts.single.single['urgent'], true);
      expect(
        repository.submittedDrafts.single.single['note'],
        contains('[Penggantian] Unit awal ditahan'),
      );
      expect(repository.submittedDrafts.single.single['targetHours'], 2);
    },
  );

  testWidgets('daily 2h updates finish after selecting an 8h jobdesc', (
    tester,
  ) async {
    final repository = _FakeRepository();
    sl.registerSingleton<JobPlanRepository>(repository);
    sl.registerSingleton<CountdownRepository>(
      _FakeCountdownRepository(hours: 8),
    );
    sl.registerSingleton<SessionManager>(_PlannerSession());
    addTearDown(sl.reset);

    await tester.pumpWidget(const MaterialApp(home: JobPlanPage()));
    await tester.pumpAndSettle();

    await tester.tap(find.byType(FloatingActionButton));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Jobdesc List'));
    await tester.pumpAndSettle();

    expect(find.text('Job Plan dari Countdown'), findsOneWidget);
    await tester.tap(find.text('Cari Unit Countdown'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('MB220S').last);
    await tester.pumpAndSettle();

    await tester.tap(find.text('Pilih Panel di Unit ini'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Door RH • Door'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Pilih Tugas di Panel ini'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Painting Door RH').last);
    await tester.tap(find.text('PILIH PEKERJAAN'));
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.text('Target Jam Hari Ini'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    final daily = find.descendant(
      of: find.widgetWithText(DurationInput, 'Target Jam Hari Ini'),
      matching: find.byType(TextField),
    );
    await tester.enterText(daily, '02:00');
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Pilih Anggota'),
      400,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('Pilih Anggota'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Budi').last);
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.text('Target Jam Hari Ini'),
      250,
      scrollable: find.byType(Scrollable).first,
    );
    final targetField = find.descendant(
      of: find.widgetWithText(DurationInput, 'Target Jam Hari Ini'),
      matching: find.byType(TextField),
    );
    expect(tester.widget<TextField>(targetField).controller!.text, '02:00');
    final finish = find.descendant(
      of: find.widgetWithText(ClockTimeInput, 'Selesai'),
      matching: find.byType(TextField),
    );
    expect(tester.widget<TextField>(finish.first).controller!.text, '10');
    expect(tester.widget<TextField>(finish.last).controller!.text, '00');
    await tester.tap(find.text('SIMPAN KE DRAFT'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 4));

    expect(repository.savedDrafts, hasLength(1));
    expect(repository.savedDrafts.single.single['coreId'], 'CORE-1');
    expect(repository.savedDrafts.single.single['assignedUserId'], 'EMP-1');
    expect(
      repository.savedDrafts.single.single['jobDescription'],
      'Painting Door RH',
    );
    expect(repository.savedDrafts.single.single['targetHours'], 2);
    expect(repository.savedDrafts.single.single['startTime'], '08:00');
    expect(repository.savedDrafts.single.single['finishTime'], '10:00');
    expect(repository.dropdownUserCalls, 1);
  });

  testWidgets('approval detail uses V2 command when approving V2 plan', (
    tester,
  ) async {
    final repository = _FakeRepository(approvalPlans: [_v2ApprovalPlan()]);
    sl.registerSingleton<JobPlanRepository>(repository);
    sl.registerSingleton<SessionManager>(_AdvisorSession());
    addTearDown(sl.reset);

    await tester.pumpWidget(const MaterialApp(home: JobPlanPage()));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('appr_v2-plan-1')));
    await tester.pumpAndSettle();
    expect(find.text('Budi'), findsWidgets);
    expect(find.text('2026-09-21'), findsOneWidget);
    expect(find.text('08:00 - 12:00'), findsOneWidget);
    expect(find.text('4j'), findsOneWidget);
    expect(find.text('PIC belum tersedia'), findsNothing);
    expect(find.text('Jobdesc belum tersedia'), findsNothing);
    await tester.scrollUntilVisible(
      find.text('Setujui'),
      220,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.tap(find.text('Setujui').last);
    await tester.pumpAndSettle();

    expect(repository.approvalMutations, hasLength(1));
    expect(repository.approvalMutations.single['planId'], 'v2-plan-1');
    expect(repository.approvalMutations.single['action'], 'approve');
    expect(repository.approvalMutations.single['expectedVersion'], 4);
  });

  testWidgets('Job Plan does not expose the duplicate monitoring module', (
    tester,
  ) async {
    sl.registerSingleton<JobPlanRepository>(_FakeRepository());
    sl.registerSingleton<SessionManager>(_AdvisorSession());
    addTearDown(sl.reset);
    await tester.pumpWidget(const MaterialApp(home: JobPlanPage()));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Monitoring Job Plan'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'approval groups all paginated rows by division before opening cards',
    (tester) async {
      JobPlan row(String id, String division) => JobPlanApiModel.fromJson({
        'plan_id': id,
        'core_id': id,
        'car_id': 'UNIT-1',
        'division_id': division,
        'division_name': division == '4' ? 'Interior' : 'Body',
        'employee_id': 'EMP-1',
        'employee_name': 'Budi',
        'unit_name': 'Unit 1',
        'panel_name': 'Panel $id',
        'task_date': '2026-10-30',
        'planned_start_minute': 480,
        'planned_work_minutes': 60,
        'legacy_status': 'PENDING_ADV',
        'approval_state': 'DIVISION_REVIEW',
      }).toEntity();
      final repository = _FakeRepository(
        approvalPages: [
          List.generate(200, (i) => row('PLAN-$i', '4')),
          [row('PLAN-LAST', '5')],
        ],
      );
      sl.registerSingleton<JobPlanRepository>(repository);
      sl.registerSingleton<SessionManager>(_AdvisorSession());
      addTearDown(sl.reset);
      await tester.pumpWidget(const MaterialApp(home: JobPlanPage()));
      await tester.pumpAndSettle();
      expect(repository.approvalOffsets, [0, 200, 400]);
      expect(find.byKey(const ValueKey('approval-division-4')), findsOneWidget);
      expect(find.byKey(const ValueKey('approval-division-5')), findsOneWidget);
      expect(find.byKey(const ValueKey('appr_PLAN-LAST')), findsNothing);
      final header = find
          .descendant(
            of: find.byKey(const ValueKey('approval-division-5')),
            matching: find.byType(ListTile),
          )
          .first;
      await tester.tap(header);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('appr_PLAN-LAST')), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('JobPlanList filters locally and keeps Jobdesc label', (
    tester,
  ) async {
    final repository = _FakeRepository();

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: JobPlanList(
            date: '2026-09-21',
            divisionId: 'DIV-1',
            unitId: 'UNIT-1',
            employeeId: 'EMP-1',
            repository: repository,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(repository.calls.single['date'], '2026-09-21');
    expect(repository.calls.single['divisionId'], isNull);
    expect(repository.calls.single['unitId'], isNull);
    expect(repository.calls.single['employeeId'], isNull);
    expect(repository.optionCalls, 0);
    expect(find.text('Tanggal'), findsOneWidget);
    expect(find.text('Divisi'), findsOneWidget);
    expect(find.text('Unit'), findsOneWidget);
    expect(find.text('PIC'), findsOneWidget);
    expect(find.textContaining('Jobdesc: Painting Door RH'), findsOneWidget);
  });

  testWidgets('JobPlanList does not open detail when plan id is pending', (
    tester,
  ) async {
    String? visitedPlanId;
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (context, state) => Scaffold(
            body: JobPlanList(
              date: '2026-09-21',
              repository: _FakeRepository(
                operationalPlans: [
                  JobPlan(
                    planId: 'pending',
                    coreId: 'CORE-1',
                    carId: 'UNIT-1',
                    unitId: 'UNIT-1',
                    divisionId: 'DIV-1',
                    sourceType: 'COUNTDOWN',
                    sourceRefId: 'CORE-1',
                    unitName: 'MB220S',
                    panelName: 'Door RH',
                    assignedDivision: 'Interior',
                    assignedUserId: 'EMP-1',
                    assignedTo: 'Budi',
                    description: 'Painting Door RH',
                    countdownName: 'Painting Door RH',
                    targetHours: 4,
                    workDate: '2026-09-21',
                    taskDate: '2026-09-21',
                    startTime: '08:00',
                    finishTime: '12:00',
                    isOvertime: false,
                    deadline: '',
                    status: 'APPROVED',
                    note: '',
                    approvalState: 'APPROVED',
                  ),
                ],
              ),
            ),
          ),
        ),
        GoRoute(
          path: '/job-plan/:id',
          builder: (context, state) {
            visitedPlanId = state.pathParameters['id'];
            return const Scaffold(body: Text('detail route'));
          },
        ),
      ],
    );

    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    await tester.pumpAndSettle();

    await tester.tap(
      find.ancestor(of: find.text('MB220S'), matching: find.byType(ListTile)),
    );
    await tester.pump();

    expect(visitedPlanId, isNull);
    expect(
      find.text('Detail rencana belum siap. Tarik untuk refresh daftar.'),
      findsOneWidget,
    );
  });
}

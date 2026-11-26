/*
Tujuan: Menjaga tombol rencana ulang membuka form existing dengan sumber dan sisa jam yang tepat.
Caller: Flutter test runner.
Dependensi: ReplanJobButton, fake repository/HTTP dan SessionManager.
Main Functions: main.
Side Effects: Tidak ada HTTP atau perubahan data nyata.
*/
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sm_system/core/di/injection.dart';
import 'package:sm_system/core/network/api_client.dart';
import 'package:sm_system/core/session/session_manager.dart';
import 'package:sm_system/core/widgets/duration_input.dart';
import 'package:sm_system/features/countdown/domain/entities/countdown_entities.dart';
import 'package:sm_system/features/countdown/domain/repositories/countdown_repository.dart';
import 'package:sm_system/features/job_plan/data/models/job_plan_api_model.dart';
import 'package:sm_system/features/job_plan/domain/entities/job_plan.dart';
import 'package:sm_system/features/job_plan/domain/repositories/job_plan_repository.dart';
import 'package:sm_system/features/job_plan/presentation/widgets/replan_job_button.dart';

class _Session extends SessionManager {
  bool permitted = true;
  @override
  bool get mobileEnabled => true;
  @override
  bool hasPerm(String code) => permitted && code == Perms.jobPlanCreate;
}

class _Plans implements JobPlanRepository {
  int progress = 60;
  String state = 'FINISHED_PENDING_VALIDATION';
  String? requested;
  @override
  Future<JobPlan> getOperationalPlan(String planId) async {
    requested = planId;
    return JobPlanApiModel.fromJson({
      'plan_id': planId,
      'core_id': 'CORE-A',
      'car_id': 'UNIT-A',
      'division_id': '7',
      'employee_id': 'EMP-A',
      'jobdescription': 'Perbaiki dudukan',
      'note': 'Instruksi sebelumnya',
      'panel_name': 'Panel A',
      'approval_state': 'APPROVED',
      'execution_state': state,
      'progress_percent': progress,
    }).toEntity();
  }

  @override
  Future<List<Map<String, dynamic>>> getDropdownUsers({
    required String divisionId,
    String? search,
    int limit = 200,
  }) async => [
    {'id': 'EMP-A', 'full_name': 'Pekerja A'},
  ];
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Countdowns implements CountdownRepository {
  final requests = <String>[];
  @override
  Future<List<CountdownUnit>> getUnits({
    required String? role,
    required String? division,
  }) async => [
    CountdownUnit(
      carId: 'UNIT-A',
      unitName: 'Unit A',
      owner: '',
      progress: 60,
      status: 'OP',
      division: 'BODY',
    ),
  ];
  @override
  Future<List<CountdownDivision>> getDivisions(String carId) async => [
    CountdownDivision(
      divisionId: 7,
      divisionName: 'BODY',
      code: 'B',
      divisionProgress: 60,
    ),
  ];
  @override
  Future<List<CountdownSection>> getSections({
    required String carId,
    required int divisionId,
    String? search,
    String? status,
    bool plannable = false,
  }) async => [
    CountdownSection(
      panelId: 12,
      sectionName: 'Panel A',
      section: '',
      totalJobdesc: 1,
      totalRemainingHours: 2,
      totalTargetHours: 8,
      sectionProgress: 60,
      sectionStatus: 'OP',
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
    requests.add('$carId/$divisionId/$panelId/$plannable');
    return [
      CountdownJobdesc(
        id: 'CORE-A',
        carId: carId,
        divisionId: '$divisionId',
        panelName: 'Panel A',
        sectionName: '',
        jobdesc: 'Perbaiki dudukan',
        taskCategory: 'MAIN',
        progress: 60,
        status: 'OP',
        targetHoursInitial: 8,
        timeExtensionHours: 0,
        targetHoursRevised: 8,
        totalActualHours: 6,
        remainingHours: 2,
        availablePlanHours: 2,
        startDate: '',
        deadlineDate: '',
        qcLastStatus: null,
        qcValidationStatus: null,
        qcResultStatus: null,
        qcEstimatedReworkHours: null,
        qcReworkDeadlineDate: null,
        qcAdvisorNotes: null,
      ),
    ];
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Client implements ApiClient {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late _Session session;
  late _Plans plans;
  late _Countdowns countdowns;
  setUp(() async {
    await sl.reset();
    session = _Session();
    plans = _Plans();
    countdowns = _Countdowns();
    sl.registerSingleton<SessionManager>(session);
    sl.registerSingleton<JobPlanRepository>(plans);
    sl.registerSingleton<CountdownRepository>(countdowns);
    sl.registerSingleton<ApiClient>(_Client());
  });
  tearDown(() async => sl.reset());
  Future<void> show(WidgetTester tester) => tester.pumpWidget(
    const MaterialApp(
      home: Scaffold(
        body: ReplanJobButton(
          planId: 'PLAN-OLD',
          progress: 60,
          status: 'OP',
          isRunning: false,
        ),
      ),
    ),
  );
  testWidgets('opens a new same-core plan with remaining hours and worker', (
    tester,
  ) async {
    await show(tester);
    await tester.tap(find.text('Rencanakan lagi'));
    await tester.pumpAndSettle();
    expect(plans.requested, 'PLAN-OLD');
    expect(countdowns.requests, ['UNIT-A/7/12/true']);
    expect(find.text('Perbaiki dudukan'), findsWidgets);
    await tester.scrollUntilVisible(
      find.text('Pekerja A'),
      220,
      scrollable: find.byType(Scrollable).last,
    );
    expect(find.text('Pekerja A'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.byType(DurationInput).first,
      180,
      scrollable: find.byType(Scrollable).last,
    );
    final target = tester.widget<DurationInput>(
      find.byType(DurationInput).first,
    );
    expect(target.initialHours, 2);
    expect(tester.takeException(), isNull);
  });
  for (final state in ['RUNNING', 'NOT_STARTED']) {
    testWidgets('current $state prevents stale button from creating a plan', (
      tester,
    ) async {
      plans.state = state;
      await show(tester);
      await tester.tap(find.text('Rencanakan lagi'));
      await tester.pumpAndSettle();
      expect(plans.requested, 'PLAN-OLD');
      expect(countdowns.requests, isEmpty);
      expect(find.byType(DurationInput), findsNothing);
    });
  }
  testWidgets(
    'latest 100 percent result and missing permission prevent reopening',
    (tester) async {
      plans.progress = 100;
      await show(tester);
      await tester.tap(find.text('Rencanakan lagi'));
      await tester.pumpAndSettle();
      expect(countdowns.requests, isEmpty);
      session.permitted = false;
      await tester.pumpWidget(const SizedBox());
      await show(tester);
      expect(find.text('Rencanakan lagi'), findsNothing);
    },
  );
}

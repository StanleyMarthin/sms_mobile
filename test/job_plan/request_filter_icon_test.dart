/*
Tujuan: Memastikan filter pengajuan tetap berfungsi saat diringkas menjadi ikon.
Caller: Flutter test runner.
Dependensi: JobPlanOperationalBrowser, model JobPlan dan repository fake.
Main Functions: main.
Side Effects: Interaksi widget lokal tanpa HTTP atau DB.
*/
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sm_system/features/job_plan/data/models/job_plan_api_model.dart';
import 'package:sm_system/features/job_plan/domain/entities/job_plan.dart';
import 'package:sm_system/features/job_plan/domain/repositories/job_plan_repository.dart';
import 'package:sm_system/features/job_plan/presentation/widgets/job_plan_operational_browser.dart';

class _Repository implements JobPlanRepository {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

JobPlan plan(String id, int division, String date) => JobPlanApiModel.fromJson({
  'plan_id': id,
  'core_id': id,
  'car_id': 'UNIT-$division',
  'unit_name': 'Unit $id',
  'division_id': division,
  'division_name': division == 4 ? 'Interior' : 'Body',
  'employee_id': 'EMP-$division',
  'employee_name': 'PIC $division',
  'task_date': date,
  'approval_state': 'DIVISION_REVIEW',
  'execution_state': 'NOT_STARTED',
  'urgent': true,
}).toEntity();

void main() {
  for (final dark in [false, true]) {
    testWidgets(
      'compact request filter fits 320px and preserves date/division filtering, dark=$dark',
      (tester) async {
        tester.view.physicalSize = const Size(320, 800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        await tester.pumpWidget(
          MaterialApp(
            theme: dark ? ThemeData.dark() : ThemeData.light(),
            home: Scaffold(
              body: JobPlanOperationalBrowser(
                compactFilters: true,
                repository: _Repository(),
                initialPlans: [
                  plan('A', 4, '2026-11-16'),
                  plan('B', 5, '2026-11-16'),
                  plan('C', 5, '2026-11-17'),
                ],
                emptyLabel: 'Tidak ada pengajuan',
                predicate: (_) => true,
                actionBuilder: (_, _, _) => const SizedBox.shrink(),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final filter = find.byTooltip('Filter pengajuan');
        expect(filter, findsOneWidget);
        expect(tester.getSize(filter).width, greaterThanOrEqualTo(44));
        expect(find.text('Semua divisi'), findsNothing);
        expect(find.text('2 rencana'), findsOneWidget);
        await tester.tap(filter);
        await tester.pumpAndSettle();
        expect(find.text('Semua divisi'), findsOneWidget);
        expect(find.text('Semua unit'), findsOneWidget);
        expect(find.text('Semua PIC'), findsOneWidget);
        await tester.tap(find.byType(DropdownButtonFormField<String>).first);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Interior').last);
        await tester.pumpAndSettle();
        expect(find.text('1 rencana'), findsOneWidget);
        await tester.tap(filter);
        await tester.pumpAndSettle();
        expect(find.text('Semua unit'), findsNothing);
        expect(find.text('1 rencana'), findsOneWidget);
        await tester.tap(filter);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Tanggal'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('17'));
        await tester.tap(find.text('OK'));
        await tester.pumpAndSettle();
        expect(find.text('2026-11-17'), findsWidgets);
        expect(find.text('1 rencana'), findsOneWidget);
        expect(find.text('Semua divisi'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }
}

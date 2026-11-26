/*
Tujuan: Memastikan toolbar PIC dan ikon penggantian dapat dipakai pada layar kecil.
Caller: Flutter test runner.
Dependensi: MechanicTaskPage, TaskBloc, repository sintetis dan SessionManager.
Main Functions: main.
Side Effects: Tidak ada HTTP, penyimpanan atau notifikasi nyata.
*/
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart';
import 'package:sm_system/core/constants/app_colors.dart';
import 'package:sm_system/core/di/injection.dart';
import 'package:sm_system/core/errors/failures.dart';
import 'package:sm_system/core/services/upload_service.dart';
import 'package:sm_system/core/session/session_manager.dart';
import 'package:sm_system/features/job_plan/domain/repositories/job_plan_repository.dart';
import 'package:sm_system/features/task_execution/data/datasources/task_draft_storage.dart';
import 'package:sm_system/features/task_execution/data/models/task_model.dart';
import 'package:sm_system/features/task_execution/domain/entities/task_draft.dart';
import 'package:sm_system/features/task_execution/domain/entities/task_entity.dart';
import 'package:sm_system/features/task_execution/domain/repositories/task_repository.dart';
import 'package:sm_system/features/task_execution/domain/usecases/start_job_usecase.dart';
import 'package:sm_system/features/task_execution/presentation/bloc/task_bloc.dart';
import 'package:sm_system/features/task_execution/presentation/pages/mechanic_task_page.dart';

class _Session extends SessionManager {
  @override
  bool get mobileEnabled => true;
  @override
  String? get employeeId => 'EMP-1';
  @override
  String? get userId => 'EMP-1';
  @override
  bool hasPerm(String name) => true;
  @override
  bool hasAnyPerm(List<String> names) => true;
}

class _Plans implements JobPlanRepository {
  @override
  Future<Map<String, dynamic>?> getDraft({required String userId}) async =>
      null;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Tasks implements TaskRepository {
  @override
  Future<Either<Failure, List<TaskEntity>>> getTodaysTasks({
    required DateTime date,
    required bool isOvertime,
    bool forceOwnOnly = false,
  }) async => Right([
    TaskModel.fromTaskApiJson({
      'planId': 'SOURCE',
      'coreId': 'CORE',
      'taskDate': '2026-11-16',
      'approvalState': 'APPROVED',
      'executionState': 'NOT_STARTED',
      'projectionReady': true,
      'status': 'PLAN',
      'dailyTargetHours': 2,
      'targetHoursRevised': 8,
      'remainingHours': 8,
      'unit': {'unitId': 'CAR', 'unitName': 'MB E320'},
      'task': {
        'jobName': 'Pasang panel',
        'jobDescription': 'Pasang panel pintu',
        'namaPanel': 'Pintu',
      },
    }).toEntity(),
  ]);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Drafts extends TaskDraftStorage {
  @override
  Future<Map<String, TaskDraft>> getAllDrafts() async => {};
}

class _Uploads implements UploadService {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  for (final dark in [false, true]) {
    testWidgets('PIC toolbar and per-task replacement at 320px dark=$dark', (
      tester,
    ) async {
      await sl.reset();
      sl.registerSingleton<SessionManager>(_Session());
      sl.registerSingleton<JobPlanRepository>(_Plans());
      sl.registerFactory<TaskBloc>(() {
        final repo = _Tasks();
        return TaskBloc(
          taskRepository: repo,
          startJobUseCase: StartJobUseCase(repository: repo),
          taskDraftStorage: _Drafts(),
          uploadService: _Uploads(),
        );
      });
      addTearDown(sl.reset);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 1100);
      AppColors.isLight = !dark;
      addTearDown(() {
        tester.view.resetDevicePixelRatio();
        tester.view.resetPhysicalSize();
        AppColors.isLight = false;
      });
      await tester.pumpWidget(
        MaterialApp(
          theme: dark ? ThemeData.dark() : ThemeData.light(),
          home: Scaffold(
            body: MechanicTaskPage(
              isOvertime: false,
              title: 'PIC Saya',
              initialDate: DateTime(2026, 11, 16),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final add = find.byTooltip('Tambah jobdesc');
      final requests = find.byTooltip('Lihat pengajuan saya');
      expect(add, findsOneWidget);
      expect(requests, findsOneWidget);
      expect(
        tester.getCenter(add).dy,
        closeTo(tester.getCenter(find.text('PIC Saya').first).dy, 25),
      );
      expect(tester.getSize(add).width, greaterThanOrEqualTo(44));
      await tester.tap(add);
      await tester.pumpAndSettle();
      expect(find.text('Tambah jobdesc'), findsOneWidget);
      expect(find.text('Jenis tugas'), findsNothing);
      await tester.tap(find.text('Batal'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('MB E320').first);
      await tester.pumpAndSettle();
      final swap = find.byTooltip('Ganti / alihkan jobdesc');
      expect(swap, findsOneWidget);
      expect(tester.getSize(swap).width, greaterThanOrEqualTo(44));
      expect(find.text('Mulai Kerjakan'), findsOneWidget);
      await tester.ensureVisible(swap);
      await tester.tap(swap);
      await tester.pumpAndSettle();
      expect(find.text('Pasang panel pintu'), findsWidgets);
      expect(find.text('Jenis tugas'), findsOneWidget);
      await tester.tap(find.text('Lanjut'));
      await tester.pumpAndSettle();
      expect(find.text('Isi alasan perubahan tugas.'), findsOneWidget);
      await tester.enterText(
        find.byType(TextField),
        'Sparepart belum tersedia',
      );
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('Batal'));
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox());
    });
  }
}

/*
Tujuan: Orkestrasi state task execution mekanik termasuk mode self-only untuk management.
Caller: MechanicTaskPage dan sheet eksekusi task.
Dependensi: TaskRepository, StartJobUseCase, TaskDraftStorage, UploadService, FCMService.
Main Functions: _onLoadTodaysTasks, _onStartTaskFlow, _onSubmitExecution.
Side Effects: HTTP call, upload foto, simpan draft lokal, alarm/notifikasi.
*/
import 'dart:async';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../../core/errors/failures.dart';
import '../../../../core/errors/error_message.dart';
import '../../../../core/services/alarm_timer_service.dart';
import '../../../../core/services/fcm_service.dart';
import '../../../../core/services/upload_service.dart';
import '../../../job_plan/presentation/utils/job_plan_command_feedback.dart';
import '../../data/datasources/task_draft_storage.dart';
import '../../domain/entities/task_draft.dart';
import '../../domain/repositories/task_repository.dart';
import '../../domain/usecases/start_job_usecase.dart';
import 'task_event.dart';
import 'task_state.dart';
import '../../domain/entities/task_entity.dart';

/// TaskBloc manages the state of the mechanic's task execution feature.
///
/// Two-step flow:
/// 1. **Mulai** → saves [TaskDraft] locally (startTime + photoBefore) — NO API call
/// 2. **Submit** → fills remaining fields → POST to API → deletes draft
///
/// Dependencies:
/// - [TaskRepository]: For loading tasks and finishing jobs
/// - [StartJobUseCase]: For starting job execution (with business rule validation)
/// - [TaskDraftStorage]: For persisting/loading local drafts
class TaskBloc extends Bloc<TaskEvent, TaskState> {
  final TaskRepository taskRepository;
  final StartJobUseCase startJobUseCase;
  final TaskDraftStorage taskDraftStorage;
  final UploadService uploadService;
  DateTime _selectedDate = DateTime.now();
  bool _isOvertime = false;
  bool _forceOwnOnly = false;

  Timer? _jobTimer;
  final Map<String, Set<int>> _playedAlarms = {};

  TaskBloc({
    required this.taskRepository,
    required this.startJobUseCase,
    required this.taskDraftStorage,
    required this.uploadService,
  }) : super(TaskInitial()) {
    on<LoadTodaysTasksEvent>(_onLoadTodaysTasks);
    on<RefreshTasksEvent>(_onRefreshTasks);
    on<StartJobEvent>(_onStartJob);
    on<StartTaskFlowEvent>(_onStartTaskFlow);
    on<FinishJobEvent>(_onFinishJob);
    on<SaveDraftEvent>(_onSaveDraft);
    on<LoadDraftsEvent>(_onLoadDrafts);
    on<SubmitExecutionEvent>(_onSubmitExecution);

    // Mulai background polling untuk alarm (Cek setiap 15 detik)
    _jobTimer = Timer.periodic(Duration(seconds: 15), (_) => _checkAlarms());
  }

  @override
  Future<void> close() {
    _jobTimer?.cancel();
    return super.close();
  }

  void _checkAlarms() {
    final s = state;
    // Hanya bisa membaca tasks saat state Loaded / Success dengan array TaskEntity di dalamnya.
    List<TaskEntity> tasks = [];
    if (s is TaskLoaded) tasks = s.tasks;
    if (s is TaskActionSuccess) tasks = s.tasks;
    if (s is TaskActionError) tasks = s.tasks;

    if (tasks.isEmpty) return;

    for (var task in tasks) {
      if (task.isInProgress && task.startedAt != null) {
        final start = DateTime.tryParse(task.startedAt!);
        if (start != null) {
          final now = DateTime.now().toUtc();
          // Gunakan UTC difference
          final diffMinutes = now.difference(start).inMinutes;

          final targetMinutes = (task.dailyTargetHours * 60).toInt();
          final deadline = DateTime.tryParse(task.executionDeadline ?? '');
          if (targetMinutes <= 0 && deadline == null) continue;

          final remaining =
              deadline?.difference(now).inMinutes ??
              targetMinutes - diffMinutes;

          // Threshold check
          if (remaining <= 10 && remaining > 5) {
            _triggerAlarm(task.plandailyId, task.unitName, 10, 1);
          } else if (remaining <= 5 && remaining > 0) {
            _triggerAlarm(task.plandailyId, task.unitName, 5, 2);
          } else if (remaining <= 0) {
            _triggerAlarm(task.plandailyId, task.unitName, 0, 3);
          }
        }
      }
    }
  }

  void _triggerAlarm(
    String taskId,
    String unitName,
    int minuteMark,
    int times,
  ) {
    _playedAlarms.putIfAbsent(taskId, () => <int>{});
    if (!_playedAlarms[taskId]!.contains(minuteMark)) {
      _playedAlarms[taskId]!.add(minuteMark);

      String message =
          'Waktu pengerjaan $unitName tersisa $minuteMark menit lagi.';
      if (minuteMark == 0) {
        message = 'Waktu pengerjaan $unitName sudah HABIS! Segera selesaikan.';
      }

      AlarmTimerService().playReminder(
        times,
        taskId: taskId,
        unitName: unitName,
        message: message,
      );
    }
  }

  void _scheduleBackgroundAlarms(List<TaskEntity> tasks) {
    for (final t in tasks) {
      if (t.isInProgress && t.startedAt != null) {
        DateTime? startedAtDt = DateTime.tryParse(t.startedAt!);

        // Handle HH:mm format
        if (startedAtDt == null &&
            t.startedAt!.length == 5 &&
            t.startedAt!.contains(':')) {
          final parts = t.startedAt!.split(':');
          final now = DateTime.now();
          startedAtDt = DateTime(
            now.year,
            now.month,
            now.day,
            int.parse(parts[0]),
            int.parse(parts[1]),
          );
        }

        if (startedAtDt != null) {
          final deadline = DateTime.tryParse(t.executionDeadline ?? '');
          final alarmStart = deadline == null ? startedAtDt : DateTime.now();
          final targetHours = deadline == null
              ? t.dailyTargetHours
              : deadline.difference(alarmStart).inSeconds / 3600;
          if (targetHours <= 0) continue;
          FCMService().scheduleTaskAlarms(
            taskId: t.plandailyId,
            startedAt: alarmStart,
            targetHours: targetHours,
            unitName: t.unitName,
          );
        }
      }
    }
  }

  // ─────────────────────────────────────────────────
  // DRAFT HELPERS
  // ─────────────────────────────────────────────────

  /// Current drafts map from state.
  Map<String, TaskDraft> _getCurrentDrafts() {
    final s = state;
    if (s is TaskLoaded) return s.drafts;
    if (s is TaskActionLoading) return s.drafts;
    if (s is TaskActionSuccess) return s.drafts;
    if (s is TaskActionError) return s.drafts;
    return {};
  }

  // ─────────────────────────────────────────────────
  // LOAD TASKS
  // ─────────────────────────────────────────────────

  /// Handles loading today's tasks from the API.
  /// Also loads saved drafts from local storage.
  Future<void> _onLoadTodaysTasks(
    LoadTodaysTasksEvent event,
    Emitter<TaskState> emit,
  ) async {
    _selectedDate = event.date;
    _isOvertime = event.isOvertime;
    _forceOwnOnly = event.forceOwnOnly;
    emit(TaskLoading());

    final results = await Future.wait([
      taskRepository.getTodaysTasks(
        date: _selectedDate,
        isOvertime: _isOvertime,
        forceOwnOnly: _forceOwnOnly,
      ),
      taskDraftStorage.getAllDrafts(),
    ]);

    final taskResult = results[0] as dynamic;
    final drafts = results[1] as Map<String, TaskDraft>;

    taskResult.fold(
      (failure) =>
          emit(TaskError(message: failure.message ?? 'Gagal memuat tugas')),
      (tasks) {
        final taskList = tasks as List<TaskEntity>;
        _scheduleBackgroundAlarms(taskList);
        emit(TaskLoaded(tasks: taskList, drafts: drafts));
      },
    );
  }

  /// Handles pull-to-refresh.
  Future<void> _onRefreshTasks(
    RefreshTasksEvent event,
    Emitter<TaskState> emit,
  ) async {
    final currentDrafts = _getCurrentDrafts();
    final result = await taskRepository.getTodaysTasks(
      date: _selectedDate,
      isOvertime: _isOvertime,
      forceOwnOnly: _forceOwnOnly,
    );
    // Also refresh drafts
    final drafts = await taskDraftStorage.getAllDrafts();

    result.fold((failure) {
      final currentState = state;
      if (currentState is TaskLoaded) {
        emit(
          TaskActionError(
            tasks: currentState.tasks,
            drafts: currentDrafts,
            message: failure.message ?? 'Gagal memperbarui tugas',
          ),
        );
      } else {
        emit(TaskError(message: failure.message ?? 'Gagal memperbarui tugas'));
      }
    }, (tasks) => emit(TaskLoaded(tasks: tasks, drafts: drafts)));
  }

  // ─────────────────────────────────────────────────
  // DRAFT FLOW
  // ─────────────────────────────────────────────────

  /// Saves a local draft when mechanic presses "Mulai".
  /// No API call — just saves startTime + photoBefore locally.
  Future<void> _onSaveDraft(
    SaveDraftEvent event,
    Emitter<TaskState> emit,
  ) async {
    final currentTasks = _getCurrentTasks();
    final currentDrafts = _getCurrentDrafts();

    try {
      await taskDraftStorage.saveDraft(event.draft);

      final updatedDrafts = Map<String, TaskDraft>.from(currentDrafts)
        ..[event.draft.plandailyId] = event.draft;

      emit(
        TaskActionSuccess(
          tasks: currentTasks,
          drafts: updatedDrafts,
          message: 'Pekerjaan dimulai — draft tersimpan',
        ),
      );
    } catch (e) {
      emit(
        TaskActionError(
          tasks: currentTasks,
          drafts: currentDrafts,
          message: friendlyMessage(e, fallback: 'Gagal menyimpan draft'),
        ),
      );
    }
  }

  /// Loads all drafts from local storage (e.g. on startup).
  Future<void> _onLoadDrafts(
    LoadDraftsEvent event,
    Emitter<TaskState> emit,
  ) async {
    final currentTasks = _getCurrentTasks();
    final drafts = await taskDraftStorage.getAllDrafts();
    emit(TaskLoaded(tasks: currentTasks, drafts: drafts));
  }

  // ─────────────────────────────────────────────────
  // JOB ACTIONS
  // ─────────────────────────────────────────────────

  /// Handles starting a job execution.
  Future<void> _onStartJob(StartJobEvent event, Emitter<TaskState> emit) async {
    final currentTasks = _getCurrentTasks();
    final currentDrafts = _getCurrentDrafts();

    emit(
      TaskActionLoading(
        tasks: currentTasks,
        drafts: currentDrafts,
        actionTaskId: event.plandailyId,
      ),
    );

    final task = _taskById(currentTasks, event.plandailyId);
    final result = await startJobUseCase(
      StartJobParams(
        plandailyId: event.plandailyId,
        isV2: task?.isV2 ?? false,
        commandId: task?.isV2 == true
            ? _newV2CommandId(_v2StartAction(task), event.plandailyId)
            : null,
        expectedVersion: task?.version,
        v2Action: _v2StartAction(task),
        plannedStartMinute: _v2ResumeStartMinute(task),
        plannedWorkMinutes: _v2ResumeWorkMinutes(task),
      ),
    );

    await result.fold(
      (failure) async {
        await _emitActionFailure(
          emit,
          failure,
          tasks: currentTasks,
          drafts: currentDrafts,
          fallback: 'Gagal memulai pekerjaan',
        );
      },
      (updatedTask) async {
        final refreshResult = await taskRepository.getTodaysTasks(
          date: _selectedDate,
          isOvertime: _isOvertime,
          forceOwnOnly: _forceOwnOnly,
        );
        refreshResult.fold(
          (failure) {
            final updatedTasks = _updateTaskInList(currentTasks, updatedTask);
            emit(
              TaskActionSuccess(
                tasks: updatedTasks,
                drafts: currentDrafts,
                message: 'Pekerjaan dimulai: ${updatedTask.jobName}',
              ),
            );
          },
          (freshTasks) {
            // Schedule background alarms for the started task
            try {
              final t = freshTasks.firstWhere(
                (e) => e.plandailyId == event.plandailyId,
              );
              if (t.startedAt != null) {
                DateTime? startedAtDt = DateTime.tryParse(t.startedAt!);

                // Handle HH:mm format from server
                if (startedAtDt == null &&
                    t.startedAt!.length == 5 &&
                    t.startedAt!.contains(':')) {
                  final parts = t.startedAt!.split(':');
                  final now = DateTime.now();
                  startedAtDt = DateTime(
                    now.year,
                    now.month,
                    now.day,
                    int.parse(parts[0]),
                    int.parse(parts[1]),
                  );
                }

                if (startedAtDt != null) {
                  FCMService().scheduleTaskAlarms(
                    taskId: t.plandailyId,
                    startedAt: startedAtDt,
                    targetHours: t.dailyTargetHours,
                    unitName: t.unitName,
                  );
                }
              }
            } catch (_) {}

            emit(
              TaskActionSuccess(
                tasks: freshTasks,
                drafts: currentDrafts,
                message: 'Pekerjaan dimulai: ${updatedTask.jobName}',
              ),
            );
          },
        );
      },
    );
  }

  Future<void> _onStartTaskFlow(
    StartTaskFlowEvent event,
    Emitter<TaskState> emit,
  ) async {
    final currentTasks = _getCurrentTasks();
    final currentDrafts = _getCurrentDrafts();

    emit(
      TaskActionLoading(
        tasks: currentTasks,
        drafts: currentDrafts,
        actionTaskId: event.plandailyId,
      ),
    );

    try {
      String? finalPhotoBeforePath = event.draft.photoBeforePath;
      final task =
          _taskById(currentTasks, event.plandailyId) ?? currentTasks.first;

      // Upload if it's a local file (doesn't start with http/https)
      if (finalPhotoBeforePath != null &&
          !finalPhotoBeforePath.startsWith('http')) {
        final uploadedUrl = await uploadService.uploadPhoto(
          localPath: finalPhotoBeforePath,
          unit: task.unitName,
          division: task.divisionName,
          job: task.jobName,
          panel: task.panelName,
          type: 'bef',
        );
        if (uploadedUrl == null || uploadedUrl.isEmpty) {
          throw Exception('Upload foto before gagal.');
        }
        finalPhotoBeforePath = uploadedUrl;
      }

      final result = await startJobUseCase(
        StartJobParams(
          plandailyId: event.plandailyId,
          photoBefore1Path: finalPhotoBeforePath,
          isV2: task.isV2,
          commandId: task.isV2
              ? _newV2CommandId(_v2StartAction(task), event.plandailyId)
              : null,
          expectedVersion: task.version,
          v2Action: _v2StartAction(task),
          plannedStartMinute: _v2ResumeStartMinute(task),
          plannedWorkMinutes: _v2ResumeWorkMinutes(task),
        ),
      );

      await result.fold(
        (failure) async {
          await _emitActionFailure(
            emit,
            failure,
            tasks: currentTasks,
            drafts: currentDrafts,
            fallback: 'Gagal memulai pekerjaan',
          );
        },
        (updatedTask) async {
          final storedDraft = event.draft.copyWith(
            photoBeforePath: finalPhotoBeforePath,
          );
          await taskDraftStorage.saveDraft(storedDraft);
          final updatedDrafts = Map<String, TaskDraft>.from(currentDrafts)
            ..[event.draft.plandailyId] = storedDraft;

          final refreshResult = await taskRepository.getTodaysTasks(
            date: _selectedDate,
            isOvertime: _isOvertime,
            forceOwnOnly: _forceOwnOnly,
          );

          refreshResult.fold(
            (failure) {
              final updatedTasks = _updateTaskInList(currentTasks, updatedTask);
              emit(
                TaskActionSuccess(
                  tasks: updatedTasks,
                  drafts: updatedDrafts,
                  message: 'Pekerjaan dimulai: ${updatedTask.jobName}',
                ),
              );
            },
            (freshTasks) {
              emit(
                TaskActionSuccess(
                  tasks: freshTasks,
                  drafts: updatedDrafts,
                  message: 'Pekerjaan dimulai: ${updatedTask.jobName}',
                ),
              );
            },
          );
        },
      );
    } catch (e) {
      emit(
        TaskActionError(
          tasks: currentTasks,
          drafts: currentDrafts,
          message: friendlyMessage(
            e,
            fallback: 'Mohon maaf, terjadi kendala saat memulai pekerjaan',
          ),
        ),
      );
    }
  }

  /// Handles finishing a job execution.
  Future<void> _onFinishJob(
    FinishJobEvent event,
    Emitter<TaskState> emit,
  ) async {
    final currentTasks = _getCurrentTasks();
    final currentDrafts = _getCurrentDrafts();

    emit(
      TaskActionLoading(
        tasks: currentTasks,
        drafts: currentDrafts,
        actionTaskId: event.plandailyId,
      ),
    );

    final task = _taskById(currentTasks, event.plandailyId);
    final result = await taskRepository.finishJobExecution(
      event.plandailyId,
      isV2: task?.isV2 ?? false,
      commandId: task?.isV2 == true
          ? _newV2CommandId('finish', event.plandailyId)
          : null,
      expectedVersion: task?.version,
    );

    await result.fold(
      (failure) async {
        await _emitActionFailure(
          emit,
          failure,
          tasks: currentTasks,
          drafts: currentDrafts,
          fallback: 'Gagal menyelesaikan pekerjaan',
        );
      },
      (updatedTask) async {
        final refreshResult = await taskRepository.getTodaysTasks(
          date: _selectedDate,
          isOvertime: _isOvertime,
          forceOwnOnly: _forceOwnOnly,
        );
        refreshResult.fold(
          (failure) {
            final updatedTasks = _updateTaskInList(currentTasks, updatedTask);
            emit(
              TaskActionSuccess(
                tasks: updatedTasks,
                drafts: currentDrafts,
                message: task?.isV2 == true
                    ? 'Sesi kerja ditutup: ${updatedTask.jobName}'
                    : 'Pekerjaan selesai: ${updatedTask.jobName}',
              ),
            );
          },
          (freshTasks) {
            // Cancel background alarms
            FCMService().cancelTaskAlarms(event.plandailyId);

            emit(
              TaskActionSuccess(
                tasks: freshTasks,
                drafts: currentDrafts,
                message: task?.isV2 == true
                    ? 'Sesi kerja ditutup: ${updatedTask.jobName}'
                    : 'Pekerjaan selesai: ${updatedTask.jobName}',
              ),
            );
          },
        );
      },
    );
  }

  // ─────────────────────────────────────────────────
  // SUBMIT EXECUTION (POST TO API + DELETE DRAFT)
  // ─────────────────────────────────────────────────

  /// Submits the full execution log to the API.
  /// On success, deletes the local draft for this task.
  Future<void> _onSubmitExecution(
    SubmitExecutionEvent event,
    Emitter<TaskState> emit,
  ) async {
    final log = event.executionLog;
    final currentTasks = _getCurrentTasks();
    final currentDrafts = _getCurrentDrafts();

    emit(
      TaskActionLoading(
        tasks: currentTasks,
        drafts: currentDrafts,
        actionTaskId: log.plandailyId,
      ),
    );

    try {
      final task = currentTasks.firstWhere(
        (t) => t.plandailyId == log.plandailyId,
        orElse: () => currentTasks.first,
      );

      String? processUrl = log.photoProcess;
      if (processUrl != null && !processUrl.startsWith('http')) {
        final uploaded = await uploadService.uploadPhoto(
          localPath: processUrl,
          unit: task.unitName,
          division: task.divisionName,
          job: task.jobName,
          panel: task.panelName,
          type: 'pro',
        );
        if (uploaded == null || uploaded.isEmpty) {
          throw Exception('Upload foto progress gagal.');
        }
        processUrl = uploaded;
      }

      String? afterUrl = log.photoAfter;
      if (afterUrl != null && !afterUrl.startsWith('http')) {
        final uploaded = await uploadService.uploadPhoto(
          localPath: afterUrl,
          unit: task.unitName,
          division: task.divisionName,
          job: task.jobName,
          panel: task.panelName,
          type: 'aft',
        );
        if (uploaded == null || uploaded.isEmpty) {
          throw Exception('Upload foto after gagal.');
        }
        afterUrl = uploaded;
      }

      String? beforeUrl = log.photoBefore;
      if (beforeUrl != null && !beforeUrl.startsWith('http')) {
        final uploaded = await uploadService.uploadPhoto(
          localPath: beforeUrl,
          unit: task.unitName,
          division: task.divisionName,
          job: task.jobName,
          panel: task.panelName,
          type: 'bef',
        );
        if (uploaded == null || uploaded.isEmpty) {
          throw Exception('Upload foto before gagal.');
        }
        beforeUrl = uploaded;
      }

      final v2Action = task.isV2
          ? log.v2Action ?? 'finish'
          : null;
      final updatedLog = log.copyWith(
        photoBefore: beforeUrl,
        photoProcess: processUrl,
        photoAfter: afterUrl,
        isV2: task.isV2,
        v2Action: v2Action,
        commandId: v2Action != null
            ? _newV2CommandId(v2Action, log.plandailyId)
            : null,
        expectedVersion: task.version,
      );

      late TaskEntity lastUpdatedTask;
      final isDoneSubmission = v2Action != null
          ? v2Action == 'finish'
          : updatedLog.isDone;
      final result = await taskRepository.submitTaskExecution(updatedLog);

      bool isError = false;
      await result.fold(
        (failure) async {
          isError = true;
          await _emitActionFailure(
            emit,
            failure,
            tasks: currentTasks,
            drafts: currentDrafts,
            fallback: 'Gagal mensubmit pekerjaan',
          );
        },
        (updatedTask) async {
          lastUpdatedTask = updatedTask;
        },
      );
      if (isError) return;

      // If we reach here, submitted successfully
      FCMService().cancelTaskAlarms(log.plandailyId);
      await taskDraftStorage.deleteDraft(log.plandailyId);
      final updatedDrafts = Map<String, TaskDraft>.from(currentDrafts)
        ..remove(log.plandailyId);

      final refreshResult = await taskRepository.getTodaysTasks(
        date: _selectedDate,
        isOvertime: _isOvertime,
        forceOwnOnly: _forceOwnOnly,
      );

      refreshResult.fold(
        (failure) {
          final updatedTasks = _updateTaskInList(currentTasks, lastUpdatedTask);
          emit(
            TaskActionSuccess(
              tasks: updatedTasks,
              drafts: updatedDrafts,
              message: task.isV2
                  ? (isDoneSubmission
                        ? 'Sesi kerja ditutup'
                        : 'Pekerjaan dijeda')
                  : (isDoneSubmission
                        ? 'Pekerjaan selesai disimpan'
                        : 'Progress pekerjaan disimpan'),
            ),
          );
        },
        (freshTasks) {
          emit(
            TaskActionSuccess(
              tasks: freshTasks,
              drafts: updatedDrafts,
              message: task.isV2
                  ? (isDoneSubmission
                        ? 'Sesi kerja ditutup'
                        : 'Pekerjaan dijeda')
                  : (isDoneSubmission
                        ? 'Pekerjaan selesai disimpan'
                        : 'Progress pekerjaan disimpan'),
            ),
          );
        },
      );
    } catch (e) {
      emit(
        TaskActionError(
          tasks: currentTasks,
          drafts: currentDrafts,
          message: friendlyMessage(e, fallback: 'Gagal menyiapkan data submit'),
        ),
      );
    }
  }

  // ─────────────────────────────────────────────────
  // COMMON HELPERS
  // ─────────────────────────────────────────────────
  List<TaskEntity> _getCurrentTasks() {
    final s = state;
    if (s is TaskLoaded) return s.tasks;
    if (s is TaskActionLoading) return s.tasks;
    if (s is TaskActionSuccess) return s.tasks;
    if (s is TaskActionError) return s.tasks;
    return [];
  }

  TaskEntity? _taskById(List<TaskEntity> tasks, String plandailyId) {
    for (final task in tasks) {
      if (task.plandailyId == plandailyId) return task;
    }
    return null;
  }

  String _newV2CommandId(String action, String planId) {
    final now = DateTime.now().toUtc().microsecondsSinceEpoch;
    return 'mobile-v2-$action-$planId-$now';
  }

  Future<void> _emitActionFailure(
    Emitter<TaskState> emit,
    Object failure, {
    required List<TaskEntity> tasks,
    required Map<String, TaskDraft> drafts,
    required String fallback,
  }) async {
    if (!JobPlanCommandFeedback.shouldRefresh(failure)) {
      final message = failure is Failure
          ? failure.message ?? fallback
          : friendlyMessage(failure, fallback: fallback);
      emit(TaskActionError(tasks: tasks, drafts: drafts, message: message));
      return;
    }

    final message = JobPlanCommandFeedback.message(failure);
    final refreshResult = await taskRepository.getTodaysTasks(
      date: _selectedDate,
      isOvertime: _isOvertime,
      forceOwnOnly: _forceOwnOnly,
    );
    refreshResult.fold(
      (_) => emit(
        TaskActionError(
          tasks: tasks,
          drafts: drafts,
          message: message.isEmpty ? fallback : message,
        ),
      ),
      (freshTasks) => emit(
        TaskActionError(
          tasks: freshTasks,
          drafts: drafts,
          message: message.isEmpty ? fallback : message,
        ),
      ),
    );
  }

  String _v2StartAction(TaskEntity? task) {
    return task?.canResume == true ? 'resume' : 'start';
  }

  int? _v2ResumeStartMinute(TaskEntity? task) {
    if (task?.canResume != true) return null;
    final now = DateTime.now();
    return (now.hour * 60) + now.minute;
  }

  int? _v2ResumeWorkMinutes(TaskEntity? task) {
    if (task?.canResume != true) return null;
    final targetMinutes = (task!.dailyTargetHours * 60).round();
    final remainingFromTarget = targetMinutes - task.accumulatedMinutes;
    if (remainingFromTarget > 0) return remainingFromTarget;

    final fallbackMinutes =
        ((task.remainingHours > 0
                    ? task.remainingHours
                    : task.dailyTargetHours) *
                60)
            .round();
    return fallbackMinutes > 0 ? fallbackMinutes : 1;
  }

  List<TaskEntity> _updateTaskInList(
    List<TaskEntity> tasks,
    TaskEntity updatedTask,
  ) {
    return tasks
        .map(
          (task) =>
              task.plandailyId == updatedTask.plandailyId ? updatedTask : task,
        )
        .toList();
  }
}

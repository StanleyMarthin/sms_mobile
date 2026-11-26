/*
Tujuan: Entity payload submit sesi kerja operator untuk task execution.
Caller: TaskExecutionSheet, TaskBloc, repository task execution.
Dependensi: equatable.
Main Functions: TaskExecutionLog constructor, isDone, copyWith.
Side Effects: Tidak ada; hanya representasi data in-memory.
*/
import 'package:equatable/equatable.dart';

class TaskExecutionLog extends Equatable {
  /// Reference to the daily assignment.
  /// From: trx_jobdesc_plandaily.id
  final String plandailyId;

  /// ISO 8601 timestamp when mechanic started working.
  /// Example: "2026-03-04T08:00:00Z"
  final String startTime;

  /// ISO 8601 timestamp when mechanic finished working.
  /// Example: "2026-03-04T12:00:00Z"
  final String finishTime;

  /// Break duration in minutes (e.g. 60 = 1 hour lunch break).
  final int breakDurationMinutes;

  /// Current progress percentage (0–100).
  /// Self-reported by the mechanic via manual number input.
  final double progressPercent;

  /// Task status aligned with backend submit flow: `pending` atau `done`.
  final String status;

  /// File path to the "Before" photo (optional).
  final String? photoBefore;

  /// File path to the "Process" photo (optional).
  final String? photoProcess;

  /// File path to the "After" photo (required).
  final String? photoAfter;

  /// Optional daily notes / catatan harian.
  final String? dailyNotes;

  /// V2 execution command metadata. Legacy payload leaves these null/false.
  final bool isV2;
  final String? commandId;
  final int? expectedVersion;
  final String? v2Action;

  const TaskExecutionLog({
    required this.plandailyId,
    required this.startTime,
    required this.finishTime,
    required this.breakDurationMinutes,
    required this.progressPercent,
    required this.status,
    this.photoBefore,
    this.photoProcess,
    this.photoAfter,
    this.dailyNotes,
    this.isV2 = false,
    this.commandId,
    this.expectedVersion,
    this.v2Action,
  });

  /// V2 session actions are separate from the submitted job status.
  bool get isDone => status == 'done';

  TaskExecutionLog copyWith({
    String? plandailyId,
    String? startTime,
    String? finishTime,
    int? breakDurationMinutes,
    double? progressPercent,
    String? status,
    String? photoBefore,
    String? photoProcess,
    String? photoAfter,
    String? dailyNotes,
    bool? isV2,
    String? commandId,
    int? expectedVersion,
    String? v2Action,
  }) {
    return TaskExecutionLog(
      plandailyId: plandailyId ?? this.plandailyId,
      startTime: startTime ?? this.startTime,
      finishTime: finishTime ?? this.finishTime,
      breakDurationMinutes: breakDurationMinutes ?? this.breakDurationMinutes,
      progressPercent: progressPercent ?? this.progressPercent,
      status: status ?? this.status,
      photoBefore: photoBefore ?? this.photoBefore,
      photoProcess: photoProcess ?? this.photoProcess,
      photoAfter: photoAfter ?? this.photoAfter,
      dailyNotes: dailyNotes ?? this.dailyNotes,
      isV2: isV2 ?? this.isV2,
      commandId: commandId ?? this.commandId,
      expectedVersion: expectedVersion ?? this.expectedVersion,
      v2Action: v2Action ?? this.v2Action,
    );
  }

  @override
  List<Object?> get props => [
    plandailyId,
    startTime,
    finishTime,
    breakDurationMinutes,
    progressPercent,
    status,
    photoBefore,
    photoProcess,
    photoAfter,
    dailyNotes,
    isV2,
    commandId,
    expectedVersion,
    v2Action,
  ];
}

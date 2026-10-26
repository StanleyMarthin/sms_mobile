/*
Tujuan: Entity domain QC legacy dan QC V2 queue/result.
Caller: QcRepository, QC pages, dan Flutter tests.
Dependensi: dart:convert.
Main Functions: QcItem, QcV2QueueItem, QcV2SubmitResult.
Side Effects: Tidak ada; hanya struktur data dan serialization helper.
*/

import 'dart:convert';

class QcDivision {
  final String divisionId;
  final String divisionName;
  final int totalItem;

  QcDivision({
    required this.divisionId,
    required this.divisionName,
    required this.totalItem,
  });
}

class QcItem {
  QcItem({
    required this.qcId,
    required this.coreId,
    required this.unitId,
    required this.unitName,
    required this.panelName,
    required this.jobName,
    required this.mechanicDivision,
    this.picName,
    required this.totalActualHours,
    required this.targetHoursRevised,
    required this.countdownStatus,
    this.qcLevel,
    this.qcLastStatus,
    this.qcNotes,
    this.inspectionDurationMinutes,
    this.remainingHours,
    this.reworkDate,
  });

  final String qcId;
  final String coreId;
  final String unitId;
  final String unitName;
  final String panelName;
  final String jobName;
  final String mechanicDivision;
  final String? picName;
  final double totalActualHours;
  final double targetHoursRevised;
  final String countdownStatus;

  /// Level QC tertinggi yang sudah pernah dilakukan pada countdown ini.
  final String? qcLevel;

  /// LOLOS / TIDAK_LOLOS — hasil QC terakhir
  final String? qcLastStatus;

  final String? qcNotes;
  final int? inspectionDurationMinutes;
  final double? remainingHours;
  final String? reworkDate;

  String toJson() => jsonEncode({
    'qcId': qcId,
    'coreId': coreId,
    'unitId': unitId,
    'unitName': unitName,
    'panelName': panelName,
    'jobName': jobName,
    'mechanicDivision': mechanicDivision,
    'picName': picName,
    'totalActualHours': totalActualHours,
    'targetHoursRevised': targetHoursRevised,
    'countdownStatus': countdownStatus,
    'qcLevel': qcLevel,
    'qcLastStatus': qcLastStatus,
    'qcNotes': qcNotes,
    'inspectionDurationMinutes': inspectionDurationMinutes,
    'remainingHours': remainingHours,
    'reworkDate': reworkDate,
  });

  factory QcItem.fromJson(String jsonStr) {
    final map = jsonDecode(jsonStr) as Map<String, dynamic>;
    return QcItem(
      qcId: map['qcId'] as String,
      coreId: map['coreId'] as String,
      unitId: map['unitId'] as String,
      unitName: map['unitName'] as String,
      panelName: map['panelName'] as String,
      jobName: map['jobName'] as String,
      mechanicDivision: map['mechanicDivision'] as String,
      picName: map['picName'] as String?,
      totalActualHours: (map['totalActualHours'] as num).toDouble(),
      targetHoursRevised: (map['targetHoursRevised'] as num).toDouble(),
      countdownStatus: map['countdownStatus'] as String,
      qcLevel: map['qcLevel'] as String?,
      qcLastStatus: map['qcLastStatus'] as String?,
      qcNotes: map['qcNotes'] as String?,
      inspectionDurationMinutes: map['inspectionDurationMinutes'] as int?,
      remainingHours: (map['remainingHours'] as num?)?.toDouble(),
      reworkDate: map['reworkDate'] as String?,
    );
  }
}

class QcUnitGroup {
  QcUnitGroup({
    required this.unitId,
    required this.unitName,
    required this.jobdescs,
  });

  final String unitId;
  final String unitName;
  final List<QcItem> jobdescs;
}

class QcPagedResponse {
  final List<QcUnitGroup> groups;
  final bool hasMore;
  final int page;
  final int total;

  QcPagedResponse({
    required this.groups,
    required this.hasMore,
    required this.page,
    required this.total,
  });
}

class QcV2QueueItem {
  const QcV2QueueItem({
    required this.coreId,
    required this.carId,
    required this.unitName,
    required this.panelId,
    required this.panelName,
    required this.countdownName,
    required this.countdownStatus,
    required this.remainingHours,
    required this.qcState,
    required this.validatedPlanCount,
    required this.validatedPlanIds,
    required this.version,
    this.latestQcResult,
    this.latestQcLevel,
  });

  final String coreId;
  final String carId;
  final String unitName;
  final String panelId;
  final String panelName;
  final String countdownName;
  final String countdownStatus;
  final double remainingHours;
  final String qcState;
  final String? latestQcResult;
  final String? latestQcLevel;
  final int validatedPlanCount;
  final List<String> validatedPlanIds;
  final int version;
}

class QcV2PagedResponse {
  const QcV2PagedResponse({
    required this.items,
    required this.hasMore,
    required this.page,
    required this.total,
  });

  final List<QcV2QueueItem> items;
  final bool hasMore;
  final int page;
  final int total;
}

class QcV2SubmitResult {
  const QcV2SubmitResult({
    required this.qcId,
    required this.result,
    required this.reused,
    required this.version,
    this.remainingHours,
    this.nextAction,
  });

  final String qcId;
  final String result;
  final bool reused;
  final int version;
  final double? remainingHours;
  final String? nextAction;
}

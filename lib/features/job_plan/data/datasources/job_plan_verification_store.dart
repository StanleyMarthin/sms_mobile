/*
Tujuan: Menyimpan command monitoring/validasi agar retry memakai payload yang sama setelah aplikasi dibuka lagi.
Caller: JobPlanVerificationView dan JobPlanValidationPage.
Dependensi: SharedPreferences, CommandMetadata.
Main Functions: JobPlanVerificationStore, PendingJobPlanVerification.
Side Effects: Baca/tulis preferensi lokal dengan kunci pengguna dan plan.
*/
library;

import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import '../../domain/entities/job_plan.dart';

class PendingJobPlanVerification {
  const PendingJobPlanVerification({
    required this.metadata,
    required this.verifiedTotal,
    this.progress,
    this.note,
    this.actualStart,
    this.actualFinish,
  });
  final CommandMetadata metadata;
  final int verifiedTotal;
  final int? progress;
  final String? note;
  final String? actualStart;
  final String? actualFinish;

  Map<String, Object?> toJson() => {
    'commandId': metadata.commandId,
    'expectedVersion': metadata.expectedVersion,
    'verifiedTotalMinutes': verifiedTotal,
    'progressSeen': progress,
    'note': note,
    if (actualStart != null) 'actualStart': actualStart,
    if (actualFinish != null) 'actualFinish': actualFinish,
  };

  factory PendingJobPlanVerification.fromJson(Map<String, dynamic> json) =>
      PendingJobPlanVerification(
        metadata: CommandMetadata(
          commandId: json['commandId'] as String,
          expectedVersion: json['expectedVersion'] as int,
        ),
        verifiedTotal: json['verifiedTotalMinutes'] as int,
        progress: json['progressSeen'] as int?,
        note: json['note'] as String?,
        actualStart: json['actualStart'] as String?,
        actualFinish: json['actualFinish'] as String?,
      );
}

class JobPlanVerificationStore {
  const JobPlanVerificationStore(this.userId, {this.operation = 'monitoring'});
  final String userId;
  final String operation;
  String get _prefix =>
      'job_plan_${operation}_pending:${Uri.encodeComponent(userId)}:';
  String _key(String planId) => '$_prefix${Uri.encodeComponent(planId)}';

  Future<Map<String, PendingJobPlanVerification>> load() async {
    if (userId.isEmpty) return {};
    final prefs = await SharedPreferences.getInstance();
    final result = <String, PendingJobPlanVerification>{};
    for (final key in prefs.getKeys().where((key) => key.startsWith(_prefix))) {
      final json = jsonDecode(prefs.getString(key)!) as Map<String, dynamic>;
      result[Uri.decodeComponent(key.substring(_prefix.length))] =
          PendingJobPlanVerification.fromJson(json);
    }
    return result;
  }

  Future<void> save(String planId, PendingJobPlanVerification command) async {
    if (userId.isEmpty) throw StateError('Sesi pengguna tidak ditemukan.');
    final prefs = await SharedPreferences.getInstance();
    if (!await prefs.setString(_key(planId), jsonEncode(command.toJson()))) {
      throw StateError('Verifikasi belum tersimpan. Coba lagi.');
    }
  }

  Future<void> clear(String planId) async {
    final prefs = await SharedPreferences.getInstance();
    if (!await prefs.remove(_key(planId))) {
      throw StateError('Verifikasi belum dapat dibersihkan. Coba lagi.');
    }
  }
}

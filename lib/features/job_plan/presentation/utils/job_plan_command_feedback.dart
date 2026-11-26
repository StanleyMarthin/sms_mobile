/*
Tujuan: Helper pesan aman dan sinyal refresh untuk konflik command Job Plan.
Caller: Page mutation Job Plan dan unit test.
Dependensi: DioException, Failure, ApiClient, friendlyMessage.
Main Functions: JobPlanCommandFeedback.
Side Effects: Tidak ada.
*/
library;

import 'package:dio/dio.dart';
import 'package:sm_system/core/errors/error_message.dart';
import 'package:sm_system/core/errors/failures.dart';
import 'package:sm_system/core/network/api_client.dart';

abstract class JobPlanCommandFeedback {
  static bool draftSubmissionRejectedBeforeCommit(Object error) {
    final status = switch (error) {
      Failure failure => failure.statusCode,
      DioException failure => failure.response?.statusCode,
      _ => null,
    };
    if (status != null && (status < 400 || status >= 500)) return false;
    if (error is DioException && error.type != DioExceptionType.badResponse) {
      return false;
    }
    return {
      'ERR_COUNTDOWN_CAPACITY',
      'ERR_DAILY_CAPACITY',
      'ERR_EMPLOYEE_TIME_CONFLICT',
      'ERR_PANEL_TIME_CONFLICT',
      'ERR_UNIT_ON_HOLD',
      'ERR_APPROVAL_FORBIDDEN',
      'ERR_FORBIDDEN',
      'ERR_UNAUTHORIZED',
      'FORBIDDEN',
      'UNAUTHORIZED',
      'ERR_EMPLOYEE_INVALID',
      'ERR_CORE_REQUIRED',
      'ERR_PANEL_REQUIRED',
      'ERR_JOBDESC_REQUIRED',
      'ERR_COUNTDOWN_NOT_FOUND',
      'ERR_CORE_NOT_V2_ELIGIBLE',
      'ERR_V2_DISABLED',
    }.contains(_code(error));
  }

  static bool monitoringRejectedBeforeCommit(Object error) => {
    'ERR_APPROVAL_FORBIDDEN',
    'ERR_FORBIDDEN',
    'ERR_UNAUTHORIZED',
    'ERR_STALE_PLAN',
    'ERR_CORRECTION_NOTE_REQUIRED',
    'ERR_ACTUAL_CORRECTION_NOT_FINISHED',
    'ERR_INVALID_ACTUAL_TIME',
    'ERR_MONITORING_COMPLETE',
    'ERR_PROGRESS_DECREASE',
    'ERR_INVALID_VERIFY_TOTAL',
    'ERR_UNVERIFIED_WORK_REMAINS',
    'ERR_INVALID_TRANSITION',
    'ERR_PROJECTION_NOT_READY',
    'ERR_PROJECTION_IDENTITY_CONFLICT',
    'ERR_COUNTDOWN_NOT_FOUND',
    'ERR_COUNTDOWN_VERIFIED_OVERFLOW',
    'ERR_COUNTDOWN_LEDGER_CONFLICT',
    'ERR_ACTUAL_LEDGER_LOCKED',
  }.contains(_code(error));

  static bool shouldRefresh(Object error) {
    final code = _code(error);
    return {
      'ERR_STALE_PLAN',
      'ERR_IDEMPOTENCY_CONFLICT',
      'ERR_INVALID_TRANSITION',
      'ERR_EMPLOYEE_ALREADY_RUNNING',
    }.contains(code);
  }

  static String message(Object error) {
    return switch (_code(error)) {
      'ERR_STALE_PLAN' => 'Data Job Plan berubah. Memuat ulang data terbaru.',
      'ERR_IDEMPOTENCY_CONFLICT' =>
        'Command ID sudah dipakai untuk data berbeda.',
      'ERR_INVALID_TRANSITION' =>
        'Status Job Plan sudah berubah. Memuat ulang data terbaru.',
      'ERR_EMPLOYEE_ALREADY_RUNNING' =>
        'PIC masih menjalankan pekerjaan lain. Memuat ulang jadwal terbaru.',
      _ => friendlyMessage(error, fallback: 'Gagal memproses Job Plan'),
    };
  }

  static String? _code(Object error) {
    if (error is Failure) return error.errorCode;
    if (error is DioException) {
      final mapped = ApiClient.mapDioError(error);
      return mapped.errorCode;
    }
    return null;
  }
}

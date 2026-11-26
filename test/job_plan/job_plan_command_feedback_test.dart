/*
Tujuan: Mengunci pesan konflik command/version Job Plan dan sinyal refresh.
Caller: Flutter test runner.
Dependensi: Failure dan JobPlanCommandFeedback.
Main Functions: main().
Side Effects: Tidak ada.
*/

import 'package:flutter_test/flutter_test.dart';
import 'package:dio/dio.dart';
import 'package:sm_system/core/errors/failures.dart';
import 'package:sm_system/features/job_plan/presentation/utils/job_plan_command_feedback.dart';

void main() {
  test(
    'single draft definitive rejection permits correcting capacity hold and scope',
    () {
      for (final code in [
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
      ]) {
        expect(
          JobPlanCommandFeedback.draftSubmissionRejectedBeforeCommit(
            ClientFailure(errorCode: code),
          ),
          isTrue,
          reason: code,
        );
        final request = RequestOptions(path: '/sm/job-plans/v2');
        expect(
          JobPlanCommandFeedback.draftSubmissionRejectedBeforeCommit(
            DioException(
              requestOptions: request,
              type: DioExceptionType.badResponse,
              response: Response(
                requestOptions: request,
                statusCode: 409,
                data: {'errorCode': code},
              ),
            ),
          ),
          isTrue,
          reason: 'Dio $code',
        );
      }
    },
  );

  test(
    'unknown network and postcommit errors retain exact submission retry',
    () {
      for (final code in [
        'ERR_NOT_FOUND',
        'ERR_DRAFT_NOT_FOUND',
        'ERR_INVALID_TRANSITION',
        'ERR_INVALID_TIME_RANGE',
        'ERR_STALE_PLAN',
        'ERR_IDEMPOTENCY_CONFLICT',
        'ERR_COMMAND_IN_PROGRESS',
        'ERR_REDIS_UNAVAILABLE',
        'ERR_PROJECTION_FAILED',
        'ERR_PROJECTION_IDENTITY_CONFLICT',
        'ERR_NOTIFICATION_QUEUE',
        'ERR_NOTIFICATION_RECIPIENTS',
        'ERR_BAD_REQUEST',
        'ERR_UNEXPECTED',
      ]) {
        expect(
          JobPlanCommandFeedback.draftSubmissionRejectedBeforeCommit(
            ClientFailure(errorCode: code),
          ),
          isFalse,
          reason: code,
        );
      }
      expect(
        JobPlanCommandFeedback.draftSubmissionRejectedBeforeCommit(
          const ClientFailure(statusCode: 400),
        ),
        isFalse,
      );
      expect(
        JobPlanCommandFeedback.draftSubmissionRejectedBeforeCommit(
          const ServerFailure(
            statusCode: 500,
            errorCode: 'ERR_COUNTDOWN_CAPACITY',
          ),
        ),
        isFalse,
      );
      final request = RequestOptions(path: '/sm/job-plans/v2');
      expect(
        JobPlanCommandFeedback.draftSubmissionRejectedBeforeCommit(
          DioException(
            requestOptions: request,
            type: DioExceptionType.receiveTimeout,
          ),
        ),
        isFalse,
      );
      expect(
        JobPlanCommandFeedback.draftSubmissionRejectedBeforeCommit(
          DioException(
            requestOptions: request,
            type: DioExceptionType.badResponse,
            response: Response(
              requestOptions: request,
              statusCode: 500,
              data: {'errorCode': 'ERR_COUNTDOWN_CAPACITY'},
            ),
          ),
        ),
        isFalse,
      );
      expect(
        JobPlanCommandFeedback.draftSubmissionRejectedBeforeCommit(
          StateError('unknown'),
        ),
        isFalse,
      );
    },
  );

  test('stale plan conflict asks UI to refresh backend state', () {
    const failure = ClientFailure(errorCode: 'ERR_STALE_PLAN');

    expect(JobPlanCommandFeedback.shouldRefresh(failure), isTrue);
    expect(
      JobPlanCommandFeedback.message(failure),
      'Data Job Plan berubah. Memuat ulang data terbaru.',
    );
  });

  test('idempotency conflict is shown without backend details', () {
    const failure = ClientFailure(errorCode: 'ERR_IDEMPOTENCY_CONFLICT');

    expect(JobPlanCommandFeedback.shouldRefresh(failure), isTrue);
    expect(
      JobPlanCommandFeedback.message(failure),
      'Command ID sudah dipakai untuk data berbeda.',
    );
  });

  test('invalid transition asks UI to reload latest state', () {
    const failure = ClientFailure(errorCode: 'ERR_INVALID_TRANSITION');

    expect(JobPlanCommandFeedback.shouldRefresh(failure), isTrue);
    expect(
      JobPlanCommandFeedback.message(failure),
      'Status Job Plan sudah berubah. Memuat ulang data terbaru.',
    );
  });

  test('employee already running uses execution-specific message', () {
    const failure = ClientFailure(errorCode: 'ERR_EMPLOYEE_ALREADY_RUNNING');

    expect(JobPlanCommandFeedback.shouldRefresh(failure), isTrue);
    expect(
      JobPlanCommandFeedback.message(failure),
      'PIC masih menjalankan pekerjaan lain. Memuat ulang jadwal terbaru.',
    );
  });
}

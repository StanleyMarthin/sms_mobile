/*
Tujuan: Mengunci eligibility approval dari grant dan aksi backend tanpa nama role.
Caller: Flutter test runner.
Dependensi: JobPlanApprovalGate.
Main Functions: main.
Side Effects: Tidak ada.
*/
import 'package:flutter_test/flutter_test.dart';
import 'package:sm_system/features/job_plan/presentation/utils/job_plan_approval_gate.dart';

void main() {
  test('review requires both permission and server approve action', () {
    expect(
      JobPlanApprovalGate.canReview(
        permissionGranted: true,
        availableActions: ['approve', 'reject'],
      ),
      true,
    );
    expect(
      JobPlanApprovalGate.canReview(
        permissionGranted: false,
        availableActions: ['approve'],
      ),
      false,
    );
    expect(
      JobPlanApprovalGate.canReview(
        permissionGranted: true,
        availableActions: [],
      ),
      false,
    );
    expect(
      JobPlanApprovalGate.canReview(
        permissionGranted: true,
        availableActions: ['monitor'],
      ),
      false,
    );
  });
  test('unknown or missing actions fail closed', () {
    expect(
      JobPlanApprovalGate.canReview(
        permissionGranted: true,
        availableActions: ['APPROVE', 'unknown'],
      ),
      false,
    );
  });
}

/*
Tujuan: Memakai grant permission dan aksi review authoritative dari backend.
Caller: JobPlanPage approval list/detail dan unit test job plan.
Dependensi: Tidak ada.
Main Functions: JobPlanApprovalGate.canReview().
Side Effects: Tidak ada.
*/

class JobPlanApprovalGate {
  JobPlanApprovalGate._();

  static bool canReview({
    required bool permissionGranted,
    required Iterable<String> availableActions,
  }) => permissionGranted && availableActions.contains('approve');
}

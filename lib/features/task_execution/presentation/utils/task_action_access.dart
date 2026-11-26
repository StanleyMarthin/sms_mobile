/*
Tujuan: Memeriksa permission eksekusi sesuai aksi tanpa grant dari role.
Caller: TaskCard, TaskStartSheet, TaskExecutionSheet.
Dependensi: SessionManager dan service locator.
Main Functions: canPerformTaskAction.
Side Effects: Membaca snapshot session lokal.
*/
import '../../../../core/di/injection.dart';
import '../../../../core/session/session_manager.dart';

bool canPerformTaskAction(String action) {
  if (!sl.isRegistered<SessionManager>()) return false;
  final permission = switch (action) {
    'start' || 'resume' => Perms.taskExecute,
    'hold' => Perms.taskBreak,
    'finish' => Perms.taskSubmit,
    'pending' || 'cancel' => Perms.taskPending,
    _ => '',
  };
  final session = sl<SessionManager>();
  return session.mobileEnabled &&
      permission.isNotEmpty &&
      session.hasPerm(permission);
}

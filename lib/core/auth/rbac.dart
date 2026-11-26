/*
Tujuan: Memetakan permission backend ke aksi dan route mobile tanpa grant dari nama role.
Caller: Guard, router, menu dan fitur mobile.
Dependensi: SessionManager dan service locator.
Main Functions: hasPermission, getPermissions, canOpenMobileRoute; UserRole untuk presentasi.
Side Effects: Membaca snapshot session, tanpa HTTP atau DB write.
*/
import '../di/injection.dart';
import '../session/session_manager.dart';

/// Canonical role buckets for legacy guard compatibility.
enum UserRole {
  op,
  kd,
  adv,
  pm;

  static UserRole? fromString(String? value) {
    if (value == null) return null;
    return switch (_normalizeRole(value)) {
      'op' || 'team_lapangan' || 'field' => UserRole.op,
      'kd' || 'ketua_divisi' || 'kepala_divisi' => UserRole.kd,
      'adv' || 'advisor' => UserRole.adv,
      'kp' ||
      'pm' ||
      'mp' ||
      'global' ||
      'manager_produksi' ||
      'kepala_produksi' ||
      'manager_operational' ||
      'admin' ||
      'mis' => UserRole.pm,
      _ => null,
    };
  }

  static UserRole? fromSession(SessionManager session) {
    final bucket = (session.accessBucket ?? '').trim().toUpperCase();
    switch (bucket) {
      case 'FIELD':
        return UserRole.op;
      case 'KD':
        return UserRole.kd;
      case 'ADV':
        return UserRole.adv;
      case 'KP':
      case 'GLOBAL':
        return UserRole.pm;
      default:
        return fromString(session.rawRoleName ?? session.role);
    }
  }
}

enum Permission {
  jobPlanCreate,
  jobPlanReview,
  jobPlanUpdate,
  woCreate,
  woApproveAdvisor,
  woApprovePm,
  woReject,
  woExtensionRequest,
  woExtensionApprove,
  woView,
  qcView,
  qcSubmit,
  qcValidate,
  unitsView,
  countdownView,
  countdownDetailView,
  countdownSubmitApproval,
  countdownMarkQcReady,
  countdownRequestRevision,
  monitoringView,
  prView,
  prCreate,
  prApprove,
  prReject,
  wovView,
  wovCreate,
  wovApprove,
  wovReject,
  wovUpdate,
  taskExecute,
  taskView,
  taskAssign,
  taskCheckpoint,
  warehouseRequest,
  warehouseApprove,
  warehouseLogsView,
  profileView,
  notificationsView,
  unitCatalogView,
  unitCatalogSurvey,
  unitCatalogCreateJobdesc,
  dashboardKd,
  dashboardMechanic,
}

Map<Permission, List<String>> _permissionCodeMap = {
  Permission.jobPlanCreate: [Perms.jobPlanCreate],
  Permission.jobPlanReview: [Perms.jobPlanReview],
  Permission.jobPlanUpdate: [Perms.jobPlanUpdate],
  Permission.woCreate: [Perms.woCreate],
  Permission.woApproveAdvisor: [Perms.woApproveAdvisor, Perms.woApprove],
  Permission.woApprovePm: [Perms.woApprovePm, Perms.woApprove],
  Permission.woReject: [Perms.woReject],
  Permission.woExtensionRequest: [Perms.woExtensionRequest],
  Permission.woExtensionApprove: [Perms.woExtensionApprove],
  Permission.woView: [Perms.woView, Perms.woCreate, Perms.woApprove],
  Permission.qcView: [Perms.qcView, Perms.qcSubmit, Perms.qcValidate],
  Permission.qcSubmit: [Perms.qcSubmit],
  Permission.qcValidate: [Perms.qcValidate],
  Permission.unitsView: [Perms.unitsView],
  Permission.countdownView: [Perms.countdownView],
  Permission.countdownDetailView: [
    Perms.countdownDetailView,
    Perms.monitoringDetail,
  ],
  Permission.countdownSubmitApproval: [Perms.countdownSubmitApproval],
  Permission.countdownMarkQcReady: [Perms.countdownMarkQcReady],
  Permission.countdownRequestRevision: [Perms.countdownRequestRevision],
  Permission.monitoringView: [Perms.monitoringView],
  Permission.prView: [Perms.prView, Perms.prCreate, Perms.prApprove],
  Permission.prCreate: [Perms.prCreate],
  Permission.prApprove: [Perms.prApprove],
  Permission.prReject: [Perms.prApprove],
  Permission.wovView: [Perms.vendorView, Perms.wovCreate, Perms.vendorApprove],
  Permission.wovCreate: [Perms.wovCreate, Perms.vendorCreate],
  Permission.wovApprove: [Perms.vendorApprove],
  Permission.wovReject: [Perms.vendorApprove],
  Permission.wovUpdate: [
    Perms.wovUpdate,
    Perms.vendorUpdateStatus,
    Perms.vendorReceive,
  ],
  Permission.taskExecute: [Perms.taskExecute],
  Permission.taskView: [Perms.taskView],
  Permission.taskAssign: [Perms.taskAssign],
  Permission.taskCheckpoint: [Perms.taskCheckpoint],
  Permission.warehouseRequest: [Perms.warehouseRequest],
  Permission.warehouseApprove: [
    Perms.warehouseApprove,
    Perms.warehouseReady,
    Perms.warehouseIssue,
    Perms.warehouseReturn,
  ],
  Permission.warehouseLogsView: [
    Perms.warehouseView,
    Perms.warehouseStockCardView,
    Perms.warehouseApprove,
    Perms.warehouseRequest,
  ],
  Permission.profileView: [Perms.profileView],
  Permission.notificationsView: [Perms.notificationsView],
  Permission.unitCatalogView: [Perms.unitCatalogView],
  Permission.unitCatalogSurvey: [Perms.unitCatalogSurvey],
  Permission.unitCatalogCreateJobdesc: [Perms.unitCatalogCreateJobdesc],
};

SessionManager? _trySession() {
  if (!sl.isRegistered<SessionManager>()) return null;
  try {
    return sl<SessionManager>();
  } catch (_) {
    return null;
  }
}

String _normalizeRole(String value) {
  return value.trim().toLowerCase().replaceAll('-', '_').replaceAll(' ', '_');
}

bool _sessionHasPermission(SessionManager session, Permission permission) {
  if (!session.mobileEnabled) {
    return false;
  }

  switch (permission) {
    case Permission.dashboardMechanic:
      return session.isFieldExecution &&
          session.hasAnyPerm([
            Perms.taskExecute,
            Perms.taskSubmit,
            Perms.taskPending,
            Perms.taskBreak,
          ]);
    case Permission.dashboardKd:
      return !session.isFieldExecution && session.permissions.isNotEmpty;
    default:
      final codes = _permissionCodeMap[permission];
      if (codes == null || codes.isEmpty) return false;
      return session.hasAnyPerm(codes);
  }
}

bool hasPermission(String? role, Permission permission) {
  final session = _trySession();
  if (session != null) {
    return _sessionHasPermission(session, permission);
  }
  return false;
}

Set<Permission> getPermissions(String? role) {
  final session = _trySession();
  if (session != null) {
    return Permission.values
        .where((permission) => _sessionHasPermission(session, permission))
        .toSet();
  }
  return {};
}

bool canOpenMobileRoute(SessionManager session, String route) {
  if (!session.mobileEnabled) return false;
  final path = Uri.parse(route).path;
  if (path == '/home' || path == '/dashboard') return true;
  final codes = switch (path) {
    '/tasks' || '/overtime' || '/alarm' => [
      Perms.taskView,
      Perms.taskExecute,
      Perms.taskSubmit,
      Perms.taskPending,
      Perms.taskBreak,
    ],
    '/plans' || '/job-plans/v2' => [
      Perms.jobPlanCreate,
      Perms.jobPlanReview,
      Perms.jobPlanUpdate,
      Perms.taskView,
      Perms.monitoringView,
      Perms.monitoringDetail,
      Perms.taskCheckpoint,
    ],
    '/plans/create' || '/job-plans/v2/create' => [Perms.jobPlanCreate],
    '/plans/approval' || '/job-plans/v2/approval' => [Perms.jobPlanReview],
    '/plans/validation' || '/job-plans/v2/validation' => [Perms.taskCheckpoint],
    '/plans/monitoring' || '/job-plans/v2/monitoring' => [
      Perms.monitoringView,
      Perms.monitoringDetail,
      Perms.taskCheckpoint,
      Perms.taskView,
    ],
    '/countdown' => [Perms.countdownView, Perms.countdownDetailView],
    '/unit-preparation' => [Perms.unitCatalogView],
    '/monitoring' => [Perms.monitoringView, Perms.monitoringDetail],
    '/qc' || '/qc/v2' => [Perms.qcView, Perms.qcSubmit, Perms.qcValidate],
    '/work-orders' => [
      Perms.woView,
      Perms.woCreate,
      Perms.woApprove,
      Perms.woApproveAdvisor,
      Perms.woApprovePm,
      Perms.woReject,
      Perms.woExtensionRequest,
      Perms.woExtensionApprove,
    ],
    '/warehouse' => [
      Perms.warehouseView,
      Perms.warehouseRequest,
      Perms.warehouseApprove,
      Perms.warehouseReady,
      Perms.warehouseIssue,
      Perms.warehouseReturn,
      Perms.warehouseStockCardView,
    ],
    '/pr' => [Perms.prView, Perms.prCreate, Perms.prApprove],
    '/wov' => [
      Perms.vendorView,
      Perms.vendorCreate,
      Perms.wovCreate,
      Perms.vendorApprove,
      Perms.wovUpdate,
      Perms.vendorUpdateStatus,
      Perms.vendorReceive,
    ],
    '/notifications' => [Perms.notificationsView],
    '/profile' => [Perms.profileView],
    _ =>
      path.startsWith('/job-plan/')
          ? [
              Perms.taskView,
              Perms.taskExecute,
              Perms.taskSubmit,
              Perms.jobPlanCreate,
              Perms.jobPlanReview,
              Perms.jobPlanUpdate,
              Perms.monitoringView,
              Perms.monitoringDetail,
              Perms.taskCheckpoint,
            ]
          : <String>[],
  };
  return session.hasAnyPerm(codes);
}

/*
Tujuan: Halaman job plan untuk approval queue, creator draft/plan, dan alokasi jam kerja harian.
Caller: Route /plans, dashboard management, dan task section plan.
Dependensi: RBAC, SessionManager, JobPlanRepository, WorkOrderRepository, CountdownRepository, JobPlanAllocationHelper, DateFilterBar.
Main Functions: openReplanJobForm, _loadPlans, _save, _showCreateSourceSheet, _showAdditionalTaskDialog, BrowseTab.
Side Effects: HTTP GET/POST/PUT job plan, navigasi ke source route, refresh approval dan browse state.
*/
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../utils/job_plan_access.dart';

import 'package:sm_system/core/constants/app_colors.dart';
import 'package:sm_system/core/di/injection.dart';
import 'package:sm_system/core/errors/error_message.dart';
import 'package:sm_system/core/errors/failures.dart';
import 'package:sm_system/core/session/session_manager.dart';
import 'package:sm_system/features/task_execution/presentation/widgets/date_filter_bar.dart';
import '../../domain/entities/job_plan.dart';
import '../../domain/repositories/job_plan_repository.dart';

import 'package:sm_system/features/work_order/domain/repositories/work_order_repository.dart';
import 'package:sm_system/features/work_order/domain/entities/work_order.dart';

import 'package:sm_system/core/widgets/clock_time_input.dart';
import 'package:sm_system/core/widgets/duration_input.dart';
import 'package:sm_system/core/utils/time_parser.dart';
import 'package:sm_system/features/countdown/domain/entities/countdown_entities.dart';
import 'package:sm_system/features/countdown/domain/repositories/countdown_repository.dart';
import 'package:sm_system/features/countdown/presentation/utils/countdown_helper.dart';
import 'package:sm_system/features/job_plan/presentation/utils/job_plan_allocation_helper.dart';
import 'package:sm_system/features/job_plan/presentation/utils/job_plan_additional_draft_helper.dart';
import 'package:sm_system/features/job_plan/presentation/utils/job_plan_approval_gate.dart';
import 'package:sm_system/features/job_plan/presentation/utils/job_plan_command_feedback.dart';
import 'package:sm_system/features/job_plan/presentation/utils/job_plan_job_type_helper.dart';
import 'package:sm_system/features/task_execution/presentation/utils/task_execution_helper.dart';
import 'package:sm_system/core/utils/snackbar_helper.dart';
import '../utils/job_plan_division_helper.dart';
import '../widgets/job_plan_division_section.dart';
import '../widgets/job_plan_instruction_history.dart';

bool _hasMeaningfulJobPlanText(Object? value) {
  final text = value?.toString().trim() ?? '';
  return text.isNotEmpty && text.toLowerCase() != 'null' && text != '-';
}

String _pickJobPlanText(Iterable<Object?> values, [String fallback = '']) {
  for (final value in values) {
    if (_hasMeaningfulJobPlanText(value)) {
      return value!.toString().trim();
    }
  }
  return fallback;
}

String? _pickNullableJobPlanText(Iterable<Object?> values) {
  final value = _pickJobPlanText(values);
  return value.isEmpty ? null : value;
}

String _formatJobPlanDate(DateTime dt) {
  return '${dt.year}-${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')}';
}

String _calculateJobPlanDeadlineDate(DateTime startDate, double targetHours) {
  if (targetHours <= 0) return _formatJobPlanDate(startDate);
  var date = DateTime(startDate.year, startDate.month, startDate.day);
  var remainingMinutes = (targetHours * 60).ceil();

  for (var guard = 0; guard < 730; guard++) {
    final capacityMinutes = switch (date.weekday) {
      DateTime.sunday => 0,
      DateTime.saturday => 5 * 60,
      _ => 8 * 60,
    };
    if (capacityMinutes > 0) {
      remainingMinutes -= capacityMinutes;
      if (remainingMinutes <= 0) return _formatJobPlanDate(date);
    }
    date = date.add(Duration(days: 1));
  }

  return _formatJobPlanDate(startDate);
}

double? _parseJobPlanHoursText(String raw) {
  final text = raw.trim();
  if (text.isEmpty) return null;
  if (text.contains(':')) {
    final parts = text.split(':');
    final hours = double.tryParse(parts[0]) ?? 0;
    final minutes = double.tryParse(parts.length > 1 ? parts[1] : '0') ?? 0;
    return hours + minutes / 60.0;
  }
  return double.tryParse(text);
}

bool _isTechnicalDivisionLabel(Object? value) {
  final text = value?.toString().trim() ?? '';
  if (text.isEmpty) return true;
  if (RegExp(r'^\d+$').hasMatch(text)) return true;
  return RegExp(r'^Divisi\s+\d+$', caseSensitive: false).hasMatch(text);
}

bool _isEmployeeIdLabel(Object? value) {
  final text = value?.toString().trim() ?? '';
  return RegExp(r'^SM-\d', caseSensitive: false).hasMatch(text);
}

String _humanizeJobPlanLabel(Object? value, [String fallback = '-']) {
  final raw = _pickJobPlanText([value]);
  if (raw.isEmpty) return fallback;
  var text = raw.replaceAll(RegExp(r'[_-]+'), ' ').trim();
  text = text.replaceAllMapped(
    RegExp(r'\b([A-Z]{3,})(XK\d+)\b'),
    (match) => '${match.group(1)} ${match.group(2)}',
  );
  text = text.replaceAllMapped(
    RegExp(r'\bMR([A-Z])'),
    (match) => 'Mr. ${match.group(1)}',
  );
  text = text.replaceAllMapped(
    RegExp(r'([a-zA-Z])(\d)'),
    (match) => '${match.group(1)} ${match.group(2)}',
  );
  text = text.replaceAllMapped(
    RegExp(r'(\d)([a-zA-Z])'),
    (match) => '${match.group(1)} ${match.group(2)}',
  );
  text = text.replaceAllMapped(
    RegExp(r'\bXK\s+(\d+)\b'),
    (match) => 'XK${match.group(1)}',
  );
  text = text.replaceAll(RegExp(r'\s+'), ' ').trim();
  return text.isEmpty ? fallback : text;
}

String _jobPlanPersonLabel(Iterable<Object?> values, [String fallback = '-']) {
  final raw = _pickJobPlanText(values);
  if (raw.isEmpty) return fallback;
  if (RegExp(r'^SM-\d', caseSensitive: false).hasMatch(raw)) {
    return raw;
  }
  return _humanizeJobPlanLabel(raw, fallback);
}

String _sessionDivisionLabel(SessionManager session) {
  final explicit = _pickJobPlanText([session.divisionName]);
  if (explicit.isNotEmpty) return explicit;
  final match = RegExp(
    r'divisi\s+(.+)$',
    caseSensitive: false,
  ).firstMatch(session.roleLabel);
  return match?.group(1)?.trim() ?? '';
}

int? _jobPlanInt(Object? value) => switch (value) {
  final num n => n.toInt(),
  final String s => int.tryParse(s),
  _ => null,
};

bool _canReviewApprovalStatus(SessionManager session, JobPlan plan) {
  return JobPlanApprovalGate.canReview(
    permissionGranted: JobPlanAccess.canApprove(session) && !plan.readOnly,
    availableActions: plan.availableActions,
  );
}

bool _usesV2ApprovalCommand(JobPlan plan) {
  final source = (plan.readSource ?? '').trim().toUpperCase();
  final approvalState = (plan.approvalState ?? '').trim().toUpperCase();
  return plan.version > 0 ||
      source == 'V2' ||
      const {
        'DIVISION_REVIEW',
        'UNIT_REVIEW',
        'MANAGEMENT_REVIEW',
        'APPROVED',
        'REJECTED',
      }.contains(approvalState);
}

CommandMetadata _approvalCommandMetadata(JobPlan plan, String action) {
  return CommandMetadata(
    commandId:
        'mobile-v2-$action-${plan.planId}-${DateTime.now().microsecondsSinceEpoch}',
    expectedVersion: plan.version <= 0 ? 1 : plan.version,
  );
}

Future<void> _approveJobPlanForReview({
  required JobPlanRepository repository,
  required SessionManager session,
  required JobPlan plan,
}) async {
  if (!JobPlanAccess.canApprove(session) || !plan.allowsAction('approve')) {
    throw const ClientFailure(
      message: 'Anda tidak memiliki izin review rencana ini.',
      errorCode: 'ERR_APPROVAL_FORBIDDEN',
    );
  }
  if (_usesV2ApprovalCommand(plan)) {
    await repository.mutateApproval(
      planId: plan.planId,
      action: 'approve',
      metadata: _approvalCommandMetadata(plan, 'approve'),
    );
    return;
  }

  final result = await repository.approvePlan(
    planId: plan.planId,
    userId: session.employeeId ?? '',
  );
  Object? failure;
  result.fold((error) => failure = error, (_) {});
  if (failure != null) throw failure!;
}

Future<void> _rejectJobPlanForReview({
  required JobPlanRepository repository,
  required SessionManager session,
  required JobPlan plan,
  required String rejectNote,
}) async {
  if (!JobPlanAccess.canApprove(session) || !plan.allowsAction('reject')) {
    throw const ClientFailure(
      message: 'Anda tidak memiliki izin review rencana ini.',
      errorCode: 'ERR_APPROVAL_FORBIDDEN',
    );
  }
  if (_usesV2ApprovalCommand(plan)) {
    await repository.mutateApproval(
      planId: plan.planId,
      action: 'reject',
      metadata: _approvalCommandMetadata(plan, 'reject'),
      rejectReason: rejectNote,
    );
    return;
  }

  await repository.rejectPlan(
    planId: plan.planId,
    userId: session.employeeId ?? '',
    rejectNote: rejectNote,
  );
}

String _formatHours(double hours) {
  if (hours <= 0) return '-';
  final h = hours.floor();
  final m = ((hours - h) * 60).round();
  if (h > 0 && m > 0) return '${h}j ${m}m';
  if (h > 0) return '${h}j';
  return '${m}m';
}

String _formatHoursClock(
  double hours, {
  bool zeroAsClock = false,
  bool isTriple = false,
}) {
  if (hours <= 0) {
    return zeroAsClock ? (isTriple ? '000:00' : '00:00') : '-';
  }
  final formatted = TimeParser.formatDecimalToHHmm(hours, isTriple: isTriple);
  if (formatted.isEmpty) {
    return zeroAsClock ? (isTriple ? '000:00' : '00:00') : '-';
  }
  return formatted;
}

class TotalProjectHoursFormatter extends TextInputFormatter {
  static final RegExp _pattern = RegExp(r'^\d{0,3}(:\d{0,2})?$');

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    var text = newValue.text;
    if (!_pattern.hasMatch(text)) return oldValue;
    if (text.length == 3 &&
        !text.contains(':') &&
        newValue.selection.end == 3) {
      text = '$text:';
      return TextEditingValue(
        text: text,
        selection: TextSelection.collapsed(offset: text.length),
      );
    }
    return newValue;
  }
}

int _minutesOfDayTop(TimeOfDay t) => t.hour * 60 + t.minute;

Future<({double usedNormal, double usedOt, TimeOfDay latestFinish})>
_employeeDayLoadFor({
  required JobPlanRepository repository,
  required SessionManager session,
  required DateTime taskDate,
  required String employeeId,
  String? excludeDraftItemId,
  String? excludePlanId,
}) async {
  var usedNormal = 0.0;
  var usedOt = 0.0;
  var latestFinish = TimeOfDay(hour: 8, minute: 0);
  try {
    final dateStr =
        '${taskDate.year}-${taskDate.month.toString().padLeft(2, '0')}-${taskDate.day.toString().padLeft(2, '0')}';
    final plans = await repository.getPlans();
    for (final p in plans.whereType<Map<String, dynamic>>()) {
      if (excludePlanId != null &&
          '${p['planId'] ?? p['planDailyId'] ?? p['id'] ?? ''}' ==
              excludePlanId) {
        continue;
      }
      if ('${p['assignedUserId'] ?? ''}' != employeeId) continue;
      if ('${p['workDate'] ?? ''}' != dateStr) continue;
      if ('${p['replacedByPlanId'] ?? ''}'.isNotEmpty) {
        final actualHours =
            ((p['accumulatedMinutes'] as num?)?.toDouble() ?? 0) / 60;
        if (p['isOvertime'] == true || p['isOvertime'] == 1) {
          usedOt += actualHours;
        } else {
          usedNormal += actualHours;
        }
        continue;
      }
      final status = '${p['status'] ?? ''}'.toUpperCase();
      if (status == 'REJECTED' || status == 'CANCEL' || status == 'READY_QC') {
        continue;
      }
      final hours = (p['targetHours'] as num?)?.toDouble() ?? 0.0;
      if (p['isOvertime'] == true || p['isOvertime'] == 1) {
        usedOt += hours;
      } else {
        usedNormal += hours;
      }
      final end = TimeParser.parseTimeOfDay('${p['finishTime'] ?? ''}');
      if (end != null &&
          _minutesOfDayTop(end) > _minutesOfDayTop(latestFinish)) {
        latestFinish = end;
      }
    }

    final draft = await repository.getDraft(userId: session.employeeId ?? '');
    for (final item
        in (draft?['items'] as List<dynamic>? ?? <dynamic>[])
            .whereType<Map<String, dynamic>>()) {
      if (excludeDraftItemId != null &&
          '${item['draftItemId'] ?? ''}' == excludeDraftItemId) {
        continue;
      }
      if ('${item['assignedUserId'] ?? ''}' != employeeId) continue;
      if ('${item['taskDate'] ?? ''}' != dateStr) continue;
      final hours = (item['targetHours'] as num?)?.toDouble() ?? 0.0;
      if (item['isOvertime'] == true || item['isOvertime'] == 1) {
        usedOt += hours;
      } else {
        usedNormal += hours;
      }
      final end = TimeParser.parseTimeOfDay('${item['finishTime'] ?? ''}');
      if (end != null &&
          _minutesOfDayTop(end) > _minutesOfDayTop(latestFinish)) {
        latestFinish = end;
      }
    }
  } catch (_) {}
  return (usedNormal: usedNormal, usedOt: usedOt, latestFinish: latestFinish);
}

List<Map<String, dynamic>> normalizeSequentialDraftItems(
  List<Map<String, dynamic>> items,
) {
  final normalized = items.map(Map<String, dynamic>.from).toList();
  final groups = <String, List<Map<String, dynamic>>>{};
  for (final item in normalized) {
    final key = '${item['assignedUserId'] ?? ''}|${item['taskDate'] ?? ''}';
    groups.putIfAbsent(key, () => <Map<String, dynamic>>[]).add(item);
  }

  for (final group in groups.values) {
    group.sort((a, b) {
      final at =
          TimeParser.parseTimeOfDay('${a['startTime'] ?? ''}') ??
          TimeOfDay(hour: 0, minute: 0);
      final bt =
          TimeParser.parseTimeOfDay('${b['startTime'] ?? ''}') ??
          TimeOfDay(hour: 0, minute: 0);
      return _minutesOfDayTop(at).compareTo(_minutesOfDayTop(bt));
    });

    TimeOfDay? previousFinish;
    for (final item in group) {
      var start =
          TimeParser.parseTimeOfDay('${item['startTime'] ?? ''}') ??
          TimeOfDay(hour: 8, minute: 0);
      if (previousFinish != null &&
          _minutesOfDayTop(start) < _minutesOfDayTop(previousFinish)) {
        start = previousFinish;
        item['startTime'] = CountdownHelper.formatTime(start);
      }
      final hours = (item['targetHours'] as num?)?.toDouble() ?? 0.0;
      final date =
          DateTime.tryParse('${item['taskDate'] ?? ''}') ?? DateTime.now();
      final finish = CountdownHelper.calculateFinishTime(
        startTime: start,
        durationHours: hours,
        date: date,
      );
      item['finishTime'] = CountdownHelper.formatTime(finish);
      item['isOvertime'] = CountdownHelper.isOvertimeByTime(finish, date: date);
      previousFinish = finish;
    }
  }
  return normalized;
}

TimeOfDay _calculateFinishTime({
  required TimeOfDay startTime,
  required double durationHours,
  DateTime? date,
}) {
  return CountdownHelper.calculateFinishTime(
    startTime: startTime,
    durationHours: durationHours,
    date: date,
  );
}

// ── Search pickers ────────────────────────────────────────────────────────────

Future<Map<String, dynamic>?> jobPlanMasterSearchPicker(
  BuildContext context, {
  required String title,
  required List<Map<String, dynamic>> items,
  required String Function(Map<String, dynamic>) labelBuilder,
  String Function(Map<String, dynamic>)? subtitleBuilder,
}) async {
  String query = '';
  return showModalBottomSheet<Map<String, dynamic>>(
    context: context,
    isScrollControlled: true,
    backgroundColor: AppColors.surfaceCard,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, ss) {
        final filtered = items.where((i) {
          final lbl = labelBuilder(i).toLowerCase();
          final sub = subtitleBuilder?.call(i).toLowerCase() ?? '';
          final q = query.toLowerCase();
          return lbl.contains(q) || sub.contains(q);
        }).toList();

        return SafeArea(
          child: FractionallySizedBox(
            heightFactor: 0.85,
            child: Column(
              children: [
                SizedBox(height: 8),
                Container(
                  height: 4,
                  width: 40,
                  decoration: BoxDecoration(
                    color: AppColors.border,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                SizedBox(height: 12),
                Padding(
                  padding: EdgeInsets.symmetric(horizontal: 16),
                  child: Text(
                    title,
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                      color: AppColors.textPrimary,
                    ),
                  ),
                ),
                SizedBox(height: 12),
                Padding(
                  padding: EdgeInsets.symmetric(horizontal: 16),
                  child: TextField(
                    autofocus: true,
                    onChanged: (v) => ss(() => query = v),
                    style: TextStyle(color: AppColors.textPrimary),
                    decoration: InputDecoration(
                      hintText: 'Cari...',
                      prefixIcon: Icon(Icons.search_rounded),
                    ),
                  ),
                ),
                SizedBox(height: 8),
                Expanded(
                  child: filtered.isEmpty
                      ? Center(
                          child: Text(
                            'Tidak ada hasil',
                            style: TextStyle(color: AppColors.textMuted),
                          ),
                        )
                      : ListView.separated(
                          padding: EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 4,
                          ),
                          itemCount: filtered.length,
                          separatorBuilder: (_, __) =>
                              Divider(height: 1, color: AppColors.border),
                          itemBuilder: (_, i) {
                            final item = filtered[i];
                            return ListTile(
                              contentPadding: EdgeInsets.zero,
                              title: Text(
                                labelBuilder(item),
                                style: TextStyle(color: AppColors.textPrimary),
                              ),
                              subtitle: subtitleBuilder != null
                                  ? Text(
                                      subtitleBuilder(item),
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: AppColors.textMuted,
                                      ),
                                    )
                                  : null,
                              onTap: () => Navigator.pop(ctx, item),
                            );
                          },
                        ),
                ),
              ],
            ),
          ),
        );
      },
    ),
  );
}

Future<Set<Map<String, dynamic>>?> jobPlanMultiMasterSearchPicker(
  BuildContext context, {
  required String title,
  required List<Map<String, dynamic>> items,
  required Set<String> initialSelectionIds,
  required String Function(Map<String, dynamic>) labelBuilder,
  String Function(Map<String, dynamic>)? subtitleBuilder,
}) async {
  final selected = List<Map<String, dynamic>>.from(
    items.where((i) => initialSelectionIds.contains(i['id'].toString())),
  );
  var query = '';

  return showModalBottomSheet<Set<Map<String, dynamic>>>(
    context: context,
    isScrollControlled: true,
    backgroundColor: AppColors.surfaceCard,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, ss) {
        final filtered = items.where((i) {
          final lbl = labelBuilder(i).toLowerCase();
          final sub = subtitleBuilder?.call(i).toLowerCase() ?? '';
          return lbl.contains(query.toLowerCase()) ||
              sub.contains(query.toLowerCase());
        }).toList();

        return SafeArea(
          child: FractionallySizedBox(
            heightFactor: 0.9,
            child: Column(
              children: [
                SizedBox(height: 12),
                Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: AppColors.border,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                Padding(
                  padding: EdgeInsets.all(16),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          title,
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                            color: AppColors.textPrimary,
                          ),
                        ),
                      ),
                      if (selected.isNotEmpty)
                        Text(
                          '${selected.length} dipilih',
                          style: TextStyle(
                            fontSize: 12,
                            color: AppColors.gold,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                    ],
                  ),
                ),
                Padding(
                  padding: EdgeInsets.symmetric(horizontal: 16),
                  child: TextField(
                    onChanged: (v) => ss(() => query = v),
                    decoration: InputDecoration(
                      hintText: 'Cari pengerjaan...',
                      prefixIcon: Icon(Icons.search),
                    ),
                  ),
                ),
                Expanded(
                  child: ListView.builder(
                    padding: EdgeInsets.symmetric(vertical: 8),
                    itemCount: filtered.length,
                    itemBuilder: (ctx, i) {
                      final item = filtered[i];
                      final isSelected = selected.any(
                        (s) => s['id'].toString() == item['id'].toString(),
                      );
                      return CheckboxListTile.adaptive(
                        value: isSelected,
                        activeColor: AppColors.gold,
                        title: Text(
                          labelBuilder(item),
                          style: TextStyle(
                            color: AppColors.textPrimary,
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        subtitle: subtitleBuilder != null
                            ? Text(
                                subtitleBuilder(item),
                                style: TextStyle(fontSize: 12),
                              )
                            : null,
                        onChanged: (val) {
                          ss(() {
                            if (val == true) {
                              selected.add(item);
                            } else {
                              selected.removeWhere(
                                (s) =>
                                    s['id'].toString() == item['id'].toString(),
                              );
                            }
                          });
                        },
                      );
                    },
                  ),
                ),
                Padding(
                  padding: EdgeInsets.all(16),
                  child: SizedBox(
                    width: double.infinity,
                    height: 48,
                    child: FilledButton(
                      onPressed: () => Navigator.pop(ctx, selected.toSet()),
                      style: FilledButton.styleFrom(
                        backgroundColor: AppColors.gold,
                      ),
                      child: Text(
                        'PILIH PEKERJAAN',
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          color: AppColors.background,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    ),
  );
}

Future<Map<String, dynamic>?> jobPlanEmployeePicker(
  BuildContext context,
  List<Map<String, dynamic>> employees,
) async {
  return jobPlanMasterSearchPicker(
    context,
    title: 'Pilih Pelaksana / Anggota',
    items: employees,
    labelBuilder: (m) => (m['full_name'] ?? m['name'] ?? '-').toString(),
    subtitleBuilder: (m) => [
      if (m['employee_id'] != null) m['employee_id'],
      if (m['grade'] != null) 'Grade ${m['grade']}',
    ].join(' • '),
  );
}

Future<Set<String>?> jobPlanMultiJobPicker(
  BuildContext context, {
  required String title,
  required List<String> items,
  required Set<String> initialSelection,
}) async {
  final selected = Set<String>.from(initialSelection);
  var query = '';
  return showModalBottomSheet<Set<String>>(
    context: context,
    isScrollControlled: true,
    backgroundColor: AppColors.surfaceCard,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setSheetState) {
        final normalizedQuery = query.toLowerCase();
        final filteredItems = items
            .where((item) => item.toLowerCase().contains(normalizedQuery))
            .toList();
        return SafeArea(
          child: FractionallySizedBox(
            heightFactor: 0.92,
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                16,
                16,
                16,
                16 + MediaQuery.of(ctx).viewInsets.bottom,
              ),
              child: Column(
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                      color: AppColors.textPrimary,
                    ),
                  ),
                  SizedBox(height: 12),
                  TextField(
                    autofocus: true,
                    onChanged: (value) => setSheetState(() => query = value),
                    decoration: InputDecoration(
                      labelText: 'Cari job',
                      prefixIcon: Icon(Icons.search_rounded),
                    ),
                  ),
                  SizedBox(height: 12),
                  Expanded(
                    child: ListView.separated(
                      itemCount:
                          filteredItems.length +
                          (query.trim().isNotEmpty &&
                                  !items.any(
                                    (e) =>
                                        e.toLowerCase() ==
                                        query.trim().toLowerCase(),
                                  )
                              ? 1
                              : 0),
                      separatorBuilder: (_, __) =>
                          Divider(color: AppColors.border),
                      itemBuilder: (_, index) {
                        final showManual =
                            query.trim().isNotEmpty &&
                            !items.any(
                              (e) =>
                                  e.toLowerCase() == query.trim().toLowerCase(),
                            );
                        if (showManual && index == filteredItems.length) {
                          return ListTile(
                            contentPadding: EdgeInsets.zero,
                            leading: Icon(
                              Icons.add_circle_outline,
                              color: AppColors.gold,
                            ),
                            title: Text(
                              'Gunakan "${query.trim()}"',
                              style: TextStyle(
                                color: AppColors.gold,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            onTap: () {
                              setSheetState(() => selected.add(query.trim()));
                            },
                          );
                        }
                        final item = filteredItems[index];
                        final isSelected = selected.contains(item);
                        return CheckboxListTile(
                          contentPadding: EdgeInsets.zero,
                          title: Text(
                            item,
                            style: TextStyle(color: AppColors.textPrimary),
                          ),
                          value: isSelected,
                          activeColor: AppColors.gold,
                          onChanged: (val) {
                            setSheetState(() {
                              if (val == true) {
                                selected.add(item);
                              } else {
                                selected.remove(item);
                              }
                            });
                          },
                        );
                      },
                    ),
                  ),
                  SizedBox(height: 16),
                  SizedBox(
                    width: double.infinity,
                    height: 50,
                    child: FilledButton(
                      onPressed: () => Navigator.pop(ctx, selected),
                      style: FilledButton.styleFrom(
                        backgroundColor: AppColors.gold,
                      ),
                      child: Text(
                        'PILIH PEKERJAAN',
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          color: AppColors.background,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    ),
  );
}

// ── Main Page ─────────────────────────────────────────────────────────────────

Future<bool> openReplanJobForm(
  BuildContext context, {
  required JobPlan plan,
}) async {
  final session = sl<SessionManager>();
  final canCreate = JobPlanAccess.canCreate(session);
  if (!canCreate && !JobPlanAccess.canRequestSupplemental(session)) {
    return false;
  }
  final today = DateTime.now();
  final seed = <String, dynamic>{
    'carId': plan.carId,
    'divisionId': plan.divisionId,
    'coreId': plan.coreId,
    'panelName': plan.panelName,
    'assignedUserId': plan.resolvedEmployeeId,
    'note': plan.note,
    'taskDate': _formatJobPlanDate(today),
    'isOvertime': false,
  };
  if (!canCreate) {
    return openSupplementalJobPlanForm(
      context,
      initialDate: today,
      fromCountdown: true,
      reason: 'Melanjutkan ${plan.description}',
      initialDraft: seed,
    );
  }
  return await Navigator.of(context).push<bool>(
        MaterialPageRoute(
          builder: (_) =>
              _CountdownPlanFormPage(initialDate: today, initialDraft: seed),
        ),
      ) ??
      false;
}

Future<bool> openSupplementalJobPlanForm(
  BuildContext context, {
  required DateTime initialDate,
  required bool fromCountdown,
  required String reason,
  bool isOvertime = false,
  Map<String, dynamic>? initialDraft,
  String? replacesPlanId,
}) async {
  if (!JobPlanAccess.canRequestSupplemental(sl<SessionManager>()) ||
      reason.trim().isEmpty) {
    return false;
  }
  return await Navigator.of(context).push<bool>(
        MaterialPageRoute(
          builder: (_) => fromCountdown
              ? _CountdownPlanFormPage(
                  initialDate: initialDate,
                  supplementalReason: reason.trim(),
                  replacesPlanId:
                      replacesPlanId ??
                      initialDraft?['replacesPlanId']?.toString(),
                  initialDraft: initialDraft,
                  initialOvertime: isOvertime,
                )
              : _AdditionalPlanFormPage(
                  initialDate: initialDate,
                  isUrgent: true,
                  supplementalReason: reason.trim(),
                  replacesPlanId:
                      replacesPlanId ??
                      initialDraft?['replacesPlanId']?.toString(),
                  initialDraft: initialDraft,
                  initialOvertime: isOvertime,
                ),
        ),
      ) ??
      false;
}

Future<void> _submitSupplementalDraft(
  JobPlanRepository repository,
  SessionManager session,
  List<Map<String, dynamic>> items,
  String sourceType,
) async {
  final userId = session.employeeId ?? '';
  if (items.any((item) => item['replacesPlanId'] != null) &&
      (items.length != 1 || items.single['assignedUserId'] != userId)) {
    throw StateError(
      'Pilih satu jobdesc pengganti untuk PIC Anda, dalam satu sesi kerja.',
    );
  }
  await repository.saveDraft(
    userId: userId,
    items: items,
    sourceType: sourceType,
    replaceItems: false,
  );
  await repository.submitDraft(
    userId: userId,
    items: items,
    sourceType: sourceType,
  );
}

class JobPlanPage extends StatefulWidget {
  final String? focusPlanId;
  final DateTime? initialDate;
  final String? initialSourceType;
  final String? initialSourceRefId;
  final bool autoOpenCreate;
  final String? initialTab;
  final String? divisionId;
  final String? unitId;
  final String? employeeId;
  final String? approvalState;
  final String? executionState;

  const JobPlanPage({
    super.key,
    this.focusPlanId,
    this.initialDate,
    this.initialSourceType,
    this.initialSourceRefId,
    this.autoOpenCreate = false,
    this.initialTab,
    this.divisionId,
    this.unitId,
    this.employeeId,
    this.approvalState,
    this.executionState,
  });

  @override
  State<JobPlanPage> createState() => _JobPlanPageState();
}

class _JobPlanPageState extends State<JobPlanPage>
    with TickerProviderStateMixin {
  late TabController _tabController;
  late final JobPlanRepository _repository;
  late final SessionManager _session;

  // Notifier untuk trigger refresh di child tabs
  final ValueNotifier<int> _refreshNotifier = ValueNotifier(0);

  void _triggerRefresh() {
    if (mounted) _refreshNotifier.value++;
  }

  void _showApprovalTab() {
    _triggerRefresh();
    if (_tabController.index != 0) {
      _tabController.animateTo(0);
    }
  }

  // Browse state
  DateTime _browseDate = DateTime.now();

  @override
  void initState() {
    super.initState();
    _repository = sl<JobPlanRepository>();
    _session = sl<SessionManager>();
    // CREATE_TASK menentukan akses form rencana.
    final canPlan = JobPlanAccess.canCreate(_session);
    _tabController = TabController(
      length: canPlan ? 2 : 1,
      initialIndex: 0,
      vsync: this,
    );
    _session.addListener(_syncAccess);
    if (widget.initialDate != null) {
      _browseDate = widget.initialDate!;
    }

    if (widget.autoOpenCreate && canPlan) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _showCreateSourceSheet();
      });
    }
  }

  void _syncAccess() {
    if (!mounted) return;
    final length = JobPlanAccess.canCreate(_session) ? 2 : 1;
    setState(() {
      if (_tabController.length != length) {
        final previous = _tabController;
        _tabController = TabController(length: length, vsync: this);
        WidgetsBinding.instance.addPostFrameCallback((_) => previous.dispose());
      }
    });
  }

  @override
  void dispose() {
    _session.removeListener(_syncAccess);
    _tabController.dispose();
    _refreshNotifier.dispose();
    super.dispose();
  }

  Future<void> _showApprovalPlanDetail(JobPlan plan) async {
    final raw = _findApprovalPlanRaw(plan.planId) ?? <String, dynamic>{};
    final detailUnit = _humanizeJobPlanLabel(
      _pickJobPlanText([plan.unitName, raw['unitName'], raw['unit_name']]),
      'Unit belum tersedia',
    );
    final detailPanel = _humanizeJobPlanLabel(
      _pickJobPlanText([
        plan.panelName,
        raw['panelName'],
        raw['panel_name'],
        raw['panelSectionName'],
        raw['panelSection'],
      ]),
      plan.sourceType.toUpperCase() == 'ADDITIONAL'
          ? 'Pekerjaan tambahan'
          : 'Panel belum tersedia',
    );
    final detailDivision = _humanizeJobPlanLabel(
      _pickJobPlanText([
        plan.assignedDivision,
        raw['divisionName'],
        raw['division_name'],
        raw['division_id'],
      ]),
      'Divisi belum tersedia',
    );
    final detailDescription = _pickJobPlanText([
      plan.description,
      raw['jobdescription'],
      raw['jobDescription'],
      raw['description'],
    ], 'Jobdesc belum tersedia');
    final detailNote = _pickJobPlanText([
      plan.note,
      raw['catatan'],
      raw['pok'],
    ]);
    final targetHoursLabel =
        _pickNullableJobPlanText([
          raw['targetHours_alias'],
          raw['targetHoursAlias'],
          plan.targetHoursAlias,
        ]) ??
        _formatHours(plan.targetHours);
    final remainingHoursLabel = _pickNullableJobPlanText([
      raw['remainingHours_alias'],
      raw['remainingHoursAlias'],
      plan.remainingHoursAlias,
    ]);
    final panelSection = _pickNullableJobPlanText([
      raw['panelSectionName'],
      raw['panelSection'],
      plan.panelCustomNote,
    ]);
    final detailPic = _jobPlanPersonLabel([
      plan.resolvedEmployeeName,
      plan.employeeName,
      plan.assignedTo,
      plan.assignedUserId,
    ], '-');
    final detailStart = _pickJobPlanText([plan.startTime], '');
    final detailFinish = _pickJobPlanText([plan.finishTime], '');
    final detailSchedule = detailStart.isNotEmpty && detailFinish.isNotEmpty
        ? '$detailStart - $detailFinish'
        : '-';

    final canReview = _canReviewApprovalStatus(_session, plan);
    final canRestoreRejected = _isRejectedOwner(plan);

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.surfaceCard,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) {
        bool isActing = false;

        return StatefulBuilder(
          builder: (ctx, setLocalState) => SafeArea(
            child: Padding(
              padding: EdgeInsets.fromLTRB(20, 20, 20, 24),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Header
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            'Detail Approval Plan',
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                              color: AppColors.textPrimary,
                            ),
                          ),
                        ),
                        IconButton(
                          onPressed: () => Navigator.pop(ctx),
                          icon: Icon(
                            Icons.close_rounded,
                            color: AppColors.textMuted,
                          ),
                        ),
                      ],
                    ),
                    SizedBox(height: 8),
                    // Status + meta chips
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        _ApprovalMetaChip(
                          icon: Icons.flag_rounded,
                          label: _statusLabel(plan.status),
                        ),
                        _ApprovalMetaChip(
                          icon: Icons.category_rounded,
                          label: _sourceTypeLabel(plan.sourceType),
                        ),
                        _ApprovalMetaChip(
                          icon: plan.isOvertime
                              ? Icons.nights_stay_rounded
                              : Icons.sunny,
                          label: plan.isOvertime ? 'LEMBUR' : 'NORMAL',
                        ),
                      ],
                    ),
                    SizedBox(height: 18),
                    Container(
                      width: double.infinity,
                      padding: EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: AppColors.background,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: AppColors.borderSubtle),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            detailUnit,
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w800,
                              color: AppColors.textPrimary,
                            ),
                          ),
                          SizedBox(height: 8),
                          Text(
                            detailDescription,
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w800,
                              color: AppColors.gold,
                            ),
                          ),
                        ],
                      ),
                    ),
                    SizedBox(height: 18),
                    _ApprovalDetailSectionTitle('Rencana Kerja'),
                    _ApprovalDetailField(label: 'Pelaksana', value: detailPic),
                    _ApprovalDetailField(
                      label: 'Divisi',
                      value: detailDivision,
                    ),
                    _ApprovalDetailField(label: 'Panel', value: detailPanel),
                    if (panelSection != null)
                      _ApprovalDetailField(
                        label: 'Section',
                        value: panelSection,
                      ),
                    _ApprovalDetailField(
                      label: 'Tanggal Kerja',
                      value: _pickJobPlanText([
                        plan.resolvedTaskDate,
                        plan.workDate,
                        raw['taskDate'],
                        raw['task_date'],
                      ], '-'),
                    ),
                    _ApprovalDetailField(
                      label: 'Jam Kerja',
                      value: detailSchedule,
                    ),
                    _ApprovalDetailField(
                      label: 'Target Jam',
                      value: targetHoursLabel,
                    ),
                    if (remainingHoursLabel != null)
                      _ApprovalDetailField(
                        label: 'Sisa Countdown',
                        value: remainingHoursLabel,
                      ),
                    SizedBox(height: 6),
                    _ApprovalDetailSectionTitle('Instruksi'),
                    _ApprovalDetailField(
                      label: 'Jobdesc',
                      value: detailDescription,
                    ),
                    if (detailNote.isNotEmpty)
                      _ApprovalDetailField(
                        label: 'Instruksi / SPOK',
                        value: detailNote,
                      ),
                    // ── Action buttons untuk pengaju saat plan ditolak ──
                    if (canRestoreRejected) ...[
                      SizedBox(height: 24),
                      Divider(color: AppColors.border),
                      SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: FilledButton.icon(
                              onPressed: isActing
                                  ? null
                                  : () async {
                                      setLocalState(() => isActing = true);
                                      try {
                                        await _restoreRejectedPlanToDraft(plan);
                                        if (ctx.mounted) Navigator.pop(ctx);
                                        if (mounted) {
                                          AppNotification.showSuccess(
                                            context,
                                            'Plan dikembalikan ke draft.',
                                          );
                                        }
                                      } catch (e) {
                                        if (ctx.mounted) {
                                          setLocalState(() => isActing = false);
                                        }
                                        if (mounted) {
                                          AppNotification.showError(
                                            context,
                                            friendlyMessage(
                                              e,
                                              fallback:
                                                  'Gagal mengembalikan plan ke draft.',
                                            ),
                                          );
                                        }
                                      }
                                    },
                              icon: Icon(Icons.edit_outlined, size: 16),
                              label: Text('Edit'),
                              style: FilledButton.styleFrom(
                                backgroundColor: AppColors.gold,
                                foregroundColor: Colors.black,
                              ),
                            ),
                          ),
                          SizedBox(width: 12),
                          Expanded(
                            child: FilledButton.icon(
                              onPressed: isActing
                                  ? null
                                  : () async {
                                      setLocalState(() => isActing = true);
                                      try {
                                        await _deleteRejectedPlan(plan);
                                        if (ctx.mounted) Navigator.pop(ctx);
                                        if (mounted) {
                                          AppNotification.showSuccess(
                                            context,
                                            'Plan rejected dihapus.',
                                          );
                                        }
                                      } catch (e) {
                                        if (ctx.mounted) {
                                          setLocalState(() => isActing = false);
                                        }
                                        if (mounted) {
                                          AppNotification.showError(
                                            context,
                                            friendlyMessage(
                                              e,
                                              fallback:
                                                  'Gagal menghapus plan rejected.',
                                            ),
                                          );
                                        }
                                      }
                                    },
                              icon: Icon(Icons.delete_outline, size: 16),
                              label: Text('Hapus'),
                              style: FilledButton.styleFrom(
                                backgroundColor: AppColors.statusLocked,
                                foregroundColor: AppColors.textPrimary,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],

                    // ── Action buttons (hanya jika role bisa review) ──
                    if (canReview) ...[
                      SizedBox(height: 24),
                      Divider(color: AppColors.border),
                      SizedBox(height: 12),
                      Row(
                        children: [
                          // Tolak
                          Expanded(
                            child: OutlinedButton.icon(
                              onPressed: isActing
                                  ? null
                                  : () async {
                                      final note = await showDialog<String>(
                                        context: ctx,
                                        builder: (dCtx) {
                                          final ctrl = TextEditingController();
                                          return AlertDialog(
                                            backgroundColor:
                                                AppColors.surfaceCard,
                                            title: Text(
                                              'Alasan Penolakan',
                                              style: TextStyle(
                                                color: AppColors.textPrimary,
                                                fontSize: 15,
                                              ),
                                            ),
                                            content: TextField(
                                              controller: ctrl,
                                              maxLines: 3,
                                              style: TextStyle(
                                                color: AppColors.textPrimary,
                                              ),
                                              decoration: InputDecoration(
                                                hintText: 'Tulis alasan...',
                                                hintStyle: TextStyle(
                                                  color: AppColors.textMuted,
                                                ),
                                                enabledBorder:
                                                    UnderlineInputBorder(
                                                      borderSide: BorderSide(
                                                        color: AppColors.border,
                                                      ),
                                                    ),
                                                focusedBorder:
                                                    UnderlineInputBorder(
                                                      borderSide: BorderSide(
                                                        color: AppColors.gold,
                                                      ),
                                                    ),
                                              ),
                                            ),
                                            actions: [
                                              TextButton(
                                                onPressed: () =>
                                                    Navigator.pop(dCtx),
                                                child: Text('Batal'),
                                              ),
                                              TextButton(
                                                onPressed: () => Navigator.pop(
                                                  dCtx,
                                                  ctrl.text.trim(),
                                                ),
                                                child: Text(
                                                  'Tolak',
                                                  style: TextStyle(
                                                    color: Colors.redAccent,
                                                  ),
                                                ),
                                              ),
                                            ],
                                          );
                                        },
                                      );
                                      if (note == null || note.isEmpty) return;
                                      setLocalState(() => isActing = true);
                                      try {
                                        await _rejectJobPlanForReview(
                                          repository: _repository,
                                          session: _session,
                                          plan: plan,
                                          rejectNote: note,
                                        );
                                        _triggerRefresh();
                                        if (ctx.mounted) Navigator.pop(ctx);
                                        if (mounted) {
                                          ScaffoldMessenger.of(
                                            context,
                                          ).showSnackBar(
                                            SnackBar(
                                              content: Text('Plan ditolak.'),
                                              backgroundColor: Colors.redAccent,
                                            ),
                                          );
                                        }
                                      } catch (error) {
                                        if (ctx.mounted) {
                                          setLocalState(() => isActing = false);
                                        }
                                        if (mounted) {
                                          AppNotification.showError(
                                            context,
                                            JobPlanCommandFeedback.message(
                                              error,
                                            ),
                                          );
                                          if (JobPlanCommandFeedback.shouldRefresh(
                                            error,
                                          )) {
                                            _triggerRefresh();
                                          }
                                        }
                                      }
                                    },
                              icon: Icon(
                                Icons.close_rounded,
                                color: Colors.redAccent,
                                size: 18,
                              ),
                              label: Text(
                                'Tolak',
                                style: TextStyle(color: Colors.redAccent),
                              ),
                              style: OutlinedButton.styleFrom(
                                side: BorderSide(color: Colors.redAccent),
                              ),
                            ),
                          ),
                          SizedBox(width: 12),
                          // Setujui
                          Expanded(
                            child: ElevatedButton.icon(
                              onPressed: isActing
                                  ? null
                                  : () async {
                                      setLocalState(() => isActing = true);
                                      try {
                                        await _approveJobPlanForReview(
                                          repository: _repository,
                                          session: _session,
                                          plan: plan,
                                        );
                                        _triggerRefresh();
                                        if (ctx.mounted) Navigator.pop(ctx);
                                        if (mounted) {
                                          ScaffoldMessenger.of(
                                            context,
                                          ).showSnackBar(
                                            SnackBar(
                                              content: Text('Plan disetujui ✓'),
                                              backgroundColor: Color(
                                                0xFF2E7D32,
                                              ),
                                            ),
                                          );
                                        }
                                      } catch (error) {
                                        if (ctx.mounted) {
                                          setLocalState(() => isActing = false);
                                        }
                                        if (mounted) {
                                          AppNotification.showError(
                                            context,
                                            JobPlanCommandFeedback.message(
                                              error,
                                            ),
                                          );
                                          if (JobPlanCommandFeedback.shouldRefresh(
                                            error,
                                          )) {
                                            _triggerRefresh();
                                          }
                                        }
                                      }
                                    },
                              icon: isActing
                                  ? SizedBox(
                                      width: 16,
                                      height: 16,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                        color: Colors.black,
                                      ),
                                    )
                                  : Icon(Icons.check_rounded, size: 18),
                              label: Text('Setujui'),
                              style: ElevatedButton.styleFrom(
                                backgroundColor: AppColors.gold,
                                foregroundColor: Colors.black,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Map<String, dynamic>? _findApprovalPlanRaw(String planId) {
    // Find in repository cache or fresh? For mock:
    return null;
  }

  String _statusLabel(String status) {
    return switch (status.toUpperCase()) {
      'PENDING_ADV' => 'Menunggu QA',
      'PENDING_KP' => 'Menunggu KP',
      'PENDING_MP' => 'Menunggu MP',
      'PLAN' => 'Disetujui',
      'ONPROGRESS' || 'ON_PROGRESS' => 'Dikerjakan',
      'PENDING' => 'Pending Pengerjaan',
      'READY_QC' => 'Siap QC',
      'DONE' => 'Selesai',
      'APPROVED' => 'Disetujui',
      'REJECTED' => 'Ditolak',
      _ => status,
    };
  }

  String _sourceTypeLabel(String sourceType) {
    final s = sourceType.toUpperCase();
    if (s.contains('URGENT')) return 'Urgent';
    if (s.contains('ADDITIONAL')) return 'Tambahan';
    if (s == 'WO') return 'Work Order';
    if (s == 'COUNTDOWN') return 'Jobdesc';
    return sourceType;
  }

  bool _isRejectedOwner(JobPlan plan) {
    final actor = (_session.employeeId ?? '').trim();
    final creator = (plan.createdBy ?? '').trim();
    return plan.status.toUpperCase() == 'REJECTED' &&
        actor.isNotEmpty &&
        creator.isNotEmpty &&
        actor == creator;
  }

  Map<String, dynamic> _draftFromRejectedPlan(JobPlan plan) {
    final sourceType = plan.coreId.trim().isNotEmpty
        ? 'COUNTDOWN'
        : (plan.sourceType.trim().isNotEmpty ? plan.sourceType : 'ADDITIONAL');
    return {
      'draftItemId': 'rejected_${plan.planId}',
      'fromRejectedPlan': true,
      'rejectedPlanId': plan.planId,
      'rejectedPlanVersion': plan.version,
      'rejectedReadSource': plan.readSource,
      'coreId': plan.coreId,
      'carId': plan.carId,
      'divisionId': plan.divisionId ?? plan.assignedDivision,
      'panelId': _jobPlanInt(plan.panelId),
      'panelCustomNote': plan.panelCustomNote,
      'sourceType': sourceType,
      'assignedUserId': plan.resolvedEmployeeId,
      'assignedUserName': plan.resolvedEmployeeName,
      'taskDate': plan.resolvedTaskDate,
      'jobDescription': plan.description,
      'note': plan.note,
      'targetHours': plan.durationMinutes != null
          ? plan.durationMinutes! / 60
          : plan.targetHours,
      'startTime': plan.startTime,
      'finishTime': plan.finishTime,
      'isOvertime': plan.isOvertime,
      'unitName': plan.unitName,
      'panelName': plan.panelName,
    };
  }

  Future<void> _restoreRejectedPlanToDraft(JobPlan plan) async {
    final uid = _session.employeeId ?? '';
    if (uid.isEmpty) return;
    final existingDraft = await _repository.getDraft(userId: uid);
    final existingItems = (existingDraft?['items'] as List<dynamic>? ?? [])
        .whereType<Map<String, dynamic>>()
        .map(Map<String, dynamic>.from)
        .toList();
    existingItems.removeWhere(
      (item) => item['rejectedPlanId']?.toString() == plan.planId,
    );
    existingItems.add(_draftFromRejectedPlan(plan));
    await _repository.saveDraft(
      userId: uid,
      items: existingItems,
      sourceType: 'COUNTDOWN',
      replaceItems: true,
      note: existingDraft?['note']?.toString(),
    );
    _triggerRefresh();
    if (_tabController.length > 1) {
      _tabController.animateTo(1);
    }
  }

  Future<void> _deleteRejectedPlan(JobPlan plan) async {
    await _repository.mutateApproval(
      planId: plan.planId,
      action: 'cancel',
      metadata: CommandMetadata(
        commandId:
            'mobile-delete-rejected-${plan.planId}-${DateTime.now().millisecondsSinceEpoch}',
        expectedVersion: plan.version <= 0 ? 1 : plan.version,
      ),
      rejectReason: 'Dihapus oleh pengaju',
    );
    _triggerRefresh();
  }

  void _showCreateSourceSheet() {
    showModalBottomSheet(
      context: context,
      backgroundColor: AppColors.surfaceCard,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: EdgeInsets.all(20),
              child: Text(
                'Buat Rencana Kerja Dari:',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                  color: AppColors.textPrimary,
                ),
              ),
            ),
            ListTile(
              leading: Icon(Icons.timer_outlined, color: AppColors.gold),
              title: Text('Jobdesc List'),
              subtitle: Text('Gunakan sisa jam dari project car aktif'),
              onTap: () async {
                Navigator.pop(ctx);
                final res = await Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) =>
                        _CountdownPlanFormPage(initialDate: _browseDate),
                  ),
                );
                if (res == true) _triggerRefresh();
              },
            ),
            ListTile(
              leading: Icon(
                Icons.assignment_turned_in_outlined,
                color: AppColors.gold,
              ),
              title: Text('Work Order / WOV'),
              subtitle: Text('Tarik dari WO internal atau vendor'),
              onTap: () {
                Navigator.pop(ctx);
                _showWoSourcePicker();
              },
            ),
            ListTile(
              leading: Icon(Icons.add_task_rounded, color: AppColors.gold),
              title: Text('Additional Task'),
              subtitle: Text('Input pekerjaan manual atau urgent'),
              onTap: () async {
                Navigator.pop(ctx);
                final res = await _showAdditionalTaskDialog();
                if (res == true) _triggerRefresh();
              },
            ),
            SizedBox(height: 12),
          ],
        ),
      ),
    );
  }

  Future<void> _showWoSourcePicker() async {
    final woRepo = sl<WorkOrderRepository>();
    final result = await woRepo.getWorkOrders(view: 'ACTIVE');

    result.fold<void>(
      (failure) => AppNotification.showError(
        context,
        failure.message ?? 'Mohon maaf, terjadi kendala. Silakan coba lagi.',
      ),
      (orders) {
        // Filter those already hasCountdownLink?
        // Actually, JobPlan BE will handle duplication.
        showModalBottomSheet(
          context: context,
          isScrollControlled: true,
          backgroundColor: AppColors.surfaceCard,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
          ),
          builder: (ctx) => _WoSourcePicker(
            orders: orders,
            onSelect: (wo) async {
              Navigator.pop(ctx);
              final res = await Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => _SourcePlanFormPage(
                    seed: _PlanSourceSeed(
                      sourceLabel: 'WO',
                      sourceType: 'WO',
                      sourceRefId: wo.id,
                      sourceRoute: '/work-orders?woId=${wo.id}',
                      unitName: wo.unitName,
                      carId: wo.carId,
                      panelName: wo.panelName ?? '-',
                      assignedDivision: wo.toDivName,
                      description: wo.jobDetail,
                      targetHours: wo.estimatedHours ?? 0.0,
                    ),
                    initialDate: _browseDate,
                  ),
                ),
              );
              if (res == true) _triggerRefresh();
            },
          ),
        );
      },
    );
  }

  Future<bool?> _showAdditionalTaskDialog() {
    return Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => _AdditionalPlanFormPage(initialDate: _browseDate),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final canPlan = JobPlanAccess.canCreate(_session);
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        title: Text('Job Plan', style: TextStyle(fontWeight: FontWeight.bold)),
        backgroundColor: AppColors.surfaceCard,
        foregroundColor: AppColors.textPrimary,
        bottom: TabBar(
          isScrollable: true,
          controller: _tabController,
          labelColor: AppColors.gold,
          unselectedLabelColor: AppColors.textMuted,
          indicatorColor: AppColors.gold,
          tabs: [
            Tab(text: 'Approval Plan'),
            if (canPlan) Tab(text: 'Rencana'),
          ],
        ),
      ),
      body: TabBarView(
        controller: _tabController,
        children: [
          _ApprovalTab(
            onPlanTap: _showApprovalPlanDetail,
            refreshNotifier: _refreshNotifier,
            initialDate: _browseDate,
            onRefresh: _triggerRefresh,
          ),
          if (canPlan)
            _BrowseTab(
              initialDate: _browseDate,
              refreshNotifier: _refreshNotifier,
              onRefresh: _triggerRefresh,
              onDraftSubmitted: _showApprovalTab,
              onParamsChanged: (date, divId, carId) {
                setState(() {
                  _browseDate = date;
                });
              },
            ),
        ],
      ),
      // Form rencana tetap dapat dibuka dari kedua tab.
      floatingActionButton: !canPlan
          ? null
          : FloatingActionButton(
              backgroundColor: AppColors.gold,
              onPressed: _showCreateSourceSheet,
              child: Icon(Icons.add_rounded, color: Colors.black),
            ),
    );
  }
}

// ── Countdown Form ────────────────────────────────────────────────────────────

class _CountdownPlanFormPage extends StatefulWidget {
  const _CountdownPlanFormPage({
    required this.initialDate,
    this.initialDraft,
    this.editIndex,
    this.supplementalReason,
    this.replacesPlanId,
    this.initialOvertime = false,
  });

  final DateTime initialDate;
  final Map<String, dynamic>? initialDraft;
  final int? editIndex;
  final String? supplementalReason;
  final String? replacesPlanId;
  final bool initialOvertime;

  @override
  State<_CountdownPlanFormPage> createState() => _CountdownPlanFormPageState();
}

class _CountdownPlanFormPageState extends State<_CountdownPlanFormPage> {
  late final JobPlanRepository _repository;
  late final CountdownRepository _countdownRepo;
  late final SessionManager _session;

  bool _isLoading = true;
  bool _isSaving = false;
  final _supplementalDraftSeed = DateTime.now().microsecondsSinceEpoch;
  String? _selectedDivisionName;
  int? _selectedDivisionId;
  String? get _editingDraftItemId =>
      widget.initialDraft?['draftItemId']?.toString() ??
      (widget.supplementalReason == null
          ? null
          : 'draft_${_supplementalDraftSeed}_0');
  List<Map<String, dynamic>>? _pendingSupplementalItems;

  List<CountdownUnit> _units = [];
  List<CountdownSection> _panels = [];
  List<CountdownJobdesc> _jobdescs = [];
  List<Map<String, dynamic>> _employees = [];

  CountdownUnit? _selectedUnit;
  CountdownSection? _selectedPanel;
  final Set<CountdownJobdesc> _selectedJobs = {};
  Map<String, dynamic>? _selectedEmployee;

  late DateTime _selectedDate;
  TimeOfDay _startTime = TimeOfDay(hour: 8, minute: 0);
  TimeOfDay _finishTime = TimeOfDay(hour: 16, minute: 0);
  final TextEditingController _hoursCtrl = TextEditingController(text: '08:00');
  final TextEditingController _instructionCtrl = TextEditingController();
  bool _finishTimeEdited = false;
  bool _dailyTargetEdited = false;
  bool _isOvertime = false;

  String _panelSectionLabel(CountdownSection panel) {
    final name = panel.sectionName.trim();
    final section = panel.section.trim();
    if (section.isNotEmpty &&
        section != '-' &&
        section.toLowerCase() != name.toLowerCase()) {
      return '$name • $section';
    }
    return name;
  }

  @override
  void initState() {
    super.initState();
    _repository = sl<JobPlanRepository>();
    _countdownRepo = sl<CountdownRepository>();
    _session = sl<SessionManager>();
    _selectedDate = widget.initialDate;
    _isOvertime = widget.initialOvertime;
    _instructionCtrl.text = widget.supplementalReason ?? '';
    _initData();
  }

  Future<void> _initData() async {
    try {
      final units = await _countdownRepo.getUnits(
        role: _session.accessBucket ?? _session.role,
        division: _session.divisionName,
      );
      if (!mounted) return;
      if (widget.initialDraft != null) {
        await _hydrateDraft(widget.initialDraft!, units);
      } else {
        setState(() {
          _units = units;
          _isLoading = false;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  T? _firstWhereOrNull<T>(List<T> list, bool Function(T) test) {
    for (final item in list) {
      if (test(item)) return item;
    }
    return null;
  }

  Future<List<Map<String, dynamic>>> _loadEmployeesForDivision({
    required String unitId,
    required int divisionId,
  }) async {
    final staff = await _repository.getDropdownUsers(divisionId: '$divisionId');
    if (widget.supplementalReason != null &&
        _session.scopeBasis == 'SELF_ONLY') {
      return staff
          .where(
            (row) =>
                '${row['id'] ?? row['employee_id'] ?? ''}' ==
                _session.employeeId,
          )
          .toList();
    }
    return staff;
  }

  Future<void> _hydrateDraft(
    Map<String, dynamic> draft,
    List<CountdownUnit> units,
  ) async {
    final carId = draft['carId']?.toString() ?? '';
    final unit = _firstWhereOrNull(units, (u) => u.carId == carId);
    if (unit == null) {
      if (mounted) {
        setState(() {
          _units = units;
          _isLoading = false;
        });
        AppNotification.showWarning(
          context,
          'Unit ini tidak tersedia untuk direncanakan. Periksa status dan akses unit.',
        );
      }
      return;
    }

    try {
      final divisions = await _countdownRepo.getDivisions(unit.carId);
      final divisionId = int.tryParse('${draft['divisionId'] ?? ''}') ?? 0;
      final division =
          _firstWhereOrNull(divisions, (d) => d.divisionId == divisionId) ??
          (divisions.isNotEmpty ? divisions.first : null);
      if (division == null) {
        if (mounted) setState(() => _isLoading = false);
        return;
      }

      final panels = await _countdownRepo.getSections(
        carId: unit.carId,
        divisionId: division.divisionId,
        plannable: true,
      );
      final employees = await _loadEmployeesForDivision(
        unitId: unit.carId,
        divisionId: division.divisionId,
      );

      final coreId = draft['coreId']?.toString() ?? '';
      final panelName = (draft['panelName'] ?? '').toString().trim();
      CountdownSection? panel;
      CountdownJobdesc? job;
      List<CountdownJobdesc> panelJobs = [];

      for (final p in panels) {
        final jobs = await _countdownRepo.getJobdescs(
          carId: unit.carId,
          divisionId: division.divisionId,
          panelId: p.panelId,
          plannable: true,
        );
        final found = _firstWhereOrNull(jobs, (j) => j.id == coreId);
        if (found != null) {
          panel = p;
          job = found;
          panelJobs = jobs;
          break;
        }
      }

      if (job == null && panelName.isNotEmpty) {
        panel =
            _firstWhereOrNull(
              panels,
              (p) =>
                  p.sectionName.trim().toLowerCase() == panelName.toLowerCase(),
            ) ??
            panel;
      }

      final employeeId = draft['assignedUserId']?.toString() ?? '';
      final employee = _firstWhereOrNull(
        employees,
        (e) => '${e['id'] ?? ''}' == employeeId,
      );

      final start = TimeParser.parseTimeOfDay('${draft['startTime'] ?? ''}');
      final finish = TimeParser.parseTimeOfDay('${draft['finishTime'] ?? ''}');
      final draftHours =
          (draft['targetHours'] as num?)?.toDouble() ??
          TimeParser.parseHHmmToDecimal('${draft['targetHours'] ?? ''}') ??
          0.0;

      if (job == null && widget.editIndex == null && draft['coreId'] != null) {
        if (mounted) {
          setState(() => _isLoading = false);
          AppNotification.showWarning(
            context,
            'Jobdesc ini tidak tersedia untuk direncanakan. Periksa sisa waktu dan status unit.',
          );
        }
        return;
      }
      final hours = draftHours > 0
          ? draftHours
          : job == null
          ? 0.0
          : _availablePlanHours(job).clamp(0.0, 8.0).toDouble();

      if (!mounted) return;
      setState(() {
        _units = units;
        _panels = panels;
        _jobdescs = panelJobs;
        _employees = employees;
        _selectedDivisionId = division.divisionId;
        _selectedDivisionName = division.divisionName;
        _selectedUnit = unit;
        _selectedPanel = panel;
        _selectedJobs.clear();
        if (job != null) _selectedJobs.add(job);
        _selectedEmployee = employee;
        _selectedDate =
            DateTime.tryParse('${draft['taskDate'] ?? ''}') ?? _selectedDate;
        _dailyTargetEdited = hours > 0;
        _hoursCtrl.text = TimeParser.formatDecimalToHHmm(
          hours,
          isTriple: false,
        );
        if (start != null) _startTime = start;
        if (finish != null) {
          _finishTime = finish;
          _finishTimeEdited = true;
        } else {
          _finishTime = _calculateFinishTime(
            startTime: _startTime,
            durationHours: hours,
            date: _selectedDate,
          );
          _finishTimeEdited = false;
        }
        _isOvertime = draft['isOvertime'] == true || draft['isOvertime'] == 1;
        _instructionCtrl.text = draft['note']?.toString() ?? '';
        _isLoading = false;
      });
    } catch (e) {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _onUnitSelected(CountdownUnit unit) async {
    setState(() {
      _selectedUnit = unit;
      _selectedPanel = null;
      _selectedJobs.clear();
      _panels = [];
      _jobdescs = [];
      _isLoading = true;
    });

    try {
      final divisions = await _countdownRepo.getDivisions(unit.carId);
      final currentDivName = _session.divisionName?.toUpperCase() ?? '';

      final availableDivisions = widget.supplementalReason == null
          ? divisions
          : divisions.where((division) {
              if (_session.scopeBasis == 'SELF_ONLY') {
                return division.divisionId == _session.divisionId ||
                    division.divisionName.toUpperCase() == currentDivName;
              }
              return const {
                    'GLOBAL',
                    'ASSIGNED_UNITS',
                  }.contains(_session.scopeBasis) ||
                  _session.canAccessDivision('${division.divisionId}');
            }).toList();
      if (availableDivisions.isEmpty) {
        if (mounted) {
          setState(() => _isLoading = false);
          AppNotification.showWarning(
            context,
            'Tidak ada Countdown pada divisi Anda di unit ini.',
          );
        }
        return;
      }
      var matchingDiv = availableDivisions.firstWhere(
        (d) => d.divisionName.toUpperCase() == currentDivName,
        orElse: () => availableDivisions.first,
      );
      if (widget.supplementalReason != null && availableDivisions.length > 1) {
        if (!mounted) return;
        final selected = await jobPlanMasterSearchPicker(
          context,
          title: 'Pilih Divisi Tugas',
          items: availableDivisions
              .map(
                (division) => <String, dynamic>{
                  'name': division.divisionName,
                  'raw': division,
                },
              )
              .toList(),
          labelBuilder: (row) => row['name'] as String,
        );
        if (selected == null) {
          if (mounted) setState(() => _isLoading = false);
          return;
        }
        matchingDiv = selected['raw'] as CountdownDivision;
      }

      final panels = await _countdownRepo.getSections(
        carId: unit.carId,
        divisionId: matchingDiv.divisionId,
        plannable: true,
      );
      final employees = await _loadEmployeesForDivision(
        unitId: unit.carId,
        divisionId: matchingDiv.divisionId,
      );

      if (!mounted) return;
      setState(() {
        _selectedDivisionName = matchingDiv.divisionName;
        _selectedDivisionId = matchingDiv.divisionId;
        _panels = panels.where((p) => p.totalRemainingHours > 0).toList();
        _employees = widget.replacesPlanId == null
            ? employees
            : employees
                  .where((row) => row['id']?.toString() == _session.employeeId)
                  .toList();
        if (widget.supplementalReason != null &&
            (_session.scopeBasis == 'SELF_ONLY' ||
                widget.replacesPlanId != null)) {
          _selectedEmployee = _firstWhereOrNull(
            employees,
            (row) => row['id']?.toString() == _session.employeeId,
          );
        }
        _isLoading = false;
      });
    } catch (e) {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _onPanelSelected(CountdownSection panel) async {
    setState(() {
      _selectedPanel = panel;
      _selectedJobs.clear();
      _jobdescs = [];
      _isLoading = true;
    });

    try {
      final divisions = await _countdownRepo.getDivisions(_selectedUnit!.carId);
      final currentDivName = _session.divisionName?.toUpperCase() ?? '';
      final matchingDiv = divisions.firstWhere(
        (d) => _selectedDivisionId != null
            ? d.divisionId == _selectedDivisionId
            : d.divisionName.toUpperCase() == currentDivName,
        orElse: () => divisions.first,
      );

      final jobdescs = await _countdownRepo.getJobdescs(
        carId: _selectedUnit!.carId,
        divisionId: matchingDiv.divisionId,
        panelId: panel.panelId,
        plannable: true,
      );
      final activeJobsRaw = jobdescs.where((j) {
        final st = j.status.toUpperCase();
        final canPlan = st == 'PLAN' || st == 'PROSES';
        return canPlan && _hasUsableCountdownJobdesc(j);
      }).toList();

      final uniqueJobs = <String, CountdownJobdesc>{};
      for (final j in activeJobsRaw) {
        final key = j.jobdesc.trim().toLowerCase();
        // Hanya masukkan jika belum ada, untuk mencegah duplikasi (bug backend)
        if (!uniqueJobs.containsKey(key)) {
          uniqueJobs[key] = j;
        }
      }
      final activeJobs = uniqueJobs.values.toList();

      // Draft lokal hanya mengurangi kapasitas planning, bukan sisa aktual pekerjaan.
      final draftData = await sl<JobPlanRepository>().getDraft(
        userId: _session.employeeId ?? '',
      );
      if (draftData != null && draftData.containsKey('items')) {
        final items = draftData['items'] as List<dynamic>;
        for (final item in items) {
          if (item is Map<String, dynamic>) {
            if (item['draftItemId']?.toString() == _editingDraftItemId) {
              continue;
            }
            final coreId = item['coreId']?.toString();
            final hrs = (item['targetHours'] as num?)?.toDouble() ?? 0.0;
            if (coreId != null && hrs > 0) {
              final idx = activeJobs.indexWhere((j) => j.id == coreId);
              if (idx != -1) {
                final original = activeJobs[idx];
                final newAvailable = (_availablePlanHours(original) - hrs)
                    .clamp(0.0, double.infinity);
                activeJobs[idx] = CountdownJobdesc(
                  id: original.id,
                  carId: original.carId,
                  divisionId: original.divisionId,
                  panelName: original.panelName,
                  sectionName: original.sectionName,
                  jobdesc: original.jobdesc,
                  taskCategory: original.taskCategory,
                  progress: original.progress,
                  status: original.status,
                  targetHoursInitial: original.targetHoursInitial,
                  timeExtensionHours: original.timeExtensionHours,
                  targetHoursRevised: original.targetHoursRevised,
                  totalActualHours: original.totalActualHours,
                  remainingHours: original.remainingHours,
                  startDate: original.startDate,
                  deadlineDate: original.deadlineDate,
                  qcLastStatus: original.qcLastStatus,
                  qcValidationStatus: original.qcValidationStatus,
                  qcResultStatus: original.qcResultStatus,
                  qcEstimatedReworkHours: original.qcEstimatedReworkHours,
                  qcReworkDeadlineDate: original.qcReworkDeadlineDate,
                  qcAdvisorNotes: original.qcAdvisorNotes,
                  revisionRequestStatus: original.revisionRequestStatus,
                  requestedRevisionHours: original.requestedRevisionHours,
                  requestedRevisionDeadline: original.requestedRevisionDeadline,
                  requestedRevisionReason: original.requestedRevisionReason,
                  requestedRevisionByName: original.requestedRevisionByName,
                  requestedRevisionAt: original.requestedRevisionAt,
                  approvedRevisionHours: original.approvedRevisionHours,
                  approvedRevisionDeadline: original.approvedRevisionDeadline,
                  approvedRevisionByName: original.approvedRevisionByName,
                  approvedRevisionAt: original.approvedRevisionAt,
                  rejectedRevisionByName: original.rejectedRevisionByName,
                  rejectedRevisionAt: original.rejectedRevisionAt,
                  isLockedByOtherDivision: original.isLockedByOtherDivision,
                  targetHoursRevisedAlias: original.targetHoursRevisedAlias,
                  remainingHoursAlias: original.remainingHoursAlias,
                  availablePlanHours: newAvailable,
                  reservedPlanHours: original.reservedPlanHours + hrs,
                  availablePlanHoursAlias: null,
                  reservedPlanHoursAlias: null,
                );
              }
            }
          }
        }
      }

      if (!mounted) return;
      setState(() {
        _jobdescs = activeJobs;
        _isLoading = false;
      });
    } catch (e) {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  void _syncFinishTime() {
    if (_finishTimeEdited) return;
    final targetHours = TimeParser.parseHHmmToDecimal(_hoursCtrl.text);
    if (targetHours != null && targetHours > 0) {
      setState(() {
        _finishTime = _calculateFinishTime(
          startTime: _startTime,
          durationHours: targetHours,
          date: _selectedDate,
        );
        _isOvertime = CountdownHelper.isOvertimeByTime(
          _finishTime,
          date: _selectedDate,
        );
      });
    }
  }

  double _availablePlanHours(CountdownJobdesc job) {
    final hasExplicitPlanCapacity =
        job.availablePlanHoursAlias != null || job.reservedPlanHours > 0;
    final raw = hasExplicitPlanCapacity
        ? job.availablePlanHours
        : job.remainingHours;
    return raw.clamp(0.0, double.infinity);
  }

  bool _hasUsableCountdownJobdesc(CountdownJobdesc job) {
    final text = job.jobdesc.trim();
    return text.isNotEmpty && text != '-' && _availablePlanHours(job) > 0;
  }

  String _availablePlanHoursLabel(CountdownJobdesc job) {
    final available = _availablePlanHours(job);
    final actual = job.remainingHours.clamp(0.0, double.infinity);
    return '${_formatHoursClock(available, zeroAsClock: true)} tersedia plan • ${_formatHoursClock(actual, zeroAsClock: true)} sisa kerja';
  }

  int _minutesOfDay(TimeOfDay t) => t.hour * 60 + t.minute;

  Future<({double usedNormal, double usedOt, TimeOfDay latestFinish})>
  _employeeDayLoad(String employeeId, {String? excludeDraftItemId}) async {
    return _employeeDayLoadFor(
      repository: _repository,
      session: _session,
      taskDate: _selectedDate,
      employeeId: employeeId,
      excludeDraftItemId: excludeDraftItemId ?? _editingDraftItemId,
      excludePlanId: widget.replacesPlanId,
    );
  }

  Future<void> _applyEmployeeDayCap() async {
    final employeeId = _selectedEmployee?['id']?.toString() ?? '';
    if (employeeId.isEmpty) return;
    final load = await _employeeDayLoad(employeeId);
    if (!mounted) return;

    final eight = TimeOfDay(hour: 8, minute: 0);
    final startTime = _minutesOfDay(load.latestFinish) > _minutesOfDay(eight)
        ? load.latestFinish
        : _startTime;
    final requested = TimeParser.parseHHmmToDecimal(_hoursCtrl.text) ?? 0.0;
    final allowed = JobPlanAllocationHelper.allowedDayHours(
      usedNormal: load.usedNormal,
      usedOt: load.usedOt,
      isOvertime: _isOvertime,
      isSunday: _selectedDate.weekday == DateTime.sunday,
    );
    final capped = requested > allowed ? allowed : requested;
    final finishTime = _calculateFinishTime(
      startTime: startTime,
      durationHours: capped,
      date: _selectedDate,
    );

    setState(() {
      _startTime = startTime;
      _hoursCtrl.text = TimeParser.formatDecimalToHHmm(capped, isTriple: false);
      _finishTime = finishTime;
      _finishTimeEdited = false;
      _isOvertime = CountdownHelper.isOvertimeByTime(
        finishTime,
        date: _selectedDate,
      );
    });
  }

  String _defaultInstruction() {
    if (_selectedJobs.isEmpty) return '';
    final first = _selectedJobs.first;
    return [
      first.jobdesc.trim(),
      first.panelName.trim(),
    ].where((s) => s.isNotEmpty && s != '-').join(' - ');
  }

  Future<void> _save() async {
    if (_pendingSupplementalItems != null) {
      setState(() => _isSaving = true);
      try {
        await _submitSupplementalDraft(
          _repository,
          _session,
          _pendingSupplementalItems!,
          'COUNTDOWN',
        );
        if (mounted) Navigator.pop(context, true);
      } catch (e) {
        if (_pendingSupplementalItems?.length == 1 &&
            JobPlanCommandFeedback.draftSubmissionRejectedBeforeCommit(e)) {
          _pendingSupplementalItems = null;
        }
        if (mounted) {
          AppNotification.showError(
            context,
            friendlyMessage(
              e,
              fallback:
                  'Pengajuan belum terkonfirmasi. Kirim ulang tugas yang sama.',
            ),
          );
        }
      } finally {
        if (mounted) setState(() => _isSaving = false);
      }
      return;
    }
    if (_selectedEmployee == null || _selectedJobs.isEmpty) {
      AppNotification.showWarning(context, 'Lengkapi data terlebih dahulu.');
      return;
    }

    final load = await _employeeDayLoad(
      _selectedEmployee?['id']?.toString() ?? '',
      excludeDraftItemId: widget.initialDraft?['draftItemId']?.toString(),
    );
    if (!mounted) return;
    if (_minutesOfDay(_startTime) < _minutesOfDay(load.latestFinish)) {
      _startTime = load.latestFinish;
      AppNotification.showWarning(
        context,
        'Jam mulai digeser ke ${CountdownHelper.formatTime(_startTime)} karena operator sudah ada jadwal.',
      );
    }
    var hrs = TimeParser.parseHHmmToDecimal(_hoursCtrl.text);
    if (hrs == null || hrs <= 0) {
      AppNotification.showWarning(context, 'Target jam tidak valid.');
      return;
    }

    final allowed = JobPlanAllocationHelper.allowedDayHours(
      usedNormal: load.usedNormal,
      usedOt: load.usedOt,
      isOvertime: _isOvertime,
      isSunday: _selectedDate.weekday == DateTime.sunday,
    );
    if (hrs > allowed) {
      final before = hrs;
      hrs = allowed.clamp(0.0, 9999.0).toDouble();
      _hoursCtrl.text = TimeParser.formatDecimalToHHmm(hrs, isTriple: false);
      AppNotification.showWarning(
        context,
        'Target jam dikurangi dari ${_formatHoursClock(before, zeroAsClock: true)} menjadi ${_formatHoursClock(hrs, zeroAsClock: true)} karena batas jam kerja.',
      );
    }
    if (hrs <= 0) {
      AppNotification.showWarning(context, 'Jam kerja operator sudah penuh.');
      return;
    }

    final totalRemaining = _selectedJobs.fold<double>(
      0.0,
      (sum, j) => sum + _availablePlanHours(j),
    );
    if (JobPlanAllocationHelper.exceedsAvailableByMinute(
      targetHours: hrs,
      availableHours: totalRemaining,
    )) {
      AppNotification.showWarning(
        context,
        'Target jam melebihi sisa jam countdown (maks ${_formatHoursClock(totalRemaining, zeroAsClock: true)}).',
      );
      return;
    }

    setState(() => _isSaving = true);

    try {
      final List<Map<String, dynamic>> draftItems = [];
      final rejectedPlanId = (widget.initialDraft?['rejectedPlanId'] ?? '')
          .toString();
      final existingDraftItemId =
          widget.initialDraft?['draftItemId']?.toString() ?? '';

      final totalSessionHours = hrs;
      final allocations = JobPlanAllocationHelper.allocateSequential(
        taskDate: _selectedDate,
        sessionStartTime: _startTime,
        totalSessionHours: totalSessionHours,
        jobs: _selectedJobs
            .map(
              (job) => JobPlanAllocationTarget(
                jobId: job.id,
                availablePlanHours: _availablePlanHours(job),
              ),
            )
            .toList(),
      );

      final autoDeadlineDate = _calculateJobPlanDeadlineDate(
        _selectedDate,
        totalSessionHours,
      );

      for (final allocation in allocations) {
        final job = _selectedJobs.firstWhere(
          (item) => item.id == allocation.jobId,
        );
        final draftIndex = draftItems.length;

        final draftItem = {
          'draftItemId': existingDraftItemId.isNotEmpty && draftIndex == 0
              ? existingDraftItemId
              : 'draft_${widget.supplementalReason == null ? DateTime.now().microsecondsSinceEpoch : _supplementalDraftSeed}_$draftIndex',
          if (widget.initialDraft?['fromRejectedPlan'] == true)
            'fromRejectedPlan': true,
          if (rejectedPlanId.isNotEmpty) 'rejectedPlanId': rejectedPlanId,
          'sourceType': 'COUNTDOWN',
          if (widget.supplementalReason != null) 'urgent': true,
          if (widget.replacesPlanId != null)
            'replacesPlanId': widget.replacesPlanId,
          'coreId': job.id,
          'carId': _selectedUnit!.carId,
          'divisionId': job.divisionId,
          'panelId': _selectedPanel!.panelId,
          'unitName': _selectedUnit!.unitName,
          'panelName': job.panelName,
          'assignedUserId': _selectedEmployee?['id']?.toString() ?? '',
          'assignedTo':
              (_selectedEmployee?['name'] ??
                      _selectedEmployee?['full_name'] ??
                      '-')
                  .toString(),
          'jobDescription': job.jobdesc,
          'targetHours': allocation.allocatedHours,
          'taskDate': _selectedDate.toIso8601String().split('T').first,
          'startDate': _formatDate(_selectedDate),
          'deadlineDate': autoDeadlineDate,
          'startTime': CountdownHelper.formatTime(allocation.startTime),
          'finishTime': CountdownHelper.formatTime(allocation.finishTime),
          'isOvertime': allocation.isOvertime,
          'note': _instructionCtrl.text.trim(),
        };

        draftItems.addAll(TaskExecutionHelper.splitJobPlanItem(draftItem));
      }

      final canPlan = JobPlanAccess.canCreate(_session);

      if (widget.supplementalReason != null) {
        _pendingSupplementalItems = draftItems;
        await _submitSupplementalDraft(
          _repository,
          _session,
          draftItems,
          'COUNTDOWN',
        );
      } else if (canPlan) {
        final uid = _session.employeeId ?? '';
        if (widget.editIndex != null || widget.initialDraft != null) {
          final existingDraft = await _repository.getDraft(userId: uid);
          final existingItems =
              (existingDraft?['items'] as List<dynamic>? ?? <dynamic>[])
                  .whereType<Map<String, dynamic>>()
                  .map(Map<String, dynamic>.from)
                  .toList();
          final editIndex =
              widget.editIndex ??
              existingItems.indexWhere((t) {
                if (rejectedPlanId.isNotEmpty) {
                  return t['rejectedPlanId']?.toString() == rejectedPlanId;
                }
                return t['draftItemId']?.toString() ==
                    widget.initialDraft?['draftItemId']?.toString();
              });
          if (editIndex >= 0 && editIndex < existingItems.length) {
            existingItems.removeAt(editIndex);
            existingItems.insertAll(editIndex, draftItems);
          } else {
            existingItems.addAll(draftItems);
          }
          await _repository.saveDraft(
            userId: uid,
            items: existingItems,
            sourceType: 'COUNTDOWN',
            replaceItems: true,
          );
        } else {
          await _repository.saveDraft(
            userId: uid,
            items: draftItems,
            sourceType: 'COUNTDOWN',
            replaceItems: false,
          );
        }
      } else {
        for (final item in draftItems) {
          await _repository.createPlan(
            coreId: item['coreId']?.toString() ?? '',
            carId: item['carId']?.toString() ?? '',
            sourceType: 'COUNTDOWN',
            sourceRefId: item['sourceRefId']?.toString() ?? '',
            panelId: _jobPlanInt(item['panelId']),
            unitName: item['unitName']?.toString() ?? '',
            panelName: item['panelName']?.toString() ?? '',
            assignedDivision: item['divisionId']?.toString() ?? '',
            assignedUserId: item['assignedUserId']?.toString() ?? '',
            assignedTo: item['assignedTo']?.toString() ?? '',
            description: item['jobDescription']?.toString() ?? '',
            targetHours: (item['targetHours'] as num?)?.toDouble() ?? 0.0,
            totalProjectHours: (item['totalProjectHours'] as num?)?.toDouble(),
            startDate: item['startDate']?.toString(),
            deadlineDate: item['deadlineDate']?.toString(),
            workDate: item['taskDate']?.toString() ?? '',
            startTime: item['startTime']?.toString() ?? '',
            finishTime: item['finishTime']?.toString() ?? '',
            isOvertime: item['isOvertime'] == true,
            note: item['note']?.toString() ?? '',
          );
        }
      }

      if (!mounted) return;
      Navigator.pop(context, true);
      AppNotification.showSuccess(
        context,
        '${_selectedJobs.length} rencana kerja berhasil dikirim.',
      );
    } catch (e) {
      if (_pendingSupplementalItems?.length == 1 &&
          JobPlanCommandFeedback.draftSubmissionRejectedBeforeCommit(e)) {
        _pendingSupplementalItems = null;
      }
      if (mounted) {
        setState(() => _isSaving = false);
        AppNotification.showError(
          context,
          friendlyMessage(e, fallback: 'Gagal mengirim rencana kerja'),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        title: Text('Job Plan dari Countdown'),
        backgroundColor: AppColors.surfaceCard,
        foregroundColor: AppColors.textPrimary,
        centerTitle: true,
        automaticallyImplyLeading: false,
        actions: [
          IconButton(
            icon: Icon(Icons.close_rounded),
            onPressed: () => Navigator.pop(context),
          ),
        ],
      ),
      body: _isLoading
          ? Center(child: CircularProgressIndicator(color: AppColors.gold))
          : Column(
              children: [
                Expanded(
                  child: AbsorbPointer(
                    absorbing: _pendingSupplementalItems != null,
                    child: ListView(
                      padding: EdgeInsets.all(16),
                      children: [
                        // --- UNIT SELECTION ---
                        _SearchFieldTile(
                          label: 'Unit Kendaraan',
                          value: _selectedUnit?.unitName,
                          hint: 'Cari Unit Countdown',
                          onTap: () async {
                            final res = await jobPlanMasterSearchPicker(
                              context,
                              title: 'Pilih Unit',
                              items: _units
                                  .map(
                                    (u) => {
                                      'id': u.carId,
                                      'name': u.unitName,
                                      'progress': u.progress,
                                      'owner': u.owner,
                                      'raw': u,
                                    },
                                  )
                                  .toList(),
                              labelBuilder: (m) => m['name'].toString(),
                              subtitleBuilder: (m) =>
                                  '${m['progress']}% • ${m['owner']}',
                            );
                            if (res != null) {
                              _onUnitSelected(res['raw'] as CountdownUnit);
                            }
                          },
                        ),
                        SizedBox(height: 12),

                        if (widget.supplementalReason != null &&
                            _selectedDivisionName != null)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 12),
                            child: Text('Divisi: $_selectedDivisionName'),
                          ),
                        // --- PANEL SELECTION ---
                        if (_selectedUnit != null) ...[
                          _SearchFieldTile(
                            label: 'Panel / Section',
                            value: _selectedPanel == null
                                ? null
                                : _panelSectionLabel(_selectedPanel!),
                            hint: 'Pilih Panel di Unit ini',
                            onTap: () async {
                              final res = await jobPlanMasterSearchPicker(
                                context,
                                title: 'Pilih Panel',
                                items: _panels
                                    .where((p) => p.totalRemainingHours > 0)
                                    .map(
                                      (p) => {
                                        'id': p.panelId,
                                        'name': _panelSectionLabel(p),
                                        'section':
                                            '${p.sectionProgress.round()}% • ${p.totalJobdesc} jobdesc • ${_formatHoursClock(p.totalRemainingHours, zeroAsClock: true)} sisa',
                                        'raw': p,
                                      },
                                    )
                                    .toList(),
                                labelBuilder: (m) => m['name'].toString(),
                                subtitleBuilder: (m) => m['section'].toString(),
                              );
                              if (res != null) {
                                _onPanelSelected(
                                  res['raw'] as CountdownSection,
                                );
                              }
                            },
                          ),
                          SizedBox(height: 12),
                        ],

                        // --- JOB SELECTION ---
                        if (_selectedPanel != null) ...[
                          _SearchFieldTile(
                            label: 'Pekerjaan (Jobdesc)',
                            value: _selectedJobs.isEmpty
                                ? null
                                : _selectedJobs.length == 1
                                ? _selectedJobs.first.jobdesc
                                : '${_selectedJobs.length} job dipilih',
                            hint: 'Pilih Tugas di Panel ini',
                            onTap: () async {
                              final res = await jobPlanMultiMasterSearchPicker(
                                context,
                                title: 'Pilih Jobdesc',
                                items: _jobdescs
                                    .map(
                                      (j) => {
                                        'id': j.id,
                                        'name': j.jobdesc,
                                        'progress': j.progress,
                                        'hours': _availablePlanHoursLabel(j),
                                        'raw': j,
                                      },
                                    )
                                    .toList(),
                                initialSelectionIds: _selectedJobs
                                    .map((j) => j.id)
                                    .toSet(),
                                labelBuilder: (m) => m['name'].toString(),
                                subtitleBuilder: (m) =>
                                    '${m['progress']}% • ${m['hours']}',
                              );
                              if (res != null) {
                                setState(() {
                                  _selectedJobs.clear();
                                  double totalRemaining = 0.0;
                                  for (final item in res) {
                                    final job = item['raw'] as CountdownJobdesc;
                                    _selectedJobs.add(job);
                                    totalRemaining += _availablePlanHours(job);
                                  }

                                  if (totalRemaining > 0) {
                                    if (!_dailyTargetEdited) {
                                      final target = totalRemaining
                                          .clamp(0.0, 8.0)
                                          .toDouble();
                                      _hoursCtrl.text =
                                          TimeParser.formatDecimalToHHmm(
                                            target,
                                            isTriple: false,
                                          );
                                    }
                                    _finishTimeEdited = false;
                                    _syncFinishTime();
                                    if (_instructionCtrl.text.trim().isEmpty) {
                                      _instructionCtrl.text =
                                          _defaultInstruction();
                                    }
                                  }
                                });
                              }
                            },
                          ),
                          SizedBox(height: 12),
                        ],

                        // --- PROJECT STATS ---
                        if (_selectedJobs.isNotEmpty) ...[
                          Container(
                            padding: EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: AppColors.background,
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(
                                color: AppColors.gold.withValues(alpha: 0.2),
                              ),
                            ),
                            child: Column(
                              children: [
                                _infoRow(
                                  'Total Target (Dipilih)',
                                  _formatHoursClock(
                                    _selectedJobs.fold<double>(
                                      0.0,
                                      (sum, j) => sum + j.targetHoursRevised,
                                    ),
                                    zeroAsClock: true,
                                  ),
                                ),
                                _infoRow(
                                  'Sisa Jam Kerja (Dipilih)',
                                  _formatHoursClock(
                                    _selectedJobs.fold<double>(
                                      0.0,
                                      (sum, j) => sum + _availablePlanHours(j),
                                    ),
                                    zeroAsClock: true,
                                  ),
                                ),
                                _infoRow(
                                  'Pekerjaan Terpilih',
                                  '${_selectedJobs.length} item',
                                ),
                              ],
                            ),
                          ),
                          SizedBox(height: 16),
                        ],

                        // --- INSTRUCTIONS ---
                        _FormSection(
                          title: 'Instruksi / SPOK',
                          child: TextField(
                            controller: _instructionCtrl,
                            maxLines: 3,
                            style: TextStyle(color: AppColors.textPrimary),
                            decoration: InputDecoration(
                              hintText: 'Tulis instruksi kerja...',
                            ),
                          ),
                        ),
                        JobPlanInstructionHistory(
                          coreIds: _selectedJobs.map((job) => job.id).toList(),
                          controller: _instructionCtrl,
                        ),
                        SizedBox(height: 12),

                        // --- EXECUTOR ---
                        _FormSection(
                          title: 'Pelaksana',
                          child: _SearchFieldTile(
                            label: 'Operator',
                            value:
                                _selectedEmployee?['full_name'] ??
                                _selectedEmployee?['name'],
                            hint: 'Pilih Anggota',
                            onTap: () async {
                              final res = await jobPlanEmployeePicker(
                                context,
                                _employees,
                              );
                              if (res != null) {
                                setState(() => _selectedEmployee = res);
                                await _applyEmployeeDayCap();
                              }
                            },
                          ),
                        ),
                        SizedBox(height: 12),

                        // --- SHIFT ---
                        _FormSection(
                          title: 'Jadwal & Target Jam',
                          child: Column(
                            children: [
                              DurationInput(
                                labelText: 'Target Jam Hari Ini',
                                initialHours: TimeParser.parseHHmmToDecimal(
                                  _hoursCtrl.text,
                                ),
                                isTripleHours:
                                    false, // Always HH:mm for daily countdown target
                                onChanged: (val) {
                                  setState(() {
                                    _dailyTargetEdited = true;
                                    _hoursCtrl.text =
                                        TimeParser.formatDecimalToHHmm(
                                          val,
                                          isTriple: false,
                                        );
                                  });
                                  _finishTimeEdited = false;
                                  _syncFinishTime();
                                },
                              ),
                              SizedBox(height: 12),
                              _dateTile(),
                              SizedBox(height: 8),
                              _timeRow(),
                              SwitchListTile.adaptive(
                                value: _isOvertime,
                                onChanged: (v) async {
                                  setState(() => _isOvertime = v);
                                  await _applyEmployeeDayCap();
                                },
                                title: Text(
                                  'Lembur',
                                  style: TextStyle(
                                    color: AppColors.textPrimary,
                                  ),
                                ),
                                activeThumbColor: AppColors.gold,
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),

                // --- SAVE BUTTON ---
                Container(
                  padding: EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: AppColors.surfaceCard,
                    border: Border(top: BorderSide(color: AppColors.border)),
                  ),
                  child: SafeArea(
                    child: SizedBox(
                      width: double.infinity,
                      height: 54,
                      child: FilledButton(
                        onPressed: _isSaving ? null : _save,
                        style: FilledButton.styleFrom(
                          backgroundColor: AppColors.gold,
                        ),
                        child: Builder(
                          builder: (context) {
                            final canPlan = JobPlanAccess.canCreate(_session);
                            return Text(
                              _isSaving
                                  ? (canPlan ? 'MENYIMPAN...' : 'MENGIRIM...')
                                  : (_pendingSupplementalItems != null
                                        ? 'KIRIM ULANG TUGAS'
                                        : widget.supplementalReason != null
                                        ? 'AJUKAN TUGAS'
                                        : (canPlan
                                              ? 'SIMPAN KE DRAFT'
                                              : 'KIRIM')),
                              style: TextStyle(
                                fontWeight: FontWeight.bold,
                                color: AppColors.background,
                              ),
                            );
                          },
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
    );
  }

  Widget _infoRow(String label, String value) {
    return Padding(
      padding: EdgeInsets.symmetric(vertical: 4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            label,
            style: TextStyle(fontSize: 12, color: AppColors.textMuted),
          ),
          Text(
            value,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.bold,
              color: AppColors.gold,
            ),
          ),
        ],
      ),
    );
  }

  Widget _dateTile() {
    return InkWell(
      onTap: () async {
        final picked = await showDatePicker(
          context: context,
          initialDate: _selectedDate,
          firstDate: DateTime(2025),
          lastDate: DateTime(2027),
        );
        if (picked != null) {
          setState(() => _selectedDate = picked);
          _syncFinishTime();
          await _applyEmployeeDayCap();
        }
      },
      child: Container(
        padding: EdgeInsets.symmetric(vertical: 12, horizontal: 14),
        decoration: BoxDecoration(
          border: Border.all(color: AppColors.border),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(
          children: [
            Icon(Icons.calendar_today, size: 16, color: AppColors.gold),
            SizedBox(width: 12),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Tanggal Kerja',
                  style: TextStyle(fontSize: 10, color: AppColors.textMuted),
                ),
                SizedBox(height: 2),
                Text(
                  _formatDate(_selectedDate),
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    color: AppColors.textPrimary,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _timeRow() {
    return Row(
      children: [
        Expanded(
          child: ClockTimeInput(
            labelText: 'Mulai',
            initialTime: _startTime,
            onChanged: (t) {
              setState(() => _startTime = t);
              _syncFinishTime();
            },
            onTapIcon: () => _pickTime(isStart: true),
          ),
        ),
        SizedBox(width: 12),
        Expanded(
          child: ClockTimeInput(
            labelText: 'Selesai',
            initialTime: _finishTime,
            onChanged: (t) {
              setState(() {
                _finishTime = t;
                _finishTimeEdited = true;
                _isOvertime = CountdownHelper.isOvertimeByTime(_finishTime);
              });
            },
            onTapIcon: () => _pickTime(isStart: false),
          ),
        ),
      ],
    );
  }

  Future<void> _pickTime({required bool isStart}) async {
    final picked = await showTimePicker(
      context: context,
      initialTime: isStart ? _startTime : _finishTime,
    );
    if (picked != null) {
      if (isStart) {
        setState(() => _startTime = picked);
        _syncFinishTime();
      } else {
        setState(() {
          _finishTime = picked;
          _finishTimeEdited = true;
          _isOvertime = CountdownHelper.isOvertimeByTime(_finishTime);
        });
      }
    }
  }

  String _formatDate(DateTime dt) {
    return '${dt.year}-${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')}';
  }
}

class _AdditionalPlanFormPage extends StatefulWidget {
  const _AdditionalPlanFormPage({
    required this.initialDate,
    // ignore: unused_element_parameter
    this.isUrgent = false,
    this.supplementalReason,
    this.replacesPlanId,
    this.initialOvertime = false,
    // ignore: unused_element_parameter
    this.isCountdown = false,
    // ignore: unused_element_parameter
    this.initialDraft,
    // ignore: unused_element_parameter
    this.editIndex,
  });

  final DateTime initialDate;
  final bool isUrgent;
  final String? supplementalReason;
  final String? replacesPlanId;
  final bool initialOvertime;
  final bool isCountdown;
  final Map<String, dynamic>? initialDraft;
  final int? editIndex;

  @override
  State<_AdditionalPlanFormPage> createState() =>
      _AdditionalPlanFormPageState();
}

class _AdditionalPlanFormPageState extends State<_AdditionalPlanFormPage> {
  late final JobPlanRepository _repository;
  late final SessionManager _session;

  bool _isLoading = true;
  bool _isSaving = false;
  final _supplementalDraftSeed = DateTime.now().microsecondsSinceEpoch;
  List<Map<String, dynamic>>? _pendingSupplementalItems;

  final TextEditingController _manualUnitCtrl = TextEditingController();
  final TextEditingController _manualPanelCtrl = TextEditingController();
  final TextEditingController _manualJobCtrl = TextEditingController();

  final TextEditingController _sectionNameCtrl = TextEditingController();
  final TextEditingController _hoursCtrl = TextEditingController();
  final TextEditingController _totalProjectHoursCtrl = TextEditingController();
  final TextEditingController _initialFindingCtrl = TextEditingController();
  final TextEditingController _jobDetailCtrl = TextEditingController();
  final TextEditingController _noteCtrl = TextEditingController();
  final Set<String> _selectedJobs = {};

  List<Map<String, dynamic>> _units = [];
  List<Map<String, dynamic>> _divisions = [];
  List<Map<String, dynamic>> _employees = [];
  List<Map<String, dynamic>> _unitPanels = [];

  Map<String, dynamic>? _selectedUnit;
  String? _selectedComponent;
  String? _selectedPanel;
  String? _selectedPart;
  int? _selectedPanelId;
  String _selectedDivision = '';
  String? _selectedEmployeeId;

  DateTime _selectedDate = DateTime.now();
  DateTime? _deadlineDate;

  TimeOfDay _startTime = TimeOfDay(hour: 8, minute: 0);
  TimeOfDay _finishTime = TimeOfDay(hour: 16, minute: 0);
  bool _finishTimeEdited = false;
  bool _isOvertime = false;
  bool _isRework = false;
  bool _isNonTechnicalJob = false;
  bool _useFreeTextPanel = false;
  bool _useManualInput = false;

  @override
  void initState() {
    super.initState();
    _repository = sl<JobPlanRepository>();
    _session = sl<SessionManager>();
    _selectedDate = widget.initialDate;
    _isOvertime = widget.initialOvertime;
    _noteCtrl.text = widget.supplementalReason ?? '';
    _hoursCtrl.addListener(_syncFinishTimeFromHours);
    _initData();
  }

  @override
  void dispose() {
    _manualUnitCtrl.dispose();
    _manualPanelCtrl.dispose();
    _manualJobCtrl.dispose();
    _sectionNameCtrl.dispose();
    _hoursCtrl.removeListener(_syncFinishTimeFromHours);
    _hoursCtrl.dispose();
    _totalProjectHoursCtrl.dispose();
    _initialFindingCtrl.dispose();
    _jobDetailCtrl.dispose();
    _noteCtrl.dispose();
    super.dispose();
  }

  Future<void> _initData() async {
    try {
      final drop = await _repository.getAdditionalDropdowns();
      if (!mounted) return;
      setState(() {
        _units = List<Map<String, dynamic>>.from(drop['cars'] ?? []);
        _divisions = List<Map<String, dynamic>>.from(drop['divisions'] ?? [])
            .where(
              (division) =>
                  const {
                    'GLOBAL',
                    'ASSIGNED_UNITS',
                  }.contains(_session.scopeBasis) ||
                  _session.canAccessDivision('${division['id']}'),
            )
            .toList();
        _isLoading = false;

        if (widget.initialDraft != null) {
          _hydrateDraft(widget.initialDraft!);
        } else {
          _selectedDivision = _session.divisionName ?? '';
          _applyStandardWorkday();
          if (widget.initialOvertime) {
            _isOvertime = true;
            _startTime = const TimeOfDay(hour: 17, minute: 0);
            _hoursCtrl.text = '01:00';
          }
          _loadDivisionStaff();
        }
      });
    } catch (_) {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  void _hydrateDraft(Map<String, dynamic> draft) {
    final hydrated = JobPlanAdditionalDraftHelper.hydrate(
      draft: draft,
      units: _units,
      divisions: _divisions,
    );

    _selectedJobs.clear();
    _manualUnitCtrl.text = hydrated.manualUnitName;
    _manualPanelCtrl.text = hydrated.manualPanelName;
    _manualJobCtrl.text = hydrated.manualJobDescription;
    _selectedUnit = hydrated.selectedUnit;
    _selectedPanel = hydrated.selectedPanel;
    _selectedPanelId = hydrated.selectedPanelId;
    _selectedComponent = draft['componentName']?.toString();
    _selectedPart = draft['partName']?.toString();
    _useManualInput = hydrated.useManualInput;
    _useFreeTextPanel = hydrated.useFreeTextPanel;
    _sectionNameCtrl.text = hydrated.freeTextPanelName;
    _selectedJobs.addAll(hydrated.selectedJobs);
    _jobDetailCtrl.text = (draft['detailPekerjaan'] ?? '').toString();

    _selectedDivision = hydrated.divisionLabel;
    _selectedEmployeeId = hydrated.selectedEmployeeId;
    _selectedDate = DateTime.tryParse(draft['taskDate'] ?? '') ?? _selectedDate;
    final targetHours = switch (draft['targetHours']) {
      final num value => value.toDouble(),
      final String value => TimeParser.parseHHmmToDecimal(value),
      _ => null,
    };
    _hoursCtrl.text = TimeParser.formatDecimalToHHmm(targetHours ?? 0.0);
    final totalProjectHours = switch (draft['totalProjectHours']) {
      final num value => value.toDouble(),
      final String value => TimeParser.parseHHmmToDecimal(value),
      _ => null,
    };
    _totalProjectHoursCtrl.text =
        totalProjectHours == null || totalProjectHours <= 0
        ? ''
        : TimeParser.formatDecimalToHHmm(totalProjectHours, isTriple: true);
    _deadlineDate = DateTime.tryParse((draft['deadlineDate'] ?? '').toString());

    final st = TimeParser.parseTimeOfDay(draft['startTime'] ?? '');
    if (st != null) _startTime = st;

    final ft = TimeParser.parseTimeOfDay(draft['finishTime'] ?? '');
    if (ft != null) {
      _finishTime = ft;
      _finishTimeEdited = true;
    }

    _isOvertime = draft['isOvertime'] == true || draft['isOvertime'] == 1;
    _isRework = draft['isRework'] == true || draft['isRework'] == 1;
    _isNonTechnicalJob =
        draft['isNonTechnicalJob'] == true || draft['isNonTechnicalJob'] == 1;
    _initialFindingCtrl.text =
        (draft['initialFinding'] ?? draft['temuanAwal'] ?? '').toString();
    _noteCtrl.text = draft['note']?.toString() ?? '';

    _loadDivisionStaff();
    if (_selectedUnit != null) {
      _loadPanelsForUnit(_selectedUnit!['id']?.toString() ?? '');
    }
  }

  String _panelDisplayName(Map<String, dynamic> item) {
    return _pickJobPlanText([
      item['panelName'],
      item['panel_name'],
      item['name'],
      item['label'],
      item['sectionName'],
      item['section'],
    ]);
  }

  String _componentDisplayName(Map<String, dynamic> item) {
    return _pickJobPlanText([
      item['componentName'],
      item['component_name'],
      item['component'],
    ]);
  }

  String _partDisplayName(Map<String, dynamic> item) {
    return _pickJobPlanText([
      item['partName'],
      item['part_name'],
      item['namePart'],
      item['name_part'],
      item['itemName'],
      item['item_name'],
      item['label'],
    ]);
  }

  List<Map<String, dynamic>> _uniqueOptionRows(
    Iterable<Map<String, dynamic>> rows,
    String Function(Map<String, dynamic>) labelBuilder,
  ) {
    final seen = <String>{};
    final result = <Map<String, dynamic>>[];
    for (final row in rows) {
      final label = labelBuilder(row).trim();
      if (label.isEmpty) continue;
      if (seen.add(label.toUpperCase())) {
        result.add({...row, '_label': label});
      }
    }
    result.sort(
      (a, b) => a['_label'].toString().compareTo(b['_label'].toString()),
    );
    return result;
  }

  List<Map<String, dynamic>> get _componentOptions {
    return _uniqueOptionRows(_unitPanels, _componentDisplayName);
  }

  List<Map<String, dynamic>> get _panelOptions {
    final rows = _unitPanels.where((item) {
      if ((_selectedComponent ?? '').trim().isEmpty) return true;
      return _componentDisplayName(item).toUpperCase() ==
          _selectedComponent!.trim().toUpperCase();
    });
    return _uniqueOptionRows(rows, _panelDisplayName);
  }

  List<Map<String, dynamic>> get _partOptions {
    final rows = _unitPanels.where((item) {
      final panelOk =
          (_selectedPanel ?? '').trim().isEmpty ||
          _panelDisplayName(item).toUpperCase() ==
              _selectedPanel!.trim().toUpperCase();
      final componentOk =
          (_selectedComponent ?? '').trim().isEmpty ||
          _componentDisplayName(item).toUpperCase() ==
              _selectedComponent!.trim().toUpperCase();
      return panelOk && componentOk;
    });
    return _uniqueOptionRows(rows, _partDisplayName);
  }

  Future<void> _loadPanelsForUnit(String unitId) async {
    if (unitId.trim().isEmpty) return;
    try {
      final drop = await _repository.getDropdowns(carId: unitId);
      if (!mounted) return;
      setState(() {
        _unitPanels = List<Map<String, dynamic>>.from(drop['panels'] ?? []);
      });
    } catch (_) {
      if (mounted) setState(() => _unitPanels = []);
    }
  }

  Future<void> _loadDivisionStaff() async {
    if (_selectedDivision.isEmpty) return;
    try {
      final staff = await _repository.getDropdownUsers(
        divisionId: _selectedDivision,
      );
      if (!mounted) return;
      setState(() {
        _employees =
            widget.isUrgent &&
                (_session.scopeBasis == 'SELF_ONLY' ||
                    widget.replacesPlanId != null)
            ? staff
                  .where(
                    (row) =>
                        '${row['id'] ?? row['employee_id'] ?? ''}' ==
                        _session.employeeId,
                  )
                  .toList()
            : staff;
        if (widget.isUrgent &&
            (_session.scopeBasis == 'SELF_ONLY' ||
                widget.replacesPlanId != null) &&
            _employees.length == 1) {
          _selectedEmployeeId = _session.employeeId;
        }
      });
    } catch (_) {}
  }

  void _syncFinishTimeFromHours() {
    if (_finishTimeEdited) return;
    final targetHours = TimeParser.parseHHmmToDecimal(_hoursCtrl.text);
    if (targetHours != null && targetHours > 0) {
      setState(() {
        _finishTime = _calculateFinishTime(
          startTime: _startTime,
          durationHours: targetHours,
          date: _selectedDate,
        );
        _isOvertime = CountdownHelper.isOvertimeByTime(
          _finishTime,
          date: _selectedDate,
        );
      });
    }
  }

  void _applyStandardWorkday() {
    setState(() {
      _hoursCtrl.text = TimeParser.formatDecimalToHHmm(8.0, isTriple: false);
      _startTime = TimeOfDay(hour: 8, minute: 0);
      _finishTime = TimeOfDay(hour: 16, minute: 0);
      _finishTimeEdited = false;
      _isOvertime = false;
    });
  }

  Future<void> _save(
    Map<String, dynamic>? selectedUnit,
    Map<String, dynamic>? selectedEmployee,
  ) async {
    if (_pendingSupplementalItems != null) {
      setState(() => _isSaving = true);
      try {
        await _submitSupplementalDraft(
          _repository,
          _session,
          _pendingSupplementalItems!,
          'ADDITIONAL',
        );
        if (mounted) Navigator.pop(context, true);
      } catch (e) {
        if (_pendingSupplementalItems?.length == 1 &&
            JobPlanCommandFeedback.draftSubmissionRejectedBeforeCommit(e)) {
          _pendingSupplementalItems = null;
        }
        if (mounted) {
          AppNotification.showError(
            context,
            friendlyMessage(
              e,
              fallback:
                  'Pengajuan belum terkonfirmasi. Kirim ulang tugas yang sama.',
            ),
          );
        }
      } finally {
        if (mounted) setState(() => _isSaving = false);
      }
      return;
    }
    final manualUnit = _manualUnitCtrl.text.trim();
    final manualPanel = _manualPanelCtrl.text.trim();
    final manualJob = _manualJobCtrl.text.trim();
    final detailPekerjaan = _jobDetailCtrl.text.trim();
    final sourceNote = _noteCtrl.text.trim().isNotEmpty
        ? _noteCtrl.text.trim()
        : detailPekerjaan;
    final usesManualInput = _isNonTechnicalJob || _useManualInput;
    if (_isNonTechnicalJob) {
      if (manualJob.isEmpty) {
        AppNotification.showWarning(context, 'Nama aktivitas wajib diisi.');
        return;
      }
    } else if (_useManualInput) {
      if (selectedUnit == null || manualPanel.isEmpty || manualJob.isEmpty) {
        AppNotification.showWarning(
          context,
          'Pilih unit dari daftar, lalu lengkapi panel & pekerjaan.',
        );
        return;
      }
    } else if (selectedUnit == null || _selectedJobs.isEmpty) {
      AppNotification.showWarning(context, 'Lengkapi pilihan data.');
      return;
    }

    if (_selectedEmployeeId == null) {
      AppNotification.showWarning(context, 'Harap pilih pelaksana.');
      return;
    }

    if (!widget.isCountdown &&
        (selectedUnit == null || _selectedPanelId == null)) {
      AppNotification.showWarning(
        context,
        'Pilih Unit dan Panel Master sebelum membuat Job Plan.',
      );
      return;
    }

    final targetHours = TimeParser.parseHHmmToDecimal(_hoursCtrl.text);
    if (targetHours == null || targetHours <= 0) {
      AppNotification.showWarning(context, 'Target jam tidak valid.');
      return;
    }

    if (!usesManualInput && detailPekerjaan.isEmpty) {
      AppNotification.showWarning(context, 'Detail pekerjaan wajib diisi.');
      return;
    }
    setState(() => _isSaving = true);

    final explicitProjectHours = _parseJobPlanHoursText(
      _totalProjectHoursCtrl.text,
    );
    final deadlineDateText = _deadlineDate != null
        ? _formatDate(_deadlineDate!)
        : _calculateJobPlanDeadlineDate(
            _selectedDate,
            _isNonTechnicalJob
                ? targetHours
                : (explicitProjectHours ?? targetHours),
          );

    try {
      final dayLoad = await _employeeDayLoadFor(
        repository: _repository,
        session: sl<SessionManager>(),
        taskDate: _selectedDate,
        employeeId: _selectedEmployeeId!,
        excludePlanId: widget.replacesPlanId,
        excludeDraftItemId:
            widget.initialDraft?['draftItemId']?.toString() ??
            (widget.isUrgent ? 'draft_${_supplementalDraftSeed}_0' : null),
      );
      if (_minutesOfDayTop(_startTime) <
          _minutesOfDayTop(dayLoad.latestFinish)) {
        _startTime = dayLoad.latestFinish;
        if (mounted) {
          AppNotification.showWarning(
            context,
            'Jam mulai digeser ke ${CountdownHelper.formatTime(_startTime)} karena operator sudah ada jadwal.',
          );
        }
      }

      final jobsToCreate = usesManualInput
          ? <String>{manualJob}
          : _selectedJobs;
      final draftSeed = widget.isUrgent
          ? _supplementalDraftSeed
          : DateTime.now().microsecondsSinceEpoch;
      var draftOffset = 0;
      final session = sl<SessionManager>();
      final drop = await _repository.getAdditionalDropdowns(
        divisionId: _selectedDivision,
      );
      final dynDivs = drop['divisions'] as List? ?? [];
      String divId = '';
      for (final d in dynDivs) {
        if (d['name']?.toString().toUpperCase() ==
            _selectedDivision.toUpperCase()) {
          divId = d['id'].toString();
          break;
        }
      }
      final jobTypeChoices =
          await JobPlanJobTypeHelper.loadAdditionalJobTypeChoices(
            divisionId: _selectedDivision,
            loadDropdowns: _repository.getAdditionalDropdowns,
          );
      final newItems = <Map<String, dynamic>>[];

      // Calculate individual job duration by splitting the total session time
      final totalSessionHours =
          TimeParser.parseHHmmToDecimal(_hoursCtrl.text) ?? 0.0;
      final durationPerJob = totalSessionHours / jobsToCreate.length;

      TimeOfDay currentStartTime = _startTime;

      final uid = session.employeeId ?? '';
      final rejectedPlanId = (widget.initialDraft?['rejectedPlanId'] ?? '')
          .toString();
      final isReplacingDraft =
          rejectedPlanId.isNotEmpty || widget.editIndex != null;

      for (final job in jobsToCreate) {
        final jobTypeChoice = JobPlanJobTypeHelper.findChoiceByName(
          jobTypeChoices,
          job,
        );
        final existingDraftItemId =
            widget.initialDraft?['draftItemId']?.toString() ?? '';
        final nextDraftItemId =
            existingDraftItemId.isNotEmpty && draftOffset == 0
            ? existingDraftItemId
            : 'draft_${draftSeed}_$draftOffset';

        final currentFinishTime = CountdownHelper.calculateFinishTime(
          startTime: currentStartTime,
          durationHours: durationPerJob,
          date: _selectedDate,
        );

        final rawItem = {
          'draftItemId': nextDraftItemId,
          if (widget.initialDraft?['fromRejectedPlan'] == true)
            'fromRejectedPlan': true,
          if ((widget.initialDraft?['rejectedPlanId'] ?? '')
              .toString()
              .isNotEmpty)
            'rejectedPlanId': widget.initialDraft!['rejectedPlanId'],
          'carId': selectedUnit?['id']?.toString() ?? '',
          'divisionId': divId,
          'panelId': _selectedPanelId,
          'panelCustomNote': usesManualInput
              ? manualPanel
              : (_useFreeTextPanel ? null : (_selectedPanel ?? '')),
          'sectionName': _useFreeTextPanel
              ? _sectionNameCtrl.text.trim()
              : null,
          'componentName': _selectedComponent,
          'partName': _selectedPart,
          'panelCategory': null,
          'addPanelToMaster': false,
          'jobTypeId': jobTypeChoice?.id,
          'jobTypeName': jobTypeChoice == null ? job : jobTypeChoice.name,
          'sourceType': 'ADDITIONAL',
          if (widget.isUrgent) 'urgent': true,
          if (widget.replacesPlanId != null)
            'replacesPlanId': widget.replacesPlanId,
          'note': sourceNote,
          'isManualInput': usesManualInput,
          'assignedUserId': _selectedEmployeeId!,
          'assignedUserName':
              selectedEmployee?['name']?.toString() ??
              selectedEmployee?['full_name']?.toString() ??
              '',
          'taskDate': _formatDate(_selectedDate),
          'jobDescription': detailPekerjaan.isNotEmpty ? detailPekerjaan : job,
          'jobdescName': job,
          'detailPekerjaan': detailPekerjaan,
          'initialFinding': _initialFindingCtrl.text.trim().isEmpty
              ? null
              : _initialFindingCtrl.text.trim(),
          'targetHours': durationPerJob,
          'totalProjectHours': _isNonTechnicalJob ? null : explicitProjectHours,
          'startDate': _formatDate(_selectedDate),
          'deadlineDate': deadlineDateText,
          'startTime': CountdownHelper.formatTime(currentStartTime),
          'finishTime': CountdownHelper.formatTime(currentFinishTime),
          'isOvertime': CountdownHelper.isOvertimeByTime(
            currentFinishTime,
            date: _selectedDate,
          ),
          'isRework': _isRework,
          'isNonTechnicalJob': _isNonTechnicalJob,
          'unitName': selectedUnit?['unit_name']?.toString() ?? manualUnit,
          'panelName': usesManualInput
              ? manualPanel
              : (_useFreeTextPanel
                    ? _sectionNameCtrl.text.trim()
                    : (_selectedPanel ?? '')),
        };

        newItems.addAll(TaskExecutionHelper.splitJobPlanItem(rawItem));
        currentStartTime = currentFinishTime;
        draftOffset++;
      }

      final canPlan = JobPlanAccess.canCreate(_session);
      var rejectedCleanupFailed = false;

      if (widget.isUrgent) {
        _pendingSupplementalItems = newItems;
        await _submitSupplementalDraft(
          _repository,
          _session,
          newItems,
          'ADDITIONAL',
        );
      } else if (canPlan) {
        final existingDraft = await _repository.getDraft(userId: uid);
        final existingItems = (existingDraft?['items'] as List<dynamic>? ?? [])
            .whereType<Map<String, dynamic>>()
            .map(Map<String, dynamic>.from)
            .toList();
        existingItems.removeWhere(
          (t) =>
              t['isNonTechnicalJob'] != true &&
              t['carId'] == null &&
              t['panelId'] == null,
        );

        if (isReplacingDraft) {
          final rejectedDraftIndex = rejectedPlanId.isEmpty
              ? -1
              : existingItems.indexWhere(
                  (item) =>
                      item['rejectedPlanId']?.toString() == rejectedPlanId,
                );

          if (rejectedDraftIndex >= 0) {
            existingItems.removeAt(rejectedDraftIndex);
            existingItems.insertAll(rejectedDraftIndex, newItems);
          } else if (rejectedPlanId.isNotEmpty) {
            existingItems.addAll(newItems);
          } else if (widget.editIndex != null &&
              widget.editIndex! >= 0 &&
              widget.editIndex! < existingItems.length) {
            existingItems.removeAt(widget.editIndex!);
            existingItems.insertAll(widget.editIndex!, newItems);
          } else {
            existingItems.addAll(newItems);
          }
          await _repository.saveDraft(
            userId: uid,
            items: existingItems,
            sourceType: 'ADDITIONAL',
            replaceItems: true,
            note: sourceNote,
          );
        } else {
          await _repository.saveDraft(
            userId: uid,
            items: newItems,
            sourceType: 'ADDITIONAL',
            replaceItems: false,
            note: sourceNote,
          );
        }
      } else {
        for (final item in newItems) {
          await _repository.createPlan(
            coreId: item['coreId']?.toString() ?? '',
            carId: item['carId']?.toString() ?? '',
            sourceType: item['sourceType']?.toString() ?? 'ADDITIONAL',
            sourceRefId: item['sourceRefId']?.toString() ?? '',
            panelId: _jobPlanInt(item['panelId']),
            unitName: item['unitName']?.toString() ?? '',
            panelName: item['panelName']?.toString() ?? '',
            assignedDivision: item['divisionId']?.toString() ?? '',
            assignedUserId: item['assignedUserId']?.toString() ?? '',
            assignedTo: item['assignedUserName']?.toString() ?? '',
            description: item['jobDescription']?.toString() ?? '',
            targetHours: (item['targetHours'] as num?)?.toDouble() ?? 0.0,
            totalProjectHours: (item['totalProjectHours'] as num?)?.toDouble(),
            startDate: item['startDate']?.toString(),
            deadlineDate: item['deadlineDate']?.toString(),
            workDate: item['taskDate']?.toString() ?? '',
            startTime: item['startTime']?.toString() ?? '',
            finishTime: item['finishTime']?.toString() ?? '',
            isOvertime: item['isOvertime'] == true,
            isNonTechnicalJob: item['isNonTechnicalJob'] == true,
            note: sourceNote,
          );
        }

        if (isReplacingDraft && rejectedPlanId.isNotEmpty) {
          try {
            await _repository.deleteRejectedPlan(
              planId: rejectedPlanId,
              userId: uid,
            );
          } catch (_) {
            rejectedCleanupFailed = true;
          }
        }
      }

      if (mounted) {
        final successMessage = rejectedCleanupFailed
            ? '${newItems.length} rencana kerja berhasil dikirim. Plan rejected lama belum terhapus otomatis.'
            : '${newItems.length} rencana kerja berhasil dikirim.';
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(successMessage)));
      }
      if (!mounted) return;
      Navigator.pop(context, true);
    } catch (e) {
      if (_pendingSupplementalItems?.length == 1 &&
          JobPlanCommandFeedback.draftSubmissionRejectedBeforeCommit(e)) {
        _pendingSupplementalItems = null;
      }
      if (!mounted) return;
      setState(() => _isSaving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(friendlyMessage(e, fallback: 'Gagal menyimpan task')),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final selectedEmployee = _employees.firstWhere(
      (e) => e['id']?.toString() == _selectedEmployeeId,
      orElse: () => <String, dynamic>{},
    );
    final selectedEmployeeName =
        selectedEmployee['name']?.toString() ??
        selectedEmployee['full_name']?.toString() ??
        '-';

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        title: Text(
          widget.initialDraft != null
              ? 'Edit Job Plan'
              : (widget.isUrgent
                    ? 'Tugas tambahan / pengganti'
                    : 'Additional Job'),
        ),
        backgroundColor: AppColors.surfaceCard,
        foregroundColor: AppColors.textPrimary,
        centerTitle: true,
        automaticallyImplyLeading: false,
        actions: [
          IconButton(
            icon: Icon(Icons.close_rounded),
            onPressed: () => Navigator.pop(context),
          ),
        ],
      ),
      body: _isLoading
          ? Center(child: CircularProgressIndicator(color: AppColors.gold))
          : Column(
              children: [
                Expanded(
                  child: AbsorbPointer(
                    absorbing: _pendingSupplementalItems != null,
                    child: ListView(
                      padding: EdgeInsets.fromLTRB(16, 8, 16, 24),
                      children: [
                        _FormSection(
                          title: 'Team & PIC',
                          child: Column(
                            children: [
                              _SearchFieldTile(
                                label: 'Team / Divisi',
                                value: _selectedDivision,
                                hint: 'Pilih divisi',
                                onTap: _divisions.length <= 1
                                    ? null
                                    : () async {
                                        final res =
                                            await jobPlanMasterSearchPicker(
                                              context,
                                              title: 'Pilih Divisi',
                                              items: _divisions,
                                              labelBuilder: (m) =>
                                                  m['name']?.toString() ?? '',
                                            );
                                        if (res != null) {
                                          setState(() {
                                            _selectedDivision =
                                                res['name']?.toString() ?? '';
                                            _selectedEmployeeId = null;
                                            _selectedJobs.clear();
                                          });
                                          _loadDivisionStaff();
                                        }
                                      },
                              ),
                              SizedBox(height: 12),
                              _SearchFieldTile(
                                label: 'PIC',
                                value: selectedEmployeeName == '-'
                                    ? null
                                    : selectedEmployeeName,
                                hint: 'Pilih PIC',
                                onTap: () async {
                                  final selected = await jobPlanEmployeePicker(
                                    context,
                                    _employees,
                                  );
                                  if (selected != null) {
                                    setState(
                                      () => _selectedEmployeeId = selected['id']
                                          ?.toString(),
                                    );
                                  }
                                },
                              ),
                            ],
                          ),
                        ),
                        SizedBox(height: 16),
                        _FormSection(
                          title: 'Unit & Area Kerja',
                          child: Column(
                            children: [
                              _SearchFieldTile(
                                label: 'Unit',
                                value: _selectedUnit?['unit_name'],
                                hint: 'Cari unit',
                                onTap: () async {
                                  final res = await jobPlanMasterSearchPicker(
                                    context,
                                    title: 'Pilih Unit',
                                    items: _units,
                                    labelBuilder: (m) =>
                                        m['unit_name']?.toString() ?? '',
                                    subtitleBuilder: (m) =>
                                        m['customer_name']?.toString() ?? '',
                                  );
                                  if (res != null) {
                                    setState(() {
                                      _selectedUnit = res;
                                      _manualUnitCtrl.text =
                                          res['unit_name']?.toString() ?? '';
                                      _selectedComponent = null;
                                      _selectedPanel = null;
                                      _selectedPart = null;
                                      _selectedPanelId = null;
                                      _unitPanels = [];
                                    });
                                    await _loadPanelsForUnit(
                                      res['id']?.toString() ?? '',
                                    );
                                  }
                                },
                              ),
                              SizedBox(height: 12),
                              _SearchFieldTile(
                                label: 'Component',
                                value: _selectedComponent,
                                hint: _selectedUnit == null
                                    ? 'Pilih unit dulu'
                                    : 'Cari component',
                                onTap: _selectedUnit == null
                                    ? null
                                    : () async {
                                        final res =
                                            await jobPlanMasterSearchPicker(
                                              context,
                                              title: 'Pilih Component',
                                              items: _componentOptions,
                                              labelBuilder: (m) =>
                                                  m['_label']?.toString() ?? '',
                                            );
                                        if (res != null) {
                                          setState(() {
                                            _selectedComponent = res['_label']
                                                ?.toString();
                                            _selectedPanel = null;
                                            _selectedPart = null;
                                            _selectedPanelId = null;
                                          });
                                        }
                                      },
                              ),
                              SizedBox(height: 12),
                              _SearchFieldTile(
                                label: 'Panel',
                                value: _selectedPanel,
                                hint: _selectedUnit == null
                                    ? 'Pilih unit dulu'
                                    : 'Cari panel',
                                onTap: _selectedUnit == null
                                    ? null
                                    : () async {
                                        final res =
                                            await jobPlanMasterSearchPicker(
                                              context,
                                              title: 'Pilih Panel',
                                              items: _panelOptions,
                                              labelBuilder: (m) =>
                                                  m['_label']?.toString() ?? '',
                                              subtitleBuilder: (m) =>
                                                  _componentDisplayName(m),
                                            );
                                        if (res != null) {
                                          final panelName =
                                              res['_label']?.toString() ?? '';
                                          final partCandidates = _unitPanels
                                              .where(
                                                (item) =>
                                                    _panelDisplayName(
                                                      item,
                                                    ).toUpperCase() ==
                                                    panelName.toUpperCase(),
                                              )
                                              .toList();
                                          setState(() {
                                            _selectedPanel = panelName;
                                            _selectedPart = null;
                                            _selectedPanelId =
                                                partCandidates.length == 1
                                                ? ((partCandidates.first['id']
                                                              as num?)
                                                          ?.toInt() ??
                                                      int.tryParse(
                                                        '${partCandidates.first['id'] ?? ''}',
                                                      ))
                                                : null;
                                          });
                                        }
                                      },
                              ),
                              SizedBox(height: 12),
                              _SearchFieldTile(
                                label: 'Part / Item',
                                value: _selectedPart,
                                hint: _selectedPanel == null
                                    ? 'Pilih panel dulu'
                                    : 'Cari part',
                                onTap: _selectedPanel == null
                                    ? null
                                    : () async {
                                        final res =
                                            await jobPlanMasterSearchPicker(
                                              context,
                                              title: 'Pilih Part / Item',
                                              items: _partOptions,
                                              labelBuilder: (m) =>
                                                  m['_label']?.toString() ?? '',
                                              subtitleBuilder: (m) =>
                                                  _panelDisplayName(m),
                                            );
                                        if (res != null) {
                                          setState(() {
                                            _selectedPart = res['_label']
                                                ?.toString();
                                            _selectedPanelId =
                                                (res['id'] as num?)?.toInt() ??
                                                int.tryParse(
                                                  '${res['id'] ?? ''}',
                                                );
                                          });
                                        }
                                      },
                              ),
                            ],
                          ),
                        ),
                        SizedBox(height: 16),
                        _FormSection(
                          title: 'Pekerjaan',
                          child: Column(
                            children: [
                              _SearchFieldTile(
                                label: 'Jobdesc',
                                value: _selectedJobs.isEmpty
                                    ? null
                                    : _selectedJobs.length == 1
                                    ? _selectedJobs.first
                                    : '${_selectedJobs.length} jobdesc dipilih',
                                hint: 'Pilih atau ketik jobdesc',
                                onTap: () async {
                                  if (_selectedDivision.trim().isEmpty) {
                                    AppNotification.showWarning(
                                      context,
                                      'Pilih divisi dulu sebelum memilih jobdesc.',
                                    );
                                    return;
                                  }

                                  final names =
                                      await JobPlanJobTypeHelper.loadAdditionalJobTypeNames(
                                        divisionId: _selectedDivision,
                                        loadDropdowns:
                                            _repository.getAdditionalDropdowns,
                                      );
                                  if (!context.mounted) return;
                                  final selectedJobs =
                                      await jobPlanMultiJobPicker(
                                        context,
                                        title: 'Pilih Jobdesc',
                                        items: names,
                                        initialSelection: _selectedJobs,
                                      );
                                  if (selectedJobs != null) {
                                    setState(() {
                                      _selectedJobs.clear();
                                      _selectedJobs.addAll(selectedJobs);
                                    });
                                  }
                                },
                              ),
                              SizedBox(height: 12),
                              TextField(
                                controller: _jobDetailCtrl,
                                minLines: 2,
                                maxLines: 4,
                                style: TextStyle(color: AppColors.textPrimary),
                                decoration: InputDecoration(
                                  labelText: 'Detail Pekerjaan *',
                                  hintText: 'Contoh: repair list bawah pintu',
                                ),
                              ),
                              SizedBox(height: 12),
                              TextField(
                                controller: _initialFindingCtrl,
                                minLines: 2,
                                maxLines: 4,
                                style: TextStyle(color: AppColors.textPrimary),
                                decoration: InputDecoration(
                                  labelText: 'Temuan Awal',
                                  hintText:
                                      'Opsional, contoh: retak halus di panel bawah',
                                ),
                              ),
                            ],
                          ),
                        ),
                        SizedBox(height: 16),
                        _FormSection(
                          title: 'Target & Jadwal',
                          child: Column(
                            children: [
                              DurationInput(
                                labelText: 'Target Awal',
                                initialHours: TimeParser.parseHHmmToDecimal(
                                  _hoursCtrl.text,
                                ),
                                onChanged: (val) {
                                  setState(() {
                                    _hoursCtrl.text =
                                        TimeParser.formatDecimalToHHmm(
                                          val,
                                          isTriple: false,
                                        );
                                    _finishTimeEdited = false;
                                    _syncFinishTimeFromHours();
                                  });
                                },
                              ),
                              SizedBox(height: 12),
                              ListTile(
                                contentPadding: EdgeInsets.zero,
                                title: Text(
                                  'Tanggal Pengerjaan',
                                  style: TextStyle(
                                    color: AppColors.textPrimary,
                                  ),
                                ),
                                subtitle: Text(
                                  _formatDate(_selectedDate),
                                  style: TextStyle(color: AppColors.textMuted),
                                ),
                                trailing: Icon(
                                  Icons.calendar_today_rounded,
                                  color: AppColors.gold,
                                  size: 18,
                                ),
                                onTap: () async {
                                  final picked = await showDatePicker(
                                    context: context,
                                    initialDate: _selectedDate,
                                    firstDate: DateTime(2025),
                                    lastDate: DateTime(2027),
                                  );
                                  if (picked != null) {
                                    setState(() {
                                      _selectedDate = picked;
                                      if (!_finishTimeEdited) {
                                        final targetHours =
                                            TimeParser.parseHHmmToDecimal(
                                              _hoursCtrl.text,
                                            );
                                        if (targetHours != null &&
                                            targetHours > 0) {
                                          _finishTime = _calculateFinishTime(
                                            startTime: _startTime,
                                            durationHours: targetHours,
                                            date: _selectedDate,
                                          );
                                        }
                                      }
                                      _isOvertime =
                                          CountdownHelper.isOvertimeByTime(
                                            _finishTime,
                                            date: _selectedDate,
                                          );
                                    });
                                  }
                                },
                              ),
                              ListTile(
                                contentPadding: EdgeInsets.zero,
                                title: Text(
                                  'Deadline',
                                  style: TextStyle(
                                    color: AppColors.textPrimary,
                                  ),
                                ),
                                subtitle: Text(
                                  _deadlineDate != null
                                      ? _formatDate(_deadlineDate!)
                                      : 'Opsional',
                                  style: TextStyle(color: AppColors.textMuted),
                                ),
                                trailing: Icon(
                                  Icons.flag_rounded,
                                  color: AppColors.gold,
                                  size: 18,
                                ),
                                onTap: () async {
                                  final picked = await showDatePicker(
                                    context: context,
                                    initialDate: _deadlineDate ?? _selectedDate,
                                    firstDate: DateTime(2025),
                                    lastDate: DateTime(2030),
                                  );
                                  if (picked != null) {
                                    setState(() => _deadlineDate = picked);
                                  }
                                },
                              ),
                              SizedBox(height: 4),
                              Row(
                                children: [
                                  Expanded(
                                    child: ClockTimeInput(
                                      labelText: 'Jam Mulai',
                                      initialTime: _startTime,
                                      onChanged: (t) {
                                        setState(() {
                                          _startTime = t;
                                          if (!_finishTimeEdited) {
                                            final targetHours =
                                                TimeParser.parseHHmmToDecimal(
                                                  _hoursCtrl.text,
                                                );
                                            if (targetHours != null &&
                                                targetHours > 0) {
                                              _finishTime =
                                                  _calculateFinishTime(
                                                    startTime: _startTime,
                                                    durationHours: targetHours,
                                                    date: _selectedDate,
                                                  );
                                            }
                                          }
                                          _isOvertime =
                                              CountdownHelper.isOvertimeByTime(
                                                _finishTime,
                                                date: _selectedDate,
                                              );
                                        });
                                      },
                                      onTapIcon: () async {
                                        final picked = await showTimePicker(
                                          context: context,
                                          initialTime: _startTime,
                                        );
                                        if (picked != null) {
                                          setState(() {
                                            _startTime = picked;
                                            if (!_finishTimeEdited) {
                                              final targetHours =
                                                  TimeParser.parseHHmmToDecimal(
                                                    _hoursCtrl.text,
                                                  );
                                              if (targetHours != null &&
                                                  targetHours > 0) {
                                                _finishTime =
                                                    _calculateFinishTime(
                                                      startTime: _startTime,
                                                      durationHours:
                                                          targetHours,
                                                      date: _selectedDate,
                                                    );
                                              }
                                            }
                                            _isOvertime =
                                                CountdownHelper.isOvertimeByTime(
                                                  _finishTime,
                                                  date: _selectedDate,
                                                );
                                          });
                                        }
                                      },
                                    ),
                                  ),
                                  SizedBox(width: 12),
                                  Expanded(
                                    child: ClockTimeInput(
                                      labelText: 'Jam Selesai',
                                      initialTime: _finishTime,
                                      onChanged: (t) {
                                        setState(() {
                                          _finishTime = t;
                                          _finishTimeEdited = true;
                                          _isOvertime =
                                              CountdownHelper.isOvertimeByTime(
                                                _finishTime,
                                                date: _selectedDate,
                                              );
                                        });
                                      },
                                      onTapIcon: () async {
                                        final picked = await showTimePicker(
                                          context: context,
                                          initialTime: _finishTime,
                                        );
                                        if (picked != null) {
                                          setState(() {
                                            _finishTime = picked;
                                            _finishTimeEdited = true;
                                            _isOvertime =
                                                CountdownHelper.isOvertimeByTime(
                                                  _finishTime,
                                                  date: _selectedDate,
                                                );
                                          });
                                        }
                                      },
                                    ),
                                  ),
                                ],
                              ),
                              SwitchListTile.adaptive(
                                value: _isOvertime,
                                onChanged: (value) =>
                                    setState(() => _isOvertime = value),
                                contentPadding: EdgeInsets.zero,
                                activeThumbColor: AppColors.gold,
                                title: Text(
                                  'Jam lembur',
                                  style: TextStyle(
                                    color: AppColors.textPrimary,
                                  ),
                                ),
                              ),
                              CheckboxListTile.adaptive(
                                value: _isRework,
                                onChanged: (v) =>
                                    setState(() => _isRework = v ?? false),
                                contentPadding: EdgeInsets.zero,
                                title: Text(
                                  'Pekerjaan Rework',
                                  style: TextStyle(
                                    fontSize: 13,
                                    color: AppColors.textPrimary,
                                  ),
                                ),
                                activeColor: AppColors.gold,
                              ),
                            ],
                          ),
                        ),

                        SizedBox(height: 16),

                        _FormSection(
                          title: 'Instruksi / SPOK',
                          child: TextField(
                            controller: _noteCtrl,
                            maxLines: 2,
                            style: TextStyle(color: AppColors.textPrimary),
                            decoration: InputDecoration(
                              hintText: 'Tulis catatan khusus (opsional)',
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),

                // ── Submit bar ─────────────────────────────────────
                Container(
                  padding: EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: AppColors.surfaceCard,
                    border: Border(top: BorderSide(color: AppColors.border)),
                  ),
                  child: SafeArea(
                    top: false,
                    child: SizedBox(
                      width: double.infinity,
                      height: 54,
                      child: FilledButton(
                        onPressed: _isSaving
                            ? null
                            : () => _save(_selectedUnit, selectedEmployee),
                        style: FilledButton.styleFrom(
                          backgroundColor: AppColors.gold,
                        ),
                        child: Builder(
                          builder: (context) {
                            final session = sl<SessionManager>();
                            final canPlan = JobPlanAccess.canCreate(session);
                            return Text(
                              _isSaving
                                  ? (canPlan ? 'MENYIMPAN...' : 'MENGIRIM...')
                                  : (_pendingSupplementalItems != null
                                        ? 'KIRIM ULANG TUGAS'
                                        : widget.isUrgent
                                        ? 'AJUKAN TUGAS'
                                        : (canPlan
                                              ? 'SIMPAN KE DRAFT'
                                              : 'KIRIM')),
                              style: TextStyle(
                                fontWeight: FontWeight.bold,
                                color: AppColors.background,
                              ),
                            );
                          },
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
    );
  }

  String _formatDate(DateTime dt) {
    return '${dt.year}-${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')}';
  }
}

// ── Work Order / WOV Source Picker ───────────────────────────────────────────

class _WoSourcePicker extends StatelessWidget {
  const _WoSourcePicker({required this.orders, required this.onSelect});

  final List<WorkOrder> orders;
  final ValueChanged<WorkOrder> onSelect;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: FractionallySizedBox(
        heightFactor: 0.8,
        child: Column(
          children: [
            Padding(
              padding: EdgeInsets.all(20),
              child: Text(
                'Pilih Work Order',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                  color: AppColors.textPrimary,
                ),
              ),
            ),
            Expanded(
              child: orders.isEmpty
                  ? Center(
                      child: Text(
                        'Tidak ada WO aktif',
                        style: TextStyle(color: AppColors.textMuted),
                      ),
                    )
                  : ListView.builder(
                      itemCount: orders.length,
                      itemBuilder: (ctx, i) {
                        final wo = orders[i];
                        return ListTile(
                          title: Text(
                            wo.unitName,
                            style: TextStyle(
                              color: AppColors.textPrimary,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          subtitle: Text(
                            '${wo.jobDetail}\nPanel: ${wo.panelName ?? '-'}',
                            style: TextStyle(fontSize: 12),
                          ),
                          trailing: Icon(
                            Icons.chevron_right_rounded,
                            color: AppColors.gold,
                          ),
                          isThreeLine: true,
                          onTap: () => onSelect(wo),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

// ── Generic Source Form (WO/WOV) ─────────────────────────────────────────────

class _PlanSourceSeed {
  _PlanSourceSeed({
    required this.sourceLabel,
    required this.sourceType,
    required this.sourceRefId,
    required this.sourceRoute,
    required this.unitName,
    required this.carId,
    required this.panelName,
    required this.assignedDivision,
    required this.description,
    required this.targetHours,
  });

  final String sourceLabel;
  final String sourceType;
  final String sourceRefId;
  final String sourceRoute;
  final String unitName;
  final String carId;
  final String panelName;
  final String assignedDivision;
  final String description;
  final double targetHours;
}

class _SourcePlanFormPage extends StatefulWidget {
  const _SourcePlanFormPage({required this.seed, required this.initialDate});

  final _PlanSourceSeed seed;
  final DateTime initialDate;

  @override
  State<_SourcePlanFormPage> createState() => _SourcePlanFormPageState();
}

class _SourcePlanFormPageState extends State<_SourcePlanFormPage> {
  late final JobPlanRepository _repository;
  bool _isLoading = true;
  bool _isSaving = false;

  final TextEditingController _jobdescCtrl = TextEditingController();
  final TextEditingController _panelCtrl = TextEditingController();
  final TextEditingController _hoursCtrl = TextEditingController();
  final TextEditingController _noteCtrl = TextEditingController();

  List<Map<String, dynamic>> _employees = [];
  String? _selectedEmployeeId;

  late DateTime _selectedDate;
  TimeOfDay _startTime = TimeOfDay(hour: 8, minute: 0);
  TimeOfDay _finishTime = TimeOfDay(hour: 16, minute: 0);
  bool _finishTimeEdited = false;
  bool _isOvertime = false;

  @override
  void initState() {
    super.initState();
    _repository = sl<JobPlanRepository>();
    _selectedDate = widget.initialDate;
    _jobdescCtrl.text = widget.seed.description;
    _panelCtrl.text = widget.seed.panelName;
    _hoursCtrl.text = TimeParser.formatDecimalToHHmm(
      widget.seed.targetHours,
      isTriple: false,
    );
    _hoursCtrl.addListener(_syncFinishTimeFromHours);
    _initData();
  }

  @override
  void dispose() {
    _jobdescCtrl.dispose();
    _panelCtrl.dispose();
    _hoursCtrl.removeListener(_syncFinishTimeFromHours);
    _hoursCtrl.dispose();
    _noteCtrl.dispose();
    super.dispose();
  }

  Future<void> _initData() async {
    try {
      final staff = await _repository.getDropdownUsers(
        divisionId: widget.seed.assignedDivision,
      );
      if (!mounted) return;
      setState(() {
        _employees = staff;
        _isLoading = false;
        _syncFinishTimeFromHours();
      });
    } catch (_) {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  void _syncFinishTimeFromHours() {
    if (_finishTimeEdited) return;
    final targetHours = TimeParser.parseHHmmToDecimal(_hoursCtrl.text);
    if (targetHours != null && targetHours > 0) {
      setState(() {
        _finishTime = _calculateFinishTime(
          startTime: _startTime,
          durationHours: targetHours,
          date: _selectedDate,
        );
        _isOvertime = CountdownHelper.isOvertimeByTime(
          _finishTime,
          date: _selectedDate,
        );
      });
    }
  }

  void _applyStandardWorkday() {
    setState(() {
      _hoursCtrl.text = TimeParser.formatDecimalToHHmm(8.0, isTriple: false);
      _startTime = TimeOfDay(hour: 8, minute: 0);
      _finishTime = TimeOfDay(hour: 17, minute: 0);
      _finishTimeEdited = false;
      _isOvertime = false;
    });
  }

  Future<void> _save(String selectedEmployeeName) async {
    final targetHours = TimeParser.parseHHmmToDecimal(_hoursCtrl.text);
    if (_selectedEmployeeId == null) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Harap pilih pelaksana.')));
      return;
    }
    if (_jobdescCtrl.text.trim().isEmpty) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Jobdesc tidak boleh kosong.')));
      return;
    }
    if (targetHours == null || targetHours <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Target hours harus valid dan lebih dari 0.')),
      );
      return;
    }

    setState(() => _isSaving = true);
    final sourceNote = _noteCtrl.text.trim();
    final deadlineDateText = _calculateJobPlanDeadlineDate(
      _selectedDate,
      targetHours,
    );

    try {
      final session = sl<SessionManager>();
      final drop = await _repository.getAdditionalDropdowns(
        divisionId: widget.seed.assignedDivision,
      );
      final dynDivs = drop['divisions'] as List? ?? [];
      String divId = '';
      for (final d in dynDivs) {
        if (d['name']?.toString().toUpperCase() ==
            widget.seed.assignedDivision.toUpperCase()) {
          divId = d['id'].toString();
          break;
        }
      }

      final newItem = <String, dynamic>{
        'draftItemId': 'draft_${DateTime.now().microsecondsSinceEpoch}',
        'carId': widget.seed.carId,
        'sourceRefId': widget.seed.sourceRefId,
        'divisionId': divId,
        'panelId': null,
        'panelCustomNote': _panelCtrl.text.trim().isNotEmpty
            ? _panelCtrl.text.trim()
            : widget.seed.panelName,
        'jobTypeId': null,
        'assignedUserId': _selectedEmployeeId!,
        'assignedUserName': selectedEmployeeName,
        'unitName': widget.seed.unitName,
        'panelName': _panelCtrl.text.trim().isNotEmpty
            ? _panelCtrl.text.trim()
            : widget.seed.panelName,
        'sourceType': widget.seed.sourceType,
        'taskDate': _formatDate(_selectedDate),
        'jobDescription': _jobdescCtrl.text.trim().isNotEmpty
            ? _jobdescCtrl.text.trim()
            : widget.seed.description,
        'targetHours': targetHours,
        'startDate': _formatDate(_selectedDate),
        'deadlineDate': deadlineDateText,
        'startTime': CountdownHelper.formatTime(_startTime),
        'finishTime': CountdownHelper.formatTime(_finishTime),
        'isOvertime': _isOvertime,
      };

      final splitItems = TaskExecutionHelper.splitJobPlanItem(newItem);
      final uid = session.employeeId ?? '';

      final canPlan = JobPlanAccess.canCreate(session);

      if (canPlan) {
        final existingDraft = await _repository.getDraft(userId: uid);
        final existingItems = (existingDraft?['items'] as List<dynamic>? ?? [])
            .whereType<Map<String, dynamic>>()
            .map(Map<String, dynamic>.from)
            .toList();
        existingItems.removeWhere(
          (t) => t['carId'] == null && t['panelId'] == null,
        );

        existingItems.addAll(splitItems);

        await _repository.saveDraft(
          userId: uid,
          items: existingItems,
          sourceType: widget.seed.sourceType,
          replaceItems: true,
          note: sourceNote,
        );
      } else {
        for (final item in splitItems) {
          await _repository.createPlan(
            coreId: item['coreId']?.toString() ?? '',
            carId: item['carId']?.toString() ?? '',
            sourceType:
                item['sourceType']?.toString() ?? widget.seed.sourceType,
            sourceRefId: item['sourceRefId']?.toString() ?? '',
            panelId: _jobPlanInt(item['panelId']),
            unitName: item['unitName']?.toString() ?? '',
            panelName: item['panelName']?.toString() ?? '',
            assignedDivision: item['divisionId']?.toString() ?? '',
            assignedUserId: item['assignedUserId']?.toString() ?? '',
            assignedTo: item['assignedUserName']?.toString() ?? '',
            description: item['jobDescription']?.toString() ?? '',
            targetHours: (item['targetHours'] as num?)?.toDouble() ?? 0.0,
            totalProjectHours: (item['totalProjectHours'] as num?)?.toDouble(),
            startDate: item['startDate']?.toString(),
            deadlineDate: item['deadlineDate']?.toString(),
            workDate: item['taskDate']?.toString() ?? '',
            startTime: item['startTime']?.toString() ?? '',
            finishTime: item['finishTime']?.toString() ?? '',
            isOvertime: item['isOvertime'] == true,
            note: sourceNote,
          );
        }
      }

      if (!mounted) return;
      Navigator.pop(context, true);
      AppNotification.showSuccess(context, 'Rencana kerja berhasil dikirim.');
    } catch (e) {
      if (!mounted) return;
      setState(() => _isSaving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(friendlyMessage(e, fallback: 'Gagal menyimpan task')),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final selectedEmployee = _employees.firstWhere(
      (e) => e['id']?.toString() == _selectedEmployeeId,
      orElse: () => <String, dynamic>{},
    );
    final selectedEmployeeName =
        selectedEmployee['name']?.toString() ??
        selectedEmployee['full_name']?.toString() ??
        '-';

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        title: Text('Job Plan dari ${widget.seed.sourceLabel}'),
        backgroundColor: AppColors.surfaceCard,
        foregroundColor: AppColors.textPrimary,
        centerTitle: true,
        automaticallyImplyLeading: false,
        actions: [
          IconButton(
            icon: Icon(Icons.close_rounded),
            onPressed: () => Navigator.pop(context),
          ),
        ],
      ),
      body: _isLoading
          ? Center(child: CircularProgressIndicator(color: AppColors.gold))
          : Column(
              children: [
                Expanded(
                  child: ListView(
                    padding: EdgeInsets.fromLTRB(16, 12, 16, 24),
                    children: [
                      _FormSection(
                        title: 'Info Sumber',
                        child: _SourcePlanSummary(
                          sourceLabel: widget.seed.sourceLabel,
                          unitName: widget.seed.unitName,
                          panelName: _panelCtrl.text.trim().isNotEmpty
                              ? _panelCtrl.text.trim()
                              : widget.seed.panelName,
                          jobDescription: _jobdescCtrl.text.trim().isNotEmpty
                              ? _jobdescCtrl.text.trim()
                              : widget.seed.description,
                          picName: selectedEmployeeName,
                          startTime: CountdownHelper.formatTime(_startTime),
                          finishTime: CountdownHelper.formatTime(_finishTime),
                          totalHours: _hoursCtrl.text.trim().isNotEmpty
                              ? _hoursCtrl.text.trim()
                              : _formatHours(widget.seed.targetHours),
                        ),
                      ),
                      SizedBox(height: 12),
                      _FormSection(
                        title: 'Panel & Jobdesc',
                        child: Column(
                          children: [
                            TextField(
                              controller: _panelCtrl,
                              style: TextStyle(color: AppColors.textPrimary),
                              decoration: InputDecoration(
                                labelText: 'Panel / Section *',
                                hintText: 'Nama panel atau section',
                                prefixIcon: Icon(
                                  Icons.layers_rounded,
                                  size: 18,
                                  color: AppColors.textMuted,
                                ),
                              ),
                            ),
                            SizedBox(height: 10),
                            TextField(
                              controller: _jobdescCtrl,
                              minLines: 2,
                              maxLines: 4,
                              style: TextStyle(color: AppColors.textPrimary),
                              decoration: InputDecoration(
                                labelText: 'Jobdesc / Deskripsi Pekerjaan *',
                                hintText: 'Deskripsi pekerjaan',
                                prefixIcon: Icon(
                                  Icons.work_outline_rounded,
                                  size: 18,
                                  color: AppColors.textMuted,
                                ),
                                alignLabelWithHint: true,
                              ),
                            ),
                          ],
                        ),
                      ),
                      SizedBox(height: 12),
                      _FormSection(
                        title: 'Pelaksana',
                        child: Column(
                          children: [
                            _SearchFieldTile(
                              label: 'Pelaksana',
                              value: selectedEmployeeName == '-'
                                  ? null
                                  : selectedEmployeeName,
                              hint: 'Pilih Pelaksana',
                              onTap: () async {
                                final selected = await jobPlanEmployeePicker(
                                  context,
                                  _employees,
                                );
                                if (selected != null) {
                                  setState(
                                    () => _selectedEmployeeId = selected['id']
                                        ?.toString(),
                                  );
                                }
                              },
                            ),
                            SizedBox(height: 12),
                            DurationInput(
                              labelText: 'Target Jam Pengerjaan',
                              initialHours: TimeParser.parseHHmmToDecimal(
                                _hoursCtrl.text,
                              ),
                              onChanged: (val) {
                                setState(() {
                                  _hoursCtrl.text =
                                      TimeParser.formatDecimalToHHmm(
                                        val,
                                        isTriple: false,
                                      );
                                  _finishTimeEdited = false;
                                  _syncFinishTimeFromHours();
                                });
                              },
                            ),
                            SizedBox(height: 8),
                            Align(
                              alignment: Alignment.centerLeft,
                              child: OutlinedButton(
                                onPressed: _applyStandardWorkday,
                                child: Text('Set jam kerja normal 8 jam'),
                              ),
                            ),
                          ],
                        ),
                      ),
                      SizedBox(height: 16),
                      _FormSection(
                        title: 'Jadwal',
                        child: Column(
                          children: [
                            ListTile(
                              contentPadding: EdgeInsets.zero,
                              title: Text(
                                'Tanggal Pengerjaan',
                                style: TextStyle(color: AppColors.textPrimary),
                              ),
                              subtitle: Text(
                                _formatDate(_selectedDate),
                                style: TextStyle(color: AppColors.textMuted),
                              ),
                              trailing: Icon(
                                Icons.calendar_today_rounded,
                                color: AppColors.gold,
                                size: 18,
                              ),
                              onTap: () async {
                                final picked = await showDatePicker(
                                  context: context,
                                  initialDate: _selectedDate,
                                  firstDate: DateTime(2025),
                                  lastDate: DateTime(2027),
                                );
                                if (picked != null) {
                                  setState(() {
                                    _selectedDate = picked;
                                    _syncFinishTimeFromHours();
                                  });
                                }
                              },
                            ),
                            SizedBox(height: 4),
                            Row(
                              children: [
                                Expanded(
                                  child: ClockTimeInput(
                                    labelText: 'Mulai',
                                    initialTime: _startTime,
                                    onChanged: (t) {
                                      setState(() {
                                        _startTime = t;
                                        _syncFinishTimeFromHours();
                                      });
                                    },
                                    onTapIcon: () async {
                                      final picked = await showTimePicker(
                                        context: context,
                                        initialTime: _startTime,
                                      );
                                      if (picked != null) {
                                        setState(() {
                                          _startTime = picked;
                                          _syncFinishTimeFromHours();
                                        });
                                      }
                                    },
                                  ),
                                ),
                                SizedBox(width: 12),
                                Expanded(
                                  child: ClockTimeInput(
                                    labelText: 'Selesai',
                                    initialTime: _finishTime,
                                    onChanged: (t) {
                                      setState(() {
                                        _finishTime = t;
                                        _finishTimeEdited = true;
                                        _isOvertime =
                                            CountdownHelper.isOvertimeByTime(
                                              _finishTime,
                                              date: _selectedDate,
                                            );
                                      });
                                    },
                                    onTapIcon: () async {
                                      final picked = await showTimePicker(
                                        context: context,
                                        initialTime: _finishTime,
                                      );
                                      if (picked != null) {
                                        setState(() {
                                          _finishTime = picked;
                                          _finishTimeEdited = true;
                                          _isOvertime =
                                              CountdownHelper.isOvertimeByTime(
                                                _finishTime,
                                                date: _selectedDate,
                                              );
                                        });
                                      }
                                    },
                                  ),
                                ),
                              ],
                            ),
                            SwitchListTile.adaptive(
                              value: _isOvertime,
                              onChanged: (value) =>
                                  setState(() => _isOvertime = value),
                              contentPadding: EdgeInsets.zero,
                              activeThumbColor: AppColors.gold,
                              title: Text(
                                'Jam lembur',
                                style: TextStyle(color: AppColors.textPrimary),
                              ),
                            ),
                          ],
                        ),
                      ),
                      SizedBox(height: 16),
                      _FormSection(
                        title: 'Instruksi / SPOK',
                        child: TextField(
                          controller: _noteCtrl,
                          maxLines: 2,
                          style: TextStyle(color: AppColors.textPrimary),
                          decoration: InputDecoration(
                            hintText: 'Tulis catatan khusus (SPOK)',
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                Container(
                  padding: EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: AppColors.surfaceCard,
                    border: Border(top: BorderSide(color: AppColors.border)),
                  ),
                  child: SafeArea(
                    top: false,
                    child: SizedBox(
                      width: double.infinity,
                      height: 54,
                      child: FilledButton(
                        onPressed: _isSaving
                            ? null
                            : () => _save(selectedEmployeeName),
                        style: FilledButton.styleFrom(
                          backgroundColor: AppColors.gold,
                        ),
                        child: Text(
                          _isSaving ? 'MENYIMPAN...' : 'SIMPAN KE DRAFT',
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            color: AppColors.background,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
    );
  }

  String _formatDate(DateTime dt) {
    return '${dt.year}-${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')}';
  }
}

// ── Reusable Form Widgets ──────────────────────────────────────────────────

class _SourcePlanSummary extends StatelessWidget {
  const _SourcePlanSummary({
    required this.sourceLabel,
    required this.unitName,
    required this.panelName,
    required this.jobDescription,
    required this.picName,
    required this.startTime,
    required this.finishTime,
    required this.totalHours,
  });

  final String sourceLabel;
  final String unitName;
  final String panelName;
  final String jobDescription;
  final String picName;
  final String startTime;
  final String finishTime;
  final String totalHours;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.surfaceInput,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: AppColors.gold.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  sourceLabel.toUpperCase(),
                  style: TextStyle(
                    fontSize: 10,
                    color: AppColors.gold,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.6,
                  ),
                ),
              ),
              Spacer(),
              Text(
                totalHours,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w800,
                  color: AppColors.gold,
                ),
              ),
            ],
          ),
          SizedBox(height: 12),
          _SourceSummaryRow(
            icon: Icons.directions_car_filled_outlined,
            label: 'Unit',
            value: unitName,
          ),
          _SourceSummaryRow(
            icon: Icons.layers_outlined,
            label: 'Panel',
            value: panelName.isNotEmpty ? panelName : '-',
          ),
          _SourceSummaryRow(
            icon: Icons.assignment_outlined,
            label: 'Jobdesc',
            value: jobDescription.isNotEmpty ? jobDescription : '-',
            maxLines: 2,
          ),
          _SourceSummaryRow(
            icon: Icons.person_outline,
            label: 'PIC',
            value: picName.isNotEmpty ? picName : '-',
          ),
          _SourceSummaryRow(
            icon: Icons.schedule_outlined,
            label: 'Jam',
            value: '$startTime - $finishTime',
          ),
        ],
      ),
    );
  }
}

class _SourceSummaryRow extends StatelessWidget {
  const _SourceSummaryRow({
    required this.icon,
    required this.label,
    required this.value,
    this.maxLines = 1,
  });

  final IconData icon;
  final String label;
  final String value;
  final int maxLines;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(bottom: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 16, color: AppColors.gold),
          SizedBox(width: 8),
          SizedBox(
            width: 58,
            child: Text(
              label,
              style: TextStyle(fontSize: 11, color: AppColors.textMuted),
            ),
          ),
          SizedBox(width: 8),
          Expanded(
            child: Text(
              value,
              maxLines: maxLines,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: AppColors.textPrimary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _FormSection extends StatelessWidget {
  const _FormSection({required this.title, required this.child});
  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title.toUpperCase(),
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w800,
            color: AppColors.gold,
            letterSpacing: 1.2,
          ),
        ),
        SizedBox(height: 10),
        child,
      ],
    );
  }
}

class _SearchFieldTile extends StatelessWidget {
  const _SearchFieldTile({
    required this.label,
    required this.value,
    required this.hint,
    required this.onTap,
  });
  final String label;
  final String? value;
  final String hint;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        padding: EdgeInsets.symmetric(vertical: 12, horizontal: 14),
        decoration: BoxDecoration(
          color: AppColors.surfaceInput,
          border: Border.all(color: AppColors.border),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    label,
                    style: TextStyle(fontSize: 10, color: AppColors.textMuted),
                  ),
                  SizedBox(height: 2),
                  Text(
                    value ?? hint,
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      color: onTap == null
                          ? AppColors.textDisabled
                          : value != null
                          ? AppColors.textPrimary
                          : AppColors.textDisabled,
                    ),
                  ),
                ],
              ),
            ),
            Icon(Icons.keyboard_arrow_down_rounded, color: AppColors.gold),
          ],
        ),
      ),
    );
  }
}

/// Approval tab: semua rencana harian dengan multi-filter lokal.
class _ApprovalTab extends StatefulWidget {
  const _ApprovalTab({
    required this.onPlanTap,
    required this.refreshNotifier,
    required this.onRefresh,
    this.initialDate,
  });

  final Future<void> Function(JobPlan) onPlanTap;
  final ValueNotifier<int> refreshNotifier;
  final VoidCallback onRefresh;
  final DateTime? initialDate;

  @override
  State<_ApprovalTab> createState() => _ApprovalTabState();
}

class _ApprovalTabState extends State<_ApprovalTab> {
  late final JobPlanRepository _repo;
  late final SessionManager _session;
  late DateTime _date;

  bool _isLoading = false;
  bool _isBulkApproving = false;
  List<JobPlan> _planItems = [];
  Map<String, String> _unitNamesById = {};
  Map<String, String> _divisionNamesById = {};
  Map<String, String> _employeeNamesById = {};
  final Set<String> _unitFilters = {};
  final Set<String> _divisionFilters = {};
  final Set<String> _picFilters = {};
  final Set<String> _selectedIds = {};

  String get _dateStr =>
      '${_date.year}-${_date.month.toString().padLeft(2, '0')}-${_date.day.toString().padLeft(2, '0')}';

  List<JobPlan> get _filteredPlans {
    return _planItems.where((plan) {
      if (_unitFilters.isNotEmpty &&
          !_unitFilters.contains(_planUnitFilterValue(plan))) {
        return false;
      }
      if (_divisionFilters.isNotEmpty &&
          !_divisionFilters.contains(_planDivisionFilterValue(plan))) {
        return false;
      }
      if (_picFilters.isNotEmpty &&
          !_picFilters.contains(_planPicFilterValue(plan))) {
        return false;
      }
      return true;
    }).toList();
  }

  bool get _hasActiveFilters =>
      _unitFilters.isNotEmpty ||
      _divisionFilters.isNotEmpty ||
      _picFilters.isNotEmpty;

  @override
  void initState() {
    super.initState();
    _repo = sl<JobPlanRepository>();
    _session = sl<SessionManager>();
    _date = widget.initialDate ?? DateTime.now();
    widget.refreshNotifier.addListener(_fetchPlans);
    _fetchPlans();
  }

  @override
  void dispose() {
    widget.refreshNotifier.removeListener(_fetchPlans);
    super.dispose();
  }

  Future<void> _fetchPlans() async {
    if (!mounted) return;
    setState(() => _isLoading = true);
    try {
      final plans = await loadJobPlanPages((page, limit) async {
        final result = await _repo.getApprovalQueue(
          taskDate: _dateStr,
          limit: limit,
          offset: (page - 1) * limit,
        );
        return result.fold((failure) => throw failure, (rows) => rows);
      });
      final lookups = await _loadApprovalLookups();
      if (!mounted) return;
      setState(() {
        _unitNamesById = lookups.units;
        _divisionNamesById = lookups.divisions;
        _employeeNamesById = lookups.employees;
        _planItems = plans.map(_hydrateApprovalPlan).toList();
        _selectedIds.removeWhere(
          (id) => !_planItems.any((plan) => plan.planId == id),
        );
        _isLoading = false;
      });
    } catch (failure) {
      if (!mounted) return;
      setState(() => _isLoading = false);
      AppNotification.showError(
        context,
        friendlyMessage(failure, fallback: 'Gagal memuat data'),
      );
    }
  }

  Future<_ApprovalLookupMaps> _loadApprovalLookups() async {
    try {
      final options = await _repo.getOptions();
      return _ApprovalLookupMaps(
        units: {
          for (final unit in options.units)
            if (unit.id.trim().isNotEmpty && unit.label.trim().isNotEmpty)
              unit.id.trim(): unit.label.trim(),
        },
        divisions: {
          for (final division in options.divisions)
            if (division.id.trim().isNotEmpty &&
                division.label.trim().isNotEmpty)
              division.id.trim(): division.label.trim(),
        },
        employees: {
          for (final employee in options.employees)
            if (employee.id.trim().isNotEmpty &&
                employee.label.trim().isNotEmpty)
              employee.id.trim(): employee.label.trim(),
        },
      );
    } catch (_) {
      return const _ApprovalLookupMaps();
    }
  }

  JobPlan _hydrateApprovalPlan(JobPlan plan) {
    final unitLookupId = _pickJobPlanText([plan.unitId, plan.carId]);
    final unitName = _pickJobPlanText([
      plan.unitName,
      _unitNamesById[unitLookupId],
    ]);
    final planDivisionName = _pickJobPlanText([plan.assignedDivision]);
    final divisionName = _isTechnicalDivisionLabel(planDivisionName)
        ? _pickJobPlanText([
            _divisionNamesById[_pickJobPlanText([plan.divisionId])],
            _sessionDivisionLabel(_session),
          ])
        : planDivisionName;
    final employeeName = _employeeNamesById[plan.resolvedEmployeeId.trim()];
    final assignedTo = _pickJobPlanText([
      employeeName,
      if (!_isEmployeeIdLabel(plan.assignedTo)) plan.assignedTo,
    ]);
    final unitId = _pickJobPlanText([plan.unitId, plan.carId]);
    final divisionId = _pickJobPlanText([plan.divisionId]);
    return plan.copyWith(
      unitName: unitName.isEmpty ? null : unitName,
      assignedDivision: divisionName.isEmpty ? null : divisionName,
      assignedTo: assignedTo.isEmpty ? null : assignedTo,
      employeeName: employeeName,
      unitId: unitId.isEmpty ? null : unitId,
      divisionId: divisionId.isEmpty ? null : divisionId,
    );
  }

  Future<void> _processBulkApproval() async {
    if (_selectedIds.isEmpty) return;
    setState(() => _isBulkApproving = true);
    var ok = 0;
    final failed = <String>[];
    final selectedPlans = _planItems
        .where((plan) => _selectedIds.contains(plan.planId))
        .toList();
    for (final plan in selectedPlans) {
      try {
        await _approveJobPlanForReview(
          repository: _repo,
          session: _session,
          plan: plan,
        );
        ok++;
      } catch (_) {
        failed.add(plan.planId);
      }
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          failed.isEmpty
              ? '$ok plan berhasil disetujui.'
              : '$ok plan disetujui, ${failed.length} gagal.',
        ),
        backgroundColor: failed.isEmpty ? Color(0xFF2E7D32) : Color(0xFFFFA000),
      ),
    );
    setState(() {
      _isBulkApproving = false;
      _selectedIds.clear();
    });
    widget.onRefresh();
  }

  String _planUnitLabel(JobPlan plan) =>
      _humanizeJobPlanLabel(plan.unitName, 'Unit belum tersedia');

  String _planDivisionLabel(JobPlan plan) =>
      _humanizeJobPlanLabel(plan.assignedDivision, 'Divisi belum tersedia');

  String _planPicLabel(JobPlan plan) => _jobPlanPersonLabel([
    plan.employeeName,
    plan.assignedTo,
    plan.assignedUserId,
  ], 'PIC belum tersedia');

  String _planUnitFilterValue(JobPlan plan) =>
      _planUnitLabel(plan).toUpperCase();

  String _planDivisionFilterValue(JobPlan plan) =>
      _planDivisionLabel(plan).toUpperCase();

  String _planPicFilterValue(JobPlan plan) => _planPicLabel(plan).toUpperCase();

  List<_ApprovalFilterOption> _filterOptions({
    required String Function(JobPlan) valueOf,
    required String Function(JobPlan) labelOf,
  }) {
    final byValue = <String, _ApprovalFilterOption>{};
    for (final plan in _planItems) {
      final value = valueOf(plan);
      final label = labelOf(plan);
      if (value.trim().isEmpty || label.trim().isEmpty) continue;
      final existing = byValue[value];
      byValue[value] = _ApprovalFilterOption(
        value: value,
        label: label,
        count: (existing?.count ?? 0) + 1,
      );
    }
    final items = byValue.values.toList()
      ..sort((a, b) => a.label.compareTo(b.label));
    return items;
  }

  Future<void> _openFilterSheet({
    required String title,
    required Set<String> selectedValues,
    required List<_ApprovalFilterOption> options,
    required ValueChanged<Set<String>> onApply,
  }) async {
    final draft = Set<String>.from(selectedValues);
    var query = '';
    final result = await showModalBottomSheet<Set<String>>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.surfaceCard,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setSheetState) {
            final filtered = options
                .where((item) => item.label.toLowerCase().contains(query))
                .toList();
            return AnimatedPadding(
              duration: const Duration(milliseconds: 180),
              curve: Curves.easeOut,
              padding: EdgeInsets.only(
                bottom: MediaQuery.of(ctx).viewInsets.bottom,
              ),
              child: SafeArea(
                child: FractionallySizedBox(
                  heightFactor: 0.78,
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(18, 16, 18, 18),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                title,
                                style: TextStyle(
                                  color: AppColors.textPrimary,
                                  fontSize: 18,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ),
                            IconButton(
                              onPressed: () => Navigator.pop(ctx),
                              icon: Icon(
                                Icons.close_rounded,
                                color: AppColors.textMuted,
                              ),
                            ),
                          ],
                        ),
                        SizedBox(height: 10),
                        TextField(
                          onChanged: (value) {
                            setSheetState(() {
                              query = value.trim().toLowerCase();
                            });
                          },
                          style: TextStyle(color: AppColors.textPrimary),
                          decoration: InputDecoration(
                            hintText: 'Cari ${title.toLowerCase()}',
                            hintStyle: TextStyle(color: AppColors.textMuted),
                            prefixIcon: Icon(
                              Icons.search_rounded,
                              color: AppColors.textMuted,
                            ),
                            filled: true,
                            fillColor: AppColors.surfaceInput,
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(12),
                              borderSide: BorderSide(color: AppColors.border),
                            ),
                            enabledBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(12),
                              borderSide: BorderSide(color: AppColors.border),
                            ),
                            focusedBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(12),
                              borderSide: BorderSide(color: AppColors.gold),
                            ),
                          ),
                        ),
                        SizedBox(height: 10),
                        Expanded(
                          child: filtered.isEmpty
                              ? Center(
                                  child: Text(
                                    'Tidak ada pilihan.',
                                    style: TextStyle(
                                      color: AppColors.textMuted,
                                    ),
                                  ),
                                )
                              : ListView.builder(
                                  itemCount: filtered.length,
                                  itemBuilder: (_, index) {
                                    final item = filtered[index];
                                    final checked = draft.contains(item.value);
                                    return CheckboxListTile(
                                      value: checked,
                                      activeColor: AppColors.gold,
                                      checkColor: AppColors.background,
                                      contentPadding: EdgeInsets.zero,
                                      title: Text(
                                        item.label,
                                        style: TextStyle(
                                          color: AppColors.textPrimary,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                      subtitle: Text(
                                        '${item.count} rencana',
                                        style: TextStyle(
                                          color: AppColors.textMuted,
                                        ),
                                      ),
                                      onChanged: (value) {
                                        setSheetState(() {
                                          if (value == true) {
                                            draft.add(item.value);
                                          } else {
                                            draft.remove(item.value);
                                          }
                                        });
                                      },
                                    );
                                  },
                                ),
                        ),
                        SizedBox(height: 12),
                        Row(
                          children: [
                            Expanded(
                              child: OutlinedButton(
                                onPressed: () => Navigator.pop(ctx, <String>{}),
                                child: Text('Reset'),
                              ),
                            ),
                            SizedBox(width: 12),
                            Expanded(
                              child: FilledButton(
                                onPressed: () => Navigator.pop(ctx, draft),
                                style: FilledButton.styleFrom(
                                  backgroundColor: AppColors.gold,
                                  foregroundColor: AppColors.background,
                                ),
                                child: Text('Terapkan'),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            );
          },
        );
      },
    );
    if (result == null || !mounted) return;
    setState(() {
      onApply(result);
      _selectedIds.removeWhere(
        (id) => !_filteredPlans.any((plan) => plan.planId == id),
      );
    });
  }

  void _clearFilters() {
    setState(() {
      _unitFilters.clear();
      _divisionFilters.clear();
      _picFilters.clear();
      _selectedIds.removeWhere(
        (id) => !_filteredPlans.any((plan) => plan.planId == id),
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Container(
          color: AppColors.surfaceCard,
          child: Column(
            children: [
              Padding(
                padding: EdgeInsets.fromLTRB(16, 8, 16, 4),
                child: DateFilterBar(
                  selectedDate: _date,
                  onDateChanged: (date) {
                    setState(() {
                      _date = date;
                      _planItems = [];
                      _unitFilters.clear();
                      _divisionFilters.clear();
                      _picFilters.clear();
                      _selectedIds.clear();
                    });
                    _fetchPlans();
                  },
                ),
              ),
              Padding(
                padding: EdgeInsets.fromLTRB(16, 4, 16, 10),
                child: _ApprovalFilterBar(
                  unitCount: _unitFilters.length,
                  divisionCount: _divisionFilters.length,
                  picCount: _picFilters.length,
                  hasActiveFilters: _hasActiveFilters,
                  onUnitTap: () => _openFilterSheet(
                    title: 'Unit',
                    selectedValues: _unitFilters,
                    options: _filterOptions(
                      valueOf: _planUnitFilterValue,
                      labelOf: _planUnitLabel,
                    ),
                    onApply: (values) {
                      _unitFilters
                        ..clear()
                        ..addAll(values);
                    },
                  ),
                  onDivisionTap: () => _openFilterSheet(
                    title: 'Divisi',
                    selectedValues: _divisionFilters,
                    options: _filterOptions(
                      valueOf: _planDivisionFilterValue,
                      labelOf: _planDivisionLabel,
                    ),
                    onApply: (values) {
                      _divisionFilters
                        ..clear()
                        ..addAll(values);
                    },
                  ),
                  onPicTap: () => _openFilterSheet(
                    title: 'PIC',
                    selectedValues: _picFilters,
                    options: _filterOptions(
                      valueOf: _planPicFilterValue,
                      labelOf: _planPicLabel,
                    ),
                    onApply: (values) {
                      _picFilters
                        ..clear()
                        ..addAll(values);
                    },
                  ),
                  onReset: _clearFilters,
                ),
              ),
              Divider(height: 1, color: AppColors.border),
            ],
          ),
        ),
        Expanded(
          child: _isLoading
              ? Center(child: CircularProgressIndicator(color: AppColors.gold))
              : _buildPlanList(),
        ),
        if (_selectedIds.isNotEmpty)
          _BulkApproveBar(
            selectedCount: _selectedIds.length,
            isLoading: _isBulkApproving,
            onApprove: _processBulkApproval,
          ),
      ],
    );
  }

  Widget _buildPlanList() {
    final plans = _filteredPlans;
    if (_planItems.isEmpty) {
      return _emptyList('Belum ada rencana yang perlu disetujui.');
    }
    if (plans.isEmpty) {
      return _emptyList('Tidak ada rencana yang cocok dengan filter.');
    }
    final reviewable = plans
        .where((plan) => _canReviewApprovalStatus(_session, plan))
        .toList();
    final allSelected =
        reviewable.isNotEmpty &&
        reviewable.every((plan) => _selectedIds.contains(plan.planId));
    final groups = groupJobPlansByDivision(plans);
    return Column(
      children: [
        if (reviewable.isNotEmpty)
          Padding(
            padding: EdgeInsets.fromLTRB(16, 8, 16, 4),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  _hasActiveFilters
                      ? '${plans.length} dari ${_planItems.length} rencana'
                      : '${plans.length} rencana',
                  style: TextStyle(fontSize: 12, color: AppColors.textMuted),
                ),
                TextButton(
                  onPressed: () => setState(() {
                    if (allSelected) {
                      _selectedIds.clear();
                    } else {
                      _selectedIds.addAll(
                        reviewable.map((plan) => plan.planId),
                      );
                    }
                  }),
                  child: Text(
                    allSelected ? 'Batal Semua' : 'Pilih Semua',
                    style: TextStyle(color: AppColors.gold, fontSize: 12),
                  ),
                ),
              ],
            ),
          ),
        Expanded(
          child: RefreshIndicator(
            onRefresh: _fetchPlans,
            child: ListView.builder(
              padding: EdgeInsets.fromLTRB(16, 4, 16, 80),
              itemCount: groups.length,
              itemBuilder: (_, index) {
                final group = groups[index];
                return JobPlanDivisionSection(
                  key: ValueKey('approval-division-${group.id}'),
                  group: group,
                  initiallyExpanded: groups.length == 1,
                  itemBuilder: (plan) => _ApprovalPlanCard(
                    key: ValueKey('appr_${plan.planId}'),
                    plan: plan,
                    isSelected: _selectedIds.contains(plan.planId),
                    onTap: () async {
                      await widget.onPlanTap(plan);
                      _fetchPlans();
                    },
                    onSelectionChanged: _canReviewApprovalStatus(_session, plan)
                        ? (selected) => setState(() {
                            if (selected == true) {
                              _selectedIds.add(plan.planId);
                            } else {
                              _selectedIds.remove(plan.planId);
                            }
                          })
                        : null,
                  ),
                );
              },
            ),
          ),
        ),
      ],
    );
  }

  Widget _emptyList(String text) {
    return RefreshIndicator(
      onRefresh: _fetchPlans,
      child: ListView(
        children: [
          SizedBox(height: 100),
          Center(child: Text(text)),
        ],
      ),
    );
  }
}

class _ApprovalLookupMaps {
  const _ApprovalLookupMaps({
    this.units = const {},
    this.divisions = const {},
    this.employees = const {},
  });

  final Map<String, String> units;
  final Map<String, String> divisions;
  final Map<String, String> employees;
}

class _ApprovalFilterOption {
  const _ApprovalFilterOption({
    required this.value,
    required this.label,
    required this.count,
  });

  final String value;
  final String label;
  final int count;
}

class _ApprovalFilterBar extends StatelessWidget {
  const _ApprovalFilterBar({
    required this.unitCount,
    required this.divisionCount,
    required this.picCount,
    required this.hasActiveFilters,
    required this.onUnitTap,
    required this.onDivisionTap,
    required this.onPicTap,
    required this.onReset,
  });

  final int unitCount;
  final int divisionCount;
  final int picCount;
  final bool hasActiveFilters;
  final VoidCallback onUnitTap;
  final VoidCallback onDivisionTap;
  final VoidCallback onPicTap;
  final VoidCallback onReset;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        _ApprovalFilterChipButton(
          label: 'Unit',
          count: unitCount,
          icon: Icons.directions_car_rounded,
          onTap: onUnitTap,
        ),
        _ApprovalFilterChipButton(
          label: 'Divisi',
          count: divisionCount,
          icon: Icons.apartment_rounded,
          onTap: onDivisionTap,
        ),
        _ApprovalFilterChipButton(
          label: 'PIC',
          count: picCount,
          icon: Icons.person_outline_rounded,
          onTap: onPicTap,
        ),
        if (hasActiveFilters) _ApprovalFilterResetButton(onTap: onReset),
      ],
    );
  }
}

class _ApprovalFilterChipButton extends StatelessWidget {
  const _ApprovalFilterChipButton({
    required this.label,
    required this.count,
    required this.icon,
    required this.onTap,
  });

  final String label;
  final int count;
  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final active = count > 0;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        height: 44,
        padding: EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          color: active
              ? AppColors.gold.withValues(alpha: 0.16)
              : AppColors.surfaceInput,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: active ? AppColors.gold : AppColors.border),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              size: 16,
              color: active ? AppColors.gold : AppColors.textMuted,
            ),
            SizedBox(width: 6),
            Text(
              active ? '$label ($count)' : label,
              style: TextStyle(
                color: active ? AppColors.gold : AppColors.textSecondary,
                fontSize: 12,
                fontWeight: FontWeight.w800,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ApprovalFilterResetButton extends StatelessWidget {
  const _ApprovalFilterResetButton({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        height: 44,
        padding: EdgeInsets.symmetric(horizontal: 12),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: AppColors.surfaceInput,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: AppColors.border),
        ),
        child: Text(
          'Reset',
          style: TextStyle(
            color: AppColors.textMuted,
            fontSize: 12,
            fontWeight: FontWeight.w800,
          ),
        ),
      ),
    );
  }
}

class _BulkApproveBar extends StatelessWidget {
  const _BulkApproveBar({
    required this.selectedCount,
    required this.isLoading,
    required this.onApprove,
  });

  final int selectedCount;
  final bool isLoading;
  final VoidCallback onApprove;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: EdgeInsets.fromLTRB(16, 12, 16, 16),
      decoration: BoxDecoration(
        color: AppColors.surfaceCard,
        border: Border(top: BorderSide(color: AppColors.border)),
      ),
      child: SafeArea(
        top: false,
        child: SizedBox(
          width: double.infinity,
          height: 48,
          child: FilledButton.icon(
            onPressed: isLoading ? null : onApprove,
            style: FilledButton.styleFrom(
              backgroundColor: AppColors.gold,
              foregroundColor: AppColors.background,
            ),
            icon: isLoading
                ? SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(
                      color: AppColors.background,
                      strokeWidth: 2,
                    ),
                  )
                : Icon(Icons.check_circle_rounded),
            label: Text(
              isLoading ? 'Menyetujui...' : 'Setujui $selectedCount Rencana',
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
          ),
        ),
      ),
    );
  }
}

class _ApprovalPlanCard extends StatelessWidget {
  const _ApprovalPlanCard({
    super.key,
    required this.plan,
    required this.onTap,
    required this.isSelected,
    required this.onSelectionChanged,
  });

  final JobPlan plan;
  final VoidCallback onTap;
  final bool isSelected;
  final ValueChanged<bool?>? onSelectionChanged;

  @override
  Widget build(BuildContext context) {
    final canSelect = onSelectionChanged != null;
    final unit = _humanizeJobPlanLabel(plan.unitName, 'Unit belum tersedia');
    final division = _humanizeJobPlanLabel(
      plan.assignedDivision,
      'Divisi belum tersedia',
    );
    final panel =
        _pickNullableJobPlanText([_humanizeJobPlanLabel(plan.panelName, '')]) ??
        'Panel / part belum tersedia';
    final jobdesc = _pickJobPlanText([
      plan.description,
    ], 'Jobdesc belum tersedia');
    final pic = _jobPlanPersonLabel([
      plan.employeeName,
      plan.assignedTo,
      plan.assignedUserId,
    ], 'PIC belum tersedia');
    final start = _pickJobPlanText([plan.startTime], '');
    final finish = _pickJobPlanText([plan.finishTime], '');
    final schedule = start.isNotEmpty && finish.isNotEmpty
        ? '$start - $finish'
        : '';
    final duration =
        plan.targetHoursAlias ??
        (plan.targetHours > 0 ? _formatHours(plan.targetHours) : '');
    final timeText = [
      if (schedule.isNotEmpty) schedule,
      if (duration.isNotEmpty) duration,
    ].join('  |  ');
    return Container(
      margin: EdgeInsets.only(bottom: 12),
      decoration: BoxDecoration(
        color: AppColors.surfaceCard,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: isSelected ? AppColors.gold : AppColors.borderSubtle,
        ),
      ),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: EdgeInsets.fromLTRB(12, 12, 12, 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (canSelect)
                    Padding(
                      padding: EdgeInsets.only(right: 8),
                      child: SizedBox(
                        width: 44,
                        height: 44,
                        child: Checkbox(
                          value: isSelected,
                          activeColor: AppColors.gold,
                          onChanged: onSelectionChanged,
                        ),
                      ),
                    ),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          unit,
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w800,
                            color: AppColors.textPrimary,
                          ),
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                        ),
                        SizedBox(height: 4),
                        Text(
                          division,
                          style: TextStyle(
                            fontSize: 12,
                            color: AppColors.gold,
                            fontWeight: FontWeight.w800,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                  SizedBox(width: 8),
                  _StatusChip(status: plan.status),
                ],
              ),
              SizedBox(height: 12),
              _ApprovalCardLine(
                icon: Icons.person_outline_rounded,
                text: pic,
                highlight: true,
              ),
              _ApprovalCardLine(icon: Icons.view_in_ar_rounded, text: panel),
              _ApprovalCardLine(
                icon: Icons.work_outline_rounded,
                text: jobdesc,
                highlight: true,
              ),
              if (timeText.isNotEmpty)
                _ApprovalCardLine(icon: Icons.schedule_rounded, text: timeText),
            ],
          ),
        ),
      ),
    );
  }
}

class _ApprovalCardLine extends StatelessWidget {
  const _ApprovalCardLine({
    required this.icon,
    required this.text,
    this.highlight = false,
  });

  final IconData icon;
  final String text;
  final bool highlight;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(top: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 14, color: AppColors.textMuted),
          SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              style: TextStyle(
                fontSize: 12,
                color: highlight
                    ? AppColors.textPrimary
                    : AppColors.textSecondary,
                fontWeight: highlight ? FontWeight.w800 : FontWeight.w600,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }
}

class _StatusChip extends StatelessWidget {
  const _StatusChip({required this.status});
  final String status;

  @override
  Widget build(BuildContext context) {
    final color = _resolveColor(status);
    final label = _resolveLabel(status);
    return Container(
      padding: EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: color.withValues(alpha: 0.3)),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 9,
          fontWeight: FontWeight.bold,
          color: color,
        ),
      ),
    );
  }

  Color _resolveColor(String s) {
    return switch (s.toUpperCase()) {
      'PENDING_ADV' => AppColors.gold,
      'PENDING_KP' => Colors.indigo,
      'PENDING_MP' => Colors.blue,
      'PENDING_PM' => Colors.blue,
      'PLAN' || 'APPROVED' => AppColors.statusDone,
      'ONPROGRESS' || 'ON_PROGRESS' => AppColors.gold,
      'PENDING' => Colors.orange,
      'READY_QC' => Colors.teal,
      'DONE' => AppColors.statusDone,
      'REJECTED' => AppColors.statusLocked,
      _ => AppColors.textMuted,
    };
  }

  String _resolveLabel(String s) {
    return switch (s.toUpperCase()) {
      'PENDING_ADV' => 'QA',
      'PENDING_KP' => 'KP',
      'PENDING_MP' => 'MP',
      'PENDING_PM' => 'PM',
      'PLAN' || 'APPROVED' => 'ACC',
      'ONPROGRESS' || 'ON_PROGRESS' => 'PROSES',
      'PENDING' => 'HOLD',
      'READY_QC' => 'QC',
      'DONE' => 'DONE',
      'REJECTED' => 'REJ',
      _ => s,
    };
  }
}

class _ApprovalMetaChip extends StatelessWidget {
  const _ApprovalMetaChip({required this.icon, required this.label});
  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: AppColors.background,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppColors.border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: AppColors.gold),
          SizedBox(width: 6),
          Text(
            label,
            style: TextStyle(
              fontSize: 10,
              fontWeight: FontWeight.w800,
              color: AppColors.textPrimary,
              letterSpacing: 0.5,
            ),
          ),
        ],
      ),
    );
  }
}

class _ApprovalDetailSectionTitle extends StatelessWidget {
  const _ApprovalDetailSectionTitle(this.label);

  final String label;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(bottom: 10),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w800,
          color: AppColors.gold,
        ),
      ),
    );
  }
}

class _ApprovalDetailField extends StatelessWidget {
  const _ApprovalDetailField({required this.label, required this.value});
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(bottom: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: TextStyle(fontSize: 11, color: AppColors.textMuted),
          ),
          SizedBox(height: 4),
          Text(
            value,
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w600,
              color: AppColors.textPrimary,
            ),
          ),
        ],
      ),
    );
  }
}

class _BrowseTab extends StatefulWidget {
  const _BrowseTab({
    required this.initialDate,
    required this.onParamsChanged,
    required this.refreshNotifier,
    required this.onRefresh,
    required this.onDraftSubmitted,
  });
  final DateTime initialDate;
  final void Function(DateTime, String?, String?) onParamsChanged;
  final ValueNotifier<int> refreshNotifier;
  final VoidCallback onRefresh;
  final VoidCallback onDraftSubmitted;

  @override
  State<_BrowseTab> createState() => _BrowseTabState();
}

class _BrowseTabState extends State<_BrowseTab> {
  late final JobPlanRepository _repository;
  late final SessionManager _session;

  bool _isLoading = true;
  bool _isSubmittingDrafts = false;
  List<JobPlan> _plans = [];
  DateTime _selectedDate = DateTime.now();
  final Set<String> _selectedDraftIds = {};

  List<_PlanPicGroup> _groupDraftsByPic(List<JobPlan> plans) {
    final grouped = <String, List<JobPlan>>{};
    for (final plan in plans) {
      final pic = plan.assignedTo.trim().isNotEmpty
          ? plan.assignedTo.trim()
          : 'Tanpa PIC';
      grouped.putIfAbsent(pic, () => <JobPlan>[]).add(plan);
    }
    return grouped.entries
        .map((entry) => _PlanPicGroup(picName: entry.key, plans: entry.value))
        .toList();
  }

  @override
  void initState() {
    super.initState();
    _repository = sl<JobPlanRepository>();
    _session = sl<SessionManager>();
    _selectedDate = widget.initialDate;
    widget.refreshNotifier.addListener(_fetch);
    _fetch();
  }

  @override
  void dispose() {
    widget.refreshNotifier.removeListener(_fetch);
    super.dispose();
  }

  Future<void> _fetch() async {
    setState(() => _isLoading = true);
    final dateStr =
        '${_selectedDate.year}-${_selectedDate.month.toString().padLeft(2, '0')}-${_selectedDate.day.toString().padLeft(2, '0')}';

    List<JobPlan> fetchedPlans = [];

    // 2. Fetch Drafts from Redis
    try {
      final uid = _session.employeeId ?? '';
      final existingDraft = await _repository.getDraft(userId: uid);
      if (existingDraft != null && existingDraft.containsKey('items')) {
        final items = existingDraft['items'] as List<dynamic>;
        for (int i = 0; i < items.length; i++) {
          final map = items[i] as Map<String, dynamic>;
          // Filter draft by taskDate
          if (map['taskDate'] == dateStr) {
            fetchedPlans.add(
              JobPlan(
                planId: map['draftItemId']?.toString() ?? 'idx_$i',
                coreId: map['coreId']?.toString() ?? '',
                carId: map['carId']?.toString() ?? '',
                sourceType: map['sourceType']?.toString() ?? '',
                sourceRefId: '',
                unitName: map['unitName']?.toString() ?? '',
                panelName: map['panelName']?.toString() ?? '',
                assignedDivision:
                    map['divisionName']?.toString() ??
                    map['assignedDivision']?.toString() ??
                    map['divisionId']?.toString() ??
                    '',
                assignedUserId: map['assignedUserId']?.toString() ?? '',
                assignedTo:
                    map['assignedUserName']?.toString() ??
                    map['assignedTo']?.toString() ??
                    '',
                description: map['jobDescription']?.toString() ?? '',
                targetHours: (map['targetHours'] as num?)?.toDouble() ?? 0.0,
                workDate: map['taskDate']?.toString() ?? '',
                startTime: map['startTime']?.toString() ?? '',
                finishTime: map['finishTime']?.toString() ?? '',
                isOvertime: map['isOvertime'] == true,
                deadline: '',
                status: 'DRAFT',
                note: map['note']?.toString() ?? '',
                remainingHoursAlias: map['remainingHours'] != null
                    ? _formatHoursClock(
                        (map['remainingHours'] as num?)?.toDouble() ?? 0.0,
                        zeroAsClock: true,
                      )
                    : null,
                progress: 0,
                totalActualHours: 0.0,
              ),
            );
          }
        }
      }
    } catch (e) {
      // Ignore draft fetch errors
    }

    if (mounted) {
      setState(() {
        _plans = fetchedPlans;
        _isLoading = false;
      });
    }
  }

  Future<void> _deleteDraftItem(JobPlan plan) async {
    setState(() {
      _plans.removeWhere((p) => p.planId == plan.planId);
      _isLoading = true;
    });
    try {
      final uid = _session.employeeId ?? '';
      final existingDraft = await _repository.getDraft(userId: uid);
      if (existingDraft != null && existingDraft.containsKey('items')) {
        final originalItems = existingDraft['items'] as List<dynamic>;
        String rejectedPlanId = '';
        String rejectedReadSource = '';
        int rejectedPlanVersion = 1;
        final items = originalItems
            .asMap()
            .entries
            .where((entry) {
              final item = entry.value as Map<String, dynamic>;
              final draftId =
                  item['draftItemId']?.toString() ?? 'idx_${entry.key}';
              final isDeletedDraft = draftId == plan.planId;
              if (isDeletedDraft) {
                rejectedPlanId = item['rejectedPlanId']?.toString() ?? '';
                rejectedReadSource =
                    item['rejectedReadSource']?.toString() ?? '';
                rejectedPlanVersion =
                    int.tryParse(
                      '${item['rejectedPlanVersion'] ?? item['version'] ?? ''}',
                    ) ??
                    1;
              }
              return !isDeletedDraft;
            })
            .map((e) => e.value as Map<String, dynamic>)
            .toList();

        if (items.length < originalItems.length) {
          if (rejectedPlanId.isNotEmpty) {
            if (rejectedReadSource.toUpperCase().startsWith('V2')) {
              await _repository.mutateApproval(
                planId: rejectedPlanId,
                action: 'cancel',
                metadata: CommandMetadata(
                  commandId:
                      'mobile-delete-rejected-$rejectedPlanId-${DateTime.now().millisecondsSinceEpoch}',
                  expectedVersion: rejectedPlanVersion <= 0
                      ? 1
                      : rejectedPlanVersion,
                ),
                rejectReason: 'Dihapus oleh pengaju',
              );
            } else {
              await _repository.deleteRejectedPlan(
                planId: rejectedPlanId,
                userId: uid,
              );
            }
          }
          if (items.isEmpty) {
            await _repository.deleteDraft(userId: uid);
          } else {
            await _repository.saveDraft(
              userId: uid,
              items: items,
              sourceType:
                  existingDraft['sourceType']?.toString() ?? 'ADDITIONAL',
              replaceItems: true,
              note: existingDraft['note']?.toString(),
            );
          }
          if (mounted) {
            AppNotification.showSuccess(context, 'Draf berhasil dihapus.');
            widget.onRefresh();
          }
        } else {
          // No item matched the plan.planId
          if (mounted) {
            setState(() => _isLoading = false);
            _fetch(); // Re-fetch to sync UI
          }
        }
      } else {
        if (mounted) {
          setState(() => _isLoading = false);
          _fetch();
        }
      }
    } catch (e) {
      if (mounted) {
        AppNotification.showError(
          context,
          friendlyMessage(e, fallback: 'Gagal menghapus draf'),
        );
        _fetch(); // Re-fetch on error
      }
    } finally {
      if (mounted) {
        setState(() => _isLoading = false);
      }
    }
  }

  Future<void> _editDraftItem(JobPlan plan) async {
    final uid = _session.employeeId ?? '';
    final existingDraft = await _repository.getDraft(userId: uid);
    final items = (existingDraft?['items'] as List<dynamic>? ?? <dynamic>[])
        .whereType<Map<String, dynamic>>()
        .toList();
    final index = items.indexWhere(
      (t) => t['draftItemId']?.toString() == plan.planId,
    );
    if (index < 0) {
      if (mounted) {
        AppNotification.showWarning(context, 'Draft tidak ditemukan.');
      }
      return;
    }

    if (!mounted) return;
    final item = Map<String, dynamic>.from(items[index]);
    final sourceType = (item['sourceType'] ?? plan.sourceType ?? '')
        .toString()
        .toUpperCase();
    final date =
        DateTime.tryParse('${item['taskDate'] ?? plan.workDate ?? ''}') ??
        _selectedDate;
    final bool? res;
    if (sourceType == 'COUNTDOWN') {
      res = await Navigator.of(context).push<bool>(
        MaterialPageRoute(
          builder: (_) => _CountdownPlanFormPage(
            initialDate: date,
            initialDraft: item,
            editIndex: index,
          ),
        ),
      );
    } else {
      res = await Navigator.of(context).push<bool>(
        MaterialPageRoute(
          builder: (_) => _AdditionalPlanFormPage(
            initialDate: date,
            initialDraft: item,
            editIndex: index,
          ),
        ),
      );
    }
    if (res == true) _fetch();
  }

  Future<void> _submitDrafts() async {
    if (_selectedDraftIds.isEmpty) {
      if (mounted) {
        AppNotification.showWarning(
          context,
          'Pilih minimal satu draf untuk dikirim.',
        );
      }
      return;
    }
    setState(() => _isSubmittingDrafts = true);
    try {
      final uid = _session.employeeId ?? '';
      final existingDraft = await _repository.getDraft(userId: uid);
      if (existingDraft != null && existingDraft.containsKey('items')) {
        final itemsList = existingDraft['items'] as List<dynamic>;
        final allItems = normalizeSequentialDraftItems(
          itemsList.map((e) => e as Map<String, dynamic>).toList(),
        );

        final itemsToSubmit = allItems
            .asMap()
            .entries
            .where((entry) {
              final id =
                  entry.value['draftItemId']?.toString() ?? 'idx_${entry.key}';
              return _selectedDraftIds.contains(id);
            })
            .map((e) => e.value)
            .toList();

        final remainingItems = allItems
            .asMap()
            .entries
            .where((entry) {
              final id =
                  entry.value['draftItemId']?.toString() ?? 'idx_${entry.key}';
              return !_selectedDraftIds.contains(id);
            })
            .map((e) => e.value)
            .toList();

        await _repository.submitDraft(
          userId: uid,
          items: itemsToSubmit,
          sourceType: existingDraft['sourceType']?.toString() ?? 'ADDITIONAL',
        );

        // Remove submitted drafts from Redis
        if (remainingItems.isEmpty) {
          await _repository.deleteDraft(userId: uid);
        } else {
          await _repository.saveDraft(
            userId: uid,
            items: remainingItems,
            sourceType: existingDraft['sourceType']?.toString() ?? 'ADDITIONAL',
            replaceItems: true,
          );
        }

        _selectedDraftIds.clear();

        if (mounted) {
          AppNotification.showSuccess(
            context,
            'Draft berhasil dikirim ke antrean.',
          );
          widget.onDraftSubmitted();
        }
      } else {
        if (mounted) {
          AppNotification.showWarning(
            context,
            'Tidak ada draft untuk dikirim.',
          );
        }
      }
    } catch (e) {
      if (mounted) {
        AppNotification.showError(
          context,
          friendlyMessage(e, fallback: 'Gagal mengirim draft'),
        );
        await _fetch();
        if (mounted) {
          setState(
            () => _selectedDraftIds.removeWhere(
              (id) => !_plans.any((plan) => plan.planId == id),
            ),
          );
        }
      }
    } finally {
      if (mounted) setState(() => _isSubmittingDrafts = false);
    }
  }

  /// Shows a detail bottom-sheet for a DRAFT plan item.
  Future<void> _showDraftDetail(JobPlan plan) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.surfaceCard,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: EdgeInsets.fromLTRB(20, 20, 20, 24),
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Detail Draft Rencana',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                          color: AppColors.textPrimary,
                        ),
                      ),
                    ),
                    IconButton(
                      icon: Icon(Icons.close, color: AppColors.textSecondary),
                      onPressed: () => Navigator.pop(ctx),
                    ),
                  ],
                ),
                Divider(color: AppColors.borderSubtle),
                SizedBox(height: 8),
                _DetailSectionTitle('Pekerjaan'),
                _DetailRow(
                  label: 'Jobdesc',
                  value: plan.description.isNotEmpty ? plan.description : '-',
                ),
                if (plan.note.isNotEmpty)
                  _DetailRow(label: 'Instruksi', value: plan.note),
                _DetailRow(
                  label: 'Divisi',
                  value: plan.assignedDivision.isNotEmpty
                      ? plan.assignedDivision
                      : '-',
                ),
                Divider(color: AppColors.borderSubtle),
                SizedBox(height: 4),
                _DetailSectionTitle('Jadwal'),
                _DetailRow(label: 'Tanggal Kerja', value: plan.workDate),
                _DetailRow(
                  label: 'Jam Kerja',
                  value: '${plan.startTime} - ${plan.finishTime}',
                ),
                _DetailRow(
                  label: 'Target Harian',
                  value:
                      plan.targetHoursAlias ?? _formatHours(plan.targetHours),
                ),
                _DetailRow(
                  label: 'Lembur',
                  value: plan.isOvertime ? 'Ya' : 'Tidak',
                ),
                Divider(color: AppColors.borderSubtle),
                SizedBox(height: 4),
                _DetailSectionTitle('Unit & Pelaksana'),
                _DetailRow(
                  label: 'Unit',
                  value: plan.unitName.isNotEmpty ? plan.unitName : '-',
                ),
                _DetailRow(
                  label: 'Panel',
                  value: plan.panelName.isNotEmpty ? plan.panelName : '-',
                ),
                _DetailRow(
                  label: 'Pelaksana',
                  value: plan.assignedTo.isNotEmpty ? plan.assignedTo : '-',
                ),
                SizedBox(height: 20),
                Row(
                  children: [
                    Expanded(
                      child: FilledButton.icon(
                        icon: Icon(Icons.edit_outlined, size: 16),
                        label: Text('Edit'),
                        onPressed: () {
                          Navigator.pop(ctx);
                          _editDraftItem(plan);
                        },
                        style: FilledButton.styleFrom(
                          backgroundColor: AppColors.gold,
                          padding: EdgeInsets.symmetric(vertical: 12),
                        ),
                      ),
                    ),
                    SizedBox(width: 12),
                    Expanded(
                      child: FilledButton.icon(
                        icon: Icon(Icons.delete_outline, size: 16),
                        label: Text('Hapus'),
                        onPressed: () {
                          Navigator.pop(ctx);
                          _deleteDraftItem(plan);
                        },
                        style: FilledButton.styleFrom(
                          backgroundColor: AppColors.statusLocked,
                          padding: EdgeInsets.symmetric(vertical: 12),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final draftPlans = _plans.where((p) => p.status == 'DRAFT').toList();
    final draftGroups = _groupDraftsByPic(draftPlans);
    final hasDrafts = draftPlans.isNotEmpty;
    final allDraftsSelected =
        draftPlans.isNotEmpty &&
        draftPlans.every((p) => _selectedDraftIds.contains(p.planId));
    return Column(
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(16, 12, 16, 8),
          child: DateFilterBar(
            selectedDate: _selectedDate,
            onDateChanged: (dt) {
              setState(() => _selectedDate = dt);
              widget.onParamsChanged(_selectedDate, null, null);
              _fetch();
            },
          ),
        ),
        if (draftPlans.isNotEmpty)
          Padding(
            padding: EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  '${draftPlans.length} draft',
                  style: TextStyle(fontSize: 12, color: AppColors.textMuted),
                ),
                TextButton(
                  onPressed: () => setState(() {
                    if (allDraftsSelected) {
                      _selectedDraftIds.clear();
                    } else {
                      _selectedDraftIds.addAll(draftPlans.map((p) => p.planId));
                    }
                  }),
                  child: Text(
                    allDraftsSelected ? 'Batal Semua' : 'Pilih Semua',
                    style: TextStyle(color: AppColors.gold, fontSize: 12),
                  ),
                ),
              ],
            ),
          ),
        Expanded(
          child: _isLoading
              ? Center(child: CircularProgressIndicator(color: AppColors.gold))
              : _plans.isEmpty
              ? Center(child: Text('Tidak ada rencana kerja.'))
              : ListView(
                  padding: EdgeInsets.all(16),
                  children: [
                    for (final group in draftGroups)
                      _DraftPicGroupCard(
                        key: ValueKey('draft_group_${group.picName}'),
                        picName: group.picName,
                        plans: group.plans,
                        selectedDraftIds: _selectedDraftIds,
                        onTap: _showDraftDetail,
                        onEdit: _editDraftItem,
                        onDelete: _deleteDraftItem,
                        onSelectionChanged: (plan, selected) => setState(
                          () => selected
                              ? _selectedDraftIds.add(plan.planId)
                              : _selectedDraftIds.remove(plan.planId),
                        ),
                      ),
                  ],
                ),
        ),
        if (hasDrafts)
          Container(
            padding: EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: AppColors.surfaceCard,
              border: Border(top: BorderSide(color: AppColors.border)),
            ),
            child: SafeArea(
              child: SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: _isSubmittingDrafts ? null : _submitDrafts,
                  style: FilledButton.styleFrom(
                    backgroundColor: AppColors.gold,
                  ),
                  child: Text(
                    _isSubmittingDrafts
                        ? 'MENGIRIM...'
                        : 'KIRIM ${_selectedDraftIds.length} DRAFT',
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      color: AppColors.background,
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _PlanPicGroup {
  const _PlanPicGroup({required this.picName, required this.plans});

  final String picName;
  final List<JobPlan> plans;
}

class _DraftPicGroupCard extends StatelessWidget {
  const _DraftPicGroupCard({
    super.key,
    required this.picName,
    required this.plans,
    required this.selectedDraftIds,
    required this.onSelectionChanged,
    required this.onTap,
    required this.onEdit,
    required this.onDelete,
  });

  final String picName;
  final List<JobPlan> plans;
  final Set<String> selectedDraftIds;
  final void Function(JobPlan plan, bool selected) onSelectionChanged;
  final ValueChanged<JobPlan> onTap;
  final ValueChanged<JobPlan> onEdit;
  final ValueChanged<JobPlan> onDelete;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: EdgeInsets.only(bottom: 14),
      decoration: BoxDecoration(
        color: AppColors.surfaceCard,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.borderSubtle),
      ),
      child: Column(
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(14, 12, 14, 10),
            child: Row(
              children: [
                Icon(Icons.person_outline, size: 17, color: AppColors.gold),
                SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'PIC: $picName',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w800,
                      color: AppColors.textPrimary,
                    ),
                    softWrap: true,
                  ),
                ),
                SizedBox(width: 8),
                Text(
                  '${plans.length} draft',
                  style: TextStyle(fontSize: 11, color: AppColors.textMuted),
                ),
              ],
            ),
          ),
          Divider(height: 1, color: AppColors.borderSubtle),
          for (var i = 0; i < plans.length; i++) ...[
            _DraftPlanGroupedTile(
              plan: plans[i],
              isSelected: selectedDraftIds.contains(plans[i].planId),
              onSelectionChanged: (selected) =>
                  onSelectionChanged(plans[i], selected),
              onTap: () => onTap(plans[i]),
              onEdit: () => onEdit(plans[i]),
              onDelete: () => onDelete(plans[i]),
            ),
            if (i < plans.length - 1)
              Divider(
                height: 1,
                indent: 58,
                endIndent: 14,
                color: AppColors.borderSubtle,
              ),
          ],
        ],
      ),
    );
  }
}

class _DraftPlanGroupedTile extends StatelessWidget {
  const _DraftPlanGroupedTile({
    required this.plan,
    required this.isSelected,
    required this.onSelectionChanged,
    required this.onTap,
    required this.onEdit,
    required this.onDelete,
  });

  final JobPlan plan;
  final bool isSelected;
  final ValueChanged<bool> onSelectionChanged;
  final VoidCallback onTap;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final unitText = plan.unitName.trim().isNotEmpty
        ? plan.unitName.trim()
        : '-';
    final panelText = plan.panelName.trim().isNotEmpty
        ? plan.panelName.trim()
        : '-';
    final jobText = plan.description.trim().isNotEmpty
        ? plan.description.trim()
        : '-';
    final instructionText = plan.note.trim().isNotEmpty
        ? plan.note.trim()
        : '-';
    final targetText = plan.targetHoursAlias ?? _formatHours(plan.targetHours);
    final workText = '${plan.startTime} - ${plan.finishTime}';

    return Material(
      color: isSelected
          ? AppColors.gold.withValues(alpha: 0.08)
          : Colors.transparent,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: EdgeInsets.fromLTRB(8, 10, 8, 10),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 44,
                height: 44,
                child: Checkbox(
                  value: isSelected,
                  onChanged: (value) => onSelectionChanged(value == true),
                  activeColor: AppColors.gold,
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  visualDensity: VisualDensity.compact,
                ),
              ),
              SizedBox(width: 6),
              Expanded(
                child: Padding(
                  padding: EdgeInsets.only(top: 2),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _DraftPlanLine(
                        label: 'Unit',
                        value: unitText,
                        emphasize: true,
                      ),
                      _DraftPlanLine(label: 'Panel', value: panelText),
                      _DraftPlanLine(
                        label: 'Jobdesc',
                        value: jobText,
                        maxLines: 2,
                      ),
                      _DraftPlanLine(
                        label: 'Instruksi',
                        value: instructionText,
                        maxLines: 2,
                      ),
                      _DraftPlanLine(
                        label: 'Jam',
                        value: '$workText  |  $targetText',
                        emphasize: true,
                        valueColor: AppColors.gold,
                      ),
                    ],
                  ),
                ),
              ),
              SizedBox(width: 4),
              Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _PlanCardIconButton(
                    icon: Icons.edit_outlined,
                    color: AppColors.gold,
                    onTap: onEdit,
                  ),
                  _PlanCardIconButton(
                    icon: Icons.delete_outline,
                    color: AppColors.statusLocked,
                    onTap: onDelete,
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DraftPlanLine extends StatelessWidget {
  const _DraftPlanLine({
    required this.label,
    required this.value,
    this.emphasize = false,
    this.maxLines,
    this.valueColor,
  });

  final String label;
  final String value;
  final bool emphasize;
  final int? maxLines;
  final Color? valueColor;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(bottom: 4),
      child: Text.rich(
        TextSpan(
          children: [
            TextSpan(
              text: '$label: ',
              style: TextStyle(
                color: AppColors.textMuted,
                fontWeight: FontWeight.w500,
              ),
            ),
            TextSpan(
              text: value,
              style: TextStyle(
                color: valueColor ?? AppColors.textPrimary,
                fontWeight: emphasize ? FontWeight.w800 : FontWeight.w600,
              ),
            ),
          ],
        ),
        maxLines: maxLines,
        overflow: maxLines == null
            ? TextOverflow.visible
            : TextOverflow.ellipsis,
        softWrap: true,
        style: TextStyle(fontSize: 13, height: 1.32),
      ),
    );
  }
}

class _PlanCardIconButton extends StatelessWidget {
  const _PlanCardIconButton({
    required this.icon,
    required this.color,
    required this.onTap,
  });

  final IconData icon;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkResponse(
      onTap: onTap,
      radius: 22,
      child: SizedBox(
        width: 44,
        height: 44,
        child: Icon(icon, size: 17, color: color),
      ),
    );
  }
}

class _DetailSectionTitle extends StatelessWidget {
  const _DetailSectionTitle(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(top: 4, bottom: 6),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w700,
          color: AppColors.gold,
        ),
      ),
    );
  }
}

/// Simple two-column label/value row used in detail sheets.
class _DetailRow extends StatelessWidget {
  const _DetailRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 120,
            child: Text(
              label,
              style: TextStyle(fontSize: 13, color: AppColors.textSecondary),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: AppColors.textPrimary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

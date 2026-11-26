/*
Tujuan: Kartu task mekanik dengan status, progress realtime, dan CTA mulai/selesaikan.
Caller: TaskListPage dan _MechanicJobdescPage.
Dependensi: AppColors, AlarmTimerService, TaskEntity, TaskExecutionDetailSheet.
Main Functions: build, _buildProgressBar, _buildActionButton, _RealtimeProgressBar.
Side Effects: Men-trigger alarm pengingat visual/audio saat timer kerja mendekati habis.
*/
import 'dart:async';
import 'package:flutter/material.dart';
import '../../../../core/constants/app_colors.dart';
import '../../../../core/services/alarm_timer_service.dart';
import '../../domain/entities/task_entity.dart';
import './task_execution_detail_sheet.dart';
import '../utils/task_action_access.dart';
import '../../../job_plan/presentation/widgets/replan_job_button.dart';

double _taskDisplayTargetHours(TaskEntity task) {
  if (task.dailyTargetHours > 0) return task.dailyTargetHours;
  final startMinutes = _clockMinutes(task.startTime);
  final finishMinutes = _clockMinutes(task.targetFinishTime);
  if (startMinutes != null &&
      finishMinutes != null &&
      finishMinutes >= startMinutes) {
    return (finishMinutes - startMinutes) / 60.0;
  }
  if (task.targetHoursRevised > 0) return task.targetHoursRevised;
  return 0.0;
}

double _taskOverallTargetHours(TaskEntity task) {
  if (task.targetHoursRevised > 0) return task.targetHoursRevised;
  return _taskDisplayTargetHours(task);
}

int? _clockMinutes(String value) {
  final parts = value.split(':');
  if (parts.length != 2) return null;

  final hour = int.tryParse(parts[0]);
  final minute = int.tryParse(parts[1]);
  if (hour == null || minute == null) return null;
  if (hour < 0 || hour > 23 || minute < 0 || minute > 59) return null;
  return (hour * 60) + minute;
}

double _taskRecordedWorkedHours(TaskEntity task) {
  final target = _taskOverallTargetHours(task);
  final clampMax = target > 0 ? target : 9999.0;
  return task.hoursUsed.clamp(0.0, clampMax);
}

String _formatCompactHours(double decimalHours) {
  final totalMinutes = (decimalHours * 60).round();
  if (totalMinutes <= 0) return '-';

  final hours = totalMinutes ~/ 60;
  final minutes = totalMinutes % 60;
  if (hours > 0 && minutes > 0) {
    return '${hours}j ${minutes}m';
  }
  if (hours > 0) {
    return '${hours}j';
  }
  return '${minutes}m';
}

String _formatHoursWithDayAlias(double decimalHours) {
  if (decimalHours <= 0) return '-';
  final compact = _formatCompactHours(decimalHours);
  final dayValue = decimalHours / 8.0;
  final dayText = dayValue == dayValue.roundToDouble()
      ? dayValue.toStringAsFixed(0)
      : dayValue.toStringAsFixed(dayValue < 1 ? 2 : 1);
  return '$compact ($dayText hari)';
}

String _formatRemainingHoursLabel(double decimalHours) {
  if (decimalHours <= 0) return '0m';
  return _formatHoursWithDayAlias(decimalHours);
}

String _formatTaskClock(String? isoDate) {
  if (isoDate == null || isoDate.trim().isEmpty) return '--:--';

  final parsed = DateTime.tryParse(isoDate);
  if (parsed != null) {
    final local = parsed.isUtc ? parsed.toLocal() : parsed;
    final hour = local.hour.toString().padLeft(2, '0');
    final minute = local.minute.toString().padLeft(2, '0');
    return '$hour:$minute';
  }

  final timePart = isoDate.split('T').last;
  if (timePart.length >= 5) {
    return timePart.substring(0, 5);
  }
  return '--:--';
}

String _formatPlanClock(String value) {
  if (value.trim().isEmpty) return '--:--';
  final minutes = _clockMinutes(value);
  if (minutes == null) return '--:--';
  final hour = (minutes ~/ 60).toString().padLeft(2, '0');
  final minute = (minutes % 60).toString().padLeft(2, '0');
  return '$hour:$minute';
}

String _formatPlanWindow(TaskEntity task) {
  final start = _formatPlanClock(task.startTime);
  final finish = _formatPlanClock(task.targetFinishTime);
  if (start == '--:--' && finish == '--:--') return '-';
  return '$start-$finish';
}

String _readableText(String? value, {String fallback = '-'}) {
  final text = value?.trim() ?? '';
  if (text.isEmpty || text == '-') return fallback;
  return text;
}

String _displayActualStart(TaskEntity task) {
  final actual = _formatTaskClock(task.startedAt);
  if (actual != '--:--') return actual;
  if (task.isV2) return '--:--';
  if (task.hasMonitoringRecord ||
      task.isCompleted ||
      task.progressPercent >= 100) {
    return _formatPlanClock(task.startTime);
  }
  return '--:--';
}

String _displayActualFinish(TaskEntity task) {
  final actual = _formatTaskClock(task.completedAt);
  if (actual != '--:--') return actual;
  if (task.isV2) return '--:--';
  if (task.hasMonitoringRecord ||
      task.isCompleted ||
      task.progressPercent >= 100) {
    return _formatPlanClock(task.targetFinishTime);
  }
  return '--:--';
}

double _taskCurrentSessionHours(TaskEntity task) {
  if (task.isV2) return task.executionWorkedHours;
  final startedAt = task.startedAt;
  if (startedAt == null || startedAt.isEmpty) return 0.0;

  final parsedStart = DateTime.tryParse(startedAt);
  if (parsedStart == null) return 0.0;

  final parsedFinish = (task.completedAt == null || task.completedAt!.isEmpty)
      ? DateTime.now()
      : (DateTime.tryParse(task.completedAt!) ?? DateTime.now());
  return parsedFinish.difference(parsedStart).inSeconds / 3600.0;
}

class TaskCard extends StatelessWidget {
  final TaskEntity task;
  final bool isActionLoading;
  final bool hasDraft;
  final bool isHighlighted;
  final VoidCallback? onStartPressed;
  final Widget? replacementAction;
  final VoidCallback? onFinishPressed;
  final VoidCallback? onHoldPressed;
  final VoidCallback? onTap;
  final VoidCallback? onViewDetail;
  final EdgeInsetsGeometry margin;

  const TaskCard({
    super.key,
    required this.task,
    this.isActionLoading = false,
    this.hasDraft = false,
    this.isHighlighted = false,
    this.onStartPressed,
    this.replacementAction,
    this.onFinishPressed,
    this.onHoldPressed,
    this.onTap,
    this.onViewDetail,
    this.margin = const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
  });

  void _showDetail(BuildContext context) {
    String formatDuration(double hours) {
      final totalMinutes = (hours * 60).round();
      final h = totalMinutes ~/ 60;
      final m = totalMinutes % 60;
      return '${h}j ${m}m';
    }

    final dailyTargetHours = _taskDisplayTargetHours(task);
    final totalTargetHours = _taskOverallTargetHours(task);
    final sessionHours = _taskCurrentSessionHours(task);
    final workedTotalHours = task.hoursUsed;
    final fallbackActualHours = task.totalActualHours > 0
        ? task.totalActualHours
        : workedTotalHours;
    final sessionDurationLabel = sessionHours > 0
        ? formatDuration(sessionHours)
        : fallbackActualHours > 0
        ? formatDuration(fallbackActualHours)
        : '-';

    TaskExecutionDetailSheet.show(
      context: context,
      title: 'Detail Pengerjaan',
      unitName: task.unitName,
      panelName: task.panelName,
      jobName: task.jobName,
      description: task.jobDescription,
      instruction: task.instruction,
      divisionName: task.divisionName,
      taskDate: task.taskDate,
      planStartTime: task.startTime,
      planFinishTime: task.targetFinishTime,
      planDuration: _formatHoursWithDayAlias(dailyTargetHours),
      planTotalDuration: _formatHoursWithDayAlias(totalTargetHours),
      planRemainingDuration: _formatRemainingHoursLabel(task.remainingHours),
      actualStartTime: _displayActualStart(task),
      actualFinishTime: _displayActualFinish(task),
      actualDuration: sessionDurationLabel,
      actualWorkedTotal: _formatHoursWithDayAlias(workedTotalHours),
      progress: task.progressPercent,
      status: task.status,
      category: task.taskCategory,
      isOvertime: task.isOvertime,
      isRework: task.isRework,
      isPriority: task.isPriority,
      actions: _buildActionButton(),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: margin,
      decoration: BoxDecoration(
        color: AppColors.surfaceCard,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: isHighlighted
              ? AppColors.gold
              : (task.isInProgress || hasDraft)
              ? AppColors.gold.withValues(alpha: 0.4)
              : AppColors.border,
          width: isHighlighted ? 1.4 : 1,
        ),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: Column(
          children: [
            InkWell(
              onTap: () => _showDetail(context),
              child: Padding(
                padding: EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _buildHeader(),
                    if (isHighlighted) ...[
                      SizedBox(height: 8),
                      _buildFocusBadge(),
                    ],
                    SizedBox(height: 10),
                    _buildWorkInfo(),
                    SizedBox(height: 10),
                    _buildPlanTargetRow(),
                    SizedBox(height: 10),
                    _buildBadgeRow(),
                    if (task.isPanelLocked && !task.isInProgress) ...[
                      SizedBox(height: 10),
                      _buildLockWarning(),
                    ],
                    SizedBox(height: 12),
                    if (task.isInProgress || hasDraft)
                      _RealtimeProgressBar(task: task)
                    else
                      _buildProgressBar(),
                  ],
                ),
              ),
            ),
            Divider(height: 1, color: AppColors.border),
            Padding(
              padding: EdgeInsets.fromLTRB(16, 12, 16, 16),
              child: _buildActionButton(),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildFocusBadge() {
    return Container(
      padding: EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: AppColors.gold.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        'Notifikasi',
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: AppColors.gold,
        ),
      ),
    );
  }

  Widget _buildHeader() {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Text(
            _readableText(task.unitName),
            style: TextStyle(
              fontSize: 16,
              height: 1.2,
              fontWeight: FontWeight.w800,
              color: AppColors.textPrimary,
            ),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        SizedBox(width: 10),
        _buildStatusDot(),
      ],
    );
  }

  Widget _buildStatusDot() {
    Color dotColor;
    String label;

    if (task.isCancelled) {
      dotColor = AppColors.textMuted;
      label = 'Dibatalkan';
    } else if (task.isCompleted) {
      dotColor = AppColors.statusDone;
      label = task.isV2 ? task.mobileExecutionLabel : 'Selesai';
    } else if (task.isInProgress || hasDraft) {
      dotColor = AppColors.gold;
      label = task.isV2 ? task.mobileExecutionLabel : 'Berjalan';
    } else {
      dotColor = AppColors.orange;
      label = task.isV2 ? task.mobileExecutionLabel : 'Siap';
    }

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(shape: BoxShape.circle, color: dotColor),
        ),
        SizedBox(width: 6),
        Text(
          label,
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w500,
            color: dotColor,
          ),
        ),
      ],
    );
  }

  Widget _buildWorkInfo() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _infoLine('Panel', task.panelName),
        SizedBox(height: 5),
        _infoLine('Jobdesc', task.jobDescription, isStrong: true),
        SizedBox(height: 5),
        _infoLine('Instruksi', task.instruction, maxLines: 2),
        if (DateTime.tryParse(task.executionDeadline ?? '')
            case final deadline?) ...[
          const SizedBox(height: 5),
          _infoLine(
            'Batas sesi',
            '${deadline.toLocal().toIso8601String().split('T').first} ${_formatTaskClock(task.executionDeadline)}',
            maxLines: 2,
          ),
        ],
      ],
    );
  }

  Widget _infoLine(
    String label,
    String? value, {
    bool isStrong = false,
    int maxLines = 1,
  }) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 70,
          child: Text(
            label,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: AppColors.textMuted,
            ),
          ),
        ),
        SizedBox(width: 8),
        Expanded(
          child: Text(
            _readableText(value),
            style: TextStyle(
              fontSize: 12,
              height: 1.35,
              fontWeight: isStrong ? FontWeight.w800 : FontWeight.w600,
              color: isStrong ? AppColors.textPrimary : AppColors.textSecondary,
            ),
            maxLines: maxLines,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    );
  }

  Widget _buildPlanTargetRow() {
    final planText = _formatPlanWindow(task);
    final totalTarget = _formatCompactHours(_taskOverallTargetHours(task));
    return Container(
      width: double.infinity,
      padding: EdgeInsets.symmetric(horizontal: 10, vertical: 9),
      decoration: BoxDecoration(
        color: AppColors.background,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppColors.borderSubtle),
      ),
      child: Row(
        children: [
          Icon(Icons.schedule_rounded, size: 14, color: AppColors.gold),
          SizedBox(width: 7),
          Expanded(
            child: Text(
              'Plan $planText',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                color: AppColors.textPrimary,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          SizedBox(width: 10),
          Text(
            'Total $totalTarget',
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: AppColors.gold,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBadgeRow() {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        _badge(
          _categoryLabel(task.taskCategory),
          _categoryColor(task.taskCategory),
        ),
        if (task.isPriority) _badge('Priority', AppColors.statusLocked),
        if (task.isRework) _badge('Rework', AppColors.orange),
        if (task.isOvertime) _badge('Overtime', AppColors.gold),
      ],
    );
  }

  Widget _badge(String text, Color color) {
    return Container(
      padding: EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: color.withValues(alpha: 0.3)),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w500,
          color: color,
        ),
      ),
    );
  }

  String _categoryLabel(String cat) {
    switch (cat) {
      case 'MAIN':
        return 'Main Job';
      case 'ADDITIONAL':
        return 'Additional';
      case 'WO':
        return 'Work Order';
      case 'WOV':
        return 'WO Vendor';
      default:
        return cat;
    }
  }

  Color _categoryColor(String cat) {
    switch (cat) {
      case 'MAIN':
        return AppColors.gold;
      case 'WO':
      case 'WOV':
        return AppColors.orange;
      default:
        return AppColors.textTertiary;
    }
  }

  Widget _buildLockWarning() {
    final lockerName = task.lockedByName ?? 'mekanik lain';
    return Container(
      padding: EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: AppColors.statusLocked.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: AppColors.statusLocked.withValues(alpha: 0.3),
        ),
      ),
      child: Row(
        children: [
          Icon(Icons.lock_rounded, size: 14, color: AppColors.statusLocked),
          SizedBox(width: 8),
          Expanded(
            child: Text(
              'Panel dikunci oleh $lockerName',
              style: TextStyle(
                fontSize: 12,
                color: AppColors.statusLocked,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ],
      ),
    );
  }

  String _formatDuration(double decimalHours) {
    final totalMinutes = (decimalHours * 60).round();
    final h = totalMinutes ~/ 60;
    final m = totalMinutes % 60;
    return '${h.toString().padLeft(2, '0')}:${m.toString().padLeft(2, '0')}';
  }

  Widget _buildProgressBar() {
    final target = _taskOverallTargetHours(task);
    final runningTime = task.isV2
        ? task.executionWorkedHours
        : _taskRecordedWorkedHours(task);
    final progress = task.isV2
        ? task.progressPercent / 100
        : target > 0
        ? (runningTime / target).clamp(0.0, 1.0)
        : 0.0;
    final progressPercent = progress * 100;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          spacing: 12,
          runSpacing: 4,
          children: [
            Text(
              '${_formatDuration(runningTime)} / ${_formatDuration(target)}',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: AppColors.textPrimary,
              ),
            ),
            Text(
              '${progressPercent.toStringAsFixed(0)}%',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: AppColors.gold,
              ),
            ),
          ],
        ),
        SizedBox(height: 6),
        ClipRRect(
          borderRadius: BorderRadius.circular(4),
          child: LinearProgressIndicator(
            value: progress,
            minHeight: 6,
            backgroundColor: AppColors.border,
            color: AppColors.gold,
          ),
        ),
      ],
    );
  }

  Widget _buildActionButton() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildExecutionActionButton(),
        ReplanJobButton(
          planId: task.plandailyId,
          progress: task.progressPercent,
          status: task.status,
          isRunning: task.isInProgress,
          executionState: task.executionState,
          approvalState: task.approvalState,
        ),
      ],
    );
  }

  Widget _buildExecutionActionButton() {
    if (task.isCancelled) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Text(
          'Dibatalkan',
          textAlign: TextAlign.center,
          style: TextStyle(color: AppColors.textMuted),
        ),
      );
    }
    if (task.isCompleted) {
      return Container(
        width: double.infinity,
        padding: EdgeInsets.symmetric(vertical: 12),
        decoration: BoxDecoration(
          color: AppColors.statusDone.withValues(alpha: 0.1),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.check_circle, size: 16, color: AppColors.statusDone),
            SizedBox(width: 6),
            Text(
              task.isV2 ? task.mobileExecutionLabel : 'Selesai',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: AppColors.statusDone,
              ),
            ),
          ],
        ),
      );
    }

    if (!task.isV2) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Text(
          'Riwayat pekerjaan',
          textAlign: TextAlign.center,
          style: TextStyle(color: AppColors.textMuted),
        ),
      );
    }

    if (task.isMonitoringLocked) {
      return Container(
        width: double.infinity,
        padding: EdgeInsets.symmetric(vertical: 12),
        decoration: BoxDecoration(
          color: AppColors.gold.withValues(alpha: 0.1),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.visibility_outlined, size: 16, color: AppColors.gold),
            SizedBox(width: 6),
            Text(
              task.isV2 ? task.mobileExecutionLabel : 'Tercatat',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: AppColors.gold,
              ),
            ),
          ],
        ),
      );
    }

    if (task.isV2 && !task.canStart && !task.canResume && !task.isInProgress) {
      return Container(
        width: double.infinity,
        padding: EdgeInsets.symmetric(vertical: 12),
        decoration: BoxDecoration(
          color: AppColors.gold.withValues(alpha: 0.1),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.hourglass_bottom, size: 16, color: AppColors.gold),
            SizedBox(width: 6),
            Text(
              task.mobileExecutionLabel,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: AppColors.gold,
              ),
            ),
          ],
        ),
      );
    }

    if (!task.canResume && (hasDraft || task.isInProgress)) {
      final finishButton = SizedBox(
        width: double.infinity,
        child: FilledButton.icon(
          onPressed: isActionLoading || !canPerformTaskAction('finish')
              ? null
              : onFinishPressed,
          icon: isActionLoading
              ? SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: AppColors.background,
                  ),
                )
              : Icon(Icons.edit_note_rounded, size: 18),
          label: Text(isActionLoading ? 'Menyimpan...' : 'Selesaikan'),
          style: FilledButton.styleFrom(
            backgroundColor: AppColors.orange,
            foregroundColor: AppColors.isLight
                ? AppColors.textPrimary
                : AppColors.background,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(8),
            ),
            padding: EdgeInsets.symmetric(vertical: 12),
          ),
        ),
      );
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          OutlinedButton.icon(
            key: const Key('task-hold'),
            onPressed: isActionLoading || !canPerformTaskAction('hold')
                ? null
                : onHoldPressed,
            icon: const Icon(Icons.pause),
            label: const Text('Jeda'),
            style: OutlinedButton.styleFrom(
              minimumSize: const Size(48, 48),
              foregroundColor: AppColors.textPrimary,
              side: BorderSide(color: AppColors.textSecondary),
            ),
          ),
          const SizedBox(height: 8),
          _withReplacementAction(finishButton),
        ],
      );
    }

    final canAct =
        (task.canStart || task.canResume) &&
        !isActionLoading &&
        canPerformTaskAction(task.canResume ? 'resume' : 'start');
    final startButton = SizedBox(
      width: double.infinity,
      child: FilledButton.icon(
        onPressed: canAct ? onStartPressed : null,
        icon: isActionLoading
            ? SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: AppColors.background,
                ),
              )
            : Icon(Icons.play_circle_outline, size: 18),
        label: Text(
          isActionLoading
              ? 'Memulai...'
              : task.canResume && task.hasStarted
              ? 'Lanjut'
              : 'Mulai Kerjakan',
        ),
        style: FilledButton.styleFrom(
          backgroundColor: canAct ? AppColors.gold : AppColors.border,
          foregroundColor: canAct
              ? AppColors.isLight
                    ? AppColors.textPrimary
                    : AppColors.background
              : AppColors.textDisabled,
          disabledBackgroundColor: AppColors.border,
          disabledForegroundColor: AppColors.textDisabled,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
          padding: EdgeInsets.symmetric(vertical: 12),
        ),
      ),
    );
    if (task.canResume && task.hasStarted) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _withReplacementAction(startButton),
          const SizedBox(height: 8),
          OutlinedButton(
            onPressed: isActionLoading || !canPerformTaskAction('finish')
                ? null
                : onFinishPressed,
            style: OutlinedButton.styleFrom(
              minimumSize: const Size(48, 48),
              foregroundColor: AppColors.textPrimary,
            ),
            child: const Text('Selesaikan'),
          ),
        ],
      );
    }
    return _withReplacementAction(startButton);
  }

  Widget _withReplacementAction(Widget action) => replacementAction == null
      ? action
      : Row(
          children: [
            Expanded(child: action),
            const SizedBox(width: 8),
            replacementAction!,
          ],
        );
}

class _RealtimeProgressBar extends StatefulWidget {
  final TaskEntity task;
  const _RealtimeProgressBar({required this.task});

  @override
  State<_RealtimeProgressBar> createState() => _RealtimeProgressBarState();
}

class _RealtimeProgressBarState extends State<_RealtimeProgressBar> {
  Timer? _timer;
  final Set<int> _triggeredThresholds = {};

  @override
  void initState() {
    super.initState();
    _startTimer();
  }

  void _startTimer() {
    _timer = Timer.periodic(Duration(seconds: 1), (timer) {
      if (mounted) {
        setState(() {});
        _checkAlarms();
      }
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  DateTime? _parseStartTime(String? iso) {
    if (iso == null) return null;
    final dt = DateTime.tryParse(iso);
    if (dt != null) return dt;

    if (iso.length == 5 && iso.contains(':')) {
      final parts = iso.split(':');
      final now = DateTime.now();
      return DateTime(
        now.year,
        now.month,
        now.day,
        int.parse(parts[0]),
        int.parse(parts[1]),
      );
    }
    return null;
  }

  void _checkAlarms() {
    if (!widget.task.isInProgress || widget.task.isCompleted) return;

    final startedAt = _parseStartTime(widget.task.startedAt);
    if (startedAt == null) return;

    final targetHours = widget.task.dailyTargetHours > 0
        ? widget.task.dailyTargetHours
        : (widget.task.targetHoursRevised > 0
              ? widget.task.targetHoursRevised
              : 1.0);

    final targetTime =
        DateTime.tryParse(widget.task.executionDeadline ?? '') ??
        startedAt.add(Duration(seconds: (targetHours * 3600).round()));
    final remaining = targetTime.difference(DateTime.now());
    final remainingSeconds = remaining.inSeconds;

    if (remainingSeconds <= 600 &&
        remainingSeconds > 598 &&
        !_triggeredThresholds.contains(10)) {
      _triggerVisualAlarm(10, 1);
      _triggeredThresholds.add(10);
    } else if (remainingSeconds <= 300 &&
        remainingSeconds > 298 &&
        !_triggeredThresholds.contains(5)) {
      _triggerVisualAlarm(5, 2);
      _triggeredThresholds.add(5);
    } else if (remainingSeconds <= 0 &&
        remainingSeconds > -2 &&
        !_triggeredThresholds.contains(0)) {
      _triggerVisualAlarm(0, 3);
      _triggeredThresholds.add(0);
    }
  }

  void _triggerVisualAlarm(int minuteMark, int beeps) {
    String message =
        'Waktu pengerjaan ${widget.task.unitName} tersisa $minuteMark menit lagi.';
    if (minuteMark == 0) {
      message =
          'Waktu pengerjaan ${widget.task.unitName} sudah HABIS! Segera selesaikan.';
    }

    AlarmTimerService().playReminder(
      beeps,
      taskId: widget.task.plandailyId,
      unitName: widget.task.unitName,
      message: message,
    );
  }

  String _formatDuration(double decimalHours) {
    final totalMinutes = (decimalHours * 60).round();
    final h = totalMinutes ~/ 60;
    final m = totalMinutes % 60;
    return '${h.toString().padLeft(2, '0')}:${m.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final startedAt = _parseStartTime(widget.task.startedAt);
    final completedAtStr = widget.task.completedAt;
    double currentSessionHours = 0;

    if (startedAt != null) {
      final now = DateTime.now();
      final endTime = completedAtStr != null
          ? DateTime.tryParse(completedAtStr) ?? now
          : now;
      currentSessionHours = endTime.difference(startedAt).inSeconds / 3600.0;
    }

    final totalTarget = _taskOverallTargetHours(widget.task);

    final runningTime = widget.task.isV2
        ? widget.task.executionWorkedHours
        : (_taskRecordedWorkedHours(widget.task) + currentSessionHours).clamp(
            0.0,
            totalTarget > 0 ? totalTarget : 9999.0,
          );
    final progress = widget.task.isV2
        ? widget.task.progressPercent / 100
        : totalTarget > 0
        ? (runningTime / totalTarget).clamp(0.0, 1.0)
        : 0.0;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          spacing: 12,
          runSpacing: 4,
          children: [
            Text(
              '${_formatDuration(runningTime)} / ${_formatDuration(totalTarget)}',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: AppColors.textPrimary,
              ),
            ),
            Text(
              '${(progress * 100).toStringAsFixed(0)}%',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: AppColors.gold,
              ),
            ),
          ],
        ),
        SizedBox(height: 6),
        ClipRRect(
          borderRadius: BorderRadius.circular(4),
          child: LinearProgressIndicator(
            value: progress,
            minHeight: 6,
            backgroundColor: AppColors.border,
            color: AppColors.gold,
          ),
        ),
      ],
    );
  }
}

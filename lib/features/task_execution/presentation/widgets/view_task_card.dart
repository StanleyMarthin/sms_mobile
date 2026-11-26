/*
Tujuan: Kartu monitoring task management yang ringkas untuk PIC/KD/leader dengan detail expandable.
Caller: TaskViewPage dan drilldown jobdesc management.
Dependensi: AppColors, ViewTaskEntity, TaskExecutionDetailSheet.
Main Functions: build, _buildProgressSection, _buildMonitoringHistory.
Side Effects: Tidak ada; hanya render UI dan meneruskan tap detail monitoring.
*/
import 'package:flutter/material.dart';

import '../../../../core/constants/app_colors.dart';
import '../../domain/entities/view_task_entity.dart';
import './task_execution_detail_sheet.dart';
import '../../../job_plan/presentation/widgets/replan_job_button.dart';

int? _clockToMinutes(String value) {
  final parts = value.split(':');
  if (parts.length != 2) return null;

  final hour = int.tryParse(parts[0]);
  final minute = int.tryParse(parts[1]);
  if (hour == null || minute == null) return null;
  if (hour < 0 || hour > 23 || minute < 0 || minute > 59) return null;
  return (hour * 60) + minute;
}

String _formatMinutesLabel(int minutes) {
  if (minutes <= 0) return '-';
  final hours = minutes ~/ 60;
  final remainMinutes = minutes % 60;
  if (hours > 0 && remainMinutes > 0) {
    return '${hours}j ${remainMinutes}m';
  }
  if (hours > 0) {
    return '${hours}j';
  }
  return '${remainMinutes}m';
}

String _formatHoursWithDayAlias(double hours) {
  if (hours <= 0) return '-';
  final compact = _formatMinutesLabel((hours * 60).round());
  final dayValue = hours / 8.0;
  final dayText = dayValue == dayValue.roundToDouble()
      ? dayValue.toStringAsFixed(0)
      : dayValue.toStringAsFixed(dayValue < 1 ? 2 : 1);
  return '$compact ($dayText hari)';
}

String _formatRemainingHoursLabel(double hours) {
  if (hours <= 0) return '0m';
  return _formatHoursWithDayAlias(hours);
}

String _estimateLabel(TaskDetail detail) {
  if (detail.targetHours > 0) {
    return _formatMinutesLabel((detail.targetHours * 60).round());
  }

  final startMinutes = _clockToMinutes(detail.startTime);
  final finishMinutes = _clockToMinutes(detail.targetFinishTime);
  if (startMinutes == null ||
      finishMinutes == null ||
      finishMinutes < startMinutes) {
    return '-';
  }

  final breakMinutes = detail.breakDuration.clamp(0, 24 * 60);
  final totalMinutes = (finishMinutes - startMinutes) - breakMinutes;
  return _formatMinutesLabel(totalMinutes);
}

String _jobTitle(ViewTaskEntity task) {
  final title = task.task.jobDescription.trim();
  if (title.isNotEmpty) return title;
  return task.task.jobName.trim().isNotEmpty ? task.task.jobName : '-';
}

String _panelLabel(ViewTaskEntity task) {
  final panel = task.task.namaPanel.trim();
  return panel.isNotEmpty ? panel : '-';
}

String _planTimeLine(ViewTaskEntity task) {
  final estimate = _estimateLabel(task.task);
  return '${task.task.startTime} - ${task.task.targetFinishTime} | $estimate';
}

String _monitoringLine(ViewTaskEntity task) {
  final logs = task.managementCheckpointHistory.take(3).toList();
  if (logs.isEmpty) return 'Monitoring: belum ada';
  return logs
      .map((session) => '${session.checkpointTime} (${session.progress}%)')
      .join(' | ');
}

String _readableText(String value, {String fallback = '-'}) {
  final trimmed = value.trim();
  if (trimmed.isEmpty || trimmed == '-') return fallback;
  return trimmed;
}

String _firstActualStartLabel(List<TaskCheckpointSession> history) {
  final ordered = List<TaskCheckpointSession>.from(history)
    ..sort((a, b) => a.sessionNumber.compareTo(b.sessionNumber));
  for (final session in ordered) {
    if (_clockToMinutes(session.startWorkTime) != null) {
      return session.startWorkTime;
    }
    if (_clockToMinutes(session.checkpointTime) != null) {
      return session.checkpointTime;
    }
  }
  return '--:--';
}

String _actualDurationLabel(ViewTaskEntity task) {
  if (task.actualMinutes != null) {
    return task.actualMinutes! > 0
        ? _formatMinutesLabel(task.actualMinutes!)
        : '0m';
  }
  final start = _clockToMinutes(_firstActualStartLabel(task.checkpointHistory));
  final finish = _clockToMinutes(
    _lastActualFinishLabel(task.checkpointHistory),
  );
  if (start != null && finish != null && finish > start) {
    return _formatMinutesLabel(finish - start);
  }
  if (task.hoursUsed > 0) {
    return _formatMinutesLabel((task.hoursUsed * 60).round());
  }
  return '-';
}

String _lastActualFinishLabel(List<TaskCheckpointSession> history) {
  final ordered = List<TaskCheckpointSession>.from(history)
    ..sort((a, b) => a.sessionNumber.compareTo(b.sessionNumber));
  for (final session in ordered.reversed) {
    if (_clockToMinutes(session.finishWorkTime) != null) {
      return session.finishWorkTime;
    }
    if (_clockToMinutes(session.checkpointTime) != null) {
      return session.checkpointTime;
    }
  }
  return '--:--';
}

class ViewTaskCard extends StatefulWidget {
  final ViewTaskEntity task;
  final bool showEmployee;
  final bool showDivision;
  final VoidCallback? onTap;
  final Widget? actionArea;
  final bool isHighlighted;
  final ValueChanged<TaskCheckpointSession>? onCheckpointTap;
  final EdgeInsetsGeometry margin;
  final String taskDate;

  const ViewTaskCard({
    super.key,
    required this.task,
    this.showEmployee = true,
    this.showDivision = true,
    this.onTap,
    this.actionArea,
    this.isHighlighted = false,
    this.onCheckpointTap,
    this.margin = const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
    this.taskDate = '-',
  });

  @override
  State<ViewTaskCard> createState() => _ViewTaskCardState();
}

class _ViewTaskCardState extends State<ViewTaskCard> {
  bool _isExpanded = false;

  @override
  void initState() {
    super.initState();
    _isExpanded = widget.isHighlighted;
  }

  void _showDetail(BuildContext context) {
    final task = widget.task;
    final managementHistory = task.managementCheckpointHistory;

    final isDone = task.isDone || task.progressPercent >= 100;

    // FILTER: Hanya tampilkan sesi monitoring dari level manajemen (bukan lapangan/op)
    final List<Map<String, dynamic>> checkpointItems = isDone
        ? (managementHistory.isNotEmpty
              ? [
                  {
                    'session': task.managementCheckpointDisplayNumber(
                      managementHistory.last,
                    ),
                    'time': managementHistory.last.checkpointTime,
                    'progress': 100,
                    'status': 'Selesai',
                    'note': managementHistory.last.note,
                  },
                ]
              : [])
        : managementHistory
              .map(
                (cp) => {
                  'session': task.managementCheckpointDisplayNumber(cp),
                  'time': cp.checkpointTime,
                  'progress': cp.progress,
                  'status': cp.jobStatusLabel,
                  'note': cp.note,
                },
              )
              .toList();

    TaskExecutionDetailSheet.show(
      context: context,
      title: 'Detail Monitoring',
      unitName: task.unit.unitName,
      panelName: task.task.namaPanel,
      jobName: task.task.jobName,
      description: task.task.jobDescription,
      instruction: task.task.note,
      divisionName: task.division.divisionName,
      taskDate: widget.taskDate,
      planStartTime: task.task.startTime,
      planFinishTime: task.task.targetFinishTime,
      planDuration: _formatHoursWithDayAlias(task.dailyTargetHours),
      planTotalDuration: _formatHoursWithDayAlias(task.targetHoursTotal),
      planRemainingDuration: _formatRemainingHoursLabel(task.remainingHours),
      actualStartTime: task.isV2Plan || task.actualStartTime != '--:--'
          ? task.actualStartTime
          : _firstActualStartLabel(task.checkpointHistory),
      actualFinishTime: task.isV2Plan || task.actualFinishTime != '--:--'
          ? task.actualFinishTime
          : _lastActualFinishLabel(task.checkpointHistory),
      actualFinishLabel: task.isV2Plan ? 'Akhir sesi terakhir' : 'Selesai',
      actualDuration: _actualDurationLabel(task),
      actualWorkedTotal: _formatHoursWithDayAlias(task.hoursUsed),
      progress: task.progressPercent.toDouble(),
      status: task.status,
      category: 'MAIN', // Default
      operatorName: task.employee.employeeName,
      checkpoints: checkpointItems,
      actions: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (widget.actionArea != null) widget.actionArea!,
          _replanButton(),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final task = widget.task;
    final managementHistory = task.managementCheckpointHistory;
    final currentProgress = task.progressPercent;

    return AnimatedContainer(
      duration: Duration(milliseconds: 250),
      margin: widget.margin,
      decoration: BoxDecoration(
        color: AppColors.surfaceCard,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: widget.isHighlighted ? AppColors.gold : AppColors.borderSubtle,
          width: widget.isHighlighted ? 1.2 : 0.8,
        ),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(10),
        child: Column(
          children: [
            InkWell(
              onTap: () {
                _showDetail(context);
                widget.onTap?.call();
              },
              child: Padding(
                padding: EdgeInsets.fromLTRB(14, 12, 14, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                _readableText(task.unit.unitName),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 16,
                                  height: 1.2,
                                  fontWeight: FontWeight.w800,
                                  color: AppColors.textPrimary,
                                ),
                              ),
                              SizedBox(height: 4),
                              Text(
                                _readableText(task.division.divisionName),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                  color: AppColors.gold,
                                ),
                              ),
                            ],
                          ),
                        ),
                        SizedBox(width: 10),
                        _statusPill(currentProgress),
                      ],
                    ),
                    SizedBox(height: 10),
                    if (widget.showEmployee) ...[
                      _labelLine(
                        'PIC',
                        task.employee.employeeName,
                        isStrong: true,
                      ),
                      SizedBox(height: 5),
                    ],
                    _labelLine('Panel/part', _panelLabel(task)),
                    SizedBox(height: 5),
                    _labelLine('Jobdesc', _jobTitle(task), isStrong: true),
                    if (task.task.note.isNotEmpty) ...[
                      SizedBox(height: 5),
                      _labelLine('Instruksi', task.task.note),
                    ],
                    SizedBox(height: 10),
                    _metaBlock(
                      planText: _planTimeLine(task),
                      monitoringText: _monitoringLine(task),
                      hasMonitoring: managementHistory.isNotEmpty,
                    ),
                  ],
                ),
              ),
            ),
            if (_isExpanded) ...[
              Divider(height: 1, color: AppColors.border),
              Padding(
                padding: EdgeInsets.fromLTRB(14, 10, 14, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Progress $currentProgress% • ${managementHistory.length}/${task.maxCheckpointSessions} monitoring',
                      style: TextStyle(
                        fontSize: 11,
                        color: AppColors.textMuted,
                      ),
                    ),
                    SizedBox(height: 10),
                    _buildProgressSection(currentProgress),
                    if (managementHistory.isNotEmpty) ...[
                      SizedBox(height: 12),
                      _buildMonitoringHistory(),
                    ],
                    if (task.finalValidations.isNotEmpty) ...[
                      SizedBox(height: 8),
                      _buildFinalValidationSummary(),
                    ],
                    if (widget.actionArea != null) ...[
                      SizedBox(height: 10),
                      widget.actionArea!,
                    ],
                  ],
                ),
              ),
            ],
            _replanButton(),
          ],
        ),
      ),
    );
  }

  Widget _labelLine(String label, String value, {bool isStrong = false}) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 74,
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
            maxLines: label == 'Instruksi' ? 2 : 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 12,
              height: 1.35,
              fontWeight: isStrong ? FontWeight.w800 : FontWeight.w600,
              color: isStrong ? AppColors.textPrimary : AppColors.textSecondary,
            ),
          ),
        ),
      ],
    );
  }

  Widget _replanButton() => ReplanJobButton(
    planId: widget.task.planDailyId,
    progress: widget.task.progressPercent,
    status: widget.task.status,
    executionState: widget.task.executionState,
    isRunning:
        widget.task.executionState == 'RUNNING' ||
        (widget.task.executionState == null &&
            widget.task.isInProgress &&
            widget.task.actualFinishTime == '--:--'),
  );

  Widget _metaBlock({
    required String planText,
    required String monitoringText,
    required bool hasMonitoring,
  }) {
    final monitoringColor = hasMonitoring
        ? AppColors.gold
        : AppColors.textMuted;

    return Container(
      width: double.infinity,
      padding: EdgeInsets.symmetric(horizontal: 10, vertical: 9),
      decoration: BoxDecoration(
        color: AppColors.background,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppColors.borderSubtle),
      ),
      child: Column(
        children: [
          _metaRow(Icons.schedule_rounded, planText),
          SizedBox(height: 6),
          _metaRow(
            Icons.fact_check_outlined,
            monitoringText,
            color: monitoringColor,
          ),
        ],
      ),
    );
  }

  Widget _metaRow(IconData icon, String value, {Color? color}) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 14, color: color ?? AppColors.textMuted),
        SizedBox(width: 7),
        Expanded(
          child: Text(
            value,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 11,
              height: 1.35,
              fontWeight: FontWeight.w600,
              color: color ?? AppColors.textMuted,
            ),
          ),
        ),
      ],
    );
  }

  Widget _statusPill(int progress) {
    final status = widget.task.status;
    Color color = AppColors.gold;
    String label = '$progress%';

    if (status == 'DONE' || status == 'VALIDATED') {
      color = AppColors.statusDone;
      label = 'Selesai';
    } else if (status == 'PENDING') {
      color = AppColors.orange;
      label = 'Pending';
    } else if (status == 'SUBMITTED' || status == 'ASSIGNED') {
      color = AppColors.orange;
    }

    return Container(
      padding: EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: color.withValues(alpha: 0.25)),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.w700,
          color: color,
        ),
      ),
    );
  }

  Widget _buildProgressSection(int progress) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              'Progress',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: AppColors.textSecondary,
              ),
            ),
            Text(
              '$progress%',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: progress >= 100 ? AppColors.statusDone : AppColors.gold,
              ),
            ),
          ],
        ),
        SizedBox(height: 6),
        ClipRRect(
          borderRadius: BorderRadius.circular(4),
          child: LinearProgressIndicator(
            value: progress / 100,
            minHeight: 6,
            backgroundColor: AppColors.border,
            color: progress >= 100 ? AppColors.statusDone : AppColors.gold,
          ),
        ),
      ],
    );
  }

  Widget _buildMonitoringHistory() {
    final managementLogs = widget.task.managementCheckpointHistory;

    if (managementLogs.isEmpty) return SizedBox.shrink();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Monitoring',
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w600,
            color: AppColors.textSecondary,
          ),
        ),
        SizedBox(height: 8),
        ...managementLogs.map((session) {
          return InkWell(
            onTap: widget.onCheckpointTap != null
                ? () => widget.onCheckpointTap!(session)
                : null,
            child: Padding(
              padding: EdgeInsets.symmetric(vertical: 5),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      'Sesi ${widget.task.managementCheckpointDisplayNumber(session)} • ${session.checkpointTime}',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: AppColors.textPrimary,
                      ),
                    ),
                  ),
                  Text(
                    '${session.progress}%',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: AppColors.gold,
                    ),
                  ),
                  SizedBox(width: 8),
                  Text(
                    session.jobStatusLabel,
                    style: TextStyle(fontSize: 11, color: AppColors.textMuted),
                  ),
                  if (widget.onCheckpointTap != null) ...[
                    SizedBox(width: 4),
                    Icon(
                      Icons.chevron_right_rounded,
                      size: 14,
                      color: AppColors.textDisabled,
                    ),
                  ],
                ],
              ),
            ),
          );
        }),
      ],
    );
  }

  Widget _buildFinalValidationSummary() {
    return Row(
      children: [
        Icon(
          Icons.verified_user_rounded,
          size: 14,
          color: AppColors.statusDone,
        ),
        SizedBox(width: 8),
        Expanded(
          child: Text(
            'Final: ${widget.task.finalValidations.map((v) => v.roleLabel).join(', ')}',
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: AppColors.statusDone,
            ),
          ),
        ),
      ],
    );
  }
}

/*
Tujuan: Form penyelesaian sesi dan konfirmasi jeda singkat dengan alasan.
Caller: TaskListPage saat task mulai dikerjakan atau dilanjutkan dari draft.
Dependensi: AppColors, TimeParser, InAppCameraPage, TaskDraft, TaskEntity, TaskExecutionLog, TaskExecutionFlowHelper.
Main Functions: show, initState, _pauseConfirmation, _taskInfoCard, _showConfirmation, _doSubmit.
Side Effects: Membuka kamera, menyimpan draft lokal via callback, dan submit log eksekusi ke bloc.
*/
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../../core/widgets/clock_time_input.dart';
import '../../../../core/constants/app_colors.dart';
import '../../../../core/utils/time_parser.dart';
import '../../../../core/widgets/in_app_camera_page.dart';
import '../../domain/entities/task_draft.dart';
import '../../domain/entities/task_entity.dart';
import '../../domain/entities/task_execution_log.dart';
import '../utils/task_execution_flow_helper.dart';
import '../utils/task_action_access.dart';

class TaskExecutionSheet extends StatefulWidget {
  final TaskEntity task;
  final String action;
  final TaskDraft? draft;
  final List<TaskEntity> otherTasks;
  final void Function(TaskExecutionLog log) onSubmit;
  final void Function(TaskDraft draft)? onDraftSave;

  const TaskExecutionSheet({
    super.key,
    required this.task,
    this.action = 'finish',
    this.draft,
    this.otherTasks = const [],
    required this.onSubmit,
    this.onDraftSave,
  });

  /// Show this sheet as a modal bottom sheet.
  static Future<void> show({
    required BuildContext context,
    required TaskEntity task,
    String action = 'finish',
    TaskDraft? draft,
    List<TaskEntity> otherTasks = const [],
    required void Function(TaskExecutionLog log) onSubmit,
    void Function(TaskDraft draft)? onDraftSave,
  }) {
    if (!canPerformTaskAction(action)) return Future.value();
    if (action == 'hold') {
      return showDialog<void>(
        context: context,
        builder: (_) =>
            TaskExecutionSheet(task: task, action: action, onSubmit: onSubmit),
      );
    }
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => TaskExecutionSheet(
        task: task,
        action: action,
        draft: draft,
        otherTasks: otherTasks,
        onSubmit: onSubmit,
        onDraftSave: onDraftSave,
      ),
    );
  }

  @override
  State<TaskExecutionSheet> createState() => _TaskExecutionSheetState();
}

class _TaskExecutionSheetState extends State<TaskExecutionSheet> {
  late TimeOfDay _startTime;
  late TimeOfDay _finishTime;
  late DateTime _finishDateAnchor;
  late int _breakMinutes;
  double _progressPercent = 0;
  String _status = 'pending';
  bool _hasManualProgressOverride = false;
  bool _followSystemProgress = true;

  final _pauseFormKey = GlobalKey<FormState>();
  final _notesController = TextEditingController();
  final _breakController = TextEditingController();
  final _progressController = TextEditingController(text: '0');

  String? _photoBeforePath;
  String? _photoProcessPath;
  String? _photoAfterPath;

  bool _isSubmitting = false;
  late String _breakOption;

  @override
  void initState() {
    super.initState();
    _finishDateAnchor = DateTime.now();
    final now = TimeOfDay.fromDateTime(_finishDateAnchor);
    _breakMinutes = 0;
    _breakOption = '0';
    _breakController.text = '0';

    final draft = widget.draft;
    final sessionStart = widget.task.isV2
        ? widget.task.activeSegmentStartedAt ?? widget.task.startedAt
        : draft?.startTime ?? widget.task.startedAt;
    _startTime = _isHeld ? now : _parseTimeFromIso(sessionStart) ?? now;
    _finishTime = _isHeld || draft != null || widget.task.isInProgress
        ? now
        : TimeOfDay(hour: (now.hour + 1) % 24, minute: now.minute);
    _photoBeforePath = draft?.photoBeforePath;
    _photoProcessPath = draft?.photoProcessPath;
    _photoAfterPath = draft?.photoAfterPath;
    _notesController.text = draft?.notes ?? widget.task.executionNote ?? '';
    final manualProgress =
        draft?.progressPercent ?? widget.task.submittedProgressPercent;
    if (manualProgress != null) {
      _hasManualProgressOverride = true;
      _followSystemProgress = false;
      _progressPercent = manualProgress.clamp(_minimumProgress, 100.0);
    } else {
      _progressPercent = _computeRealtimeProgressPercent();
    }
    _status = widget.task.isV2
        ? 'on_progress'
        : (_progressPercent >= 100 ? 'done' : 'pending');
    if (widget.action == 'hold') {
      _progressPercent = _minimumProgress;
      _notesController.clear();
      _photoBeforePath = null;
      _photoProcessPath = null;
      _photoAfterPath = null;
    }
    _progressController.text = _formatPercent(_progressPercent);
  }

  @override
  void dispose() {
    _notesController.dispose();
    _breakController.dispose();
    _progressController.dispose();
    super.dispose();
  }

  TimeOfDay? _parseTimeFromIso(String? iso) {
    final clock = TimeParser.normalizeClock(iso);
    return clock == null ? null : TimeParser.parseTimeOfDay(clock);
  }

  double get _minimumProgress => widget.task.submittedProgressPercent ?? 0;

  bool get _isHeld =>
      widget.task.isV2 && widget.task.executionState?.toUpperCase() == 'HOLD';

  bool get _allowsOvernight => widget.task.isV2 && widget.task.isOvertime;

  DateTime get _sessionStartAt =>
      (widget.task.isV2
          ? DateTime.tryParse(
              widget.task.activeSegmentStartedAt ?? widget.task.startedAt ?? '',
            )?.toLocal()
          : null) ??
      TaskExecutionFlowHelper.buildTaskDateTime(
        taskDate: widget.task.taskDate,
        time: _startTime,
      );

  DateTime get _selectedFinishAt =>
      TaskExecutionFlowHelper.buildSessionFinishDateTime(
        startedAt: _sessionStartAt,
        finishTime: _finishTime,
        allowOvernight: _allowsOvernight,
        referenceTime: _allowsOvernight ? _finishDateAnchor : null,
      );

  String _formatPercent(double value) => value == value.truncateToDouble()
      ? value.toInt().toString()
      : value.toString();

  TimeOfDay _nextValidFinishTime(TimeOfDay startTime, TimeOfDay candidate) {
    if (_allowsOvernight) {
      _finishDateAnchor = DateTime.now();
      return candidate;
    }
    final startMinutes = startTime.hour * 60 + startTime.minute;
    final candidateMinutes = candidate.hour * 60 + candidate.minute;
    if (candidateMinutes > startMinutes) {
      return candidate;
    }

    final nextMinutes = (startMinutes + 1) % (24 * 60);
    return TimeOfDay(hour: nextMinutes ~/ 60, minute: nextMinutes % 60);
  }

  double get _totalTargetHours {
    if (widget.task.targetHoursRevised > 0) {
      return widget.task.targetHoursRevised;
    }
    if (widget.task.dailyTargetHours > 0) {
      return widget.task.dailyTargetHours;
    }
    return 1.0;
  }

  double get _recordedWorkedHours {
    return widget.task.totalActualHours.clamp(0.0, _totalTargetHours);
  }

  double _computeCurrentSessionHours() {
    if (_isHeld) return 0;
    return TaskExecutionFlowHelper.computeSessionHours(
      startTime: _startTime,
      finishTime: _finishTime,
      breakDurationMinutes: _breakMinutes,
      startedAt: _allowsOvernight ? _sessionStartAt : null,
      finishedAt: _allowsOvernight ? _selectedFinishAt : null,
    );
  }

  double _computeRealtimeProgressPercent() {
    return TaskExecutionFlowHelper.computeRealtimeProgressPercent(
      recordedWorkedHours: _recordedWorkedHours,
      currentSessionHours: _computeCurrentSessionHours(),
      totalTargetHours: _totalTargetHours,
    );
  }

  void _refreshProgressFromRealtime() {
    if (_hasManualProgressOverride) return;
    final realtimeProgress = _computeRealtimeProgressPercent();
    _progressPercent = realtimeProgress.clamp(_minimumProgress, 100.0);
    if (!widget.task.isV2) {
      _status = _progressPercent >= 100 ? 'done' : 'pending';
    }
    _progressController.text = _formatPercent(_progressPercent);
  }

  TaskExecutionWorkedHoursBreakdown _workedHoursBreakdown() {
    if (_isHeld) {
      return TaskExecutionWorkedHoursBreakdown(
        normalHours: 0,
        overtimeHours: 0,
        totalWorkedHours: 0,
      );
    }
    if (_allowsOvernight) {
      final hours = _computeCurrentSessionHours();
      return TaskExecutionWorkedHoursBreakdown(
        normalHours: 0,
        overtimeHours: hours,
        totalWorkedHours: hours,
      );
    }
    return TaskExecutionFlowHelper.splitWorkedHours(
      taskDate: widget.task.taskDate,
      startTime: _startTime,
      finishTime: _finishTime,
      breakDurationMinutes: _breakMinutes,
    );
  }

  String _statusLabel(String value) {
    switch (value) {
      case 'done':
        return 'Selesai';
      case 'on_progress':
        return 'On Progress';
      case 'pending':
      default:
        return 'Pending';
    }
  }

  Future<void> _handleBreakSelection(String value) async {
    if (value == 'manual') {
      final manualMinutes = await _showManualBreakDialog();
      if (manualMinutes == null) return;
      setState(() {
        _breakOption = 'manual';
        _breakMinutes = manualMinutes;
        _breakController.text = manualMinutes.toString();
        _refreshProgressFromRealtime();
      });
      return;
    }

    setState(() {
      _breakOption = value;
      if (value == '0') {
        _breakMinutes = 0;
      } else if (value == '1:00') {
        _breakMinutes = 60;
      } else if (value == '1:30') {
        _breakMinutes = 90;
      }
      _breakController.text = _breakMinutes.toString();
      _refreshProgressFromRealtime();
    });
  }

  Future<int?> _showManualBreakDialog() async {
    final controller = TextEditingController(
      text: _breakMinutes > 0 ? _breakMinutes.toString() : '',
    );
    final result = await showDialog<int>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.surfaceCard,
        title: Text(
          'Input Jam Istirahat',
          style: TextStyle(color: AppColors.textPrimary),
        ),
        content: TextField(
          controller: controller,
          keyboardType: TextInputType.number,
          autofocus: true,
          style: TextStyle(color: AppColors.textPrimary),
          inputFormatters: [
            FilteringTextInputFormatter.digitsOnly,
            LengthLimitingTextInputFormatter(3),
          ],
          decoration: InputDecoration(
            labelText: 'Menit',
            labelStyle: TextStyle(color: AppColors.textMuted),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text('Batal')),
          FilledButton(
            onPressed: () {
              Navigator.pop(ctx, int.tryParse(controller.text.trim()) ?? 0);
            },
            style: FilledButton.styleFrom(
              backgroundColor: AppColors.gold,
              foregroundColor: AppColors.isLight
                  ? AppColors.textPrimary
                  : AppColors.background,
            ),
            child: Text('Simpan'),
          ),
        ],
      ),
    );
    controller.dispose();
    return result;
  }

  void _persistDraftSnapshot() {
    final onDraftSave = widget.onDraftSave;
    if (onDraftSave == null) return;

    final now = DateTime.now();
    final startDt = _sessionStartAt;

    onDraftSave(
      TaskDraft(
        plandailyId: widget.task.plandailyId,
        startTime: TimeParser.formatIsoWithOffset(startDt),
        photoBeforePath: _photoBeforePath,
        photoProcessPath: _photoProcessPath,
        photoAfterPath: _photoAfterPath,
        notes: _notesController.text.trim().isEmpty
            ? null
            : _notesController.text.trim(),
        progressPercent: _progressPercent,
        createdAt: widget.draft?.createdAt ?? now.toIso8601String(),
      ),
    );
  }

  // ═══════════════════════════════════════════════════════
  // BUILD
  // ═══════════════════════════════════════════════════════

  @override
  Widget build(BuildContext context) {
    if (widget.action == 'hold') return _pauseConfirmation();
    return DraggableScrollableSheet(
      initialChildSize: 0.92,
      minChildSize: 0.5,
      maxChildSize: 0.95,
      builder: (context, scrollController) {
        return Container(
          decoration: BoxDecoration(
            color: AppColors.surfaceCard,
            borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
            border: Border(top: BorderSide(color: AppColors.gold, width: 2)),
          ),
          child: ListView(
            controller: scrollController,
            padding: EdgeInsets.fromLTRB(
              20,
              8,
              20,
              32 +
                  MediaQuery.viewInsetsOf(context).bottom +
                  MediaQuery.paddingOf(context).bottom,
            ),
            children: [
              _dragHandle(),
              SizedBox(height: 8),
              _header(),
              SizedBox(height: 20),

              // Section 1: Informasi Task
              _sectionLabel('Informasi Task', Icons.info_outline),
              SizedBox(height: 10),
              _taskInfoCard(),
              SizedBox(height: 24),

              // Section 2: Waktu Kerja
              _sectionLabel('Waktu Kerja', Icons.schedule),
              SizedBox(height: 10),
              _timeAndBreakRow(),
              SizedBox(height: 24),

              // Section 3: Progress Pekerjaan
              _sectionLabel('Progress Pekerjaan', Icons.trending_up),
              SizedBox(height: 10),
              _progressAndStatusRow(),
              SizedBox(height: 24),

              // Section 4: Dokumentasi
              if (widget.action != 'hold') ...[
                _sectionLabel('Dokumentasi', Icons.camera_alt_outlined),
                SizedBox(height: 4),
                Text(
                  widget.task.isTechnical
                      ? 'Dokumentasi wajib untuk pekerjaan teknis. Foto hasil wajib pada progres 100%.'
                      : 'Dokumentasi opsional untuk pekerjaan nonteknis.',
                  style: TextStyle(fontSize: 11, color: AppColors.textMuted),
                ),
                SizedBox(height: 10),
                _photoRow(),
                if (widget.task.photosProcess.isNotEmpty ||
                    widget.task.photosAfter.isNotEmpty)
                  Text(
                    'Dokumentasi sebelumnya tersimpan dan dapat digunakan.',
                    style: TextStyle(color: AppColors.textSecondary),
                  ),
                SizedBox(height: 24),
              ],

              // Section 5: Catatan
              _sectionLabel('Catatan', Icons.note_alt_outlined),
              SizedBox(height: 10),
              _notesField(),
              SizedBox(height: 28),

              // Submit
              _submitButton(),
              SizedBox(height: 16),
            ],
          ),
        );
      },
    );
  }

  // ─────────────────────────────────────────────────────
  // DRAG HANDLE + HEADER
  // ─────────────────────────────────────────────────────

  Widget _dragHandle() {
    return Center(
      child: Container(
        width: 40,
        height: 4,
        decoration: BoxDecoration(
          color: AppColors.border,
          borderRadius: BorderRadius.circular(2),
        ),
      ),
    );
  }

  Widget _header() {
    final isUpdatingProgress = widget.draft != null || widget.task.isInProgress;
    return Row(
      children: [
        Icon(
          isUpdatingProgress ? Icons.edit_note : Icons.check_circle_outline,
          color: AppColors.gold,
          size: 24,
        ),
        SizedBox(width: 10),
        Expanded(
          child: Text(
            widget.action == 'hold' ? 'Jeda Pekerjaan' : 'Selesaikan',
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w700,
              color: AppColors.textPrimary,
            ),
          ),
        ),
        IconButton(
          onPressed: () => Navigator.of(context).pop(),
          tooltip: 'Tutup',
          icon: Icon(Icons.close, color: AppColors.textMuted, size: 22),
          padding: EdgeInsets.zero,
          constraints: BoxConstraints(minWidth: 48, minHeight: 48),
        ),
      ],
    );
  }

  Widget _sectionLabel(String text, IconData icon) {
    return Row(
      children: [
        Icon(icon, size: 16, color: AppColors.gold),
        SizedBox(width: 8),
        Expanded(
          child: Text(
            text,
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w600,
              color: AppColors.textPrimary,
            ),
          ),
        ),
      ],
    );
  }

  Widget _infoTile({
    required IconData icon,
    required String title,
    required String value,
  }) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 18, color: AppColors.textMuted),
        SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: TextStyle(
                  fontSize: 11,
                  color: AppColors.textMuted,
                  fontWeight: FontWeight.w500,
                ),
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
        ),
      ],
    );
  }

  // ─────────────────────────────────────────────────────
  // SECTION 1: INFORMASI TASK
  // ─────────────────────────────────────────────────────

  Widget _taskInfoCard() {
    return Container(
      padding: EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.surfaceInput,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _infoTile(
            icon: Icons.work_outline,
            title: 'Job',
            value: widget.task.jobName,
          ),
          SizedBox(height: 14),
          _infoTile(
            icon: Icons.assignment_outlined,
            title: 'Instruksi / SPOK',
            value: widget.task.instruction ?? '-',
          ),
        ],
      ),
    );
  }

  // ─────────────────────────────────────────────────────
  // SECTION 2: WAKTU KERJA
  // ─────────────────────────────────────────────────────

  Widget _timeAndBreakRow() {
    if (_isHeld) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _executionHistory(),
          const SizedBox(height: 14),
          Text(
            'Sesi sedang dijeda. Menutup sesi tidak menambah waktu kerja.',
            style: TextStyle(color: AppColors.textPrimary),
          ),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (widget.task.isV2) ...[_executionHistory(), SizedBox(height: 14)],
        Row(
          children: [
            Expanded(
              child: widget.task.isV2
                  ? _infoTile(
                      icon: Icons.schedule,
                      title: 'Mulai sesi aktif',
                      value:
                          TimeParser.normalizeClock(
                            widget.task.activeSegmentStartedAt ??
                                widget.task.startedAt,
                          ) ??
                          '-',
                    )
                  : ClockTimeInput(
                      labelText: 'Jam Mulai',
                      initialTime: _startTime,
                      onChanged: (t) {
                        setState(() {
                          _startTime = t;
                          _finishTime = _nextValidFinishTime(
                            _startTime,
                            _finishTime,
                          );
                          _refreshProgressFromRealtime();
                        });
                      },
                      onTapIcon: () => _pickTime(isStart: true),
                    ),
            ),
            SizedBox(width: 10),
            Expanded(
              child: ClockTimeInput(
                labelText: 'Jam Selesai',
                initialTime: _finishTime,
                onChanged: (t) {
                  setState(() {
                    _finishTime = _nextValidFinishTime(_startTime, t);
                    _refreshProgressFromRealtime();
                  });
                },
                onTapIcon: () => _pickTime(isStart: false),
              ),
            ),
          ],
        ),
        SizedBox(height: 10),
        _breakRowFull(),
      ],
    );
  }

  Widget _executionHistory() {
    final startedAt = widget.task.startedAt;
    final firstDate = startedAt?.split('T').first ?? '-';
    final firstClock = TimeParser.normalizeClock(startedAt) ?? '-';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _infoTile(
          icon: Icons.history,
          title: 'Mulai aktual',
          value: '$firstDate $firstClock',
        ),
        for (final (index, segment) in widget.task.executionSegments.indexed)
          Padding(
            padding: EdgeInsets.only(top: 8),
            child: Text(
              'Sesi ${index + 1}: ${TimeParser.normalizeClock(segment.startedAt) ?? '-'} - '
              '${TimeParser.normalizeClock(segment.finishedAt) ?? 'berjalan'}, '
              '${segment.workedMinutes} menit'
              '${segment.closeReason == 'HOLD' ? ' (jeda)' : ''}',
              style: TextStyle(fontSize: 12, color: AppColors.textSecondary),
            ),
          ),
      ],
    );
  }

  Widget _breakRowFull() {
    return Container(
      padding: EdgeInsets.symmetric(horizontal: 14, vertical: 14),
      decoration: BoxDecoration(
        color: AppColors.surfaceInput,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AppColors.border),
      ),
      child: PopupMenuButton<String>(
        onSelected: _handleBreakSelection,
        color: AppColors.surfaceCard,
        offset: Offset(0, 40),
        itemBuilder: (context) => [
          PopupMenuItem(value: '0', child: Text('Tanpa Break')),
          PopupMenuItem(value: '1:00', child: Text('60 menit')),
          PopupMenuItem(value: '1:30', child: Text('90 menit')),
          PopupMenuItem(value: 'manual', child: Text('Input Manual')),
        ],
        child: Row(
          children: [
            Icon(Icons.coffee_outlined, size: 16, color: AppColors.textMuted),
            SizedBox(width: 10),
            Expanded(
              child: Text(
                'Istirahat',
                style: TextStyle(fontSize: 13, color: AppColors.textMuted),
              ),
            ),
            Flexible(
              child: Text(
                _breakLabel,
                textAlign: TextAlign.end,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: AppColors.textPrimary,
                ),
              ),
            ),
            SizedBox(width: 6),
            Icon(Icons.expand_more_rounded, size: 18, color: AppColors.gold),
          ],
        ),
      ),
    );
  }

  Future<void> _pickTime({required bool isStart}) async {
    final picked = await showTimePicker(
      context: context,
      initialTime: isStart ? _startTime : _finishTime,
      builder: (context, child) {
        return Theme(
          data: Theme.of(context).copyWith(
            colorScheme: ColorScheme.dark(
              primary: AppColors.gold,
              onPrimary: AppColors.background,
              surface: AppColors.surfaceCard,
              onSurface: AppColors.textPrimary,
            ),
          ),
          child: child!,
        );
      },
    );
    if (picked != null) {
      setState(() {
        if (isStart) {
          _startTime = picked;
          _finishTime = _nextValidFinishTime(_startTime, _finishTime);
        } else {
          _finishTime = _nextValidFinishTime(_startTime, picked);
        }
        _refreshProgressFromRealtime();
      });
    }
  }

  String get _breakLabel {
    if (_breakOption == 'manual') {
      return '$_breakMinutes menit';
    }
    switch (_breakOption) {
      case '1:00':
        return '60 menit';
      case '1:30':
        return '90 menit';
      default:
        return 'Tanpa Break';
    }
  }

  Widget _progressAndStatusRow() {
    return Container(
      padding: EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.surfaceInput,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _progressModeChip(
                label: 'Otomatis',
                active: _followSystemProgress,
                onTap: () {
                  setState(() {
                    _followSystemProgress = true;
                    _hasManualProgressOverride = false;
                    _refreshProgressFromRealtime();
                  });
                },
              ),
              _progressModeChip(
                label: 'Isi Manual',
                active: !_followSystemProgress,
                onTap: () {
                  setState(() {
                    _followSystemProgress = false;
                    _hasManualProgressOverride = true;
                  });
                },
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: Text(
                  'Persentase selesai',
                  style: TextStyle(fontSize: 12, color: AppColors.textMuted),
                ),
              ),
              SizedBox(width: 8),
              _compactProgressInput(),
            ],
          ),
          SizedBox(height: 12),
          ClipRRect(
            borderRadius: BorderRadius.circular(3),
            child: LinearProgressIndicator(
              value: _progressPercent.clamp(0.0, 100.0) / 100,
              minHeight: 6,
              backgroundColor: AppColors.border,
              valueColor: AlwaysStoppedAnimation<Color>(
                _progressPercent >= 100
                    ? AppColors.statusDone
                    : AppColors.isLight
                    ? AppColors.textPrimary
                    : AppColors.gold,
              ),
            ),
          ),
          SizedBox(height: 14),
          Row(
            children: [
              _statusChip('pending', 'Pending'),
              SizedBox(width: 8),
              _statusChip('on_progress', 'On Progress'),
              SizedBox(width: 8),
              _statusChip('done', 'Selesai'),
            ],
          ),
          if (_minimumProgress > 0) ...[
            SizedBox(height: 10),
            Text(
              'Progres tercatat ${_formatPercent(_minimumProgress)}%. '
              'Koreksi penurunan oleh KD atau atasan melalui Monitoring dengan catatan.',
              style: TextStyle(fontSize: 12, color: AppColors.textSecondary),
            ),
          ],
        ],
      ),
    );
  }

  Widget _compactProgressInput() {
    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        SizedBox(
          width: 72,
          child: TextField(
            key: const Key('execution-progress'),
            controller: _progressController,
            keyboardType: TextInputType.numberWithOptions(decimal: true),
            textAlign: TextAlign.center,
            inputFormatters: [
              FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]')),
              LengthLimitingTextInputFormatter(6),
            ],
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w700,
              color: AppColors.textPrimary,
            ),
            decoration: InputDecoration(
              isDense: true,
              contentPadding: EdgeInsets.symmetric(horizontal: 6, vertical: 14),
              filled: true,
              fillColor: AppColors.background,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(6),
                borderSide: BorderSide(color: AppColors.border),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(6),
                borderSide: BorderSide(color: AppColors.border),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(6),
                borderSide: BorderSide(color: AppColors.gold),
              ),
            ),
            onChanged: (v) {
              final parsed = double.tryParse(v.replaceAll(',', '.')) ?? 0;
              setState(() {
                _followSystemProgress = false;
                _hasManualProgressOverride = true;
                _progressPercent = parsed;
                if (!widget.task.isV2) {
                  if (_progressPercent >= 100) {
                    _status = 'done';
                  } else if (_status == 'done') {
                    _status = 'pending';
                  }
                }
              });
            },
          ),
        ),
        SizedBox(width: 4),
        Text('%', style: TextStyle(fontSize: 13, color: AppColors.textMuted)),
      ],
    );
  }

  Widget _statusChip(String value, String label) {
    final isActive = _status == value;
    Color bgColor = AppColors.background;
    Color borderColor = AppColors.border;
    Color textColor = AppColors.textMuted;

    if (isActive) {
      switch (value) {
        case 'pending':
          bgColor = AppColors.isLight ? Color(0xFFECEFF4) : Color(0xFF1A1A2E);
          borderColor = AppColors.isLight
              ? Color(0xFFB9C2D0)
              : Color(0xFF3A3A5C);
          textColor = AppColors.isLight
              ? Color(0xFF35688D)
              : AppColors.textSecondary;
          break;
        case 'on_progress':
          bgColor = AppColors.isLight ? Color(0xFFFFF3E6) : Color(0xFF2A1F00);
          borderColor = AppColors.isLight
              ? Color(0xFFF5C79B)
              : Color(0xFF7A5C00);
          textColor = AppColors.gold;
          break;
        case 'done':
          bgColor = AppColors.isLight ? Color(0xFFE7F2EA) : Color(0xFF0F2A0F);
          borderColor = AppColors.isLight
              ? Color(0xFFA8D3B6)
              : Color(0xFF1F5C1F);
          textColor = AppColors.statusDone;
          break;
      }
    }

    return Expanded(
      child: GestureDetector(
        onTap: () {
          setState(() {
            _followSystemProgress = false;
            _hasManualProgressOverride = true;
            _status = value;
            if (value == 'done' && _progressPercent < 100) {
              _progressPercent = 100;
              _progressController.text = '100';
            } else if (!widget.task.isV2 &&
                value == 'pending' &&
                _progressPercent >= 100) {
              _progressPercent = 99;
              _progressController.text = '99';
            }
          });
        },
        child: AnimatedContainer(
          duration: Duration(milliseconds: 150),
          padding: EdgeInsets.symmetric(vertical: 8),
          decoration: BoxDecoration(
            color: bgColor,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: borderColor),
          ),
          child: Text(
            label,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: textColor,
            ),
          ),
        ),
      ),
    );
  }

  Widget _progressModeChip({
    required String label,
    required bool active,
    required VoidCallback onTap,
  }) => TextButton.icon(
    onPressed: onTap,
    icon: Icon(
      label == 'Otomatis' ? Icons.calculate_outlined : Icons.edit_outlined,
      size: 16,
    ),
    label: Text(label),
    style: TextButton.styleFrom(
      minimumSize: Size(44, 48),
      padding: EdgeInsets.symmetric(horizontal: 10),
      backgroundColor: active
          ? AppColors.gold.withValues(alpha: 0.15)
          : AppColors.background,
      foregroundColor: active ? AppColors.textPrimary : AppColors.textMuted,
      textStyle: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(8),
        side: BorderSide(color: active ? AppColors.gold : AppColors.border),
      ),
    ),
  );

  // ─────────────────────────────────────────────────────
  // SECTION 4: DOKUMENTASI
  // ─────────────────────────────────────────────────────

  Widget _photoRow() {
    return Row(
      children: [
        Expanded(
          child: _PhotoSlot(
            label: 'Process',
            imagePath: _photoProcessPath,
            isRequired: false,
            onPick: () => _pickPhoto('process'),
            onRemove: () => setState(() => _photoProcessPath = null),
          ),
        ),
        SizedBox(width: 10),
        Expanded(
          child: _PhotoSlot(
            label: 'After',
            imagePath: _photoAfterPath,
            isRequired: false,
            onPick: () => _pickPhoto('after'),
            onRemove: () => setState(() => _photoAfterPath = null),
          ),
        ),
      ],
    );
  }

  Future<void> _pickPhoto(String type) async {
    final label = type == 'before'
        ? 'Foto Before'
        : type == 'process'
        ? 'Foto Progress'
        : 'Foto After';

    // Open In-App Camera (no OOM risk)
    final path = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        builder: (_) => InAppCameraPage(slot: type, label: label),
        fullscreenDialog: true,
      ),
    );

    if (!mounted || path == null) return;

    setState(() {
      switch (type) {
        case 'before':
          _photoBeforePath = path;
          break;
        case 'process':
          _photoProcessPath = path;
          break;
        case 'after':
          _photoAfterPath = path;
          break;
      }
    });
    _persistDraftSnapshot();
  }

  // ─────────────────────────────────────────────────────
  // SECTION 5: CATATAN
  // ─────────────────────────────────────────────────────

  Widget _notesField() {
    return TextFormField(
      key: const Key('execution-notes'),
      controller: _notesController,
      maxLines: 3,
      style: TextStyle(fontSize: 14, color: AppColors.textPrimary),
      decoration: InputDecoration(
        hintText: 'Tulis catatan harian (opsional)...',
        hintStyle: TextStyle(color: AppColors.textMuted),
        filled: true,
        fillColor: AppColors.surfaceInput,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide(color: AppColors.border),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide(color: AppColors.border),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide(color: AppColors.gold),
        ),
        contentPadding: EdgeInsets.all(14),
      ),
    );
  }

  // ─────────────────────────────────────────────────────
  // VALIDATION + SUBMIT
  // ─────────────────────────────────────────────────────

  String? _validate({required String v2Action}) {
    if (v2Action == 'finish' &&
        {'pending', 'cancel'}.contains(_status) &&
        _notesController.text.trim().isEmpty) {
      return 'Isi alasan Pending/Cancel.';
    }
    final enteredProgress = double.tryParse(
      _progressController.text.replaceAll(',', '.'),
    );
    if (enteredProgress == null ||
        !enteredProgress.isFinite ||
        enteredProgress < 0 ||
        enteredProgress > 100) {
      return 'Isi progres antara 0 dan 100%.';
    }
    if (enteredProgress < _minimumProgress) {
      return 'Progres tidak boleh turun dari ${_formatPercent(_minimumProgress)}%. '
          'Koreksi oleh KD atau atasan melalui Monitoring dengan catatan.';
    }
    if (_isHeld) return _documentationError(v2Action);
    final startAt = _sessionStartAt;
    final finishAt = _selectedFinishAt;

    if (!finishAt.isAfter(startAt)) {
      return 'Finish time harus lebih dari start time';
    }

    if (!_allowsOvernight) {
      final startMin = _startTime.hour * 60 + _startTime.minute;
      final finishMin = _finishTime.hour * 60 + _finishTime.minute;
      for (final other in widget.otherTasks) {
        final otherStart = TimeParser.parseTimeOfDay(other.startTime);
        final otherFinish = TimeParser.parseTimeOfDay(other.targetFinishTime);
        if (otherStart == null || otherFinish == null) continue;
        final os = otherStart.hour * 60 + otherStart.minute;
        final of = otherFinish.hour * 60 + otherFinish.minute;
        if (startMin < of && finishMin > os) {
          final label = other.jobDescription.isNotEmpty
              ? other.jobDescription
              : other.jobName;
          return 'Jam kerja bentrok dengan "$label" '
              '(${other.startTime} - ${other.targetFinishTime}). '
              'Pilih jam yang tidak tumpang tindih.';
        }
      }
    }

    return _documentationError(v2Action);
  }

  String? _documentationError(String action) {
    if (action == 'hold' || !widget.task.isTechnical) return null;
    // The server classifies short attempts before applying photo requirements.
    if (widget.task.isV2 && action == 'finish') return null;
    final hasProcessPhoto =
        (_photoProcessPath?.isNotEmpty ?? false) ||
        widget.task.photosProcess.isNotEmpty;
    final hasAfterPhoto =
        (_photoAfterPath?.isNotEmpty ?? false) ||
        widget.task.photosAfter.isNotEmpty;
    final isDone = _progressPercent >= 100 || _status == 'done';

    if (isDone && !hasAfterPhoto) {
      return 'Foto After belum diambil. Wajib diisi saat status selesai.';
    }

    if (!hasProcessPhoto && !hasAfterPhoto) {
      return 'Foto belum diambil. Isi minimal Foto Process atau Foto After.';
    }

    return null;
  }

  Widget _pauseConfirmation() {
    return AlertDialog(
      backgroundColor: AppColors.surfaceCard,
      title: Text(
        'Jeda pekerjaan?',
        style: TextStyle(color: AppColors.textPrimary),
      ),
      content: SingleChildScrollView(
        child: Form(
          key: _pauseFormKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Pekerjaan dapat dilanjutkan kembali.',
                style: TextStyle(color: AppColors.textSecondary),
              ),
              const SizedBox(height: 16),
              TextFormField(
                key: const Key('pause-reason'),
                controller: _notesController,
                minLines: 2,
                maxLines: 3,
                style: TextStyle(color: AppColors.textPrimary),
                decoration: InputDecoration(
                  labelText: 'Alasan jeda',
                  filled: true,
                  fillColor: AppColors.surfaceInput,
                  border: const OutlineInputBorder(),
                ),
                validator: (value) => value?.trim().isNotEmpty == true
                    ? null
                    : 'Isi alasan jeda.',
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _isSubmitting ? null : () => Navigator.of(context).pop(),
          style: TextButton.styleFrom(minimumSize: const Size(64, 48)),
          child: const Text('Batal'),
        ),
        FilledButton(
          key: const Key('execution-confirm'),
          onPressed: _isSubmitting
              ? null
              : () {
                  if (_pauseFormKey.currentState!.validate()) {
                    _doSubmit(v2Action: 'hold');
                  }
                },
          style: FilledButton.styleFrom(
            backgroundColor: AppColors.gold,
            foregroundColor: AppColors.isLight
                ? AppColors.textPrimary
                : AppColors.background,
            minimumSize: const Size(64, 48),
          ),
          child: const Text('Jeda'),
        ),
      ],
    );
  }

  Widget _submitButton() {
    final isDone = _status == 'done';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FilledButton.icon(
          key: Key('execution-${widget.action}'),
          onPressed: _isSubmitting
              ? null
              : () => _showConfirmation(v2Action: widget.action),
          icon: _isSubmitting
              ? SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: AppColors.background,
                  ),
                )
              : Icon(Icons.send, size: 20),
          label: Text(
            _isSubmitting
                ? 'Mengirim...'
                : widget.task.isV2
                ? (widget.action == 'hold' ? 'Jeda' : 'Selesaikan')
                : (isDone ? 'Submit Selesai' : 'Simpan & Lanjut Besok'),
            style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
          ),
          style: FilledButton.styleFrom(
            backgroundColor: isDone ? AppColors.statusDone : AppColors.gold,
            foregroundColor: AppColors.isLight
                ? AppColors.textPrimary
                : AppColors.background,
            padding: EdgeInsets.symmetric(vertical: 14),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(10),
            ),
          ),
        ),
      ],
    );
  }

  /// Show confirmation dialog before actually submitting.
  void _showConfirmation({String v2Action = 'finish'}) {
    final error = _validate(v2Action: v2Action);
    if (error != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(error, style: TextStyle(color: Colors.white)),
          backgroundColor: AppColors.isLight
              ? AppColors.statusLocked
              : Color.alphaBlend(
                  Colors.black.withValues(alpha: 0.2),
                  AppColors.statusLocked,
                ),
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    final startStr =
        '${_startTime.hour.toString().padLeft(2, '0')}:${_startTime.minute.toString().padLeft(2, '0')}';
    final finishDate = _selectedFinishAt.toIso8601String().split('T').first;
    final startDate = _sessionStartAt.toIso8601String().split('T').first;
    final finishStr =
        '${_finishTime.hour.toString().padLeft(2, '0')}:${_finishTime.minute.toString().padLeft(2, '0')}'
        '${finishDate == startDate ? '' : ' ($finishDate)'}';
    final breakdown = _workedHoursBreakdown();
    final effectiveStatus = widget.task.isV2
        ? _status
        : TaskExecutionFlowHelper.resolveSubmitStatus(
            selectedStatus: _status,
            progressPercent: _progressPercent,
          );

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.surfaceCard,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(color: AppColors.border),
        ),
        title: Text(
          widget.task.isV2
              ? (v2Action == 'hold'
                    ? 'Jeda pekerjaan?'
                    : 'Selesaikan sesi kerja?')
              : 'Konfirmasi Submit',
          style: TextStyle(
            color: AppColors.textPrimary,
            fontSize: 16,
            fontWeight: FontWeight.w600,
          ),
        ),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (widget.task.isV2) ...[
                Text(
                  v2Action == 'hold'
                      ? 'Sesi dijeda dan dapat dilanjutkan kembali.'
                      : 'Sesi kerja ditutup dengan progres yang diisi.',
                  style: TextStyle(color: AppColors.textPrimary, fontSize: 13),
                ),
                SizedBox(height: 12),
              ],
              Text(
                _isHeld
                    ? 'Tambahan waktu kerja: 0 menit'
                    : 'Waktu: $startStr - $finishStr',
                style: TextStyle(color: AppColors.textSecondary, fontSize: 13),
              ),
              if (_breakMinutes > 0)
                Text(
                  'Break: $_breakMinutes menit',
                  style: TextStyle(
                    color: AppColors.textSecondary,
                    fontSize: 13,
                  ),
                ),
              Text(
                widget.task.isV2
                    ? 'Progres: ${_formatPercent(_progressPercent)}%'
                    : 'Progress: ${_formatPercent(_progressPercent)}%  •  Status: ${_statusLabel(effectiveStatus)}',
                style: TextStyle(color: AppColors.textSecondary, fontSize: 13),
              ),
              Text(
                'Jam kerja: ${breakdown.totalWorkedHours.toStringAsFixed(2)}j  •  Normal ${breakdown.normalHours.toStringAsFixed(2)}j  •  OT ${breakdown.overtimeHours.toStringAsFixed(2)}j',
                style: TextStyle(color: AppColors.textSecondary, fontSize: 13),
              ),
              SizedBox(height: 12),
              Text(
                'Yakin data sudah benar?',
                style: TextStyle(color: AppColors.textPrimary, fontSize: 14),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text('Batal', style: TextStyle(color: AppColors.textMuted)),
          ),
          FilledButton(
            key: const Key('execution-confirm'),
            onPressed: () {
              Navigator.of(ctx).pop();
              _doSubmit(v2Action: v2Action);
            },
            style: FilledButton.styleFrom(
              backgroundColor: AppColors.gold,
              foregroundColor: AppColors.isLight
                  ? AppColors.textPrimary
                  : AppColors.background,
            ),
            child: Text(
              widget.task.isV2
                  ? (v2Action == 'hold' ? 'Jeda' : 'Selesaikan')
                  : 'Submit',
            ),
          ),
        ],
      ),
    );
  }

  void _doSubmit({String v2Action = 'finish'}) {
    if (!canPerformTaskAction(v2Action) ||
        (const {'pending', 'cancel'}.contains(_status) &&
            !canPerformTaskAction('cancel'))) {
      return;
    }
    if (_isSubmitting) return;
    setState(() => _isSubmitting = true);

    final effectiveStatus = widget.task.isV2
        ? _status
        : TaskExecutionFlowHelper.resolveSubmitStatus(
            selectedStatus: _status,
            progressPercent: _progressPercent,
          );
    final startDt = _sessionStartAt;
    final finishDt = _isHeld || v2Action == 'hold'
        ? DateTime.now()
        : _selectedFinishAt;

    final log = TaskExecutionLog(
      plandailyId: widget.task.plandailyId,
      startTime: TimeParser.formatIsoWithOffset(startDt),
      finishTime: TimeParser.formatIsoWithOffset(finishDt),
      breakDurationMinutes: _breakMinutes,
      progressPercent: _progressPercent,
      status: effectiveStatus,
      isV2: widget.task.isV2,
      v2Action: widget.task.isV2 ? v2Action : null,
      photoBefore: _photoBeforePath,
      photoProcess: _photoProcessPath,
      photoAfter: _photoAfterPath,
      dailyNotes: _notesController.text.trim().isNotEmpty
          ? _notesController.text.trim()
          : null,
    );

    widget.onSubmit(log);
    Navigator.of(context).pop();
  }
}

// ═══════════════════════════════════════════════════════════════
// Photo Slot Widget
// ═══════════════════════════════════════════════════════════════
class _PhotoSlot extends StatelessWidget {
  final String label;
  final String? imagePath;
  final bool isRequired;
  final VoidCallback onPick;
  final VoidCallback onRemove;

  const _PhotoSlot({
    required this.label,
    required this.imagePath,
    required this.isRequired,
    required this.onPick,
    required this.onRemove,
  });

  @override
  Widget build(BuildContext context) {
    final hasImage = imagePath != null;

    return Column(
      children: [
        GestureDetector(
          onTap: hasImage ? null : onPick,
          child: Container(
            height: 100,
            decoration: BoxDecoration(
              color: AppColors.surfaceInput,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: isRequired && !hasImage
                    ? AppColors.statusLocked.withValues(alpha: 0.5)
                    : hasImage
                    ? AppColors.statusDone.withValues(alpha: 0.4)
                    : AppColors.border,
                width: isRequired && !hasImage ? 1.5 : 1,
              ),
            ),
            child: hasImage
                ? Stack(
                    fit: StackFit.expand,
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(9),
                        child: Image.file(
                          File(imagePath!),
                          cacheWidth: 360,
                          cacheHeight: 360,
                          fit: BoxFit.cover,
                        ),
                      ),
                      Positioned(
                        top: 4,
                        right: 4,
                        child: GestureDetector(
                          onTap: onRemove,
                          child: Container(
                            padding: EdgeInsets.all(4),
                            decoration: BoxDecoration(
                              color: AppColors.background.withValues(
                                alpha: 0.7,
                              ),
                              shape: BoxShape.circle,
                            ),
                            child: Icon(
                              Icons.close,
                              size: 14,
                              color: AppColors.textPrimary,
                            ),
                          ),
                        ),
                      ),
                    ],
                  )
                : Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(
                        Icons.add_a_photo_outlined,
                        size: 24,
                        color: isRequired
                            ? AppColors.statusLocked.withValues(alpha: 0.7)
                            : AppColors.textDisabled,
                      ),
                      SizedBox(height: 4),
                      Text(
                        isRequired ? 'Wajib' : 'Opsional',
                        style: TextStyle(
                          fontSize: 9,
                          color: isRequired
                              ? AppColors.statusLocked.withValues(alpha: 0.7)
                              : AppColors.textDisabled,
                        ),
                      ),
                    ],
                  ),
          ),
        ),
        SizedBox(height: 6),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(
              label,
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w500,
                color: AppColors.textSecondary,
              ),
            ),
            if (isRequired) ...[
              SizedBox(width: 2),
              Text(
                '*',
                style: TextStyle(fontSize: 11, color: AppColors.statusLocked),
              ),
            ],
          ],
        ),
      ],
    );
  }
}

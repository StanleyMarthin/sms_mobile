/*
Tujuan: Input monitoring pada detail tugas dan form validasi dengan retry persisten.
Caller: TaskViewPage, JobPlanValidationPage, dan widget test.
Dependensi: JobPlanRepository, JobPlanVerificationStore, JobPlan entity.
Main Functions: JobPlanVerificationView.
Side Effects: Simpan command lokal sebelum POST; pertahankan payload pada retry.
*/
library;

import 'package:flutter/material.dart';
import 'package:sm_system/core/di/injection.dart';
import 'package:sm_system/core/session/session_manager.dart';
import 'package:sm_system/core/utils/time_parser.dart';

import '../../data/datasources/job_plan_verification_store.dart';
import '../../domain/entities/job_plan.dart';
import '../../domain/repositories/job_plan_repository.dart';
import '../utils/job_plan_command_feedback.dart';
import '../utils/job_plan_access.dart';
import 'job_plan_operational_browser.dart';

class JobPlanVerificationView extends StatefulWidget {
  const JobPlanVerificationView({
    super.key,
    this.initialPlans,
    this.planId,
    this.onVerified,
    this.repository,
    this.verificationStore,
    this.finalValidation = false,
  });

  final List<JobPlan>? initialPlans;
  final String? planId;
  final Future<void> Function()? onVerified;
  final JobPlanRepository? repository;
  final JobPlanVerificationStore? verificationStore;
  final bool finalValidation;

  @override
  State<JobPlanVerificationView> createState() =>
      _JobPlanVerificationViewState();
}

class _JobPlanVerificationViewState extends State<JobPlanVerificationView> {
  final _pending = <String, PendingJobPlanVerification>{};
  final _submitting = <String>{};
  final _saved = <String>{};
  final _reopenRequired = <String>{};
  final _failures = <String, String>{};
  late final JobPlanVerificationStore _store =
      widget.verificationStore ??
      JobPlanVerificationStore(
        sl.isRegistered<SessionManager>()
            ? sl<SessionManager>().employeeId ?? ''
            : '',
        operation: widget.finalValidation ? 'validation' : 'monitoring',
      );
  Future<JobPlan>? _singlePlan;
  bool _restored = false;
  Object? _restoreError;

  @override
  void initState() {
    super.initState();
    _restore();
  }

  JobPlanRepository get _repository =>
      widget.repository ?? sl<JobPlanRepository>();

  Future<void> _reloadSingle() async {
    if (!mounted) return;
    final future = _repository.getOperationalPlan(widget.planId!);
    setState(() {
      _singlePlan = future;
    });
    try {
      await future;
    } catch (_) {
      return;
    }
    if (mounted) await widget.onVerified?.call();
  }

  Future<void> _restore() async {
    try {
      final pending = await _store.load();
      if (!mounted) return;
      setState(() {
        _pending.addAll(pending);
        _restored = true;
        _restoreError = null;
      });
    } catch (error) {
      if (mounted) setState(() => _restoreError = error);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_restoreError != null) {
      return Center(
        child: TextButton(
          onPressed: _restore,
          child: const Text('Gagal memuat verifikasi tersimpan. Coba lagi'),
        ),
      );
    }
    if (!_restored) {
      return const Center(child: Text('Memuat verifikasi tersimpan...'));
    }
    if (widget.planId != null) {
      return FutureBuilder<JobPlan>(
        future: _singlePlan ??= _repository.getOperationalPlan(widget.planId!),
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return TextButton(
              onPressed: _reloadSingle,
              child: const Text('Gagal memuat input monitoring. Coba lagi'),
            );
          }
          final plan = snapshot.data;
          if (plan == null) return const Text('Memuat input monitoring...');
          if (plan.readOnly || !_isMonitorable(plan)) {
            return const Text('Monitoring tersedia setelah pekerjaan dimulai.');
          }
          return _action(context, plan, _reloadSingle);
        },
      );
    }
    return JobPlanOperationalBrowser(
      initialPlans: widget.initialPlans,
      repository: widget.repository,
      executionState: widget.finalValidation
          ? 'FINISHED_PENDING_VALIDATION'
          : null,
      emptyLabel: widget.finalValidation
          ? 'Tidak ada rencana yang menunggu validasi.'
          : 'Tidak ada rencana yang perlu dimonitor.',
      predicate: _isMonitorable,
      showMonitoringSummary: true,
      groupByDivision: true,
      actionBuilder: _action,
    );
  }

  Widget _action(
    BuildContext context,
    JobPlan plan,
    Future<void> Function() reload,
  ) {
    final session = sl.isRegistered<SessionManager>()
        ? sl<SessionManager>()
        : null;
    final canMutate =
        session != null &&
        JobPlanAccess.canMonitor(session) &&
        (plan.allowsAction(widget.finalValidation ? 'validate' : 'monitor') ||
            _pending.containsKey(plan.id));
    final reopened = plan.monitoringHistory.any(
      (entry) => (entry.progress ?? 0) > plan.progress,
    );
    final complete =
        !reopened &&
        (plan.monitoringHistory.length >= 3 ||
            plan.monitoringHistory.any(
              (entry) => (entry.progress ?? 0) >= 100,
            ));
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (_saved.contains(plan.id))
          Text(
            widget.finalValidation
                ? 'Validasi tersimpan.'
                : 'Monitoring tersimpan.',
            style: TextStyle(color: Theme.of(context).colorScheme.primary),
          ),
        if (widget.planId != null) ...[
          for (final entry in plan.monitoringHistory)
            Text(
              'Monitoring ${entry.sequence}: '
              '${_monitoringClock(entry.time)} '
              '(${entry.progress ?? 0}%)',
            ),
          if (_saved.contains(plan.id))
            Text(
              'Aktual ${plan.actualTimeLabel} • ${plan.accumulatedMinutes} menit • ${plan.progress}%',
            ),
        ],
        if (complete && !widget.finalValidation)
          const Text('Monitoring lengkap.'),
        if (_failures[plan.id] != null)
          Text(
            _failures[plan.id]!,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        if (canMutate &&
            (!complete ||
                widget.finalValidation ||
                _pending.containsKey(plan.id)))
          _MonitoringAction(
            plan: plan,
            finalValidation: widget.finalValidation,
            saved: _saved.contains(plan.id),
            pending: _pending.containsKey(plan.id),
            hasPending: () => _pending.containsKey(plan.id),
            mustReopen: () => _reopenRequired.contains(plan.id),
            submitting: _submitting.contains(plan.id),
            onRetry: () async {
              final error = await _verify(plan, 0, null, null);
              if (error == null || !_pending.containsKey(plan.id)) {
                await reload();
              }
            },
            onVerify:
                (
                  verifiedTotal,
                  progress,
                  note,
                  actualStart,
                  actualFinish,
                ) async {
                  final error = await _verify(
                    plan,
                    verifiedTotal,
                    progress,
                    note,
                    actualStart: actualStart,
                    actualFinish: actualFinish,
                  );
                  if (error == null || !_pending.containsKey(plan.id)) {
                    await reload();
                  }
                  return error;
                },
          ),
      ],
    );
  }

  String _monitoringClock(String? raw) {
    final date = DateTime.tryParse(raw ?? '')?.toLocal();
    if (date == null) return TimeParser.pickClock([raw], fallback: '-');
    return '${date.hour.toString().padLeft(2, '0')}:'
        '${date.minute.toString().padLeft(2, '0')}';
  }

  Future<String?> _verify(
    JobPlan plan,
    int verifiedTotal,
    int? progress,
    String? note, {
    String? actualStart,
    String? actualFinish,
  }) async {
    final repo = widget.repository ?? sl<JobPlanRepository>();
    final session = sl.isRegistered<SessionManager>()
        ? sl<SessionManager>()
        : null;
    if (session == null ||
        !JobPlanAccess.canMonitor(session) ||
        (!plan.allowsAction(widget.finalValidation ? 'validate' : 'monitor') &&
            !_pending.containsKey(plan.id))) {
      return 'Anda tidak memiliki izin untuk aksi ini.';
    }
    if (_submitting.contains(plan.id)) return 'Verifikasi masih dikirim.';
    final command = _pending.putIfAbsent(
      plan.id,
      () => PendingJobPlanVerification(
        metadata: CommandMetadata(
          commandId:
              'mobile-v2-${widget.finalValidation ? 'validate' : 'monitor'}-${plan.id}-${DateTime.now().microsecondsSinceEpoch}',
          expectedVersion: plan.version,
        ),
        verifiedTotal: verifiedTotal,
        progress: progress,
        note: note,
        actualStart: actualStart,
        actualFinish: actualFinish,
      ),
    );
    setState(() {
      _submitting.add(plan.id);
      _failures.remove(plan.id);
      _reopenRequired.remove(plan.id);
    });
    try {
      await _store.save(plan.id, command);
      if (widget.finalValidation) {
        await repo.validatePlan(
          planId: plan.id,
          metadata: command.metadata,
          verifiedTotalMinutes: command.verifiedTotal,
          progressSeen: command.progress,
          note: command.note,
        );
      } else {
        await repo.monitorPlan(
          planId: plan.id,
          metadata: command.metadata,
          verifiedTotalMinutes: command.verifiedTotal,
          progressSeen: command.progress,
          note: command.note,
          actualStart: command.actualStart,
          actualFinish: command.actualFinish,
        );
      }
      await _store.clear(plan.id);
      _pending.remove(plan.id);
      _saved.add(plan.id);
      if (mounted) setState(() {});
      return null;
    } catch (e) {
      Object failure = e;
      if (JobPlanCommandFeedback.monitoringRejectedBeforeCommit(e)) {
        try {
          await _store.clear(plan.id);
          _pending.remove(plan.id);
        } catch (storageError) {
          failure = storageError;
        }
      }
      final mustReopen =
          JobPlanCommandFeedback.shouldRefresh(failure) &&
          !_pending.containsKey(plan.id);
      if (mustReopen) _reopenRequired.add(plan.id);
      final message =
          JobPlanCommandFeedback.message(failure) +
          (mustReopen
              ? ' Tutup form dan buka kembali untuk meninjau data terbaru.'
              : '');
      _failures[plan.id] = message;
      if (mounted) setState(() {});
      return message;
    } finally {
      _submitting.remove(plan.id);
      if (mounted) setState(() {});
    }
  }

  bool _isMonitorable(JobPlan plan) {
    final executionState = (plan.executionState ?? '').toUpperCase();
    if (widget.finalValidation) {
      return executionState == 'FINISHED_PENDING_VALIDATION';
    }
    return plan.unverifiedMinutes > 0 ||
        executionState == 'RUNNING' ||
        executionState == 'HOLD' ||
        executionState == 'FINISHED_PENDING_VALIDATION' ||
        executionState == 'VALIDATED';
  }
}

class _MonitoringAction extends StatelessWidget {
  const _MonitoringAction({
    required this.plan,
    required this.onVerify,
    required this.pending,
    required this.onRetry,
    required this.submitting,
    required this.finalValidation,
    required this.saved,
    required this.hasPending,
    required this.mustReopen,
  });

  final JobPlan plan;
  final Future<String?> Function(int, int?, String?, String?, String?) onVerify;
  final bool saved;
  final bool Function() hasPending;
  final bool Function() mustReopen;
  final bool pending;
  final bool submitting;
  final bool finalValidation;
  final Future<void> Function() onRetry;

  @override
  Widget build(BuildContext context) {
    return FilledButton(
      onPressed: submitting
          ? null
          : pending
          ? onRetry
          : () => _openVerify(context),
      child: Text(
        submitting
            ? 'Mengirim verifikasi...'
            : pending
            ? 'Coba lagi verifikasi'
            : finalValidation
            ? 'Setujui validasi'
            : saved
            ? 'Monitoring berikutnya'
            : 'Input monitoring',
      ),
    );
  }

  Future<void> _openVerify(BuildContext context) => showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _MonitoringDialog(
      plan: plan,
      finalValidation: finalValidation,
      hasPending: hasPending,
      mustReopen: mustReopen,
      onVerify: onVerify,
    ),
  );
}

class _MonitoringDialog extends StatefulWidget {
  const _MonitoringDialog({
    required this.plan,
    required this.finalValidation,
    required this.hasPending,
    required this.mustReopen,
    required this.onVerify,
  });
  final JobPlan plan;
  final bool finalValidation;
  final bool Function() hasPending;
  final bool Function() mustReopen;
  final Future<String?> Function(int, int?, String?, String?, String?) onVerify;

  @override
  State<_MonitoringDialog> createState() => _MonitoringDialogState();
}

class _MonitoringDialogState extends State<_MonitoringDialog> {
  final _form = GlobalKey<FormState>();
  late final _total = TextEditingController(
    text: '${widget.plan.accumulatedMinutes}',
  );
  late final _progress = TextEditingController(text: '${widget.plan.progress}');
  final _note = TextEditingController();
  late final _originalStart = DateTime.tryParse(
    widget.plan.actualStart ?? '',
  )?.toLocal();
  late final _originalFinish = DateTime.tryParse(
    widget.plan.actualFinish ?? '',
  )?.toLocal();
  late DateTime? _start = _originalStart;
  late DateTime? _finish = _originalFinish;
  bool _editing = false;
  bool _saving = false;
  bool _retryOnly = false;
  bool _mustReopen = false;
  String? _error;

  bool get _canEdit =>
      !widget.finalValidation &&
      {
        'FINISHED_PENDING_VALIDATION',
        'VALIDATED',
      }.contains(widget.plan.executionState) &&
      _originalStart != null &&
      _originalFinish != null;
  bool get _timeChanged =>
      _start != _originalStart || _finish != _originalFinish;

  @override
  void dispose() {
    _total.dispose();
    _progress.dispose();
    _note.dispose();
    super.dispose();
  }

  Future<void> _pickTime(bool start) async {
    final initial = (start ? _start : _finish)!;
    final now = DateTime.now();
    final date = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(2000),
      lastDate: DateTime(now.year, now.month, now.day),
    );
    if (date == null || !mounted) return;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(initial),
      initialEntryMode: TimePickerEntryMode.input,
    );
    if (time == null || !mounted) return;
    setState(() {
      final value = DateTime(
        date.year,
        date.month,
        date.day,
        time.hour,
        time.minute,
        initial.second,
        initial.millisecond,
        initial.microsecond,
      );
      if (start) {
        _start = value;
      } else {
        _finish = value;
      }
      _total.text =
          '${widget.plan.accumulatedMinutes + (_finish!.difference(_originalFinish!).inSeconds - _start!.difference(_originalStart!).inSeconds) ~/ 60}';
    });
  }

  Widget _timeField(String label, DateTime value, bool start) => ListTile(
    contentPadding: EdgeInsets.zero,
    title: Text(label),
    subtitle: Text(
      '${value.day.toString().padLeft(2, '0')}/'
      '${value.month.toString().padLeft(2, '0')}/${value.year} '
      '${value.hour.toString().padLeft(2, '0')}:'
      '${value.minute.toString().padLeft(2, '0')}',
    ),
    trailing: const Icon(Icons.schedule_outlined),
    onTap: _saving || _retryOnly ? null : () => _pickTime(start),
  );

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_saving,
    child: AlertDialog(
      title: Text(
        widget.finalValidation ? 'Validasi durasi kerja' : 'Input monitoring',
      ),
      content: SingleChildScrollView(
        child: Form(
          key: _form,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Aktual terakhir: ${widget.plan.actualTimeLabel}',
                    ),
                  ),
                  if (_canEdit && !_editing && !_saving && !_retryOnly)
                    IconButton(
                      tooltip: 'Koreksi jam aktual',
                      icon: const Icon(Icons.edit_outlined),
                      onPressed: () => setState(() => _editing = true),
                    ),
                ],
              ),
              if (_editing) ...[
                _timeField('Mulai aktual', _start!, true),
                _timeField('Selesai aktual', _finish!, false),
              ],
              const SizedBox(height: 12),
              TextFormField(
                controller: _total,
                readOnly:
                    widget.finalValidation || _editing || _saving || _retryOnly,
                keyboardType: TextInputType.number,
                validator: (value) {
                  if (_timeChanged &&
                      (!_finish!.isAfter(_start!) ||
                          _finish!.isAfter(DateTime.now()))) {
                    return 'Jam selesai harus setelah mulai dan tidak melebihi sekarang.';
                  }
                  return int.tryParse(value ?? '') == null ||
                          int.parse(value!) < 0
                      ? 'Isi total menit yang valid.'
                      : null;
                },
                decoration: const InputDecoration(
                  labelText: 'Total menit terverifikasi',
                ),
              ),
              if (!widget.finalValidation)
                TextFormField(
                  controller: _progress,
                  readOnly: _saving || _retryOnly,
                  keyboardType: TextInputType.number,
                  validator: (value) {
                    if (value?.trim().isEmpty ?? true) return null;
                    final parsed = int.tryParse(value!);
                    return parsed == null || parsed < 0 || parsed > 100
                        ? 'Isi progres 0 sampai 100.'
                        : null;
                  },
                  decoration: const InputDecoration(labelText: 'Progres (%)'),
                ),
              TextFormField(
                controller: _note,
                readOnly: _saving || _retryOnly,
                validator: (value) {
                  if (value?.trim().isNotEmpty == true) return null;
                  if (_timeChanged) {
                    return 'Catatan wajib untuk koreksi jam aktual.';
                  }
                  if ((int.tryParse(_progress.text) ?? widget.plan.progress) <
                      widget.plan.progress) {
                    return 'Catatan wajib untuk koreksi progres.';
                  }
                  return null;
                },
                decoration: const InputDecoration(labelText: 'Catatan'),
              ),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text(
                    _error!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.pop(context),
          child: Text(_mustReopen ? 'Tutup' : 'Batal'),
        ),
        FilledButton(
          onPressed: _saving || _mustReopen
              ? null
              : () async {
                  if (!_form.currentState!.validate()) return;
                  setState(() {
                    _saving = true;
                    _error = null;
                  });
                  final error = await widget.onVerify(
                    int.parse(_total.text),
                    widget.finalValidation
                        ? null
                        : int.tryParse(_progress.text),
                    _note.text.trim(),
                    _timeChanged
                        ? TimeParser.formatIsoWithOffset(_start!)
                        : null,
                    _timeChanged
                        ? TimeParser.formatIsoWithOffset(_finish!)
                        : null,
                  );
                  if (!context.mounted) return;
                  if (error == null) {
                    setState(() => _saving = false);
                    Navigator.pop(context);
                  } else {
                    setState(() {
                      _saving = false;
                      _retryOnly = widget.hasPending();
                      _mustReopen = widget.mustReopen();
                      _error = error;
                    });
                  }
                },
          child: Text(
            _saving
                ? 'Mengirim verifikasi...'
                : _retryOnly
                ? 'Coba lagi verifikasi'
                : 'Kirim',
          ),
        ),
      ],
    ),
  );
}

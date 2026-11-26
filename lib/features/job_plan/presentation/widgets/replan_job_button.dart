/*
Tujuan: Membuka rencana baru untuk pekerjaan yang belum tuntas.
Caller: TaskCard dan ViewTaskCard.
Dependensi: JobPlanRepository, SessionManager, form Job Plan existing.
Main Functions: canReplanTask, ReplanJobButton.
Side Effects: Membaca plan terbaru dan membuka form draft; tidak mengubah aktual lama.
*/
import 'package:flutter/material.dart';
import '../../../../core/di/injection.dart';
import '../../../../core/errors/error_message.dart';
import '../../../../core/session/session_manager.dart';
import '../../domain/repositories/job_plan_repository.dart';
import '../pages/job_plan_page.dart';
import '../utils/job_plan_access.dart';

bool canReplanTask({
  required num progress,
  required String status,
  required bool isRunning,
  String? executionState,
  String? approvalState,
}) {
  final result = status
      .trim()
      .toUpperCase()
      .replaceAll('_', '')
      .replaceAll(' ', '');
  final execution = executionState?.trim().toUpperCase() ?? '';
  final approval = approvalState?.trim().toUpperCase() ?? '';
  return progress.isFinite &&
      progress >= 0 &&
      progress < 100 &&
      !isRunning &&
      !{'DONE', 'READYQC', 'QCREADY', 'COMPLETED'}.contains(result) &&
      (approval.isEmpty || approval == 'APPROVED') &&
      (execution.isNotEmpty
          ? {
              'HOLD',
              'FINISHED_PENDING_VALIDATION',
              'VALIDATED',
            }.contains(execution)
          : {
              'OP',
              'ONPROGRESS',
              'PROSES',
              'PENDING',
              'CANCEL',
              'HOLD',
            }.contains(result));
}

class ReplanJobButton extends StatefulWidget {
  const ReplanJobButton({
    super.key,
    required this.planId,
    required this.progress,
    required this.status,
    required this.isRunning,
    this.executionState,
    this.approvalState,
  });
  final String planId;
  final num progress;
  final String status;
  final bool isRunning;
  final String? executionState;
  final String? approvalState;
  @override
  State<ReplanJobButton> createState() => _ReplanJobButtonState();
}

class _ReplanJobButtonState extends State<ReplanJobButton> {
  bool _opening = false;

  Future<void> _open() async {
    if (_opening) return;
    setState(() => _opening = true);
    try {
      final plan = await sl<JobPlanRepository>().getOperationalPlan(
        widget.planId,
      );
      if (!mounted) return;
      if (plan.coreId.trim().isEmpty ||
          !canReplanTask(
            progress: plan.progress,
            status: plan.status,
            isRunning: plan.executionState?.trim().toUpperCase() == 'RUNNING',
            executionState: plan.executionState,
            approvalState: plan.approvalState,
          )) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Pekerjaan ini sudah selesai atau sedang berjalan. Muat ulang daftar tugas.',
            ),
          ),
        );
        return;
      }
      await openReplanJobForm(context, plan: plan);
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              friendlyMessage(
                error,
                fallback: 'Rencana belum bisa dibuka. Coba lagi.',
              ),
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!sl.isRegistered<SessionManager>() ||
        widget.planId.trim().isEmpty ||
        !canReplanTask(
          progress: widget.progress,
          status: widget.status,
          isRunning: widget.isRunning,
          executionState: widget.executionState,
          approvalState: widget.approvalState,
        )) {
      return const SizedBox.shrink();
    }
    final session = sl<SessionManager>();
    if (!JobPlanAccess.canCreate(session) &&
        !JobPlanAccess.canRequestSupplemental(session)) {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: OutlinedButton.icon(
        onPressed: _opening ? null : _open,
        style: OutlinedButton.styleFrom(minimumSize: const Size(48, 48)),
        icon: const Icon(Icons.event_repeat_outlined, size: 18),
        label: Text(_opening ? 'Membuka…' : 'Rencanakan lagi'),
      ),
    );
  }
}

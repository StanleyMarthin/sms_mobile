/*
Tujuan: Halaman final labor validation Job Plan.
Caller: Router /plans/validation dan widget test.
Dependensi: JobPlanRepository, CommandMetadata, JobPlan entity.
Main Functions: JobPlanValidationPage.
Side Effects: HTTP POST validate saat PASS dikirim.
*/
library;

import 'package:flutter/material.dart';
import 'package:sm_system/core/di/injection.dart';

import '../../domain/entities/job_plan.dart';
import '../../domain/repositories/job_plan_repository.dart';
import '../utils/job_plan_command_feedback.dart';
import '../widgets/job_plan_operational_browser.dart';

class JobPlanValidationPage extends StatefulWidget {
  const JobPlanValidationPage({super.key, this.initialPlans, this.repository});

  final List<JobPlan>? initialPlans;
  final JobPlanRepository? repository;

  @override
  State<JobPlanValidationPage> createState() => _JobPlanValidationPageState();
}

class _JobPlanValidationPageState extends State<JobPlanValidationPage> {
  @override
  Widget build(BuildContext context) {
    return JobPlanOperationalBrowser(
      initialPlans: widget.initialPlans,
      repository: widget.repository,
      executionState: 'FINISHED_PENDING_VALIDATION',
      emptyLabel: 'Tidak ada rencana yang menunggu validasi.',
      predicate: (plan) => plan.executionState == 'FINISHED_PENDING_VALIDATION',
      actionBuilder: (context, plan, reload) => _ValidationAction(
        plan: plan,
        onPass: (note) async {
          await _pass(plan, note);
          await reload();
        },
      ),
    );
  }

  Future<void> _pass(JobPlan plan, String? note) async {
    final repo = widget.repository ?? sl<JobPlanRepository>();
    try {
      await repo.validatePlan(
        planId: plan.id,
        metadata: CommandMetadata(
          commandId:
              'mobile-v2-validate-${plan.id}-${DateTime.now().microsecondsSinceEpoch}',
          expectedVersion: plan.version,
        ),
        verifiedTotalMinutes: plan.accumulatedMinutes,
        progressSeen: 100,
        note: note,
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(JobPlanCommandFeedback.message(e))),
      );
    }
  }
}

class _ValidationAction extends StatelessWidget {
  const _ValidationAction({required this.plan, required this.onPass});

  final JobPlan plan;
  final Future<void> Function(String? note) onPass;

  @override
  Widget build(BuildContext context) {
    return FilledButton(
      onPressed: () => _openPass(context),
      child: const Text('Setujui validasi'),
    );
  }

  Future<void> _openPass(BuildContext context) async {
    final note = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Final Validation'),
        content: TextField(
          controller: note,
          decoration: const InputDecoration(labelText: 'Note'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Batal'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Kirim'),
          ),
        ],
      ),
    );
    if (ok == true) await onPass(note.text.trim());
  }
}

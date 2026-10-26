/*
Tujuan: Halaman monitoring KD/QA Job Plan.
Caller: Router /plans/monitoring dan widget test.
Dependensi: JobPlanRepository, CommandMetadata, JobPlan entity.
Main Functions: JobPlanMonitoringPage.
Side Effects: HTTP POST monitor saat VERIFY dikirim.
*/
library;

import 'package:flutter/material.dart';
import 'package:sm_system/core/di/injection.dart';

import '../../domain/entities/job_plan.dart';
import '../../domain/repositories/job_plan_repository.dart';
import '../utils/job_plan_command_feedback.dart';
import '../widgets/job_plan_operational_browser.dart';

class JobPlanMonitoringPage extends StatefulWidget {
  const JobPlanMonitoringPage({super.key, this.initialPlans, this.repository});

  final List<JobPlan>? initialPlans;
  final JobPlanRepository? repository;

  @override
  State<JobPlanMonitoringPage> createState() => _JobPlanMonitoringPageState();
}

class _JobPlanMonitoringPageState extends State<JobPlanMonitoringPage> {
  @override
  Widget build(BuildContext context) {
    return JobPlanOperationalBrowser(
      initialPlans: widget.initialPlans,
      repository: widget.repository,
      emptyLabel: 'Tidak ada rencana yang perlu dimonitor.',
      predicate: _isMonitorable,
      showMonitoringSummary: true,
      actionBuilder: (context, plan, reload) => _MonitoringAction(
        plan: plan,
        onVerify: (verifiedTotal, progress, note) async {
          await _verify(plan, verifiedTotal, progress, note);
          await reload();
        },
      ),
    );
  }

  Future<void> _verify(
    JobPlan plan,
    int verifiedTotal,
    int? progress,
    String? note,
  ) async {
    final repo = widget.repository ?? sl<JobPlanRepository>();
    try {
      await repo.monitorPlan(
        planId: plan.id,
        metadata: CommandMetadata(
          commandId:
              'mobile-v2-monitor-${plan.id}-${DateTime.now().microsecondsSinceEpoch}',
          expectedVersion: plan.version,
        ),
        verifiedTotalMinutes: verifiedTotal,
        progressSeen: progress,
        note: note,
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(JobPlanCommandFeedback.message(e))),
      );
    }
  }

  bool _isMonitorable(JobPlan plan) {
    final executionState = (plan.executionState ?? '').toUpperCase();
    return plan.unverifiedMinutes > 0 ||
        executionState == 'RUNNING' ||
        executionState == 'HOLD' ||
        executionState == 'FINISHED_PENDING_VALIDATION';
  }
}

class _MonitoringAction extends StatelessWidget {
  const _MonitoringAction({required this.plan, required this.onVerify});

  final JobPlan plan;
  final Future<void> Function(int, int?, String?) onVerify;

  @override
  Widget build(BuildContext context) {
    return FilledButton(
      onPressed: () => _openVerify(context),
      child: const Text('Verifikasi monitoring'),
    );
  }

  Future<void> _openVerify(BuildContext context) async {
    final total = TextEditingController(text: '${plan.verifiedMinutes}');
    final progress = TextEditingController();
    final note = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Verify'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: total,
              decoration: const InputDecoration(
                labelText: 'Verified Total Minutes',
              ),
            ),
            TextField(
              controller: progress,
              decoration: const InputDecoration(labelText: 'Progress'),
            ),
            TextField(
              controller: note,
              decoration: const InputDecoration(labelText: 'Note'),
            ),
          ],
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
    if (ok == true) {
      await onVerify(
        int.tryParse(total.text) ?? plan.verifiedMinutes,
        int.tryParse(progress.text),
        note.text.trim(),
      );
    }
  }
}

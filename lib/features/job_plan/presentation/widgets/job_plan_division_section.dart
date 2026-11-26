/*
Tujuan: Bagian divisi yang dapat dibuka untuk antrean approval dan monitoring.
Caller: JobPlanPage dan JobPlanOperationalBrowser.
Dependensi: Material, JobPlanDivisionGroup.
Main Functions: JobPlanDivisionSection.
Side Effects: Menyimpan keadaan buka/tutup dalam PageStorage.
*/
library;

import 'package:flutter/material.dart';
import '../../domain/entities/job_plan.dart';
import '../utils/job_plan_division_helper.dart';

class JobPlanDivisionSection extends StatelessWidget {
  const JobPlanDivisionSection({
    super.key,
    required this.group,
    required this.itemBuilder,
    this.initiallyExpanded = false,
  });

  final JobPlanDivisionGroup group;
  final Widget Function(JobPlan plan) itemBuilder;
  final bool initiallyExpanded;

  @override
  Widget build(BuildContext context) => ExpansionTile(
    key: PageStorageKey('division-${group.id}'),
    initiallyExpanded: initiallyExpanded,
    textColor: Theme.of(context).colorScheme.onSurface,
    collapsedTextColor: Theme.of(context).colorScheme.onSurface,
    iconColor: Theme.of(context).colorScheme.onSurface,
    collapsedIconColor: Theme.of(context).colorScheme.onSurface,
    tilePadding: const EdgeInsets.symmetric(horizontal: 4),
    childrenPadding: const EdgeInsets.only(bottom: 12),
    title: Text(group.label),
    subtitle: Text('${group.plans.length} rencana dalam divisi'),
    children: [
      for (final plan in group.plans)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: itemBuilder(plan),
        ),
    ],
  );
}

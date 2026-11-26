/*
Tujuan: Kelompok divisi dan pemuatan seluruh halaman untuk antrean Job Plan.
Caller: Monitoring browser dan tab Approval Plan.
Dependensi: JobPlan.
Main Functions: groupJobPlansByDivision, loadJobPlanPages.
Side Effects: Callback repository membaca API per halaman.
*/
library;

import '../../domain/entities/job_plan.dart';

class JobPlanDivisionGroup {
  const JobPlanDivisionGroup(this.id, this.label, this.plans);
  final String id;
  final String label;
  final List<JobPlan> plans;
}

List<JobPlanDivisionGroup> groupJobPlansByDivision(List<JobPlan> plans) {
  final grouped = <String, List<JobPlan>>{};
  for (final plan in plans) {
    final id = plan.divisionId?.trim() ?? '';
    final key = id.isNotEmpty ? id : plan.assignedDivision.trim();
    grouped.putIfAbsent(key, () => []).add(plan);
  }
  final groups = grouped.entries.map((entry) {
    final name = entry.value.first.assignedDivision.trim();
    return JobPlanDivisionGroup(
      entry.key,
      name.isNotEmpty
          ? name
          : entry.key.isEmpty
          ? 'Divisi belum tersedia'
          : 'Divisi ${entry.key}',
      entry.value,
    );
  }).toList();
  groups.sort((a, b) => a.label.compareTo(b.label));
  return groups;
}

Future<List<JobPlan>> loadJobPlanPages(
  Future<List<JobPlan>> Function(int page, int limit) load,
) async {
  const limit = 200;
  final byId = <String, JobPlan>{};
  for (var page = 1; ; page++) {
    final rows = await load(page, limit);
    final before = byId.length;
    for (final row in rows) {
      byId[row.id] = row;
    }
    if (rows.isEmpty || byId.length == before) return byId.values.toList();
  }
}

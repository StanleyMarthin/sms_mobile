/*
Tujuan: Browser mobile read-only untuk Job Actual, Monitoring, dan Validasi Job Plan.
Caller: JobPlanVerificationView, JobPlanValidationPage, dan halaman operasional terkait.
Dependensi: JobPlanRepository, JobPlan entity/options.
Main Functions: JobPlanOperationalBrowser.
Side Effects: HTTP GET list operational plan melalui repository saat initialPlans tidak diberikan.
*/
library;

import 'package:flutter/material.dart';
import 'package:sm_system/core/di/injection.dart';

import '../../domain/entities/job_plan.dart';
import '../../domain/entities/job_plan_options.dart';
import '../../domain/repositories/job_plan_repository.dart';
import '../utils/job_plan_division_helper.dart';
import 'job_plan_division_section.dart';

typedef JobPlanPredicate = bool Function(JobPlan plan);
typedef JobPlanActionBuilder =
    Widget Function(
      BuildContext context,
      JobPlan plan,
      Future<void> Function() reload,
    );

class JobPlanOperationalBrowser extends StatefulWidget {
  const JobPlanOperationalBrowser({
    super.key,
    required this.emptyLabel,
    required this.predicate,
    required this.actionBuilder,
    this.initialPlans,
    this.repository,
    this.executionState,
    this.showMonitoringSummary = false,
    this.groupByDivision = false,
    this.compactFilters = false,
  });

  final List<JobPlan>? initialPlans;
  final JobPlanRepository? repository;
  final String? executionState;
  final String emptyLabel;
  final JobPlanPredicate predicate;
  final JobPlanActionBuilder actionBuilder;
  final bool showMonitoringSummary;
  final bool groupByDivision;
  final bool compactFilters;

  @override
  State<JobPlanOperationalBrowser> createState() =>
      _JobPlanOperationalBrowserState();
}

class _JobPlanOperationalBrowserState extends State<JobPlanOperationalBrowser> {
  late final JobPlanRepository _repository =
      widget.repository ?? sl<JobPlanRepository>();
  late DateTime _date = _initialDate();
  bool _filtersVisible = false;
  String? _divisionId;
  String? _unitId;
  String? _employeeId;
  late Future<List<JobPlan>> _future = _load();

  DateTime _initialDate() {
    final first = widget.initialPlans?.isNotEmpty == true
        ? widget.initialPlans!.first.resolvedTaskDate
        : '';
    return DateTime.tryParse(first) ?? DateTime.now();
  }

  Future<List<JobPlan>> _load() {
    if (widget.initialPlans != null) return Future.value(widget.initialPlans!);
    return loadJobPlanPages(
      (page, limit) => _repository.listOperationalPlans(
        date: _dateString(_date),
        executionState: widget.executionState,
        page: page,
        limit: limit,
      ),
    );
  }

  Future<void> _reload() async {
    setState(() {
      _future = _load();
    });
    await _future;
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<List<JobPlan>>(
      future: _future,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return Center(
            child: TextButton(
              onPressed: _reload,
              child: const Text('Gagal memuat data. Coba lagi'),
            ),
          );
        }
        if (!snapshot.hasData) {
          return const Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                CircularProgressIndicator(),
                SizedBox(height: 12),
                Text('Memuat rencana kerja...'),
              ],
            ),
          );
        }

        final candidates = snapshot.data!.where(widget.predicate).toList();
        final visiblePlans = _applyLocalFilters(candidates);
        final options = _optionsFromPlans(candidates);
        final groups = groupJobPlansByDivision(visiblePlans);

        return RefreshIndicator(
          onRefresh: _reload,
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 24),
            children: [
              if (widget.compactFilters)
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _dateString(_date),
                            style: Theme.of(context).textTheme.bodyMedium,
                          ),
                          Text(
                            '${visiblePlans.length} rencana',
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ),
                    IconButton.outlined(
                      tooltip: 'Filter pengajuan',
                      isSelected: _filtersVisible,
                      onPressed: () =>
                          setState(() => _filtersVisible = !_filtersVisible),
                      style: IconButton.styleFrom(
                        minimumSize: const Size(44, 44),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                      icon: const Icon(Icons.tune_rounded, size: 20),
                    ),
                  ],
                ),
              if (!widget.compactFilters || _filtersVisible)
                _JobPlanOperationalFilters(
                  date: _date,
                  divisions: options.divisions,
                  units: options.units,
                  employees: options.employees,
                  divisionId: _divisionId,
                  unitId: _unitId,
                  employeeId: _employeeId,
                  onDateChanged: (date) {
                    setState(() {
                      _date = date;
                      _divisionId = null;
                      _unitId = null;
                      _employeeId = null;
                      _future = _load();
                    });
                  },
                  onDivisionChanged: (id) {
                    setState(() {
                      _divisionId = id;
                      _unitId = null;
                      _employeeId = null;
                    });
                  },
                  onUnitChanged: (id) => setState(() {
                    _unitId = id;
                    _employeeId = null;
                  }),
                  onEmployeeChanged: (id) => setState(() => _employeeId = id),
                ),
              if (!widget.compactFilters) const SizedBox(height: 12),
              if (!widget.compactFilters)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: Text(
                    '${visiblePlans.length} rencana',
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
                ),
              const SizedBox(height: 8),
              if (visiblePlans.isEmpty)
                SizedBox(
                  height: 160,
                  child: Center(child: Text(widget.emptyLabel)),
                )
              else if (widget.groupByDivision)
                for (final group in groups)
                  JobPlanDivisionSection(
                    key: ValueKey('division-${group.id}'),
                    group: group,
                    initiallyExpanded: groups.length == 1,
                    itemBuilder: (plan) => _JobPlanOperationalCard(
                      plan: plan,
                      showMonitoringSummary: widget.showMonitoringSummary,
                      action: widget.actionBuilder(context, plan, _reload),
                    ),
                  )
              else
                for (var i = 0; i < visiblePlans.length; i++) ...[
                  _JobPlanOperationalCard(
                    plan: visiblePlans[i],
                    showMonitoringSummary: widget.showMonitoringSummary,
                    action: widget.actionBuilder(
                      context,
                      visiblePlans[i],
                      _reload,
                    ),
                  ),
                  if (i < visiblePlans.length - 1) const SizedBox(height: 8),
                ],
            ],
          ),
        );
      },
    );
  }

  List<JobPlan> _applyLocalFilters(List<JobPlan> plans) {
    return plans.where((plan) {
      if (_dateString(_date) != plan.resolvedTaskDate) return false;
      if (_divisionId != null && !_matchesDivision(plan, _divisionId!)) {
        return false;
      }
      if (_unitId != null && plan.unitId != _unitId && plan.carId != _unitId) {
        return false;
      }
      if (_employeeId != null && plan.resolvedEmployeeId != _employeeId) {
        return false;
      }
      return true;
    }).toList();
  }

  JobPlanOptions _optionsFromPlans(List<JobPlan> plans) {
    final selectedDivision = _divisionId;
    final selectedUnit = _unitId;
    return JobPlanOptions(
      divisions: _uniqueOptions(
        plans,
        idOf: (plan) => _optionId(plan.divisionId, plan.assignedDivision),
        labelOf: (plan) => plan.assignedDivision,
      ),
      units: _uniqueOptions(
        plans.where(
          (plan) =>
              selectedDivision == null ||
              _matchesDivision(plan, selectedDivision),
        ),
        idOf: (plan) => _optionId(plan.unitId, plan.carId),
        labelOf: (plan) => plan.unitName,
      ),
      employees: _uniqueOptions(
        plans.where((plan) {
          final divisionOk =
              selectedDivision == null ||
              _matchesDivision(plan, selectedDivision);
          final unitOk =
              selectedUnit == null ||
              plan.unitId == selectedUnit ||
              plan.carId == selectedUnit;
          return divisionOk && unitOk;
        }),
        idOf: (plan) => plan.resolvedEmployeeId,
        labelOf: (plan) => plan.resolvedEmployeeName,
      ),
    );
  }

  bool _matchesDivision(JobPlan plan, String value) =>
      plan.divisionId == value || plan.assignedDivision == value;

  List<JobPlanOption> _uniqueOptions(
    Iterable<JobPlan> plans, {
    required String Function(JobPlan) idOf,
    required String Function(JobPlan) labelOf,
  }) {
    final byId = <String, JobPlanOption>{};
    for (final plan in plans) {
      final id = idOf(plan).trim();
      if (id.isEmpty) continue;
      byId[id] = JobPlanOption(
        id: id,
        label: _fallbackLabel(labelOf(plan), id),
      );
    }
    final values = byId.values.toList();
    values.sort((a, b) => a.label.compareTo(b.label));
    return values;
  }

  String _optionId(String? preferred, String fallback) {
    final text = preferred?.trim() ?? '';
    return text.isNotEmpty ? text : fallback.trim();
  }

  String _fallbackLabel(String preferred, String fallback) {
    final text = preferred.trim();
    return text.isNotEmpty ? text : fallback;
  }
}

class _JobPlanOperationalCard extends StatelessWidget {
  const _JobPlanOperationalCard({
    required this.plan,
    required this.action,
    required this.showMonitoringSummary,
  });

  final JobPlan plan;
  final Widget action;
  final bool showMonitoringSummary;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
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
                        plan.unitName,
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '${plan.assignedDivision} · ${plan.resolvedEmployeeName}',
                        style: theme.textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                _StatusPill(label: _executionLabel(plan.executionState)),
              ],
            ),
            const SizedBox(height: 12),
            _InfoLine(label: 'Panel', value: plan.panelName),
            _InfoLine(label: 'Jobdesc', value: plan.resolvedCountdownName),
            if (plan.note.trim().isNotEmpty)
              _InfoLine(label: 'Instruksi', value: plan.note),
            if (showMonitoringSummary) ...[
              _InfoLine(label: 'Progres', value: '${plan.progress}%'),
              if (plan.executionNote?.trim().isNotEmpty == true)
                _InfoLine(
                  label: 'Catatan pelaksana',
                  value: plan.executionNote!,
                ),
              for (var i = 0; i < plan.executionSegments.length; i++)
                _InfoLine(
                  label: 'Sesi ${i + 1}',
                  value: _segmentLabel(plan.executionSegments[i]),
                ),
              if (plan.activeSegmentStartedAt?.isNotEmpty == true)
                _InfoLine(
                  label: 'Sesi berjalan',
                  value:
                      'Mulai ${_executionClock(plan.activeSegmentStartedAt!)}',
                ),
            ],
            if (showMonitoringSummary)
              for (final item in _monitoringSummaries(plan))
                _InfoLine(label: item.label, value: item.value),
            const SizedBox(height: 10),
            Wrap(
              spacing: 12,
              runSpacing: 6,
              children: [
                _MetricText(label: 'Plan', value: plan.scheduleTimeLabel),
                _MetricText(label: 'Aktual', value: plan.actualTimeLabel),
                _MetricText(
                  label: 'Durasi',
                  value: _hours(plan.accumulatedMinutes),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 12,
              runSpacing: 6,
              children: [
                _MetricText(
                  label: 'Terverifikasi',
                  value: _hours(plan.verifiedMinutes),
                ),
                _MetricText(
                  label: 'Belum diverifikasi',
                  value: _hours(plan.unverifiedMinutes),
                ),
              ],
            ),
            const SizedBox(height: 12),
            SizedBox(width: double.infinity, child: action),
          ],
        ),
      ),
    );
  }
}

String _executionClock(String value) {
  final parsed = DateTime.tryParse(value)?.toLocal();
  if (parsed == null) return _clockLabel(value);
  return '${parsed.hour.toString().padLeft(2, '0')}:${parsed.minute.toString().padLeft(2, '0')}';
}

String _segmentLabel(JobPlanExecutionSegment segment) {
  final reason = switch (segment.closeReason.toUpperCase()) {
    'HOLD' => 'Ditunda',
    'FINISH' => 'Sesi diselesaikan',
    _ => segment.closeReason,
  };
  return '${_executionClock(segment.startedAt)} - ${_executionClock(segment.finishedAt)} | ${segment.workedMinutes} menit | $reason';
}

List<_MonitoringSummary> _monitoringSummaries(JobPlan plan) {
  if (plan.monitoringHistory.isNotEmpty) {
    return plan.monitoringHistory.take(3).map((item) {
      return _MonitoringSummary(
        'Monitoring ${item.sequence}',
        '${_clockLabel(item.time)} (${(item.progress ?? 0).clamp(0, 100)}%)',
      );
    }).toList();
  }
  if (plan.accumulatedMinutes <= 0) return const [];
  return [
    _MonitoringSummary(
      'Monitoring 1',
      '${_fallbackMonitoringTime(plan)} (${plan.progress.clamp(0, 100)}%)',
    ),
  ];
}

String _clockLabel(String? value) {
  final text = value?.trim() ?? '';
  if (text.isEmpty || text == '-') return '-';
  final parsed = DateTime.tryParse(text)?.toLocal();
  if (parsed != null) return _executionClock(text);
  if (text.contains('T')) {
    final time = text.split('T').last;
    return time.length >= 5 ? time.substring(0, 5) : time;
  }
  return text.length >= 5 ? text.substring(0, 5) : text;
}

String _fallbackMonitoringTime(JobPlan plan) {
  final actual = plan.actualTimeLabel;
  if (actual == '-') return '-';
  final parts = actual.split(' - ');
  return parts.length > 1 ? parts.last : actual;
}

class _MonitoringSummary {
  const _MonitoringSummary(this.label, this.value);

  final String label;
  final String value;
}

class _JobPlanOperationalFilters extends StatelessWidget {
  const _JobPlanOperationalFilters({
    required this.date,
    required this.divisions,
    required this.units,
    required this.employees,
    required this.divisionId,
    required this.unitId,
    required this.employeeId,
    required this.onDateChanged,
    required this.onDivisionChanged,
    required this.onUnitChanged,
    required this.onEmployeeChanged,
  });

  final DateTime date;
  final List<JobPlanOption> divisions;
  final List<JobPlanOption> units;
  final List<JobPlanOption> employees;
  final String? divisionId;
  final String? unitId;
  final String? employeeId;
  final ValueChanged<DateTime> onDateChanged;
  final ValueChanged<String?> onDivisionChanged;
  final ValueChanged<String?> onUnitChanged;
  final ValueChanged<String?> onEmployeeChanged;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          children: [
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Tanggal'),
              subtitle: Text(_dateString(date)),
              trailing: const Icon(Icons.calendar_today_outlined),
              onTap: () async {
                final picked = await showDatePicker(
                  context: context,
                  initialDate: date,
                  firstDate: DateTime(2020),
                  lastDate: DateTime(2035),
                );
                if (picked != null) onDateChanged(picked);
              },
            ),
            const SizedBox(height: 8),
            _optionDropdown(
              label: 'Divisi',
              value: divisionId,
              options: divisions,
              emptyLabel: 'Semua divisi',
              onChanged: onDivisionChanged,
            ),
            const SizedBox(height: 8),
            _optionDropdown(
              label: 'Unit',
              value: unitId,
              options: units,
              emptyLabel: 'Semua unit',
              onChanged: onUnitChanged,
            ),
            const SizedBox(height: 8),
            _optionDropdown(
              label: 'PIC',
              value: employeeId,
              options: employees,
              emptyLabel: 'Semua PIC',
              onChanged: onEmployeeChanged,
            ),
          ],
        ),
      ),
    );
  }

  Widget _optionDropdown({
    required String label,
    required String? value,
    required List<JobPlanOption> options,
    required String emptyLabel,
    required ValueChanged<String?> onChanged,
  }) {
    final ids = options.map((item) => item.id).toSet();
    final selected = ids.contains(value) ? value : '';
    return DropdownButtonFormField<String>(
      key: ValueKey('$label:$selected:${options.length}'),
      initialValue: selected,
      isExpanded: true,
      decoration: InputDecoration(labelText: label),
      items: [
        DropdownMenuItem(value: '', child: Text(emptyLabel)),
        for (final item in options)
          DropdownMenuItem(value: item.id, child: Text(item.label)),
      ],
      onChanged: (id) => onChanged(_emptyAsNull(id)),
    );
  }
}

class _InfoLine extends StatelessWidget {
  const _InfoLine({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final displayValue = value.trim().isEmpty ? '-' : value;
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Text(
        '$label: $displayValue',
        style: Theme.of(
          context,
        ).textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
      ),
    );
  }
}

class _MetricText extends StatelessWidget {
  const _MetricText({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Text('$label: $value', style: Theme.of(context).textTheme.bodySmall);
  }
}

class _StatusPill extends StatelessWidget {
  const _StatusPill({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.onSurface;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        border: Border.all(color: color.withValues(alpha: 0.6)),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        label,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(color: color),
      ),
    );
  }
}

String _executionLabel(String? value) {
  switch ((value ?? '').toUpperCase()) {
    case 'RUNNING':
      return 'Berjalan';
    case 'HOLD':
      return 'Tertunda';
    case 'FINISHED_PENDING_VALIDATION':
      return 'Menunggu validasi';
    case 'VALIDATED':
      return 'Selesai QC';
    case 'NOT_STARTED':
      return 'Plan';
    default:
      return 'Plan';
  }
}

String _hours(int minutes) {
  if (minutes <= 0) return '0 jam';
  final hours = minutes ~/ 60;
  final rest = minutes % 60;
  if (hours == 0) return '$rest menit';
  return rest == 0 ? '$hours jam' : '$hours jam $rest menit';
}

String _dateString(DateTime date) =>
    '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';

String? _emptyAsNull(String? value) {
  final text = value?.trim() ?? '';
  return text.isEmpty ? null : text;
}

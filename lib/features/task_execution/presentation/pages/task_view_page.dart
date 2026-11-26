/*
Tujuan: Menampilkan detail tugas management dengan input monitoring langsung.
Caller: TasksPage dan drilldown task section/unit management.
Dependensi: TaskViewBloc, SessionManager, RBAC, JobPlanVerificationView, MechanicTaskPage.
Main Functions: build, _buildTaskActionArea, _openSelfExecutionFlow, _showCheckpointReviewDialog.
Side Effects: Load task management dan command monitoring; riwayat checkpoint lama hanya dibaca.
*/
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../../core/auth/rbac.dart';
import '../../../job_plan/presentation/widgets/job_plan_verification_view.dart';
import '../../../job_plan/presentation/widgets/supplemental_job_plan_button.dart';
import '../../../../core/constants/app_colors.dart';
import '../../../../core/di/injection.dart';
import '../../../../core/session/session_manager.dart';
import '../../domain/entities/task_filter.dart';
import '../../domain/entities/view_task_entity.dart';
import '../bloc/task_view/task_view_bloc.dart';
import '../bloc/task_view/task_view_event.dart';
import '../bloc/task_view/task_view_state.dart';
import '../widgets/date_filter_bar.dart';
import '../widgets/view_task_card.dart';
import 'mechanic_task_page.dart';

/// Management task page — displays task list for a specific [TaskType].
///
/// Creates its own [BlocProvider]<[TaskViewBloc]> internally.
/// Used as a direct tab content in the management dashboard — one
/// instance per task type (Harian / Lembur / Plan).
///
/// Roles: OP sees own tasks, KD sees division, ADV/PM sees all.
class TaskViewPage extends StatelessWidget {
  final TaskType taskType;
  final String? focusTaskId;
  final DateTime? initialDate;

  const TaskViewPage({
    super.key,
    this.taskType = TaskType.daily,
    this.focusTaskId,
    this.initialDate,
  });

  @override
  Widget build(BuildContext context) {
    return BlocProvider(
      create: (_) => sl<TaskViewBloc>()
        ..add(
          LoadViewTasks(
            filter: TaskFilter(
              type: taskType,
              date: initialDate ?? DateTime.now(),
            ),
          ),
        ),
      child: _TaskViewContent(taskType: taskType, focusTaskId: focusTaskId),
    );
  }
}

/// Internal task list content with filters and cards.
class _TaskViewContent extends StatefulWidget {
  final TaskType taskType;
  final String? focusTaskId;
  const _TaskViewContent({required this.taskType, required this.focusTaskId});

  @override
  State<_TaskViewContent> createState() => _TaskViewContentState();
}

class _TaskViewContentState extends State<_TaskViewContent> {
  final Set<String> _selectedDivisionIds = {};
  final Set<String> _selectedUnitIds = {};
  final Set<String> _selectedEmployeeIds = {};

  TaskType get taskType => widget.taskType;
  String? get focusTaskId => widget.focusTaskId;

  @override
  Widget build(BuildContext context) {
    return BlocConsumer<TaskViewBloc, TaskViewState>(
      listener: _listener,
      builder: (context, state) {
        return RefreshIndicator(
          color: AppColors.gold,
          backgroundColor: AppColors.surfaceCard,
          onRefresh: () async {
            context.read<TaskViewBloc>().add(RefreshViewTasks());
            await Future<void>.delayed(Duration(milliseconds: 500));
          },
          child: _buildContent(context, state),
        );
      },
    );
  }

  Widget _buildContent(BuildContext context, TaskViewState state) {
    if (state is TaskViewInitial || state is TaskViewLoading) {
      final filter = state is TaskViewLoading
          ? state.filter
          : TaskFilter(date: DateTime.now());
      return _buildLoadingView(context, filter);
    }

    if (state is TaskViewError) {
      return _buildErrorView(context, state);
    }

    if (state is TaskViewLoaded) {
      return _buildLoadedView(context, state);
    }

    return SizedBox.shrink();
  }

  // ── Loading view with filter controls ─────────────────
  Widget _buildLoadingView(BuildContext context, TaskFilter filter) {
    return CustomScrollView(
      slivers: [
        SliverToBoxAdapter(
          child: _buildFilterSection(context, filter, const []),
        ),
        SliverFillRemaining(
          child: Center(
            child: CircularProgressIndicator(color: AppColors.gold),
          ),
        ),
      ],
    );
  }

  // ── Error view with retry ─────────────────────────────
  Widget _buildErrorView(BuildContext context, TaskViewError state) {
    return CustomScrollView(
      slivers: [
        SliverToBoxAdapter(
          child: _buildFilterSection(context, state.filter, const []),
        ),
        SliverFillRemaining(
          child: Center(
            child: Padding(
              padding: EdgeInsets.all(32),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(
                    Icons.error_outline,
                    size: 56,
                    color: AppColors.statusLocked,
                  ),
                  SizedBox(height: 16),
                  Text(
                    'Terjadi Kesalahan',
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w600,
                      color: AppColors.textPrimary,
                    ),
                  ),
                  SizedBox(height: 8),
                  Text(
                    state.message,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 14,
                      color: AppColors.textSecondary,
                      height: 1.4,
                    ),
                  ),
                  SizedBox(height: 24),
                  OutlinedButton.icon(
                    onPressed: () => context.read<TaskViewBloc>().add(
                      LoadViewTasks(filter: state.filter),
                    ),
                    icon: Icon(Icons.refresh, color: AppColors.gold),
                    label: Text(
                      'Coba Lagi',
                      style: TextStyle(color: AppColors.gold),
                    ),
                    style: OutlinedButton.styleFrom(
                      side: BorderSide(color: AppColors.gold),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  // ── Loaded view with task list ────────────────────────
  Widget _buildLoadedView(BuildContext context, TaskViewLoaded state) {
    final allTasks = _sortTasks(state.tasks);
    final tasks = _applyLocalDisplayFilters(allTasks);

    return CustomScrollView(
      slivers: [
        SliverToBoxAdapter(
          child: _buildFilterSection(context, state.filter, allTasks),
        ),

        SliverToBoxAdapter(child: _buildSectionHeader(state, tasks.length)),

        if (tasks.isEmpty)
          SliverFillRemaining(child: _EmptyView())
        else
          SliverList(
            delegate: SliverChildBuilderDelegate((context, index) {
              final task = tasks[index];
              return ViewTaskCard(
                task: task,
                taskDate: state.filter.date.toIso8601String().substring(0, 10),
                isHighlighted: task.planDailyId == focusTaskId,
                showEmployee: true,
                showDivision: true,
                onCheckpointTap:
                    hasPermission(state.role, Permission.taskCheckpoint) &&
                        task.managementCheckpointHistory.isNotEmpty
                    ? (TaskCheckpointSession session) =>
                          _showCheckpointReviewDialog(context, task, session)
                    : null,
                actionArea: _buildTaskActionArea(context, state, task),
              );
            }, childCount: tasks.length),
          ),

        // Bottom padding
        SliverToBoxAdapter(child: SizedBox(height: 24)),
      ],
    );
  }

  List<ViewTaskEntity> _sortTasks(List<ViewTaskEntity> tasks) {
    if (focusTaskId == null) return tasks;
    final sorted = List<ViewTaskEntity>.from(tasks);
    sorted.sort((a, b) {
      final aFocus = a.planDailyId == focusTaskId ? 1 : 0;
      final bFocus = b.planDailyId == focusTaskId ? 1 : 0;
      return bFocus.compareTo(aFocus);
    });
    return sorted;
  }

  List<ViewTaskEntity> _applyLocalDisplayFilters(List<ViewTaskEntity> tasks) {
    return tasks.where((task) {
      if (_selectedDivisionIds.isNotEmpty &&
          !_selectedDivisionIds.contains(task.division.divisionId)) {
        return false;
      }
      if (_selectedUnitIds.isNotEmpty &&
          !_selectedUnitIds.contains(task.unit.unitId)) {
        return false;
      }
      if (_selectedEmployeeIds.isNotEmpty &&
          !_selectedEmployeeIds.contains(task.employee.employeeId)) {
        return false;
      }
      return true;
    }).toList();
  }

  List<_TaskFilterOption> _uniqueFilterOptions(
    Iterable<ViewTaskEntity> tasks, {
    required String Function(ViewTaskEntity task) idOf,
    required String Function(ViewTaskEntity task) labelOf,
  }) {
    final byId = <String, _TaskFilterOption>{};
    for (final task in tasks) {
      final id = idOf(task).trim();
      final label = labelOf(task).trim();
      if (id.isEmpty || label.isEmpty || label == '-') continue;
      byId[id] = _TaskFilterOption(id: id, label: label);
    }
    final values = byId.values.toList();
    values.sort((a, b) => a.label.compareTo(b.label));
    return values;
  }

  // ── Filter section ────────────────────────────────────
  Widget _buildFilterSection(
    BuildContext context,
    TaskFilter filter,
    List<ViewTaskEntity> allTasks,
  ) {
    final activeCount = _activeFilterCount();
    return Padding(
      padding: EdgeInsets.only(top: 12, bottom: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Date filter bar
          Padding(
            padding: EdgeInsets.symmetric(horizontal: 16),
            child: DateFilterBar(
              selectedDate: filter.date,
              onDateChanged: (date) =>
                  context.read<TaskViewBloc>().add(ChangeTaskDate(date: date)),
            ),
          ),

          SizedBox(height: 8),
          Padding(
            padding: EdgeInsets.symmetric(horizontal: 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(child: _buildActiveFilterChips()),
                    SizedBox(width: 10),
                    SupplementalJobPlanButton(
                      compact: true,
                      date: filter.date,
                      isOvertime: taskType == TaskType.overtime,
                      onSubmitted: () =>
                          context.read<TaskViewBloc>().add(RefreshViewTasks()),
                    ),
                    const SizedBox(width: 8),
                    InkWell(
                      onTap: () => _showFilterSheet(context, allTasks),
                      borderRadius: BorderRadius.circular(10),
                      child: Container(
                        height: 44,
                        padding: EdgeInsets.symmetric(horizontal: 12),
                        decoration: BoxDecoration(
                          color: AppColors.surfaceCard,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: activeCount > 0
                                ? AppColors.gold
                                : AppColors.border,
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.tune_rounded,
                              size: 17,
                              color: AppColors.gold,
                            ),
                            SizedBox(width: 7),
                            Text(
                              activeCount > 0
                                  ? 'Filter ($activeCount)'
                                  : 'Filter',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: activeCount > 0
                                    ? AppColors.gold
                                    : AppColors.textSecondary,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildActiveFilterChips() {
    final chips = <Widget>[];

    if (_selectedUnitIds.isNotEmpty) {
      chips.add(
        _activeFilterChip(
          'Unit ${_selectedUnitIds.length}',
          () => setState(_selectedUnitIds.clear),
        ),
      );
    }
    if (_selectedDivisionIds.isNotEmpty) {
      chips.add(
        _activeFilterChip(
          'Divisi ${_selectedDivisionIds.length}',
          () => setState(_selectedDivisionIds.clear),
        ),
      );
    }
    if (_selectedEmployeeIds.isNotEmpty) {
      chips.add(
        _activeFilterChip(
          'PIC ${_selectedEmployeeIds.length}',
          () => setState(_selectedEmployeeIds.clear),
        ),
      );
    }

    if (chips.isEmpty) {
      return Text(
        'Semua pekerjaan',
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: AppColors.textMuted,
        ),
      );
    }

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          for (var i = 0; i < chips.length; i++) ...[
            if (i > 0) SizedBox(width: 6),
            chips[i],
          ],
        ],
      ),
    );
  }

  Widget _activeFilterChip(String label, VoidCallback onClear) {
    return InkWell(
      onTap: onClear,
      borderRadius: BorderRadius.circular(999),
      child: Container(
        height: 32,
        padding: EdgeInsets.only(left: 10, right: 7),
        decoration: BoxDecoration(
          color: AppColors.gold.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: AppColors.gold.withValues(alpha: 0.25)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              label,
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                color: AppColors.gold,
              ),
            ),
            SizedBox(width: 5),
            Icon(Icons.close_rounded, size: 14, color: AppColors.gold),
          ],
        ),
      ),
    );
  }

  int _activeFilterCount() {
    var count = 0;
    if (_selectedDivisionIds.isNotEmpty) count++;
    if (_selectedUnitIds.isNotEmpty) count++;
    if (_selectedEmployeeIds.isNotEmpty) count++;
    return count;
  }

  Future<void> _showFilterSheet(
    BuildContext context,
    List<ViewTaskEntity> allTasks,
  ) async {
    final divisionIds = Set<String>.from(_selectedDivisionIds);
    final unitIds = Set<String>.from(_selectedUnitIds);
    final employeeIds = Set<String>.from(_selectedEmployeeIds);

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.surfaceCard,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetContext) {
        return SafeArea(
          child: StatefulBuilder(
            builder: (sheetContext, setSheetState) {
              final divisions = _divisionOptionsForSheet(allTasks);
              final units = _unitOptionsForSheet(allTasks, divisionIds);
              final employees = _employeeOptionsForSheet(
                allTasks,
                divisionIds,
                unitIds,
              );

              return Padding(
                padding: EdgeInsets.fromLTRB(16, 12, 16, 20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Center(
                      child: Container(
                        width: 42,
                        height: 4,
                        decoration: BoxDecoration(
                          color: AppColors.border,
                          borderRadius: BorderRadius.circular(999),
                        ),
                      ),
                    ),
                    SizedBox(height: 16),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            'Saring daftar',
                            style: TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.w800,
                              color: AppColors.textPrimary,
                            ),
                          ),
                        ),
                        IconButton(
                          onPressed: () => Navigator.pop(sheetContext),
                          icon: Icon(
                            Icons.close_rounded,
                            color: AppColors.textMuted,
                          ),
                        ),
                      ],
                    ),
                    Text(
                      'Pilih satu atau beberapa unit, divisi, dan PIC.',
                      style: TextStyle(
                        fontSize: 12,
                        color: AppColors.textMuted,
                      ),
                    ),
                    SizedBox(height: 14),
                    ConstrainedBox(
                      constraints: BoxConstraints(
                        maxHeight:
                            MediaQuery.of(sheetContext).size.height * 0.58,
                      ),
                      child: SingleChildScrollView(
                        child: Column(
                          children: [
                            _filterGroup(
                              title: 'Unit',
                              options: units,
                              selectedIds: unitIds,
                              onToggle: (id) => setSheetState(
                                () => _toggleSelection(unitIds, id),
                              ),
                            ),
                            SizedBox(height: 12),
                            _filterGroup(
                              title: 'Divisi',
                              options: divisions,
                              selectedIds: divisionIds,
                              onToggle: (id) => setSheetState(() {
                                _toggleSelection(divisionIds, id);
                                final allowedUnits = _unitOptionsForSheet(
                                  allTasks,
                                  divisionIds,
                                ).map((item) => item.id).toSet();
                                unitIds.removeWhere(
                                  (unitId) => !allowedUnits.contains(unitId),
                                );
                              }),
                            ),
                            SizedBox(height: 12),
                            _filterGroup(
                              title: 'PIC',
                              options: employees,
                              selectedIds: employeeIds,
                              onToggle: (id) => setSheetState(
                                () => _toggleSelection(employeeIds, id),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    SizedBox(height: 14),
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton(
                            onPressed: () => setSheetState(() {
                              divisionIds.clear();
                              unitIds.clear();
                              employeeIds.clear();
                            }),
                            child: Text('Reset'),
                          ),
                        ),
                        SizedBox(width: 12),
                        Expanded(
                          child: FilledButton(
                            onPressed: () {
                              setState(() {
                                _selectedDivisionIds
                                  ..clear()
                                  ..addAll(divisionIds);
                                _selectedUnitIds
                                  ..clear()
                                  ..addAll(unitIds);
                                _selectedEmployeeIds
                                  ..clear()
                                  ..addAll(employeeIds);
                              });
                              Navigator.pop(sheetContext);
                            },
                            style: FilledButton.styleFrom(
                              backgroundColor: AppColors.gold,
                              foregroundColor: AppColors.background,
                            ),
                            child: Text('Terapkan'),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              );
            },
          ),
        );
      },
    );
  }

  List<_TaskFilterOption> _divisionOptionsForSheet(List<ViewTaskEntity> tasks) {
    return _uniqueFilterOptions(
      tasks,
      idOf: (task) => task.division.divisionId,
      labelOf: (task) => task.division.divisionName,
    );
  }

  List<_TaskFilterOption> _unitOptionsForSheet(
    List<ViewTaskEntity> tasks,
    Set<String> divisionIds,
  ) {
    return _uniqueFilterOptions(
      tasks.where(
        (task) =>
            divisionIds.isEmpty ||
            divisionIds.contains(task.division.divisionId),
      ),
      idOf: (task) => task.unit.unitId,
      labelOf: (task) => task.unit.unitName,
    );
  }

  List<_TaskFilterOption> _employeeOptionsForSheet(
    List<ViewTaskEntity> tasks,
    Set<String> divisionIds,
    Set<String> unitIds,
  ) {
    return _uniqueFilterOptions(
      tasks.where((task) {
        final divisionOk =
            divisionIds.isEmpty ||
            divisionIds.contains(task.division.divisionId);
        final unitOk = unitIds.isEmpty || unitIds.contains(task.unit.unitId);
        return divisionOk && unitOk;
      }),
      idOf: (task) => task.employee.employeeId,
      labelOf: (task) => task.employee.employeeName,
    );
  }

  void _toggleSelection(Set<String> selectedIds, String id) {
    if (selectedIds.contains(id)) {
      selectedIds.remove(id);
    } else {
      selectedIds.add(id);
    }
  }

  Widget _filterGroup({
    required String title,
    required List<_TaskFilterOption> options,
    required Set<String> selectedIds,
    required ValueChanged<String> onToggle,
  }) {
    return Container(
      width: double.infinity,
      padding: EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.background,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: AppColors.gold,
            ),
          ),
          SizedBox(height: 8),
          if (options.isEmpty)
            Text(
              'Tidak ada pilihan',
              style: TextStyle(fontSize: 12, color: AppColors.textMuted),
            )
          else
            Column(
              children: options.map((option) {
                final selected = selectedIds.contains(option.id);
                return InkWell(
                  onTap: () => onToggle(option.id),
                  borderRadius: BorderRadius.circular(8),
                  child: Padding(
                    padding: EdgeInsets.symmetric(vertical: 7),
                    child: Row(
                      children: [
                        Icon(
                          selected
                              ? Icons.check_box_rounded
                              : Icons.check_box_outline_blank_rounded,
                          size: 19,
                          color: selected
                              ? AppColors.gold
                              : AppColors.textMuted,
                        ),
                        SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            option.label,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13,
                              height: 1.25,
                              fontWeight: selected
                                  ? FontWeight.w700
                                  : FontWeight.w500,
                              color: selected
                                  ? AppColors.textPrimary
                                  : AppColors.textSecondary,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              }).toList(),
            ),
        ],
      ),
    );
  }

  // ── Section header with context info ──────────────────
  Widget _buildSectionHeader(TaskViewLoaded state, int visibleCount) {
    return Padding(
      padding: EdgeInsets.fromLTRB(16, 12, 16, 4),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Daftar Task — ${state.filter.type.label}',
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                    color: AppColors.textPrimary,
                  ),
                ),
                // Context subtitle intentionally hidden from UI.
                SizedBox(height: 4),
              ],
            ),
          ),
          Container(
            padding: EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(
              color: AppColors.gold.withValues(alpha: 0.15),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Text(
              '$visibleCount',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: AppColors.gold,
              ),
            ),
          ),
        ],
      ),
    );
  }

  void _listener(BuildContext context, TaskViewState state) {
    if (state is! TaskViewLoaded || state.feedbackMessage == null) {
      return;
    }

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(state.feedbackMessage!),
        behavior: SnackBarBehavior.floating,
        backgroundColor: state.isFeedbackError
            ? AppColors.statusLocked.withValues(alpha: 0.92)
            : AppColors.statusDone.withValues(alpha: 0.92),
      ),
    );
  }

  Widget? _buildTaskActionArea(
    BuildContext context,
    TaskViewLoaded state,
    dynamic task,
  ) {
    if (task is! ViewTaskEntity) {
      return null;
    }

    final isBusy = state.actionTaskId == task.planDailyId;
    final isSelfExecutionCandidate = _isSelfExecutionCandidate(
      state: state,
      task: task,
    );

    if (isSelfExecutionCandidate) {
      return _buildSelfExecutionPanel(context, state, task);
    }

    if (task.isV2Plan) {
      if (isBusy || !hasPermission(state.role, Permission.taskCheckpoint)) {
        return null;
      }
      return JobPlanVerificationView(
        key: ValueKey('monitoring-input-${task.planDailyId}'),
        planId: task.planDailyId,
        onVerified: () async {
          if (context.mounted) {
            context.read<TaskViewBloc>().add(RefreshViewTasks());
          }
        },
      );
    }

    return Text(
      'Riwayat pekerjaan',
      style: TextStyle(color: AppColors.textSecondary, fontSize: 12),
    );
  }

  bool _isSelfExecutionCandidate({
    required TaskViewLoaded state,
    required ViewTaskEntity task,
  }) {
    if (!task.isV2Plan) return false;
    if (taskType == TaskType.plan) return false;
    final access = sl<SessionManager>();
    if (!access.mobileEnabled ||
        !access.hasAnyPerm([Perms.taskExecute, Perms.taskSubmit])) {
      return false;
    }
    if (task.isDone || task.isValidated || task.hasFinalValidation) {
      return false;
    }

    final session = sl<SessionManager>();
    final currentIds = <String>{
      if ((session.userId ?? '').trim().isNotEmpty) session.userId!.trim(),
      if ((session.employeeId ?? '').trim().isNotEmpty)
        session.employeeId!.trim(),
    };

    return currentIds.contains(task.employee.employeeId.trim());
  }

  Widget _buildSelfExecutionPanel(
    BuildContext context,
    TaskViewLoaded state,
    ViewTaskEntity task,
  ) {
    final isOvertime = state.filter.type == TaskType.overtime;
    final ctaLabel = task.isAssigned
        ? 'Mulai sebagai PIC'
        : 'Lanjutkan sebagai PIC';

    return Container(
      width: double.infinity,
      padding: EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.background,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AppColors.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.play_circle_outline, size: 16, color: AppColors.gold),
              SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Self execution',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: AppColors.textPrimary,
                  ),
                ),
              ),
            ],
          ),
          SizedBox(height: 8),
          Text(
            'Jobdesc ini ter-assign ke Anda. Gunakan flow anggota biasa agar tidak perlu input checkpoint manual.',
            style: TextStyle(fontSize: 11, color: AppColors.textMuted),
          ),
          SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: () => _openSelfExecutionFlow(
                context,
                task: task,
                date: state.filter.date,
                isOvertime: isOvertime,
              ),
              style: FilledButton.styleFrom(
                backgroundColor: AppColors.gold,
                foregroundColor: AppColors.background,
              ),
              icon: Icon(Icons.play_circle_outline),
              label: Text(ctaLabel),
            ),
          ),
        ],
      ),
    );
  }

  void _openSelfExecutionFlow(
    BuildContext context, {
    required ViewTaskEntity task,
    required DateTime date,
    required bool isOvertime,
  }) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => MechanicTaskPage(
          isOvertime: isOvertime,
          title: isOvertime ? 'Lembur Saya' : 'Task Saya',
          focusTaskId: task.planDailyId,
          initialDate: date,
          forceOwnOnly: true,
        ),
      ),
    );
  }

  Future<void> _showCheckpointReviewDialog(
    BuildContext context,
    ViewTaskEntity task,
    TaskCheckpointSession session,
  ) async {
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: AppColors.surfaceCard,
        title: Text(
          'Monitoring ${task.managementCheckpointDisplayNumber(session)}',
          style: TextStyle(color: AppColors.textPrimary),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '${task.task.namaPanel} • ${task.unit.unitName}',
              style: TextStyle(color: AppColors.textSecondary),
            ),
            SizedBox(height: 12),
            Text(
              '${session.progress}% • ${session.jobStatusLabel}',
              style: TextStyle(fontSize: 12, color: AppColors.textPrimary),
            ),
            SizedBox(height: 8),
            Text(
              'Mulai ${session.startWorkTime} • selesai ${session.finishWorkTime} • cek ${session.checkpointTime} • durasi ${session.workedDurationLabel}',
              style: TextStyle(fontSize: 11, color: AppColors.textMuted),
            ),
            if (session.isValidated) ...[
              SizedBox(height: 8),
              Text(
                'Tervalidasi: ${session.reviewersLabel}',
                style: TextStyle(fontSize: 11, color: AppColors.textMuted),
              ),
            ] else ...[
              SizedBox(height: 8),
              Text(
                'Catatan monitoring ini tidak mengubah hasil kerja anggota.',
                style: TextStyle(fontSize: 11, color: AppColors.textMuted),
              ),
            ],
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: Text('Tutup'),
          ),
        ],
      ),
    );
  }
}

class _TaskFilterOption {
  const _TaskFilterOption({required this.id, required this.label});

  final String id;
  final String label;
}

// ═══════════════════════════════════════════════════════════════
// Empty view
// ═══════════════════════════════════════════════════════════════
class _EmptyView extends StatelessWidget {
  const _EmptyView();

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: EdgeInsets.all(32),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              Icons.assignment_outlined,
              size: 56,
              color: AppColors.textDisabled,
            ),
            SizedBox(height: 16),
            Text(
              'Tidak Ada Task',
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w600,
                color: AppColors.textPrimary,
              ),
            ),
            SizedBox(height: 8),
            Text(
              'Tidak ditemukan task dengan filter yang dipilih.',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 14,
                color: AppColors.textSecondary,
                height: 1.4,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

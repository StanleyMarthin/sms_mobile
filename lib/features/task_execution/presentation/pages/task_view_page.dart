/*
Tujuan: Halaman monitoring task management dengan polymorphic UI untuk self-task vs checkpoint.
Caller: TasksPage dan drilldown task section/unit management.
Dependensi: TaskViewBloc, SessionManager, RBAC, MechanicTaskPage.
Main Functions: build, _buildTaskActionArea, _openSelfExecutionFlow, _showCheckpointDialog.
Side Effects: Load task management, navigasi ke flow mekanik, submit checkpoint management.
*/
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../../core/auth/rbac.dart';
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
                    InkWell(
                      onTap: () => _showFilterSheet(context, allTasks),
                      borderRadius: BorderRadius.circular(10),
                      child: Container(
                        height: 40,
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

    // Pimpinan (KD/ADV/PM) harus selalu bisa melakukan monitoring/intervensi
    // meskipun status sudah DONE atau READY_QC, untuk kebutuhan audit/koreksi.
    final canInputCheckpoint =
        hasPermission(state.role, Permission.taskCheckpoint) &&
        _canCheckpoint(task.status);

    final canFinalValidate =
        hasPermission(state.role, Permission.taskCheckpoint) &&
        _canFinalValidate(task.status);

    if (!canInputCheckpoint && !canFinalValidate) {
      return null;
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (canInputCheckpoint) ...[
          _buildCheckpointActionPanel(context, state, task, isBusy),
        ],
        if (canFinalValidate) ...[
          if (canInputCheckpoint) SizedBox(height: 10),
          _buildFinalValidationPanel(context, state, task, isBusy),
        ],
      ],
    );
  }

  bool _isSelfExecutionCandidate({
    required TaskViewLoaded state,
    required ViewTaskEntity task,
  }) {
    if (taskType == TaskType.plan) return false;
    if (state.role == 'op') return false;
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

  Widget _buildFinalValidationPanel(
    BuildContext context,
    TaskViewLoaded state,
    dynamic task,
    bool isBusy,
  ) {
    final roleLabel = state.role.trim().toUpperCase() == 'ADV'
        ? 'QA'
        : state.role.toUpperCase();
    final alreadyValidatedByRole = task.hasFinalValidationByRole(state.role);
    final validatorCount = task.finalValidations.length;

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
              Icon(
                Icons.verified_outlined,
                size: 16,
                color: AppColors.statusDone,
              ),
              SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Validasi akhir oleh $roleLabel',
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
            validatorCount > 0
                ? 'Minimal 1 role sudah validasi. KD/QA/PM bisa lanjut tambah validasi.'
                : 'Wajib minimal 1 validasi (KD/QA/PM).',
            style: TextStyle(fontSize: 11, color: AppColors.textMuted),
          ),
          if (validatorCount > 0) ...[
            SizedBox(height: 8),
            Text(
              'Sudah validasi: ${task.finalValidations.map((item) => item.roleLabel).join(', ')}',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: AppColors.statusDone,
              ),
            ),
          ],
          SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: isBusy || alreadyValidatedByRole
                  ? null
                  : () => _showFinalValidationDialog(context, task),
              style: FilledButton.styleFrom(
                backgroundColor: AppColors.statusDone,
                foregroundColor: AppColors.background,
              ),
              icon: isBusy
                  ? SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: AppColors.background,
                      ),
                    )
                  : Icon(Icons.verified_outlined),
              label: Text(
                isBusy
                    ? 'Memvalidasi...'
                    : alreadyValidatedByRole
                    ? 'Role ini sudah validasi'
                    : validatorCount > 0
                    ? 'Tambah validasi role ini'
                    : 'Validasi pekerjaan',
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCheckpointActionPanel(
    BuildContext context,
    TaskViewLoaded state,
    dynamic task,
    bool isBusy,
  ) {
    final canCheckpointByRole = hasPermission(
      state.role,
      Permission.taskCheckpoint,
    );

    final sessionNow = task.managementCheckpointHistory.length;
    final sessionMax = task.maxCheckpointSessions as int;

    // Cek apakah jobdesc sudah dimulai (bukan ASSIGNED/PLAN)
    final hasStarted = _hasTaskStarted(task.status as String);

    // Monitoring manajemen maksimal 3 sesi, berhenti jika sesi terakhir DONE/PENDING.
    final isUnderLimit = task.hasRemainingCheckpointSessions;
    final canSubmitCheckpoint =
        canCheckpointByRole && !isBusy && isUnderLimit && hasStarted;

    final statusLabel = task.isDone || task.isCheckpointFlowFinished
        ? 'Selesai'
        : (!isUnderLimit
              ? 'Batas $sessionNow sesi terpenuhi'
              : 'Sesi $sessionNow/$sessionMax');

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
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
                  Expanded(
                    child: Text(
                      'Monitoring',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: AppColors.textPrimary,
                      ),
                    ),
                  ),
                  Text(
                    statusLabel,
                    style: TextStyle(fontSize: 11, color: AppColors.textMuted),
                  ),
                ],
              ),
              // Tampilkan info jika jobdesc belum dimulai
              if (!hasStarted) ...[
                SizedBox(height: 8),
                Container(
                  padding: EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: AppColors.orange.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: AppColors.orange.withValues(alpha: 0.25),
                    ),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.info_outline_rounded,
                        size: 14,
                        color: AppColors.orange,
                      ),
                      SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          'Jobdesc belum mulai — input monitoring tersedia setelah mekanik memulai pekerjaan.',
                          style: TextStyle(
                            fontSize: 10,
                            color: AppColors.orange,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
        SizedBox(height: 10),
        SizedBox(
          width: double.infinity,
          child: FilledButton(
            onPressed: canSubmitCheckpoint
                ? () => _showCheckpointDialog(context, task)
                : null,
            style: FilledButton.styleFrom(
              backgroundColor: AppColors.gold,
              foregroundColor: AppColors.background,
            ),
            child: Text(
              isBusy
                  ? 'Menyimpan...'
                  : !canCheckpointByRole
                  ? 'Tidak diizinkan'
                  : !hasStarted
                  ? 'Belum bisa dimonitor'
                  : !isUnderLimit
                  ? 'Sesi penuh'
                  : 'Input monitoring',
            ),
          ),
        ),
      ],
    );
  }

  bool _hasTaskStarted(String status) {
    final normalized = status.trim().toUpperCase();
    return normalized == 'PROSES' ||
        normalized == 'ONPROGRESS' ||
        normalized == 'ON_PROGRESS' ||
        normalized == 'CHECK_PROGRESS' ||
        normalized == 'SUBMITTED' ||
        normalized == 'DONE' ||
        normalized == 'READY_QC';
  }

  bool _canCheckpoint(String status) {
    // Hanya izinkan monitoring jika mekanik sudah mulai kerja
    return _hasTaskStarted(status);
  }

  bool _canFinalValidate(String status) {
    return false;
  }

  Future<void> _showCheckpointDialog(
    BuildContext context,
    ViewTaskEntity task, {
    TaskCheckpointSession? editingSession,
  }) async {
    final currentSystemProgress = _currentCheckpointProgress(
      task,
      editingSession: editingSession,
    );
    final defaultStartWorkTime = _defaultCheckpointStartTime(
      task,
      editingSession: editingSession,
    );
    final defaultFinishWorkTime = _defaultCheckpointFinishTime(
      task,
      editingSession: editingSession,
    );

    final progressCtrl = TextEditingController(
      text: currentSystemProgress.toString(),
    );

    final noteCtrl = TextEditingController();
    final isEditing = editingSession != null;

    await showDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) => AlertDialog(
          backgroundColor: AppColors.surfaceCard,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
          title: Text(
            isEditing ? 'Edit Monitoring' : 'Monitoring Progres',
            style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18),
          ),
          content: SingleChildScrollView(
            child: SizedBox(
              width: 400,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // --- Info Unit & Job ---
                  Text(
                    task.task.namaPanel,
                    style: TextStyle(
                      color: AppColors.gold,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  Text(
                    task.task.jobDescription.isNotEmpty
                        ? task.task.jobDescription
                        : task.task.jobName,
                    style: TextStyle(
                      color: AppColors.textSecondary,
                      fontSize: 12,
                    ),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  SizedBox(height: 20),

                  // --- Status Report Mekanik (Informasi Utama) ---
                  Container(
                    width: double.infinity,
                    padding: EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: AppColors.background,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: AppColors.borderSubtle),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          'Progress terakhir:',
                          style: TextStyle(
                            fontSize: 12,
                            color: AppColors.textMuted,
                          ),
                        ),
                        Text(
                          '$currentSystemProgress%',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                            color: AppColors.textPrimary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  SizedBox(height: 20),

                  // --- Input Progres KD ---
                  Text(
                    'Progress pantauan (0-100)',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: AppColors.textPrimary,
                    ),
                  ),
                  SizedBox(height: 8),
                  TextField(
                    controller: progressCtrl,
                    keyboardType: TextInputType.number,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 32,
                      fontWeight: FontWeight.bold,
                      color: AppColors.gold,
                    ),
                    decoration: InputDecoration(
                      filled: true,
                      fillColor: AppColors.surfaceInput,
                      suffixText: '%',
                      suffixStyle: TextStyle(
                        fontSize: 18,
                        color: AppColors.textMuted,
                      ),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                  ),
                  SizedBox(height: 16),

                  TextField(
                    controller: noteCtrl,
                    minLines: 2,
                    maxLines: 3,
                    style: TextStyle(
                      fontSize: 13,
                      color: AppColors.textPrimary,
                    ),
                    decoration: InputDecoration(
                      labelText: 'Keterangan opsional',
                      hintText: 'Contoh: hasil sesuai pantauan',
                      filled: true,
                      fillColor: AppColors.surfaceInput,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                  ),
                  SizedBox(height: 10),
                  Row(
                    children: [
                      Icon(
                        Icons.access_time_rounded,
                        size: 16,
                        color: AppColors.textMuted,
                      ),
                      SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Jam monitoring dicatat otomatis saat disimpan.',
                          style: TextStyle(
                            fontSize: 12,
                            color: AppColors.textMuted,
                          ),
                        ),
                      ),
                    ],
                  ),

                  // --- Riwayat Singkat (Vertical Timeline) ---
                  if (task.managementCheckpointHistory.isNotEmpty) ...[
                    SizedBox(height: 24),
                    Text(
                      'Riwayat monitoring',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.bold,
                        color: AppColors.textMuted,
                      ),
                    ),
                    SizedBox(height: 8),
                    ...task.managementCheckpointHistory.reversed
                        .take(2)
                        .map(
                          (session) => Padding(
                            padding: EdgeInsets.only(bottom: 8.0),
                            child: Row(
                              children: [
                                Container(
                                  width: 4,
                                  height: 24,
                                  color: AppColors.gold.withValues(alpha: 0.3),
                                ),
                                SizedBox(width: 10),
                                Expanded(
                                  child: Text(
                                    'Sesi ${task.managementCheckpointDisplayNumber(session)} • ${session.checkpointTime} • ${session.progress}% • ${session.jobStatusLabel}',
                                    style: TextStyle(
                                      fontSize: 11,
                                      color: AppColors.textSecondary,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                  ],
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: Text(
                'BATAL',
                style: TextStyle(color: AppColors.textMuted),
              ),
            ),
            FilledButton(
              onPressed: () {
                final progressVal = int.tryParse(progressCtrl.text.trim()) ?? 0;
                final normalizedProgress = progressVal.clamp(0, 100);
                final checkpointTime = _defaultCheckpointTime();
                final jobStatus = normalizedProgress >= 100
                    ? 'DONE'
                    : 'ON_PROGRESS';
                final note = noteCtrl.text.trim();

                if (isEditing) {
                  context.read<TaskViewBloc>().add(
                    UpdateTaskCheckpointSession(
                      planDailyId: task.planDailyId,
                      sessionNumber: editingSession.sessionNumber,
                      startWorkTime: defaultStartWorkTime,
                      finishWorkTime: defaultFinishWorkTime,
                      progress: normalizedProgress,
                      checkpointTime: checkpointTime,
                      jobStatus: jobStatus,
                      note: note.isEmpty ? null : note,
                    ),
                  );
                } else {
                  context.read<TaskViewBloc>().add(
                    SaveTaskCheckpoint(
                      planDailyId: task.planDailyId,
                      startWorkTime: defaultStartWorkTime,
                      finishWorkTime: defaultFinishWorkTime,
                      progress: normalizedProgress,
                      checkpointTime: checkpointTime,
                      jobStatus: jobStatus,
                      note: note.isEmpty ? null : note,
                    ),
                  );
                }
                Navigator.pop(dialogContext);
              },
              style: FilledButton.styleFrom(
                backgroundColor: AppColors.gold,
                foregroundColor: AppColors.background,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8),
                ),
              ),
              child: Text(isEditing ? 'Simpan perubahan' : 'Simpan monitoring'),
            ),
          ],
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
          OutlinedButton(
            onPressed: () {
              Navigator.pop(dialogContext);
              _showCheckpointDialog(context, task, editingSession: session);
            },
            style: OutlinedButton.styleFrom(
              foregroundColor: AppColors.gold,
              side: BorderSide(color: AppColors.gold),
            ),
            child: Text('Ubah'),
          ),
        ],
      ),
    );
  }

  String _defaultCheckpointTime() {
    final now = DateTime.now();
    final hour = now.hour.toString().padLeft(2, '0');
    final minute = now.minute.toString().padLeft(2, '0');
    return '$hour:$minute';
  }

  String _addMinutesToClock(String value, int minutesToAdd) {
    final minutes = _parseClockToMinutes(value);
    if (minutes == null) return value;
    final totalMinutes = (minutes + minutesToAdd).clamp(0, (24 * 60) - 1);
    final hour = (totalMinutes ~/ 60).toString().padLeft(2, '0');
    final minute = (totalMinutes % 60).toString().padLeft(2, '0');
    return '$hour:$minute';
  }

  int _currentCheckpointProgress(
    ViewTaskEntity task, {
    TaskCheckpointSession? editingSession,
  }) {
    if (editingSession != null) {
      return editingSession.progress.clamp(0, 100);
    }
    return task.progressPercent;
  }

  String _defaultCheckpointStartTime(
    ViewTaskEntity task, {
    TaskCheckpointSession? editingSession,
  }) {
    final candidate = editingSession?.startWorkTime ?? task.task.startTime;
    return _parseClockToMinutes(candidate) == null ? '08:00' : candidate;
  }

  String _defaultCheckpointFinishTime(
    ViewTaskEntity task, {
    TaskCheckpointSession? editingSession,
  }) {
    final candidate =
        editingSession?.finishWorkTime ?? task.task.targetFinishTime;
    if (_parseClockToMinutes(candidate) != null) {
      return candidate;
    }
    return _addMinutesToClock(
      _defaultCheckpointStartTime(task, editingSession: editingSession),
      8 * 60,
    );
  }

  int? _parseClockToMinutes(String value) {
    final parts = value.split(':');
    if (parts.length != 2) return null;

    final hour = int.tryParse(parts[0]);
    final minute = int.tryParse(parts[1]);
    if (hour == null || minute == null) return null;
    if (hour < 0 || hour > 23 || minute < 0 || minute > 59) return null;

    return hour * 60 + minute;
  }

  Future<void> _showFinalValidationDialog(
    BuildContext context,
    dynamic task,
  ) async {
    final noteCtrl = TextEditingController(
      text: 'Pekerjaan selesai dan siap ditutup final.',
    );

    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: AppColors.surfaceCard,
        title: Text(
          'Validasi Final Task',
          style: TextStyle(color: AppColors.textPrimary),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '${task.unit.unitName} • ${task.task.jobName}',
              style: TextStyle(color: AppColors.textSecondary),
            ),
            SizedBox(height: 12),
            Text(
              'Minimal satu dari KD, QA, atau PM harus memvalidasi pekerjaan ini. Role lain tetap bisa menambah validasi masing-masing untuk penilaian.',
              style: TextStyle(fontSize: 11, color: AppColors.textMuted),
            ),
            SizedBox(height: 12),
            TextField(
              controller: noteCtrl,
              minLines: 2,
              maxLines: 3,
              style: TextStyle(color: AppColors.textPrimary),
              decoration: InputDecoration(labelText: 'Catatan Validasi Final'),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: Text('Batal'),
          ),
          FilledButton(
            onPressed: () {
              context.read<TaskViewBloc>().add(
                ValidateTaskFinal(
                  planDailyId: task.planDailyId,
                  note: noteCtrl.text.trim(),
                ),
              );
              Navigator.pop(dialogContext);
            },
            style: FilledButton.styleFrom(
              backgroundColor: AppColors.statusDone,
              foregroundColor: AppColors.background,
            ),
            child: Text('Validasi Final'),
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

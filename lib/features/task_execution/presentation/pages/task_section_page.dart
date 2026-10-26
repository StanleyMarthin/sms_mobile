/*
Tujuan: Router-level section chooser untuk membuka halaman task sesuai role dan jenis section.
Caller: app_router.dart untuk route /tasks dan /overtime.
Dependensi: RBAC, SessionManager, MechanicTaskPage, TaskViewPage.
Main Functions: build.
Side Effects: Menentukan navigasi tampilan task execution atau monitoring management.
*/
import 'package:flutter/material.dart';

import '../../../../core/auth/rbac.dart';
import '../../../../core/constants/app_colors.dart';
import '../../../../core/di/injection.dart';
import '../../../../core/session/session_manager.dart';
import '../../domain/entities/task_filter.dart';
import 'mechanic_task_page.dart';
import 'task_view_page.dart';

enum TaskSectionKind { tasks, overtime }

enum TaskSectionPresentation { pic, kdModes, monitoring }

TaskSectionPresentation resolveTaskSectionPresentation({
  required bool isOperator,
  required bool isKd,
}) {
  if (isKd) return TaskSectionPresentation.kdModes;
  if (isOperator) return TaskSectionPresentation.pic;
  return TaskSectionPresentation.monitoring;
}

class TaskSectionPage extends StatelessWidget {
  const TaskSectionPage({
    super.key,
    required this.kind,
    this.focusTaskId,
    this.initialDate,
  });

  final TaskSectionKind kind;
  final String? focusTaskId;
  final DateTime? initialDate;

  @override
  Widget build(BuildContext context) {
    final session = sl<SessionManager>();
    final role = session.role;
    final isOperator =
        session.isFieldExecution &&
        hasPermission(role, Permission.dashboardMechanic);
    final presentation = resolveTaskSectionPresentation(
      isOperator: isOperator,
      isKd: UserRole.fromSession(session) == UserRole.kd,
    );

    switch (kind) {
      case TaskSectionKind.tasks:
        if (presentation == TaskSectionPresentation.pic) {
          return MechanicTaskPage(
            isOvertime: false,
            title: 'Task',
            focusTaskId: focusTaskId,
            initialDate: initialDate,
          );
        }
        if (presentation == TaskSectionPresentation.kdModes) {
          return _KdTaskModePage(
            isOvertime: false,
            focusTaskId: focusTaskId,
            initialDate: initialDate,
          );
        }
        return TaskViewPage(
          taskType: TaskType.daily,
          focusTaskId: focusTaskId,
          initialDate: initialDate,
        );
      case TaskSectionKind.overtime:
        if (presentation == TaskSectionPresentation.pic) {
          return MechanicTaskPage(
            isOvertime: true,
            title: 'Lembur',
            focusTaskId: focusTaskId,
            initialDate: initialDate,
          );
        }
        if (presentation == TaskSectionPresentation.kdModes) {
          return _KdTaskModePage(
            isOvertime: true,
            focusTaskId: focusTaskId,
            initialDate: initialDate,
          );
        }
        return TaskViewPage(
          taskType: TaskType.overtime,
          focusTaskId: focusTaskId,
          initialDate: initialDate,
        );
    }
  }
}

class _KdTaskModePage extends StatefulWidget {
  const _KdTaskModePage({
    required this.isOvertime,
    this.focusTaskId,
    this.initialDate,
  });

  final bool isOvertime;
  final String? focusTaskId;
  final DateTime? initialDate;

  @override
  State<_KdTaskModePage> createState() => _KdTaskModePageState();
}

class _KdTaskModePageState extends State<_KdTaskModePage> {
  int _selectedIndex = 0;

  @override
  Widget build(BuildContext context) {
    final taskType = widget.isOvertime ? TaskType.overtime : TaskType.daily;
    final picTitle = widget.isOvertime ? 'Lembur Saya' : 'Task Saya';

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
          child: Container(
            padding: const EdgeInsets.all(4),
            decoration: BoxDecoration(
              color: AppColors.surfaceCard,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: AppColors.border),
            ),
            child: Row(
              children: [
                _ModeTab(
                  label: 'Monitoring',
                  selected: _selectedIndex == 0,
                  onTap: () => setState(() => _selectedIndex = 0),
                ),
                _ModeTab(
                  label: 'PIC Saya',
                  selected: _selectedIndex == 1,
                  onTap: () => setState(() => _selectedIndex = 1),
                ),
              ],
            ),
          ),
        ),
        Expanded(
          child: IndexedStack(
            index: _selectedIndex,
            children: [
              TaskViewPage(
                taskType: taskType,
                focusTaskId: widget.focusTaskId,
                initialDate: widget.initialDate,
              ),
              MechanicTaskPage(
                isOvertime: widget.isOvertime,
                title: picTitle,
                focusTaskId: widget.focusTaskId,
                initialDate: widget.initialDate,
                forceOwnOnly: true,
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _ModeTab extends StatelessWidget {
  const _ModeTab({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: InkWell(
        onTap: selected ? null : onTap,
        borderRadius: BorderRadius.circular(9),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          curve: Curves.easeOut,
          height: 44,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: selected
                ? AppColors.gold.withValues(alpha: 0.18)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(9),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w700,
              color: selected ? AppColors.gold : AppColors.textMuted,
            ),
          ),
        ),
      ),
    );
  }
}

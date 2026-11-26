/*
Tujuan: Daftar proses Part bersama untuk Pendataan dan Tracking dengan akses detail sesuai sesi.
Caller: UnitPreparationPage dan MasterPanelTrackingView.
Dependensi: CountdownRepository, SessionManager, halaman detail PR/WO/WOV, CountdownDetailSheet.
Main Functions: PartProcessSection, PartProcessList.
Side Effects: HTTP read detail Part/jobdesc dan navigasi ke detail proses.
*/

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../../core/constants/app_colors.dart';
import '../../../../core/di/injection.dart';
import '../../../../core/errors/error_message.dart';
import '../../../../core/session/session_manager.dart';
import '../../../job_plan/domain/repositories/job_plan_repository.dart';
import '../../../pr/presentation/pages/pr_detail_page.dart';
import '../../../work_order/presentation/bloc/work_order_bloc.dart';
import '../../../work_order/presentation/pages/wo_detail_page.dart';
import '../../../wov/presentation/pages/wov_detail_page.dart';
import '../../domain/entities/countdown_entities.dart';
import '../../domain/repositories/countdown_repository.dart';
import 'countdown_detail_sheet.dart';

class PartProcessSection extends StatefulWidget {
  const PartProcessSection({
    super.key,
    required this.unitId,
    required this.panelId,
    required this.repository,
  });

  final String unitId;
  final int? panelId;
  final CountdownRepository repository;

  @override
  State<PartProcessSection> createState() => _PartProcessSectionState();
}

class _PartProcessSectionState extends State<PartProcessSection> {
  Future<MasterPanelDetail>? _future;

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _load() {
    final panelId = widget.panelId;
    _future = panelId == null
        ? null
        : widget.repository.getMasterPanelDetail(
            unitId: widget.unitId,
            panelId: panelId,
          );
  }

  @override
  Widget build(BuildContext context) {
    if (_future == null) return const Text('Belum ada proses terkait.');
    return FutureBuilder<MasterPanelDetail>(
      future: _future,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const Padding(
            padding: EdgeInsets.symmetric(vertical: 12),
            child: Text('Memuat proses terkait...'),
          );
        }
        if (snapshot.hasError || snapshot.data == null) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                friendlyMessage(
                  snapshot.error,
                  fallback: 'Gagal memuat proses terkait.',
                ),
              ),
              TextButton(
                onPressed: () => setState(_load),
                child: const Text('Coba lagi'),
              ),
            ],
          );
        }
        return PartProcessList(
          unitId: widget.unitId,
          detail: snapshot.data!,
          repository: widget.repository,
          onChanged: () => setState(_load),
        );
      },
    );
  }
}

class PartProcessList extends StatefulWidget {
  const PartProcessList({
    super.key,
    required this.unitId,
    required this.detail,
    required this.repository,
    this.onChanged,
  });

  final String unitId;
  final MasterPanelDetail detail;
  final CountdownRepository repository;
  final VoidCallback? onChanged;

  @override
  State<PartProcessList> createState() => _PartProcessListState();
}

class _PartProcessListState extends State<PartProcessList> {
  String? _openingId;
  SessionManager get _session => sl<SessionManager>();

  bool _canOpen(bool? serverAccess, int? divisionId, String permission) {
    if (!_session.mobileEnabled) return false;
    final allowed = _session.hasPerm(permission) ||
        (permission == Perms.countdownDetailView && _session.hasPerm(Perms.countdownView));
    if (!allowed) return false;
    if (serverAccess != null) return serverAccess;
    return switch (_session.scopeBasis) {
      'GLOBAL' => true,
      'ASSIGNED_UNITS' => _session.canAccessUnit(widget.unitId),
      'OWN_DIVISION' || 'SELF_ONLY' => divisionId != null && _session.canAccessDivision('$divisionId'),
      _ => false,
    };
  }

  String _division(String? name, int? id) =>
      name ?? (id == null ? 'Divisi belum tersedia' : 'Divisi $id');

  Future<void> _openJob(MasterPanelCountdownActivity job) async {
    if (_openingId != null || job.divisionId == null) return;
    setState(() => _openingId = job.id);
    try {
      final units = await widget.repository.getUnits(
        role: _session.accessBucket ?? _session.role,
        division: _session.divisionName,
      );
      final unitIndex = units.indexWhere((unit) => unit.carId == widget.unitId);
      if (unitIndex < 0) {
        throw StateError('Unit tidak tersedia untuk sesi ini.');
      }
      final jobs = await widget.repository.getJobdescs(
        carId: widget.unitId,
        divisionId: job.divisionId!,
        panelId: widget.detail.id,
        plannable: false,
      );
      final index = jobs.indexWhere((item) => item.id == job.id);
      if (index < 0) {
        throw StateError('Jobdesc tidak tersedia atau akses telah berubah.');
      }
      if (!mounted) return;
      CountdownDetailSheet.show(
        context: context,
        item: jobs[index],
        unit: units[unitIndex],
        allUnitItems: jobs,
        isPm: _session.isGlobalAccess,
        repository: widget.repository,
        jobPlanRepository: sl<JobPlanRepository>(),
        qcIdsByCoreId: const {},
        onPlanCreated: () => widget.onChanged?.call(),
        onRevisionRequested: () => widget.onChanged?.call(),
        onDeclared: widget.onChanged,
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            friendlyMessage(error, fallback: 'Gagal membuka Jobdesc.'),
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _openingId = null);
    }
  }

  Widget _row({
    required String id,
    required IconData icon,
    required String title,
    required String subtitle,
    required bool canOpen,
    required VoidCallback onTap,
    String? blockedReason,
    bool loading = false,
  }) {
    return InkWell(
      key: ValueKey('process-$id'),
      onTap: canOpen && !loading ? onTap : null,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.all(12),
        constraints: const BoxConstraints(minHeight: 48),
        decoration: BoxDecoration(
          color: AppColors.surfaceInput,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: AppColors.border),
        ),
        child: Row(
          children: [
            Icon(icon, color: AppColors.textSecondary, size: 20),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      color: AppColors.textPrimary,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  Text(
                    subtitle,
                    style: TextStyle(
                      fontSize: 12,
                      color: AppColors.textSecondary,
                    ),
                  ),
                  if (!canOpen)
                    Text(
                      blockedReason ?? 'Tidak memiliki akses',
                      style: TextStyle(
                        fontSize: 12,
                        color: AppColors.textSecondary,
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            if (loading)
              const SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            else
              Icon(
                canOpen ? Icons.chevron_right : Icons.lock_outline,
                color: AppColors.textSecondary,
                size: 20,
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final detail = widget.detail;
    if (detail.countdownActivities.isEmpty &&
        detail.prActivities.isEmpty &&
        detail.woActivities.isEmpty &&
        detail.wovActivities.isEmpty) {
      return const Text('Belum ada proses terkait.');
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final job in detail.countdownActivities)
          _row(
            id: 'jobdesc-${job.id}',
            icon: Icons.timer,
            title: job.label,
            subtitle:
                'Jobdesc • ${_division(job.divisionName, job.divisionId)} • ${job.status}',
            canOpen:
                job.divisionId != null &&
                _canOpen(
                  job.canOpen,
                  job.divisionId,
                  Perms.countdownDetailView,
                ),
            blockedReason:
                job.blockedReason ??
                (_session.isKdAccess ? 'Divisi lain' : null),
            loading: _openingId == job.id,
            onTap: () => _openJob(job),
          ),
        for (final pr in detail.prActivities)
          _row(
            id: 'pr-${pr.reqId}',
            icon: Icons.receipt_long,
            title: pr.prNumber,
            subtitle:
                'PR • ${_division(pr.divisionName, pr.divisionId)} • ${pr.accTracking}${pr.status == null ? '' : ' • ${pr.status}'} • Qty ${pr.qty}${pr.targetDate == null ? '' : ' • ${pr.targetDate}'}',
            canOpen: _canOpen(pr.canOpen, pr.divisionId, Perms.prView),
            blockedReason: pr.blockedReason,
            onTap: () => Navigator.of(context)
                .push(
                  MaterialPageRoute<void>(
                    builder: (_) => PrDetailPage(reqId: pr.reqId),
                  ),
                )
                .then((_) => widget.onChanged?.call()),
          ),
        for (final wo in detail.woActivities)
          _row(
            id: 'wo-${wo.reqId}',
            icon: Icons.handyman,
            title: wo.woNumber,
            subtitle:
                'WO • ${_division(wo.divisionName, wo.divisionId)} • ${wo.status} • ${wo.jobDetail}',
            canOpen: wo.canOpen ?? _session.hasPerm(Perms.woView),
            blockedReason: wo.blockedReason,
            onTap: () => Navigator.of(context)
                .push(
                  MaterialPageRoute<void>(
                    builder: (_) => BlocProvider(
                      create: (_) => sl<WorkOrderBloc>(),
                      child: WoDetailPage(woId: wo.reqId),
                    ),
                  ),
                )
                .then((_) => widget.onChanged?.call()),
          ),
        for (final wov in detail.wovActivities)
          _row(
            id: 'wov-${wov.reqId}',
            icon: Icons.local_shipping,
            title: wov.wovNumber,
            subtitle:
                'WOV • ${_division(wov.divisionName, wov.divisionId)} • ${wov.accTracking}${wov.status == null ? '' : ' • ${wov.status}'} • ${wov.vendorName}',
            canOpen: _canOpen(wov.canOpen, wov.divisionId, Perms.vendorView),
            blockedReason: wov.blockedReason,
            onTap: () => Navigator.of(context)
                .push(
                  MaterialPageRoute<void>(
                    builder: (_) => WovDetailPage(reqId: wov.reqId),
                  ),
                )
                .then((_) => widget.onChanged?.call()),
          ),
      ],
    );
  }
}

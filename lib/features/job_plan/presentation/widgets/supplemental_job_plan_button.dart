/*
Tujuan: Membuka pengajuan tugas tambahan, penggantian, atau peralihan dari Tugas.
Caller: MechanicTaskPage dan TaskViewPage.
Dependensi: JobPlanAccess, SessionManager, form JobPlan existing.
Main Functions: SupplementalJobPlanButton.
Side Effects: Navigasi form; form menyimpan dan mengajukan tugas ke backend.
*/
import 'package:flutter/material.dart';
import '../../../../core/di/injection.dart';
import '../../../../core/session/session_manager.dart';
import '../pages/job_plan_page.dart';
import '../../domain/repositories/job_plan_repository.dart';
import '../utils/job_plan_access.dart';
import 'job_plan_operational_browser.dart';

class SupplementalJobPlanButton extends StatefulWidget {
  const SupplementalJobPlanButton({
    super.key,
    required this.date,
    required this.onSubmitted,
    this.isOvertime = false,
    this.compact = false,
    this.replacesPlanId,
    this.replacedJobDescription,
  });

  final DateTime date;
  final VoidCallback onSubmitted;
  final bool isOvertime;
  final bool compact;
  final String? replacesPlanId;
  final String? replacedJobDescription;

  @override
  State<SupplementalJobPlanButton> createState() =>
      _SupplementalJobPlanButtonState();
}

class _SupplementalJobPlanButtonState extends State<SupplementalJobPlanButton> {
  bool _opening = false;

  Future<void> _notifySubmitted(BuildContext context) async {
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text(
          'Pengajuan tersimpan. Tugas terbit setelah persetujuan yang diperlukan.',
        ),
      ),
    );
    widget.onSubmitted();
  }

  Future<void> _open(BuildContext context) async {
    final session = sl<SessionManager>();
    List<Map<String, dynamic>> drafts;
    try {
      final stash = await sl<JobPlanRepository>().getDraft(
        userId: session.employeeId ?? '',
      );
      drafts = (stash?['items'] as List? ?? [])
          .whereType<Map>()
          .map((row) => Map<String, dynamic>.from(row))
          .where(
            (row) =>
                row['urgent'] == true &&
                (!session.isFieldExecution ||
                    '${row['assignedUserId'] ?? row['employeeId'] ?? ''}' ==
                        session.employeeId),
          )
          .toList();
    } catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Pengajuan tersimpan belum bisa dimuat. Coba kembali.',
            ),
          ),
        );
      }
      return;
    }
    if (!context.mounted) return;
    drafts = drafts
        .where((row) => row['replacesPlanId'] == widget.replacesPlanId)
        .toList();
    if (drafts.isNotEmpty) {
      final selected = await showDialog<Map<String, dynamic>>(
        context: context,
        builder: (dialogContext) => SimpleDialog(
          title: const Text('Draft pengajuan'),
          children: [
            for (final draft in drafts)
              SimpleDialogOption(
                onPressed: () => Navigator.pop(dialogContext, draft),
                child: Text(
                  '${draft['jobDescription'] ?? draft['jobdescName'] ?? 'Tugas'}\n${draft['taskDate'] ?? ''} · ${draft['startTime'] ?? ''}',
                ),
              ),
            SimpleDialogOption(
              onPressed: () =>
                  Navigator.pop(dialogContext, <String, dynamic>{}),
              child: const Text('Buat pengajuan baru'),
            ),
          ],
        ),
      );
      if (selected == null || !context.mounted) return;
      if (selected.isNotEmpty) {
        final saved = await openSupplementalJobPlanForm(
          context,
          initialDate:
              DateTime.tryParse('${selected['taskDate'] ?? ''}') ?? widget.date,
          fromCountdown:
              '${selected['sourceType'] ?? ''}'.toUpperCase() == 'COUNTDOWN',
          reason:
              '${selected['note'] ?? '[Tambahan] Lanjutkan pengajuan tersimpan'}',
          isOvertime: selected['isOvertime'] == true,
          initialDraft: selected,
          replacesPlanId: widget.replacesPlanId,
        );
        if (saved && context.mounted) await _notifySubmitted(context);
        return;
      }
    }
    final reason = TextEditingController();
    var kind = widget.replacesPlanId == null ? 'Tambahan' : 'Penggantian';
    var countdown = true;
    String? error;
    final accepted = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, update) => AlertDialog(
          title: Text(
            widget.replacesPlanId == null
                ? 'Tambah jobdesc'
                : 'Ganti / alihkan jobdesc',
          ),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (widget.replacedJobDescription != null) ...[
                  Text(widget.replacedJobDescription!),
                  const SizedBox(height: 16),
                ],
                if (widget.replacesPlanId != null)
                  DropdownButtonFormField<String>(
                    initialValue: kind,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'Jenis tugas'),
                    items: ['Penggantian', 'Peralihan']
                        .map(
                          (name) =>
                              DropdownMenuItem(value: name, child: Text(name)),
                        )
                        .toList(),
                    onChanged: (value) => update(() => kind = value!),
                  ),
                const SizedBox(height: 16),
                DropdownButtonFormField<bool>(
                  initialValue: countdown,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'Sumber jobdesc',
                  ),
                  items: const [
                    DropdownMenuItem(
                      value: true,
                      child: Text('Dari Countdown'),
                    ),
                    DropdownMenuItem(value: false, child: Text('Jobdesc baru')),
                  ],
                  onChanged: (value) => update(() => countdown = value!),
                ),
                const SizedBox(height: 16),
                TextField(
                  controller: reason,
                  minLines: 2,
                  maxLines: 4,
                  decoration: InputDecoration(
                    labelText: 'Alasan',
                    errorText: error,
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Batal'),
            ),
            FilledButton(
              onPressed: () {
                if (reason.text.trim().isEmpty) {
                  update(() => error = 'Isi alasan perubahan tugas.');
                  return;
                }
                Navigator.pop(dialogContext, true);
              },
              child: const Text('Lanjut'),
            ),
          ],
        ),
      ),
    );
    final note = '[$kind] ${reason.text.trim()}';
    // Dialog remains mounted through its closing transition.
    await Future<void>.delayed(const Duration(milliseconds: 250));
    reason.dispose();
    if (accepted != true || !context.mounted) return;
    final saved = await openSupplementalJobPlanForm(
      context,
      initialDate: widget.date,
      fromCountdown: countdown,
      reason: note,
      isOvertime: widget.isOvertime,
      replacesPlanId: widget.replacesPlanId,
    );
    if (saved && context.mounted) await _notifySubmitted(context);
  }

  Future<void> _beginOpen() async {
    setState(() => _opening = true);
    try {
      await _open(context);
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  void _showRequests() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => Scaffold(
          appBar: AppBar(title: const Text('Pengajuan tugas saya')),
          body: JobPlanOperationalBrowser(
            compactFilters: true,
            emptyLabel: 'Belum ada pengajuan tugas pada tanggal ini.',
            predicate: (plan) =>
                plan.urgent &&
                plan.createdBy == sl<SessionManager>().employeeId,
            actionBuilder: (context, plan, reload) => Text(plan.note),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!JobPlanAccess.canRequestSupplemental(sl<SessionManager>())) {
      return const SizedBox.shrink();
    }
    if (widget.replacesPlanId != null) {
      return IconButton.outlined(
        tooltip: 'Ganti / alihkan jobdesc',
        style: IconButton.styleFrom(minimumSize: const Size(44, 44)),
        onPressed: _opening ? null : _beginOpen,
        icon: const Icon(Icons.swap_horiz, size: 20),
      );
    }
    if (widget.compact) {
      final style = IconButton.styleFrom(
        minimumSize: const Size(44, 44),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      );
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton.outlined(
            tooltip: 'Tambah jobdesc',
            onPressed: _opening ? null : _beginOpen,
            style: style,
            icon: const Icon(Icons.add_task, size: 20),
          ),
          const SizedBox(width: 6),
          IconButton.outlined(
            tooltip: 'Lihat pengajuan saya',
            onPressed: _showRequests,
            style: style,
            icon: const Icon(Icons.assignment_outlined, size: 20),
          ),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        OutlinedButton.icon(
          onPressed: _opening ? null : _beginOpen,
          icon: const Icon(Icons.add_task),
          label: const Text('Tambah jobdesc'),
        ),
        TextButton(
          onPressed: _showRequests,
          child: const Text('Lihat pengajuan saya'),
        ),
      ],
    );
  }
}

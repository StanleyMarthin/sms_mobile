/*
Tujuan: Menawarkan instruksi riwayat untuk Countdown yang sedang dipilih.
Caller: Form Countdown Job Plan.
Dependensi: ApiClient, SessionManager, ApiEndpoints.
Main Functions: JobPlanInstructionHistory.
Side Effects: HTTP GET riwayat; mengisi controller hanya setelah pilihan pengguna.
*/
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import '../../../../core/di/injection.dart';
import '../../../../core/network/api_client.dart';
import '../../../../core/network/api_endpoints.dart';
import '../../../../core/session/session_manager.dart';

class JobPlanInstructionHistory extends StatefulWidget {
  const JobPlanInstructionHistory({
    super.key,
    required this.coreIds,
    required this.controller,
  });
  final List<String> coreIds;
  final TextEditingController controller;

  @override
  State<JobPlanInstructionHistory> createState() =>
      _JobPlanInstructionHistoryState();
}

class _JobPlanInstructionHistoryState extends State<JobPlanInstructionHistory> {
  int _request = 0;
  bool _loading = false;
  bool _failed = false;
  List<Map<String, dynamic>> _items = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(JobPlanInstructionHistory oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!listEquals(oldWidget.coreIds, widget.coreIds)) _load();
  }

  Future<void> _load() async {
    final request = ++_request;
    setState(() {
      _items = [];
      _failed = false;
      _loading = widget.coreIds.isNotEmpty;
    });
    if (widget.coreIds.isEmpty) return;
    try {
      final session = sl<SessionManager>();
      final responses = await Future.wait(
        widget.coreIds.toSet().map(
          (coreId) => sl<ApiClient>().get(
            ApiEndpoints.jobPlanInstructionHistory,
            queryParameters: {
              'userId': session.employeeId ?? session.userId,
              'coreId': coreId,
            },
          ),
        ),
      );
      if (!mounted || request != _request) return;
      final seen = <String>{};
      final items = <Map<String, dynamic>>[];
      for (final response in responses) {
        final data = response.data;
        final rows = data is Map ? data['items'] : null;
        if (rows is! List) throw const FormatException('Invalid history');
        for (final row in rows.whereType<Map>()) {
          final instruction = '${row['instruction'] ?? ''}'.trim();
          if (instruction.isNotEmpty && seen.add(instruction)) {
            items.add({
              ...Map<String, dynamic>.from(row),
              'instruction': instruction,
            });
          }
        }
      }
      setState(() {
        _items = items.take(5).toList();
        _loading = false;
      });
    } catch (_) {
      if (mounted && request == _request) {
        setState(() {
          _failed = true;
          _loading = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 8),
        child: Text('Memuat instruksi sebelumnya…'),
      );
    }
    if (_failed) {
      return TextButton.icon(
        onPressed: _load,
        icon: const Icon(Icons.refresh, size: 18),
        label: const Text('Riwayat belum tersedia. Coba lagi'),
      );
    }
    if (_items.isEmpty) return const SizedBox.shrink();
    return ExpansionTile(
      tilePadding: EdgeInsets.zero,
      title: const Text('Instruksi sebelumnya'),
      leading: const Icon(Icons.history, size: 20),
      children: [
        for (final item in _items)
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(item['instruction'] as String),
            subtitle: Text('${item['taskDate'] ?? ''}'),
            trailing: const Icon(Icons.north_west, size: 18),
            onTap: () => widget.controller.text = item['instruction'] as String,
          ),
      ],
    );
  }
}

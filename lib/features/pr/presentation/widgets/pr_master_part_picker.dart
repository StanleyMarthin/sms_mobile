/*
Tujuan: Memilih sparepart PR dari Master Panel unit dan memakai form tambah yang sama.
Caller: PrFormPage.
Dependensi: CountdownRepository, RemoteUnitPreparationDatasource, MasterPanelCreateSheet.
Main Functions: PrMasterPartPicker.show.
Side Effects: HTTP baca master dan simpan panel/child saat pengguna memilih tambah.
*/
import 'package:flutter/material.dart';
import '../../../../core/di/injection.dart';
import '../../../../core/errors/error_message.dart';
import '../../../../core/network/api_client.dart';
import '../../../../core/session/session_manager.dart';
import '../../../countdown/domain/entities/countdown_entities.dart';
import '../../../countdown/domain/repositories/countdown_repository.dart';
import '../../../unit_preparation/data/datasources/remote_unit_preparation_datasource.dart';
import '../../../unit_preparation/presentation/widgets/master_panel_create_sheet.dart';

class PrMasterPartPicker extends StatefulWidget {
  const PrMasterPartPicker._(this.unitId);
  final String unitId;

  static Future<MasterPanelTrackingPart?> show(
    BuildContext context,
    String unitId,
  ) => showModalBottomSheet<MasterPanelTrackingPart>(
    context: context,
    isScrollControlled: true,
    builder: (_) => PrMasterPartPicker._(unitId),
  );

  @override
  State<PrMasterPartPicker> createState() => _PrMasterPartPickerState();
}

class _PrMasterPartPickerState extends State<PrMasterPartPicker> {
  List<MasterPanelTrackingPart> _records = [];
  String _query = '';
  String? _error;
  bool _loading = true;
  int? _createdId;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final data = await sl<CountdownRepository>().getMasterPanelTracking(
        widget.unitId,
      );
      if (!mounted) return;
      final records = data.components
          .expand((c) => c.panels)
          .expand((p) => p.parts)
          .toList();
      final created = records
          .where((p) => p.masterPanelId == _createdId)
          .firstOrNull;
      if (created != null) {
        Navigator.pop(context, created);
        return;
      }
      setState(() {
        _records = records;
        _loading = false;
        if (_createdId != null) {
          _error = 'Data tersimpan. Muat ulang untuk memilih part yang baru.';
        }
      });
    } catch (error) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = friendlyMessage(
            error,
            fallback: 'Master panel/part belum bisa dimuat.',
          );
        });
      }
    }
  }

  Future<void> _create() async {
    final datasource = RemoteUnitPreparationDatasource(
      apiClient: sl<ApiClient>(),
      sessionManager: sl<SessionManager>(),
    );
    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      isDismissible: false,
      enableDrag: false,
      builder: (_) => MasterPanelCreateSheet(
        records: _records,
        onSave: (input) async {
          final record = await datasource.createMasterPanel(
            widget.unitId,
            input,
          );
          _createdId = (record['id'] as num).toInt();
        },
      ),
    );
    if (mounted && saved == true) await _load();
  }

  @override
  Widget build(BuildContext context) {
    final query = _query.trim().toLowerCase();
    final records = _records
        .where(
          (part) =>
              '${part.namePart} ${part.panelName} ${part.componentName} ${part.partNumber ?? ''} ${part.aliasName ?? ''}'
                  .toLowerCase()
                  .contains(query),
        )
        .toList();
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          16,
          16,
          16,
          16 + MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: SizedBox(
          height: MediaQuery.sizeOf(context).height * .75,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const Expanded(
                    child: Text(
                      'Pilih sparepart',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Tutup',
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
              TextField(
                key: const Key('pr-master-search'),
                decoration: const InputDecoration(
                  labelText: 'Cari nama, panel, atau part number',
                  prefixIcon: Icon(Icons.search),
                ),
                onChanged: (value) => setState(() => _query = value),
              ),
              const SizedBox(height: 8),
              if (_loading) const LinearProgressIndicator(),
              if (_error != null) ...[
                Text(
                  _error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
                TextButton.icon(
                  onPressed: _load,
                  icon: const Icon(Icons.refresh),
                  label: const Text('Coba lagi'),
                ),
              ],
              Expanded(
                child: !_loading && _error == null && records.isEmpty
                    ? const Center(
                        child: Text(
                          'Sparepart belum ditemukan pada master unit ini.',
                        ),
                      )
                    : ListView.builder(
                        itemCount: records.length,
                        itemBuilder: (_, index) {
                          final part = records[index];
                          return ListTile(
                            title: Text(part.namePart),
                            subtitle: Text(
                              '${part.componentName} / ${part.panelName}${part.parentName == null ? '' : ' / ${part.parentName}'}${part.partNumber == null ? '' : ' · ${part.partNumber}'}',
                            ),
                            onTap: _loading
                                ? null
                                : () => Navigator.pop(context, part),
                          );
                        },
                      ),
              ),
              if (sl<SessionManager>().hasPerm('unit_panel.manage'))
                OutlinedButton.icon(
                  onPressed: _loading || _error != null || _createdId != null
                      ? null
                      : _create,
                  icon: const Icon(Icons.add),
                  label: const Text('Buat panel/part baru'),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

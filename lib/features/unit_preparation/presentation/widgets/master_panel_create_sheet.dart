/*
Tujuan: Form Master Panel dan pecahan part dengan induk tersimpan.
Caller: UnitPreparationPage melalui MasterPanelTrackingView.
Dependensi: Entity MasterPanelTrackingPart, AppColors, callback datasource.
Main Functions: MasterPanelCreateSheet.
Side Effects: Memanggil penyimpanan terinjeksi dan menutup sheet setelah sukses.
*/
import 'package:flutter/material.dart';
import '../../../../core/constants/app_colors.dart';
import '../../../../core/errors/error_message.dart';
import '../../../countdown/domain/entities/countdown_entities.dart';

class MasterPanelCreateSheet extends StatefulWidget {
  const MasterPanelCreateSheet({
    super.key,
    required this.records,
    required this.onSave,
    this.initialParentId,
  });

  final List<MasterPanelTrackingPart> records;
  final int? initialParentId;
  final Future<void> Function(Map<String, dynamic> input) onSave;

  @override
  State<MasterPanelCreateSheet> createState() => _MasterPanelCreateSheetState();
}

class _MasterPanelCreateSheetState extends State<MasterPanelCreateSheet> {
  final _form = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _category = TextEditingController();
  final _partNumber = TextEditingController();
  final _qty = TextEditingController(text: '1');
  final _notes = TextEditingController();
  final _details = ExpansibleController();
  late int? _parentId = widget.initialParentId;
  String _condition = 'BEKAS';
  String _status = 'UNKNOWN';
  String? _error;
  bool _saving = false;

  MasterPanelTrackingPart? get _parent => widget.records
      .where((part) => part.masterPanelId == _parentId)
      .firstOrNull;

  @override
  void dispose() {
    for (final controller in [_name, _category, _partNumber, _qty, _notes]) {
      controller.dispose();
    }
    _details.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving || !_form.currentState!.validate()) return;
    final qty = double.tryParse(_qty.text.trim().replaceAll(',', '.'));
    if (qty == null || !qty.isFinite || qty <= 0 || qty > 100000) {
      _details.expand();
      setState(
        () => _error = 'Jumlah harus lebih dari 0 dan maksimal 100.000.',
      );
      return;
    }
    if (_parentId != null && _parent == null) {
      setState(() => _error = 'Pilih kembali panel atau part induknya.');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.onSave({
        'parentId': _parentId,
        'category': _parent?.componentName ?? _category.text.trim(),
        'name': _name.text.trim(),
        'partNumber': _partNumber.text.trim().isEmpty
            ? null
            : _partNumber.text.trim(),
        'qty': qty,
        'initialCondition': _condition,
        'currentStatus': _status,
        'notes': _notes.text.trim().isEmpty ? null : _notes.text.trim(),
      });
      if (mounted) {
        setState(() => _saving = false);
        Navigator.of(context).pop(true);
      }
    } catch (error) {
      if (mounted) {
        setState(
          () => _error = friendlyMessage(
            error,
            fallback: 'Master Panel belum tersimpan. Coba lagi.',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.viewInsetsOf(context).bottom;
    final available = MediaQuery.sizeOf(context).height - bottom;
    return PopScope(
      canPop: !_saving,
      child: SafeArea(
        child: Padding(
          padding: EdgeInsets.only(bottom: bottom),
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: available * .92),
            child: Form(
              key: _form,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            'Tambah Panel / Part',
                            style: TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w700,
                              color: AppColors.textPrimary,
                            ),
                          ),
                        ),
                        IconButton(
                          tooltip: 'Tutup',
                          onPressed: _saving
                              ? null
                              : () => Navigator.pop(context),
                          icon: const Icon(Icons.close),
                        ),
                      ],
                    ),
                  ),
                  Flexible(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (_error != null)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 12),
                              child: Text(
                                _error!,
                                style: TextStyle(color: AppColors.statusLocked),
                              ),
                            ),
                          DropdownButtonFormField<int?>(
                            key: const Key('master-panel-parent'),
                            initialValue: _parentId,
                            isExpanded: true,
                            decoration: const InputDecoration(
                              labelText: 'Induk panel/part',
                            ),
                            items: [
                              const DropdownMenuItem(
                                value: null,
                                child: Text(
                                  'Tanpa induk (panel baru)',
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              ...widget.records.map(
                                (part) => DropdownMenuItem(
                                  value: part.masterPanelId,
                                  child: Text(
                                    '${part.componentName} / ${part.panelName} / ${part.namePart}',
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              ),
                            ],
                            onChanged: _saving
                                ? null
                                : (value) => setState(() {
                                    _parentId = value;
                                    _error = null;
                                  }),
                          ),
                          const SizedBox(height: 16),
                          if (_parent != null)
                            Text(
                              'Bagian: ${_parent!.componentName}\nPanel: ${_parent!.panelName}',
                              style: TextStyle(color: AppColors.textSecondary),
                            )
                          else
                            TextFormField(
                              key: const Key('master-panel-category'),
                              controller: _category,
                              enabled: !_saving,
                              maxLength: 50,
                              decoration: const InputDecoration(
                                labelText: 'Bagian',
                                hintText: 'Contoh: BODY',
                              ),
                              validator: (value) =>
                                  value?.trim().isNotEmpty == true
                                  ? null
                                  : 'Isi bagian panel.',
                            ),
                          const SizedBox(height: 16),
                          TextFormField(
                            key: const Key('master-panel-name'),
                            controller: _name,
                            enabled: !_saving,
                            maxLength: _parent == null ? 50 : 100,
                            textCapitalization: TextCapitalization.words,
                            decoration: InputDecoration(
                              labelText: _parent == null
                                  ? 'Nama Panel'
                                  : 'Nama Part',
                            ),
                            validator: (value) =>
                                value?.trim().isNotEmpty == true
                                ? null
                                : 'Isi nama panel atau part.',
                          ),
                          const SizedBox(height: 8),
                          ExpansionTile(
                            controller: _details,
                            maintainState: true,
                            tilePadding: EdgeInsets.zero,
                            title: const Text('Detail tambahan (opsional)'),
                            children: [
                              TextFormField(
                                controller: _partNumber,
                                enabled: !_saving,
                                maxLength: 100,
                                decoration: const InputDecoration(
                                  labelText: 'Part Number',
                                ),
                              ),
                              const SizedBox(height: 16),
                              TextFormField(
                                controller: _qty,
                                enabled: !_saving,
                                keyboardType:
                                    const TextInputType.numberWithOptions(
                                      decimal: true,
                                    ),
                                decoration: const InputDecoration(
                                  labelText: 'Jumlah',
                                ),
                              ),
                              const SizedBox(height: 16),
                              DropdownButtonFormField<String>(
                                initialValue: _condition,
                                isExpanded: true,
                                decoration: const InputDecoration(
                                  labelText: 'Kondisi',
                                ),
                                items: const [
                                  DropdownMenuItem(
                                    value: 'BEKAS',
                                    child: Text('Bekas'),
                                  ),
                                  DropdownMenuItem(
                                    value: 'BARU',
                                    child: Text('Baru'),
                                  ),
                                  DropdownMenuItem(
                                    value: 'RESTORE',
                                    child: Text('Restore'),
                                  ),
                                ],
                                onChanged: _saving
                                    ? null
                                    : (value) =>
                                          setState(() => _condition = value!),
                              ),
                              const SizedBox(height: 16),
                              DropdownButtonFormField<String>(
                                initialValue: _status,
                                isExpanded: true,
                                decoration: const InputDecoration(
                                  labelText: 'Status awal',
                                ),
                                items: const [
                                  DropdownMenuItem(
                                    value: 'UNKNOWN',
                                    child: Text('Belum diperbarui'),
                                  ),
                                  DropdownMenuItem(
                                    value: 'WAITING',
                                    child: Text('Menunggu'),
                                  ),
                                  DropdownMenuItem(
                                    value: 'INSTALLED',
                                    child: Text('Terpasang'),
                                  ),
                                ],
                                onChanged: _saving
                                    ? null
                                    : (value) =>
                                          setState(() => _status = value!),
                              ),
                              const SizedBox(height: 16),
                              TextFormField(
                                controller: _notes,
                                enabled: !_saving,
                                maxLines: 3,
                                maxLength: 4000,
                                decoration: const InputDecoration(
                                  labelText: 'Catatan',
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: Row(
                      children: [
                        Expanded(
                          child: OutlinedButton(
                            onPressed: _saving
                                ? null
                                : () => Navigator.pop(context),
                            style: OutlinedButton.styleFrom(
                              minimumSize: const Size(48, 48),
                            ),
                            child: const Text('Batal'),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: FilledButton(
                            onPressed: _saving ? null : _save,
                            style: FilledButton.styleFrom(
                              minimumSize: const Size(48, 48),
                            ),
                            child: Text(_saving ? 'Menyimpan...' : 'Simpan'),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/*
Tujuan: Form item katalog, pilihan panel sendiri/child dan kebutuhan restorasi.
Caller: UnitPreparationPage.openAddItems().
Dependensi: Flutter Material, CatalogBatchItemRow, callback onSave.
Main Functions: CatalogBatchItemsSheet.
Side Effects: Memanggil onSave lalu mengembalikan input lewat Navigator setelah berhasil.
*/

import 'package:flutter/material.dart';

import '../../../../core/errors/error_message.dart';
import '../../domain/entities/unit_preparation_models.dart';

class CatalogBatchItemsSheet extends StatefulWidget {
  const CatalogBatchItemsSheet({
    super.key,
    required this.panelName,
    required this.onSave,
  });

  final String panelName;
  final Future<void> Function(List<CatalogBatchItemRow>) onSave;

  @override
  State<CatalogBatchItemsSheet> createState() => _CatalogBatchItemsSheetState();
}

class _CatalogBatchItemsSheetState extends State<CatalogBatchItemsSheet> {
  final _formKey = GlobalKey<FormState>();
  final _scroll = ScrollController();
  final _rows = [_ItemControllers()];
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _scroll.dispose();
    for (final row in _rows) {
      row.dispose();
    }
    super.dispose();
  }

  void _addItem() {
    final row = _ItemControllers();
    setState(() => _rows.add(row));
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final context = row.nameKey.currentContext;
      if (mounted && context != null) {
        Scrollable.ensureVisible(
          context,
          duration: const Duration(milliseconds: 200),
        );
      }
    });
  }

  void _removeItem(_ItemControllers row) {
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => _rows.remove(row));
    row.dispose();
  }

  Future<void> _save() async {
    if (_saving) return;
    if (!_formKey.currentState!.validate()) {
      final invalid = _rows
          .expand((row) => [row.nameKey, row.qtyKey])
          .firstWhere((key) => key.currentState?.hasError == true);
      final row = _rows.firstWhere(
        (row) => row.nameKey == invalid || row.qtyKey == invalid,
      );
      if (row.qtyKey == invalid) row.details.expand();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          Scrollable.ensureVisible(
            invalid.currentContext!,
            alignment: 0.15,
            duration: const Duration(milliseconds: 200),
          );
        }
      });
      return;
    }
    final rows = _rows
        .map(
          (row) => CatalogBatchItemRow(
            itemName: row.name.text.trim(),
            qtyNormal: row.qty.text.trim().replaceAll(',', '.'),
            position: row.position.text.trim(),
            code: row.code.text.trim(),
            partNumber: row.partNumber.text.trim(),
            isPanel: row.isPanel,
            isRestoration: row.isRestoration,
          ),
        )
        .toList();
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.onSave(rows);
      if (mounted) Navigator.pop(context, rows);
    } catch (error) {
      if (mounted) {
        setState(
          () => _error = friendlyMessage(
            error,
            fallback: 'Gagal menyimpan item. Coba lagi.',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  InputDecoration _decoration(String label, {String? hint}) {
    final colors = Theme.of(context).colorScheme;
    return InputDecoration(
      labelText: label,
      hintText: hint,
      floatingLabelBehavior: FloatingLabelBehavior.always,
      labelStyle: TextStyle(color: colors.onSurfaceVariant),
      floatingLabelStyle: TextStyle(color: colors.onSurfaceVariant),
      hintStyle: TextStyle(color: colors.onSurfaceVariant),
      errorStyle: TextStyle(color: colors.onSurface),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: BorderSide(color: colors.onSurfaceVariant),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: BorderSide(color: colors.onSurface, width: 2),
      ),
    );
  }

  Widget _item(_ItemControllers row, int index) {
    return Container(
      key: ObjectKey(row),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        border: Border.all(color: Theme.of(context).dividerColor),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'Item ${index + 1}',
                  style: Theme.of(context).textTheme.titleSmall,
                ),
              ),
              if (_rows.length > 1)
                IconButton(
                  tooltip: 'Hapus item ${index + 1}',
                  onPressed: () => _removeItem(row),
                  icon: const Icon(Icons.delete_outline_rounded),
                ),
            ],
          ),
          const SizedBox(height: 16),
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Panel ini'),
            subtitle: const Text('Gunakan panel ini sebagai item.'),
            value: row.isPanel,
            onChanged: !row.isPanel && _rows.any((item) => item.isPanel)
                ? null
                : (value) => setState(() {
                    row.isPanel = value ?? false;
                    if (row.isPanel) {
                      row.previousName = row.name.text;
                      row.name.text = widget.panelName;
                    } else {
                      row.name.text = row.previousName;
                    }
                  }),
          ),
          const SizedBox(height: 8),
          TextFormField(
            key: row.nameKey,
            controller: row.name,
            readOnly: row.isPanel,
            decoration: _decoration(
              'Nama item',
              hint: 'Contoh: Baut penutup timing',
            ),
            textCapitalization: TextCapitalization.sentences,
            textInputAction: TextInputAction.done,
            autovalidateMode: AutovalidateMode.onUserInteraction,
            validator: (value) =>
                value == null || value.trim().isEmpty ? 'Isi nama item.' : null,
          ),
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Perlu restorasi'),
            subtitle: const Text('Masuk Master Panel setelah disimpan.'),
            value: row.isRestoration,
            onChanged: (value) =>
                setState(() => row.isRestoration = value ?? false),
          ),
          const SizedBox(height: 4),
          ExpansionTile(
            tilePadding: EdgeInsets.zero,
            childrenPadding: const EdgeInsets.only(top: 8),
            title: const Text('Detail tambahan (opsional)'),
            controller: row.details,
            maintainState: true,
            children: [
              const SizedBox(height: 16),
              TextFormField(
                key: row.qtyKey,
                controller: row.qty,
                decoration: _decoration('Jumlah (opsional)'),
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                textInputAction: TextInputAction.next,
                autovalidateMode: AutovalidateMode.onUserInteraction,
                validator: (value) {
                  final text = (value ?? '').trim().replaceAll(',', '.');
                  if (text.isEmpty) return null;
                  final qty = double.tryParse(text);
                  return qty != null && qty.isFinite && qty > 0
                      ? null
                      : 'Isi jumlah lebih dari 0.';
                },
              ),
              const SizedBox(height: 16),
              TextFormField(
                controller: row.position,
                decoration: _decoration(
                  'Posisi (opsional)',
                  hint: 'Contoh: Kanan atas',
                ),
                textCapitalization: TextCapitalization.sentences,
                textInputAction: TextInputAction.next,
              ),

              const SizedBox(height: 16),
              TextFormField(
                controller: row.code,
                decoration: _decoration('Kode item'),
                textInputAction: TextInputAction.next,
              ),
              const SizedBox(height: 16),
              TextFormField(
                controller: row.partNumber,
                decoration: _decoration('Nomor part'),
                textInputAction: TextInputAction.done,
              ),
            ],
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    return PopScope(
      canPop: !_saving,
      child: Padding(
        padding: EdgeInsets.only(bottom: media.viewInsets.bottom),
        child: SafeArea(
          top: false,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: (media.size.height - media.viewInsets.bottom) * 0.92,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: SingleChildScrollView(
                    controller: _scroll,
                    padding: const EdgeInsets.fromLTRB(16, 20, 16, 8),
                    child: AbsorbPointer(
                      absorbing: _saving,
                      child: Form(
                        key: _formKey,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Text(
                              'Tambah item',
                              style: Theme.of(context).textTheme.titleLarge
                                  ?.copyWith(fontWeight: FontWeight.w700),
                            ),
                            const SizedBox(height: 8),
                            Text(
                              'Untuk panel',
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                            Text(
                              widget.panelName,
                              style: Theme.of(context).textTheme.titleSmall,
                            ),
                            const SizedBox(height: 8),
                            const Text(
                              'Isi nama item atau pilih Panel ini. Detail lain opsional.',
                            ),
                            const SizedBox(height: 16),
                            for (var i = 0; i < _rows.length; i++) ...[
                              _item(_rows[i], i),
                              const SizedBox(height: 12),
                            ],
                            OutlinedButton.icon(
                              onPressed: _addItem,
                              icon: const Icon(Icons.add_rounded),
                              label: const Text('Tambah item lagi'),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                if (_error != null)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Text(_error!, semanticsLabel: _error),
                  ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                  child: Row(
                    children: [
                      Expanded(
                        child: OutlinedButton(
                          onPressed: _saving
                              ? null
                              : () => Navigator.pop(context),
                          child: const Text(
                            'Batal',
                            textAlign: TextAlign.center,
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: FilledButton(
                          onPressed: _saving ? null : _save,
                          child: Text(
                            _saving ? 'Menyimpan…' : 'Simpan item',
                            textAlign: TextAlign.center,
                          ),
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
    );
  }
}

class _ItemControllers {
  bool isPanel = false;
  bool isRestoration = false;
  String previousName = '';
  final nameKey = GlobalKey<FormFieldState<String>>();
  final qtyKey = GlobalKey<FormFieldState<String>>();
  final name = TextEditingController();
  final qty = TextEditingController();
  final details = ExpansibleController();
  final position = TextEditingController();
  final code = TextEditingController();
  final partNumber = TextEditingController();

  void dispose() {
    details.dispose();
    name.dispose();
    qty.dispose();
    position.dispose();
    code.dispose();
    partNumber.dispose();
  }
}

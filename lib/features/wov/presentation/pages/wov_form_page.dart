// Tujuan: Form WOV dengan referensi unit dan status pemuatan yang jelas.
// Caller: WovPage dan route tambah WOV.
// Dependensi: ApiClient, SessionManager, RemoteWovDataSource.
// Main Functions: WovFormPage, _loadCars, _submit.
// Side Effects: HTTP referensi unit/vendor dan simpan WOV saat diajukan.

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:dio/dio.dart';

import '../../../../core/constants/app_colors.dart';
import '../../../../core/di/injection.dart';
import '../../../../core/errors/error_message.dart';
import '../../../../core/network/api_client.dart';
import '../../../../core/network/api_endpoints.dart';
import '../../../../core/session/session_manager.dart';
import '../../data/datasources/remote_wov_datasource.dart';

class WovFormPage extends StatefulWidget {
  const WovFormPage({super.key});
  @override
  State<WovFormPage> createState() => _WovFormPageState();
}

class _WovItemRow {
  final itemNameCtrl = TextEditingController();
  final qtyCtrl = TextEditingController();
  final uomCtrl = TextEditingController(text: 'Pcs');
  final goodsConditionOutCtrl = TextEditingController();

  bool get isValid => itemNameCtrl.text.trim().isNotEmpty;

  Map<String, dynamic> toPayload() => {
    'itemName': itemNameCtrl.text.trim(),
    if (double.tryParse(qtyCtrl.text.trim()) != null)
      'quantity': double.tryParse(qtyCtrl.text.trim()),
    if (uomCtrl.text.trim().isNotEmpty) 'uom': uomCtrl.text.trim(),
    if (goodsConditionOutCtrl.text.trim().isNotEmpty)
      'goodsConditionOut': goodsConditionOutCtrl.text.trim(),
  };

  void dispose() {
    itemNameCtrl.dispose();
    qtyCtrl.dispose();
    uomCtrl.dispose();
    goodsConditionOutCtrl.dispose();
  }
}

class _WovFormPageState extends State<WovFormPage> {
  late final RemoteWovDataSource _ds;

  String? _carId, _carName;
  String? _divisionId, _divisionName;
  List<Map<String, dynamic>> _cars = [];
  bool _loadingCars = true;
  String? _carsError;
  List<Map<String, dynamic>> _divisions = [];
  bool _lockDivisionToOwn = false;

  List<Map<String, dynamic>> _vendors = [];
  String? _vendorId, _vendorName;

  final _picVendorCtrl = TextEditingController();
  final _remarksCtrl = TextEditingController();
  final List<_WovItemRow> _items = [_WovItemRow()];
  DateTime? _targetDateReturn;

  bool _isSubmitting = false;

  @override
  void initState() {
    super.initState();
    _ds = RemoteWovDataSource(apiClient: sl(), sessionManager: sl());

    final session = sl<SessionManager>();
    _lockDivisionToOwn = _shouldLockDivision(session);
    if (_lockDivisionToOwn) {
      _divisionId = session.divisionId?.toString();
      _divisionName = session.divisionName;
    }

    _loadCars();
    _loadVendors();
  }

  bool _shouldLockDivision(SessionManager session) {
    return session.scopeBasis == 'SELF_ONLY' ||
        (session.scopeBasis == 'OWN_DIVISION' &&
            session.managedDivisionIds.length <= 1);
  }

  List<Map<String, dynamic>> _resolveDivisionOptions(
    List<Map<String, dynamic>> source,
  ) {
    final session = sl<SessionManager>();
    if (!_lockDivisionToOwn) {
      return session.scopeBasis == 'OWN_DIVISION'
          ? source
                .where((row) => session.canAccessDivision('${row['id']}'))
                .toList()
          : source;
    }
    final ownId = _divisionId;
    final ownName = _divisionName?.trim();
    final filtered = source.where((division) {
      final idMatch = ownId != null && division['id'].toString() == ownId;
      final nameMatch =
          ownName != null &&
          ownName.isNotEmpty &&
          (division['name']?.toString().trim().toLowerCase() ?? '') ==
              ownName.toLowerCase();
      return idMatch || nameMatch;
    }).toList();
    if (filtered.isNotEmpty) return filtered;
    if (ownId == null && (ownName == null || ownName.isEmpty)) return [];
    return [
      {'id': ownId ?? '', 'name': ownName ?? 'Divisi Saya'},
    ];
  }

  Future<void> _loadCars() async {
    setState(() {
      _loadingCars = true;
      _carsError = null;
    });
    try {
      final res = await sl<ApiClient>().get(ApiEndpoints.jobPlanDropdowns);
      final data = res.data['data'] ?? res.data;
      if (data != null && mounted) {
        final divisions = data['divisions'] is List
            ? List<Map<String, dynamic>>.from(data['divisions'])
            : <Map<String, dynamic>>[];
        setState(() {
          if (data['cars'] is List) {
            _cars = List<Map<String, dynamic>>.from(data['cars']);
          }
          _divisions = _resolveDivisionOptions(divisions);

          if (_lockDivisionToOwn &&
              _divisionId != null &&
              (_divisionName == null || _divisionName!.isEmpty)) {
            final div = _divisions
                .where((d) => d['id'].toString() == _divisionId)
                .firstOrNull;
            if (div != null) _divisionName = div['name'] as String?;
          }
        });
      }
    } catch (error) {
      if (mounted) {
        setState(
          () => _carsError = friendlyMessage(
            error,
            fallback: 'Unit belum bisa dimuat.',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _loadingCars = false);
    }
  }

  Future<void> _loadVendors() async {
    try {
      final res = await sl<ApiClient>().get(
        '/sm/vendors',
        options: Options(
          extra: {'useCache': true, 'cacheDuration': Duration(minutes: 15)},
        ),
      );
      final data = res.data['data'] ?? res.data;
      if (data != null && data is List && mounted) {
        setState(() => _vendors = List<Map<String, dynamic>>.from(data));
      }
    } catch (_) {}
  }

  @override
  void dispose() {
    _picVendorCtrl.dispose();
    _remarksCtrl.dispose();
    for (final item in _items) {
      item.dispose();
    }
    super.dispose();
  }

  Future<void> _submit() async {
    if (_carId == null) {
      _snack('Pilih unit terlebih dahulu', isError: true);
      return;
    }
    if (_vendorName == null || _vendorName!.isEmpty) {
      _snack('Pilih Vendor terlebih dahulu', isError: true);
      return;
    }

    final validItems = _items.where((item) => item.isValid).toList();
    if (validItems.isEmpty) {
      _snack('Minimal satu item wajib diisi', isError: true);
      return;
    }

    setState(() => _isSubmitting = true);
    try {
      await _ds.createWov(
        carId: _carId!,
        carName: _carName,
        divisionName: _divisionName?.isNotEmpty == true ? _divisionName : null,
        vendorId: _vendorId,
        vendorName: _vendorName!,
        picVendor: _picVendorCtrl.text.trim().isNotEmpty
            ? _picVendorCtrl.text.trim()
            : null,
        targetDateReturn: _targetDateReturn?.toIso8601String().split('T').first,
        remarks: _remarksCtrl.text.trim().isNotEmpty
            ? _remarksCtrl.text.trim()
            : null,
        items: validItems.map((item) => item.toPayload()).toList(),
      );
      if (mounted) {
        final message = validItems.length > 1
            ? '${validItems.length} item WO Vendor berhasil dibuat!'
            : 'Work Order Vendor berhasil dibuat!';
        _snack(message);
        Navigator.pop(context, true);
      }
    } catch (e) {
      if (mounted) {
        _snack(
          friendlyMessage(e, fallback: 'Gagal menyimpan WOV'),
          isError: true,
        );
      }
    } finally {
      if (mounted) setState(() => _isSubmitting = false);
    }
  }

  void _snack(String msg, {bool isError = false}) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg),
        backgroundColor: isError
            ? AppColors.statusLocked
            : AppColors.statusDone,
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        backgroundColor: AppColors.background,
        elevation: 0,
        leading: BackButton(color: AppColors.textMuted),
        title: Text(
          'Buat WO Vendor',
          style: TextStyle(
            color: AppColors.textPrimary,
            fontWeight: FontWeight.w700,
            fontSize: 16,
          ),
        ),
      ),
      body: _isSubmitting
          ? Center(child: CircularProgressIndicator(color: AppColors.gold))
          : Column(
              children: [
                Expanded(
                  child: ListView(
                    padding: EdgeInsets.fromLTRB(16, 4, 16, 8),
                    children: [
                      _sectionLabel('Unit Kendaraan *'),
                      _carPicker(),
                      SizedBox(height: 16),
                      _sectionLabel('Divisi'),
                      _divisionPicker(),
                      SizedBox(height: 16),
                      Row(
                        children: [
                          _sectionLabel('Informasi Pekerjaan / Barang *'),
                          Spacer(),
                          TextButton.icon(
                            onPressed: () =>
                                setState(() => _items.add(_WovItemRow())),
                            icon: Icon(
                              Icons.add_rounded,
                              size: 18,
                              color: AppColors.gold,
                            ),
                            label: Text(
                              'Tambah Item',
                              style: TextStyle(
                                color: AppColors.gold,
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                      ),
                      ...List.generate(_items.length, _buildItemForm),
                      SizedBox(height: 16),
                      _sectionLabel('Informasi Vendor *'),
                      _vendorPicker(),
                      SizedBox(height: 10),
                      _inputField(
                        'PIC Vendor (Kontak)',
                        _picVendorCtrl,
                        icon: Icons.person_outline_rounded,
                      ),
                      SizedBox(height: 16),
                      _sectionLabel('Target Tanggal Kembali'),
                      _datePickerField(),
                      SizedBox(height: 16),
                      _sectionLabel('Informasi Tambahan'),
                      _inputDecor(
                        TextField(
                          controller: _remarksCtrl,
                          maxLines: 3,
                          style: TextStyle(
                            color: AppColors.textPrimary,
                            fontSize: 13,
                          ),
                          decoration: InputDecoration(
                            hintText: 'Keterangan / Catatan',
                            hintStyle: TextStyle(
                              color: AppColors.textDisabled,
                              fontSize: 12,
                            ),
                            prefixIcon: Icon(
                              Icons.sticky_note_2_outlined,
                              size: 16,
                              color: AppColors.textMuted,
                            ),
                            border: InputBorder.none,
                            contentPadding: EdgeInsets.fromLTRB(4, 12, 14, 12),
                          ),
                        ),
                      ),
                      SizedBox(height: 16),
                    ],
                  ),
                ),
                Container(
                  padding: EdgeInsets.fromLTRB(16, 12, 16, 20),
                  decoration: BoxDecoration(
                    color: AppColors.surfaceCard,
                    border: Border(
                      top: BorderSide(color: AppColors.borderSubtle),
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.3),
                        blurRadius: 8,
                        offset: Offset(0, -4),
                      ),
                    ],
                  ),
                  child: SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      onPressed: _submit,
                      icon: Icon(Icons.send_rounded, size: 18),
                      label: Text(
                        'Ajukan WOV',
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 15,
                        ),
                      ),
                      style: FilledButton.styleFrom(
                        backgroundColor: AppColors.gold,
                        foregroundColor: AppColors.background,
                        padding: EdgeInsets.symmetric(vertical: 16),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
    );
  }

  Widget _buildItemForm(int idx) {
    final item = _items[idx];
    return Container(
      margin: EdgeInsets.only(bottom: 12),
      decoration: BoxDecoration(
        color: AppColors.surfaceCard,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.borderSubtle),
      ),
      child: Column(
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(14, 10, 6, 0),
            child: Row(
              children: [
                Container(
                  padding: EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: AppColors.gold.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    'Item ${idx + 1}',
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                      color: AppColors.gold,
                    ),
                  ),
                ),
                Spacer(),
                if (_items.length > 1)
                  IconButton(
                    icon: Icon(
                      Icons.remove_circle_outline_rounded,
                      size: 20,
                      color: AppColors.statusLocked,
                    ),
                    onPressed: () => setState(() {
                      _items[idx].dispose();
                      _items.removeAt(idx);
                    }),
                  ),
              ],
            ),
          ),
          Padding(
            padding: EdgeInsets.fromLTRB(14, 8, 14, 14),
            child: Column(
              children: [
                _inputField(
                  'Nama Pekerjaan / Barang *',
                  item.itemNameCtrl,
                  icon: Icons.engineering_outlined,
                ),
                SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: _inputField(
                        'Qty',
                        item.qtyCtrl,
                        icon: Icons.numbers_rounded,
                        keyboard: TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                      ),
                    ),
                    SizedBox(width: 10),
                    Expanded(
                      child: _inputField(
                        'Satuan',
                        item.uomCtrl,
                        icon: Icons.straighten_rounded,
                      ),
                    ),
                  ],
                ),
                SizedBox(height: 10),
                _inputField(
                  'Kondisi Barang Keluar',
                  item.goodsConditionOutCtrl,
                  icon: Icons.info_outline_rounded,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _sectionLabel(String text) => Padding(
    padding: EdgeInsets.only(bottom: 10),
    child: Text(
      text,
      style: TextStyle(
        fontSize: 12,
        fontWeight: FontWeight.w700,
        color: AppColors.textMuted,
        letterSpacing: 0.5,
      ),
    ),
  );

  Widget _inputField(
    String label,
    TextEditingController ctrl, {
    IconData? icon,
    TextInputType? keyboard,
  }) => _inputDecor(
    TextField(
      controller: ctrl,
      keyboardType: keyboard,
      style: TextStyle(color: AppColors.textPrimary, fontSize: 13),
      decoration: InputDecoration(
        hintText: label,
        hintStyle: TextStyle(color: AppColors.textDisabled, fontSize: 12),
        prefixIcon: icon != null
            ? Icon(icon, size: 16, color: AppColors.textMuted)
            : null,
        border: InputBorder.none,
        contentPadding: EdgeInsets.fromLTRB(icon != null ? 4 : 14, 12, 14, 12),
      ),
    ),
  );

  Widget _inputDecor(Widget child) => Container(
    decoration: BoxDecoration(
      color: AppColors.surfaceInput,
      borderRadius: BorderRadius.circular(10),
      border: Border.all(color: AppColors.border),
    ),
    child: child,
  );

  Widget _datePickerField() => InkWell(
    onTap: () async {
      final date = await showDatePicker(
        context: context,
        initialDate: _targetDateReturn ?? DateTime.now(),
        firstDate: DateTime.now(),
        lastDate: DateTime.now().add(Duration(days: 365)),
        builder: (context, child) => Theme(
          data: ThemeData.dark().copyWith(
            colorScheme: ColorScheme.dark(
              primary: AppColors.gold,
              onPrimary: AppColors.background,
              surface: AppColors.surfaceCard,
              onSurface: AppColors.textPrimary,
            ),
            dialogTheme: DialogThemeData(
              backgroundColor: AppColors.surfaceCard,
            ),
          ),
          child: child!,
        ),
      );
      if (date != null && mounted) {
        setState(() => _targetDateReturn = date);
      }
    },
    borderRadius: BorderRadius.circular(10),
    child: _inputDecor(
      Padding(
        padding: EdgeInsets.fromLTRB(12, 14, 14, 14),
        child: Row(
          children: [
            Icon(Icons.event_rounded, size: 16, color: AppColors.textMuted),
            SizedBox(width: 12),
            Expanded(
              child: Text(
                _targetDateReturn != null
                    ? DateFormat(
                        'EEEE, d MMMM yyyy',
                        'id_ID',
                      ).format(_targetDateReturn!)
                    : 'Target Tanggal Kembali',
                style: TextStyle(
                  fontSize: 13,
                  color: _targetDateReturn != null
                      ? AppColors.textPrimary
                      : AppColors.textDisabled,
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );

  Widget _carPicker() {
    if (_carsError != null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(_carsError!, style: TextStyle(color: AppColors.textMuted)),
          TextButton.icon(
            onPressed: _loadCars,
            icon: const Icon(Icons.refresh),
            label: const Text('Coba lagi'),
          ),
        ],
      );
    }
    return _inputDecor(
      DropdownButtonHideUnderline(
        child: DropdownButton<String>(
          value: _carId,
          hint: Text(
            _loadingCars
                ? 'Memuat unit...'
                : _cars.isEmpty
                ? 'Tidak ada unit yang dapat dipilih'
                : 'Pilih Unit Kendaraan',
            style: TextStyle(color: AppColors.textDisabled, fontSize: 13),
          ),
          isExpanded: true,
          dropdownColor: AppColors.surfaceCard,
          style: TextStyle(color: AppColors.textPrimary, fontSize: 13),
          icon: Icon(Icons.arrow_drop_down_rounded, color: AppColors.textMuted),
          padding: EdgeInsets.symmetric(horizontal: 14, vertical: 2),
          items: _cars
              .map(
                (car) => DropdownMenuItem<String>(
                  value: car['id'].toString(),
                  child: Text('${car['unit_name']} - ${car['police_number']}'),
                ),
              )
              .toList(),
          onChanged: (value) {
            if (value == null) return;
            final car = _cars.firstWhere(
              (item) => item['id'].toString() == value,
            );
            setState(() {
              _carId = value;
              _carName = car['unit_name'] as String;
            });
          },
        ),
      ),
    );
  }

  Widget _divisionPicker() {
    return _inputDecor(
      DropdownButtonHideUnderline(
        child: DropdownButton<String>(
          value: _divisionId,
          hint: Text(
            _divisions.isEmpty ? 'Memuat divisi...' : 'Pilih Divisi',
            style: TextStyle(color: AppColors.textDisabled, fontSize: 13),
          ),
          isExpanded: true,
          dropdownColor: AppColors.surfaceCard,
          style: TextStyle(color: AppColors.textPrimary, fontSize: 13),
          icon: _lockDivisionToOwn
              ? SizedBox.shrink()
              : Icon(Icons.arrow_drop_down_rounded, color: AppColors.textMuted),
          padding: EdgeInsets.symmetric(horizontal: 14, vertical: 2),
          items: _divisions
              .map(
                (division) => DropdownMenuItem<String>(
                  value: division['id'].toString(),
                  child: Text(division['name'] as String),
                ),
              )
              .toList(),
          onChanged: _lockDivisionToOwn
              ? null
              : (value) {
                  if (value == null) return;
                  final division = _divisions.firstWhere(
                    (item) => item['id'].toString() == value,
                  );
                  setState(() {
                    _divisionId = value;
                    _divisionName = division['name'] as String;
                  });
                },
        ),
      ),
    );
  }

  Widget _vendorPicker() {
    return _inputDecor(
      DropdownButtonHideUnderline(
        child: DropdownButton<String>(
          value: _vendorId,
          hint: Text(
            _vendors.isEmpty ? 'Memuat vendor...' : 'Pilih Vendor',
            style: TextStyle(color: AppColors.textDisabled, fontSize: 13),
          ),
          isExpanded: true,
          dropdownColor: AppColors.surfaceCard,
          style: TextStyle(color: AppColors.textPrimary, fontSize: 13),
          icon: Icon(Icons.arrow_drop_down_rounded, color: AppColors.textMuted),
          padding: EdgeInsets.symmetric(horizontal: 14, vertical: 2),
          items: _vendors
              .map(
                (vendor) => DropdownMenuItem<String>(
                  value: vendor['id'].toString(),
                  child: Text(vendor['vendor_name'] as String),
                ),
              )
              .toList(),
          onChanged: (value) {
            if (value == null) return;
            final vendor = _vendors.firstWhere(
              (item) => item['id'].toString() == value,
            );
            setState(() {
              _vendorId = value;
              _vendorName = vendor['vendor_name'] as String;
            });
          },
        ),
      ),
    );
  }
}

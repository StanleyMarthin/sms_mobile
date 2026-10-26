/*
Tujuan: Riwayat inspeksi QC dengan filter tanggal, unit, divisi, dan hasil.
Caller: QcTab.
Dependensi: RemoteQcDataSource, AppColors, intl.
Main Functions: QcHistoryPage.
Side Effects: HTTP GET riwayat QC dan foto bukti.
*/
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../../../../core/constants/app_colors.dart';
import '../../../../core/di/injection.dart';
import '../../../../core/errors/error_message.dart';
import '../../data/datasources/remote_qc_datasource.dart';

class QcHistoryPage extends StatefulWidget {
  const QcHistoryPage({super.key});
  @override
  State<QcHistoryPage> createState() => _QcHistoryPageState();
}

class _QcHistoryPageState extends State<QcHistoryPage> {
  final _scroll = ScrollController();
  List<Map<String, dynamic>> _items = [], _units = [], _divisions = [];
  String? _unit, _division, _result, _error;
  late DateTimeRange _range;
  bool _loading = true, _more = false;
  int _page = 0, _request = 0;

  @override
  void initState() {
    super.initState();
    final today = DateTime.now();
    _range = DateTimeRange(
      start: DateTime(today.year, today.month, today.day),
      end: DateTime(today.year, today.month, today.day),
    );
    _scroll.addListener(() {
      if (_scroll.position.extentAfter < 250 &&
          _more &&
          !_loading &&
          _error == null) {
        _load(more: true);
      }
    });
    _load();
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _load({bool more = false}) async {
    final request = ++_request;
    final page = more ? _page + 1 : 1;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final data = await sl<RemoteQcDataSource>().getHistory(
        page: page,
        unitId: _unit,
        divisionId: _division,
        resultStatus: _result,
        dateFrom: DateFormat('yyyy-MM-dd').format(_range.start),
        dateTo: DateFormat('yyyy-MM-dd').format(_range.end),
      );
      if (!mounted || request != _request) return;
      setState(() {
        final items = (data['items'] as List? ?? const [])
            .map((e) => Map<String, dynamic>.from(e as Map))
            .toList();
        final groupedItems = _groupHistoryItems(items);
        _items = more
            ? _mergeHistoryGroups(_items, groupedItems)
            : groupedItems;
        _units = (data['units'] as List? ?? const [])
            .map((e) => Map<String, dynamic>.from(e as Map))
            .toList();
        _divisions = (data['divisions'] as List? ?? const [])
            .map((e) => Map<String, dynamic>.from(e as Map))
            .toList();
        _page = page;
        _more = data['hasMore'] == true;
        _loading = false;
      });
    } catch (error) {
      if (!mounted || request != _request) return;
      setState(() {
        _loading = false;
        _error = friendlyMessage(error, fallback: 'Riwayat QC gagal dimuat.');
      });
    }
  }

  Future<void> _pickDates() async {
    final range = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2000),
      lastDate: DateTime.now().add(const Duration(days: 365)),
      initialDateRange: _range,
      helpText: 'Tanggal pemeriksaan',
    );
    if (range == null || !mounted) return;
    setState(() => _range = range);
    await _load();
  }

  String _text(Map<String, dynamic> item, String field) =>
      '${item[field] ?? '-'}';

  String _groupKey(Map<String, dynamic> item) {
    final coreId = '${item['coreId'] ?? ''}';
    if (coreId.isNotEmpty && coreId != 'null') return coreId;
    return [
      item['unitId'],
      item['panelName'],
      item['jobName'],
    ].map((value) => '$value').join('|');
  }

  List<Map<String, dynamic>> _groupHistoryItems(
    List<Map<String, dynamic>> rows,
  ) {
    final groups = <String, Map<String, dynamic>>{};
    for (final row in rows) {
      final key = _groupKey(row);
      final group = groups.putIfAbsent(key, () {
        return {
          ...row,
          'historyKey': key,
          'inspections': <Map<String, dynamic>>[],
        };
      });
      _appendInspection(group, row);
    }
    final result = groups.values.toList();
    for (final group in result) {
      _refreshGroupLatest(group);
    }
    return result;
  }

  List<Map<String, dynamic>> _mergeHistoryGroups(
    List<Map<String, dynamic>> current,
    List<Map<String, dynamic>> incoming,
  ) {
    final groups = <String, Map<String, dynamic>>{};
    for (final group in [...current, ...incoming]) {
      final key = '${group['historyKey'] ?? _groupKey(group)}';
      final target = groups.putIfAbsent(key, () {
        return {
          ...group,
          'historyKey': key,
          'inspections': <Map<String, dynamic>>[],
        };
      });
      final inspections = group['inspections'];
      if (inspections is List) {
        for (final inspection in inspections) {
          if (inspection is Map) {
            _appendInspection(target, Map<String, dynamic>.from(inspection));
          }
        }
      } else {
        _appendInspection(target, group);
      }
    }
    final result = groups.values.toList();
    for (final group in result) {
      _refreshGroupLatest(group);
    }
    result.sort((a, b) {
      return '${b['inspectionDate'] ?? ''}'.compareTo(
        '${a['inspectionDate'] ?? ''}',
      );
    });
    return result;
  }

  void _appendInspection(
    Map<String, dynamic> group,
    Map<String, dynamic> inspection,
  ) {
    final inspections = group['inspections'] as List<Map<String, dynamic>>;
    final qcId = '${inspection['qcId'] ?? ''}';
    final exists = inspections.any((item) {
      final itemQcId = '${item['qcId'] ?? ''}';
      return itemQcId.isNotEmpty && itemQcId == qcId;
    });
    if (!exists) inspections.add({...inspection});
  }

  void _refreshGroupLatest(Map<String, dynamic> group) {
    final inspections = group['inspections'] as List<Map<String, dynamic>>;
    inspections.sort((a, b) {
      return '${b['inspectionDate'] ?? ''}'.compareTo(
        '${a['inspectionDate'] ?? ''}',
      );
    });
    if (inspections.isEmpty) return;
    final latest = inspections.first;
    group
      ..['resultStatus'] = latest['resultStatus']
      ..['qcLevel'] = latest['qcLevel']
      ..['inspectionDate'] = latest['inspectionDate']
      ..['inspectorName'] = latest['inspectorName']
      ..['inspectionDurationMinutes'] = latest['inspectionDurationMinutes']
      ..['notes'] = latest['notes']
      ..['photoBeforeUrl'] = latest['photoBeforeUrl']
      ..['evidencePhotoUrl'] = latest['evidencePhotoUrl'];
  }

  List<Map<String, dynamic>> _inspections(Map<String, dynamic> item) {
    final inspections = item['inspections'];
    if (inspections is List && inspections.isNotEmpty) {
      return inspections
          .whereType<Map>()
          .map((entry) => Map<String, dynamic>.from(entry))
          .toList();
    }
    return [item];
  }

  String _inspectionCount(Map<String, dynamic> item) {
    final count = _inspections(item).length;
    return count == 1 ? '1 pemeriksaan' : '$count pemeriksaan';
  }

  String _timeOnly(Object? value) {
    final text = '$value';
    if (text.isEmpty || text == 'null') return '-';
    final time = text.contains('T')
        ? text.split('T').last
        : text.split(' ').last;
    return time.length >= 5 ? time.substring(0, 5) : time;
  }

  int _qcLevelRank(String level) {
    if (level == 'QC_KD') return 0;
    if (level == 'QC_QA' || level == 'QC_ADVISOR') return 1;
    return 2;
  }

  String _qcLevelLabel(String level) {
    if (level == 'QC_KD') return 'QC KD';
    if (level == 'QC_QA' || level == 'QC_ADVISOR') return 'QC QA';
    return level.isEmpty || level == 'null' ? 'QC' : level;
  }

  String _qcResultLabel(Map<String, dynamic> item) {
    return item['resultStatus'] == 'LOLOS' ? 'Lolos' : 'Tidak lolos';
  }

  List<Map<String, dynamic>> _latestInspectionByLevel(
    Map<String, dynamic> item,
  ) {
    final byLevel = <String, Map<String, dynamic>>{};
    for (final inspection in _inspections(item)) {
      final level = '${inspection['qcLevel'] ?? ''}';
      byLevel.putIfAbsent(level, () => inspection);
    }
    final result = byLevel.values.toList();
    result.sort((a, b) {
      return _qcLevelRank(
        '${a['qcLevel'] ?? ''}',
      ).compareTo(_qcLevelRank('${b['qcLevel'] ?? ''}'));
    });
    return result;
  }

  String _status(Map<String, dynamic> item) => item['qcLevel'] == 'QC_KD'
      ? 'QC KD · ${item['resultStatus'] == 'LOLOS' ? 'Lolos' : 'Tidak lolos'}'
      : '${item['qcLevel'] == 'QC_QA' || item['qcLevel'] == 'QC_ADVISOR' ? 'QC QA' : item['qcLevel']} · ${item['resultStatus'] == 'LOLOS' ? 'Lolos QC' : 'Tidak lolos QC'}';

  Widget _filter(
    String label,
    String? value,
    List<Map<String, dynamic>> options,
    ValueChanged<String?> change,
  ) {
    return SizedBox(
      width: 160,
      child: DropdownButtonFormField<String>(
        key: ValueKey('$label:$value'),
        initialValue: value ?? '',
        isExpanded: true,
        decoration: InputDecoration(
          labelText: label,
          border: const OutlineInputBorder(),
          contentPadding: const EdgeInsets.all(12),
        ),
        items: [
          DropdownMenuItem(
            value: '',
            child: Text('Semua ${label.toLowerCase()}'),
          ),
          for (final option in options)
            DropdownMenuItem(
              value: '${option['value']}',
              child: Text(
                '${option['label']}',
                overflow: TextOverflow.ellipsis,
              ),
            ),
        ],
        onChanged: (v) {
          change(v == '' ? null : v);
          _load();
        },
      ),
    );
  }

  void _detail(Map<String, dynamic> item) {
    final inspections = _inspections(item);
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (context) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Expanded(
                    child: Text(
                      'Detail QC',
                      style: TextStyle(
                        fontSize: 20,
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
              for (final entry in {
                'Unit': _text(item, 'unitName'),
                'Divisi': _text(item, 'divisionName'),
                'Panel / part': _text(item, 'panelName'),
                'Jobdesc': _text(item, 'jobName'),
              }.entries)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        entry.key,
                        style: TextStyle(
                          color: AppColors.textMuted,
                          fontSize: 12,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(entry.value),
                    ],
                  ),
                ),
              const SizedBox(height: 16),
              Text(
                'Riwayat pemeriksaan (${inspections.length})',
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 8),
              for (final inspection in inspections)
                Container(
                  width: double.infinity,
                  margin: const EdgeInsets.only(bottom: 12),
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    border: Border.all(color: AppColors.border),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _status(inspection),
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          color: inspection['resultStatus'] == 'LOLOS'
                              ? Colors.green
                              : Colors.red,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(_text(inspection, 'inspectorName')),
                      Text(
                        '${_text(inspection, 'inspectionDate')} · ${inspection['inspectionDurationMinutes'] ?? 0} menit',
                        style: TextStyle(
                          color: AppColors.textMuted,
                          fontSize: 12,
                        ),
                      ),
                      if ('${inspection['notes'] ?? ''}'.isNotEmpty) ...[
                        const SizedBox(height: 8),
                        Text(_text(inspection, 'notes')),
                      ],
                      for (final photo in {
                        'Foto sebelum QC': inspection['photoBeforeUrl'],
                        'Foto hasil QC': inspection['evidencePhotoUrl'],
                      }.entries)
                        if (photo.value != null &&
                            '${photo.value}'.isNotEmpty) ...[
                          const SizedBox(height: 12),
                          Text(photo.key),
                          const SizedBox(height: 8),
                          Image.network(
                            '${photo.value}',
                            height: 180,
                            width: double.infinity,
                            fit: BoxFit.contain,
                            errorBuilder: (_, _, _) =>
                                const Text('Foto gagal dimuat.'),
                          ),
                        ],
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Riwayat QC')),
    body: Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            children: [
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _pickDates,
                      icon: const Icon(Icons.date_range),
                      label: Text(
                        '${DateFormat('dd MMM yyyy').format(_range.start)} - ${DateFormat('dd MMM yyyy').format(_range.end)}',
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Reset filter',
                    icon: const Icon(Icons.filter_alt_off),
                    onPressed: () {
                      setState(() {
                        _unit = null;
                        _division = null;
                        _result = null;
                        final today = DateTime.now();
                        _range = DateTimeRange(
                          start: DateTime(today.year, today.month, today.day),
                          end: DateTime(today.year, today.month, today.day),
                        );
                      });
                      _load();
                    },
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 12,
                children: [
                  _filter(
                    'Unit',
                    _unit,
                    _units,
                    (v) => setState(() => _unit = v),
                  ),
                  _filter(
                    'Divisi',
                    _division,
                    _divisions,
                    (v) => setState(() => _division = v),
                  ),
                  _filter('Hasil', _result, const [
                    {'value': 'LOLOS', 'label': 'Lolos'},
                    {'value': 'TIDAK_LOLOS', 'label': 'Tidak lolos'},
                  ], (v) => setState(() => _result = v)),
                ],
              ),
            ],
          ),
        ),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              children: [
                Expanded(child: Text(_error!)),
                TextButton(onPressed: _load, child: const Text('Coba lagi')),
              ],
            ),
          ),
        Expanded(
          child: RefreshIndicator(
            onRefresh: _load,
            child: ListView.separated(
              controller: _scroll,
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
              itemCount: _items.length + 1,
              separatorBuilder: (_, _) => const SizedBox(height: 8),
              itemBuilder: (context, index) {
                if (index == _items.length) {
                  return _loading
                      ? const Center(
                          child: Padding(
                            padding: EdgeInsets.all(24),
                            child: CircularProgressIndicator(),
                          ),
                        )
                      : _items.isEmpty && _error == null
                      ? const Padding(
                          padding: EdgeInsets.all(24),
                          child: Text('Belum ada riwayat QC untuk filter ini.'),
                        )
                      : const SizedBox.shrink();
                }
                final item = _items[index];
                return Card(
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: InkWell(
                    onTap: () => _detail(item),
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _text(item, 'panelName'),
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                          if (_text(item, 'jobName') !=
                              _text(item, 'panelName')) ...[
                            const SizedBox(height: 6),
                            Text(_text(item, 'jobName')),
                          ],
                          const SizedBox(height: 12),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              for (final inspection in _latestInspectionByLevel(
                                item,
                              ))
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 6,
                                  ),
                                  decoration: BoxDecoration(
                                    color: inspection['resultStatus'] == 'LOLOS'
                                        ? Colors.green.withValues(alpha: 0.12)
                                        : Colors.red.withValues(alpha: 0.12),
                                    borderRadius: BorderRadius.circular(8),
                                    border: Border.all(
                                      color:
                                          inspection['resultStatus'] == 'LOLOS'
                                          ? Colors.green.withValues(alpha: 0.35)
                                          : Colors.red.withValues(alpha: 0.35),
                                    ),
                                  ),
                                  child: Text(
                                    '${_qcLevelLabel('${inspection['qcLevel'] ?? ''}')} · ${_qcResultLabel(inspection)}',
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w700,
                                      color:
                                          inspection['resultStatus'] == 'LOLOS'
                                          ? Colors.green
                                          : Colors.red,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                          const SizedBox(height: 4),
                          Text(
                            '${_inspectionCount(item)} · terakhir ${_timeOnly(item['inspectionDate'])}',
                            style: TextStyle(
                              color: AppColors.textMuted,
                              fontSize: 12,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      ],
    ),
  );
}

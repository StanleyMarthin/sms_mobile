/*
Tujuan: Halaman QC legacy.
Caller: Router /qc dan notifikasi QC.
Dependensi: QcRepository, RemoteQcDataSource, RBAC/session, upload/camera helpers.
Main Functions: QcTab, QcUnitsPage, QcItemsPage, QcSubmitPage.
Side Effects: HTTP read/submit QC legacy, upload foto, SharedPreferences draft.
*/

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:intl/intl.dart';
import 'package:http/http.dart' as http;

import '../../../../core/auth/rbac.dart';
import '../../../../core/constants/app_colors.dart';
import '../../../../core/di/injection.dart';
import '../../../../core/errors/error_message.dart';
import '../../../../core/session/session_manager.dart';
import '../../../../core/utils/time_parser.dart';
import '../../../../core/widgets/duration_input.dart';
import '../../../../core/widgets/in_app_camera_page.dart';
import '../../data/datasources/remote_qc_datasource.dart';
import '../../domain/entities/qc_item.dart';
import '../../domain/repositories/qc_repository.dart';
import '../../../job_plan/data/datasources/job_plan_datasource.dart';
import 'qc_history_page.dart';

String _qcStartedAtKey(String coreId) => 'qc_started_at_$coreId';

// ─── PAGE 1: LIST DIVISI (TAB UTAMA) ──────────────────────────────────────────

class QcTab extends StatefulWidget {
  const QcTab({super.key, this.focusCoreId});

  final String? focusCoreId;

  @override
  State<QcTab> createState() => _QcTabState();
}

class _QcTabState extends State<QcTab> {
  late final QcRepository _repo;
  List<QcDivision> _divisions = [];
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    _repo = sl<QcRepository>();
    _loadDivisions();
    _checkAutoRecover();
  }

  Future<void> _checkAutoRecover() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final itemStr = prefs.getString('pending_qc_item');
      final passed = prefs.getBool('pending_qc_passed') ?? true;

      if (itemStr != null) {
        final item = QcItem.fromJson(itemStr);
        final startedAt =
            DateTime.tryParse(
              prefs.getString(_qcStartedAtKey(item.coreId)) ?? '',
            ) ??
            DateTime.now();
        if (!mounted) return;

        WidgetsBinding.instance.addPostFrameCallback((_) {
          Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) => QcSubmitPage(
                item: item,
                passed: passed,
                startedAt: startedAt,
              ),
            ),
          );
        });
      }
    } catch (_) {}
  }

  Future<void> _loadDivisions() async {
    final divs = await _repo.getDivisions();
    if (!mounted) return;
    setState(() {
      _divisions = divs;
      _isLoading = false;
    });

    // Pindah otomatis jika dipanggil lewat notifikasi (ada focusCoreId)
    // Walaupun user menekan notifikasi, logic notif mungkin di handle di main.
    // Tapi jika ada focusCoreId, idealnya BE sudah return Divisi.
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Align(
          alignment: Alignment.centerRight,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: TextButton.icon(
              icon: const Icon(Icons.history),
              label: const Text('Riwayat QC'),
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const QcHistoryPage()),
              ),
            ),
          ),
        ),
        Expanded(child: _buildDivisions(context)),
      ],
    );
  }

  Widget _buildDivisions(BuildContext context) {
    if (_isLoading) {
      return Center(child: CircularProgressIndicator());
    }

    if (_divisions.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.domain_disabled,
              size: 56,
              color: AppColors.textDisabled,
            ),
            SizedBox(height: 16),
            Text(
              'Tidak ada data divisi QC',
              style: TextStyle(fontSize: 15, color: AppColors.textMuted),
            ),
          ],
        ),
      );
    }

    return ListView.separated(
      padding: EdgeInsets.all(16),
      itemCount: _divisions.length,
      separatorBuilder: (_, __) => SizedBox(height: 12),
      itemBuilder: (context, i) {
        final div = _divisions[i];
        return InkWell(
          onTap: () {
            Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => QcUnitsPage(
                  divisionId: div.divisionId,
                  divisionName: div.divisionName,
                ),
              ),
            );
          },
          borderRadius: BorderRadius.circular(12),
          child: Container(
            padding: EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: AppColors.surfaceCard,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: AppColors.border),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        div.divisionName,
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                          color: AppColors.textPrimary,
                        ),
                      ),
                      SizedBox(height: 4),
                      Text(
                        div.totalItem > 0
                            ? '${div.totalItem} antrian pekerjaan'
                            : 'Ketuk untuk memuat antrian QC',
                        style: TextStyle(
                          fontSize: 13,
                          color: AppColors.textMuted,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

// ─── PAGE 2: LIST UNIT PROGRESS (DALAM DIVISI) ───────────────────────────────

class QcUnitsPage extends StatefulWidget {
  final String divisionId;
  final String divisionName;

  const QcUnitsPage({
    super.key,
    required this.divisionId,
    required this.divisionName,
  });

  @override
  State<QcUnitsPage> createState() => _QcUnitsPageState();
}

class _QcUnitsPageState extends State<QcUnitsPage> {
  late final QcRepository _repo;
  List<QcUnitGroup> _unitGroups = [];
  bool _isLoading = true;
  bool _isFetchingMore = false;

  // Pagination States
  int _page = 1;
  bool _hasMore = true;
  final ScrollController _scrollController = ScrollController();

  @override
  void initState() {
    super.initState();
    _repo = sl<QcRepository>();
    _scrollController.addListener(_onScroll);
    _loadUnits();
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (_scrollController.position.pixels >=
        _scrollController.position.maxScrollExtent - 200) {
      if (!_isLoading && !_isFetchingMore && _hasMore) {
        _loadMoreUnits();
      }
    }
  }

  Future<void> _loadUnits() async {
    try {
      _page = 1;
      final response = await _repo.getQcItems(
        divisionId: widget.divisionId,
        page: _page,
      );
      if (!mounted) return;
      setState(() {
        _unitGroups = response.groups;
        _hasMore = response.hasMore;
        _isLoading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _unitGroups = [];
        _hasMore = false;
        _isLoading = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            friendlyMessage(error, fallback: 'Gagal memuat antrian QC.'),
          ),
          backgroundColor: AppColors.statusLocked,
        ),
      );
    }
  }

  Future<void> _loadMoreUnits() async {
    setState(() {
      _isFetchingMore = true;
    });

    try {
      _page++;
      final response = await _repo.getQcItems(
        divisionId: widget.divisionId,
        page: _page,
      );
      if (!mounted) return;

      setState(() {
        _hasMore = response.hasMore;

        // Append data by unit Id grouping
        for (final newGroup in response.groups) {
          final existingIdx = _unitGroups.indexWhere(
            (g) => g.unitId == newGroup.unitId,
          );
          if (existingIdx >= 0) {
            // Add jobdescs into existing unit group
            final existingJobdescs = List<QcItem>.from(
              _unitGroups[existingIdx].jobdescs,
            );
            existingJobdescs.addAll(newGroup.jobdescs);

            _unitGroups[existingIdx] = QcUnitGroup(
              unitId: newGroup.unitId,
              unitName: newGroup.unitName,
              jobdescs: existingJobdescs,
            );
          } else {
            // Add entirely new unit group entry
            _unitGroups.add(newGroup);
          }
        }

        _isFetchingMore = false;
      });
    } catch (error) {
      if (!mounted) return;
      if (_page > 1) _page--;
      setState(() {
        _hasMore = false;
        _isFetchingMore = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            friendlyMessage(
              error,
              fallback: 'Gagal memuat halaman QC berikutnya.',
            ),
          ),
          backgroundColor: AppColors.statusLocked,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        title: Text('Divisi ${widget.divisionName}'),
        backgroundColor: AppColors.surfaceCard,
      ),
      body: _isLoading
          ? Center(child: CircularProgressIndicator())
          : _unitGroups.isEmpty
          ? Center(
              child: Text(
                'Tidak ada unit menunggu QC.',
                style: TextStyle(color: AppColors.textMuted),
              ),
            )
          : ListView.separated(
              controller: _scrollController,
              padding: EdgeInsets.all(16),
              itemCount: _unitGroups.length + (_hasMore ? 1 : 0),
              separatorBuilder: (_, __) => SizedBox(height: 12),
              itemBuilder: (ctx, i) {
                if (i == _unitGroups.length) {
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    if (!_isLoading && !_isFetchingMore && _hasMore) {
                      _loadMoreUnits();
                    }
                  });
                  return Padding(
                    padding: EdgeInsets.symmetric(vertical: 16),
                    child: Center(
                      child: SizedBox(
                        width: 24,
                        height: 24,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    ),
                  );
                }

                final unit = _unitGroups[i];

                return InkWell(
                  onTap: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => QcItemsPage(
                          divisionId: widget.divisionId,
                          divisionName: widget.divisionName,
                          unitId: unit.unitId,
                          unitName: unit.unitName,
                          initialItems: unit.jobdescs,
                        ),
                      ),
                    ).then((_) => _loadUnits()); // Reload when going back
                  },
                  borderRadius: BorderRadius.circular(12),
                  child: Container(
                    padding: EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: AppColors.surfaceCard,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: AppColors.border),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                unit.unitName,
                                style: TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w600,
                                  color: AppColors.textPrimary,
                                ),
                              ),
                              SizedBox(height: 4),
                              Text(
                                'Ketuk untuk memuat jobdesc QC',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: AppColors.textMuted,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
    );
  }
}

// ─── PAGE 3: ITEMS + DEBOUNCE SEARCH (DALAM UNIT) ─────────────────────────

class QcItemsPage extends StatefulWidget {
  final String divisionId;
  final String divisionName;
  final String unitId;
  final String unitName;
  final List<QcItem> initialItems;

  const QcItemsPage({
    super.key,
    required this.divisionId,
    required this.divisionName,
    required this.unitId,
    required this.unitName,
    required this.initialItems,
  });

  @override
  State<QcItemsPage> createState() => _QcItemsPageState();
}

class _QcItemsPageState extends State<QcItemsPage> {
  late final QcRepository _repo;
  List<QcItem> _items = [];
  bool _isLoading = true;
  final Set<String> _picFilters = {};

  Timer? _debounce;
  final TextEditingController _searchCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _repo = sl<QcRepository>();
    _items = widget.initialItems;
    _loadItems();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _searchCtrl.dispose();
    super.dispose();
  }

  void _onSearchChanged(String query) {
    if (_debounce?.isActive ?? false) _debounce!.cancel();
    _debounce = Timer(Duration(milliseconds: 500), () {
      if (query.isNotEmpty && query.length >= 3) {
        _loadItems(search: query);
      } else if (query.isEmpty) {
        _loadItems();
      }
    });
  }

  Future<void> _loadItems({String? search}) async {
    setState(() => _isLoading = true);
    final groups = await _repo.getQcItems(
      divisionId: widget.divisionId,
      unitId: widget.unitId,
      search: search,
    );
    if (!mounted) return;
    setState(() {
      _isLoading = false;
      _items = groups.groups.expand((g) => g.jobdescs).toList();
      _picFilters.removeWhere(
        (pic) => !_items.any((item) => _picFilterValue(item) == pic),
      );
    });
  }

  List<QcItem> get _antrianItems => _items
      .where(
        (i) =>
            i.countdownStatus == 'READY_QC' ||
            i.countdownStatus == 'WAITING_QC' ||
            i.countdownStatus == 'QC_READY',
      )
      .toList();

  String _picLabel(QcItem item) {
    final pic = item.picName?.trim();
    return pic == null || pic.isEmpty ? 'PIC belum tersedia' : pic;
  }

  String _picFilterValue(QcItem item) => _picLabel(item).toUpperCase();

  List<_QcFilterOption> get _picOptions {
    final byValue = <String, _QcFilterOption>{};
    for (final item in _antrianItems) {
      final value = _picFilterValue(item);
      final label = _picLabel(item);
      final existing = byValue[value];
      byValue[value] = _QcFilterOption(
        value: value,
        label: label,
        count: (existing?.count ?? 0) + 1,
      );
    }
    return byValue.values.toList()..sort((a, b) => a.label.compareTo(b.label));
  }

  List<QcItem> get _visibleItems {
    final items = _antrianItems.where((item) {
      if (_picFilters.isNotEmpty &&
          !_picFilters.contains(_picFilterValue(item))) {
        return false;
      }
      return true;
    }).toList();

    items.sort((a, b) => a.jobName.compareTo(b.jobName));
    return items;
  }

  void _resetFilters() {
    _searchCtrl.clear();
    setState(() {
      _picFilters.clear();
    });
    _loadItems();
  }

  Future<void> _openPicFilter() async {
    final draft = Set<String>.from(_picFilters);
    var query = '';
    final result = await showModalBottomSheet<Set<String>>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.surfaceCard,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setSheetState) {
            final options = _picOptions
                .where((item) => item.label.toLowerCase().contains(query))
                .toList();
            return SafeArea(
              child: FractionallySizedBox(
                heightFactor: 0.72,
                child: Padding(
                  padding: EdgeInsets.fromLTRB(18, 16, 18, 18),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              'PIC',
                              style: TextStyle(
                                color: AppColors.textPrimary,
                                fontSize: 18,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                          IconButton(
                            onPressed: () => Navigator.pop(ctx),
                            icon: Icon(
                              Icons.close_rounded,
                              color: AppColors.textMuted,
                            ),
                          ),
                        ],
                      ),
                      SizedBox(height: 10),
                      TextField(
                        onChanged: (value) {
                          setSheetState(() {
                            query = value.trim().toLowerCase();
                          });
                        },
                        style: TextStyle(color: AppColors.textPrimary),
                        decoration: InputDecoration(
                          hintText: 'Cari PIC',
                          hintStyle: TextStyle(color: AppColors.textMuted),
                          prefixIcon: Icon(
                            Icons.search_rounded,
                            color: AppColors.textMuted,
                          ),
                          filled: true,
                          fillColor: AppColors.surfaceInput,
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                            borderSide: BorderSide(color: AppColors.border),
                          ),
                        ),
                      ),
                      SizedBox(height: 10),
                      Expanded(
                        child: options.isEmpty
                            ? Center(
                                child: Text(
                                  'Tidak ada PIC.',
                                  style: TextStyle(color: AppColors.textMuted),
                                ),
                              )
                            : ListView.builder(
                                itemCount: options.length,
                                itemBuilder: (_, index) {
                                  final item = options[index];
                                  final checked = draft.contains(item.value);
                                  return CheckboxListTile(
                                    value: checked,
                                    activeColor: AppColors.gold,
                                    checkColor: AppColors.background,
                                    contentPadding: EdgeInsets.zero,
                                    title: Text(
                                      item.label,
                                      style: TextStyle(
                                        color: AppColors.textPrimary,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                    subtitle: Text(
                                      '${item.count} pekerjaan',
                                      style: TextStyle(
                                        color: AppColors.textMuted,
                                      ),
                                    ),
                                    onChanged: (value) {
                                      setSheetState(() {
                                        if (value == true) {
                                          draft.add(item.value);
                                        } else {
                                          draft.remove(item.value);
                                        }
                                      });
                                    },
                                  );
                                },
                              ),
                      ),
                      Row(
                        children: [
                          Expanded(
                            child: OutlinedButton(
                              onPressed: () => Navigator.pop(ctx, <String>{}),
                              child: Text('Reset'),
                            ),
                          ),
                          SizedBox(width: 12),
                          Expanded(
                            child: FilledButton(
                              onPressed: () => Navigator.pop(ctx, draft),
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
                ),
              ),
            );
          },
        );
      },
    );
    if (result == null || !mounted) return;
    setState(() {
      _picFilters
        ..clear()
        ..addAll(result);
    });
  }

  @override
  Widget build(BuildContext context) {
    final session = sl<SessionManager>();
    final canSubmit = hasPermission(session.role, Permission.qcSubmit);
    final activeFilterCount = _picFilters.length;

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(widget.unitName, style: TextStyle(fontSize: 16)),
            Text(
              'Divisi ${widget.divisionName}',
              style: TextStyle(fontSize: 11, color: AppColors.textMuted),
            ),
          ],
        ),
        backgroundColor: AppColors.surfaceCard,
      ),
      body: Column(
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(16, 12, 16, 8),
            child: Column(
              children: [
                TextField(
                  controller: _searchCtrl,
                  style: TextStyle(color: AppColors.textPrimary),
                  decoration: InputDecoration(
                    hintText: 'Cari panel/section/pekerjaan...',
                    prefixIcon: Icon(Icons.search, color: AppColors.textMuted),
                    suffixIcon: _searchCtrl.text.isEmpty
                        ? null
                        : IconButton(
                            tooltip: 'Bersihkan pencarian',
                            icon: Icon(Icons.close_rounded, size: 18),
                            color: AppColors.textMuted,
                            onPressed: () {
                              _searchCtrl.clear();
                              _loadItems();
                            },
                          ),
                    filled: true,
                    fillColor: AppColors.surfaceInput,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: BorderSide.none,
                    ),
                    contentPadding: EdgeInsets.symmetric(vertical: 0),
                  ),
                  onChanged: (value) {
                    setState(() {});
                    _onSearchChanged(value);
                  },
                ),
                SizedBox(height: 8),
                _buildCompactFilters(activeFilterCount),
              ],
            ),
          ),
          Expanded(
            child: _isLoading
                ? Center(child: CircularProgressIndicator())
                : _buildList(_visibleItems, canSubmit),
          ),
        ],
      ),
    );
  }

  Widget _buildCompactFilters(int activeFilterCount) {
    return Row(
      children: [
        Expanded(
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                _MiniFilterButton(
                  icon: Icons.fact_check_rounded,
                  label: 'Ready QC',
                  selected: true,
                  onTap: () {},
                ),
                SizedBox(width: 8),
                _MiniFilterButton(
                  icon: Icons.person_outline_rounded,
                  label: activeFilterCount > 0
                      ? 'PIC ($activeFilterCount)'
                      : 'PIC',
                  selected: activeFilterCount > 0,
                  onTap: _openPicFilter,
                ),
              ],
            ),
          ),
        ),
        SizedBox(width: 8),
        IconButton(
          tooltip: activeFilterCount > 0 ? 'Reset filter' : 'Refresh data',
          onPressed: activeFilterCount > 0 ? _resetFilters : () => _loadItems(),
          icon: Icon(
            activeFilterCount > 0
                ? Icons.filter_alt_off_rounded
                : Icons.refresh_rounded,
            size: 20,
          ),
          color: activeFilterCount > 0 ? AppColors.gold : AppColors.textMuted,
          constraints: BoxConstraints.tightFor(width: 40, height: 40),
          padding: EdgeInsets.zero,
        ),
      ],
    );
  }

  Widget _buildList(List<QcItem> items, bool canSubmit) {
    if (items.isEmpty) {
      return Center(
        child: Text(
          'Tidak ada data.',
          style: TextStyle(color: AppColors.textMuted),
        ),
      );
    }
    return ListView.builder(
      padding: EdgeInsets.symmetric(horizontal: 16),
      itemCount: items.length,
      itemBuilder: (ctx, i) {
        final item = items[i];
        return _QcCard(
          item: item,
          canSubmit: canSubmit,
          onAction: (passed, startedAt) async {
            // Push ke form submit
            final res = await Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => QcSubmitPage(
                  item: item,
                  passed: passed,
                  startedAt: startedAt,
                ),
              ),
            );
            if (res == true) {
              // Jika submit sukses (T/F return true untuk sukses flow), load ulang flat list.
              final query = _searchCtrl.text.trim();
              _loadItems(search: query.length >= 3 ? query : null);
            }
          },
        );
      },
    );
  }
}

class _MiniFilterButton extends StatelessWidget {
  const _MiniFilterButton({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final color = selected ? AppColors.gold : AppColors.textMuted;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(20),
      child: Container(
        height: 36,
        constraints: BoxConstraints(maxWidth: 132),
        padding: EdgeInsets.symmetric(horizontal: 10),
        decoration: BoxDecoration(
          color: selected
              ? AppColors.gold.withValues(alpha: 0.12)
              : AppColors.surfaceInput,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: selected
                ? AppColors.gold.withValues(alpha: 0.45)
                : AppColors.border,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 16, color: color),
            SizedBox(width: 6),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  color: color,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _QcFilterOption {
  const _QcFilterOption({
    required this.value,
    required this.label,
    required this.count,
  });

  final String value;
  final String label;
  final int count;
}

// ─── PAGE 4: FORM SUBMIT FULL SCREEN ───────────────────────────────────────

class QcSubmitPage extends StatefulWidget {
  const QcSubmitPage({
    super.key,
    required this.item,
    required this.passed,
    required this.startedAt,
  });

  final QcItem item;
  final bool passed;
  final DateTime startedAt;

  @override
  State<QcSubmitPage> createState() => _QcSubmitPageState();
}

class _QcSubmitPageState extends State<QcSubmitPage> {
  final _notesCtrl = TextEditingController();
  final _reworkStartCtrl = TextEditingController(text: '07:00');
  final _reworkFinishCtrl = TextEditingController(text: '16:00');
  final _reworkDescriptionCtrl = TextEditingController();
  double? _reworkHours = 7.0;

  String? _selectedUserId;
  List<Map<String, dynamic>> _availableUsers = [];

  DateTime? _reworkDate;
  String? _photoBeforeUrl;
  String? _evidencePhotoUrl;
  File? _photoBeforeLocal;
  File? _evidencePhotoLocal;

  bool _isUploadingBefore = false;
  bool _isUploadingEvidence = false;
  bool _reworkIsOvertime = false;
  bool _reworkIsPriority = false;

  SessionManager get _session => sl<SessionManager>();

  bool get _needsDirectReworkPlan => !_session.isKdAccess;

  String? _safeCurrentRoute() {
    try {
      return GoRouterState.of(context).uri.toString();
    } catch (_) {
      return ModalRoute.of(context)?.settings.name;
    }
  }

  bool _isSubmitting = false;

  @override
  void initState() {
    super.initState();
    if (!widget.passed && _needsDirectReworkPlan) {
      _loadUsers();
    }
    _loadDraft();
  }

  @override
  void dispose() {
    _notesCtrl.dispose();
    _reworkStartCtrl.dispose();
    _reworkFinishCtrl.dispose();
    _reworkDescriptionCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadDraft() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final draftStr = prefs.getString('pending_qc_form');
      if (draftStr != null) {
        final map = jsonDecode(draftStr) as Map<String, dynamic>;
        if (map['notes'] != null) {
          _notesCtrl.text = map['notes'];
        }
        if (map['reworkHours'] != null) {
          _reworkHours = map['reworkHours'] is num
              ? (map['reworkHours'] as num).toDouble()
              : TimeParser.parseHHmmToDecimal(map['reworkHours'].toString());
        }
        if (map['selectedUserId'] != null) {
          _selectedUserId = map['selectedUserId'];
        }
        if (map['reworkDate'] != null) {
          _reworkDate = DateTime.tryParse(map['reworkDate']);
        }
        if (map['reworkStartTime'] != null) {
          _reworkStartCtrl.text = map['reworkStartTime'];
        }
        if (map['reworkFinishTime'] != null) {
          _reworkFinishCtrl.text = map['reworkFinishTime'];
        }
        if (map['reworkDescription'] != null) {
          _reworkDescriptionCtrl.text = map['reworkDescription'];
        }
        _reworkIsOvertime = map['reworkIsOvertime'] == true;
        _reworkIsPriority = map['reworkIsPriority'] == true;
        if (map['photoBeforeUrl'] != null) {
          _photoBeforeUrl = map['photoBeforeUrl'];
        }
        if (map['evidencePhotoUrl'] != null) {
          _evidencePhotoUrl = map['evidencePhotoUrl'];
        }
        if (map['photoBeforeLocal'] != null) {
          _photoBeforeLocal = File(map['photoBeforeLocal']);
        }
        if (map['evidencePhotoLocal'] != null) {
          _evidencePhotoLocal = File(map['evidencePhotoLocal']);
        }
        setState(() {});
      }
    } catch (_) {}
  }

  Future<void> _triggerAutoSave() async {
    try {
      final prefs = await SharedPreferences.getInstance();

      // Save Item and Passed boolean
      await prefs.setString('pending_qc_item', widget.item.toJson());
      await prefs.setBool('pending_qc_passed', widget.passed);

      // Save Form data
      final draftMap = {
        'notes': _notesCtrl.text.isNotEmpty ? _notesCtrl.text : null,
        'reworkHours': _reworkHours != null
            ? TimeParser.formatDecimalToHHmm(_reworkHours!)
            : null,
        'selectedUserId': _selectedUserId,
        'reworkDate': _reworkDate?.toIso8601String(),
        'reworkStartTime': _reworkStartCtrl.text.isNotEmpty
            ? _reworkStartCtrl.text
            : null,
        'reworkFinishTime': _reworkFinishCtrl.text.isNotEmpty
            ? _reworkFinishCtrl.text
            : null,
        'reworkDescription': _reworkDescriptionCtrl.text.isNotEmpty
            ? _reworkDescriptionCtrl.text
            : null,
        'reworkIsOvertime': _reworkIsOvertime,
        'reworkIsPriority': _reworkIsPriority,
        'photoBeforeUrl': _photoBeforeUrl,
        'evidencePhotoUrl': _evidencePhotoUrl,
        'photoBeforeLocal': _photoBeforeLocal?.path,
        'evidencePhotoLocal': _evidencePhotoLocal?.path,
      };
      await prefs.setString('pending_qc_form', jsonEncode(draftMap));
    } catch (_) {}
  }

  Future<void> _loadUsers() async {
    try {
      final jobDs = sl<JobPlanDataSource>();
      final data = await jobDs.getDropdowns();
      if (!mounted) return;
      setState(() {
        _availableUsers = data['users'] ?? [];
      });
    } catch (_) {}
  }

  String _formatDate(DateTime date) =>
      '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';

  String _formatDateLabel(DateTime date) =>
      DateFormat('d MMM yyyy', 'id_ID').format(date);

  String? _clockOrNull(TextEditingController controller) {
    final raw = controller.text.trim();
    if (raw.isEmpty) return null;
    final parsed = TimeParser.parseTimeOfDay(raw);
    if (parsed == null) return null;
    return '${parsed.hour.toString().padLeft(2, '0')}:${parsed.minute.toString().padLeft(2, '0')}';
  }

  int get _inspectionDurationMinutes {
    final diff = DateTime.now().difference(widget.startedAt).inMinutes;
    return diff < 1 ? 1 : diff;
  }

  Future<String?> _uploadPhoto(File file, String type) async {
    final remoteDs = sl<RemoteQcDataSource>();
    final session = sl<SessionManager>();

    final now = DateTime.now();
    final monthNames = [
      '',
      'Januari',
      'Februari',
      'Maret',
      'April',
      'Mei',
      'Juni',
      'Juli',
      'Agustus',
      'September',
      'Oktober',
      'November',
      'Desember',
    ];
    final monthFolder = monthNames[now.month];
    final tanggal = DateFormat('yyyy-MM-dd').format(now);

    final unit = _sanitizePath(widget.item.unitName);
    final div = _sanitizePath(session.divisionName ?? 'DIVISI');
    final job = _sanitizePath(widget.item.jobName);
    final panel = _sanitizePath(widget.item.panelName);
    final safeType = _sanitizePath(type);

    // Path: unit/divisi/Bulan/tanggal/{jobdesc} {panel}_{type} QC.jpg
    final filename =
        '$unit/$div/$monthFolder/$tanggal/$job ${panel}_$safeType QC.jpg';

    try {
      final ticket = await remoteDs.getQcUploadTicket(filename);
      final uploadUrl = ticket['upload_url'] ?? '';
      final publicUrl = ticket['public_url'] ?? '';
      if (uploadUrl.isEmpty || publicUrl.isEmpty) {
        throw Exception('Tiket upload QC tidak valid.');
      }

      // Simple PUT — much more reliable than StreamedRequest on mobile networks
      final bytes = await file.readAsBytes();
      final response = await http
          .put(
            Uri.parse(uploadUrl),
            headers: {
              'Content-Type': 'image/jpeg',
              'Content-Length': bytes.length.toString(),
            },
            body: bytes,
          )
          .timeout(Duration(seconds: 60));

      if (response.statusCode == 200 || response.statusCode == 204) {
        return publicUrl;
      }

      throw Exception('HTTP ${response.statusCode}: ${response.body}');
    } catch (e) {
      debugPrint("UPLOAD S3 ERROR: $e");
      rethrow;
    }
  }

  static String _sanitizePath(String value) {
    return value
        .replaceAll('/', '-')
        .replaceAll(RegExp(r'[^a-zA-Z0-9_\- ]'), '_')
        .trim();
  }

  Future<void> _pickAndUpload(bool isBefore) async {
    final slot = isBefore ? 'before' : 'evidence';
    final label = isBefore ? 'Foto QC 1 (Before)' : 'Foto QC 2 (Evidence)';
    final currentRoute = _safeCurrentRoute();
    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);

    // Auto-save context
    try {
      final prefs = await SharedPreferences.getInstance();
      String? targetRoute = currentRoute;
      if (targetRoute != null &&
          targetRoute.isNotEmpty &&
          !targetRoute.contains('qcId=')) {
        targetRoute += targetRoute.contains('?') ? '&' : '?';
        targetRoute += 'qcId=${widget.item.coreId}';
      }
      if (targetRoute != null && targetRoute.isNotEmpty) {
        await prefs.setString('pending_camera_route', targetRoute);
      }
      await prefs.setString('pending_camera_slot', slot);
    } catch (_) {}
    await _triggerAutoSave();

    // Open In-App Camera (no OOM risk)
    final path = await navigator.push<String>(
      MaterialPageRoute(
        builder: (_) => InAppCameraPage(slot: slot, label: label),
        fullscreenDialog: true,
      ),
    );

    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove('pending_camera_slot');
    } catch (_) {}

    if (!mounted || path == null) return;

    final xfile = XFile(path);
    await _uploadPickedFile(xfile, isBefore, messenger);
  }

  Future<void> _uploadPickedFile(
    XFile pickedFile,
    bool isBefore,
    ScaffoldMessengerState messenger,
  ) async {
    if (!mounted) return;
    setState(() {
      if (isBefore) {
        _isUploadingBefore = true;
      } else {
        _isUploadingEvidence = true;
      }
    });

    try {
      final url = await _uploadPhoto(
        File(pickedFile.path),
        isBefore ? 'QC 1' : 'QC 2',
      );

      if (!mounted) return;
      setState(() {
        if (isBefore) {
          _photoBeforeUrl = url;
          _photoBeforeLocal = File(pickedFile.path);
          _isUploadingBefore = false;
        } else {
          _evidencePhotoUrl = url;
          _evidencePhotoLocal = File(pickedFile.path);
          _isUploadingEvidence = false;
        }
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        if (isBefore) {
          _isUploadingBefore = false;
        } else {
          _isUploadingEvidence = false;
        }
      });
      messenger.showSnackBar(
        SnackBar(
          content: Text(friendlyMessage(e, fallback: 'Gagal upload foto')),
          backgroundColor: AppColors.statusLocked,
          duration: Duration(seconds: 4),
        ),
      );
    }
  }

  Future<void> _submitData() async {
    final needsDirectReworkPlan = !widget.passed && _needsDirectReworkPlan;
    final reworkStartTime = needsDirectReworkPlan
        ? _clockOrNull(_reworkStartCtrl)
        : null;
    final reworkFinishTime = needsDirectReworkPlan
        ? _clockOrNull(_reworkFinishCtrl)
        : null;

    if (needsDirectReworkPlan) {
      if (_reworkDate == null ||
          _selectedUserId == null ||
          (_reworkHours == null || _reworkHours == 0)) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Tanggal, pekerja, dan jam rework wajib diisi.'),
          ),
        );
        return;
      }
      if ((_reworkStartCtrl.text.trim().isNotEmpty &&
              reworkStartTime == null) ||
          (_reworkFinishCtrl.text.trim().isNotEmpty &&
              reworkFinishTime == null)) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Jam rework harus format HH:mm.')),
        );
        return;
      }
    }

    setState(() => _isSubmitting = true);
    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);

    try {
      final repo = sl<QcRepository>();
      await repo.submitQc(
        coreId: widget.item.coreId,
        action: widget.passed ? 'lolos' : 'tidak_lolos',
        notes: _notesCtrl.text.trim().isEmpty ? null : _notesCtrl.text.trim(),
        inspectionDurationMinutes: _inspectionDurationMinutes,
        photoBeforeUrl: _photoBeforeUrl,
        evidencePhotoUrl: _evidencePhotoUrl,
        reworkDate: needsDirectReworkPlan ? _formatDate(_reworkDate!) : null,
        reworkAssignedUser: needsDirectReworkPlan ? _selectedUserId : null,
        reworkDailyHours: needsDirectReworkPlan
            ? TimeParser.formatDecimalToHHmm(_reworkHours ?? 7.0)
            : null,
        reworkStartTime: reworkStartTime,
        reworkFinishTime: reworkFinishTime,
        reworkDescription:
            needsDirectReworkPlan &&
                _reworkDescriptionCtrl.text.trim().isNotEmpty
            ? _reworkDescriptionCtrl.text.trim()
            : null,
        reworkIsOvertime: needsDirectReworkPlan ? _reworkIsOvertime : null,
        reworkIsPriority: needsDirectReworkPlan ? _reworkIsPriority : null,
      );

      if (!mounted) return;

      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.remove('pending_qc_item');
        await prefs.remove('pending_qc_passed');
        await prefs.remove('pending_qc_form');
        await prefs.remove(_qcStartedAtKey(widget.item.coreId));
      } catch (_) {}

      messenger.showSnackBar(
        SnackBar(
          content: Text(
            widget.passed
                ? 'QC Lolos berhasil disimpan.'
                : needsDirectReworkPlan
                ? 'QC tidak lolos. Draft rework tersedia di Job Plan.'
                : 'QC Tidak Lolos — notifikasi dikirim ke KD.',
          ),
          backgroundColor: AppColors.statusDone,
        ),
      );
      navigator.pop(true); // Success
    } catch (e) {
      messenger.showSnackBar(
        SnackBar(
          content: Text(friendlyMessage(e, fallback: 'Gagal submit QC')),
          backgroundColor: AppColors.statusLocked,
        ),
      );
      setState(() => _isSubmitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        title: Text(widget.passed ? 'Lolos QC' : 'Tidak Lolos QC'),
        backgroundColor: AppColors.surfaceCard,
      ),
      body: SingleChildScrollView(
        padding: EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Header Pekerjaan
            Container(
              width: double.infinity,
              padding: EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: widget.passed
                    ? AppColors.statusDone.withValues(alpha: 0.1)
                    : AppColors.statusLocked.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                  color: widget.passed
                      ? AppColors.statusDone.withValues(alpha: 0.3)
                      : AppColors.statusLocked.withValues(alpha: 0.3),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    widget.item.panelName,
                    style: TextStyle(fontWeight: FontWeight.w600),
                  ),
                  SizedBox(height: 4),
                  Text(
                    widget.item.jobName,
                    style: TextStyle(
                      fontSize: 12,
                      color: AppColors.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
            SizedBox(height: 20),

            // Form
            TextField(
              controller: _notesCtrl,
              minLines: 2,
              maxLines: 4,
              style: TextStyle(color: AppColors.textPrimary),
              decoration: InputDecoration(
                labelText: 'Catatan QC',
                filled: true,
                fillColor: AppColors.surfaceInput,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                  borderSide: BorderSide.none,
                ),
              ),
            ),
            SizedBox(height: 12),

            Container(
              width: double.infinity,
              padding: EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: AppColors.surfaceInput,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                'Durasi QC dihitung otomatis sejak tombol Mulai QC ditekan.',
                style: TextStyle(color: AppColors.textSecondary, height: 1.35),
              ),
            ),
            SizedBox(height: 20),

            // Foto
            Text(
              'Dokumentasi Foto',
              style: TextStyle(
                fontWeight: FontWeight.w600,
                color: AppColors.textSecondary,
              ),
            ),
            SizedBox(height: 8),

            _PhotoPickerRow(
              label: 'Foto QC 1 ',
              url: _photoBeforeUrl,
              localFile: _photoBeforeLocal,
              isUploading: _isUploadingBefore,
              onPick: () => _pickAndUpload(true),
            ),
            SizedBox(height: 12),
            _PhotoPickerRow(
              label: 'Foto QC 2 ',
              url: _evidencePhotoUrl,
              localFile: _evidencePhotoLocal,
              isUploading: _isUploadingEvidence,
              onPick: () => _pickAndUpload(false),
            ),

            if (!widget.passed && _needsDirectReworkPlan) ...[
              SizedBox(height: 24),
              Text(
                'Draft Rework Job Plan',
                style: TextStyle(
                  fontWeight: FontWeight.w600,
                  color: AppColors.statusLocked,
                ),
              ),
              SizedBox(height: 12),
              InkWell(
                onTap: () async {
                  final picked = await showDatePicker(
                    context: context,
                    initialDate: DateTime.now().add(Duration(days: 1)),
                    firstDate: DateTime(2025),
                    lastDate: DateTime(2028),
                  );
                  if (picked != null) {
                    setState(() => _reworkDate = picked);
                  }
                },
                child: InputDecorator(
                  decoration: InputDecoration(
                    labelText: 'Tanggal Pengerjaan Ulang',
                    filled: true,
                    fillColor: AppColors.surfaceInput,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(8),
                      borderSide: BorderSide.none,
                    ),
                  ),
                  child: Text(
                    _reworkDate == null
                        ? 'Pilih tanggal'
                        : _formatDateLabel(_reworkDate!),
                    style: TextStyle(
                      color: _reworkDate == null
                          ? AppColors.textMuted
                          : AppColors.textPrimary,
                    ),
                  ),
                ),
              ),
              SizedBox(height: 12),
              DropdownButtonFormField<String>(
                initialValue: _selectedUserId,
                decoration: InputDecoration(
                  labelText: 'Pekerja',
                  filled: true,
                  fillColor: AppColors.surfaceInput,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(8),
                    borderSide: BorderSide.none,
                  ),
                ),
                dropdownColor: AppColors.surfaceCard,
                items: _availableUsers.map((u) {
                  final id = '${u['id'] ?? ''}'.trim();
                  final name = '${u['name'] ?? u['full_name'] ?? id}';
                  return DropdownMenuItem<String>(
                    value: id.isNotEmpty ? id : null,
                    child: Text(
                      name,
                      style: TextStyle(color: AppColors.textPrimary),
                    ),
                  );
                }).toList(),
                onChanged: (val) {
                  setState(() => _selectedUserId = val);
                },
                hint: Text(
                  'Pilih anggota',
                  style: TextStyle(color: AppColors.textMuted),
                ),
              ),
              SizedBox(height: 12),
              DurationInput(
                initialHours: _reworkHours,
                isTripleHours: false,
                labelText: '007:00',
                onChanged: (val) {
                  setState(() => _reworkHours = val);
                },
              ),
              SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _reworkStartCtrl,
                      keyboardType: TextInputType.number,
                      inputFormatters: [
                        FilteringTextInputFormatter.digitsOnly,
                        HHMMFormatter(),
                        LengthLimitingTextInputFormatter(5),
                      ],
                      style: TextStyle(color: AppColors.textPrimary),
                      decoration: InputDecoration(
                        labelText: 'Jam mulai',
                        filled: true,
                        fillColor: AppColors.surfaceInput,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(8),
                          borderSide: BorderSide.none,
                        ),
                      ),
                    ),
                  ),
                  SizedBox(width: 10),
                  Expanded(
                    child: TextField(
                      controller: _reworkFinishCtrl,
                      keyboardType: TextInputType.number,
                      inputFormatters: [
                        FilteringTextInputFormatter.digitsOnly,
                        HHMMFormatter(),
                        LengthLimitingTextInputFormatter(5),
                      ],
                      style: TextStyle(color: AppColors.textPrimary),
                      decoration: InputDecoration(
                        labelText: 'Jam selesai',
                        filled: true,
                        fillColor: AppColors.surfaceInput,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(8),
                          borderSide: BorderSide.none,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              SizedBox(height: 12),
              TextField(
                controller: _reworkDescriptionCtrl,
                minLines: 2,
                maxLines: 4,
                style: TextStyle(color: AppColors.textPrimary),
                decoration: InputDecoration(
                  labelText: 'Detail rework',
                  hintText: 'Kosongkan jika cukup memakai catatan QC',
                  filled: true,
                  fillColor: AppColors.surfaceInput,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(8),
                    borderSide: BorderSide.none,
                  ),
                ),
              ),
              SizedBox(height: 8),
              SwitchListTile.adaptive(
                value: _reworkIsOvertime,
                onChanged: (value) => setState(() => _reworkIsOvertime = value),
                contentPadding: EdgeInsets.zero,
                title: Text(
                  'Masuk lembur',
                  style: TextStyle(color: AppColors.textPrimary),
                ),
              ),
              SwitchListTile.adaptive(
                value: _reworkIsPriority,
                onChanged: (value) => setState(() => _reworkIsPriority = value),
                contentPadding: EdgeInsets.zero,
                title: Text(
                  'Prioritas',
                  style: TextStyle(color: AppColors.textPrimary),
                ),
              ),
            ],
            if (!widget.passed && !_needsDirectReworkPlan) ...[
              SizedBox(height: 24),
              Container(
                width: double.infinity,
                padding: EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppColors.statusLocked.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: AppColors.statusLocked.withValues(alpha: 0.2),
                  ),
                ),
                child: Text(
                  'Reject pada level ini hanya mengirim pemberitahuan ke KD. Jobdesc penyempurnaan dan penjadwalan tindak lanjut dibuat oleh KD.',
                  style: TextStyle(color: AppColors.textSecondary, height: 1.4),
                ),
              ),
            ],

            SizedBox(height: 40),

            SizedBox(
              width: double.infinity,
              height: 48,
              child: FilledButton(
                onPressed:
                    (_isUploadingBefore ||
                        _isUploadingEvidence ||
                        _isSubmitting)
                    ? null
                    : _submitData,
                style: FilledButton.styleFrom(
                  backgroundColor: widget.passed
                      ? AppColors.statusDone
                      : AppColors.statusLocked,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8),
                  ),
                ),
                child: _isSubmitting
                    ? SizedBox(
                        width: 24,
                        height: 24,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : Text(
                        'Kirim Hasil QC',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
              ),
            ),
            SizedBox(height: 20),
          ],
        ),
      ),
    );
  }
}

// ─── REUSABLE WIDGETS ────────────────────────────────────────────────────────

class _PhotoPickerRow extends StatelessWidget {
  final String label;
  final String? url;
  final File? localFile;
  final bool isUploading;
  final VoidCallback onPick;

  const _PhotoPickerRow({
    required this.label,
    required this.url,
    this.localFile,
    required this.isUploading,
    required this.onPick,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          padding: EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          decoration: BoxDecoration(
            color: AppColors.surfaceCard,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: AppColors.border),
          ),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  url != null ? '✅ Berhasil Dilampirkan' : label,
                  style: TextStyle(
                    fontSize: 13,
                    color: url != null
                        ? AppColors.statusDone
                        : AppColors.textMuted,
                  ),
                ),
              ),
              if (isUploading)
                SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              else if (url == null)
                InkWell(
                  onTap: onPick,
                  child: Icon(
                    Icons.camera_alt_outlined,
                    color: AppColors.gold,
                    size: 24,
                  ),
                )
              else
                InkWell(
                  onTap: onPick,
                  child: Icon(
                    Icons.refresh_rounded,
                    color: AppColors.textMuted,
                    size: 24,
                  ),
                ),
            ],
          ),
        ),
        if (url != null && localFile != null) ...[
          SizedBox(height: 8),
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: Image.file(
              localFile!,
              cacheWidth: 1080,
              cacheHeight: 720,
              width: double.infinity,
              height: 180,
              fit: BoxFit.cover,
              errorBuilder: (_, __, ___) => Container(
                width: double.infinity,
                height: 180,
                color: AppColors.background,
                alignment: Alignment.center,
                child: Icon(
                  Icons.broken_image,
                  color: AppColors.textMuted,
                  size: 32,
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }
}

class _QcCard extends StatefulWidget {
  final QcItem item;
  final bool canSubmit;
  final Future<void> Function(bool, DateTime)
  onAction; // true=Lolos, false=Reject

  const _QcCard({
    required this.item,
    required this.canSubmit,
    required this.onAction,
  });

  @override
  State<_QcCard> createState() => _QcCardState();
}

class _QcCardState extends State<_QcCard> {
  DateTime? _startedAt;
  Timer? _ticker;

  QcItem get item => widget.item;

  @override
  void initState() {
    super.initState();
    _loadStartedAt();
  }

  @override
  void didUpdateWidget(covariant _QcCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.item.coreId != widget.item.coreId) {
      _ticker?.cancel();
      _startedAt = null;
      _loadStartedAt();
    }
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  Future<void> _loadStartedAt() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getString(_qcStartedAtKey(item.coreId));
    final parsed = saved == null ? null : DateTime.tryParse(saved);
    if (!mounted) return;
    setState(() => _startedAt = parsed);
    if (parsed != null) _startTicker();
  }

  Future<void> _startQc() async {
    final now = DateTime.now();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_qcStartedAtKey(item.coreId), now.toIso8601String());
    if (!mounted) return;
    setState(() => _startedAt = now);
    _startTicker();
  }

  void _startTicker() {
    _ticker?.cancel();
    _ticker = Timer.periodic(Duration(minutes: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  String get _elapsedText {
    final startedAt = _startedAt;
    if (startedAt == null) return '';
    final minutes = DateTime.now().difference(startedAt).inMinutes;
    if (minutes < 60) return '${minutes < 1 ? 1 : minutes} menit';
    final hours = minutes ~/ 60;
    final rest = minutes % 60;
    return rest == 0 ? '$hours jam' : '$hours jam $rest menit';
  }

  String get _remainingText {
    final hours = item.remainingHours;
    if (hours == null) return '-';
    return '${hours.toStringAsFixed(2)} jam';
  }

  Widget _line(String label, String value) {
    return Padding(
      padding: EdgeInsets.only(top: 6),
      child: Text.rich(
        TextSpan(
          text: '$label: ',
          style: TextStyle(fontSize: 14, color: AppColors.textSecondary),
          children: [
            TextSpan(
              text: value.isEmpty ? '-' : value,
              style: TextStyle(
                color: AppColors.textPrimary,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isAntrian =
        item.countdownStatus == 'READY_QC' ||
        item.countdownStatus == 'WAITING_QC' ||
        item.countdownStatus == 'QC_READY';
    final isLolos = item.qcLastStatus == 'LOLOS';
    final isReject = item.qcLastStatus == 'TIDAK_LOLOS';

    Color statusColor;
    String statusLabel;

    if (item.qcLevel == 'QC_KD') {
      statusColor = AppColors.orange;
      statusLabel = 'QC KD · Menunggu QA';
    } else if (isLolos &&
        (item.qcLevel == 'QC_QA' || item.qcLevel == 'QC_ADVISOR')) {
      statusColor = AppColors.statusDone;
      statusLabel = 'Lolos QC';
    } else if (isReject) {
      statusColor = AppColors.statusLocked;
      statusLabel = 'TIDAK LOLOS';
    } else if (isAntrian) {
      statusColor = AppColors.orange;
      statusLabel = 'PENDING';
    } else {
      statusColor = AppColors.textMuted;
      statusLabel = 'MENUNGGU';
    }

    final canAct = widget.canSubmit && isAntrian;
    final hasStarted = _startedAt != null;
    if (canAct && hasStarted && !isLolos && !isReject) {
      statusColor = AppColors.gold;
      statusLabel = 'SEDANG QC';
    }

    return Container(
      margin: EdgeInsets.only(bottom: 12),
      decoration: BoxDecoration(
        color: AppColors.surfaceCard,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: statusColor.withValues(alpha: 0.3)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(16, 16, 16, 10),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Text(
                    item.unitName,
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                      color: AppColors.textPrimary,
                    ),
                  ),
                ),
                Container(
                  margin: EdgeInsets.only(left: 10),
                  padding: EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                  decoration: BoxDecoration(
                    color: statusColor.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(
                      color: statusColor.withValues(alpha: 0.35),
                    ),
                  ),
                  child: Text(
                    statusLabel,
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w600,
                      color: statusColor,
                    ),
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _line('Panel', item.panelName),
                _line('Jobdesc', item.jobName),
                _line('Sisa jam', _remainingText),
              ],
            ),
          ),
          if (item.qcNotes != null && item.qcNotes!.isNotEmpty)
            Padding(
              padding: EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: Container(
                width: double.infinity,
                padding: EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: AppColors.surfaceInput,
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  'Catatan Pengecekan: ${item.qcNotes}',
                  style: TextStyle(
                    fontSize: 11,
                    color: AppColors.textPrimary,
                    fontStyle: FontStyle.italic,
                  ),
                ),
              ),
            ),
          if (canAct)
            Padding(
              padding: EdgeInsets.fromLTRB(16, 0, 16, 16),
              child: hasStarted
                  ? Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Container(
                          width: double.infinity,
                          margin: EdgeInsets.only(bottom: 10),
                          padding: EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 8,
                          ),
                          decoration: BoxDecoration(
                            color: AppColors.gold.withValues(alpha: 0.1),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            'QC berjalan $_elapsedText',
                            style: TextStyle(
                              color: AppColors.gold,
                              fontWeight: FontWeight.w700,
                              fontSize: 12,
                            ),
                          ),
                        ),
                        Row(
                          children: [
                            Expanded(
                              child: OutlinedButton(
                                onPressed: () =>
                                    widget.onAction(false, _startedAt!),
                                style: OutlinedButton.styleFrom(
                                  side: BorderSide(
                                    color: AppColors.statusLocked,
                                  ),
                                  foregroundColor: AppColors.statusLocked,
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                ),
                                child: Text('Tidak Lolos'),
                              ),
                            ),
                            SizedBox(width: 10),
                            Expanded(
                              child: FilledButton(
                                onPressed: () =>
                                    widget.onAction(true, _startedAt!),
                                style: FilledButton.styleFrom(
                                  backgroundColor: AppColors.statusDone,
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                ),
                                child: Text('Lolos'),
                              ),
                            ),
                          ],
                        ),
                      ],
                    )
                  : SizedBox(
                      width: double.infinity,
                      height: 46,
                      child: FilledButton.icon(
                        onPressed: _startQc,
                        icon: Icon(Icons.play_arrow_rounded),
                        label: Text('Mulai QC'),
                        style: FilledButton.styleFrom(
                          backgroundColor: AppColors.gold,
                          foregroundColor: AppColors.background,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(8),
                          ),
                        ),
                      ),
                    ),
            ),
          if (!canAct) SizedBox(height: 6),
        ],
      ),
    );
  }
}

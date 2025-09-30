// lib/promotion/promotion_page.dart
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:csv/csv.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderBox;
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';


import '../products List/api_new.dart';
import 'promotion_api.dart';

// ===== Column definitions =====

class ColumnDef {
  final String id;
  final String label;
  final double width;
  final String Function(PromotionItem) getter;

  const ColumnDef(this.id, this.label, this.width, this.getter);
}

final kAllColumns = <ColumnDef>[
  ColumnDef('brand', 'BRAND', 150, (e) => e.brand),
  ColumnDef('condition', 'CONDITION', 140, (e) => e.condition),
  ColumnDef('category', 'CATEGORY', 140, (e) => e.category),
  ColumnDef('quantity', 'QTY', 80, (e) => (e.quantity ?? 0).toString()),
  ColumnDef('model', 'MODEL', 240, (e) => e.model),
  ColumnDef('china', 'CHINA', 100, (e) => e.china?.toString() ?? ''),
  ColumnDef('dubai', 'DUBAI', 100, (e) => e.dubai?.toString() ?? ''),
  ColumnDef('dubaidollar', 'DUBAI \$', 110, (e) => e.dubaidollar?.toString() ?? ''),
  ColumnDef('remark', 'REMARK', 260, (e) => e.remark),
  ColumnDef('createdAt', 'CREATED', 170, (e) => e.createdAt?.toLocal().toString().split('.').first ?? ''),
  ColumnDef('updatedAt', 'UPDATED', 170, (e) => e.updatedAt?.toLocal().toString().split('.').first ?? ''),
];

const _prefsKeyCache = 'promotion_cache_v3';
const _prefsKeyColumns = 'promotion_columns_v3';

const _blue = Colors.blue;
const _white = Colors.white;

class PromotionPage extends StatefulWidget {
  const PromotionPage({super.key});
  @override
  State<PromotionPage> createState() => _PromotionPageState();
}

class _PromotionPageState extends State<PromotionPage> with TickerProviderStateMixin {
  late final ApiService _api;
  late final PromotionService _svc;

  // UI state
  final _searchCtl = TextEditingController();
  Timer? _debounce;
  final ScrollController _tableScroll = ScrollController(); // vertical
  final ScrollController _hScroll = ScrollController();     // horizontal (whole table)
  final GlobalKey _columnsBtnKey = GlobalKey();             // anchor for dropdown

  bool _initialLoading = true;
  bool _networkBusy = false; // overlay for network ops (add is optimistic)

  String? _error;

  // Data
  List<PromotionItem> _all = [];
  List<PromotionItem> _filtered = [];

  final Set<String> _selectedIds = {};
  late Map<String, bool> _visibleCols;

  @override
  void initState() {
    super.initState();
    _api = ApiService();
    _svc = PromotionService(_api);
    _visibleCols = {for (final c in kAllColumns) c.id: true};
    _loadPrefsThenInit();
    _searchCtl.addListener(_onSearchChanged);
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _searchCtl.dispose();
    _tableScroll.dispose();
    _hScroll.dispose();
    super.dispose();
  }

  Future<void> _loadPrefsThenInit() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final colsJson = prefs.getString(_prefsKeyColumns);
      if (colsJson != null) {
        final map = Map<String, dynamic>.from(jsonDecode(colsJson));
        _visibleCols = map.map((k, v) => MapEntry(k, v == true));
      }
      final cached = prefs.getString(_prefsKeyCache);
      if (cached != null) {
        final list = (jsonDecode(cached) as List)
            .map((e) => PromotionItem.fromJson(Map<String, dynamic>.from(e)))
            .toList();
        _all = list;
        _applyFilter();
        setState(() => _initialLoading = false);
      }
    } catch (_) {}
    _refreshFromServer();
  }

  Future<void> _saveCache() async {
    final prefs = await SharedPreferences.getInstance();
    final jsonList = _all.map((e) => {
      "_id": e.id,
      "brand": e.brand,
      "condition": e.condition,
      "category": e.category,
      "quantity": e.quantity,
      "model": e.model,
      "china": e.china,
      "dubai": e.dubai,
      "dubaidollar": e.dubaidollar,
      "remark": e.remark,
      "createdAt": e.createdAt?.toIso8601String(),
      "updatedAt": e.updatedAt?.toIso8601String(),
    }).toList();
    await prefs.setString(_prefsKeyCache, jsonEncode(jsonList));
  }

  Future<void> _saveColumnsPrefs() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_prefsKeyColumns, jsonEncode(_visibleCols));
  }

  Future<void> _refreshFromServer() async {
    try {
      if (_initialLoading) setState(() => _initialLoading = true);
      final rows = await _svc.list();
      setState(() {
        _all = rows;
        _applyFilter();
        _initialLoading = false;
        _error = null;
      });
      _autoHideColumnsIfEmpty();
      _saveCache();
    } catch (e) {
      setState(() {
        _initialLoading = false;
        _error = e.toString();
      });
    }
  }

  /// If user has never customized columns, auto-hide columns that are empty across all rows.
  void _autoHideColumnsIfEmpty() async {
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getString(_prefsKeyColumns) != null) return; // user customized already
    final Map<String, bool> next = Map<String, bool>.from(_visibleCols);
    bool anyChanged = false;

    bool colHasValue(String id, String value) => value.trim().isNotEmpty;

    for (final col in kAllColumns) {
      if (col.id == 'brand' || col.id == 'model' || col.id == 'category') continue; // always keep basics
      final hasAny = _all.any((e) => colHasValue(col.id, col.getter(e)));
      if (!hasAny && next[col.id] == true) {
        next[col.id] = false;
        anyChanged = true;
      }
    }
    if (anyChanged) {
      setState(() => _visibleCols = next);
      _saveColumnsPrefs();
    }
  }

  void _onSearchChanged() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 250), _applyFilter);
  }

  void _applyFilter() {
    final q = _searchCtl.text.trim().toLowerCase();
    List<PromotionItem> data = _all;
    if (q.isNotEmpty) {
      data = _all.where((e) =>
      e.brand.toLowerCase().contains(q) ||
          e.model.toLowerCase().contains(q) ||
          e.category.toLowerCase().contains(q) ||
          e.condition.toLowerCase().contains(q) ||
          e.remark.toLowerCase().contains(q)
      ).toList();
    }
    _filtered = data;
    setState(() {});
  }

  // ====== Top bar actions ======

  Future<void> _copySelectedToClipboard() async {
    final rows = _selectedOrAll();
    final csv = _toCsv(rows);
    await Clipboard.setData(ClipboardData(text: csv));
    _toast(context, "Copied ${rows.length} row(s) to clipboard");
  }

  Future<void> _exportSelectedCsv() async {
    final rows = _selectedOrAll();
    final csv = _toCsv(rows);
    final bytes = Uint8List.fromList(utf8.encode(csv));

    final location = await getSaveLocation(
      suggestedName: 'promotion_export.csv',
      acceptedTypeGroups: const [XTypeGroup(label: 'CSV', extensions: ['csv'])],
    );
    if (location == null) return;

    final file = XFile.fromData(bytes, name: 'promotion_export.csv', mimeType: 'text/csv');
    await file.saveTo(location.path);

    _toast(context, 'Saved ${rows.length} row(s) to CSV');
  }

  Future<void> _uploadCsvDialog() async {
    await showDialog(
      context: context,
      builder: (_) => _UploadCsvDialog(onPick: _handleUploadCsv),
    );
  }

  Future<void> _handleUploadCsv() async {
    final typeGroup = const XTypeGroup(label: 'CSV', extensions: ['csv']);
    final file = await openFile(acceptedTypeGroups: [typeGroup]);
    if (file == null) return;

    final content = await file.readAsString();
    final rows = const CsvToListConverter(eol: '\n').convert(content);
    if (rows.isEmpty) {
      _toast(context, 'CSV is empty');
      return;
    }

    final header = rows.first.map((e) => e.toString().trim().toLowerCase()).toList();
    final required = ['brand','condition','category','quantity','model','china','dubai','dubaidollar','remark'];
    for (final h in required) {
      if (!header.contains(h)) {
        _toast(context, 'Missing column in CSV: $h');
        return;
      }
    }

    setState(() => _networkBusy = true);
    try {
      for (int i = 1; i < rows.length; i++) {
        final r = rows[i];
        if (r.isEmpty) continue;
        final map = { for (int c = 0; c < header.length && c < r.length; c++) header[c]: r[c] };

        int? toInt(x) => x == null ? null : int.tryParse(x.toString());
        num? toNum(x) => x == null ? null : num.tryParse(x.toString());
        String toStr(x) => (x ?? '').toString();

        final draft = PromotionItem(
          id: '',
          brand: toStr(map['brand']),
          condition: toStr(map['condition']),
          category: toStr(map['category']),
          quantity: toInt(map['quantity']),
          model: toStr(map['model']),
          china: toNum(map['china']),
          dubai: toNum(map['dubai']),
          dubaidollar: toNum(map['dubaidollar']),
          remark: toStr(map['remark']),
          createdAt: null,
          updatedAt: null,
        );

        final added = await _svc.add(
          draft,
          availability: "Sufficient",
          exWork: "China",
          type: "CSV Upload",
          price: draft.dubai ?? draft.china ?? draft.dubaidollar ?? 0,
        );

        _all.insert(0, added);
      }
      _applyFilter();
      _saveCache();
      _toast(context, 'CSV upload complete');
    } catch (e) {
      _toast(context, 'CSV upload error: $e');
    } finally {
      setState(() => _networkBusy = false);
    }
  }

  Future<void> _bulkDelete() async {
    final ids = _selectedIds.toList();
    if (ids.isEmpty) {
      _toast(context, 'Select at least one row');
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => const _ConfirmDialog(
        title: 'Bulk Delete',
        message: 'Delete all selected rows?',
      ),
    );
    if (ok != true) return;

    setState(() => _networkBusy = true);
    try {
      for (final id in ids) {
        await _svc.delete(id);
        _all.removeWhere((e) => e.id == id);
      }
      _selectedIds.clear();
      _applyFilter();
      _saveCache();
      _toast(context, 'Deleted ${ids.length} row(s)');
    } catch (e) {
      _toast(context, 'Bulk delete failed: $e');
    } finally {
      setState(() => _networkBusy = false);
    }
  }

  Future<void> _bulkAdjustQty({required bool add}) async {
    final ids = _selectedIds.toList();
    if (ids.isEmpty) {
      _toast(context, 'Select at least one row');
      return;
    }

    final amount = await showDialog<int>(
      context: context,
      builder: (_) => _NumberInputDialog(
        title: add ? 'Bulk +Qty' : 'Bulk −Qty',
        label: 'Amount',
        initial: 1,
      ),
    );
    if (amount == null || amount <= 0) return;

    setState(() => _networkBusy = true);
    try {
      for (final id in ids) {
        final idx = _all.indexWhere((e) => e.id == id);
        if (idx == -1) continue;
        final cur = _all[idx];
        final newQty = (cur.quantity ?? 0) + (add ? amount : -amount);
        final updated = cur.copyWith(quantity: newQty < 0 ? 0 : newQty);
        await _svc.update(cur.id, updated);
        _all[idx] = updated;
      }
      _applyFilter();
      _saveCache();
      _toast(context, 'Updated ${ids.length} row(s)');
    } catch (e) {
      _toast(context, 'Bulk update failed: $e');
    } finally {
      setState(() => _networkBusy = false);
    }
  }

  // ===== optimistic add (instant UI)
  void _openAddDialog() async {
    final res = await showGeneralDialog<PromotionItem>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Add Promotion',
      transitionBuilder: _scaleFade,
      pageBuilder: (_, __, ___) => const _PromotionDialog(),
    );
    if (res == null) return;

    // Insert temp row immediately
    final tempId = 'tmp_${DateTime.now().microsecondsSinceEpoch}';
    final temp = res.copyWith(
      id: tempId,
      createdAt: DateTime.now(),
      updatedAt: DateTime.now(),
    );
    setState(() {
      _all.insert(0, temp);
      _applyFilter();
    });
    _saveCache();
    _toast(context, 'Adding 1 item…');

    // Server call & reconcile
    try {
      final saved = await _svc.add(
        res,
        availability: "Sufficient",
        exWork: "China",
        type: "Manual Add",
        price: res.dubai ?? res.china ?? res.dubaidollar ?? 0,
      );
      final idx = _all.indexWhere((e) => e.id == tempId);
      if (idx != -1) {
        _all[idx] = saved;
        setState(() => _applyFilter());
        _saveCache();
      }
      _toast(context, 'Added');
    } catch (e) {
      _all.removeWhere((e) => e.id == tempId);
      setState(() => _applyFilter());
      _saveCache();
      _toast(context, 'Add failed: $e');
    }
  }

  void _openEditDialog(PromotionItem item) async {
    final res = await showGeneralDialog<PromotionItem>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Edit Promotion',
      transitionBuilder: _scaleFade,
      pageBuilder: (_, __, ___) => _PromotionDialog(item: item),
    );
    if (res != null) {
      setState(() => _networkBusy = true);
      try {
        await _svc.update(item.id, res);
        final idx = _all.indexWhere((e) => e.id == item.id);
        if (idx != -1) {
          _all[idx] = item.copyWith(
            brand: res.brand,
            condition: res.condition,
            category: res.category,
            quantity: res.quantity,
            model: res.model,
            china: res.china,
            dubai: res.dubai,
            dubaidollar: res.dubaidollar,
            remark: res.remark,
            updatedAt: DateTime.now(),
          );
        }
        _applyFilter();
        await _saveCache();
        _toast(context, 'Saved changes');
      } catch (e) {
        _toast(context, 'Update failed: $e');
      } finally {
        setState(() => _networkBusy = false);
      }
    }
  }

  // ===== Rendering =====

  Widget _scaleFade(BuildContext ctx, Animation<double> a1, Animation<double> a2, Widget c) {
    final curved = CurvedAnimation(parent: a1, curve: Curves.easeOutBack);
    return FadeTransition(
      opacity: a1,
      child: ScaleTransition(scale: Tween<double>(begin: .95, end: 1).animate(curved), child: c),
    );
  }

  @override
  Widget build(BuildContext context) {
    final headerStyle = Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600);

    return Scaffold(
      backgroundColor: const Color(0xFFF7F8FA),
      body: SafeArea(
        child: Column(
          children: [
            _TopBar(
              controller: _searchCtl,
              onCopy: _copySelectedToClipboard,
              onExportCsv: _exportSelectedCsv,
              onAdd: _openAddDialog,
              onBulkDelete: _bulkDelete,
              onBulkPlus: () => _bulkAdjustQty(add: true),
              onBulkMinus: () => _bulkAdjustQty(add: false),
              onToggleColumns: _openColumnsDropdown,
              onUploadCsv: _uploadCsvDialog,
              columnsButtonKey: _columnsBtnKey,
            ),
            const SizedBox(height: 8),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text("Promotion", style: headerStyle),
              ),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: _initialLoading
                  ? const Center(child: CircularProgressIndicator())
                  : _error != null
                  ? Center(child: Text(_error!))
                  : Stack(
                children: [
                  _buildTable(context),
                  if (_networkBusy)
                    Container(
                      color: Colors.black.withOpacity(0.05),
                      child: const Center(child: CircularProgressIndicator()),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTable(BuildContext context) {
    final vis = kAllColumns.where((c) => _visibleCols[c.id] == true).toList();
    final totalW = vis.fold<double>(40 /*#*/ + 40 /*checkbox*/ + 96 /*actions*/, (sum, c) => sum + c.width);

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: LayoutBuilder(
        builder: (ctx, constraints) {
          final availableH = constraints.maxHeight;
          const headerH = 44.0;
          const dividerH = 1.0;
          final listH = (availableH - headerH - dividerH).clamp(0.0, double.infinity);

          return DecoratedBox(
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(8),
              boxShadow: const [BoxShadow(blurRadius: 8, color: Color(0x11000000))],
            ),
            child: SizedBox(
              height: availableH,
              child: Scrollbar(
                controller: _hScroll, thumbVisibility: true,
                child: SingleChildScrollView(
                  controller: _hScroll,
                  scrollDirection: Axis.horizontal,
                  child: SizedBox(
                    width: totalW,
                    height: availableH,
                    child: Column(
                      children: [
                        // Header
                        SizedBox(
                          height: headerH,
                          width: totalW,
                          child: Row(
                            children: [
                              _headCell('#', 40),
                              _headCell('', 40),
                              for (final c in vis) _headCell(c.label, c.width),
                              const SizedBox(width: 96),
                            ],
                          ),
                        ),
                        const Divider(height: dividerH),
                        // Body
                        SizedBox(
                          height: listH,
                          width: totalW,
                          child: Scrollbar(
                            controller: _tableScroll, thumbVisibility: true,
                            child: ListView.builder(
                              controller: _tableScroll,
                              itemCount: _filtered.length,
                              itemBuilder: (ctx, i) {
                                final it = _filtered[i];
                                final selected = _selectedIds.contains(it.id);
                                return Container(
                                  color: selected ? const Color(0xFFDDEEE0) : null,
                                  height: 44,
                                  width: totalW,
                                  child: Row(
                                    children: [
                                      _cellText('${i + 1}', width: 40, center: true, tooltip: '${i + 1}'),
                                      _checkboxCell(it.id),
                                      for (final c in vis)
                                        _cellText(c.getter(it), width: c.width, tooltip: c.getter(it)),
                                      SizedBox(
                                        width: 96,
                                        child: Row(
                                          mainAxisAlignment: MainAxisAlignment.end,
                                          children: [
                                            IconButton(
                                              tooltip: 'Edit',
                                              icon: const Icon(Icons.edit, size: 18),
                                              onPressed: () => _openEditDialog(it),
                                              color: _blue,
                                            ),
                                            IconButton(
                                              tooltip: 'Delete',
                                              icon: const Icon(Icons.delete_outline, size: 18),
                                              onPressed: () async {
                                                final ok = await showDialog<bool>(
                                                  context: context,
                                                  builder: (_) => const _ConfirmDialog(
                                                    title: 'Delete',
                                                    message: 'Delete this row?',
                                                  ),
                                                );
                                                if (ok == true) {
                                                  setState(() => _networkBusy = true);
                                                  try {
                                                    await _svc.delete(it.id);
                                                    _all.removeWhere((e) => e.id == it.id);
                                                    _selectedIds.remove(it.id);
                                                    _applyFilter();
                                                    _saveCache();
                                                    _toast(context, 'Deleted');
                                                  } catch (e) {
                                                    _toast(context, 'Delete failed: $e');
                                                  } finally {
                                                    setState(() => _networkBusy = false);
                                                  }
                                                }
                                              },
                                              color: _blue,
                                            ),
                                          ],
                                        ),
                                      ),
                                    ],
                                  ),
                                );
                              },
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  // ===== header + cells =====

  Widget _headCell(String label, double width) {
    return SizedBox(
      width: width,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: Tooltip(
          message: label,
          waitDuration: const Duration(milliseconds: 300),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
              ),
              if (label != '#' && label.isNotEmpty)
                const Icon(Icons.arrow_drop_down, size: 16),
            ],
          ),
        ),
      ),
    );
  }

  Widget _checkboxCell(String id) {
    return SizedBox(
      width: 40,
      child: Center(
        child: Checkbox(
          value: _selectedIds.contains(id),
          onChanged: (v) {
            setState(() {
              if (v == true) {
                _selectedIds.add(id);
              } else {
                _selectedIds.remove(id);
              }
            });
          },
          visualDensity: VisualDensity.compact,
          materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
      ),
    );
  }

  Widget _cellText(String text, {double width = 100, bool center = false, String? tooltip}) {
    return SizedBox(
      width: width,
      child: Align(
        alignment: center ? Alignment.center : Alignment.centerLeft,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Tooltip(
            message: tooltip ?? text,
            waitDuration: const Duration(milliseconds: 300),
            child: Text(
              text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ),
      ),
    );
  }

  List<PromotionItem> _selectedOrAll() {
    if (_selectedIds.isEmpty) return _filtered;
    final set = _selectedIds;
    return _filtered.where((e) => set.contains(e.id)).toList();
  }

  String _toCsv(List<PromotionItem> items) {
    final vis = kAllColumns.where((c) => _visibleCols[c.id] == true).toList();
    final headers = ['#', ...vis.map((c) => c.label)];
    final buf = StringBuffer()..writeln(headers.join(','));
    for (var i = 0; i < items.length; i++) {
      final it = items[i];
      final row = ['${i + 1}', ...vis.map((c) => c.getter(it))];
      buf.writeln(row.map(_csvEscape).join(','));
    }
    return buf.toString();
  }

  String _csvEscape(String s) {
    final needs = s.contains(',') || s.contains('"') || s.contains('\n');
    return needs ? '"${s.replaceAll('"', '""')}"' : s;
  }

  // ===== Columns dropdown near grid button =====
  void _openColumnsDropdown() async {
    final renderBox = _columnsBtnKey.currentContext?.findRenderObject() as RenderBox?;
    final overlay = Overlay.of(context).context.findRenderObject() as RenderBox?;
    if (renderBox == null || overlay == null) {
      final changed = await showDialog<Map<String, bool>>(
        context: context,
        builder: (_) => _ColumnsDialog(current: _visibleCols),
      );
      if (changed != null) {
        setState(() => _visibleCols = changed);
        _saveColumnsPrefs();
      }
      return;
    }

    final position = RelativeRect.fromRect(
      renderBox.localToGlobal(Offset.zero, ancestor: overlay) & renderBox.size,
      Offset.zero & overlay.size,
    );

    final temp = Map<String, bool>.from(_visibleCols);
    final result = await showMenu<Map<String, bool>>(
      context: context,
      position: position,
      items: [
        PopupMenuItem<Map<String, bool>>(
          enabled: false,
          child: StatefulBuilder(
            builder: (ctx, setMenuState) {
              return ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 360),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Padding(
                      padding: EdgeInsets.only(bottom: 6),
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: Text('Choose columns', style: TextStyle(fontWeight: FontWeight.w600)),
                      ),
                    ),
                    for (final c in kAllColumns)
                      CheckboxListTile(
                        dense: true,
                        title: Text(c.label),
                        value: temp[c.id] == true,
                        onChanged: (v) => setMenuState(() => temp[c.id] = v == true),
                        controlAffinity: ListTileControlAffinity.leading,
                        contentPadding: EdgeInsets.zero,
                      ),
                    const SizedBox(height: 8),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        TextButton(
                          onPressed: () => Navigator.pop<Map<String, bool>>(ctx, null),
                          child: const Text('Cancel'),
                        ),
                        const SizedBox(width: 8),
                        ElevatedButton(
                          onPressed: () => Navigator.pop<Map<String, bool>>(ctx, temp),
                          style: ElevatedButton.styleFrom(backgroundColor: _blue, foregroundColor: _white),
                          child: const Text('Apply'),
                        ),
                      ],
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      ],
    );

    if (result != null) {
      setState(() => _visibleCols = result);
      _saveColumnsPrefs();
    }
  }
}

// =================== Top bar ===================

class _TopBar extends StatelessWidget {
  final TextEditingController controller;
  final VoidCallback onCopy;
  final VoidCallback onExportCsv;
  final VoidCallback onAdd;
  final VoidCallback onBulkDelete;
  final VoidCallback onBulkPlus;
  final VoidCallback onBulkMinus;
  final VoidCallback onToggleColumns;
  final VoidCallback onUploadCsv;
  final GlobalKey columnsButtonKey;

  const _TopBar({
    required this.controller,
    required this.onCopy,
    required this.onExportCsv,
    required this.onAdd,
    required this.onBulkDelete,
    required this.onBulkPlus,
    required this.onBulkMinus,
    required this.onToggleColumns,
    required this.onUploadCsv,
    required this.columnsButtonKey,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
      child: Row(
        children: [
          // Search
          Expanded(
            child: SizedBox(
              height: 40,
              child: TextField(
                controller: controller,
                decoration: InputDecoration(
                  prefixIcon: const Icon(Icons.search, size: 20),
                  hintText: 'Search...',
                  contentPadding: const EdgeInsets.symmetric(horizontal: 12),
                  filled: true,
                  fillColor: Colors.white,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(8),
                    borderSide: BorderSide.none,
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          // Columns toggle (grid icon) — anchored with key for dropdown
          _iconBtn(Icons.grid_view, 'Columns', onTap: onToggleColumns, key: columnsButtonKey),
          const SizedBox(width: 8),
          // Upload CSV
          _iconBtn(Icons.upload_file, 'Upload CSV', onTap: onUploadCsv),
          const SizedBox(width: 8),
          // Download (popup menu)
          _DownloadMenu(onCopy: onCopy, onExport: onExportCsv),
          const SizedBox(width: 8),
          // Bulk − / +
          _textBtn('−Qty', onTap: onBulkMinus),
          const SizedBox(width: 6),
          _textBtn('+Qty', onTap: onBulkPlus),
          const SizedBox(width: 8),
          // Add
          _textBtn('Add', onTap: onAdd),
          const SizedBox(width: 8),
          // Bulk Delete
          _iconBtn(Icons.delete_outline, 'Bulk Delete', onTap: onBulkDelete),
        ],
      ),
    );
  }

  static ButtonStyle get _blueBtnStyle => ElevatedButton.styleFrom(
    backgroundColor: _blue,
    foregroundColor: _white,
    minimumSize: const Size(40, 40),
    padding: const EdgeInsets.symmetric(horizontal: 12),
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
  );

  Widget _iconBtn(IconData icon, String tooltip, {VoidCallback? onTap, Key? key}) {
    return Tooltip(
      message: tooltip,
      child: ElevatedButton(
        key: key,
        onPressed: onTap,
        style: _blueBtnStyle,
        child: Icon(icon, size: 20),
      ),
    );
  }

  Widget _textBtn(String label, {VoidCallback? onTap}) {
    return Tooltip(
      message: label,
      child: ElevatedButton(
        onPressed: onTap,
        style: _blueBtnStyle,
        child: Text(label, style: const TextStyle(fontWeight: FontWeight.w600)),
      ),
    );
  }
}

class _DownloadMenu extends StatefulWidget {
  final VoidCallback onCopy;
  final VoidCallback onExport;
  const _DownloadMenu({required this.onCopy, required this.onExport});

  @override
  State<_DownloadMenu> createState() => _DownloadMenuState();
}

class _DownloadMenuState extends State<_DownloadMenu> {
  @override
  Widget build(BuildContext context) {
    return PopupMenuButton<int>(
      tooltip: 'Download',
      offset: const Offset(0, 42),
      itemBuilder: (ctx) => const <PopupMenuEntry<int>>[
        PopupMenuItem(value: 1, child: Text('Copy selected to clipboard')),
        PopupMenuItem(value: 2, child: Text('Export selected to CSV')),
      ],
      onSelected: (v) => v == 1 ? widget.onCopy() : widget.onExport(),
      child: Material(
        color: Colors.transparent,
        child: Container(
          height: 40,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(color: _blue, borderRadius: BorderRadius.circular(8)),
          child: const Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('Download', style: TextStyle(color: _white, fontWeight: FontWeight.w600)),
              SizedBox(width: 6),
              Icon(Icons.keyboard_arrow_down, color: _white),
            ],
          ),
        ),
      ),
    );
  }
}

// ===== Columns dialog (fallback if dropdown anchoring fails) =====

class _ColumnsDialog extends StatefulWidget {
  final Map<String, bool> current;
  const _ColumnsDialog({required this.current});
  @override
  State<_ColumnsDialog> createState() => _ColumnsDialogState();
}

class _ColumnsDialogState extends State<_ColumnsDialog> {
  late Map<String, bool> map;
  @override
  void initState() {
    super.initState();
    map = Map<String, bool>.from(widget.current);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Choose columns'),
      content: SizedBox(
        width: 420,
        child: ListView(
          shrinkWrap: true,
          children: [
            for (final c in kAllColumns)
              CheckboxListTile(
                dense: true,
                title: Text(c.label),
                value: map[c.id] == true,
                onChanged: (v) => setState(() => map[c.id] = v == true),
              )
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        ElevatedButton(
          onPressed: () => Navigator.pop(context, map),
          style: ElevatedButton.styleFrom(backgroundColor: _blue, foregroundColor: _white),
          child: const Text('Apply'),
        ),
      ],
    );
  }
}

// ===== Add/Edit dialog =====

class _PromotionDialog extends StatefulWidget {
  final PromotionItem? item;
  const _PromotionDialog({this.item});

  @override
  State<_PromotionDialog> createState() => _PromotionDialogState();
}

class _PromotionDialogState extends State<_PromotionDialog> {
  final _form = GlobalKey<FormState>();
  late final TextEditingController _brand = TextEditingController(text: widget.item?.brand);
  late final TextEditingController _condition = TextEditingController(text: widget.item?.condition);
  late final TextEditingController _category = TextEditingController(text: widget.item?.category);
  late final TextEditingController _quantity = TextEditingController(text: widget.item?.quantity?.toString());
  late final TextEditingController _model = TextEditingController(text: widget.item?.model);
  late final TextEditingController _remark = TextEditingController(text: widget.item?.remark);
  late final TextEditingController _china = TextEditingController(text: widget.item?.china?.toString());
  late final TextEditingController _dubai = TextEditingController(text: widget.item?.dubai?.toString());
  late final TextEditingController _dubaidollar = TextEditingController(text: widget.item?.dubaidollar?.toString());

  @override
  Widget build(BuildContext context) {
    final isEdit = widget.item != null;
    return Center(
      child: Material(
        color: Colors.transparent,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 620),
          child: Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
                color: Colors.white, borderRadius: BorderRadius.circular(16),
                boxShadow: const [BoxShadow(blurRadius: 20, color: Color(0x22000000))]),
            child: Form(
              key: _form,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      Text(isEdit ? 'Edit Promotion' : 'Add Promotion',
                          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
                      const Spacer(),
                      IconButton(onPressed: () => Navigator.pop(context), icon: const Icon(Icons.close))
                    ],
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 12, runSpacing: 12,
                    children: [
                      _field('Brand', _brand),
                      _field('Condition', _condition),
                      _field('Category', _category),
                      _field('Model', _model, width: 300),
                      _field('Quantity', _quantity, keyboardType: TextInputType.number),
                      _field('China', _china, keyboardType: TextInputType.number),
                      _field('Dubai', _dubai, keyboardType: TextInputType.number),
                      _field('Dubai \$', _dubaidollar, keyboardType: TextInputType.number),
                      _field('Remark', _remark, maxLines: 2, width: 580),
                    ],
                  ),
                  const SizedBox(height: 16),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
                      const SizedBox(width: 8),
                      ElevatedButton(
                        onPressed: () {
                          if (!_form.currentState!.validate()) return;
                          final item = PromotionItem(
                            id: widget.item?.id ?? '',
                            brand: _brand.text.trim(),
                            condition: _condition.text.trim(),
                            category: _category.text.trim(),
                            quantity: int.tryParse(_quantity.text.trim()),
                            model: _model.text.trim(),
                            china: num.tryParse(_china.text.trim()),
                            dubai: num.tryParse(_dubai.text.trim()),
                            dubaidollar: num.tryParse(_dubaidollar.text.trim()),
                            remark: _remark.text.trim(),
                            createdAt: widget.item?.createdAt,
                            updatedAt: widget.item?.updatedAt,
                          );
                          Navigator.pop(context, item);
                        },
                        style: ElevatedButton.styleFrom(backgroundColor: _blue, foregroundColor: _white),
                        child: Text(isEdit ? 'Save Changes' : 'Add Promotion'),
                      ),
                    ],
                  )
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _field(String label, TextEditingController c, {int maxLines = 1, double width = 260, TextInputType? keyboardType}) {
    return SizedBox(
      width: width,
      child: TextFormField(
        controller: c,
        maxLines: maxLines,
        keyboardType: keyboardType,
        validator: (v) => (v==null || v.trim().isEmpty) ? 'Required' : null,
        decoration: InputDecoration(
          labelText: label,
          filled: true,
          fillColor: const Color(0xFFF7F8FA),
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide.none),
          contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
        ),
      ),
    );
  }
}

// ===== Confirm dialog =====

class _ConfirmDialog extends StatelessWidget {
  final String title;
  final String message;
  const _ConfirmDialog({required this.title, required this.message});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Material(
        color: Colors.transparent,
        child: Container(
          width: 420,
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
              color: Colors.white, borderRadius: BorderRadius.circular(16),
              boxShadow: const [BoxShadow(blurRadius: 20, color: Color(0x22000000))]),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(title, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
              const SizedBox(height: 10),
              Text(message),
              const SizedBox(height: 16),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
                  const SizedBox(width: 8),
                  ElevatedButton(
                    onPressed: () => Navigator.pop(context, true),
                    style: ElevatedButton.styleFrom(backgroundColor: _blue, foregroundColor: _white),
                    child: const Text('OK'),
                  ),
                ],
              )
            ],
          ),
        ),
      ),
    );
  }
}

// ===== Numeric input dialog =====

class _NumberInputDialog extends StatefulWidget {
  final String title;
  final String label;
  final int initial;
  const _NumberInputDialog({required this.title, required this.label, this.initial = 1});

  @override
  State<_NumberInputDialog> createState() => _NumberInputDialogState();
}

class _NumberInputDialogState extends State<_NumberInputDialog> {
  late final TextEditingController _ctl = TextEditingController(text: widget.initial.toString());

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: SizedBox(
        width: 280,
        child: TextField(
          controller: _ctl,
          keyboardType: TextInputType.number,
          decoration: InputDecoration(
            labelText: widget.label,
            border: const OutlineInputBorder(),
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        ElevatedButton(
          onPressed: () => Navigator.pop(context, int.tryParse(_ctl.text.trim()) ?? widget.initial),
          style: ElevatedButton.styleFrom(backgroundColor: _blue, foregroundColor: _white),
          child: const Text('Apply'),
        ),
      ],
    );
  }
}

// ===== helpers =====

void _toast(BuildContext ctx, String msg) {
  final snack = SnackBar(content: Text(msg), behavior: SnackBarBehavior.floating);
  ScaffoldMessenger.of(ctx).showSnackBar(snack);
}

// Upload CSV instructions dialog
class _UploadCsvDialog extends StatelessWidget {
  final Future<void> Function() onPick;
  const _UploadCsvDialog({required this.onPick});

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Upload CSV'),
      content: SizedBox(
        width: 520,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: const [
            Text('Instructions:', style: TextStyle(fontWeight: FontWeight.w600)),
            SizedBox(height: 6),
            Text('• CSV must include these headers (any order):'),
            Text('  brand, condition, category, quantity, model, china, dubai, dubaidollar, remark'),
            SizedBox(height: 6),
            Text('• Quantity, china, dubai, dubaidollar should be numbers.'),
            Text('• Each subsequent row represents one promotion item to add.'),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        ElevatedButton(
          onPressed: () async {
            Navigator.pop(context);
            await onPick();
          },
          style: ElevatedButton.styleFrom(backgroundColor: _blue, foregroundColor: _white),
          child: const Text('Select CSV...'),
        ),
      ],
    );
  }
}

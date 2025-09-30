// lib/Weight list/weight_list_page.dart
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'dart:math' as math;

import 'package:change_user/Weight%20list/wl_api.dart';
import 'package:file_saver/file_saver.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:provider/provider.dart';
import 'package:dio/dio.dart';

import '../providers/auth_provider.dart';

import 'Weight_model.dart';
import 'add_edit_dialog.dart';

// ====================== UI TOKENS ======================
const _primary  = Color(0xFF0B63F6);
const _text     = Color(0xFF0F172A);
const _muted    = Color(0xFF6B7280);
const _border   = Color(0xFFE6EAF5);
const _rowLine  = Color(0xFFE5E7EB); // separator line

class _FlatCard extends StatelessWidget {
  final Widget child;
  final EdgeInsets padding;
  const _FlatCard({required this.child, this.padding = const EdgeInsets.all(12.0)});
  @override
  Widget build(BuildContext context) {
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18.0),
        border: Border.all(color: _border),
        boxShadow: const [
          BoxShadow(color: Color(0x0F000000), blurRadius: 10.0, offset: Offset(0.0, 6.0)),
        ],
      ),
      child: Padding(padding: padding, child: child),
    );
  }
}

// ===================== PERSISTED CACHE (disk) ======================
const _prefsKeyWlJson = 'wl:data';
const _prefsKeyWlAt   = 'wl:atMs';

// ===================== PAGE CACHE (memory) ======================
enum _WlAccess { loading, na, view, edit }

class _WlMemory {
  static List<WeightItem>? items;
  static String signature = '';
  static DateTime? at;

  static int visibleCount = 60;
  static double scrollOffset = 0.0;

  static String query = '';
  static final Set<String> selected = <String>{};

  // Access + boot cache (prevents spinner when switching tabs)
  static _WlAccess? accessMode;
  static String? accessCookie;
  static bool bootstrapped = false;
}

// ===================== PAGE ============================
class WeightListPage extends StatefulWidget {
  const WeightListPage({super.key});
  @override
  State<WeightListPage> createState() => _WeightListPageState();
}

class _WeightListPageState extends State<WeightListPage>
    with AutomaticKeepAliveClientMixin<WeightListPage> {
  // API (created after we have a cookie)
  WLApiService? _api;

  // Data & selection
  List<WeightItem> _items = <WeightItem>[];
  final Set<String> _selected = {..._WlMemory.selected};

  // State
  bool _loading = true;        // true only if no cache yet
  String _error = '';
  String _query = _WlMemory.query;

  // Polling + sync
  Timer? _pollTimer;
  static const _pollEvery = Duration(seconds: 5);
  bool _tickBusy = false;

  String _lastSignature = _WlMemory.signature;

  // Lazy window
  static const int _chunk = 60; // rows added per step
  final ScrollController _vController = ScrollController();
  int _visibleCount = _WlMemory.visibleCount;
  bool _isLoadingMore = false;

  // Access
  _WlAccess _access = _WlAccess.loading;
  String? _cookieSeen;
  String? _accessRawSig; // last raw "weightList" string we saw

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();

    // Restore cached list immediately (no spinner)
    final cached = _WlMemory.items;
    if (cached != null) {
      _items = List<WeightItem>.from(cached);
      _loading = false;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_WlMemory.scrollOffset > 0.0 && _vController.hasClients) {
          _vController.jumpTo(_WlMemory.scrollOffset);
        }
      });
    } else {
      _hydrateFromDisk();
    }

    _vController.addListener(() {
      _WlMemory.scrollOffset = _vController.hasClients ? _vController.offset : 0.0;
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final auth = context.watch<AuthProvider>();
    final cookie = auth.cookie;
    final loggedIn = auth.isLoggedIn && cookie != null && cookie.isNotEmpty;

    if (!loggedIn) {
      setState(() {
        _api = null;
        _access = _WlAccess.loading;
        _error = 'Not authenticated';
        _loading = false;
      });
      _stopPolling();
      return;
    }

    // Reuse cached access instantly (no flicker on tab switch)
    final cachedAccess =
    (_WlMemory.accessCookie == cookie) ? _WlMemory.accessMode : null;
    if (cachedAccess != null && _access != cachedAccess) {
      setState(() => _access = cachedAccess);
    }

    if (cookie != _cookieSeen) {
      _cookieSeen = cookie;
      _WlMemory.bootstrapped = false;
      _api = WLApiService(cookie: cookie!);

      if (cachedAccess == null) {
        _fetchAccessAndBootstrap(cookie, showSpinner: false);
      } else {
        if (!_WlMemory.bootstrapped) {
          _bootstrapAndSync().then((_) {
            _WlMemory.bootstrapped = true;
            _startPolling();
          });
        } else {
          _startPolling();
        }
      }
    } else {
      _startPolling();
    }
  }

  @override
  void dispose() {
    _saveMemCache();
    _vController.dispose();
    _stopPolling();
    super.dispose();
  }

  // ---------------- Polling orchestration ----------------
  void _startPolling() {
    _pollTimer?.cancel();
    _pollTimer = Timer.periodic(_pollEvery, (_) => _tick());
  }

  void _stopPolling() {
    _pollTimer?.cancel();
    _pollTimer = null;
  }

  Future<void> _tick() async {
    if (_tickBusy) return;
    _tickBusy = true;
    try {
      final auth = context.read<AuthProvider>();
      final cookie = auth.cookie;
      if (cookie == null || cookie.isEmpty) return;

      // 1) Check access; if changed, update UI immediately
      await _checkAccessChange(cookie);

      // 2) If we have access, do a silent data sync
      if (_access != _WlAccess.na) {
        await _silentSync();
      }
    } finally {
      _tickBusy = false;
    }
  }

  Future<void> _checkAccessChange(String cookie) async {
    try {
      final dio = Dio(BaseOptions(
        baseUrl: 'https://dev.api.change-networks.com/api/v1',
        headers: {'Cookie': cookie, 'Content-Type': 'application/json'},
        validateStatus: (s) => s != null && s >= 200 && s < 500,
      ));
      final res = await dio.get('/admin/me');
      final map = (res.data is Map) ? res.data as Map : const {};
      final data = (map['data'] ?? {}) as Map<String, dynamic>;
      final access = (data['access'] ?? {}) as Map<String, dynamic>;
      final raw = '${access['weightList'] ?? ''}';
      final rawUpper = raw.toUpperCase();

      if (rawUpper == _accessRawSig) return; // no change

      final newMode = _toMode(rawUpper);
      _accessRawSig = rawUpper;

      if (newMode != _access) {
        // Cache for warm tab switches
        _WlMemory.accessCookie = cookie;
        _WlMemory.accessMode = newMode;

        setState(() {
          _access = newMode;
          _error = '';
        });

        // If access turned NA, stop showing data (panel appears)
        // If access turned from NA -> V/EV, ensure data is present
        if (newMode == _WlAccess.na) {
          setState(() {
            _selected.clear();
          });
        } else if (_WlMemory.items == null || _items.isEmpty) {
          // Try to hydrate quickly without spinner
          await _load(resetWindow: true);
        }
      }
    } catch (_) {
      // On access check failure, keep current access state.
    }
  }

  _WlAccess _toMode(String sUpper) {
    if (sUpper.contains('ACCESS=NA')) return _WlAccess.na;
    if (sUpper.contains('ACCESS=EV')) return _WlAccess.edit;
    if (sUpper.contains('ACCESS=V'))  return _WlAccess.view;
    // Safe default — readonly
    return _WlAccess.view;
  }

  Future<void> _fetchAccessAndBootstrap(String cookie, {bool showSpinner = true}) async {
    if (showSpinner) {
      setState(() {
        _access = _WlAccess.loading;
        _error = '';
      });
    }
    try {
      final dio = Dio(BaseOptions(
        baseUrl: 'https://dev.api.change-networks.com/api/v1',
        headers: {'Cookie': cookie, 'Content-Type': 'application/json'},
        validateStatus: (s) => s != null && s >= 200 && s < 500,
      ));
      final res = await dio.get('/admin/me');
      final map = (res.data is Map) ? res.data as Map : const {};
      final data = (map['data'] ?? {}) as Map<String, dynamic>;
      final access = (data['access'] ?? {}) as Map<String, dynamic>;
      final rawUpper = '${access['weightList'] ?? ''}'.toUpperCase();

      _access = _toMode(rawUpper);
      _accessRawSig = rawUpper;

      _WlMemory.accessCookie = cookie;
      _WlMemory.accessMode = _access;

      if (_access == _WlAccess.na) {
        setState(() {
          _loading = false;
          _items = [];
          _selected.clear();
        });
        return;
      }

      await _bootstrapAndSync();
      _WlMemory.bootstrapped = true;
      _startPolling();
    } catch (_) {
      _access = _WlAccess.view;
      _WlMemory.accessCookie = cookie;
      _WlMemory.accessMode = _access;

      await _bootstrapAndSync();
      _WlMemory.bootstrapped = true;
      _startPolling();
    }
    if (mounted) setState(() {});
  }

  // ---------------- Boot / Sync ----------------
  Future<void> _bootstrapAndSync() async {
    try {
      _setLoadingIfNoCache(true);
      if (_WlMemory.items == null) {
        await _load(resetWindow: true);
      } else {
        await _silentSync();
      }
    } catch (e) {
      setState(() { _error = e.toString(); _loading = false; });
    }
  }

  void _setLoadingIfNoCache(bool v) {
    if (_WlMemory.items == null) setState(() => _loading = v);
  }

  Future<void> _hydrateFromDisk() async {
    try {
      final sp = await SharedPreferences.getInstance();
      final jsonStr = sp.getString(_prefsKeyWlJson);
      if (jsonStr == null || jsonStr.isEmpty) return;

      final raw = jsonDecode(jsonStr) as List<dynamic>;
      final List<Map<String, dynamic>> data =
      raw.map((e) => Map<String, dynamic>.from(e as Map)).toList();

      _applyNewData(data, resetWindow: false);
      if (mounted) setState(() => _loading = false);
    } catch (_) {/* ignore */}
  }

  Future<void> _persistToDisk(String json) async {
    try {
      final sp = await SharedPreferences.getInstance();
      await sp.setString(_prefsKeyWlJson, json);
      await sp.setInt(_prefsKeyWlAt, DateTime.now().millisecondsSinceEpoch);
    } catch (_) {/* ignore */}
  }

  // Silent sync (no spinner). If changed, update while preserving window/selection.
  Future<void> _silentSync() async {
    if (_api == null) return;
    try {
      final data = await _api!.getWeightList();
      final sig = jsonEncode(data);
      if (sig != _lastSignature) {
        _applyNewData(
          data.map((e) => Map<String, dynamic>.from(e)).toList(),
          resetWindow: false,
        );
      }
    } catch (_) {
      // ignore sync errors; cache stays
    }
  }

  Future<void> _load({required bool resetWindow}) async {
    if (_api == null) return;
    try {
      final data = await _api!.getWeightList();
      _applyNewData(
        data.map((e) => Map<String, dynamic>.from(e)).toList(),
        resetWindow: resetWindow,
      );
    } catch (e) {
      setState(() { _error = e.toString(); });
    } finally {
      if (mounted) setState(() { _loading = false; });
    }
  }

  void _applyNewData(List<Map<String, dynamic>> data, {required bool resetWindow}) {
    final jsonStr = jsonEncode(data);
    _lastSignature = jsonStr;

    final newItems = data.map(WeightItem.fromApi).toList();

    // Keep only selections that still exist
    final newSelected = _selected.where((id) => newItems.any((e) => e.id == id)).toSet();

    _items = newItems;
    _selected
      ..clear()
      ..addAll(newSelected);

    // Preserve window unless forced reset
    final total = _items.length;
    _visibleCount = (resetWindow ? _chunk : _visibleCount);
    _visibleCount = math.min(math.max(_visibleCount, 0), total);

    _saveMemCache(signature: _lastSignature);
    // Persist to disk (fire-and-forget)
    // ignore: discarded_futures
    _persistToDisk(jsonStr);

    if (mounted) setState(() {});
  }

  void _saveMemCache({String? signature}) {
    _WlMemory.items        = List<WeightItem>.from(_items);
    _WlMemory.signature    = signature ?? _lastSignature;
    _WlMemory.at           = DateTime.now();
    _WlMemory.visibleCount = _visibleCount;
    _WlMemory.query        = _query;
    _WlMemory.selected
      ..clear()
      ..addAll(_selected);
    _WlMemory.scrollOffset = _vController.hasClients ? _vController.offset : _WlMemory.scrollOffset;
  }

  // ---------------- Helpers ----------------
  List<WeightItem> get _filtered {
    final q = _query.trim().toLowerCase();
    if (q.isEmpty) return _items;
    return _items.where((e) => e.modelNo.toLowerCase().contains(q)).toList();
  }

  void _maybeLoadMore(ScrollMetrics m) {
    if (_isLoadingMore) return;
    final total = _filtered.length;
    if (_visibleCount >= total) return;

    if (m.pixels >= m.maxScrollExtent - 200.0) {
      _isLoadingMore = true;
      setState(() {
        _visibleCount = (_visibleCount + _chunk);
        _visibleCount = math.min(math.max(_visibleCount, 0), total);
        _saveMemCache();
      });
      WidgetsBinding.instance.addPostFrameCallback((_) => _isLoadingMore = false);
    }
  }

  void _resetWindow() {
    final total = _filtered.length;
    setState(() {
      _visibleCount = math.min(_chunk, total);
      _saveMemCache();
    });
  }

  List<WeightItem> _visibleRows() =>
      _filtered.take(math.min(_visibleCount, _filtered.length)).toList();

  List<WeightItem> _selectedItems() =>
      _items.where((e) => _selected.contains(e.id)).toList();

  bool _allVisibleSelected(List<WeightItem> visible) =>
      visible.isNotEmpty && visible.every((e) => _selected.contains(e.id));

  void _toggleSelectVisible(List<WeightItem> visible) {
    final makeAll = !_allVisibleSelected(visible);
    setState(() {
      if (makeAll) {
        _selected.addAll(visible.map((e) => e.id));
      } else {
        for (final r in visible) { _selected.remove(r.id); }
      }
      _saveMemCache();
    });
  }

  void _blueSnack(String msg) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        backgroundColor: _primary,
        content: Text(msg, style: const TextStyle(color: Colors.white)),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  // ---------------- Access helpers ----------------
  bool get _canEdit => _access == _WlAccess.edit;

  // ---------------- Actions ----------------
  Future<void> _onAdd() async {
    if (!_canEdit || _api == null) return;
    final result = await showWLDialog<String>(context, AddEditDialog(api: _api!));
    if (result == 'added') { await _load(resetWindow: false); _blueSnack('Item(s) added successfully'); }
  }

  Future<void> _onEdit() async {
    if (!_canEdit || _api == null) return;
    if (_selected.length != 1) return;
    final item = _items.firstWhere((e) => e.id == _selected.single);
    final result = await showWLDialog<String>(context, AddEditDialog(api: _api!, editItem: item));
    if (result == 'updated') { await _load(resetWindow: false); _blueSnack('Item updated successfully'); }
  }

  Future<void> _onDelete() async {
    if (!_canEdit || _api == null) return;
    if (_selected.isEmpty) return;
    final count = _selected.length;
    final ok = await showWLDialog<bool>(
      context,
      AlertDialog(
        title: const Text('Delete'),
        content: Text('Delete $count item(s)?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Delete')),
        ],
      ),
    );
    if (ok != true) return;

    final ids = _selected.toList();
    try {
      await _api!.deleteWeights(ids);
    } catch (_) {
      for (final id in ids) {
        try { await _api!.deleteWeight(id); } catch (_) {}
      }
    }
    await _load(resetWindow: false);
    _blueSnack('Deleted $count item(s)');
  }

  Future<void> _exportSelectedToCsv() async {
    final rows = _selectedItems();
    if (rows.isEmpty) return;
    final b = StringBuffer()..writeln('Model No,Weight Kg,Weight Lbs,Dimension');
    for (final r in rows) {
      b.writeln('${_csvEscape(r.modelNo)},${r.weightKg},${r.weightLbs.toStringAsFixed(2)},${_csvEscape(r.dimensionCm)}');
    }
    final bytes = Uint8List.fromList(b.toString().codeUnits);
    await FileSaver.instance.saveFile(
      name: 'weight_selected_${DateTime.now().millisecondsSinceEpoch}',
      bytes: bytes,
      ext: 'csv',
      mimeType: MimeType.text,
    );
    _blueSnack('Downloaded ${rows.length} row(s) as CSV');
  }

  Future<void> _copySelectedToClipboard() async {
    final rows = _selectedItems();
    if (rows.isEmpty) return;
    final b = StringBuffer()..writeln('Model No\tWeight Kg\tWeight Lbs\tDimension');
    for (final r in rows) {
      b.writeln('${r.modelNo}\t${r.weightKg}\t${r.weightLbs.toStringAsFixed(2)}\t${r.dimensionCm}');
    }
    await Clipboard.setData(ClipboardData(text: b.toString()));
    _blueSnack('Copied ${rows.length} row(s) to clipboard');
  }

  // ---------------- Build ----------------
  @override
  Widget build(BuildContext context) {
    super.build(context);

    if (_access == _WlAccess.loading) {
      return const Scaffold(
        backgroundColor: Colors.white,
        body: SafeArea(child: Center(child: CircularProgressIndicator())),
      );
    }

    if (_access == _WlAccess.na) {
      return Scaffold(
        backgroundColor: Colors.white,
        body: SafeArea(
          child: Center(
            child: _FlatCard(
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
              child: const Text('No access', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: _text)),
            ),
          ),
        ),
      );
    }

    final visible = _visibleRows();

    final themed = Theme.of(context).copyWith(
      scaffoldBackgroundColor: Colors.white,
      dividerColor: Colors.transparent,
      inputDecorationTheme: InputDecorationTheme(
        isDense: true,
        filled: true,
        fillColor: Colors.white,
        hintStyle: TextStyle(color: _muted.withOpacity(.9)),
        contentPadding: const EdgeInsets.symmetric(horizontal: 12.0, vertical: 12.0),
        prefixIconColor: _muted,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12.0),
          borderSide: const BorderSide(color: _border),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12.0),
          borderSide: const BorderSide(color: _border),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12.0),
          borderSide: const BorderSide(color: _primary, width: 1.2),
        ),
      ),
      checkboxTheme: CheckboxThemeData(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6.0)),
        side: const BorderSide(color: _border, width: 1.0),
        fillColor: MaterialStateProperty.resolveWith(
              (s) => s.contains(MaterialState.selected) ? _primary : Colors.white,
        ),
        checkColor: const MaterialStatePropertyAll(Colors.white),
        visualDensity: VisualDensity.compact,
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: _primary,
          foregroundColor: Colors.white,
          elevation: 0,
          padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 12.0),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12.0)),
          textStyle: const TextStyle(fontWeight: FontWeight.w600),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          side: const BorderSide(color: _border),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12.0)),
          padding: const EdgeInsets.symmetric(horizontal: 14.0, vertical: 12.0),
          foregroundColor: _text,
          textStyle: const TextStyle(fontWeight: FontWeight.w600),
        ),
      ),
    );

    const double checkCol = 56.0;
    const double rowHeight = 56.0;
    const double gap = 12.0;

    const int fModel = 40;
    const int fKg    = 20;
    const int fLbs   = 20;
    const int fDim   = 40;

    Widget hdr(String text) => Text(
      text,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.0, letterSpacing: .2, color: _text),
    );

    Widget cell(String text, {FontWeight weight = FontWeight.w500}) => Text(
      text,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(fontWeight: weight, fontSize: 13.0, color: _text),
    );

    Widget rowShell({required Widget child, bool header = false, Color? color}) => Container(
      decoration: BoxDecoration(
        color: color ?? Colors.white,
        border: Border(bottom: BorderSide(color: _rowLine, width: header ? 1.0 : 0.8)),
      ),
      height: rowHeight,
      padding: const EdgeInsets.symmetric(horizontal: 16.0),
      alignment: Alignment.centerLeft,
      child: child,
    );

    final editEnabled   = _canEdit && _selected.length == 1;
    final deleteEnabled = _canEdit && _selected.isNotEmpty;

    return Theme(
      data: themed,
      child: Scaffold(
        backgroundColor: Colors.white,
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16.0, 8.0, 16.0, 16.0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text('Weight List', style: TextStyle(fontSize: 22.0, fontWeight: FontWeight.w800, color: _text)),
                const SizedBox(height: 12.0),

                // ONE-LINE TOOLBAR
                _FlatCard(
                  padding: const EdgeInsets.symmetric(horizontal: 12.0, vertical: 10.0),
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        if (_canEdit)
                          ElevatedButton.icon(
                            onPressed: _onAdd,
                            icon: const Icon(Icons.add, size: 18.0),
                            label: const Text('Add'),
                          ),
                        if (_canEdit) const SizedBox(width: 8.0),

                        OutlinedButton.icon(
                          onPressed: () => _toggleSelectVisible(visible),
                          icon: const Icon(Icons.select_all, size: 18.0),
                          label: Text(_allVisibleSelected(visible) ? 'Unselect visible' : 'Select visible'),
                        ),

                        const SizedBox(width: 12.0),
                        ConstrainedBox(
                          constraints: const BoxConstraints(minWidth: 240.0, maxWidth: 520.0),
                          child: SizedBox(
                            width: 360.0,
                            child: TextField(
                              onChanged: (v) {
                                setState(() {
                                  _query = v;
                                  _resetWindow();
                                });
                              },
                              decoration: const InputDecoration(
                                hintText: 'Search...',
                                prefixIcon: Icon(Icons.search, size: 18.0),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 12.0),

                        OutlinedButton.icon(
                          onPressed: editEnabled ? _onEdit : null,
                          icon: const Icon(Icons.edit_outlined, size: 18.0),
                          label: const Text('Edit'),
                        ),
                        const SizedBox(width: 8.0),
                        OutlinedButton.icon(
                          onPressed: deleteEnabled ? _onDelete : null,
                          icon: const Icon(Icons.delete_outline, size: 18.0),
                          label: const Text('Delete'),
                        ),
                        const SizedBox(width: 8.0),
                        OutlinedButton.icon(
                          onPressed: _selected.isNotEmpty ? _copySelectedToClipboard : null,
                          icon: const Icon(Icons.copy_all, size: 18.0),
                          label: const Text('Copy'),
                        ),
                        const SizedBox(width: 8.0),
                        OutlinedButton.icon(
                          onPressed: _selected.isNotEmpty ? _exportSelectedToCsv : null,
                          icon: const Icon(Icons.download_outlined, size: 18.0),
                          label: const Text('CSV'),
                        ),
                      ],
                    ),
                  ),
                ),

                const SizedBox(height: 12.0),

                // TABLE
                Expanded(
                  child: _loading
                      ? const Center(child: CircularProgressIndicator())
                      : (_error.isNotEmpty
                      ? Center(child: Text(_error, style: const TextStyle(color: Colors.red)))
                      : _FlatCard(
                    padding: EdgeInsets.zero,
                    child: Scrollbar(
                      controller: _vController,
                      thumbVisibility: true,
                      child: NotificationListener<ScrollNotification>(
                        onNotification: (n) {
                          if (n is ScrollUpdateNotification || n is OverscrollNotification) {
                            _maybeLoadMore(n.metrics);
                          }
                          return false;
                        },
                        child: ListView.builder(
                          key: const PageStorageKey('wl_list'),
                          controller: _vController,
                          itemCount: _visibleRows().length + 1,
                          itemBuilder: (context, index) {
                            final rows = _visibleRows();
                            if (index == 0) {
                              return rowShell(
                                header: true,
                                child: Row(
                                  children: [
                                    const SizedBox(width: checkCol),
                                    Expanded(flex: fModel, child: Padding(padding: const EdgeInsets.only(right: gap), child: hdr('MODELNO'))),
                                    Expanded(flex: fKg,    child: Padding(padding: const EdgeInsets.only(right: gap), child: hdr('WEIGHT (KG)'))),
                                    Expanded(flex: fLbs,   child: Padding(padding: const EdgeInsets.only(right: gap), child: hdr('WEIGHT (LBS)'))),
                                    Expanded(flex: fDim,   child: hdr('DIMENSIONS')),
                                  ],
                                ),
                              );
                            }

                            final i = index - 1;
                            if (i >= rows.length) return const SizedBox.shrink();

                            final item = rows[i];
                            final selected = _selected.contains(item.id);

                            return InkWell(
                              onTap: () {
                                setState(() {
                                  if (selected) { _selected.remove(item.id); } else { _selected.add(item.id); }
                                  _saveMemCache();
                                });
                              },
                              child: rowShell(
                                color: selected ? _primary.withOpacity(.05) : Colors.white,
                                child: Row(
                                  children: [
                                    SizedBox(
                                      width: checkCol,
                                      child: Checkbox(
                                        value: selected,
                                        onChanged: (v) {
                                          setState(() {
                                            if (v == true) { _selected.add(item.id); } else { _selected.remove(item.id); }
                                            _saveMemCache();
                                          });
                                        },
                                      ),
                                    ),
                                    Expanded(flex: fModel, child: Padding(padding: const EdgeInsets.only(right: gap), child: cell(item.modelNo, weight: FontWeight.w600))),
                                    Expanded(flex: fKg,    child: Padding(padding: const EdgeInsets.only(right: gap), child: cell(item.weightKg.toString()))),
                                    Expanded(flex: fLbs,   child: Padding(padding: const EdgeInsets.only(right: gap), child: cell(item.weightLbs.toStringAsFixed(2)))),
                                    Expanded(flex: fDim,   child: cell(item.dimensionCm)),
                                  ],
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                    ),
                  )),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// ===== CSV escape =====
String _csvEscape(String s) {
  if (s.contains(',') || s.contains('"') || s.contains('\n')) {
    return '"${s.replaceAll('"', '""')}"';
  }
  return s;
}

// ================== DIALOG ANIMATION ==================
Future<T?> showWLDialog<T>(BuildContext context, Widget child) {
  return showGeneralDialog<T>(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'Dialog',
    transitionDuration: const Duration(milliseconds: 230),
    pageBuilder: (ctx, a1, a2) =>
        Center(child: Material(color: Colors.transparent, child: child)),
    transitionBuilder: (ctx, anim, sec, w) {
      final curved = CurvedAnimation(
        parent: anim,
        curve: Curves.easeOutCubic,
        reverseCurve: Curves.easeInCubic,
      );
      return FadeTransition(
        opacity: curved,
        child: ScaleTransition(
          scale: Tween<double>(begin: .98, end: 1.0).animate(curved),
          child: w,
        ),
      );
    },
  );
}

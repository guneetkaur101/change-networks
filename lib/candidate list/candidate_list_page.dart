// lib/candidates/candidate_list_page.dart
import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher_string.dart';
import 'package:file_saver/file_saver.dart';
import 'package:excel/excel.dart' as xls;

import '../providers/auth_provider.dart';
import 'candidate_api.dart';
import 'candidate_detail_dialog.dart';

// ====================== UI TOKENS ======================
const _primary = Color(0xFF0B63F6);
const _text = Color(0xFF0F172A);
const _muted = Color(0xFF6B7280);
const _border = Color(0xFFE6EAF5);
const _rowLine = Color(0xFFE5E7EB);
// Enough width to fit 2 IconButtons + popup menu without overflow
const double _actionsW = 120;

class _FlatCard extends StatelessWidget {
  final Widget child;
  final EdgeInsets padding;
  const _FlatCard({required this.child, this.padding = const EdgeInsets.all(12)});
  @override
  Widget build(BuildContext context) {
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: _border),
        boxShadow: const [
          BoxShadow(color: Color(0x0F000000), blurRadius: 10, offset: Offset(0, 6)),
        ],
      ),
      child: Padding(padding: padding, child: child),
    );
  }
}

// ===================== ACCESS ======================
enum _AccessMode { loading, na, view, edit }
_AccessMode _modeFromRaw(String rawUpper) {
  String v = rawUpper;
  final i = v.indexOf('ACCESS=');
  if (i >= 0) v = v.substring(i + 7);
  final semi = v.indexOf(';');
  if (semi >= 0) v = v.substring(0, semi);
  v = v.trim();
  if (v == 'EV') return _AccessMode.edit;
  if (v == 'V') return _AccessMode.view;
  return _AccessMode.na;
}

const _accessKey = 'candidate';

// ===================== MEMORY CACHE ======================
class _Mem {
  static List<Map<String, dynamic>>? raw;
  static String jsonSig = '';
  static int visible = 60;
  static double scroll = 0.0;
  static String query = '';
  static _AccessMode? access;
  static String? accessCookie;
  static int page = 1;
  static bool reachedEnd = false;
}

class CandidateListPage extends StatefulWidget {
  const CandidateListPage({super.key});
  @override
  State<CandidateListPage> createState() => _CandidateListPageState();
}

class _CandidateListPageState extends State<CandidateListPage>
    with AutomaticKeepAliveClientMixin {
  CandidatesApiService? _api;

  List<CandidateRow> _items = <CandidateRow>[];

  bool _loading = true;
  String _error = '';
  String _query = _Mem.query;

  _AccessMode _access = _AccessMode.loading;
  String? _cookieSeen;
  String? _accessRawSig;

  // window + scroll
  static const _chunk = 60;
  int _visible = _Mem.visible;
  final ScrollController _v = ScrollController();
  bool _loadingMore = false;

  // polling
  Timer? _poll;
  static const _every = Duration(seconds: 15);
  bool _tickBusy = false;

  // pagination
  int _page = _Mem.page;
  bool _reachedEnd = _Mem.reachedEnd;

  // disk
  static const _prefsKeyJson = 'cand:list:json';
  static const _prefsKeyAt = 'cand:list:at';

  String _lastSig = _Mem.jsonSig;

  // selection
  final Set<String> _selectedIds = <String>{};
  bool get _hasSelection => _selectedIds.isNotEmpty;

  // status filter
  static const List<String> _statusOptions = <String>[
    'All', 'applied', 'selected', 'on hold', 'rejected', 'pending'
  ];
  String _statusFilter = 'All';

  // search debounce
  Timer? _debounce;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    if (_Mem.raw != null) {
      _applyRaw(_Mem.raw!, resetWindow: false, append: false);
      _loading = false;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_v.hasClients && _Mem.scroll > 0) _v.jumpTo(_Mem.scroll);
      });
    } else {
      _hydrateFromDisk();
    }
    _v.addListener(() => _Mem.scroll = _v.hasClients ? _v.offset : 0.0);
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
        _access = _AccessMode.loading;
        _error = 'Not authenticated';
        _loading = false;
      });
      _stopPolling();
      return;
    }

    final cachedAccess = (_Mem.accessCookie == cookie) ? _Mem.access : null;
    if (cachedAccess != null && _access != cachedAccess) setState(() => _access = cachedAccess);

    if (cookie != _cookieSeen) {
      _cookieSeen = cookie;
      _api = CandidatesApiService(cookie: cookie!);
      _fetchAccessAndFirstLoad(cookie, showSpinner: cachedAccess == null);
    } else {
      _startPolling();
    }
  }

  @override
  void dispose() {
    _saveMem();
    _v.dispose();
    _stopPolling();
    _debounce?.cancel();
    super.dispose();
  }

  // ---------- Polling ----------
  void _startPolling() {
    _poll?.cancel();
    _poll = Timer.periodic(_every, (_) => _tick());
  }

  void _stopPolling() {
    _poll?.cancel();
    _poll = null;
  }

  Future<void> _tick() async {
    if (_tickBusy) return;
    _tickBusy = true;
    try {
      final auth = context.read<AuthProvider>();
      final cookie = auth.cookie;
      if (cookie == null || cookie.isEmpty) return;

      await _checkAccessChange(cookie);
      if (_access != _AccessMode.na) await _silentSync();
    } finally {
      _tickBusy = false;
    }
  }

  Future<void> _fetchAccessAndFirstLoad(String cookie, {bool showSpinner = true}) async {
    if (showSpinner) setState(() => _access = _AccessMode.loading);
    try {
      final dio = Dio(BaseOptions(
        baseUrl: kCandBaseUrl,
        headers: {'Cookie': cookie, 'Content-Type': 'application/json'},
        validateStatus: (s) => s != null && s >= 200 && s < 500,
      ));
      final res = await dio.get('/admin/me');
      final map = (res.data is Map) ? res.data as Map : const {};
      final data = (map['data'] ?? {}) as Map<String, dynamic>;
      final access = (data['access'] ?? {}) as Map<String, dynamic>;
      final rawUpper = '${access[_accessKey] ?? ''}'.toString().toUpperCase();
      _accessRawSig = rawUpper;
      _access = _modeFromRaw(rawUpper);

      _Mem.accessCookie = cookie;
      _Mem.access = _access;

      if (_access == _AccessMode.na) {
        setState(() {
          _items = [];
          _loading = false;
        });
        _startPolling();
        return;
      }

      _page = 1;
      _reachedEnd = false;
      await _load(resetWindow: _Mem.raw == null, append: false);
      _startPolling();
    } catch (_) {
      _access = _AccessMode.view;
      _Mem.accessCookie = cookie;
      _Mem.access = _access;
      await _load(resetWindow: false, append: false);
      _startPolling();
    }
    if (mounted) setState(() {});
  }

  Future<void> _checkAccessChange(String cookie) async {
    try {
      final dio = Dio(BaseOptions(
        baseUrl: kCandBaseUrl,
        headers: {'Cookie': cookie, 'Content-Type': 'application/json'},
        validateStatus: (s) => s != null && s >= 200 && s < 500,
      ));
      final res = await dio.get('/admin/me');
      final map = (res.data is Map) ? res.data as Map : const {};
      final data = (map['data'] ?? {}) as Map<String, dynamic>;
      final access = (data['access'] ?? {}) as Map<String, dynamic>;
      final rawUpper = '${access[_accessKey] ?? ''}'.toString().toUpperCase();

      if (rawUpper == _accessRawSig) return;
      _accessRawSig = rawUpper;

      final newMode = _modeFromRaw(rawUpper);
      if (newMode != _access) {
        _Mem.accessCookie = cookie;
        _Mem.access = newMode;
        setState(() => _access = newMode);
        if (newMode == _AccessMode.na) {
          setState(() => _items = []);
        } else if (_items.isEmpty) {
          _page = 1;
          _reachedEnd = false;
          await _load(resetWindow: true, append: false);
        }
      }
    } catch (_) {/* keep previous */}
  }

  // ---------- Disk ----------
  Future<void> _hydrateFromDisk() async {
    try {
      final sp = await SharedPreferences.getInstance();
      final jsonStr = sp.getString(_prefsKeyJson);
      if (jsonStr == null || jsonStr.isEmpty) return;
      final raw = jsonDecode(jsonStr);
      if (raw is List) {
        final safe = raw
            .whereType<Map>()
            .map<Map<String, dynamic>>((m) => m.cast<String, dynamic>())
            .toList();
        _applyRaw(safe, resetWindow: false, append: false);
        if (mounted) setState(() => _loading = false);
      }
    } catch (_) {/* ignore */}
  }

  Future<void> _persistRaw(List<Map<String, dynamic>> raw) async {
    try {
      final sp = await SharedPreferences.getInstance();
      await sp.setString(_prefsKeyJson, jsonEncode(raw));
      await sp.setInt(_prefsKeyAt, DateTime.now().millisecondsSinceEpoch);
    } catch (_) {/* ignore */}
  }

  // ---------- Data ----------
  Future<void> _silentSync() async {
    if (_api == null) return;
    try {
      final list = await _api!.list(page: 1, search: ''); // server-side search kept disabled here
      final raw = list.map((e) => e.raw).toList();
      final sig = jsonEncode(raw);
      if (sig != _lastSig) {
        _applyRaw(raw, resetWindow: false, append: false);
      }
    } catch (_) {/* ignore */}
  }

  Future<void> _load({required bool resetWindow, required bool append}) async {
    if (_api == null || _reachedEnd) return;
    try {
      final list = await _api!.list(page: _page, search: ''); // keep using server default; UI filters client-side
      final raw = list.map((e) => e.raw).toList();
      _applyRaw(raw, resetWindow: resetWindow, append: append);
      if (list.isEmpty) _reachedEnd = true;
    } catch (e) {
      setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _applyRaw(List<Map<String, dynamic>> raw,
      {required bool resetWindow, required bool append}) {
    final sig = jsonEncode(raw);
    if (!append) _lastSig = sig;

    final List<CandidateRow> items =
    raw.map<CandidateRow>(CandidateRow.fromJson).toList();

    if (append) {
      _items.addAll(items);
    } else {
      _items = items;
    }

    final total = _items.length;
    _visible = resetWindow ? math.min(_chunk, total) : math.min(_visible, total);

    _saveMem(raw: _items.map((e) => e.raw).toList(), sig: _lastSig);
    // ignore: discarded_futures
    _persistRaw(_items.map((e) => e.raw).toList());

    if (mounted) setState(() {});
  }

  void _saveMem({List<Map<String, dynamic>>? raw, String? sig}) {
    if (raw != null) _Mem.raw = List<Map<String, dynamic>>.from(raw);
    if (sig != null) _Mem.jsonSig = sig;
    _Mem.visible = _visible;
    _Mem.scroll = _v.hasClients ? _v.offset : _Mem.scroll;
    _Mem.query = _query;
    _Mem.page = _page;
    _Mem.reachedEnd = _reachedEnd;
  }

  // ---------- Helpers ----------
  List<CandidateRow> get _filtered {
    final q = _query.trim().toLowerCase();
    final status = _statusFilter.toLowerCase();

    Iterable<CandidateRow> list = _items;

    if (q.isNotEmpty) {
      list = list.where((e) {
        final text =
        '${e.name} ${e.jobTitle} ${e.position.join(" ")} ${e.email} ${e.mobile} ${e.location} ${e.status} ${e.remark}'
            .toLowerCase();
        return text.contains(q);
      });
    }

    if (status != 'all') {
      list = list.where((e) => e.status.toLowerCase() == status);
    }

    return list.toList();
  }

  void _maybeLoadMore(ScrollMetrics m) async {
    if (_loadingMore) return;
    final total = _filtered.length;
    if (_visible < total) {
      if (m.pixels >= m.maxScrollExtent - 200) {
        _loadingMore = true;
        setState(() {
          _visible = math.min(_visible + _chunk, total);
          _saveMem();
        });
        WidgetsBinding.instance
            .addPostFrameCallback((_) => _loadingMore = false);
      }
      return;
    }
    // visible reached the filtered total; try next page if not end
    if (!_reachedEnd && m.pixels >= m.maxScrollExtent - 200) {
      _loadingMore = true;
      _page += 1;
      await _load(resetWindow: false, append: true);
      _loadingMore = false;
    }
  }

  bool get _canEdit => _access == _AccessMode.edit;

  void _toastOk(String msg) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      backgroundColor: _primary,
      content: Text(msg, style: const TextStyle(color: Colors.white)),
      behavior: SnackBarBehavior.floating,
    ));
  }

  void _toastErr(Object err, [String fallback = 'Something went wrong']) {
    String msg = fallback;
    if (err is DioException) {
      final d = err.response?.data;
      if (d is Map && d['message'] != null) {
        msg = d['message'].toString();
      } else {
        msg = err.message ?? fallback;
      }
    } else if (err is Exception) {
      msg = err.toString().replaceFirst('Exception: ', '');
    }
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      backgroundColor: const Color(0xFFFF4A5B),
      content: Text(msg, style: const TextStyle(color: Colors.white)),
      behavior: SnackBarBehavior.floating,
    ));
  }

  Future<void> _onView(CandidateRow row) async {
    if (_api == null) return;
    try {
      final bundle = await _api!.preview(row.id);
      if (!mounted) return;
      await showCandidateDetailDialog(context, bundle: bundle, pdfOpener: (candidateInfoId) {
        final url = _api!.pdfUrl(candidateInfoId);
        launchUrlString(url, mode: LaunchMode.externalApplication);
      });
    } catch (e) {
      _toastErr(e, 'Failed to open candidate');
    }
  }

  Future<void> _onDownload(CandidateRow row) async {
    if (row.resumeUrl.isEmpty) {
      _toastErr('No resume found', 'No resume found');
      return;
    }
    launchUrlString(row.resumeUrl, mode: LaunchMode.externalApplication);
  }

  Future<void> _onStatus(CandidateRow row, String newStatus) async {
    if (_api == null) return;
    try {
      await _api!.updateStatus(candidateId: row.id, status: newStatus);
      // Reflect immediately
      final i = _items.indexWhere((e) => e.id == row.id);
      if (i >= 0) {
        setState(() => _items[i] = CandidateRow.fromJson(
          {..._items[i].raw, 'status': newStatus},
        ));
      }
      _toastOk('Status updated');
    } catch (e) {
      _toastErr(e, 'Status update failed');
    }
  }

  List<CandidateRow> get _selectedRows {
    final map = {for (final r in _items) r.id: r};
    return _selectedIds.map((id) => map[id]).whereType<CandidateRow>().toList();
  }

  Future<void> _copySelectedToClipboard() async {
    final rows = _selectedRows;
    if (rows.isEmpty) return;

    final headers = [
      'Name','Position','RelevantExp','TotalExp','CurrentCTC','MinExpectedCTC',
      'Email','Mobile','WhatsApp','Location','Date','Status','Remark'
    ];
    final lines = <String>[];
    lines.add(headers.join('\t'));

    for (final r in rows) {
      final dateStr = r.date != null
          ? '${r.date!.month}/${r.date!.day}/${r.date!.year}'
          : '';
      final cells = [
        r.name,
        (r.position.isNotEmpty ? r.position.first : r.jobTitle),
        r.relevantExperience,
        r.totalExperience,
        r.currentCTC,
        r.minExpectedCTC,
        r.email,
        r.mobile,
        r.whatsapp,
        r.location,
        dateStr,
        r.status,
        r.remark,
      ].map((s) => (s ?? '').toString().replaceAll('\t', ' ')).toList();
      lines.add(cells.join('\t'));
    }

    final text = lines.join('\n');
    await Clipboard.setData(ClipboardData(text: text));
    _toastOk('Copied ${rows.length} row(s) to clipboard');
  }

  Future<void> _exportSelectedToExcel() async {
    final rows = _selectedRows;
    if (rows.isEmpty) return;

    final book = xls.Excel.createExcel();
    final sheet = book['Candidates'];

    // Helper to write a whole row using TextCellValue
    void writeRow(int rowIndex, List<String> values) {
      for (int col = 0; col < values.length; col++) {
        sheet
            .cell(xls.CellIndex.indexByColumnRow(columnIndex: col, rowIndex: rowIndex))
            .value = xls.TextCellValue(values[col]);
      }
    }

    // Headers
    final headers = [
      'Name','Position','RelevantExp','TotalExp','CurrentCTC','MinExpectedCTC',
      'Email','Mobile','WhatsApp','Location','Date','Status','Remark','ResumeURL'
    ];
    int r = 0;
    writeRow(r++, headers);

    // Data
    for (final c in rows) {
      final dateStr = c.date != null
          ? '${c.date!.month}/${c.date!.day}/${c.date!.year}'
          : '';
      writeRow(r++, [
        c.name,
        (c.position.isNotEmpty ? c.position.first : c.jobTitle),
        c.relevantExperience,
        c.totalExperience,
        c.currentCTC,
        c.minExpectedCTC,
        c.email,
        c.mobile,
        c.whatsapp,
        c.location,
        dateStr,
        c.status,
        c.remark,
        c.resumeUrl,
      ]);
    }

    final bytes = Uint8List.fromList(book.encode()!); // List<int> -> Uint8List
    final fileName = 'candidates_${DateTime.now().millisecondsSinceEpoch}.xlsx';

    await FileSaver.instance.saveFile(
      name: fileName,
      bytes: bytes,
      ext: 'xlsx',
      mimeType: MimeType.microsoftExcel,
    );

    _toastOk('Exported ${rows.length} row(s) to $fileName');
  }

  // ---------- Build ----------
  @override
  Widget build(BuildContext context) {
    super.build(context);

    final themed = Theme.of(context).copyWith(
      scaffoldBackgroundColor: Colors.white,
      dividerColor: Colors.transparent,
      inputDecorationTheme: InputDecorationTheme(
        isDense: true,
        filled: true,
        fillColor: Colors.white,
        hintStyle: TextStyle(color: _muted.withOpacity(.9)),
        contentPadding:
        const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
        prefixIconColor: _muted,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: _border),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: _border),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: _primary, width: 1.2),
        ),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: _primary,
          foregroundColor: Colors.white,
          elevation: 0,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          shape:
          RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          textStyle: const TextStyle(fontWeight: FontWeight.w600),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          side: const BorderSide(color: _border),
          shape:
          RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          foregroundColor: _text,
          textStyle: const TextStyle(fontWeight: FontWeight.w600),
        ),
      ),
      snackBarTheme: const SnackBarThemeData(behavior: SnackBarBehavior.floating),
    );

    // ====== Equidistant columns ======
    const rowH = 56.0;
    const gap = 12.0;
    // We’ll use equal columns + action
    const int f = 10;

    Widget rowShell({required Widget child, bool header = false, Color? color}) =>
        Container(
          height: rowH,
          decoration: BoxDecoration(
              color: color ?? Colors.white,
              border: Border(bottom: BorderSide(color: _rowLine, width: header ? 1 : .8))),
          padding: const EdgeInsets.symmetric(horizontal: 16),
          alignment: Alignment.centerLeft,
          child: child,
        );

    Widget h(String t) => Text(
      t,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: const TextStyle(
          fontWeight: FontWeight.w700,
          fontSize: 13,
          letterSpacing: .2,
          color: _text),
    );
    Widget c(String t, {FontWeight w = FontWeight.w500}) => Text(
      t,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(fontWeight: w, fontSize: 13, color: _text),
    );

    final visible = _filtered.take(math.min(_visible, _filtered.length)).toList();

    return Theme(
      data: themed,
      child: Scaffold(
        backgroundColor: Colors.white,
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                const Text('Candidate List',
                style: TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.w800,
                    color: _text)),
            const SizedBox(height: 12),

            // Toolbar
            _FlatCard(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              child: Row(
                children: [
                  Expanded(
                    child: SizedBox(
                      height: 44,
                      child: TextField(
                        onChanged: (v) {
                          _debounce?.cancel();
                          _debounce = Timer(const Duration(milliseconds: 250), () {
                            setState(() {
                              _query = v;
                              _visible = math.min(_chunk, _filtered.length);
                              _saveMem();
                            });
                          });
                        },
                        decoration: const InputDecoration(
                          hintText: 'Search...',
                          prefixIcon: Icon(Icons.search, size: 18),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),

                  // Status filter
                  SizedBox(
                    height: 44,
                    child: DropdownButtonHideUnderline(
                      child: DropdownButton<String>(
                        value: _statusFilter,
                        isDense: true,
                        items: _statusOptions
                            .map((s) => DropdownMenuItem(
                          value: s,
                          child: Text(s[0].toUpperCase() + s.substring(1)),
                        ))
                            .toList(),
                        onChanged: (v) {
                          if (v == null) return;
                          setState(() {
                            _statusFilter = v;
                            _visible = math.min(_chunk, _filtered.length);
                            _saveMem();
                          });
                        },
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),

                  // Copy selected
                  OutlinedButton.icon(
                    onPressed: _hasSelection ? _copySelectedToClipboard : null,
                    icon: const Icon(Icons.copy, size: 18),
                    label: const Text('Copy'),
                  ),
                  const SizedBox(width: 8),

                  // Export selected
                  ElevatedButton.icon(
                    onPressed: _hasSelection ? _exportSelectedToExcel : null,
                    icon: const Icon(Icons.download_outlined, size: 18),
                    label: const Text('Export'),
                  ),
                ],
              ),
            ),

            const SizedBox(height: 12),

            Expanded(
              child: (_access == _AccessMode.loading && _items.isEmpty)
                  ? const Center(child: CircularProgressIndicator())
                  : (_access == _AccessMode.na)
                  ? Center(
                child: _FlatCard(
                  padding: const EdgeInsets.symmetric(
                      horizontal: 18, vertical: 14),
                  child: const Text('No access',
                      style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                          color: _text)),
                ),
              )
                  : (_error.isNotEmpty)
                  ? Center(
                  child: Text(_error,
                      style: const TextStyle(color: Colors.red)))
                  : _FlatCard(
                padding: EdgeInsets.zero,
                child: Scrollbar(
                  controller: _v,
                  thumbVisibility: true,
                  child: NotificationListener<ScrollNotification>(
                    onNotification: (n) {
                      if (n is ScrollUpdateNotification ||
                          n is OverscrollNotification) {
                        _maybeLoadMore(n.metrics);
                      }
                      return false;
                    },
                    child: ListView.builder(
                      key: const PageStorageKey('candidate_list'),
                      controller: _v,
                      itemCount: visible.length + 1,
                      itemBuilder: (context, index) {
                        if (index == 0) {
                          return rowShell(
                            header: true,
                            child: Row(
                              children: [
                                // select all
                                SizedBox(
                                  width: 36,
                                  child: Checkbox(
                                    value: visible.isNotEmpty &&
                                        visible.every((e) =>
                                            _selectedIds.contains(e.id)),
                                    onChanged: (v) {
                                      setState(() {
                                        if (v == true) {
                                          for (final r in visible) {
                                            _selectedIds.add(r.id);
                                          }
                                        } else {
                                          for (final r in visible) {
                                            _selectedIds.remove(r.id);
                                          }
                                        }
                                      });
                                    },
                                  ),
                                ),

                                Expanded(flex: f, child: Padding(padding: const EdgeInsets.only(right: gap), child: h('NAME'))),
                                Expanded(flex: f, child: Padding(padding: const EdgeInsets.only(right: gap), child: h('POSITION'))),
                                Expanded(flex: f, child: Padding(padding: const EdgeInsets.only(right: gap), child: h('RELEVANT EXPERIENCE'))),
                                Expanded(flex: f, child: Padding(padding: const EdgeInsets.only(right: gap), child: h('TOTAL EXPERIENCE'))),
                                Expanded(flex: f, child: Padding(padding: const EdgeInsets.only(right: gap), child: h('CURRENT CTC'))),
                                Expanded(flex: f, child: Padding(padding: const EdgeInsets.only(right: gap), child: h('MIN EXPECTED CTC'))),
                                Expanded(flex: f, child: Padding(padding: const EdgeInsets.only(right: gap), child: h('EMAIL ID'))),
                                Expanded(flex: f, child: Padding(padding: const EdgeInsets.only(right: gap), child: h('MOBILE'))),
                                Expanded(flex: f, child: Padding(padding: const EdgeInsets.only(right: gap), child: h('WHATSAPP'))),
                                Expanded(flex: f, child: Padding(padding: const EdgeInsets.only(right: gap), child: h('LOCATION'))),
                                Expanded(flex: f, child: Padding(padding: const EdgeInsets.only(right: gap), child: h('DATE'))),
                                Expanded(flex: f, child: Padding(padding: const EdgeInsets.only(right: gap), child: h('STATUS'))),
                                Expanded(flex: f, child: Padding(padding: const EdgeInsets.only(right: gap), child: h('REMARK'))),

                                // Action header with fixed width to avoid overflow
                                SizedBox(
                                  width: _actionsW,
                                  child: const Align(
                                    alignment: Alignment.centerLeft,
                                    child: Text(
                                      'ACTION',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontWeight: FontWeight.w700,
                                        fontSize: 13,
                                        color: _text,
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          );
                        }

                        final i = index - 1;
                        if (i >= visible.length) {
                          return const SizedBox.shrink();
                        }
                        final it = visible[i];

                        String dateStr = '';
                        if (it.date != null) {
                          dateStr =
                          '${it.date!.month}/${it.date!.day}/${it.date!.year}';
                        }

                        return rowShell(
                          child: Row(
                            children: [
                              // row checkbox
                              SizedBox(
                                width: 36,
                                child: Checkbox(
                                  value: _selectedIds.contains(it.id),
                                  onChanged: (v) {
                                    setState(() {
                                      if (v == true) {
                                        _selectedIds.add(it.id);
                                      } else {
                                        _selectedIds.remove(it.id);
                                      }
                                    });
                                  },
                                ),
                              ),

                              Expanded(flex: f, child: Padding(padding: const EdgeInsets.only(right: gap), child: c(it.name, w: FontWeight.w600))),
                              Expanded(flex: f, child: Padding(padding: const EdgeInsets.only(right: gap), child: c(it.position.isNotEmpty ? it.position.first : it.jobTitle))),
                              Expanded(flex: f, child: Padding(padding: const EdgeInsets.only(right: gap), child: c(it.relevantExperience))),
                              Expanded(flex: f, child: Padding(padding: const EdgeInsets.only(right: gap), child: c(it.totalExperience))),
                              Expanded(flex: f, child: Padding(padding: const EdgeInsets.only(right: gap), child: c(it.currentCTC))),
                              Expanded(flex: f, child: Padding(padding: const EdgeInsets.only(right: gap), child: c(it.minExpectedCTC))),
                              Expanded(flex: f, child: Padding(padding: const EdgeInsets.only(right: gap), child: c(it.email))),
                              Expanded(flex: f, child: Padding(padding: const EdgeInsets.only(right: gap), child: c(it.mobile))),
                              Expanded(flex: f, child: Padding(padding: const EdgeInsets.only(right: gap), child: c(it.whatsapp))),
                              Expanded(flex: f, child: Padding(padding: const EdgeInsets.only(right: gap), child: c(it.location))),
                              Expanded(flex: f, child: Padding(padding: const EdgeInsets.only(right: gap), child: c(dateStr))),
                              Expanded(flex: f, child: Padding(padding: const EdgeInsets.only(right: gap), child: c(it.status))),
                              Expanded(flex: f, child: Padding(padding: const EdgeInsets.only(right: gap), child: c(it.remark))),

                              // actions (fixed width)
                              SizedBox(
                                width: _actionsW,
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    IconButton(
                                      tooltip: 'Download CV',
                                      onPressed: () => _onDownload(it),
                                      icon: const Icon(Icons.file_download_outlined, size: 18),
                                      padding: EdgeInsets.zero,
                                      constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                                      visualDensity: VisualDensity.compact,
                                    ),
                                    IconButton(
                                      tooltip: 'View',
                                      onPressed: () => _onView(it),
                                      icon: const Icon(Icons.visibility_outlined, size: 18),
                                      padding: EdgeInsets.zero,
                                      constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                                      visualDensity: VisualDensity.compact,
                                    ),
                                    if (_canEdit)
                                      PopupMenuButton<String>(
                                        tooltip: 'Change Status',
                                        icon: const Icon(Icons.more_vert, size: 18),
                                        itemBuilder: (_) => const [
                                          PopupMenuItem(value: 'applied', child: Text('Applied')),
                                          PopupMenuItem(value: 'selected', child: Text('Selected')),
                                          PopupMenuItem(value: 'on hold', child: Text('On Hold')),
                                          PopupMenuItem(value: 'rejected', child: Text('Rejected')),
                                          PopupMenuItem(value: 'pending', child: Text('Pending')),
                                        ],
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
              ),
            )],
            ),
          ),
        ),
      ),
    );
  }
}

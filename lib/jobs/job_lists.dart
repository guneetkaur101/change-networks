// lib/jobs/job_lists.dart
import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../providers/auth_provider.dart';
import 'job_api.dart'; // keep as your project uses
import 'job_dialog.dart';

// ====================== UI TOKENS ======================
const _primary  = Color(0xFF0B63F6);
const _text     = Color(0xFF0F172A);
const _muted    = Color(0xFF6B7280);
const _border   = Color(0xFFE6EAF5);
const _rowLine  = Color(0xFFE5E7EB);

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
        boxShadow: const [BoxShadow(color: Color(0x0F000000), blurRadius: 10, offset: Offset(0, 6))],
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
  if (v == 'V')  return _AccessMode.view;
  return _AccessMode.na;
}
const _accessKey = 'job';

// ===================== MEMORY CACHE ======================
class _Mem {
  static List<Map<String, dynamic>>? raw;
  static String jsonSig = '';
  static int visible = 60;
  static double scroll = 0.0;
  static String query = '';
  static _AccessMode? access;
  static String? accessCookie;
}

class JobListsPage extends StatefulWidget {
  const JobListsPage({super.key});
  @override
  State<JobListsPage> createState() => _JobListsPageState();
}

class _JobListsPageState extends State<JobListsPage> with AutomaticKeepAliveClientMixin {
  JobsApiService? _api;

  List<JobListRow> _items = <JobListRow>[];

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
  static const _every = Duration(seconds: 10);
  bool _tickBusy = false;

  // disk
  static const _prefsKeyJson = 'jobs:list:json';
  static const _prefsKeyAt   = 'jobs:list:at';

  // signature
  String _lastSig = _Mem.jsonSig;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    if (_Mem.raw != null) {
      _applyRaw(_Mem.raw!, resetWindow: false);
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
      _api = JobsApiService(cookie: cookie!);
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
        baseUrl: kJobBaseUrl,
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
        setState(() { _items = []; _loading = false; });
        _startPolling();
        return;
      }

      await _load(resetWindow: _Mem.raw == null);
      _startPolling();
    } catch (_) {
      _access = _AccessMode.view;
      _Mem.accessCookie = cookie;
      _Mem.access = _access;
      await _load(resetWindow: false);
      _startPolling();
    }
    if (mounted) setState(() {});
  }

  Future<void> _checkAccessChange(String cookie) async {
    try {
      final dio = Dio(BaseOptions(
        baseUrl: kJobBaseUrl,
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
          await _load(resetWindow: true);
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
        final safe = raw.whereType<Map>().map<Map<String, dynamic>>((m) => m.cast<String, dynamic>()).toList();
        _applyRaw(safe, resetWindow: false);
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
      final list = await _api!.listJobs();
      final raw = list.map((e) => e.raw).toList();
      final sig = jsonEncode(raw);
      if (sig != _lastSig) _applyRaw(raw, resetWindow: false);
    } catch (_) {/* ignore */}
  }

  Future<void> _load({required bool resetWindow}) async {
    if (_api == null) return;
    try {
      final list = await _api!.listJobs();
      _applyRaw(list.map((e) => e.raw).toList(), resetWindow: resetWindow);
    } catch (e) {
      setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _applyRaw(List<Map<String, dynamic>> raw, {required bool resetWindow}) {
    final sig = jsonEncode(raw);
    _lastSig = sig;

    final List<JobListRow> items = raw.map<JobListRow>(JobListRow.fromJson).toList();
    _items = items;

    final total = _items.length;
    _visible = resetWindow ? math.min(_chunk, total) : math.min(_visible, total);

    _saveMem(raw: raw, sig: sig);
    // ignore: discarded_futures
    _persistRaw(raw);

    if (mounted) setState(() {});
  }

  void _saveMem({List<Map<String, dynamic>>? raw, String? sig}) {
    if (raw != null) _Mem.raw = List<Map<String, dynamic>>.from(raw);
    if (sig != null) _Mem.jsonSig = sig;
    _Mem.visible = _visible;
    _Mem.scroll  = _v.hasClients ? _v.offset : _Mem.scroll;
    _Mem.query   = _query;
  }

  // ---------- Helpers ----------
  List<JobListRow> get _filtered {
    final q = _query.trim().toLowerCase();
    if (q.isEmpty) return _items;
    return _items.where((e) {
      final text = '${e.title} ${e.country} ${e.experience} ${e.publishStatus}'.toLowerCase();
      return text.contains(q);
    }).toList();
  }

  void _maybeLoadMore(ScrollMetrics m) {
    if (_loadingMore) return;
    final total = _filtered.length;
    if (_visible >= total) return;
    if (m.pixels >= m.maxScrollExtent - 200) {
      _loadingMore = true;
      setState(() {
        _visible = math.min(_visible + _chunk, total);
        _saveMem();
      });
      WidgetsBinding.instance.addPostFrameCallback((_) => _loadingMore = false);
    }
  }

  // ---------- Snackbars ----------
  String _prettyError(Object e) {
    // If JobsApiService already threw an Exception with server message, use it.
    if (e is DioException) {
      final r = e.response;
      if (r?.data is Map) {
        final m = r!.data as Map;
        final msg = m['message'] ?? m['error'] ?? m['detail'] ?? m['errors'];
        if (msg != null) return msg.toString();
      }
      if (r?.data is String && (r!.data as String).trim().isNotEmpty) {
        return (r.data as String).trim();
      }
      if (e.message != null && e.message!.trim().isNotEmpty) {
        return e.message!.trim();
      }
    }
    final s = e.toString();
    // Strip "Exception: " prefix if present
    return s.startsWith('Exception: ') ? s.substring(11) : s;
  }

  void _showSnack({
    required String message,
    required Color bg,
    required IconData icon,
  }) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        backgroundColor: bg,
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        content: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, color: Colors.white, size: 20),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                message,
                style: const TextStyle(color: Colors.white),
                softWrap: true,
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _toastOk(String msg) => _showSnack(message: msg, bg: _primary, icon: Icons.check_circle_rounded);
  void _toastErr(Object e) => _showSnack(message: _prettyError(e), bg: const Color(0xFFFF4A5B), icon: Icons.error_outline);

  bool get _canEdit => _access == _AccessMode.edit;

  // ---------- Actions ----------
  Future<void> _onAdd() async {
    if (!_canEdit || _api == null) return;
    try {
      final body = await showJobDialog(context, jobId: null, canEdit: true, loader: (id) => _api!.getJobById(id));
      if (body == null) return;

      await _api!.addJob(body); // success throws on failure
      await _load(resetWindow: false);
      _toastOk('Job created'); // EXACT text as you requested
    } catch (e) {
      _toastErr(e);
    }
  }

  Future<void> _onEdit(JobListRow it) async {
    if (!_canEdit || _api == null) return;
    try {
      final form = await showJobDialog(context, jobId: it.id, canEdit: true, loader: (id) => _api!.getJobById(id));
      if (form == null) return;
      await _api!.updateJob(it.id, form);
      await _load(resetWindow: false);
      _toastOk('Job updated');
    } catch (e) {
      _toastErr(e);
    }
  }

  Future<void> _onDelete(JobListRow it) async {
    if (!_canEdit || _api == null) return;
    final ok = await _confirmDelete(context, it.title);
    if (ok != true) return;

    try {
      if (kDebugMode) debugPrint('Deleting job id=${it.id}');
      await _api!.deleteJob(it.id);   // sends {"id": "<_id>"} exactly
      await _load(resetWindow: false);
      _toastOk('Job deleted');
    } catch (e) {
      _toastErr(e);
    }
  }

  // ---------- Build ----------
  @override
  Widget build(BuildContext context) {
    super.build(context);

    final themed = Theme.of(context).copyWith(
      scaffoldBackgroundColor: Colors.white,
      dividerColor: Colors.transparent,
      inputDecorationTheme: InputDecorationTheme(
        isDense: true, filled: true, fillColor: Colors.white,
        hintStyle: TextStyle(color: _muted.withOpacity(.9)),
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
        prefixIconColor: _muted,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: _border)),
        enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: _border)),
        focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: _primary, width: 1.2)),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: _primary, foregroundColor: Colors.white, elevation: 0,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          textStyle: const TextStyle(fontWeight: FontWeight.w600),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          side: const BorderSide(color: _border),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          foregroundColor: _text,
          textStyle: const TextStyle(fontWeight: FontWeight.w600),
        ),
      ),
    );

    // ====== Equidistant columns ======
    const rowH = 56.0;
    const gap = 12.0;
    // Equal flex across: Job Type, Country, Experience, Status, Action
    const int f = 20;

    Widget hdr(String t) => Text(
      t,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13, letterSpacing: .2, color: _text),
    );

    Widget cell(String t, {FontWeight w = FontWeight.w500}) =>
        Text(t, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontWeight: w, fontSize: 13, color: _text));

    Widget rowShell({required Widget child, bool header = false, Color? color}) => Container(
      height: rowH,
      decoration: BoxDecoration(color: color ?? Colors.white, border: Border(bottom: BorderSide(color: _rowLine, width: header ? 1 : .8))),
      padding: const EdgeInsets.symmetric(horizontal: 16),
      alignment: Alignment.centerLeft,
      child: child,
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
                const Text('Job List', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: _text)),
                const SizedBox(height: 12),

                _FlatCard(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  child: Row(
                    children: [
                      if (_canEdit)
                        ElevatedButton.icon(
                          onPressed: _onAdd,
                          icon: const Icon(Icons.add, size: 18),
                          label: const Text('Add Job'),
                        ),
                      if (_canEdit) const SizedBox(width: 12),
                      Expanded(
                        child: SizedBox(
                          height: 44,
                          child: TextField(
                            onChanged: (v) => setState(() {
                              _query = v;
                              _visible = math.min(_chunk, _filtered.length);
                              _saveMem();
                            }),
                            decoration: const InputDecoration(
                              hintText: 'Search...',
                              prefixIcon: Icon(Icons.search, size: 18),
                            ),
                          ),
                        ),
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
                      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
                      child: const Text('No access', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: _text)),
                    ),
                  )
                      : (_error.isNotEmpty
                      ? Center(child: Text(_error, style: const TextStyle(color: Colors.red)))
                      : _FlatCard(
                    padding: EdgeInsets.zero,
                    child: Scrollbar(
                      controller: _v,
                      thumbVisibility: true,
                      child: NotificationListener<ScrollNotification>(
                        onNotification: (n) {
                          if (n is ScrollUpdateNotification || n is OverscrollNotification) _maybeLoadMore(n.metrics);
                          return false;
                        },
                        child: ListView.builder(
                          key: const PageStorageKey('jobs_list'),
                          controller: _v,
                          itemCount: visible.length + 1,
                          itemBuilder: (context, index) {
                            if (index == 0) {
                              return rowShell(
                                header: true,
                                child: Row(
                                  children: const [
                                    Expanded(flex: f, child: Padding(padding: EdgeInsets.only(right: gap), child: Text('JOB TYPE', overflow: TextOverflow.ellipsis, style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13, letterSpacing: .2, color: _text)))),
                                    Expanded(flex: f, child: Padding(padding: EdgeInsets.only(right: gap), child: Text('COUNTRY', overflow: TextOverflow.ellipsis, style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13, letterSpacing: .2, color: _text)))),
                                    Expanded(flex: f, child: Padding(padding: EdgeInsets.only(right: gap), child: Text('EXPERIENCE', overflow: TextOverflow.ellipsis, style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13, letterSpacing: .2, color: _text)))),
                                    Expanded(flex: f, child: Padding(padding: EdgeInsets.only(right: gap), child: Text('STATUS', overflow: TextOverflow.ellipsis, style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13, letterSpacing: .2, color: _text)))),
                                    Expanded(flex: f, child: Text('ACTION', overflow: TextOverflow.ellipsis, style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13, letterSpacing: .2, color: _text))),
                                  ],
                                ),
                              );
                            }
                            final i = index - 1;
                            if (i >= visible.length) return const SizedBox.shrink();

                            final it = visible[i];
                            return rowShell(
                              child: Row(
                                children: [
                                  Expanded(flex: f, child: Padding(padding: const EdgeInsets.only(right: gap), child: Text(it.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13, color: _text)))),
                                  Expanded(flex: f, child: Padding(padding: const EdgeInsets.only(right: gap), child: Text(it.country, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13, color: _text)))),
                                  Expanded(flex: f, child: Padding(padding: const EdgeInsets.only(right: gap), child: Text(it.experience, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13, color: _text)))),
                                  Expanded(flex: f, child: Padding(padding: const EdgeInsets.only(right: gap), child: Text(it.publishStatus, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13, color: _text)))),
                                  Expanded(
                                    flex: f,
                                    child: Row(
                                      children: [
                                        IconButton(
                                          tooltip: 'Edit',
                                          onPressed: _canEdit ? () => _onEdit(it) : null,
                                          icon: const Icon(Icons.edit_outlined, size: 18),
                                        ),
                                        IconButton(
                                          tooltip: 'Delete',
                                          onPressed: _canEdit ? () => _onDelete(it) : null,
                                          icon: const Icon(Icons.delete_outline, size: 18),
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

// ======= Confirm dialog =======
Future<bool?> _confirmDelete(BuildContext context, String title) {
  return showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      title: const Text('Delete job'),
      content: Text('Are you sure want to delete $title Job ?'),
      actionsPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      actions: [
        OutlinedButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Yes, delete it!')),
      ],
    ),
  );
}

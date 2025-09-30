// lib/teams/users_page.dart
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart'; // Clipboard
import 'package:shared_preferences/shared_preferences.dart';

// === Export deps (stable) ===
import 'package:syncfusion_flutter_xlsio/xlsio.dart' as xlsio;
import 'package:file_saver/file_saver.dart';

// Your API + Auth
import 'package:change_user/teams/teams_api.dart';
import 'package:provider/provider.dart';
import 'package:change_user/providers/auth_provider.dart';

import 'add_users_dialog.dart';
import 'edit_user_dialog.dart';
import 'limits_dialog.dart';
import 'update_all_limits_dialog.dart';

enum _ExportAction { copy, excel }

// ====================== UI TOKENS (match CRM / Weight List) ======================
const _primary  = Color(0xFF0B63F6);
const _text     = Color(0xFF0F172A);
const _muted    = Color(0xFF6B7280);
const _border   = Color(0xFFE6EAF5);
const _rowLine  = Color(0xFFE5E7EB);

// Pills
const _pillGreenBg     = Color(0xFFE8F5E9);
const _pillGreenBorder = Color(0xFF81C784);
const _pillGreenText   = Color(0xFF2E7D32);

const _pillRedBg       = Color(0xFFFDEAEA);
const _pillRedBorder   = Color(0xFFE57373);
const _pillRedText     = Color(0xFFB71C1C);

// ===== Access =====
enum _TeamsAccess { loading, na, view, edit }

_TeamsAccess _mapAccessRaw(String? raw) {
  final s = (raw ?? '').toUpperCase();
  if (s.contains('ACCESS=NA')) return _TeamsAccess.na;
  if (s.contains('ACCESS=EV')) return _TeamsAccess.edit; // Edit/View
  if (s.contains('ACCESS=V'))  return _TeamsAccess.view;
  return _TeamsAccess.view;
}

const _prefsKeyAccessTeams = 'teams:access_last';

// Flat card container used across pages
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

/// Minimal DTO for instant display from disk cache
class _DisplayUser {
  final String id;
  final String fullName;
  final String email;
  final String dept;
  final String designation;
  final String status; // 'active' | 'inactive' | 'inActive'

  const _DisplayUser({
    required this.id,
    required this.fullName,
    required this.email,
    required this.dept,
    required this.designation,
    required this.status,
  });

  factory _DisplayUser.fromUser(User u) => _DisplayUser(
    id: u.id,
    fullName: u.fullName,
    email: u.email,
    dept: u.dept,
    designation: u.designation,
    status: u.status,
  );

  factory _DisplayUser.fromMap(Map<String, dynamic> m) => _DisplayUser(
    id: (m['id'] ?? '').toString(),
    fullName: (m['fullName'] ?? '').toString(),
    email: (m['email'] ?? '').toString(),
    dept: (m['dept'] ?? '').toString(),
    designation: (m['designation'] ?? '').toString(),
    status: (m['status'] ?? '').toString(),
  );

  Map<String, dynamic> toMap() => {
    'id': id,
    'fullName': fullName,
    'email': email,
    'dept': dept,
    'designation': designation,
    'status': status,
  };

  _DisplayUser copyWith({String? status}) => _DisplayUser(
    id: id,
    fullName: fullName,
    email: email,
    dept: dept,
    designation: designation,
    status: status ?? this.status,
  );
}

class UsersPage extends StatefulWidget {
  const UsersPage({super.key});
  @override
  State<UsersPage> createState() => _UsersPageState();
}

class _UsersPageState extends State<UsersPage>
    with AutomaticKeepAliveClientMixin, WidgetsBindingObserver {
  // ========= In-memory page cache across tab switches =========
  static List<_DisplayUser>? _cacheDisplay;
  static List<Department>? _cacheDepts;
  static Map<String, String> _cacheOptimisticStatus = {}; // userId -> status
  static DateTime? _cacheAt;
  static double _savedScrollOffset = 0.0;

  // ========= Disk persistence keys =========
  static const _kUsersKey = 'teams_users_v1';
  static const _kDeptsKey = 'teams_depts_v1';
  static const _kOptKey   = 'teams_optstat_v1';
  static const _kAtKey    = 'teams_cache_at_v1';

  // ========= Live API state =========
  final _api = UsersApi.I;

  // Real objects for actions (when available)
  final Map<String, User> _userById = {};

  // Display lists (independent of live objects)
  List<_DisplayUser> _displayRaw = const []; // server order (or disk)
  List<_DisplayUser> _display = const [];    // filtered

  // Departments
  List<Department> _departments = const [];

  // Filters
  String? _deptIdFilter;
  String? _designationFilter;
  String? _statusFilter;

  final _searchCtrl = TextEditingController();
  Timer? _searchDebounce;

  // vertical scroll (restore position)
  late final ScrollController _scrollCtrl =
  ScrollController(initialScrollOffset: _savedScrollOffset);

  // Periodic revalidate (SWR)
  Timer? _revalidateTimer;

  // Access
  _TeamsAccess _access = _TeamsAccess.loading;
  Timer? _accessPollTimer;
  String? _cookieSeen; // to update API cookie when login changes

  // Busy / bootstrap
  bool _booting = true;
  String? _bootError;
  bool _loading = false;
  String? _loadError;

  // Per-row busy flags for status updates
  final Set<String> _statusBusy = {};

  // Optimistic overrides (also mirrored to cache/disk)
  final Map<String, String> _optimisticStatus = {};

  // KeepAlive
  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);

    // Load last-known access from prefs (instant)
    _restoreAccessFromPrefs();

    // 1) Hydrate instantly from memory cache
    _hydrateFromMemoryCache();

    // 2) If memory empty, try DISK (cold starts)
    if (_displayRaw.isEmpty) {
      unawaited(_restoreFromDisk());
    }

    // 3) Continue boot (initial server load)
    _bootstrap();

    // 4) Background revalidate periodically
    _revalidateTimer = Timer.periodic(const Duration(seconds: 20), (_) => _syncNow());
  }

  Future<void> _restoreAccessFromPrefs() async {
    final sp = await SharedPreferences.getInstance();
    final raw = sp.getString(_prefsKeyAccessTeams);
    if (raw != null && _access == _TeamsAccess.loading) {
      setState(() => _access = _mapAccessRaw(raw));
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _revalidateTimer?.cancel();
    _searchDebounce?.cancel();
    _accessPollTimer?.cancel();

    _savedScrollOffset = _scrollCtrl.hasClients ? _scrollCtrl.offset : _savedScrollOffset;

    _scrollCtrl.dispose();
    _searchCtrl.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _syncNow();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();

    // Listen to AuthProvider for cookie + me changes
    final auth = context.watch<AuthProvider>();
    final cookie = auth.cookie;
    final loggedIn = auth.isLoggedIn && cookie != null && cookie.isNotEmpty;

    if (!loggedIn) {
      _cookieSeen = null;
      _api.updateCookie(null);
      setState(() => _access = _TeamsAccess.loading);
      return;
    }

    if (cookie != _cookieSeen) {
      _cookieSeen = cookie;
      _api.updateCookie(cookie);
      // On login switch, refresh users/departments and access quickly
      unawaited(_syncNow());
      unawaited(_applyAccessFromAuth(auth));
      _startAccessPoll();
    } else {
      // Even if cookie unchanged, me may have updated with new access
      unawaited(_applyAccessFromAuth(auth));
      _startAccessPoll();
    }
  }

  Future<void> _applyAccessFromAuth(AuthProvider auth) async {
    try {
      final me = (auth as dynamic).me;
      String? raw;
      if (me != null && me is Map && me['access'] is Map) {
        final acc = (me['access'] as Map);
        raw = (acc['teams'] ?? acc['Teams'] ?? '').toString();
      }
      if (raw == null || raw.isEmpty) {
        // If provider hasn't filled it yet, fall back to API probe
        raw = await _api.getAccessTeamsRaw();
      }
      if (raw != null && raw.isNotEmpty) _applyAccessRaw(raw, persist: true);
    } catch (_) {/* ignore */}
  }

  void _startAccessPoll() {
    _accessPollTimer?.cancel();
    _accessPollTimer =
        Timer.periodic(const Duration(seconds: 5), (_) async {
          try {
            final raw = await _api.getAccessTeamsRaw();
            if (raw != null && raw.isNotEmpty) _applyAccessRaw(raw, persist: true);
          } catch (_) {/* ignore */}
        });
  }

  void _applyAccessRaw(String raw, {bool persist = false}) async {
    final next = _mapAccessRaw(raw);
    if (next == _access) return;
    setState(() => _access = next);
    if (persist) {
      final sp = await SharedPreferences.getInstance();
      await sp.setString(_prefsKeyAccessTeams, raw);
    }
  }

  // ---------- helpers ----------
  String _normStatus(String s) {
    final v = s.trim().toLowerCase();
    if (v == 'inactive' || v == 'in active' || v == 'in_active' || v == 'inactive ') return 'inactive';
    if (v == 'inactive' || v == 'inactive\n' || v == 'inactive ') return 'inactive';
    if (v == 'inactive' || v == 'inActive') return 'inactive';
    if (v == 'inActive') return 'inactive';
    return v == 'active' ? 'active' : (v == 'inactive' ? 'inactive' : s);
  }

  void _ok(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(msg), backgroundColor: _primary, behavior: SnackBarBehavior.floating),
    );
  }

  void _err(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(msg), backgroundColor: const Color(0xFFFF4A5B), behavior: SnackBarBehavior.floating),
    );
  }

  // ---------- Memory cache ----------
  void _hydrateFromMemoryCache() {
    if (_cacheDisplay != null) {
      _displayRaw = _cacheDisplay!;
      _optimisticStatus
        ..clear()
        ..addAll(_cacheOptimisticStatus);
      _applyFilters();
      _booting = false;
      _loading = false;
      setState(() {});
    }
    if (_cacheDepts != null) {
      _departments = _cacheDepts!;
      setState(() {});
    }
  }

  void _storeMemoryCache() {
    _cacheDisplay = _displayRaw;
    _cacheDepts = _departments;
    _cacheOptimisticStatus = Map<String, String>.from(_optimisticStatus);
    _cacheAt = DateTime.now();
  }

  bool get _memoryFresh {
    if (_cacheAt == null) return false;
    return DateTime.now().difference(_cacheAt!) < const Duration(minutes: 2);
  }

  // ---------- Disk cache ----------
  Future<void> _restoreFromDisk() async {
    final sp = await SharedPreferences.getInstance();
    final uStr = sp.getString(_kUsersKey);
    final dStr = sp.getString(_kDeptsKey);
    final oStr = sp.getString(_kOptKey);

    try {
      if (uStr != null) {
        final raw = jsonDecode(uStr) as List<dynamic>;
        _displayRaw = raw.map((e) => _DisplayUser.fromMap((e as Map).cast<String, dynamic>())).toList();
      }
      if (oStr != null) {
        final raw = (jsonDecode(oStr) as Map).cast<String, dynamic>();
        _optimisticStatus
          ..clear()
          ..addAll(raw.map((k, v) => MapEntry(k, v.toString())));
      }
      if (dStr != null) {
        final raw = jsonDecode(dStr) as List<dynamic>;
        _departments = raw
            .map((e) => Department(
          id: (e as Map)['id']?.toString() ?? '',
          name: e['name']?.toString() ?? '',
        ))
            .toList();
      }

      if (_displayRaw.isNotEmpty) {
        _applyFilters();
        _booting = false;
        _loading = false;
        if (mounted) setState(() {});
      }
    } catch (_) {
      // ignore corrupt cache
    }
  }

  Future<void> _persistToDisk() async {
    final sp = await SharedPreferences.getInstance();
    try {
      final usersJson = jsonEncode(_displayRaw.map((e) => e.toMap()).toList());
      final deptsJson = jsonEncode(_departments.map((e) => {'id': e.id, 'name': e.name}).toList());
      final optsJson  = jsonEncode(_optimisticStatus);

      await sp.setString(_kUsersKey, usersJson);
      await sp.setString(_kDeptsKey, deptsJson);
      await sp.setString(_kOptKey, optsJson);
      await sp.setInt(_kAtKey, DateTime.now().millisecondsSinceEpoch);
    } catch (_) {
      // ignore disk errors
    }
  }

  // ---------- Bootstrap / SWR ----------
  Future<void> _bootstrap() async {
    // If we already have fresh memory cache, show immediately and refresh in background
    if (_cacheDisplay != null && _memoryFresh) {
      _booting = false;
      _loading = false;
      if (mounted) setState(() {});
      unawaited(_syncNow());
      return;
    }

    setState(() { _booting = true; _bootError = null; });
    try {
      await Future.wait([_loadDepartments(), _refreshUsers()]);
      _storeMemoryCache();
      unawaited(_persistToDisk());
    } catch (_) {
      setState(() => _bootError = 'Failed to load users.');
    } finally {
      if (mounted) setState(() => _booting = false);
    }
  }

  Future<void> _syncNow() async {
    // Users
    try {
      final list = await _api.getAllUsers();
      _userById
        ..clear()
        ..addEntries(list.map((u) => MapEntry(u.id, u)));

      final freshDisplay = list.map(_DisplayUser.fromUser).toList();

      // Apply current optimistic overrides
      final withOpt = freshDisplay
          .map((u) => _optimisticStatus.containsKey(u.id)
          ? u.copyWith(status: _optimisticStatus[u.id]!)
          : u)
          .toList();

      final changed = _differentUsers(_displayRaw, withOpt);
      if (changed) {
        _displayRaw = withOpt;
        _applyFilters();
        _storeMemoryCache();
        unawaited(_persistToDisk());
        if (mounted) setState(() {});
      }
    } catch (_) {
      // ignore background failure
    }

    // Departments
    try {
      if (_departments.isEmpty) {
        final d = await _api.getDepartments();
        _departments = d;
        _storeMemoryCache();
        unawaited(_persistToDisk());
        if (mounted) setState(() {});
      }
    } catch (_) {/* ignore */}
  }

  bool _differentUsers(List<_DisplayUser> a, List<_DisplayUser> b) {
    if (a.length != b.length) return true;
    for (var i = 0; i < a.length; i++) {
      if (a[i].id != b[i].id) return true;
      if (a[i].status != b[i].status ||
          a[i].fullName != b[i].fullName ||
          a[i].email != b[i].email ||
          a[i].dept != b[i].dept ||
          a[i].designation != b[i].designation) return true;
    }
    return false;
  }

  Future<void> _loadDepartments() async {
    try {
      final depts = await _api.getDepartments();
      if (!mounted) return;
      setState(() => _departments = depts);
    } catch (_) {
      _err('Failed to load departments');
    }
  }

  Future<void> _refreshUsers({bool silent = false}) async {
    if (!silent) setState(() { _loading = true; _loadError = null; });
    try {
      final list = await _api.getAllUsers();
      _userById
        ..clear()
        ..addEntries(list.map((u) => MapEntry(u.id, u)));

      _displayRaw = list.map(_DisplayUser.fromUser).toList();

      // apply optimistic on top
      _displayRaw = _displayRaw
          .map((u) => _optimisticStatus.containsKey(u.id)
          ? u.copyWith(status: _optimisticStatus[u.id]!)
          : u)
          .toList();

      _applyFilters();
      _storeMemoryCache();
      unawaited(_persistToDisk());
    } catch (_) {
      if (!silent) setState(() => _loadError = 'Failed to load users');
    } finally {
      if (mounted && !silent) setState(() => _loading = false);
    }
  }

  // ---------- filtering/search ----------
  void _applyFilters() {
    final q = _searchCtrl.text.trim().toLowerCase();
    List<_DisplayUser> v = _displayRaw;

    if (q.isNotEmpty) {
      v = v.where((u) =>
      u.fullName.toLowerCase().contains(q) ||
          u.email.toLowerCase().contains(q) ||
          u.designation.toLowerCase().contains(q)).toList();
    }

    if (_deptIdFilter != null && _deptIdFilter!.isNotEmpty) {
      final deptName = _departments.firstWhere(
            (d) => d.id == _deptIdFilter, orElse: () => Department(id: '', name: ''),
      ).name;
      v = v.where((u) => u.dept == deptName).toList();
    }

    if (_designationFilter != null && _designationFilter!.isNotEmpty) {
      v = v.where((u) => u.designation == _designationFilter).toList();
    }

    if (_statusFilter != null && _statusFilter!.isNotEmpty) {
      final tgt = _statusFilter!.toLowerCase();
      v = v.where((u) => _normStatus(u.status) == tgt).toList();
    }

    setState(() => _display = v);
  }

  List<String> _designations() {
    final set = <String>{};
    for (final u in _displayRaw) {
      final d = u.designation.trim();
      if (d.isNotEmpty) set.add(d);
    }
    final list = set.toList()..sort();
    return list;
  }

  // ---------- actions ----------
  Future<void> _toggleStatus(_DisplayUser du, bool active) async {
    final id = du.id;
    if (_statusBusy.contains(id)) return;

    final real = _userById[id];
    if (real == null) {
      _err('Still syncing data. Please try in a moment.');
      return;
    }

    // optimistic + show pill spinner
    setState(() {
      _statusBusy.add(id);
      _optimisticStatus[id] = active ? 'active' : 'inactive';
      _displayRaw = _displayRaw
          .map((u) => u.id == id ? u.copyWith(status: _optimisticStatus[id]) : u)
          .toList();
      _applyFilters();
      _storeMemoryCache();
    });
    unawaited(_persistToDisk());

    try {
      await _api.updateUserStatus(id: id, active: active);
      _ok('Status updated');
      unawaited(_syncNow()); // reconcile
    } catch (_) {
      // revert
      setState(() {
        _optimisticStatus.remove(id);
        _displayRaw = _displayRaw
            .map((u) => u.id == id ? u.copyWith(status: du.status) : u)
            .toList();
        _applyFilters();
        _storeMemoryCache();
      });
      unawaited(_persistToDisk());
      _err('Failed to update status');
    } finally {
      if (mounted) setState(() => _statusBusy.remove(id));
    }
  }

  Future<void> _delete(_DisplayUser du) async {
    final real = _userById[du.id];
    if (real == null) {
      _err('Still syncing data. Please try in a moment.');
      return;
    }

    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => Dialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
                decoration: const BoxDecoration(
                  color: Color(0xFFF3F6FC),
                  borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
                  border: Border(bottom: BorderSide(color: _border, width: .6)),
                ),
                child: const Row(
                  children: [
                    Text('Delete User', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16, color: _text)),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
                child: Text('Are you sure you want to delete ${du.fullName}?', style: const TextStyle(fontSize: 16)),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
                child: Row(
                  children: [
                    TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
                    const Spacer(),
                    FilledButton(
                      onPressed: () => Navigator.pop(c, true),
                      style: FilledButton.styleFrom(backgroundColor: const Color(0xFFFF4A5B)),
                      child: const Text('Delete'),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if (ok ?? false) {
      try {
        await _api.deleteUser(real.id);
        _ok('User deleted');

        _userById.remove(real.id);
        _optimisticStatus.remove(real.id);

        _displayRaw = _displayRaw.where((x) => x.id != real.id).toList();
        _applyFilters();
        _storeMemoryCache();
        unawaited(_persistToDisk());

        unawaited(_syncNow());
      } catch (_) {
        _err('Failed to delete user');
      }
    }
  }

  Future<void> _openLimits(_DisplayUser du) async {
    final real = _userById[du.id];
    if (real == null) {
      _err('Still syncing data. Please try in a moment.');
      return;
    }
    final changed = await showDialog<bool>(
      context: context,
      builder: (_) => LimitsDialog(user: real),
    );
    if (changed ?? false) { _ok('Limits updated'); unawaited(_syncNow()); }
  }

  Future<void> _openEdit(_DisplayUser du) async {
    final real = _userById[du.id];
    if (real == null) {
      _err('Still syncing data. Please try in a moment.');
      return;
    }
    final changed = await showDialog<bool>(
      context: context,
      builder: (_) => EditUserDialog(user: real),
    );
    if (changed ?? false) { _ok('User updated'); unawaited(_syncNow()); }
  }

  // ---------- Export helpers ----------
  Future<void> _exportAction(_ExportAction action) async {
    if (_display.isEmpty) {
      _err('Nothing to export.');
      return;
    }
    switch (action) {
      case _ExportAction.copy:
        await _copyTableToClipboard();
        break;
      case _ExportAction.excel:
        await _downloadExcel();
        break;
    }
  }

  Future<void> _copyTableToClipboard() async {
    final rows = <List<String>>[
      ['#', 'Name', 'Email', 'Department', 'Designation', 'Status'],
      for (var i = 0; i < _display.length; i++)
        [
          '${i + 1}',
          _display[i].fullName,
          _display[i].email,
          _display[i].dept,
          _display[i].designation,
          _display[i].status,
        ],
    ];

    final buf = StringBuffer();
    for (final r in rows) {
      buf.writeln(r.map((c) => c.replaceAll('\t', ' ').replaceAll('\n', ' ')).join('\t'));
    }
    await Clipboard.setData(ClipboardData(text: buf.toString()));
    _ok('Table copied to clipboard');
  }

  Future<void> _downloadExcel() async {
    try {
      final wb = xlsio.Workbook();
      final sheet = wb.worksheets[0];
      sheet.name = 'Users';

      const headers = ['#', 'Name', 'Email', 'Department', 'Designation', 'Status'];
      for (int col = 0; col < headers.length; col++) {
        sheet.getRangeByIndex(1, col + 1).setText(headers[col]);
      }

      for (var i = 0; i < _display.length; i++) {
        final u = _display[i];
        final r = i + 2;
        sheet.getRangeByIndex(r, 1).number = (i + 1).toDouble();
        sheet.getRangeByIndex(r, 2).setText(u.fullName);
        sheet.getRangeByIndex(r, 3).setText(u.email);
        sheet.getRangeByIndex(r, 4).setText(u.dept);
        sheet.getRangeByIndex(r, 5).setText(u.designation);
        sheet.getRangeByIndex(r, 6).setText(u.status);
      }

      for (int c = 1; c <= headers.length; c++) {
        sheet.autoFitColumn(c);
      }
      final bytes = Uint8List.fromList(wb.saveAsStream());
      wb.dispose();

      final suggested = 'users_${DateTime.now().toIso8601String().substring(0, 10)}.xlsx';

      await FileSaver.instance.saveFile(
        name: suggested, bytes: bytes, ext: 'xlsx', mimeType: MimeType.microsoftExcel,
      );
      _ok('Excel downloaded');
    } catch (e, st) {
      debugPrint('Excel export failed: $e\n$st');
      _err('Failed to export Excel');
    }
  }

  // ====================== THEME (match CRM / Weight List) ======================
  ThemeData _theme(BuildContext context) {
    return Theme.of(context).copyWith(
      scaffoldBackgroundColor: Colors.white,
      dividerColor: Colors.transparent,
      inputDecorationTheme: InputDecorationTheme(
        isDense: true,
        filled: true,
        fillColor: Colors.white,
        hintStyle: TextStyle(color: _muted.withOpacity(.9)),
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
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
      snackBarTheme: const SnackBarThemeData(behavior: SnackBarBehavior.floating),
    );
  }

  // ====================== UI ======================
  @override
  Widget build(BuildContext context) {
    super.build(context); // for AutomaticKeepAliveClientMixin
    final themed = _theme(context);

    // Access-gated views
    if (_access == _TeamsAccess.loading) {
      return Theme(
        data: themed,
        child: const Scaffold(
          backgroundColor: Colors.white,
          body: SafeArea(child: Center(child: CircularProgressIndicator())),
        ),
      );
    }
    if (_access == _TeamsAccess.na) {
      return Theme(
        data: themed,
        child: Scaffold(
          backgroundColor: Colors.white,
          body: const SafeArea(
            child: Center(
              child: _FlatCard(
                child: Padding(
                  padding: EdgeInsets.all(14),
                  child: Text('No access',
                      style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: _text)),
                ),
              ),
            ),
          ),
        ),
      );
    }

    final canEdit = _access == _TeamsAccess.edit;

    Widget body;
    if (_booting) {
      body = const Center(child: CircularProgressIndicator());
    } else if (_bootError != null) {
      body = Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(_bootError!, style: const TextStyle(color: Colors.red)),
          const SizedBox(height: 8),
          FilledButton.icon(
            onPressed: _bootstrap,
            icon: const Icon(Icons.refresh_rounded),
            label: const Text('Retry'),
          ),
        ]),
      );
    } else if (_loading && _displayRaw.isEmpty) {
      // Only show spinner if we don't have any cached data to show
      body = const Center(child: CircularProgressIndicator());
    } else if (_loadError != null && _displayRaw.isEmpty) {
      body = Center(child: Text(_loadError!));
    } else {
      body = Column(
        children: [
          // Title
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 12, 16, 0),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text('Users', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: _text)),
            ),
          ),

          // Toolbar (flat card)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
            child: _FlatCard(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    if (canEdit)
                      ElevatedButton.icon(
                        onPressed: () async {
                          final changed = await showDialog<bool>(
                            context: context,
                            builder: (_) => AddUserDialog(departments: _departments),
                          );
                          if (changed ?? false) { _ok('User added'); unawaited(_syncNow()); }
                        },
                        icon: const Icon(Icons.person_add_rounded, size: 18),
                        label: const Text('Add User'),
                      ),
                    if (canEdit) const SizedBox(width: 8),
                    if (canEdit)
                      OutlinedButton.icon(
                        onPressed: () async {
                          final changed = await showDialog<bool>(
                            context: context,
                            builder: (_) => UpdateAllLimitsDialog(seedFrom: _userById.values.toList()),
                          );
                          if (changed ?? false) { _ok('All limits updated'); unawaited(_syncNow()); }
                        },
                        icon: const Icon(Icons.tune_rounded, size: 18),
                        label: const Text('Update All Limits'),
                      ),
                    if (canEdit) const SizedBox(width: 12),

                    ConstrainedBox(
                      constraints: const BoxConstraints(minWidth: 240, maxWidth: 520),
                      child: SizedBox(
                        width: 360,
                        child: SizedBox(
                          height: 44,
                          child: TextField(
                            controller: _searchCtrl,
                            onChanged: (_) {
                              _searchDebounce?.cancel();
                              _searchDebounce = Timer(const Duration(milliseconds: 160), _applyFilters);
                            },
                            decoration: const InputDecoration(
                              hintText: 'Search name, email, or designation…',
                              prefixIcon: Icon(Icons.search, size: 18),
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),

                    OutlinedButton.icon(
                      onPressed: _display.isNotEmpty ? () => _exportAction(_ExportAction.copy) : null,
                      icon: const Icon(Icons.copy_all_rounded, size: 18),
                      label: const Text('Copy'),
                    ),
                    const SizedBox(width: 8),
                    OutlinedButton.icon(
                      onPressed: _display.isNotEmpty ? () => _exportAction(_ExportAction.excel) : null,
                      icon: const Icon(Icons.file_download_outlined, size: 18),
                      label: const Text('Excel'),
                    ),
                    const SizedBox(width: 10),

                    SizedBox(
                      width: 200,
                      child: DropdownButtonFormField<String?>(
                        value: _deptIdFilter,
                        isExpanded: true,
                        items: [
                          const DropdownMenuItem<String?>(value: null, child: Text('All')),
                          for (final d in _departments)
                            DropdownMenuItem<String?>(value: d.id, child: Text(d.name)),
                        ],
                        onChanged: (v) { _deptIdFilter = v; _applyFilters(); },
                        decoration: const InputDecoration(labelText: 'Department'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    SizedBox(
                      width: 200,
                      child: DropdownButtonFormField<String?>(
                        value: _designationFilter,
                        isExpanded: true,
                        items: [
                          const DropdownMenuItem<String?>(value: null, child: Text('All')),
                          for (final d in _designations())
                            DropdownMenuItem<String?>(value: d, child: Text(d)),
                        ],
                        onChanged: (v) { _designationFilter = v; _applyFilters(); },
                        decoration: const InputDecoration(labelText: 'Designation'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    SizedBox(
                      width: 180,
                      child: DropdownButtonFormField<String?>(
                        value: _statusFilter,
                        isExpanded: true,
                        items: const [
                          DropdownMenuItem<String?>(value: null, child: Text('All')),
                          DropdownMenuItem<String?>(value: 'active', child: Text('Active')),
                          DropdownMenuItem<String?>(value: 'inactive', child: Text('Inactive')),
                          DropdownMenuItem<String?>(value: 'inActive', child: Text('Inactive')),
                        ],
                        onChanged: (v) { _statusFilter = v; _applyFilters(); },
                        decoration: const InputDecoration(labelText: 'Status'),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),

          // ===== FULL-WIDTH TABLE with horizontal scroll to avoid overflow =====
          Expanded(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: _FlatCard(
                padding: EdgeInsets.zero,
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final widths = _calcWidths(constraints.maxWidth, includeAction: canEdit);
                    final total = widths.total;
                    final tableWidth = total > constraints.maxWidth ? total : constraints.maxWidth;

                    // Header (h-scroll)
                    final header = SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: SizedBox(
                        width: tableWidth,
                        child: _buildHeaderRow(widths, canEdit: canEdit),
                      ),
                    );

                    // Body (h-scroll + v-scroll)
                    final body = Expanded(
                      child: _display.isEmpty
                          ? const _EmptyState()
                          : Scrollbar(
                        controller: _scrollCtrl,
                        child: SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: SizedBox(
                            width: tableWidth,
                            child: ListView.builder(
                              controller: _scrollCtrl,
                              itemExtent: 56,
                              itemCount: _display.length,
                              itemBuilder: (ctx, i) {
                                final u = _display[i];
                                final isActive = _normStatus(u.status) == 'active';
                                final busy = _statusBusy.contains(u.id);
                                final hasReal = _userById.containsKey(u.id);

                                return Container(
                                  decoration: const BoxDecoration(
                                    color: Colors.white,
                                    border: Border(bottom: BorderSide(color: _rowLine, width: .8)),
                                  ),
                                  child: Row(
                                    children: [
                                      _cellFixed(widths.index, Text('${i + 1}', style: const TextStyle(fontSize: 13, color: _text))),
                                      _cellText(u.fullName, widths.name),
                                      _cellText(u.email, widths.email),
                                      _cellText(u.dept, widths.dept),
                                      _cellText(u.designation, widths.desig),
                                      _cellWidget(
                                        Tooltip(
                                          message: hasReal
                                              ? (canEdit ? 'Tap to toggle' : 'View only')
                                              : 'Syncing data…',
                                          child: _statusPill(
                                            isActive,
                                            busy: busy,
                                            onTap: (busy || !hasReal || !canEdit)
                                                ? null
                                                : () => _toggleStatus(u, !isActive),
                                          ),
                                        ),
                                        widths.status,
                                      ),
                                      if (canEdit)
                                        _cellWidget(
                                          Row(
                                            children: [
                                              Tooltip(
                                                message: hasReal ? 'Limits' : 'Syncing data…',
                                                child: IconButton(
                                                  icon: const Icon(Icons.speed_rounded, size: 18),
                                                  onPressed: hasReal ? () => _openLimits(u) : null,
                                                ),
                                              ),
                                              Tooltip(
                                                message: hasReal ? 'Edit' : 'Syncing data…',
                                                child: IconButton(
                                                  icon: const Icon(Icons.edit_outlined, size: 18),
                                                  onPressed: hasReal ? () => _openEdit(u) : null,
                                                ),
                                              ),
                                              Tooltip(
                                                message: hasReal ? 'Delete' : 'Syncing data…',
                                                child: IconButton(
                                                  icon: const Icon(Icons.delete_outline_rounded, size: 18, color: Colors.redAccent),
                                                  onPressed: hasReal ? () => _delete(u) : null,
                                                ),
                                              ),
                                            ],
                                          ),
                                          widths.action,
                                        ),
                                    ],
                                  ),
                                );
                              },
                            ),
                          ),
                        ),
                      ),
                    );

                    return Column(children: [
                      header,
                      Container(height: 1, color: _rowLine),
                      body,
                    ]);
                  },
                ),
              ),
            ),
          ),
        ],
      );
    }

    return Theme(
      data: themed,
      child: Scaffold(
        backgroundColor: Colors.white,
        body: SafeArea(child: body),
      ),
    );
  }

  // ---------- dynamic widths ----------
  static const double _minIndex = 60;
  static const double _minName  = 220;
  static const double _minEmail = 240;
  static const double _minDept  = 180;
  static const double _minDesig = 160;
  static const double _minStatus= 140;
  static const double _minAction= 170;

  _Widths _calcWidths(double maxW, {required bool includeAction}) {
    final actionMin = includeAction ? _minAction : 0.0;

    final fixed = _minIndex + _minStatus + actionMin;
    final flexMin = _minName + _minEmail + _minDept + _minDesig;
    final minTotal = fixed + flexMin;

    if (maxW <= minTotal) {
      return _Widths(
        index: _minIndex,
        name: _minName,
        email: _minEmail,
        dept: _minDept,
        desig: _minDesig,
        status: _minStatus,
        action: actionMin,
      );
    }

    final extra = maxW - minTotal;
    final weights = {'name': 3.0, 'email': 3.0, 'dept': 2.0, 'desig': 2.0};
    final total = weights.values.reduce((a, b) => a + b);

    return _Widths(
      index: _minIndex,
      name: _minName  + extra * (weights['name']! / total),
      email: _minEmail+ extra * (weights['email']! / total),
      dept: _minDept  + extra * (weights['dept']! / total),
      desig: _minDesig+ extra * (weights['desig']! / total),
      status: _minStatus,
      action: actionMin,
    );
  }

  // ---------- header / cells ----------
  Widget _buildHeaderRow(_Widths w, {required bool canEdit}) {
    const headStyle = TextStyle(fontWeight: FontWeight.w700, letterSpacing: .2, color: _text, fontSize: 13);
    return Row(
      children: [
        _headFixed(w.index, const Text('#', style: headStyle)),
        _head(w.name,  'NAME', headStyle),
        _head(w.email, 'EMAIL', headStyle),
        _head(w.dept,  'DEPARTMENT', headStyle),
        _head(w.desig, 'DESIGNATION', headStyle),
        _head(w.status,'STATUS', headStyle),
        if (canEdit) _head(w.action,'ACTIONS', headStyle),
      ],
    );
  }

  Widget _head(double w, String label, TextStyle style) => SizedBox(
    width: w, height: 48,
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10),
      child: Align(alignment: Alignment.centerLeft, child: Text(label, style: style)),
    ),
  );

  Widget _headFixed(double w, Widget child) => SizedBox(
    width: w, height: 48,
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10),
      child: Align(alignment: Alignment.centerLeft, child: child),
    ),
  );

  Widget _cellText(String value, double w) => SizedBox(
    width: w,
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10),
      child: Align(
        alignment: Alignment.centerLeft,
        child: Text(value.isEmpty ? '-' : value,
            maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13, color: _text)),
      ),
    ),
  );

  Widget _cellWidget(Widget child, double w) => SizedBox(
    width: w,
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10),
      child: Align(alignment: Alignment.centerLeft, child: child),
    ),
  );

  Widget _cellFixed(double w, Widget child) => SizedBox(
    width: w,
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10),
      child: Align(alignment: Alignment.centerLeft, child: child),
    ),
  );

  // ---------- status pill ----------
  Widget _statusPill(bool active, {bool busy = false, VoidCallback? onTap}) {
    final bg     = active ? _pillGreenBg     : _pillRedBg;
    final border = active ? _pillGreenBorder : _pillRedBorder;
    final fg     = active ? _pillGreenText   : _pillRedText;
    final text   = active ? 'ACTIVE' : 'INACTIVE';

    final pillChild = busy
        ? Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          height: 14, width: 14,
          child: CircularProgressIndicator(
            strokeWidth: 2,
            valueColor: AlwaysStoppedAnimation<Color>(fg),
          ),
        ),
        const SizedBox(width: 6),
        Text('UPDATING…', style: TextStyle(fontWeight: FontWeight.w700, color: fg, fontSize: 12)),
      ],
    )
        : Text(text, style: TextStyle(fontWeight: FontWeight.w700, color: fg, fontSize: 12));

    final pill = Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: border),
      ),
      child: pillChild,
    );

    if (busy || onTap == null) return pill;
    return InkWell(onTap: onTap, borderRadius: BorderRadius.circular(999), child: pill);
  }
}

// ---------- widths model ----------
class _Widths {
  final double index, name, email, dept, desig, status, action;
  const _Widths({
    required this.index,
    required this.name,
    required this.email,
    required this.dept,
    required this.desig,
    required this.status,
    required this.action,
  });

  double get total => index + name + email + dept + desig + status + action;
}

// ---------- Empty state ----------
class _EmptyState extends StatelessWidget {
  const _EmptyState();
  @override
  Widget build(BuildContext context) {
    return const Center(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Icon(Icons.inbox_outlined, size: 64, color: Color(0xFF1F2A44)),
        SizedBox(height: 12),
        Text('No Data Found', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
      ]),
    );
  }
}

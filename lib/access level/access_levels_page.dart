// lib/access_level/access_levels_page.dart
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';

import '../providers/auth_provider.dart';
import 'access_models.dart';

// ====================== UI TOKENS (match CRM / Weight List) ======================
const _primary  = Color(0xFF0B63F6);
const _text     = Color(0xFF0F172A);
const _muted    = Color(0xFF6B7280);
const _border   = Color(0xFFE6EAF5);
const _rowLine  = Color(0xFFE5E7EB);

// Which key inside /admin/me.access to read for this page
const _accessKey = 'accessLevel';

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

// Access modes, same spirit as Weight List page
enum _AccessMode { loading, na, view, edit }

// In-memory cache to prevent spinner flicker on tab switches
class _ALMem {
  static _AccessMode? accessMode;
  static String? accessCookie;
  static bool bootstrapped = false;
}

class AccessLevelsPage extends StatefulWidget {
  const AccessLevelsPage({super.key});
  @override
  State<AccessLevelsPage> createState() => _AccessLevelsPageState();
}

class _AccessLevelsPageState extends State<AccessLevelsPage>
    with WidgetsBindingObserver, AutomaticKeepAliveClientMixin {
  // =================== Persistent in-memory cache (survives widget rebuilds) ===================
  static List<UserAccess>? _cacheUsers;
  static List<UserAccess>? _cacheCustomers;
  static List<DepartmentAccess>? _cacheDepts;

  // Scroll positions preserved across navigation
  static double _savedVertOffset = 0.0;
  static double _savedHorizOffset = 0.0;

  // -------- Auth + Client ----------
  String? _cookieSeen;
  _AccessClient? _client;

  // Access control state
  _AccessMode _access = _AccessMode.loading;
  String? _accessRawSig;

  // Active view (0 Users, 1 Customers, 2 Departments)
  int _activeView = 0;

  // Data
  List<UserAccess> _users = [];
  List<DepartmentAccess> _depts = [];
  List<UserAccess> _customers = [];

  bool _usersLoading = true;
  bool _deptsLoading = true;
  bool _customersLoading = true;

  String _usersError = '';
  String _deptsError = '';
  String _customersError = '';

  // Filtering & Search
  final TextEditingController _search = TextEditingController();
  Timer? _searchDebounce;
  String _selectedRole = 'All User Types';
  String _selectedDept = 'All Departments';

  // Scroll (both directions) — start with saved offsets
  late final ScrollController _horizCtrl =
  ScrollController(initialScrollOffset: _savedHorizOffset);
  late final ScrollController _vertCtrl =
  ScrollController(initialScrollOffset: _savedVertOffset);

  // Debouncers for send
  final Map<String, Timer> _debouncers = {};

  // Periodic revalidation
  Timer? _revalidateTimer;

  // Table layout
  static const double _nameColW = 240;
  static const double _cellW = 130;
  static const double _rowH = 54;

  // Column model
  late final List<_ColDef> _columns;

  // Disk cache (prevents loading after restart)
  static const Duration _diskTtl = Duration(hours: 24); // display even if stale; refresh silently
  static const String _diskFileName = 'access_cache_v1.json';
  Timer? _diskDebounce;
  bool _hydratedFromDisk = false;

  @override
  bool get wantKeepAlive => true;

  // ================== INIT ==================
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);

    _columns = _buildColumns();

    // 1) Hydrate from page cache instantly (same session)
    _hydrateFromCache();

    // 2) Load snapshot from disk (cross-restart). This prevents loading after restart.
    _loadSnapshotThenSync();
  }

  // Listen to AuthProvider & set up cookie-authenticated client + access mode
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final auth = context.watch<AuthProvider>();
    final cookie = auth.cookie;
    final loggedIn = auth.isLoggedIn && cookie != null && cookie.isNotEmpty;

    if (!loggedIn) {
      _client = null;
      setState(() {
        _access = _AccessMode.loading;
        _usersLoading = false;
        _deptsLoading = false;
        _customersLoading = false;
        _usersError = 'Not authenticated';
        _deptsError = '';
        _customersError = '';
      });
      _stopPolling();
      return;
    }

    // If cookie matches cached, reuse access mode immediately (no flicker)
    final cachedAccess = (_ALMem.accessCookie == cookie) ? _ALMem.accessMode : null;
    if (cachedAccess != null && _access != cachedAccess) {
      setState(() => _access = cachedAccess!);
    }

    if (cookie != _cookieSeen) {
      _cookieSeen = cookie;
      _client = _AccessClient(cookie: cookie!);

      // If we have a cached access for this cookie, bootstrap without spinner
      if (cachedAccess != null) {
        _fetchAccessAndBootstrap(cookie, showSpinner: false);
      } else {
        _fetchAccessAndBootstrap(cookie, showSpinner: true);
      }
    } else {
      // Same cookie; ensure polling
      _startPolling();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);

    // Save scroll positions before disposing
    _savedVertOffset = _vertCtrl.hasClients ? _vertCtrl.offset : _savedVertOffset;
    _savedHorizOffset = _horizCtrl.hasClients ? _horizCtrl.offset : _savedHorizOffset;

    _searchDebounce?.cancel();
    _search.dispose();
    for (final t in _debouncers.values) {
      t.cancel();
    }
    _horizCtrl.dispose();
    _vertCtrl.dispose();
    _revalidateTimer?.cancel();

    // Persist snapshot on tear-down
    _persistToDiskDebounced();

    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _syncNow();
    }
  }

  // ================== ACCESS CONTROL (via /admin/me) ==================
  void _startPolling() {
    _revalidateTimer?.cancel();
    _revalidateTimer = Timer.periodic(const Duration(seconds: 15), (_) => _tick());
  }

  void _stopPolling() {
    _revalidateTimer?.cancel();
    _revalidateTimer = null;
  }

  Future<void> _tick() async {
    if (_client == null) return;
    try {
      await _checkAccessChange();
      if (_access != _AccessMode.na) {
        await _backgroundRevalidate();
      }
    } catch (_) {/* ignore */}
  }

  _AccessMode _parseModeFromAccessEntry(String raw) {
    // Expect "access=V|EV|NA" (case-insensitive; may include extra segments)
    final s = raw.trim().toUpperCase();
    final idx = s.indexOf('ACCESS=');
    String v = (idx >= 0) ? s.substring(idx + 'ACCESS='.length) : s;
    final semi = v.indexOf(';');
    if (semi >= 0) v = v.substring(0, semi);
    v = v.trim();
    switch (v) {
      case 'EV':
        return _AccessMode.edit;
      case 'V':
        return _AccessMode.view;
      case 'NA':
      default:
        return _AccessMode.na;
    }
  }

  Future<void> _fetchAccessAndBootstrap(String cookie, {bool showSpinner = true}) async {
    if (showSpinner) {
      setState(() {
        _access = _AccessMode.loading;
      });
    }
    try {
      final raw = await _client!.fetchAccessRawUpper(key: _accessKey);
      _accessRawSig = raw;
      _access = _parseModeFromAccessEntry(raw);

      // Cache for warm tab switches
      _ALMem.accessCookie = cookie;
      _ALMem.accessMode = _access;

      if (_access == _AccessMode.na) {
        setState(() {
          _users = [];
          _customers = [];
          _depts = [];
          _usersLoading = false;
          _customersLoading = false;
          _deptsLoading = false;
        });
        _startPolling();
        return;
      }

      // Bootstrap initial loads if needed
      if (_cacheUsers == null) _loadUsers();
      if (_cacheCustomers == null) _loadCustomers();
      if (_cacheDepts == null) _loadDepts();

      // Kick off background sync & polling
      _syncNow();
      _startPolling();
    } catch (_) {
      // If access check fails, assume readonly but still try to load
      _access = _AccessMode.view;

      // Cache readonly, too
      _ALMem.accessCookie = cookie;
      _ALMem.accessMode = _access;

      if (_cacheUsers == null) _loadUsers();
      if (_cacheCustomers == null) _loadCustomers();
      if (_cacheDepts == null) _loadDepts();
      _syncNow();
      _startPolling();
    }
    if (mounted) setState(() {});
  }

  Future<void> _checkAccessChange() async {
    final raw = await _client!.fetchAccessRawUpper(key: _accessKey);
    if (raw == _accessRawSig) return;
    _accessRawSig = raw;
    final newMode = _parseModeFromAccessEntry(raw);
    if (newMode != _access) {
      _ALMem.accessCookie = _cookieSeen;
      _ALMem.accessMode = newMode;

      setState(() {
        _access = newMode;
      });
      if (_access == _AccessMode.na) {
        setState(() {
          _users = [];
          _customers = [];
          _depts = [];
        });
      } else {
        // ensure we have some data if regaining access
        if (_users.isEmpty) _loadUsers();
        if (_customers.isEmpty) _loadCustomers();
        if (_depts.isEmpty) _loadDepts();
      }
    }
  }

  // ================== THEME (match CRM / Weight List) ==================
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

  // ================== CACHE / SWR ==================
  void _hydrateFromCache() {
    if (_cacheUsers != null) {
      _users = _cacheUsers!;
      _usersLoading = false;
    }
    if (_cacheCustomers != null) {
      _customers = _cacheCustomers!;
      _customersLoading = false;
    }
    if (_cacheDepts != null) {
      _depts = _cacheDepts!;
      _deptsLoading = false;
    }
    setState(() {});
  }

  Future<void> _loadSnapshotThenSync() async {
    final snap = await _AccessDiskCache.load();
    if (snap != null && snap.isFresh(_diskTtl)) {
      _hydrateFromSnapshot(snap);
      _hydratedFromDisk = true;

      // Restore scroll
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_horizCtrl.hasClients && snap.hOffset > 0) _horizCtrl.jumpTo(snap.hOffset);
        if (_vertCtrl.hasClients && snap.vOffset > 0) _vertCtrl.jumpTo(snap.vOffset);
      });

      _syncNow();
      return;
    }

    // If no snapshot and also no page cache -> first visible load will happen after access bootstrap
    _syncNow();
  }

  void _hydrateFromSnapshot(_AccessSnapshot snap) {
    _users = snap.users.map<UserAccess>((m) {
      return UserAccess(
        id: m['id']?.toString() ?? '',
        fullName: m['fullName']?.toString() ?? '',
        email: m['email']?.toString() ?? '',
        dept: m['dept']?.toString() ?? '',
        role: m['role']?.toString() ?? '',
        access: AccessFlags(Map<String, String>.from(m['access'] ?? const {})),
        status: m['status']?.toString() ?? '',
      );
    }).toList();

    _customers = snap.customers.map<UserAccess>((m) {
      return UserAccess(
        id: m['id']?.toString() ?? '',
        fullName: m['fullName']?.toString() ?? '',
        email: m['email']?.toString() ?? '',
        dept: m['dept']?.toString() ?? '',
        role: m['role']?.toString() ?? '',
        access: AccessFlags(Map<String, String>.from(m['access'] ?? const {})),
        status: m['status']?.toString() ?? '',
      );
    }).toList();

    _depts = snap.depts.map<DepartmentAccess>((m) {
      return DepartmentAccess(
        id: m['id']?.toString() ?? '',
        dept: m['dept']?.toString() ?? '',
        access: AccessFlags(Map<String, String>.from(m['access'] ?? const {})),
      );
    }).toList();

    // UI state persisted
    _activeView = snap.activeView;
    _selectedRole = snap.selectedRole;
    _selectedDept = snap.selectedDept;
    _search.text = snap.search;

    // Loading flags lowered so we don't show spinners after restart
    _usersLoading = false;
    _customersLoading = false;
    _deptsLoading = false;

    // Copy into page cache for this session
    _cacheUsers = _users;
    _cacheCustomers = _customers;
    _cacheDepts = _depts;

    setState(() {});
  }

  Future<void> _syncNow() async {
    await _backgroundRevalidate();
  }

  Future<void> _backgroundRevalidate() async {
    if (_client == null) return;

    // Only fetch if we have at least view access
    if (_access == _AccessMode.na) return;

    try {
      final newUsers = await _client!.getUsers();
      if (!_usersSame(_users, newUsers)) {
        if (!mounted) return;
        setState(() => _users = newUsers);
      }
      _cacheUsers = _users;
    } catch (_) {/* ignore */ }

    try {
      final newDepts = await _client!.getDepartments();
      if (!_deptsSame(_depts, newDepts)) {
        if (!mounted) return;
        setState(() => _depts = newDepts);
      }
      _cacheDepts = _depts;
    } catch (_) {/* ignore */ }

    try {
      final newCustomers = await _client!.getCustomers();
      if (!_usersSame(_customers, newCustomers)) {
        if (!mounted) return;
        setState(() => _customers = newCustomers);
      }
      _cacheCustomers = _customers;
    } catch (_) {/* ignore */ }

    _persistToDiskDebounced();
  }

  // ---------------------- Columns ----------------------
  List<_ColDef> _buildColumns() {
    return const [
      // Core
      _ColDef(header: 'HOME', module: 'home'),
      _ColDef(header: 'GALLERY', module: 'gallery'),

      // PRICE LIST
      _ColDef(header: 'PRICELIST', module: 'priceList', subKey: 'access'),
      _ColDef(header: 'QUANTITY', module: 'priceList', subKey: 'quantity'),
      _ColDef(header: 'CHINA (\$)', module: 'priceList', subKey: 'china'),
      _ColDef(header: 'DUBAI (AED)', module: 'priceList', subKey: 'dubai'),
      _ColDef(header: 'DUBAI (\$)', module: 'priceList', subKey: 'dubaidollar'),

      // PRODUCT LIST
      _ColDef(header: 'PRODUCT LIST', module: 'productList', subKey: 'access'),
      _ColDef(header: 'PL PRICE', module: 'productList', subKey: 'col-price'),
      _ColDef(header: 'PL PRICE 2', module: 'productList', subKey: 'col-price2'),
      _ColDef(header: 'PL PRICE 3', module: 'productList', subKey: 'col-price3'),
      _ColDef(header: 'PL PRICE 4', module: 'productList', subKey: 'col-price4'),
      _ColDef(header: 'PL PRICE ALL', module: 'productList', subKey: 'col-priceall'),
      _ColDef(header: 'PL QTY', module: 'productList', subKey: 'col-qty'),
      _ColDef(header: 'PL STOCK', module: 'productList', subKey: 'col-stock'),

      // Promotions
      _ColDef(header: 'PROMOTION', module: 'promotion'),

      // Customers (both)
      _ColDef(header: 'CUSTOMER', module: 'customer'),
      _ColDef(header: 'CUSTOMERS', module: 'customerList'),

      // Matrices & Lists
      _ColDef(header: 'EMAIL MATRIX', module: 'emailMatrix'),
      _ColDef(header: 'SALES MATRIX', module: 'salesMatrix'),
      _ColDef(header: 'WEIGHT LIST', module: 'weightList'),
      _ColDef(header: 'COST LIST', module: 'costList'),

      // Quote / Order / HR
      _ColDef(header: 'QUOTETOOL', module: 'quoteTool'),
      _ColDef(header: 'QUOTEMATRIX', module: 'quoteMatrix'),
      _ColDef(header: 'ORDER', module: 'order'),
      _ColDef(header: 'JOB', module: 'job'),
      _ColDef(header: 'CANDIDATE', module: 'candidate'),

      // Messaging
      _ColDef(header: 'BROADCAST', module: 'broadcast'),
      _ColDef(header: 'RESEND', module: 'resend'),
      _ColDef(header: 'SCHEDULED', module: 'scheduledList'),
      _ColDef(header: 'UNSUBSCRIBE', module: 'unsubscribeList'),

      // Admin / Profile
      _ColDef(header: 'ACCESS LEVEL', module: 'accessLevel'),
      _ColDef(header: 'TEAMS', module: 'teams'),
      _ColDef(header: 'USER PROFILE', module: 'userProfile'),
      _ColDef(header: 'DAILY REPORT', module: 'dailyReport'),

      // GPL & Payments
      _ColDef(header: 'GPL PRODUCT', module: 'gplProduct'),
      _ColDef(header: 'GPL KEYWORDS', module: 'gplKeywords'),
      _ColDef(header: 'PAYMENT DETAILS', module: 'paymentDetails'),

      // Customer state buckets
      _ColDef(header: 'LOCKED CUSTOMER', module: 'lockedCustomer'),
      _ColDef(header: 'PO CUSTOMER', module: 'poCustomer'),
      _ColDef(header: 'QUOTED CUSTOMER', module: 'quotedCustomer'),
      _ColDef(header: 'PROSPECTS CUSTOMER', module: 'prospectsCustomer'),
      _ColDef(header: 'HOLD CUSTOMER', module: 'holdCustomer'),
      _ColDef(header: 'DNC CUSTOMER', module: 'dncCustomer'),
    ];
  }

  // ---------------------- Data loading (first fill) ----------------------
  Future<void> _loadUsers({bool refresh = false}) async {
    setState(() {
      if (!refresh && (_cacheUsers == null || _cacheUsers!.isEmpty)) {
        _usersLoading = true;
      }
      _usersError = '';
    });
    try {
      final data = await _client!.getUsers();
      if (!mounted) return;
      setState(() {
        _users = data;
        _usersLoading = false;
      });
      _cacheUsers = data;
      _persistToDiskDebounced();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _usersError = 'Failed to load users';
        _usersLoading = false;
      });
    }
  }

  Future<void> _loadDepts({bool refresh = false}) async {
    setState(() {
      if (!refresh && (_cacheDepts == null || _cacheDepts!.isEmpty)) {
        _deptsLoading = true;
      }
      _deptsError = '';
    });
    try {
      final data = await _client!.getDepartments();
      if (!mounted) return;
      setState(() {
        _depts = data;
        _deptsLoading = false;
      });
      _cacheDepts = data;
      _persistToDiskDebounced();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _deptsError = 'Failed to load departments';
        _deptsLoading = false;
      });
    }
  }

  Future<void> _loadCustomers({bool refresh = false}) async {
    setState(() {
      if (!refresh && (_cacheCustomers == null || _cacheCustomers!.isEmpty)) {
        _customersLoading = true;
      }
      _customersError = '';
    });
    try {
      final data = await _client!.getCustomers();
      if (!mounted) return;
      setState(() {
        _customers = data;
        _customersLoading = false;
      });
      _cacheCustomers = data;
      _persistToDiskDebounced();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _customersError = 'Failed to load customers';
        _customersLoading = false;
      });
    }
  }

  // ---------------------- Filters + Search ----------------------
  List<String> get _roles {
    final s = <String>{};
    for (final u in _users) {
      final r = (u.role).trim();
      if (r.isNotEmpty) s.add(_title(r));
    }
    for (final u in _customers) {
      final r = (u.role).trim();
      if (r.isNotEmpty) s.add(_title(r));
    }
    final list = s.toList()..sort();
    return ['All User Types', ...list];
  }

  List<String> get _departments {
    final s = <String>{};
    for (final u in _users) {
      final d = (u.dept).trim();
      if (d.isNotEmpty) s.add(_title(d));
    }
    for (final c in _customers) {
      final d = (c.dept).trim();
      if (d.isNotEmpty) s.add(_title(d));
    }
    for (final d in _depts) {
      if (d.dept.trim().isNotEmpty) s.add(_title(d.dept));
    }
    final list = s.toList()..sort();
    return ['All Departments', ...list];
  }

  List<UserAccess> get _usersFiltered {
    final q = _search.text.trim().toLowerCase();
    return _users.where((u) {
      final roleOk = _selectedRole == 'All User Types' || _title(u.role) == _selectedRole;
      final deptOk = _selectedDept == 'All Departments' || _title(u.dept) == _selectedDept;
      final text = '${u.fullName} ${u.email} ${u.dept} ${u.role}'.toLowerCase();
      final searchOk = q.isEmpty || text.contains(q);
      return roleOk && deptOk && searchOk;
    }).toList();
  }

  List<DepartmentAccess> get _deptsFiltered {
    final q = _search.text.trim().toLowerCase();
    return _depts.where((d) {
      final deptOk = _selectedDept == 'All Departments' || _title(d.dept) == _selectedDept;
      final searchOk = q.isEmpty || d.dept.toLowerCase().contains(q);
      return deptOk && searchOk;
    }).toList();
  }

  List<UserAccess> get _customersFiltered {
    final q = _search.text.trim().toLowerCase();
    return _customers.where((u) {
      final roleOk = _selectedRole == 'All User Types' || _title(u.role) == _selectedRole;
      final deptOk = _selectedDept == 'All Departments' || _title(u.dept) == _selectedDept;
      final text = '${u.fullName} ${u.email} ${u.dept} ${u.role}'.toLowerCase();
      final searchOk = q.isEmpty || text.contains(q);
      return roleOk && deptOk && searchOk;
    }).toList();
  }

  void _onSearchChanged(String _) {
    _searchDebounce?.cancel();
    _searchDebounce = Timer(const Duration(milliseconds: 250), () {
      if (mounted) setState(() {});
      _persistToDiskDebounced();
    });
  }

  // ---------------------- Helpers: access parsing ----------------------
  String _getVal(Map<String, String> raw, String module, String key) {
    final def = raw[module] ?? '';
    if (def.isEmpty) return 'NA';
    final parts = def.split(';');
    for (final p in parts) {
      final kv = p.split('=');
      if (kv.length == 2 && kv[0].trim() == key) {
        return _sanitize(kv[1].trim());
      }
    }
    return 'NA';
  }

  AccessFlags _putVal(AccessFlags flags, String module, String key, String newVal) {
    final map = Map<String, String>.from(flags.raw);
    final old = map[module] ?? '';
    final parts = old.isEmpty ? <String>[] : old.split(';');

    bool replaced = false;
    for (int i = 0; i < parts.length; i++) {
      final p = parts[i].trim();
      if (p.startsWith('$key=')) {
        parts[i] = '$key=$newVal';
        replaced = true;
        break;
      }
    }
    if (!replaced) parts.insert(0, '$key=$newVal');
    map[module] = parts.where((s) => s.trim().isNotEmpty).join(';');
    return AccessFlags(map);
  }

  String _sanitize(String v) {
    final up = v.toUpperCase();
    if (up == 'EV') return 'E';
    if (up == 'E' || up == 'V' || up == 'NA') return up;
    return 'NA';
  }

  String _title(String s) =>
      s.isEmpty ? s : s[0].toUpperCase() + s.substring(1).toLowerCase();

  // ---------------------- Debounced sender with Future ----------------------
  Future<void> _debouncedSend(String key, Future<void> Function() fn) {
    _debouncers[key]?.cancel();
    final completer = Completer<void>();

    _debouncers[key] = Timer(const Duration(milliseconds: 300), () async {
      try {
        await fn();
        if (!completer.isCompleted) completer.complete();
      } catch (e, st) {
        if (!completer.isCompleted) completer.completeError(e, st);
      }
    });

    return completer.future;
  }

  void _showSuccessToast([String msg = 'Updated successfully']) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Row(
          children: const [
            Icon(Icons.check_circle, size: 20, color: Colors.white),
            SizedBox(width: 8),
            Text('Updated successfully'),
          ],
        ),
        behavior: SnackBarBehavior.floating,
        backgroundColor: _primary,
        duration: const Duration(seconds: 2),
      ),
    );
  }

  // ---------------------- Update handlers (respect access mode) ----------------------
  bool get _canEdit => _access == _AccessMode.edit;

  void _updateUserCell({
    required int index,
    required _ColDef col,
    required String newVal,
  }) {
    if (!_canEdit) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('View-only access'), backgroundColor: Color(0xFFFF4A5B)),
      );
      return;
    }

    final user = _usersFiltered[index];
    final rawKey = col.subKey ?? 'access';

    final uiIdx = _users.indexWhere((u) => u.id == user.id);
    final prevVal = _getVal(_users[uiIdx].access.raw, col.module, rawKey);
    setState(() {
      _users[uiIdx] = _users[uiIdx].copyWith(
        access: _putVal(_users[uiIdx].access, col.module, rawKey, newVal),
      );
    });

    _debouncedSend('user-${user.id}-${col.module}-$rawKey', () async {
      await _client!.updateUserAccess(
        UpdateAccessBody(
          userId: user.id,
          tabName: col.module,
          value: newVal,
          label: newVal == 'V' ? 'view' : 'edit',
          accesschnage: rawKey,
        ),
      );
    }).then((_) {
      _showSuccessToast();
      _persistToDiskDebounced();
    }).catchError((_) {
      if (!mounted) return;
      setState(() {
        _users[uiIdx] = _users[uiIdx].copyWith(
          access: _putVal(_users[uiIdx].access, col.module, rawKey, prevVal),
        );
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Failed to update. Reverted.'), backgroundColor: Color(0xFFFF4A5B)),
      );
    });
  }

  void _updateDeptCell({
    required int index,
    required _ColDef col,
    required String newVal,
  }) {
    if (!_canEdit) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('View-only access'), backgroundColor: Color(0xFFFF4A5B)),
      );
      return;
    }

    final dept = _deptsFiltered[index];
    final rawKey = col.subKey ?? 'access';

    final uiIdx = _depts.indexWhere((d) => d.id == dept.id);
    final prevVal = _getVal(_depts[uiIdx].access.raw, col.module, rawKey);
    setState(() {
      _depts[uiIdx] = _depts[uiIdx].copyWith(
        access: _putVal(_depts[uiIdx].access, col.module, rawKey, newVal),
      );
    });

    _debouncedSend('dept-${dept.id}-${col.module}-$rawKey', () async {
      await _client!.updateDepartmentAccess(
        UpdateAccessBody(
          userId: dept.id,
          tabName: col.module,
          value: newVal,
          label: newVal == 'V' ? 'view' : 'edit',
          accesschnage: rawKey,
        ),
      );
    }).then((_) {
      _showSuccessToast();
      _persistToDiskDebounced();
    }).catchError((_) {
      if (!mounted) return;
      setState(() {
        _depts[uiIdx] = _depts[uiIdx].copyWith(
          access: _putVal(_depts[uiIdx].access, col.module, rawKey, prevVal),
        );
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Failed to update. Reverted.'), backgroundColor: Color(0xFFFF4A5B)),
      );
    });
  }

  void _updateCustomerCell({
    required int index,
    required _ColDef col,
    required String newVal,
  }) {
    if (!_canEdit) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('View-only access'), backgroundColor: Color(0xFFFF4A5B)),
      );
      return;
    }

    final cust = _customersFiltered[index];
    final rawKey = col.subKey ?? 'access';

    final uiIdx = _customers.indexWhere((u) => u.id == cust.id);
    final prevVal = _getVal(_customers[uiIdx].access.raw, col.module, rawKey);
    setState(() {
      _customers[uiIdx] = _customers[uiIdx].copyWith(
        access: _putVal(_customers[uiIdx].access, col.module, rawKey, newVal),
      );
    });

    _debouncedSend('cust-${cust.id}-${col.module}-$rawKey', () async {
      await _client!.updateUserAccess(
        UpdateAccessBody(
          userId: cust.id,
          tabName: col.module,
          value: newVal,
          label: newVal == 'V' ? 'view' : 'edit',
          accesschnage: rawKey,
        ),
      );
    }).then((_) {
      _showSuccessToast();
      _persistToDiskDebounced();
    }).catchError((_) {
      if (!mounted) return;
      setState(() {
        _customers[uiIdx] = _customers[uiIdx].copyWith(
          access: _putVal(_customers[uiIdx].access, col.module, rawKey, prevVal),
        );
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Failed to update. Reverted.'), backgroundColor: Color(0xFFFF4A5B)),
      );
    });
  }

  // ---------------------- UI: header/toolbars/tables ----------------------
  Widget _toolbar() {
    final tabs = const ['User Access', 'Customer Access', 'Department Access'];

    return _FlatCard(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            // Segmented (chips) nav — same style as CRM chips row
            Wrap(
              spacing: 10,
              children: List.generate(tabs.length, (i) {
                final selected = _activeView == i;
                return ChoiceChip(
                  label: Text(tabs[i]),
                  selected: selected,
                  onSelected: (_) {
                    setState(() => _activeView = i);
                    _persistToDiskDebounced();
                    _syncNow();
                  },
                  selectedColor: _primary,
                  labelStyle: TextStyle(
                    color: selected ? Colors.white : Colors.black87,
                    fontWeight: FontWeight.w600,
                  ),
                  backgroundColor: const Color(0xFFE9ECF3),
                );
              }),
            ),

            const SizedBox(width: 12),

            // Search
            ConstrainedBox(
              constraints: const BoxConstraints(minWidth: 240, maxWidth: 520),
              child: SizedBox(
                width: 360,
                child: SizedBox(
                  height: 44,
                  child: TextField(
                    controller: _search,
                    onChanged: _onSearchChanged,
                    decoration: const InputDecoration(
                      hintText: 'Search...',
                      prefixIcon: Icon(Icons.search, size: 18),
                    ),
                  ),
                ),
              ),
            ),

            const SizedBox(width: 12),

            // Role filter
            SizedBox(
              width: 200,
              child: DropdownButtonFormField<String>(
                value: _roles.contains(_selectedRole) ? _selectedRole : 'All User Types',
                items: _roles.map((r) => DropdownMenuItem(value: r, child: Text(r))).toList(),
                onChanged: (v) {
                  if (v == null) return;
                  setState(() => _selectedRole = v);
                  _persistToDiskDebounced();
                },
                decoration: const InputDecoration(labelText: 'All User Types'),
              ),
            ),

            const SizedBox(width: 12),

            // Department filter
            SizedBox(
              width: 220,
              child: DropdownButtonFormField<String>(
                value: _departments.contains(_selectedDept) ? _selectedDept : 'All Departments',
                items: _departments.map((d) => DropdownMenuItem(value: d, child: Text(d))).toList(),
                onChanged: (v) {
                  if (v == null) return;
                  setState(() => _selectedDept = v);
                  _persistToDiskDebounced();
                },
                decoration: const InputDecoration(labelText: 'All Departments'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // Header row for the table
  Widget _tableHeader() {
    final totalW = _nameColW + _columns.length * _cellW;
    const headStyle = TextStyle(
      fontWeight: FontWeight.w700,
      letterSpacing: .2,
      color: _text,
      fontSize: 13,
    );

    return Container(
      width: totalW,
      height: 48,
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(bottom: BorderSide(color: _rowLine, width: .8)),
      ),
      child: Row(
        children: [
          SizedBox(
            width: _nameColW,
            child: const Padding(
              padding: EdgeInsets.symmetric(horizontal: 12),
              child: Align(alignment: Alignment.centerLeft, child: Text('NAME', style: headStyle)),
            ),
          ),
          for (final c in _columns)
            SizedBox(
              width: _cellW,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(c.header, style: headStyle, maxLines: 1, overflow: TextOverflow.ellipsis),
                ),
              ),
            ),
        ],
      ),
    );
  }

  // Row builders — match row separator + height
  Widget _userRow(int visibleIndex) {
    final u = _usersFiltered[visibleIndex];
    final uiIdx = _users.indexWhere((x) => x.id == u.id);

    return Container(
      height: _rowH,
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(bottom: BorderSide(color: _rowLine, width: .8)),
      ),
      child: Row(
        children: [
          SizedBox(
            width: _nameColW,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Row(
                children: [
                  const CircleAvatar(radius: 16, child: Icon(Icons.person, size: 18)),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '${u.fullName.isNotEmpty ? u.fullName : '—'}\n${_title(u.dept)}',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w600, height: 1.2),
                    ),
                  ),
                ],
              ),
            ),
          ),
          for (final c in _columns)
            SizedBox(
              width: _cellW,
              child: Center(
                child: _AccessPillButton(
                  value: _getVal(_users[uiIdx].access.raw, c.module, c.subKey ?? 'access'),
                  onSelected: (nv) => _updateUserCell(index: visibleIndex, col: c, newVal: nv),
                  enabled: _canEdit,
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _deptRow(int visibleIndex) {
    final d = _deptsFiltered[visibleIndex];
    final uiIdx = _depts.indexWhere((x) => x.id == d.id);

    return Container(
      height: _rowH,
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(bottom: BorderSide(color: _rowLine, width: .8)),
      ),
      child: Row(
        children: [
          SizedBox(
            width: _nameColW,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Row(
                children: [
                  const Icon(Icons.apartment_rounded, size: 22),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      _title(d.dept),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                  ),
                ],
              ),
            ),
          ),
          for (final c in _columns)
            SizedBox(
              width: _cellW,
              child: Center(
                child: _AccessPillButton(
                  value: _getVal(_depts[uiIdx].access.raw, c.module, c.subKey ?? 'access'),
                  onSelected: (nv) => _updateDeptCell(index: visibleIndex, col: c, newVal: nv),
                  enabled: _canEdit,
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _customerRow(int visibleIndex) {
    final u = _customersFiltered[visibleIndex];
    final uiIdx = _customers.indexWhere((x) => x.id == u.id);

    return Container(
      height: _rowH,
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(bottom: BorderSide(color: _rowLine, width: .8)),
      ),
      child: Row(
        children: [
          SizedBox(
            width: _nameColW,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Row(
                children: [
                  const CircleAvatar(radius: 16, child: Icon(Icons.person_outline, size: 18)),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '${u.fullName.isNotEmpty ? u.fullName : '—'}\n${_title(u.dept)}',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w600, height: 1.2),
                    ),
                  ),
                ],
              ),
            ),
          ),
          for (final c in _columns)
            SizedBox(
              width: _cellW,
              child: Center(
                child: _AccessPillButton(
                  value: _getVal(_customers[uiIdx].access.raw, c.module, c.subKey ?? 'access'),
                  onSelected: (nv) => _updateCustomerCell(index: visibleIndex, col: c, newVal: nv),
                  enabled: _canEdit,
                ),
              ),
            ),
        ],
      ),
    );
  }

  // Shared table area
  Widget _tableArea({
    required bool loading,
    required String error,
    required Widget Function(int index) rowBuilder,
    required int itemCount,
  }) {
    final totalW = _nameColW + _columns.length * _cellW;

    // If we already have rows, render them even while loading (SWR, no flicker)
    final hasData = itemCount > 0;

    Widget child;
    if (_access == _AccessMode.loading && !hasData) {
      child = const Center(child: CircularProgressIndicator());
    } else if (_access == _AccessMode.na) {
      child = Center(
        child: _FlatCard(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
          child: const Text('No access', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: _text)),
        ),
      );
    } else if (loading && !_hydratedFromDisk && !hasData) {
      child = const Center(child: CircularProgressIndicator());
    } else if (error.isNotEmpty && !hasData) {
      child = Center(
        child: Text(error, style: const TextStyle(color: Colors.red)),
      );
    } else {
      child = _FlatCard(
        padding: EdgeInsets.zero,
        child: Scrollbar(
          controller: _horizCtrl,
          thumbVisibility: true,
          child: SingleChildScrollView(
            key: const PageStorageKey('access_table_h'),
            controller: _horizCtrl,
            scrollDirection: Axis.horizontal,
            child: SizedBox(
              width: totalW,
              child: Scrollbar(
                controller: _vertCtrl,
                thumbVisibility: true,
                child: ListView.builder(
                  key: const PageStorageKey('access_table_v'),
                  controller: _vertCtrl,
                  itemCount: itemCount + 1, // +1 for header
                  itemBuilder: (context, i) {
                    if (i == 0) return _tableHeader();
                    return rowBuilder(i - 1);
                  },
                ),
              ),
            ),
          ),
        ),
      );
    }

    return Expanded(child: Padding(padding: const EdgeInsets.all(12), child: child));
  }

  @override
  Widget build(BuildContext context) {
    super.build(context); // for AutomaticKeepAliveClientMixin

    // Pick the current view
    late final bool loading;
    late final String error;
    late final int count;
    late final Widget Function(int) rowBuilder;

    switch (_activeView) {
      case 0:
        loading = _usersLoading;
        error = _usersError;
        count = _usersFiltered.length;
        rowBuilder = _userRow;
        break;
      case 1:
        loading = _customersLoading;
        error = _customersError;
        count = _customersFiltered.length;
        rowBuilder = _customerRow;
        break;
      default:
        loading = _deptsLoading;
        error = _deptsError;
        count = _deptsFiltered.length;
        rowBuilder = _deptRow;
        break;
    }

    // Apply theme for consistent look
    final themed = _theme(context);

    return Theme(
      data: themed,
      child: Scaffold(
        backgroundColor: Colors.white,
        body: SafeArea(
          child: Column(
            children: [
              // Title — bold like CRM
              const Padding(
                padding: EdgeInsets.fromLTRB(16, 12, 16, 0),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text('Access Levels',
                      style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: _text)),
                ),
              ),

              // Toolbar — chips + search + filters inside FlatCard
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
                child: _toolbar(),
              ),

              // Table area (FlatCard with header/rows)
              _tableArea(
                loading: loading,
                error: error,
                itemCount: count,
                rowBuilder: rowBuilder,
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ---------------------- List comparison helpers ----------------------
  bool _usersSame(List<UserAccess> a, List<UserAccess> b) {
    if (a.length != b.length) return false;
    final aa = [...a]..sort((x, y) => x.id.compareTo(y.id));
    final bb = [...b]..sort((x, y) => x.id.compareTo(y.id));
    for (var i = 0; i < aa.length; i++) {
      if (aa[i].id != bb[i].id) return false;
      if (aa[i].access.raw.toString() != bb[i].access.raw.toString()) return false;
    }
    return true;
  }

  bool _deptsSame(List<DepartmentAccess> a, List<DepartmentAccess> b) {
    if (a.length != b.length) return false;
    final aa = [...a]..sort((x, y) => x.id.compareTo(y.id));
    final bb = [...b]..sort((x, y) => x.id.compareTo(y.id));
    for (var i = 0; i < aa.length; i++) {
      if (aa[i].id != bb[i].id) return false;
      if (aa[i].access.raw.toString() != bb[i].access.raw.toString()) return false;
    }
    return true;
  }

  // ---------------------- Disk snapshot ----------------------
  void _persistToDiskDebounced() {
    _diskDebounce?.cancel();
    _diskDebounce = Timer(const Duration(milliseconds: 300), () async {
      final snap = _AccessSnapshot.fromState(this);
      await _AccessDiskCache.save(snap);
    });
  }
}

// =============== Small models for column definition + pill button ===============
class _ColDef {
  final String header;
  final String module;
  final String? subKey; // null -> "access"
  const _ColDef({required this.header, required this.module, this.subKey});
}

class _AccessPillButton extends StatelessWidget {
  final String value; // E | V | NA (EV normalized to E)
  final ValueChanged<String> onSelected;
  final bool enabled;

  const _AccessPillButton({
    super.key,
    required this.value,
    required this.onSelected,
    this.enabled = true,
  });

  @override
  Widget build(BuildContext context) {
    final raw = (value).toUpperCase();
    final v = (raw == 'EV') ? 'E' : (raw == 'E' || raw == 'V' || raw == 'NA') ? raw : 'NA';

    final (bg, border, text, label) = switch (v) {
      'E' => (const Color(0xFFE8F5E9), const Color(0xFF81C784), const Color(0xFF2E7D32), 'E'),
      'V' => (_primary.withOpacity(.10), _primary.withOpacity(.55), _primary, 'V'),
      _   => (const Color(0xFFFDEAEA), const Color(0xFFE57373), const Color(0xFFB71C1C), 'NA'),
    };

    final pill = Container(
      height: 34,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(
        color: enabled ? bg : const Color(0xFFF3F4F6),
        border: Border.all(color: enabled ? border : const Color(0xFFE5E7EB)),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(label, style: TextStyle(color: enabled ? text : _muted, fontWeight: FontWeight.w700, fontSize: 12)),
          const SizedBox(width: 6),
          Icon(Icons.arrow_drop_down, size: 18, color: enabled ? text : _muted),
        ],
      ),
    );

    if (!enabled) {
      return Tooltip(message: 'View-only', child: pill);
    }

    return PopupMenuButton<String>(
      initialValue: v,
      onSelected: onSelected,
      itemBuilder: (_) => const [
        PopupMenuItem(value: 'E',  child: Text('Edit (E)')),
        PopupMenuItem(value: 'V',  child: Text('View (V)')),
        PopupMenuItem(value: 'NA', child: Text('No Access (NA)')),
      ],
      offset: const Offset(0, 8),
      tooltip: 'Change access',
      child: pill,
    );
  }
}

// ====================== DISK SNAPSHOT (persist across app restarts) ======================
class _AccessSnapshot {
  final DateTime savedAt;

  final List<Map<String, dynamic>> users;
  final List<Map<String, dynamic>> customers;
  final List<Map<String, dynamic>> depts;

  // UI state
  final int activeView;
  final String selectedRole;
  final String selectedDept;
  final String search;
  final double hOffset;
  final double vOffset;

  _AccessSnapshot({
    required this.savedAt,
    required this.users,
    required this.customers,
    required this.depts,
    required this.activeView,
    required this.selectedRole,
    required this.selectedDept,
    required this.search,
    required this.hOffset,
    required this.vOffset,
  });

  bool isFresh(Duration ttl) => DateTime.now().difference(savedAt) < ttl;

  Map<String, dynamic> toJson() => {
    'savedAt': savedAt.millisecondsSinceEpoch,
    'users': users,
    'customers': customers,
    'depts': depts,
    'activeView': activeView,
    'selectedRole': selectedRole,
    'selectedDept': selectedDept,
    'search': search,
    'hOffset': hOffset,
    'vOffset': vOffset,
  };

  static _AccessSnapshot fromJson(Map<String, dynamic> m) => _AccessSnapshot(
    savedAt: DateTime.fromMillisecondsSinceEpoch((m['savedAt'] as num).toInt()),
    users: ((m['users'] as List?) ?? const [])
        .cast<Map>()
        .map((e) => e.cast<String, dynamic>())
        .toList(),
    customers: ((m['customers'] as List?) ?? const [])
        .cast<Map>()
        .map((e) => e.cast<String, dynamic>())
        .toList(),
    depts: ((m['depts'] as List?) ?? const [])
        .cast<Map>()
        .map((e) => e.cast<String, dynamic>())
        .toList(),
    activeView: (m['activeView'] as num?)?.toInt() ?? 0,
    selectedRole: m['selectedRole']?.toString() ?? 'All User Types',
    selectedDept: m['selectedDept']?.toString() ?? 'All Departments',
    search: m['search']?.toString() ?? '',
    hOffset: (m['hOffset'] as num?)?.toDouble() ?? 0.0,
    vOffset: (m['vOffset'] as num?)?.toDouble() ?? 0.0,
  );

  static _AccessSnapshot fromState(_AccessLevelsPageState s) {
    Map<String, dynamic> userToMap(UserAccess u) => {
      'id': u.id,
      'fullName': u.fullName,
      'email': u.email,
      'dept': u.dept,
      'role': u.role,
      'status': u.status,
      'access': u.access.raw,
    };

    Map<String, dynamic> deptToMap(DepartmentAccess d) => {
      'id': d.id,
      'dept': d.dept,
      'access': d.access.raw,
    };

    return _AccessSnapshot(
      savedAt: DateTime.now(),
      users: s._users.map(userToMap).toList(),
      customers: s._customers.map(userToMap).toList(),
      depts: s._depts.map(deptToMap).toList(),
      activeView: s._activeView,
      selectedRole: s._selectedRole,
      selectedDept: s._selectedDept,
      search: s._search.text,
      hOffset: s._horizCtrl.hasClients ? s._horizCtrl.offset : _AccessLevelsPageState._savedHorizOffset,
      vOffset: s._vertCtrl.hasClients ? s._vertCtrl.offset : _AccessLevelsPageState._savedVertOffset,
    );
  }
}

class _AccessDiskCache {
  static Future<File> _file() async {
    final dir = await getApplicationSupportDirectory();
    return File('${dir.path}/${_AccessLevelsPageState._diskFileName}');
  }

  static Future<_AccessSnapshot?> load() async {
    try {
      final f = await _file();
      if (!await f.exists()) return null;
      final txt = await f.readAsString();
      if (txt.trim().isEmpty) return null;
      final json = jsonDecode(txt) as Map<String, dynamic>;
      return _AccessSnapshot.fromJson(json);
    } catch (_) {
      return null;
    }
  }

  static Future<void> save(_AccessSnapshot snap) async {
    try {
      final f = await _file();
      await f.create(recursive: true);
      await f.writeAsString(jsonEncode(snap.toJson()), flush: true);
    } catch (_) {
      // ignore write failures
    }
  }
}

// ====================== COOKIE-AUTH CLIENT (no hardcoded creds) ======================
class _AccessClient {
  static const String _base = 'https://dev.api.change-networks.com/api/v1';
  final Dio _dio;

  _AccessClient({required String cookie})
      : _dio = Dio(BaseOptions(
    baseUrl: _base,
    headers: {
      HttpHeaders.contentTypeHeader: 'application/json',
      'Cookie': cookie,
    },
    validateStatus: (s) => s != null && s >= 200 && s < 500,
  ));

  // --- Access reading ---
  Future<String> fetchAccessRawUpper({required String key}) async {
    final res = await _dio.get('/admin/me');
    final map = (res.data is Map) ? res.data as Map : const {};
    final data = (map['data'] ?? {}) as Map<String, dynamic>;
    final access = (data['access'] ?? {}) as Map<String, dynamic>;
    final raw = '${access[key] ?? ''}';
    return raw; // keep original case; parser normalizes
  }

  // --- Fetchers (Users / Customers / Depts) ---
  Future<List<UserAccess>> getUsers() async {
    final List<UserAccess> all = [];
    String? nextCursor;
    int page = 1;
    bool safetyStop = false;

    while (!safetyStop) {
      final query = <String, dynamic>{
        'limit': 1000,
        if (nextCursor != null) 'cursor': nextCursor,
        'page': page,
      };

      final res = await _dio.get('/access/user', queryParameters: query);

      final rawList = (res.data is Map && res.data['data'] is List)
          ? (res.data['data'] as List<dynamic>)
          : const <dynamic>[];

      final batch = rawList
          .map((e) => UserAccess.fromJson(e as Map<String, dynamic>))
          .toList();
      all.addAll(batch);

      final hasMore = (res.data is Map) &&
          ((res.data['nextPage'] == true) ||
              (res.data['hasMore'] == true) ||
              ((res.data['meta']?['hasMore']) == true));

      nextCursor = (res.data is Map)
          ? (res.data['nextCursor'] ?? res.data['cursor'] ?? res.data['next'])
          : null;

      if (!hasMore && nextCursor == null) {
        if (batch.length < 1000) safetyStop = true;
      }
      if (!safetyStop && nextCursor == null) {
        page++;
        if (batch.isEmpty && page > 2) safetyStop = true;
      }
    }

    all.sort((a, b) => a.id.compareTo(b.id));
    return all;
  }

  Future<List<UserAccess>> getCustomers({String? search}) async {
    final List<UserAccess> all = [];
    int page = 1;
    bool stop = false;

    while (!stop) {
      final query = <String, dynamic>{
        'designation': 'customer',
        'limit': 1000,
        'page': page,
        if (search != null && search.trim().isNotEmpty) 'search': search.trim(),
      };

      final res = await _dio.get('/access/user', queryParameters: query);

      final rawList = (res.data is Map && res.data['data'] is List)
          ? (res.data['data'] as List<dynamic>)
          : const <dynamic>[];

      final batch = rawList
          .map((e) => UserAccess.fromJson(e as Map<String, dynamic>))
          .toList();
      all.addAll(batch);

      if (batch.length < 1000) stop = true;
      page++;
      if (batch.isEmpty && page > 2) stop = true;
    }

    all.sort((a, b) => a.id.compareTo(b.id));
    return all;
  }

  Future<List<DepartmentAccess>> getDepartments() async {
    final List<DepartmentAccess> all = [];
    String? nextCursor;
    int page = 1;
    bool safetyStop = false;

    while (!safetyStop) {
      final query = <String, dynamic>{
        'limit': 1000,
        if (nextCursor != null) 'cursor': nextCursor,
        'page': page,
      };

      final res = await _dio.get('/accesslevel/department', queryParameters: query);

      final rawList = (res.data is Map && res.data['data'] is List)
          ? (res.data['data'] as List<dynamic>)
          : const <dynamic>[];

      final batch = rawList
          .map((e) => DepartmentAccess.fromJson(e as Map<String, dynamic>))
          .toList();
      all.addAll(batch);

      final hasMore = (res.data is Map) &&
          ((res.data['nextPage'] == true) ||
              (res.data['hasMore'] == true) ||
              ((res.data['meta']?['hasMore']) == true));

      nextCursor = (res.data is Map)
          ? (res.data['nextCursor'] ?? res.data['cursor'] ?? res.data['next'])
          : null;

      if (!hasMore && nextCursor == null) {
        if (batch.length < 1000) safetyStop = true;
      }
      if (!safetyStop && nextCursor == null) {
        page++;
        if (batch.isEmpty && page > 2) safetyStop = true;
      }
    }

    all.sort((a, b) => a.id.compareTo(b.id));
    return all;
  }

  // --- Updates ---
  Future<void> updateUserAccess(UpdateAccessBody body) async {
    final res = await _dio.post('/access/update-user', data: body.toJson());
    final ok = (res.data is Map) && (res.data['success'] == true);
    if (!ok) {
      final msg = (res.data is Map ? (res.data['message'] ?? 'Update failed') : 'Update failed');
      throw DioException(
        requestOptions: res.requestOptions,
        response: res,
        error: msg,
        type: DioExceptionType.badResponse,
      );
    }
  }

  Future<void> updateDepartmentAccess(UpdateAccessBody body) async {
    final res = await _dio.post('/accesslevel/update-department', data: body.toJson());
    final ok = (res.data is Map) && (res.data['success'] == true);
    if (!ok) {
      final msg = (res.data is Map ? (res.data['message'] ?? 'Update failed') : 'Update failed');
      throw DioException(
        requestOptions: res.requestOptions,
        response: res,
        error: msg,
        type: DioExceptionType.badResponse,
      );
    }
  }
}

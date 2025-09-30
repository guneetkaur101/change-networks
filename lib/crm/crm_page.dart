// lib/crm/crm_page.dart
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:clipboard/clipboard.dart';
import 'package:dio/dio.dart' show CancelToken;
import 'package:file_picker/file_picker.dart';
import 'package:file_saver/file_saver.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';


import '../providers/auth_provider.dart';
import 'crm_api.dart';
import 'dialogs/add_customer_dialog.dart';
import 'dialogs/edit_customer_dialog.dart';

// ====================== UI TOKENS ======================
const _primary = Color(0xFF0B63F6);
const _text = Color(0xFF0F172A);
const _muted = Color(0xFF6B7280);
const _border = Color(0xFFE6EAF5);
const _rowLine = Color(0xFFE5E7EB);

// Pills
const _pillGreenBg = Color(0xFFE8F5E9);
const _pillGreenBorder = Color(0xFF81C784);
const _pillGreenText = Color(0xFF2E7D32);

const _pillRedBg = Color(0xFFFDEAEA);
const _pillRedBorder = Color(0xFFE57373);
const _pillRedText = Color(0xFFB71C1C);

// ====================== ACCESS ======================
enum _CrmAccess { loading, na, view, edit }

_CrmAccess _mapAccessRaw(String? raw) {
  final s = (raw ?? '').toUpperCase();
  if (s.contains('ACCESS=NA')) return _CrmAccess.na;
  if (s.contains('ACCESS=EV')) return _CrmAccess.edit;
  if (s.contains('ACCESS=V')) return _CrmAccess.view;
  return _CrmAccess.view;
}

const _prefsKeyAccess = 'crm:access_last';

// ====================== RUNTIME MEMORY CACHE ======================
class _CrmMemory {
  static final _CrmMemory _i = _CrmMemory._();
  _CrmMemory._();
  factory _CrmMemory.instance() => _i;

  // Data caches
  List<Customer> cacheAll = [];
  List<Customer> cacheLocked = [];
  Map<String, List<Customer>> cachePartnerUnlocked = {
    'PO': [],
    'Quoted': [],
    'Prospects': [],
    'VIP': [],
    'Other': [],
    'Invalid': [],
    'DNC': [],
  };

  // Flags
  bool readyAll = false;
  bool readyLocked = false;
  Map<String, bool> readyPartner = {
    'PO': false,
    'Quoted': false,
    'Prospects': false,
    'VIP': false,
    'Other': false,
    'Invalid': false,
    'DNC': false,
  };

  bool lockedFetched = false;
  bool lockedPrefetching = false;

  // AMs
  List<AmUser> ams = [];
  Map<String, String> amIdToName = {};

  // UI state
  String chip = 'All';
  String search = '';
  Set<String> selectedIds = {};
  int loadedCount = 0;

  // Scroll offsets
  double hOffset = 0.0;
  double vOffset = 0.0;

  // Sync bookkeeping
  bool loggedIn = false;
  DateTime? lastSyncAt;
  bool syncing = false;

  bool get hasAnyData =>
      cacheAll.isNotEmpty ||
          cacheLocked.isNotEmpty ||
          cachePartnerUnlocked.values.any((l) => l.isNotEmpty);

  Duration get age =>
      lastSyncAt == null ? const Duration(days: 999) : DateTime.now().difference(lastSyncAt!);

  void saveFrom(_CrmPageState s) {
    cacheAll = List<Customer>.from(s._cacheAll);
    cacheLocked = List<Customer>.from(s._cacheLocked);
    cachePartnerUnlocked = {
      for (final e in s._cachePartnerUnlocked.entries) e.key: List<Customer>.from(e.value)
    };

    readyAll = s._readyAll;
    readyLocked = s._readyLocked;
    readyPartner = {for (final e in s._readyPartner.entries) e.key: e.value};

    lockedFetched = s._lockedFetched;
    lockedPrefetching = s._lockedPrefetching;

    ams = List<AmUser>.from(s._ams);
    amIdToName = Map<String, String>.from(s._amIdToName);

    chip = s._chip;
    search = s._searchCtl.text;
    selectedIds = Set<String>.from(s._selectedIds);
    loadedCount = s._loadedCount;

    hOffset = s._hBodyCtrl.hasClients ? s._hBodyCtrl.offset : hOffset;
    vOffset = s._vListCtrl.hasClients ? s._vListCtrl.offset : vOffset;

    loggedIn = s._memoryLoggedIn;
    lastSyncAt = s._memoryLastSyncAt;
  }

  void hydrateInto(_CrmPageState s) {
    s._ams = List<AmUser>.from(ams);
    s._amIdToName = Map<String, String>.from(amIdToName);

    s._cacheAll = List<Customer>.from(cacheAll);
    s._cacheLocked = List<Customer>.from(cacheLocked);
    s._cachePartnerUnlocked = {
      for (final e in cachePartnerUnlocked.entries) e.key: List<Customer>.from(e.value)
    };

    s._readyAll = readyAll;
    s._readyLocked = readyLocked;
    s._readyPartner = {for (final e in readyPartner.entries) e.key: e.value};

    s._lockedFetched = lockedFetched;
    s._lockedPrefetching = lockedPrefetching;

    s._chip = chip;
    s._searchCtl.text = search;
    s._selectedIds
      ..clear()
      ..addAll(selectedIds);
    s._loadedCount = loadedCount;

    s._initialHOffset = hOffset;
    s._initialVOffset = vOffset;

    s._memoryLoggedIn = loggedIn;
    s._memoryLastSyncAt = lastSyncAt;
  }

  void clear() {
    cacheAll.clear();
    cacheLocked.clear();
    for (final k in cachePartnerUnlocked.keys) {
      cachePartnerUnlocked[k] = [];
    }
    readyAll = readyLocked = false;
    readyPartner.updateAll((key, value) => false);
    lockedFetched = false;
    lockedPrefetching = false;
    ams.clear();
    amIdToName.clear();
    chip = 'All';
    search = '';
    selectedIds.clear();
    loadedCount = 0;
    hOffset = 0;
    vOffset = 0;
    loggedIn = false;
    lastSyncAt = null;
    syncing = false;
  }
}

// ====================== DISK CACHE ======================
const Duration _diskTtl = Duration(hours: 12);
const String _diskFileName = 'crm_cache_v1.json';

class _CrmSnapshot {
  final DateTime savedAt;
  final List<Map<String, dynamic>> all;
  final List<Map<String, dynamic>> locked;
  final Map<String, List<Map<String, dynamic>>> partner;
  final Map<String, String> amIdToName;
  final String chip;
  final String search;
  final List<String> selectedIds;

  _CrmSnapshot({
    required this.savedAt,
    required this.all,
    required this.locked,
    required this.partner,
    required this.amIdToName,
    required this.chip,
    required this.search,
    required this.selectedIds,
  });

  bool isFresh(Duration ttl) => DateTime.now().difference(savedAt) < ttl;

  Map<String, dynamic> toJson() => {
    'savedAt': savedAt.millisecondsSinceEpoch,
    'all': all,
    'locked': locked,
    'partner': partner,
    'amIdToName': amIdToName,
    'chip': chip,
    'search': search,
    'selectedIds': selectedIds,
  };

  static _CrmSnapshot fromJson(Map<String, dynamic> m) => _CrmSnapshot(
    savedAt: DateTime.fromMillisecondsSinceEpoch((m['savedAt'] as num).toInt()),
    all: (m['all'] as List).cast<Map>().map((e) => e.cast<String, dynamic>()).toList(),
    locked: (m['locked'] as List).cast<Map>().map((e) => e.cast<String, dynamic>()).toList(),
    partner: (m['partner'] as Map).map((k, v) => MapEntry(
        k.toString(),
        (v as List).cast<Map>().map((e) => e.cast<String, dynamic>()).toList())),
    amIdToName: (m['amIdToName'] as Map).map((k, v) => MapEntry(k.toString(), v.toString())),
    chip: m['chip']?.toString() ?? 'All',
    search: m['search']?.toString() ?? '',
    selectedIds: (m['selectedIds'] as List).map((e) => e.toString()).toList(),
  );

  static _CrmSnapshot fromState(_CrmPageState s) {
    Map<String, dynamic> cToMap(Customer c) => {
      'id': c.id,
      'companyName': c.companyName,
      'email': c.email,
      'partnerType': c.partnerType,
      'amId': c.amId,
      'amName': c.amName,
      'createdAt': c.createdAt?.millisecondsSinceEpoch,
      'status': c.status,
      'lockedAt': c.lockedAt?.millisecondsSinceEpoch,
      'fullName': c.fullName,
    };

    Map<String, List<Map<String, dynamic>>> partner = {
      for (final e in s._cachePartnerUnlocked.entries) e.key: e.value.map(cToMap).toList()
    };

    return _CrmSnapshot(
      savedAt: DateTime.now(),
      all: s._cacheAll.map(cToMap).toList(),
      locked: s._cacheLocked.map(cToMap).toList(),
      partner: partner,
      amIdToName: Map<String, String>.from(s._amIdToName),
      chip: s._chip,
      search: s._searchCtl.text,
      selectedIds: s._selectedIds.toList(),
    );
  }
}

class _CrmDiskCache {
  static Future<File> _file() async {
    final dir = await getApplicationSupportDirectory();
    return File('${dir.path}/$_diskFileName');
  }

  static Future<_CrmSnapshot?> load() async {
    try {
      final f = await _file();
      if (!await f.exists()) return null;
      final txt = await f.readAsString();
      if (txt.trim().isEmpty) return null;
      final json = jsonDecode(txt) as Map<String, dynamic>;
      return _CrmSnapshot.fromJson(json);
    } catch (_) {
      return null;
    }
  }

  static Future<void> save(_CrmSnapshot snap) async {
    try {
      final f = await _file();
      await f.create(recursive: true);
      await f.writeAsString(jsonEncode(snap.toJson()), flush: true);
    } catch (_) {
      // ignore write failures
    }
  }
}

// ====================== PAGE ======================
class CrmPage extends StatefulWidget {
  const CrmPage({super.key});
  @override
  State<CrmPage> createState() => _CrmPageState();
}

class _CrmPageState extends State<CrmPage> with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  // ==== API/Auth (cookie-driven)
  CrmApi _api = CrmApi();
  String? _cookieSeen;

  // Access (instant)
  _CrmAccess _access = _CrmAccess.loading;
  Timer? _accessPollTimer;

  // ==== UI state
  final _searchCtl = TextEditingController();
  Timer? _debounce;

  static const _chips = <String>[
    'All',
    'Locked',
    'PO',
    'Quoted',
    'Prospects',
    'VIP',
    'Other',
    'Invalid',
    'DNC'
  ];
  String _chip = 'All';

  // Current visible rows (filtered)
  List<Customer> _rows = [];

  // ✅ Selection by CUSTOMER ID
  final Set<String> _selectedIds = {};

  // Column visibility (Action is also gated by access)
  final _visible = <String, bool>{
    'checkbox': true,
    'company': true,
    'email': true,
    'partnerType': true,
    'am': true,
    'date': true,
    'status': true,
    'locked': true,
    'action': true,
  };

  // look & feel
  static const double _rowHeight = 54;

  // ===== Background sync (client-side caches)
  bool _syncRunning = false;
  CancelToken? _syncCancel;

  int _syncPage = 1;
  static const int _syncLimit = 400; // big page
  final Set<String> _seen = {};

  // caches
  List<Customer> _cacheAll = [];
  List<Customer> _cacheLocked = [];
  Map<String, List<Customer>> _cachePartnerUnlocked = {
    'PO': [],
    'Quoted': [],
    'Prospects': [],
    'VIP': [],
    'Other': [],
    'Invalid': [],
    'DNC': [],
  };

  // ready flags
  bool _readyAll = false;
  bool _readyLocked = false;
  Map<String, bool> _readyPartner = {
    'PO': false,
    'Quoted': false,
    'Prospects': false,
    'VIP': false,
    'Other': false,
    'Invalid': false,
    'DNC': false,
  };

  int _loadedCount = 0; // for banner

  // AMs
  List<AmUser> _ams = [];
  Map<String, String> _amIdToName = {};

  // locked lazy flags
  bool _lockedFetched = false;
  bool _lockedPrefetching = false;

  // periodic auto-refresh
  Timer? _autoRefreshTimer;

  // scroll sync (header <-> body)
  final ScrollController _hHeaderCtrl = ScrollController();
  final ScrollController _hBodyCtrl = ScrollController();
  final ScrollController _vListCtrl = ScrollController();

  double _initialHOffset = 0.0;
  double _initialVOffset = 0.0;

  // Import progress
  bool _importing = false;
  int _importDone = 0;
  int _importTotal = 0;
  int _importRowNo = 0;

  // Memory login marker
  bool _memoryLoggedIn = false;
  DateTime? _memoryLastSyncAt;

  // Disk-cache bookkeeping
  Timer? _diskSaveDebounce;
  bool _hydratedFromDisk = false;

  // ===== helpers =====
  bool _allVisibleSelected() => _rows.isNotEmpty && _rows.every((c) => _selectedIds.contains(c.id));

  void _toggleSelectVisible() {
    final makeAll = !_allVisibleSelected();
    setState(() {
      if (makeAll) {
        _selectedIds.addAll(_rows.map((c) => c.id));
      } else {
        for (final c in _rows) {
          _selectedIds.remove(c.id);
        }
      }
    });
    _CrmMemory.instance().saveFrom(this);
    _persistToDiskDebounced();
  }

  List<Customer> _selectedRows() => _rows.where((c) => _selectedIds.contains(c.id)).toList();

  void _snack(String msg, {bool error = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg),
        backgroundColor: error ? const Color(0xFFFF4A5B) : _primary,
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  bool _isLocked(Customer c) => c.status.trim() == 'Locked';

  String _fmtDate(DateTime? dt) {
    if (dt == null) return '-';
    const m = [
      'January',
      'February',
      'March',
      'April',
      'May',
      'June',
      'July',
      'August',
      'September',
      'October',
      'November',
      'December'
    ];
    return '${dt.day} ${m[dt.month - 1]} ${dt.year}';
  }

  // ================== INIT / DISPOSE ==================
  @override
  void initState() {
    super.initState();

    // Sync header scroll with body scroll
    _hBodyCtrl.addListener(() {
      if (_hHeaderCtrl.hasClients) {
        _hHeaderCtrl.jumpTo(_hBodyCtrl.offset);
      }
      _CrmMemory.instance().hOffset = _hBodyCtrl.offset;
    });
    _vListCtrl.addListener(() {
      _CrmMemory.instance().vOffset = _vListCtrl.offset;
    });

    // Debounced search
    _searchCtl.addListener(() {
      _debounce?.cancel();
      _debounce = Timer(const Duration(milliseconds: 250), () {
        _applyCurrentFilter();
        _CrmMemory.instance().saveFrom(this);
        _persistToDiskDebounced();
      });
    });

    _boot();
  }

  Future<void> _boot() async {
    // 0) Load last-known access fast from prefs
    final sp = await SharedPreferences.getInstance();
    final lastAccess = sp.getString(_prefsKeyAccess);
    if (lastAccess != null && _access == _CrmAccess.loading) {
      setState(() => _access = _mapAccessRaw(lastAccess));
      // Instantly reflect Action column
      _visible['action'] = _access == _CrmAccess.edit;
    }

    // 1) Memory cache
    final mem = _CrmMemory.instance();
    if (mem.hasAnyData) {
      mem.hydrateInto(this);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_hBodyCtrl.hasClients && _initialHOffset > 0) {
          _hBodyCtrl.jumpTo(_initialHOffset);
        }
        if (_vListCtrl.hasClients && _initialVOffset > 0) {
          _vListCtrl.jumpTo(_initialVOffset);
        }
      });
      _applyCurrentFilter();
    } else {
      // 2) Disk cache
      final snap = await _CrmDiskCache.load();
      if (snap != null && snap.isFresh(_diskTtl)) {
        _hydrateFromSnapshot(snap);
        _applyCurrentFilter();
        _hydratedFromDisk = true;
      }
    }

    // periodic auto-refresh (only if logged in)
    _autoRefreshTimer = Timer.periodic(const Duration(seconds: 60), (_) async {
      if (!mounted) return;
      if (_memoryLoggedIn) {
        await _lightRefresh();
      }
    });
  }

  void _hydrateFromSnapshot(_CrmSnapshot snap) {
    Customer mapToCustomer(Map<String, dynamic> m) {
      try {
        return Customer.fromJson(m);
      } catch (_) {
        // Fallback if API model differs slightly: provide the known fields
        return Customer(
          id: m['id']?.toString() ?? '',
          companyName: m['companyName']?.toString() ?? '',
          email: m['email']?.toString() ?? '',
          partnerType: m['partnerType']?.toString() ?? '',
          amId: (m['amId']?.toString().isEmpty ?? true) ? null : m['amId']?.toString(),
          amName: (m['amName']?.toString().isEmpty ?? true) ? null : m['amName']?.toString(),
          createdAt: (m['createdAt'] == null)
              ? null
              : DateTime.fromMillisecondsSinceEpoch((m['createdAt'] as num).toInt()),
          status: m['status']?.toString() ?? '',
          lockedAt: (m['lockedAt'] == null)
              ? null
              : DateTime.fromMillisecondsSinceEpoch((m['lockedAt'] as num).toInt()),
          fullName: (m['fullName']?.toString() ?? m['companyName']?.toString() ?? ''),
        );
      }
    }

    _cacheAll = snap.all.map(mapToCustomer).toList();
    _cacheLocked = snap.locked.map(mapToCustomer).toList();
    _cachePartnerUnlocked = {
      for (final e in snap.partner.entries) e.key: e.value.map(mapToCustomer).toList()
    };

    _readyAll = _cacheAll.isNotEmpty;
    _readyLocked = _cacheLocked.isNotEmpty;
    for (final k in _cachePartnerUnlocked.keys) {
      _readyPartner[k] = _cachePartnerUnlocked[k]!.isNotEmpty;
    }

    _amIdToName = Map<String, String>.from(snap.amIdToName);

    _chip = snap.chip;
    _searchCtl.text = snap.search;
    _selectedIds
      ..clear()
      ..addAll(snap.selectedIds);

    _memoryLastSyncAt = snap.savedAt;

    // mirror into runtime memory for the session
    _CrmMemory.instance().saveFrom(this);
  }

  void _persistToDiskDebounced() {
    _diskSaveDebounce?.cancel();
    _diskSaveDebounce = Timer(const Duration(milliseconds: 300), () async {
      final snap = _CrmSnapshot.fromState(this);
      await _CrmDiskCache.save(snap);
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();

    final auth = context.watch<AuthProvider>();
    final cookie = auth.cookie;
    final loggedIn = auth.isLoggedIn && cookie != null && cookie is String && cookie.isNotEmpty;

    // Update access instantly from provider.me if available
    try {
      final me = (auth as dynamic).me;
      if (me != null && me is Map && me['access'] is Map) {
        final String raw = ((me['access'] as Map)['customerList'] ?? '').toString();
        if (raw.isNotEmpty) {
          _applyAccessRaw(raw, persist: true);
        }
      }
    } catch (_) {
      // ignore
    }

    if (!loggedIn) {
      // stop everything
      _cookieSeen = null;
      _api.updateCookie(null);
      _memoryLoggedIn = false;
      _stopBackgroundSync();
      _accessPollTimer?.cancel();
      setState(() {
        _access = _CrmAccess.loading;
      });
      return;
    }

    if (cookie != _cookieSeen) {
      _cookieSeen = cookie;
      _api.updateCookie(cookie);
      _memoryLoggedIn = true;

      // Quick AMs (for AM column) — do not block UI
      if (_ams.isEmpty) {
        _api.getSalesAms().then((list) {
          _ams = list;
          _amIdToName = {for (final a in _ams) a.id: a.name};
          if (mounted) {
            _applyCurrentFilter(); // refresh AM column instantly
            _CrmMemory.instance().saveFrom(this);
            _persistToDiskDebounced();
          }
        });
      }

      // If we have no in-memory data and no disk cache, start sync
      if (!_CrmMemory.instance().hasAnyData && !_hydratedFromDisk) {
        unawaited(sync());
      } else {
        unawaited(_lightRefresh());
      }

      // Start a lightweight access poll (fast detection if provider doesn't push)
      _accessPollTimer?.cancel();
      _accessPollTimer = Timer.periodic(const Duration(seconds: 5), (_) => _checkAccessOnce());
      _checkAccessOnce(); // also fire once immediately
    }
  }

  Future<void> _checkAccessOnce() async {
    try {
      final raw = await _api.getAccessCustomerListRaw();
      if (raw != null && raw.isNotEmpty) {
        _applyAccessRaw(raw, persist: true);
      }
    } catch (_) {
      // ignore polling failures
    }
  }

  void _applyAccessRaw(String raw, {bool persist = false}) async {
    final mode = _mapAccessRaw(raw);
    if (mode == _access) return;
    setState(() {
      _access = mode;
      // Toggle action column instantly
      _visible['action'] = _access == _CrmAccess.edit;
    });
    if (persist) {
      final sp = await SharedPreferences.getInstance();
      await sp.setString(_prefsKeyAccess, raw);
    }
  }

  @override
  void dispose() {
    _searchCtl.dispose();
    _debounce?.cancel();
    _stopBackgroundSync();
    _autoRefreshTimer?.cancel();
    _accessPollTimer?.cancel();

    _CrmMemory.instance().saveFrom(this);
    _persistToDiskDebounced();

    _hHeaderCtrl.dispose();
    _hBodyCtrl.dispose();
    _vListCtrl.dispose();
    super.dispose();
  }

  // ===== background sync
  Future<void> sync() async {
    if (_syncRunning) return;
    _syncRunning = true;
    _CrmMemory.instance().syncing = true;
    _syncCancel = CancelToken();

    _syncPage = 1;
    _loadedCount = 0;
    _seen.clear();
    _cacheAll = [];
    for (final k in _cachePartnerUnlocked.keys) {
      _cachePartnerUnlocked[k] = [];
      _readyPartner[k] = false;
    }
    _readyAll = false;

    try {
      while (true) {
        if (_syncCancel?.isCancelled == true) break;

        final batch =
        await _api.getCustomers(page: _syncPage, limit: _syncLimit, cancelToken: _syncCancel);
        if (batch.isEmpty) break;

        int added = 0;
        for (final c in batch) {
          if (_seen.add(c.id)) {
            _cacheAll.add(c);
            added++;
            if (!_isLocked(c) && _cachePartnerUnlocked.containsKey(c.partnerType)) {
              _cachePartnerUnlocked[c.partnerType]!.add(c);
            }
          }
        }
        _loadedCount += added;

        if (!_readyAll && _cacheAll.isNotEmpty) _readyAll = true;
        for (final k in _cachePartnerUnlocked.keys) {
          if (!_readyPartner[k]! && _cachePartnerUnlocked[k]!.isNotEmpty) {
            _readyPartner[k] = true;
          }
        }

        if (mounted) {
          _applyCurrentFilter();
          _CrmMemory.instance().saveFrom(this);
        }

        if (batch.length < _syncLimit) break;
        _syncPage++;
      }

      _readyAll = true;
      _memoryLastSyncAt = DateTime.now();
      _CrmMemory.instance().lastSyncAt = _memoryLastSyncAt;
      if (mounted) {
        _applyCurrentFilter();
        _CrmMemory.instance().saveFrom(this);
      }
      _persistToDiskDebounced();
    } finally {
      _syncRunning = false;
      _CrmMemory.instance().syncing = false;
    }
  }

  Future<void> _lightRefresh() async {
    try {
      final batch = await _api.getCustomers(page: 1, limit: 400);
      final ids = <String>{};
      final List<Customer> head = [];
      for (final c in batch) {
        if (ids.add(c.id)) head.add(c);
      }
      _cacheAll = head;
      for (final k in _cachePartnerUnlocked.keys) {
        _cachePartnerUnlocked[k] =
            _cacheAll.where((c) => c.partnerType == k && !_isLocked(c)).toList();
      }
      if (_chip == 'Locked' && _lockedFetched) {
        final lockedHead = await _api.getLockedCustomersFast(limit: 1000);
        _cacheLocked = lockedHead;
      }
      _memoryLastSyncAt = DateTime.now();
      if (mounted) {
        _applyCurrentFilter();
        _CrmMemory.instance().saveFrom(this);
      }
      _persistToDiskDebounced();
    } catch (_) {
      // ignore
    }
  }

  void _stopBackgroundSync() {
    try {
      _syncCancel?.cancel();
    } catch (_) {}
    _syncRunning = false;
  }

  Future<void> _ensureLockedLoaded() async {
    if (_lockedFetched) return;
    setState(() => _readyLocked = false);
    final first = await _api.getLockedCustomersFast(limit: 1000);
    _cacheLocked = first;
    _lockedFetched = true;
    setState(() => _readyLocked = true);
    _applyCurrentFilter();
    _persistToDiskDebounced();
    if (!_lockedPrefetching) {
      _lockedPrefetching = true;
      _api.prefetchLockedRemaining(limit: 1000).then((rest) {
        if (rest.isNotEmpty) {
          final ids = _cacheLocked.map((e) => e.id).toSet();
          for (final c in rest) {
            if (ids.add(c.id)) _cacheLocked.add(c);
          }
          if (mounted && _chip == 'Locked') _applyCurrentFilter();
          _persistToDiskDebounced();
        }
        _CrmMemory.instance().saveFrom(this);
      }).whenComplete(() => _lockedPrefetching = false);
    } else {
      _CrmMemory.instance().saveFrom(this);
    }
  }

  Future<void> _ensurePartnerLoaded(String partnerType) async {
    if (!_cachePartnerUnlocked.containsKey(partnerType)) return;
    if (_readyPartner[partnerType] == true && _cachePartnerUnlocked[partnerType]!.isNotEmpty) {
      return;
    }

    setState(() {
      _readyPartner[partnerType] = false;
    });
    final fast = await _api.getCustomers(partnerType: partnerType, page: 1, limit: 1200);
    _cachePartnerUnlocked[partnerType] = fast.where((c) => !_isLocked(c)).toList();
    setState(() {
      _readyPartner[partnerType] = true;
    });
    _applyCurrentFilter();
    _CrmMemory.instance().saveFrom(this);
    _persistToDiskDebounced();
  }

  // ===== filter
  void _applyCurrentFilter() {
    final q = _searchCtl.text.trim().toLowerCase();

    List<Customer> base;
    if (_chip == 'All') {
      base = _cacheAll;
    } else if (_chip == 'Locked') {
      base = _cacheLocked;
    } else {
      if (_readyPartner[_chip] != true) _ensurePartnerLoaded(_chip);
      base = _cachePartnerUnlocked[_chip] ?? [];
    }

    final filtered = (q.isEmpty)
        ? base
        : base.where((c) {
      final amDisplay = _amIdToName[c.amId ?? ''] ?? (c.amName ?? '');
      return c.companyName.toLowerCase().contains(q) ||
          c.email.toLowerCase().contains(q) ||
          amDisplay.toLowerCase().contains(q) ||
          c.partnerType.toLowerCase().contains(q);
    }).toList();

    setState(() {
      _rows = filtered;
      final visibleIds = _rows.map((c) => c.id).toSet();
      _selectedIds.removeWhere((id) => !visibleIds.contains(id));
    });
  }

  // ===== copy/export — selected only (MATCH YOUR SHEET FORMAT)
  Future<void> _copySelectedToClipboard() async {
    final sel = _selectedRows();
    if (sel.isEmpty) {
      _snack('Select at least one row');
      return;
    }

    final lines = <String>[];
    // Header: must match the Excel sample exactly
    lines.add([
      'AM',
      'Email ID',
      'Secondary Emails',
      'Status',
      'Mobile #',
      'Whatsapp',
      'Country',
      'State',
      'City',
      'Full Name',
      'Company Name',
    ].join('\t'));

    for (final c in sel) {
      final amText = _amIdToName[c.amId ?? ''] ?? (c.amName ?? '-');

      final emailId = c.email;
      final secondaryEmails = c.secondaryEmail ?? '';
      // In the sample, Status shows the partner bucket like Prospects/PO/Quoted.
      final statusText =
      (c.partnerType.isNotEmpty) ? c.partnerType : (c.status.isNotEmpty ? c.status : '-');
      final mobile = c.mobile ?? '';
      final whatsapp = c.whatsapp ?? '';
      final country = c.country ?? '';
      final state = c.state ?? '';
      final city = c.city ?? '';
      final fullName = (c.fullName.isNotEmpty ? c.fullName : '-');
      final companyName = c.companyName;

      lines.add([
        amText,
        emailId,
        secondaryEmails,
        statusText,
        mobile,
        whatsapp,
        country,
        state,
        city,
        fullName,
        companyName,
      ].join('\t'));
    }
    await FlutterClipboard.copy(lines.join('\n'));
    _snack('Copied ${sel.length} row(s) to clipboard');
  }

  Future<void> _exportSelectedCsv() async {
    final sel = _selectedRows();
    if (sel.isEmpty) {
      _snack('Select at least one row');
      return;
    }

    String esc(String s) =>
        (s.contains(',') || s.contains('"') || s.contains('\n')) ? '"${s.replaceAll('"', '""')}"' : s;

    final rows = <String>[];
    // Header: must match the Excel sample exactly
    rows.add([
      'AM',
      'Email ID',
      'Secondary Emails',
      'Status',
      'Mobile #',
      'Whatsapp',
      'Country',
      'State',
      'City',
      'Full Name',
      'Company Name',
    ].map(esc).join(','));

    for (final c in sel) {
      final amText = _amIdToName[c.amId ?? ''] ?? (c.amName ?? '-');

      final emailId = c.email;
      final secondaryEmails = c.secondaryEmail ?? '';
      final statusText =
      (c.partnerType.isNotEmpty) ? c.partnerType : (c.status.isNotEmpty ? c.status : '-');
      final mobile = c.mobile ?? '';
      final whatsapp = c.whatsapp ?? '';
      final country = c.country ?? '';
      final state = c.state ?? '';
      final city = c.city ?? '';
      final fullName = (c.fullName.isNotEmpty ? c.fullName : '-');
      final companyName = c.companyName;

      rows.add([
        esc(amText),
        esc(emailId),
        esc(secondaryEmails),
        esc(statusText),
        esc(mobile),
        esc(whatsapp),
        esc(country),
        esc(state),
        esc(city),
        esc(fullName),
        esc(companyName),
      ].join(','));
    }

    await FileSaver.instance.saveFile(
      name: 'customers_${_chip.toLowerCase()}_selected.csv',
      bytes: Uint8List.fromList(rows.join('\n').codeUnits),
      ext: 'csv',
      mimeType: MimeType.csv,
    );
    _snack('Exported ${sel.length} row(s)');
  }

  // ===== add/edit/lock/unlock
  Future<void> _pickAndUploadFile() async {
    final res = await FilePicker.platform.pickFiles(
      allowMultiple: false,
      withData: false,
      type: FileType.custom,
      allowedExtensions: ['xlsx', 'csv'],
    );
    if (res == null || res.files.isEmpty) return;
    final path = res.files.single.path;
    if (path == null) return;

    // progress UI
    _importDone = 0;
    _importTotal = 0;
    _importRowNo = 0;
    _importing = true;
    _showImportDialog();

    try {
      final summary = await _api.importCustomersFromFile(
        File(path),
        onProgress: (done, total, rowNo) {
          _importDone = done;
          _importTotal = total;
          _importRowNo = rowNo;
          if (mounted) setState(() {});
        },
      );

      _snack(
          'Imported: ${summary.added} added, ${summary.skipped} skipped, ${summary.failed} failed (total ${summary.totalRows}).');
      if (summary.errors.isNotEmpty) _snack('First issue: ${summary.errors.first}', error: true);
      await _lightRefresh();
    } catch (e) {
      _snack('Import failed', error: true);
    } finally {
      _importing = false;
      if (mounted) Navigator.of(context, rootNavigator: true).maybePop();
    }
  }

  void _showImportDialog() {
    showDialog(
      barrierDismissible: false,
      context: context,
      builder: (ctx) => Dialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        child: StatefulBuilder(
          builder: (ctx, setSB) {
            final total = _importTotal;
            final done = _importDone;
            final pct = (total > 0) ? (done / total).clamp(0.0, 1.0) : 0.0;
            final rowText =
            (total == 0) ? 'Parsing file…' : 'Row $_importRowNo • $done / $total processed';
            return Padding(
              padding: const EdgeInsets.all(20),
              child: SizedBox(
                width: 440,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text('Importing Customers',
                        style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
                    const SizedBox(height: 10),
                    LinearProgressIndicator(value: total == 0 ? null : pct),
                    const SizedBox(height: 10),
                    Text(rowText),
                    const SizedBox(height: 6),
                    const Text('Please keep this window open until finished.',
                        style: TextStyle(fontSize: 12, color: Colors.black54)),
                    const SizedBox(height: 10),
                    Tooltip(
                      message: 'Cancel is disabled during import to prevent partial uploads.',
                      child: TextButton.icon(
                          onPressed: null, icon: const Icon(Icons.cancel), label: const Text('Cancel (disabled)')),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  Future<void> _openRowActionMenu(Customer c) async {
    final isLocked = _isLocked(c);
    final action = await showMenu<String>(
      context: context,
      position: const RelativeRect.fromLTRB(1000, 200, 32, 0),
      items: [
        const PopupMenuItem(value: 'edit', child: Text('Edit')),
        PopupMenuItem(value: isLocked ? 'unlock' : 'lock', child: Text(isLocked ? 'Unlock customer' : 'Lock customer')),
      ],
    );
    if (action == null) return;

    if (action == 'edit') {
      try {
        final full = await _api.getCustomerById(c.id);
        if (!mounted) return;
        _openEditDialog(full);
      } catch (_) {
        _snack('Failed to load customer', error: true);
      }
      return;
    }

    final want = await _confirmLockUnlock(lock: action == 'lock', company: c.companyName);
    if (want != true) return;

    if (action == 'lock') {
      await _doLock(c);
    } else {
      await _doUnlock(c);
    }
  }

  Future<void> _doLock(Customer c) async {
    try {
      final updated = await _api.lockCustomer(id: c.id, customerType: c.partnerType);
      _snack('Customer locked successfully');
      _upsertIntoCaches(updated);
      _applyCurrentFilter();
      _CrmMemory.instance().saveFrom(this);
      _persistToDiskDebounced();
    } catch (_) {
      _snack("Can't lock customer", error: true);
    }
  }

  Future<void> _doUnlock(Customer c) async {
    try {
      final updated = await _api.unlockCustomer(id: c.id, customerType: c.partnerType);
      _snack('Customer unlocked successfully');
      _upsertIntoCaches(updated);
      _applyCurrentFilter();
      _CrmMemory.instance().saveFrom(this);
      _persistToDiskDebounced();
    } catch (_) {
      _snack("Can't unlock customer", error: true);
    }
  }

  void _upsertIntoCaches(Customer updated) {
    _cacheAll.removeWhere((x) => x.id == updated.id);
    _cacheLocked.removeWhere((x) => x.id == updated.id);
    for (final k in _cachePartnerUnlocked.keys) {
      _cachePartnerUnlocked[k]!.removeWhere((x) => x.id == updated.id);
    }
    _cacheAll.add(updated);
    if (_isLocked(updated)) {
      _cacheLocked.add(updated);
    } else {
      final pt = updated.partnerType;
      if (_cachePartnerUnlocked.containsKey(pt)) {
        _cachePartnerUnlocked[pt]!.add(updated);
      }
    }
  }

  Future<bool?> _confirmLockUnlock({required bool lock, required String company}) {
    final title = lock ? 'Lock customer' : 'Unlock customer';
    final msg = 'Do you really want to ${lock ? "Lock" : "Unlock"} "$company"?';
    return showDialog<bool>(
      context: context,
      barrierDismissible: true,
      builder: (ctx) => Dialog(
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
                  border: Border(bottom: BorderSide(color: Color(0xFFE5EAF3), width: .6)),
                ),
                child: Row(children: [
                  Text(title, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16))
                ]),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
                child: Text(msg, style: const TextStyle(fontSize: 16)),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
                child: Row(
                  children: [
                    TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('No')),
                    const Spacer(),
                    FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Yes')),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ----- dialogs
  void _openAddDialog() {
    showDialog(
      context: context,
      barrierDismissible: true,
      builder: (ctx) => AddCustomerDialog(
        ams: _ams,
        onPickFile: _pickAndUploadFile,
        onSubmitForm: (payload) async {
          try {
            await _api.addCustomer(
              email: payload['email'],
              companyName: payload['companyName'],
              amId: payload['amId'],
              fullName: payload['fullName'],
              secondaryEmail: payload['secondaryEmail'],
              country: payload['country'],
              whatsapp: payload['whatsapp'],
              mobile: payload['mobile'],
              state: payload['state'],
              city: payload['city'],
              countryIso2: payload['countryIso2'],
            );
            if (!mounted) return;
            Navigator.of(context).pop();
            _snack('Customer added successfully');
            await _lightRefresh();
          } catch (e) {
            _snack('Save failed', error: true);
          }
        },
      ),
    );
  }

  void _openEditDialog(Customer c) {
    showDialog(
      context: context,
      barrierDismissible: true,
      builder: (ctx) => EditCustomerDialog(
        customer: c,
        ams: _ams,
        onSubmit: (payload) async {
          try {
            await _api.upsertCustomer(payload);
            if (!mounted) return;
            Navigator.of(context).pop();
            _snack('Customer updated');
            final updated = await _api.getCustomerById(c.id);
            _upsertIntoCaches(updated);
            _applyCurrentFilter();
            _CrmMemory.instance().saveFrom(this);
            _persistToDiskDebounced();
          } catch (_) {
            _snack('Update failed', error: true);
          }
        },
      ),
    );
  }

  // ===== UI
  @override
  Widget build(BuildContext context) {
    super.build(context); // for AutomaticKeepAliveClientMixin

    // Access-gated views
    if (_access == _CrmAccess.loading) {
      return const Scaffold(
        backgroundColor: Colors.white,
        body: SafeArea(child: Center(child: CircularProgressIndicator())),
      );
    }
    if (_access == _CrmAccess.na) {
      return Scaffold(
        backgroundColor: Colors.white,
        body: SafeArea(
          child: Center(
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
              decoration: BoxDecoration(
                color: Colors.white,
                border: Border.all(color: _border),
                borderRadius: BorderRadius.circular(18),
              ),
              child: const Text('No access',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: _text)),
            ),
          ),
        ),
      );
    }

    final ready = (_chip == 'All')
        ? _readyAll
        : (_chip == 'Locked')
        ? _readyLocked
        : (_readyPartner[_chip] ?? false);

    final themed = Theme.of(context).copyWith(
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
      checkboxTheme: CheckboxThemeData(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
        side: const BorderSide(color: _border, width: 1),
        fillColor: MaterialStateProperty.resolveWith(
                (s) => s.contains(MaterialState.selected) ? _primary : Colors.white),
        checkColor: const MaterialStatePropertyAll(Colors.white),
        visualDensity: VisualDensity.compact,
      ),
    );

    final canEdit = _access == _CrmAccess.edit;

    return Theme(
      data: themed,
      child: Scaffold(
        backgroundColor: Colors.white,
        body: SafeArea(
          child: Column(
            children: [
              // Title
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                child: Row(
                  children: const [
                    Text('Customer List',
                        style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: _text)),
                  ],
                ),
              ),

              // ONE-LINE TOOLBAR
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
                            onPressed: _openAddDialog,
                            icon: const Icon(Icons.add, size: 18),
                            label: const Text('Add'),
                          ),
                        if (canEdit) const SizedBox(width: 8),
                        OutlinedButton.icon(
                          onPressed: _rows.isNotEmpty ? _toggleSelectVisible : null,
                          icon: const Icon(Icons.select_all, size: 18),
                          label: Text(_allVisibleSelected() ? 'Unselect visible' : 'Select visible'),
                        ),
                        const SizedBox(width: 12),
                        ConstrainedBox(
                          constraints: const BoxConstraints(minWidth: 240, maxWidth: 520),
                          child: SizedBox(
                            width: 360,
                            child: SizedBox(
                              height: 44,
                              child: TextField(
                                controller: _searchCtl,
                                decoration: const InputDecoration(
                                  hintText: 'Search...',
                                  prefixIcon: Icon(Icons.search, size: 18),
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        OutlinedButton.icon(
                          onPressed: _selectedIds.isNotEmpty ? _copySelectedToClipboard : null,
                          icon: const Icon(Icons.copy_all, size: 18),
                          label: const Text('Copy'),
                        ),
                        const SizedBox(width: 8),
                        OutlinedButton.icon(
                          onPressed: _selectedIds.isNotEmpty ? _exportSelectedCsv : null,
                          icon: const Icon(Icons.download_outlined, size: 18),
                          label: const Text('CSV'),
                        ),
                        const SizedBox(width: 8),
                        Tooltip(
                          message: 'Copy, export CSV, or download sample sheets',
                          child: _DownloadMenu(
                            onCopy: () {
                              if (_selectedIds.isEmpty) {
                                _snack('Select at least one row');
                                return;
                              }
                              _copySelectedToClipboard();
                            },
                            onExport: () {
                              if (_selectedIds.isEmpty) {
                                _snack('Select at least one row');
                                return;
                              }
                              _exportSelectedCsv();
                            },
                            onSample: () => _downloadFromAsset(
                                'assets/samples/customer/Customer_List_Sample.xlsx',
                                'Customer_List_Sample.xlsx'),
                            onReference: () => _downloadFromAsset(
                                'assets/samples/customer/Customer_List_Reference.xlsx',
                                'Customer_List_Reference.xlsx'),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Tooltip(
                          message: 'Toggle which columns are visible',
                          child: _ColumnsButton(
                            visible: _visible,
                            onChanged: (k, v) {
                              setState(() => _visible[k] = v);
                              _CrmMemory.instance().saveFrom(this);
                            },
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),

              // Chips row
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
                child: Row(
                  children: [
                    Expanded(
                      child: Wrap(
                        spacing: 10,
                        runSpacing: 8,
                        children: _chips.map((label) {
                          final selected = _chip == label;
                          return Tooltip(
                            message: selected ? 'Showing $label' : 'Switch to $label',
                            child: ChoiceChip(
                              label: Text(label),
                              selected: selected,
                              onSelected: (_) async {
                                setState(() {
                                  _chip = label;
                                });
                                if (label == 'Locked') {
                                  await _ensureLockedLoaded();
                                } else if (label != 'All') {
                                  await _ensurePartnerLoaded(label);
                                }
                                _applyCurrentFilter();
                                _CrmMemory.instance().saveFrom(this);
                                _persistToDiskDebounced();
                              },
                              selectedColor: _primary,
                              labelStyle: TextStyle(
                                color: selected ? Colors.white : Colors.black87,
                                fontWeight: FontWeight.w600,
                              ),
                              backgroundColor: const Color(0xFFE9ECF3),
                            ),
                          );
                        }).toList(),
                      ),
                    ),
                  ],
                ),
              ),

              if (!ready && !_CrmMemory.instance().hasAnyData && !_hydratedFromDisk)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
                  child: _BuildingBanner(
                    text: 'Preparing “$_chip” list… ${_loadedCount > 0 ? '($_loadedCount loaded)' : ''}',
                  ),
                ),

              // TABLE
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: _FlatCard(
                    padding: EdgeInsets.zero,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(18),
                      child: Column(
                        children: [
                          // Header
                          SingleChildScrollView(
                            controller: _hHeaderCtrl,
                            scrollDirection: Axis.horizontal,
                            child: _buildHeaderRow(canEdit: canEdit),
                          ),
                          Container(height: 1, color: _rowLine),

                          // Body (horizontal + vertical)
                          Expanded(
                            child: _rows.isEmpty
                                ? const _EmptyState()
                                : Scrollbar(
                              controller: _hBodyCtrl,
                              child: SingleChildScrollView(
                                controller: _hBodyCtrl,
                                scrollDirection: Axis.horizontal,
                                child: SizedBox(
                                  width: _tableWidth(canEdit),
                                  child: Scrollbar(
                                    controller: _vListCtrl,
                                    child: ListView.builder(
                                      controller: _vListCtrl,
                                      itemExtent: _rowHeight,
                                      itemCount: _rows.length,
                                      itemBuilder: (ctx, i) {
                                        final c = _rows[i];
                                        final amText =
                                            _amIdToName[c.amId ?? ''] ?? (c.amName ?? '-');
                                        final isLocked = _isLocked(c);
                                        final isSelected = _selectedIds.contains(c.id);

                                        return InkWell(
                                          onTap: () {
                                            setState(() {
                                              if (isSelected) {
                                                _selectedIds.remove(c.id);
                                              } else {
                                                _selectedIds.add(c.id);
                                              }
                                            });
                                            _CrmMemory.instance().saveFrom(this);
                                            _persistToDiskDebounced();
                                          },
                                          child: Container(
                                            decoration: BoxDecoration(
                                              color: isSelected
                                                  ? _primary.withOpacity(.05)
                                                  : Colors.white,
                                              border: const Border(
                                                  bottom: BorderSide(
                                                      color: _rowLine, width: .8)),
                                            ),
                                            child: Row(children: [
                                              if (_visible['checkbox'] == true)
                                                _cellFixed(
                                                  _checkboxWidth,
                                                  Checkbox(
                                                    value: isSelected,
                                                    onChanged: (v) {
                                                      setState(() {
                                                        if (v == true) {
                                                          _selectedIds.add(c.id);
                                                        } else {
                                                          _selectedIds.remove(c.id);
                                                        }
                                                      });
                                                      _CrmMemory.instance().saveFrom(this);
                                                      _persistToDiskDebounced();
                                                    },
                                                  ),
                                                ),
                                              if (_visible['company'] == true)
                                                _cellText(c.companyName),
                                              if (_visible['email'] == true) _cellText(c.email),
                                              if (_visible['partnerType'] == true)
                                                _cellText(c.partnerType),
                                              if (_visible['am'] == true) _cellText(amText),
                                              if (_visible['date'] == true)
                                                _cellText(_fmtDate(c.createdAt)),
                                              if (_visible['status'] == true)
                                                _cellWidget(_statusPill(isLocked)),
                                              if (_visible['locked'] == true)
                                                _cellText(_fmtDate(c.lockedAt)),
                                              if (_visible['action'] == true && canEdit)
                                                _cellWidget(Align(
                                                  alignment: Alignment.centerLeft,
                                                  child: Tooltip(
                                                    message: 'Edit / Lock / Unlock',
                                                    child: IconButton(
                                                      icon:
                                                      const Icon(Icons.edit, size: 18),
                                                      onPressed: () => _openRowActionMenu(c),
                                                    ),
                                                  ),
                                                )),
                                            ]),
                                          ),
                                        );
                                      },
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ---------- header / cells ----------
  static const double _colWidth = 180; // equal width for each data column
  static const double _checkboxWidth = 52;

  double _tableWidth(bool canEdit) {
    double w = 0;
    if (_visible['checkbox'] == true) w += _checkboxWidth;
    int shown = 0;
    for (final k in [
      'company',
      'email',
      'partnerType',
      'am',
      'date',
      'status',
      'locked',
      if (_visible['action'] == true && canEdit) 'action',
    ]) {
      if (_visible[k] == true) shown++;
    }
    w += shown * _colWidth;
    return w;
  }

  Widget _buildHeaderRow({required bool canEdit}) {
    const headStyle =
    TextStyle(fontWeight: FontWeight.w700, letterSpacing: .2, color: _text, fontSize: 13);
    return Row(
      children: [
        if (_visible['checkbox'] == true) _headFixed(_checkboxWidth, const SizedBox()),
        if (_visible['company'] == true) _head('COMPANY NAME', headStyle),
        if (_visible['email'] == true) _head('EMAIL', headStyle),
        if (_visible['partnerType'] == true) _head('PARTNER TYPE', headStyle),
        if (_visible['am'] == true) _head('AM', headStyle),
        if (_visible['date'] == true) _head('DATE', headStyle),
        if (_visible['status'] == true) _head('STATUS', headStyle),
        if (_visible['locked'] == true) _head('LOCKED', headStyle),
        if (_visible['action'] == true && canEdit) _head('ACTION', headStyle),
      ],
    );
  }

  Widget _head(String label, TextStyle style) => SizedBox(
    width: _colWidth,
    height: 48,
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10),
      child: Align(alignment: Alignment.centerLeft, child: Text(label, style: style)),
    ),
  );

  Widget _headFixed(double w, Widget child) => SizedBox(
    width: w,
    height: 48,
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10),
      child: Align(alignment: Alignment.centerLeft, child: child),
    ),
  );

  Widget _cellText(String value) => SizedBox(
    width: _colWidth,
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10),
      child: Align(
        alignment: Alignment.centerLeft,
        child: Text(value.isEmpty ? '-' : value,
            maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13, color: _text)),
      ),
    ),
  );

  Widget _cellWidget(Widget child) => SizedBox(
    width: _colWidth,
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

  Widget _statusPill(bool isLocked) {
    final bg = isLocked ? _pillRedBg : _pillGreenBg;
    final border = isLocked ? _pillRedBorder : _pillGreenBorder;
    final fg = isLocked ? _pillRedText : _pillGreenText;
    final text = isLocked ? 'LOCKED' : 'UNLOCKED';
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: border),
      ),
      child: Text(text, style: TextStyle(fontWeight: FontWeight.w700, color: fg, fontSize: 12)),
    );
  }

  // === assets download
  Future<void> _downloadFromAsset(String assetPath, String outName) async {
    try {
      final data = await DefaultAssetBundle.of(context).load(assetPath);
      await FileSaver.instance.saveFile(
        name: outName,
        bytes: data.buffer.asUint8List(),
        ext: 'xlsx',
        mimeType: MimeType.other,
      );
      _snack('Saved $outName');
    } catch (_) {
      _snack('Unable to save $outName', error: true);
    }
  }
}

/// =====================
/// Small bits (kept)
/// =====================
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

class _DownloadMenu extends StatelessWidget {
  final VoidCallback onCopy;
  final VoidCallback onExport;
  final VoidCallback onSample;
  final VoidCallback onReference;
  const _DownloadMenu({
    required this.onCopy,
    required this.onExport,
    required this.onSample,
    required this.onReference,
  });
  @override
  Widget build(BuildContext context) {
    return PopupMenuButton<String>(
      onSelected: (v) {
        switch (v) {
          case 'Copy to clipboard':
            onCopy();
            break;
          case 'Export (.csv)':
            onExport();
            break;
          case 'Download Sample (.xlsx)':
            onSample();
            break;
          case 'Download Reference (.xlsx)':
            onReference();
            break;
        }
      },
      itemBuilder: (ctx) => const [
        PopupMenuItem(value: 'Copy to clipboard', child: Text('Copy to clipboard')),
        PopupMenuItem(value: 'Export (.csv)', child: Text('Export (.csv)')),
        PopupMenuItem(value: 'Download Sample (.xlsx)', child: Text('Download Sample (.xlsx)')),
        PopupMenuItem(value: 'Download Reference (.xlsx)', child: Text('Download Reference (.xlsx)')),
      ],
      child: Container(
        height: 40,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: const Color(0xFFE5E6EC)),
        ),
        child: const Row(children: [Text('Download'), SizedBox(width: 6), Icon(Icons.keyboard_arrow_down)]),
      ),
    );
  }
}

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

class _BuildingBanner extends StatelessWidget {
  final String text;
  const _BuildingBanner({required this.text});
  @override
  Widget build(BuildContext context) {
    return Container(
      height: 38,
      decoration: BoxDecoration(
        color: const Color(0xFFF9FAFE),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: const Color(0xFFE5EAF3)),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Row(
        children: [
          const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: _text),
            ),
          ),
        ],
      ),
    );
  }
}

class _ColumnsButton extends StatelessWidget {
  final Map<String, bool> visible;
  final void Function(String key, bool v) onChanged;
  const _ColumnsButton({required this.visible, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    return PopupMenuButton<int>(
      position: PopupMenuPosition.under,
      tooltip: 'Columns',
      itemBuilder: (ctx) => [
        _switch(ctx, 'Checkbox', 'checkbox'),
        _switch(ctx, 'Company Name', 'company'),
        _switch(ctx, 'Email', 'email'),
        _switch(ctx, 'Partner Type', 'partnerType'),
        _switch(ctx, 'AM', 'am'),
        _switch(ctx, 'Date', 'date'),
        _switch(ctx, 'Status', 'status'),
        _switch(ctx, 'Locked', 'locked'),
        _switch(ctx, 'Action', 'action'),
      ],
      onSelected: (_) {},
      child: Container(
        height: 40,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: const Color(0xFFE5E6EC)),
        ),
        child: const Icon(Icons.tune),
      ),
    );
  }

  PopupMenuItem<int> _switch(BuildContext context, String label, String key) {
    return PopupMenuItem<int>(
      enabled: false,
      child: StatefulBuilder(
        builder: (ctx, setStateSB) => Row(
          children: [
            Expanded(child: Text(label)),
            Switch(
              value: visible[key] == true,
              onChanged: (v) {
                setStateSB(() {}); // instant visual feedback inside popup
                onChanged(key, v); // propagate to parent
              },
            ),
          ],
        ),
      ),
    );
  }
}

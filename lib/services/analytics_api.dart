// FILE: lib/services/analytics_api.dart
// =============================================================
// Analytics API (with 7 fixes + cookie access control)
// 1) Retry/backoff: robust transient detection + Retry-After parsing.
// 2) Stale-token cleanup on repeated 401s.
// 3) logout() and setBaseUrl() helpers (auth/cache hygiene).
// 4) Safer JSON handling when backend returns String JSON.
// 5) Smarter number parsing (commas, spaces, accounting negatives).
// 6) TopTrio fast cache now respects limits in cache key.
// 7) More reliable withCredentials for Flutter Web cookies.
// + Access control: parse /admin/me cookie-style access map; EV→View.
// + Dynamic cookie: setSessionCookie(cookie) like your StockService/AuthProvider.
// + canViewDashboard: expose a single gate to show/hide the Dashboard.
// =============================================================

import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:cookie_jar/cookie_jar.dart';
import 'package:dio/dio.dart';
import 'package:dio_cookie_manager/dio_cookie_manager.dart';
import 'package:flutter/foundation.dart' show kIsWeb;

/// Duration helpers you can safely use from the UI buttons.
class DashDurations {
  static const m1 = '1M';
  static const m3 = '3M';
  static const m6 = '6M';
  static const ytd = 'YTD';
  static const y1 = '1Y';
  static const y3 = '3Y';
  static const y5 = '5Y';
  static const q1 = 'Q1';
  static const q2 = 'Q2';
  static const q3 = 'Q3';
  static const q4 = 'Q4';
}

/// ===== Access control (parsed from /admin/me) =====

/// Effective level we honor in the app (Edit is collapsed to View).
enum AccessLevel { noAccess, view }

/// Map like {"productList":"access=EV;...", "priceList":"access=V;..."}
class AccessControl {
  final Map<String, AccessLevel> modules; // normalized: edit->view
  const AccessControl(this.modules);

  /// Parse the cookie-style string value for a module, e.g. "access=EV;col-x=V"
  static AccessLevel _parseOne(String? spec) {
    if (spec == null || spec.isEmpty) return AccessLevel.noAccess;
    final parts = spec.split(';');
    final kv = parts
        .map((p) => p.split('='))
        .where((kv) => kv.length == 2 && kv[0].trim() == 'access')
        .map((kv) => kv[1].trim().toUpperCase())
        .toList();
    if (kv.isEmpty) return AccessLevel.noAccess;
    final raw = kv.first;
    // Collapse EV -> View (no edit in app)
    if (raw == 'EV' || raw == 'V') return AccessLevel.view;
    return AccessLevel.noAccess; // NA or anything else
  }

  factory AccessControl.fromJson(Map<String, dynamic>? accessMap) {
    final m = <String, AccessLevel>{};
    for (final e in (accessMap ?? const {}).entries) {
      m[e.key] = _parseOne(e.value?.toString());
    }
    return AccessControl(m);
  }

  /// true if the user can at least view this module.
  bool canView(String moduleKey) =>
      (modules[moduleKey] ?? AccessLevel.noAccess) == AccessLevel.view;
}

/// Lightweight model for /admin/me that we actually need.
class UserMe {
  final String id;
  final String fullName;
  final String email;
  final String role;
  final AccessControl access;

  const UserMe({
    required this.id,
    required this.fullName,
    required this.email,
    required this.role,
    required this.access,
  });

  factory UserMe.fromJson(Map<String, dynamic> root) {
    final data = (root['data'] as Map?)?.cast<String, dynamic>() ?? const {};
    return UserMe(
      id: (data['_id'] ?? '').toString(),
      fullName: (data['fullName'] ?? '').toString(),
      email: (data['email'] ?? '').toString(),
      role: (data['role'] ?? '').toString(),
      access: AccessControl.fromJson(
        (data['access'] as Map?)?.cast<String, dynamic>(),
      ),
    );
  }
}

/// A single place to carry the dashboard filter around.
class DashboardFilter {
  final String duration;
  final int? year;
  const DashboardFilter({required this.duration, this.year});

  Map<String, dynamic> toQuery() => {
    'duration': duration.trim().toUpperCase(),
    if (year != null) 'year': year,
  };

  DashboardFilter copyWith({String? duration, int? year}) =>
      DashboardFilter(duration: duration ?? this.duration, year: year ?? this.year);
}

/// ---- tiny SWR-style memory cache ----
class _CacheEntry<T> {
  final T data;
  final DateTime ts;
  final Duration ttl;
  const _CacheEntry(this.data, this.ts, this.ttl);
  bool get isFresh => DateTime.now().difference(ts) < ttl;
}

class _MemCache {
  final _map = <String, _CacheEntry<dynamic>>{};
  T? get<T>(String k) => _map[k]?.data as T?;
  bool isFresh(String k) => _map[k]?.isFresh ?? false;
  void put<T>(String k, T v, Duration ttl) => _map[k] = _CacheEntry<T>(v, DateTime.now(), ttl);
  void clear() => _map.clear();
}

/// Small API layer for the Analytics dashboard.
class AnalyticsApi {
  // ---------- Endpoints ----------
  static const _defaultBase = 'https://dev.api.change-networks.com/api/v1';
  static const _epMe = '/admin/me';
  static const _epLogin = '/admin/login';
  static const _epOverall = '/dashboard/getOverallSales';
  static const _epQuarterly = '/dashboard/getquarterlySales';
  static const _epTopCompany = '/dashboard/gettopsellingcompany';
  static const _epTopAm = '/dashboard/gettopsellingam';
  static const _epTopCategory = '/dashboard/getcategory';
  static const _epTopCountry = '/dashboard/getcountry';
  static const _epTopProduct = '/dashboard/getproduct';
  static const _epAmTarget = '/dashboard/getsalestargetofam';
  static const _epSalesMatrix = '/sales-matrix/sales';

  final Dio _dio;
  final CookieJar _jar = CookieJar();
  final _MemCache _cache = _MemCache();

  // --- auth state we control inside this client ---
  String? _email;
  String? _password;
  String? _bearerToken;
  bool _isAuthed = false;
  Completer<void>? _loginInFlight;

  // ---- user/session snapshot from /admin/me ----
  UserMe? _me;
  UserMe? get currentUser => _me;

  /// Convenience gate: only allow viewing (edit is never exposed).
  bool canViewModule(String key) => _me?.access.canView(key) ?? false;

  /// NEW: single place the UI can check to decide if dashboard is visible
  /// (adjust keys if your backend labels differ)
  bool get canViewDashboard =>
      canViewModule('dashboard') ||
          canViewModule('analytics') ||
          canViewModule('salesDashboard');

  /// Throws if user has no view access to the module.
  void ensureView(String moduleKey) {
    if (!canViewModule(moduleKey)) {
      throw StateError('No access to "$moduleKey" (view required)');
    }
  }

  /// OPTIONAL: call before loading dashboard to hard-fail on no access.
  void ensureDashboardView() {
    if (!canViewDashboard) {
      throw StateError('No access to Dashboard (view required)');
    }
  }

  // --- retry config ---
  static const int _maxRetriesGet = 2;

  static BaseOptions _options(String baseUrl) => BaseOptions(
    baseUrl: baseUrl,
    connectTimeout: const Duration(seconds: 8),
    sendTimeout: const Duration(seconds: 8),
    receiveTimeout: const Duration(seconds: 15),
    headers: const {'Accept-Encoding': 'gzip'},
    responseType: ResponseType.json,
    contentType: Headers.jsonContentType,
    // Treat any <500 (incl 401/429) as "valid" so we can inspect headers.
    validateStatus: (status) => status != null && status < 500,
    followRedirects: true,
    maxRedirects: 3,
  );

  /// You can pass a custom Dio or baseUrl. Base URL defaults to the dev API.
  AnalyticsApi({Dio? dio, String baseUrl = _defaultBase})
      : _dio = (dio ?? Dio(_options(baseUrl))) {
    _ensureCookieManager();
    _ensureWithCredentialsForWeb();
    _ensureCookieHeaderInterceptor(); // dynamic cookie on mobile/desktop
    _bindSelf(); // allow interceptor to read `this` via RequestOptions.extra
  }

  // ---------- Public helpers (Fixes #3 & #7) ----------
  /// Switch environments safely (also clears cache).
  void setBaseUrl(String baseUrl) {
    _dio.options.baseUrl = baseUrl;
    _cache.clear();
    _ensureCookieManager();
    _ensureWithCredentialsForWeb();
  }

  /// Log out: clear auth + (optionally) cookies + cache.
  Future<void> logout({bool clearCookies = true}) async {
    _email = null;
    _password = null;
    _isAuthed = false;
    _manualCookie = null; // clear manual cookie as well
    _clearBearer(); // Fix #2
    _cache.clear();
    _me = null;
    if (clearCookies) {
      try {
        await _jar.deleteAll();
      } catch (_) {
        // ignore
      }
    }
  }

  /// If you already have credentials/token, configure here.
  void configureAuth({required String email, required String password}) {
    _email = email;
    _password = password;
  }

  /// If you already have a bearer token from your login flow, set it here.
  /// This will be attached to every request.
  void setBearerToken(String token) {
    _bearerToken = token;
    _dio.options.headers['Authorization'] = 'Bearer $token';
    _isAuthed = true;
  }

  /// Try to “attach” to an existing cookie session.
  Future<bool> refreshAuthFromCookies() => _tryFetchMe();

  Dio get _dioWithCookies {
    _ensureCookieManager();
    return _dio;
  }

  void _ensureCookieManager() {
    if (!_dio.interceptors.any((i) => i is CookieManager)) {
      _dio.interceptors.add(CookieManager(_jar));
    }
  }

  void _ensureWithCredentialsForWeb() {
    if (kIsWeb) {
      try {
        (_dio.httpClientAdapter as dynamic).withCredentials = true;
      } catch (_) {/* ignore */}
    }
  }

  /// Clear in-memory cache (e.g., on logout).
  void clearCache() => _cache.clear();

  /// Selective cache invalidation helpers.
  void invalidate(String path, {Map<String, dynamic>? queryParameters}) {
    _cache._map.remove(_cacheKey(path, queryParameters));
  }

  void invalidatePrefix(String pathPrefix) {
    final ks = _cache._map.keys.where((k) => k.startsWith(pathPrefix)).toList();
    for (final k in ks) {
      _cache._map.remove(k);
    }
  }

  String _cacheKey(String path, Map<String, dynamic>? qp) {
    final sorted = SplayTreeMap<String, dynamic>.from(qp ?? const {});
    return '$path|${jsonEncode(sorted)}';
  }

  // ===================== Helpers (parsing & constants) =====================
  // Fix #5: smarter numeric parsing (commas, spaces, accounting negatives)
  int _asInt(Object? x) {
    if (x is num) return x.toInt();
    final s = (x ?? '').toString().trim();
    if (s.isEmpty) return 0;
    final neg = s.startsWith('(') && s.endsWith(')');
    final cleaned =
    s.replaceAll(',', '').replaceAll(' ', '').replaceAll(RegExp(r'[^\d\.\-\+]'), '');
    final v = double.tryParse(cleaned);
    if (v == null) return 0;
    final r = neg ? -v : v;
    return r.round();
  }

  double _asDouble(Object? x) {
    if (x is num) return x.toDouble();
    final s = (x ?? '').toString().trim();
    if (s.isEmpty) return 0.0;
    final neg = s.startsWith('(') && s.endsWith(')');
    final cleaned =
    s.replaceAll(',', '').replaceAll(' ', '').replaceAll(RegExp(r'[^\d\.\-\+]'), '');
    final v = double.tryParse(cleaned);
    if (v == null) return 0.0;
    return neg ? -v : v;
  }

  // Fix #4: tolerate String JSON or Map/List
  Map<String, dynamic> _asMap(dynamic v) {
    if (v is Map) return v.cast<String, dynamic>();
    if (v is String && v.isNotEmpty) {
      try {
        final d = jsonDecode(v);
        if (d is Map) return d.cast<String, dynamic>();
      } catch (_) {}
    }
    return const {};
  }

  List<dynamic> _asList(dynamic v) {
    if (v is List) return v;
    if (v is String && v.isNotEmpty) {
      try {
        final d = jsonDecode(v);
        if (d is List) return d;
      } catch (_) {}
    }
    return const [];
  }

  static const List<String> _kMonths = <String>[
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'
  ];

  String _quarterForIndex(int idx) {
    if (idx <= 2) return 'Q1';
    if (idx <= 5) return 'Q2';
    if (idx <= 8) return 'Q3';
    return 'Q4';
  }

  // rank helper used by top-* builders
  List<R> _rankTop<T, R>({
    required List<T> items,
    required int limit,
    required num Function(T) valueOf,
    required int Function(T) qtyOf,
    required R Function(T item, double valuePct, double qtyPct) build,
  }) {
    items.sort((a, b) => valueOf(b).compareTo(valueOf(a)));
    final totalValue = items.fold<num>(0, (s, e) => s + valueOf(e));
    final totalQty = items.fold<int>(0, (s, e) => s + qtyOf(e));
    return items.take(limit).map((e) {
      final v = valueOf(e).toDouble();
      final q = qtyOf(e);
      final vp = totalValue == 0 ? 0.0 : (v / totalValue) * 100.0;
      final qp = totalQty == 0 ? 0.0 : (q / totalQty) * 100.0;
      return build(e, vp, qp);
    }).toList();
  }

  // ===================== Dynamic cookie support =====================

  String? _manualCookie; // raw "Cookie" header string from AuthProvider

  /// Call right after login with your runtime cookie:
  /// `analyticsApi.setSessionCookie(context.read<AuthProvider>().cookie!)`
  void setSessionCookie(String cookieHeader) {
    _manualCookie = cookieHeader.trim().isEmpty ? null : cookieHeader.trim();
    _seedCookieJarFromRawCookie(_manualCookie); // allow CookieManager reuse
    _bindSelf(); // ensure interceptor can find `this`
    _isAuthed = _manualCookie != null || _bearerToken != null;
  }

  /// Attach "Cookie" header on mobile/desktop (like StockService).
  /// On Web we rely on real browser cookies (withCredentials); header injection
  /// is ignored by browsers for security reasons.
  void _ensureCookieHeaderInterceptor() {
    if (_dio.interceptors.any((i) => identical(i, _cookieHeaderInterceptor))) return;
    _dio.interceptors.add(_cookieHeaderInterceptor);
  }

  // Single instance so we can `identical()`-check it.
  final InterceptorsWrapper _cookieHeaderInterceptor = InterceptorsWrapper(
    onRequest: (options, handler) {
      final self = options.extra['__self'] as AnalyticsApi?;
      if (self != null && !kIsWeb && (self._manualCookie?.isNotEmpty ?? false)) {
        options.headers.putIfAbsent('Cookie', () => self._manualCookie!);
      }
      handler.next(options);
    },
  );

  void _seedCookieJarFromRawCookie(String? cookieHeader) {
    if (cookieHeader == null || cookieHeader.isEmpty) return;
    try {
      final uri = Uri.parse(_dio.options.baseUrl);
      final parts = cookieHeader.split(';');
      final cookies = <Cookie>[];
      for (final p in parts) {
        final kv = p.trim().split('=');
        if (kv.length < 2) continue;
        final name = kv.first.trim();
        final value = kv.sublist(1).join('=').trim();
        if (name.isEmpty) continue;
        final c = Cookie(name, value)..path = '/';
        cookies.add(c);
      }
      if (cookies.isNotEmpty) {
        _jar.saveFromResponse(uri, cookies);
      }
    } catch (_) {
      // ignore parse issues; header interceptor still covers us
    }
  }

  // Provide a backref to `this` so the interceptor can reach private fields.
  void _bindSelf() {
    _dio.options.extra ??= <String, dynamic>{};
    _dio.options.extra['__self'] = this;
  }

  void _ensureBound() {
    if (_dio.options.extra?['__self'] != this) _bindSelf();
  }

  // ===================== AUTH HELPERS =====================

  Future<void> _ensureLoggedIn() async {
    _ensureBound(); // ensure interceptor can read `this`
    if (_isAuthed) return;
    if (_bearerToken != null) {
      _isAuthed = true;
      return;
    }
    // If we have a manual cookie, try to validate it via /admin/me
    if (_manualCookie != null && _manualCookie!.isNotEmpty) {
      final ok = await _tryFetchMe();
      if (ok) {
        _isAuthed = true;
        return;
      }
    }
    if (_email == null || _password == null) return; // nothing else we can do
    await _performLoginOnce();
  }

  /// Parse /admin/me into _me and mark authed.
  Future<bool> _tryFetchMe() async {
    try {
      final res = await _dioWithCookies.get(_epMe);
      final ok = res.statusCode != null && res.statusCode! >= 200 && res.statusCode! < 300;
      if (!ok) return false;

      final root = _asMap(res.data);
      _me = UserMe.fromJson(root);

      _isAuthed = true;
      return true;
    } catch (_) {
      return false;
    }
  }

  void _clearBearer() {
    _bearerToken = null;
    _dio.options.headers.remove('Authorization');
  }

  Future<void> _performLoginOnce() async {
    if (_loginInFlight != null) {
      return _loginInFlight!.future;
    }
    final c = Completer<void>();
    _loginInFlight = c;
    try {
      if (_email == null || _password == null) {
        c.complete();
        return;
      }
      await login(email: _email!, password: _password!);
      _isAuthed = true;
      c.complete();
    } catch (_) {
      _isAuthed = false;
      c.complete();
    } finally {
      _loginInFlight = null;
    }
  }

  bool _isTransientStatus(int? status) {
    // Fix #1: broader transient set (incl. common CDN codes)
    return status == 408 || // Request Timeout
        status == 425 || // Too Early
        status == 429 || // Rate limited (honor Retry-After)
        status == 499 || // Client Closed Request (nginx)
        status == 500 ||
        status == 502 ||
        status == 503 ||
        status == 504 ||
        status == 522 || // Cloudflare
        status == 523 ||
        status == 524 ||
        status == 525 ||
        status == 526;
  }

  Duration _parseRetryAfter(String? header, {Duration? fallback}) {
    if (header == null) return fallback ?? const Duration(milliseconds: 0);
    final seconds = int.tryParse(header.trim());
    if (seconds != null) {
      return Duration(seconds: seconds.clamp(0, 120));
    }
    try {
      final when = HttpDate.parse(header);
      final diff = when.difference(DateTime.now());
      if (!diff.isNegative) return diff;
    } catch (_) {}
    return fallback ?? const Duration(milliseconds: 0);
  }

  Duration _backoff(int attempt) {
    // Fix #1: full-jitter exponential
    final base = 200 * (1 << attempt);
    final rnd = math.Random(DateTime.now().microsecondsSinceEpoch);
    final wait = rnd.nextInt(base + 1); // [0..base]
    return Duration(milliseconds: wait);
  }

  // central GET with transient retry/backoff (safe for idempotent GETs)
  Future<Response> _doGet(
      String path, {
        Map<String, dynamic>? queryParameters,
        CancelToken? cancelToken,
      }) async {
    int attempt = 0;
    while (true) {
      try {
        return await _dioWithCookies.get(
          path,
          queryParameters: queryParameters,
          cancelToken: cancelToken,
        );
      } on DioException catch (e) {
        final status = e.response?.statusCode;
        final transient = _isTransientStatus(status) ||
            e.type == DioExceptionType.connectionError ||
            e.type == DioExceptionType.receiveTimeout ||
            e.type == DioExceptionType.connectionTimeout ||
            e.type == DioExceptionType.unknown;

        if (transient && attempt < _maxRetriesGet && !(cancelToken?.isCancelled ?? false)) {
          final header = e.response?.headers.value('retry-after');
          final fallback = _backoff(attempt);
          final wait = _parseRetryAfter(header, fallback: fallback);
          await Future.delayed(wait);
          attempt++;
          continue;
        }
        rethrow;
      }
    }
  }

  // POST (no automatic retries by default to avoid duplication)
  Future<Response> _doPost(
      String path, {
        Object? data,
        Map<String, dynamic>? queryParameters,
        CancelToken? cancelToken,
      }) async {
    return _dioWithCookies.post(
      path,
      data: data,
      queryParameters: queryParameters,
      cancelToken: cancelToken,
      options: Options(headers: {'Content-Type': 'application/json'}),
    );
  }

  Future<Response?> _authedGet(
      String path, {
        Map<String, dynamic>? queryParameters,
        CancelToken? cancelToken,
      }) async {
    await _ensureLoggedIn();
    try {
      final res = await _doGet(path, queryParameters: queryParameters, cancelToken: cancelToken);
      if (res.statusCode == 401) {
        await _performLoginOnce();
        final res2 =
        await _doGet(path, queryParameters: queryParameters, cancelToken: cancelToken);
        if (res2.statusCode == 401) {
          _clearBearer(); // Fix #2
          _isAuthed = false;
          return null;
        }
        return res2;
      }
      return res;
    } on DioException catch (e) {
      if (e.response?.statusCode == 401) {
        await _performLoginOnce();
        try {
          final res2 =
          await _doGet(path, queryParameters: queryParameters, cancelToken: cancelToken);
          if (res2.statusCode == 401) {
            _clearBearer(); // Fix #2
            _isAuthed = false;
            return null;
          }
          return res2;
        } catch (_) {
          return null;
        }
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  Future<Response?> _authedPost(
      String path, {
        Object? data,
        Map<String, dynamic>? queryParameters,
        CancelToken? cancelToken,
      }) async {
    await _ensureLoggedIn();
    try {
      final res = await _doPost(
        path,
        data: data,
        queryParameters: queryParameters,
        cancelToken: cancelToken,
      );
      if (res.statusCode == 401) {
        await _performLoginOnce();
        final res2 = await _doPost(
          path,
          data: data,
          queryParameters: queryParameters,
          cancelToken: cancelToken,
        );
        if (res2.statusCode == 401) {
          _clearBearer(); // Fix #2
          _isAuthed = false;
          return null;
        }
        return res2;
      }
      return res;
    } catch (_) {
      return null;
    }
  }

  Future<Response?> _authedGetOrPost(
      String path, {
        Object? data,
        Map<String, dynamic>? queryParameters,
        CancelToken? cancelToken,
      }) async {
    final r1 = await _authedGet(path, queryParameters: queryParameters, cancelToken: cancelToken);
    if (r1 != null && r1.statusCode != 404 && r1.statusCode != 405) return r1;
    return _authedPost(
      path,
      data: data ?? (queryParameters == null ? null : Map<String, dynamic>.from(queryParameters)),
      queryParameters: queryParameters,
      cancelToken: cancelToken,
    );
  }

  /// Generic GET with cache + SWR (stale returns instantly, refresh runs in background).
  Future<T> _getCached<T>({
    required String path,
    Map<String, dynamic>? queryParameters,
    required Duration ttl,
    required T Function(Response res) map,
    required T Function() empty,
    bool preferCache = true,
    bool forceRefresh = false,
    CancelToken? cancelToken,
  }) async {
    final key = _cacheKey(path, queryParameters);
    final hasFresh = _cache.isFresh(key);
    final cached = _cache.get<T>(key);

    // fast path when cache is fresh
    if (preferCache && cached != null && hasFresh && !forceRefresh) {
      return cached;
    }

    // return stale immediately then refresh in background
    if (preferCache && cached != null && !hasFresh && !forceRefresh) {
      unawaited(() async {
        final res = (path == _epOverall)
            ? await _authedGetOrPost(path,
            queryParameters: queryParameters, cancelToken: cancelToken)
            : await _authedGet(path, queryParameters: queryParameters, cancelToken: cancelToken);
        if (res != null &&
            res.statusCode != null &&
            res.statusCode! >= 200 &&
            res.statusCode! < 300) {
          final mapped = map(res);
          _cache.put<T>(key, mapped, ttl);
        }
      }());
      return cached;
    }

    // normal fetch
    final res = (path == _epOverall)
        ? await _authedGetOrPost(path, queryParameters: queryParameters, cancelToken: cancelToken)
        : await _authedGet(path, queryParameters: queryParameters, cancelToken: cancelToken);

    if (res != null && res.statusCode != null && res.statusCode! >= 200 && res.statusCode! < 300) {
      final mapped = map(res);
      _cache.put<T>(key, mapped, ttl);
      return mapped;
    }

    // No network / unauthorized; serve cached if any, else safe empty
    if (cached != null) return cached;
    return empty();
  }

  /// Must be called once per session (automatically invoked on 401).
  Future<void> login({
    required String email,
    required String password,
  }) async {
    // store credentials so we can auto-login if needed
    _email = email;
    _password = password;

    final res = await _dioWithCookies.post(
      _epLogin,
      data: {'email': email, 'password': password},
      options: Options(headers: {'Content-Type': 'application/json'}),
    );

    // If backend returns a token, attach it so mobile/desktop requests work even without cookies.
    final root = _asMap(res.data);
    final token = (root['token'] ?? root['access_token'] ?? root['accessToken']) as String?;

    if (token != null && token.isNotEmpty) {
      setBearerToken(token);
      _isAuthed = true;
      _password = null; // clear from memory once authed
      return;
    }

    // If no token returned, attempt to verify cookie session immediately by calling /admin/me
    final ok = await _tryFetchMe();
    if (ok) {
      _isAuthed = true;
      _password = null; // clear from memory once authed
      return;
    }

    // If we land here, login did not produce token nor valid cookie session.
    _isAuthed = false;
  }

  // ===================== Overall Sales KPIs (original + fallback) =====================
  Future<OverallSalesData> getOverallSales({
    List<String>? ids,
    CancelToken? cancelToken,
  }) async {
    // Try GET, fall back to POST (some envs expose it as POST)
    Response? res = await _authedGet(_epOverall, cancelToken: cancelToken);
    res ??= await _authedPost(_epOverall, data: ids, cancelToken: cancelToken);

    if (res == null || res.statusCode == 401) {
      // safe empty
      return const OverallSalesData(
        thisWeek: SalesBucket(totalQty: 0, totalFinalPrice: 0),
        lastWeek: SalesBucket(totalQty: 0, totalFinalPrice: 0),
        currentMonth: SalesBucket(totalQty: 0, totalFinalPrice: 0),
        currentQuarter: SalesBucket(totalQty: 0, totalFinalPrice: 0),
        currentYear: SalesBucket(totalQty: 0, totalFinalPrice: 0),
        overallSales: SalesBucket(totalQty: 0, totalFinalPrice: 0),
      );
    }

    final root = _asMap(res.data);
    final data = _asMap(root['data']);
    SalesBucket _b(String k) => SalesBucket.fromJson(_asMap(data[k]));
    return OverallSalesData(
      thisWeek: _b('thisWeek'),
      lastWeek: _b('lastWeek'),
      currentMonth: _b('currentMonth'),
      currentQuarter: _b('currentQuarter'),
      currentYear: _b('currentYear'),
      overallSales: _b('overallSales'),
    );
  }

  // ===================== Overall Sales KPIs (fast + cached) =====================
  Future<OverallSalesData> getOverallSalesFast({
    bool preferCache = true,
    bool forceRefresh = false,
    CancelToken? cancelToken,
  }) {
    return _getCached<OverallSalesData>(
      path: _epOverall,
      ttl: const Duration(seconds: 30),
      preferCache: preferCache,
      forceRefresh: forceRefresh,
      cancelToken: cancelToken,
      map: (res) {
        final root = _asMap(res.data);
        final data = _asMap(root['data']);
        SalesBucket _b(String k) => SalesBucket.fromJson(_asMap(data[k]));
        return OverallSalesData(
          thisWeek: _b('thisWeek'),
          lastWeek: _b('lastWeek'),
          currentMonth: _b('currentMonth'),
          currentQuarter: _b('currentQuarter'),
          currentYear: _b('currentYear'),
          overallSales: _b('overallSales'),
        );
      },
      empty: () => const OverallSalesData(
        thisWeek: SalesBucket(totalQty: 0, totalFinalPrice: 0),
        lastWeek: SalesBucket(totalQty: 0, totalFinalPrice: 0),
        currentMonth: SalesBucket(totalQty: 0, totalFinalPrice: 0),
        currentQuarter: SalesBucket(totalQty: 0, totalFinalPrice: 0),
        currentYear: SalesBucket(totalQty: 0, totalFinalPrice: 0),
        overallSales: SalesBucket(totalQty: 0, totalFinalPrice: 0),
      ),
    );
  }

  // ===================== Sales Matrix =====================
  Future<List<SalesMatrixEntry>> fetchSalesMatrix(int year, {CancelToken? cancelToken}) async {
    final res = await _authedGet(_epSalesMatrix, cancelToken: cancelToken);
    if (res == null) return <SalesMatrixEntry>[];
    final root = _asMap(res.data);
    final list =
    _asList(root['data']).map((e) => SalesMatrixEntry.fromJson(_asMap(e))).toList();

    return list
        .map((e) => e.pickYear(year))
        .where((e) => e != null)
        .cast<SalesMatrixEntry>()
        .toList();
  }

  // Optional cached version
  Future<List<SalesMatrixEntry>> fetchSalesMatrixFast(
      int year, {
        bool preferCache = true,
        bool forceRefresh = false,
        CancelToken? cancelToken,
      }) {
    return _getCached<List<SalesMatrixEntry>>(
      path: _epSalesMatrix,
      ttl: const Duration(minutes: 2),
      preferCache: preferCache,
      forceRefresh: forceRefresh,
      cancelToken: cancelToken,
      map: (res) {
        final root = _asMap(res.data);
        final list =
        _asList(root['data']).map((e) => SalesMatrixEntry.fromJson(_asMap(e))).toList();
        return list
            .map((e) => e.pickYear(year))
            .where((e) => e != null)
            .cast<SalesMatrixEntry>()
            .toList();
      },
      empty: () => <SalesMatrixEntry>[],
    );
  }

  // ===================== Quarterly sales -> 12 months (original) =====================
  Future<List<MonthlyPoint>> buildMonthlySeries(int year, {CancelToken? cancelToken}) async {
    final blocks = await _getQuarterlySalesBlocks(year, cancelToken: cancelToken);
    if (blocks.isEmpty) return _emptyMonthly();

    final byIdx = <int, MonthlyPoint>{};
    for (final b in blocks) {
      for (final m in b.months) {
        final raw = m.monthIndex; // 0..11 (API) or 1..12 (tolerated)
        final idx0 = (raw >= 1 && raw <= 12) ? raw - 1 : raw;
        if (idx0 < 0 || idx0 > 11) continue; // guard against bogus data

        byIdx[idx0] = MonthlyPoint(
          monthIndex: idx0,
          month: _kMonths[idx0], // force canonical month label
          quarter: b.quarter,
          amountPct: _asDouble(m.percentage),
          qtyPct: _asDouble(m.qtypercentage),
          value: _asDouble(m.totalFinalPrice),
          qty: _asInt(m.totalQty),
        );
      }
    }

    // Fill any gaps (months with no data) with zeros
    final result = <MonthlyPoint>[];
    for (var i = 0; i < 12; i++) {
      result.add(
        byIdx[i] ??
            MonthlyPoint(
              monthIndex: i,
              month: _kMonths[i],
              quarter: _quarterForIndex(i),
              amountPct: 0,
              qtyPct: 0,
              value: 0,
              qty: 0,
            ),
      );
    }
    return result;
  }

  List<MonthlyPoint> _emptyMonthly() => List<MonthlyPoint>.generate(
    12,
        (i) => MonthlyPoint(
      monthIndex: i,
      month: _kMonths[i],
      quarter: _quarterForIndex(i),
      amountPct: 0,
      qtyPct: 0,
      value: 0,
      qty: 0,
    ),
  );

  // ===================== Monthly series (fast + cached) =====================
  Future<List<MonthlyPoint>> buildMonthlySeriesFast(
      int year, {
        bool preferCache = true,
        bool forceRefresh = false,
        CancelToken? cancelToken,
      }) {
    return _getCached<List<MonthlyPoint>>(
      path: _epQuarterly,
      queryParameters: {'year': year},
      ttl: const Duration(minutes: 1),
      preferCache: preferCache,
      forceRefresh: forceRefresh,
      cancelToken: cancelToken,
      map: (res) {
        final root = _asMap(res.data);
        final data =
        _asList(root['data']).map((e) => _QuarterBlock.fromJson(_asMap(e))).toList();

        if (data.isEmpty) return _emptyMonthly();

        final byIdx = <int, MonthlyPoint>{};
        for (final b in data) {
          for (final m in b.months) {
            final raw = m.monthIndex;
            final idx0 = (raw >= 1 && raw <= 12) ? raw - 1 : raw;
            if (idx0 < 0 || idx0 > 11) continue;

            byIdx[idx0] = MonthlyPoint(
              monthIndex: idx0,
              month: _kMonths[idx0],
              quarter: b.quarter,
              amountPct: _asDouble(m.percentage),
              qtyPct: _asDouble(m.qtypercentage),
              value: _asDouble(m.totalFinalPrice),
              qty: _asInt(m.totalQty),
            );
          }
        }

        final result = <MonthlyPoint>[];
        for (var i = 0; i < 12; i++) {
          result.add(
            byIdx[i] ??
                MonthlyPoint(
                  monthIndex: i,
                  month: _kMonths[i],
                  quarter: _quarterForIndex(i),
                  amountPct: 0,
                  qtyPct: 0,
                  value: 0,
                  qty: 0,
                ),
          );
        }
        return result;
      },
      empty: () => _emptyMonthly(),
    );
  }

  // ===================== Top Customers =====================
  Future<List<TopCompanyRanked>> buildTopCompanies(
      String duration, {
        int limit = 10,
        int? year,
        CancelToken? cancelToken,
      }) async {
    final res = await _authedGet(
      _epTopCompany,
      queryParameters: {
        'duration': duration.trim().toUpperCase(),
        if (year != null) 'year': year,
      },
      cancelToken: cancelToken,
    );
    if (res == null) return <TopCompanyRanked>[];

    final root = _asMap(res.data);
    final list =
    _asList(root['data']).map((e) => TopCompany.fromJson(_asMap(e))).toList();

    return _rankTop<TopCompany, TopCompanyRanked>(
      items: list,
      limit: limit,
      valueOf: (c) => _asDouble(c.totalFinalPrice),
      qtyOf: (c) => _asInt(c.totalQty),
      build: (c, vp, qp) => TopCompanyRanked(
        companyName: c.companyName,
        totalQty: _asInt(c.totalQty),
        totalFinalPrice: _asDouble(c.totalFinalPrice),
        valuePercentage: vp,
        qtyPercentage: qp,
      ),
    );
  }

  // ===================== Top AMs =====================
  Future<List<TopAmRanked>> buildTopAms({
    int limit = 14,
    int? year,
    String? duration,
    Map<String, String>? amNames, // <userId, displayName>
    CancelToken? cancelToken,
  }) async {
    final res = await _authedGet(
      _epTopAm,
      queryParameters: {
        if (year != null) 'year': year,
        if (duration != null) 'duration': duration.trim().toUpperCase(),
      },
      cancelToken: cancelToken,
    );
    if (res == null) return <TopAmRanked>[];

    final root = _asMap(res.data);
    final raw = _asList(root['data']).map((e) => TopAm.fromJson(_asMap(e))).toList();

    return _rankTop<TopAm, TopAmRanked>(
      items: raw,
      limit: limit,
      valueOf: (r) => _asDouble(r.totalFinalPrice),
      qtyOf: (r) => _asInt(r.totalQty),
      build: (r, vp, qp) {
        final id = r.createdBy;
        final label = (amNames ?? const {})[id] ?? _defaultAmLabel(id);
        return TopAmRanked(
          amId: id,
          amLabel: label,
          totalQty: _asInt(r.totalQty),
          totalFinalPrice: _asDouble(r.totalFinalPrice),
          totalPartCodeCount: _asInt(r.totalPartCodeCount),
          valuePercentage: vp,
          qtyPercentage: qp,
        );
      },
    );
  }

  String _defaultAmLabel(String id) =>
      id.length <= 6 ? id : '${id.substring(0, 4)}…${id.substring(id.length - 2)}';

  // ===================== Top Categories / Countries / Products =====================
  Future<List<TopCategoryRanked>> buildTopCategories(
      String duration, {
        int limit = 30,
        int? year,
        CancelToken? cancelToken,
      }) async {
    final res = await _authedGet(
      _epTopCategory,
      queryParameters: {
        'duration': duration.trim().toUpperCase(),
        if (year != null) 'year': year,
      },
      cancelToken: cancelToken,
    );
    if (res == null) return <TopCategoryRanked>[];

    final root = _asMap(res.data);
    final raw =
    _asList(root['data']).map((e) => TopCategory.fromJson(_asMap(e))).toList();

    return _rankTop<TopCategory, TopCategoryRanked>(
      items: raw,
      limit: limit,
      valueOf: (c) => _asDouble(c.totalFinalPrice),
      qtyOf: (c) => _asInt(c.totalQty),
      build: (c, vp, qp) => TopCategoryRanked(
        category: c.category.isEmpty ? 'Uncategorized' : c.category,
        totalQty: _asInt(c.totalQty),
        totalFinalPrice: _asDouble(c.totalFinalPrice),
        totalPartCodeCount: _asInt(c.totalPartCodeCount),
        valuePercentage: vp,
        qtyPercentage: qp,
      ),
    );
  }

  Future<List<TopCountryRanked>> buildTopCountries(
      String duration, {
        int limit = 10,
        int? year,
        CancelToken? cancelToken,
      }) async {
    final res = await _authedGet(
      _epTopCountry,
      queryParameters: {
        'duration': duration.trim().toUpperCase(),
        if (year != null) 'year': year,
      },
      cancelToken: cancelToken,
    );
    if (res == null) return <TopCountryRanked>[];

    final root = _asMap(res.data);
    final raw =
    _asList(root['data']).map((e) => TopCountry.fromJson(_asMap(e))).toList();

    return _rankTop<TopCountry, TopCountryRanked>(
      items: raw,
      limit: limit,
      valueOf: (c) => _asDouble(c.totalFinalPrice),
      qtyOf: (c) => _asInt(c.totalQty),
      build: (c, vp, qp) => TopCountryRanked(
        country: c.country,
        totalQty: _asInt(c.totalQty),
        totalFinalPrice: _asDouble(c.totalFinalPrice),
        totalPartCodeCount: _asInt(c.totalPartCodeCount),
        valuePercentage: vp,
        qtyPercentage: qp,
      ),
    );
  }

  Future<List<TopProductRanked>> buildTopProducts(
      String duration, {
        int limit = 10,
        int? year,
        CancelToken? cancelToken,
      }) async {
    final res = await _authedGet(
      _epTopProduct,
      queryParameters: {
        'duration': duration.trim().toUpperCase(),
        if (year != null) 'year': year,
      },
      cancelToken: cancelToken,
    );
    if (res == null) return <TopProductRanked>[];

    final root = _asMap(res.data);
    final raw =
    _asList(root['data']).map((e) => TopProduct.fromJson(_asMap(e))).toList();

    return _rankTop<TopProduct, TopProductRanked>(
      items: raw,
      limit: limit,
      valueOf: (p) => _asDouble(p.totalFinalPrice),
      qtyOf: (p) => _asInt(p.totalQty),
      build: (p, vp, qp) => TopProductRanked(
        partCode: p.partCode,
        totalQty: _asInt(p.totalQty),
        totalFinalPrice: _asDouble(p.totalFinalPrice),
        valuePercentage: vp,
        qtyPercentage: qp,
      ),
    );
  }

  /// ---------- Trio bundle fetch (original) ----------
  Future<TopTrioBundle> buildTopTrio({
    required DashboardFilter filter,
    int categoryLimit = 30,
    int countryLimit = 10,
    int productLimit = 10,
    CancelToken? cancelToken,
  }) async {
    final qp = filter.toQuery();

    final catsF = _authedGet(_epTopCategory, queryParameters: {...qp}, cancelToken: cancelToken);
    final ctryF = _authedGet(_epTopCountry, queryParameters: {...qp}, cancelToken: cancelToken);
    final prodF = _authedGet(_epTopProduct, queryParameters: {...qp}, cancelToken: cancelToken);

    final responses = await Future.wait([catsF, ctryF, prodF]);

    List<TopCategoryRanked> _mapCats(Response? r) {
      if (r == null) return <TopCategoryRanked>[];
      final root = _asMap(r.data);
      final raw = _asList(root['data']).map((e) => TopCategory.fromJson(_asMap(e))).toList();
      return _rankTop<TopCategory, TopCategoryRanked>(
        items: raw,
        limit: categoryLimit,
        valueOf: (c) => _asDouble(c.totalFinalPrice),
        qtyOf: (c) => _asInt(c.totalQty),
        build: (c, vp, qp) => TopCategoryRanked(
          category: c.category.isEmpty ? 'Uncategorized' : c.category,
          totalQty: _asInt(c.totalQty),
          totalFinalPrice: _asDouble(c.totalFinalPrice),
          totalPartCodeCount: _asInt(c.totalPartCodeCount),
          valuePercentage: vp,
          qtyPercentage: qp,
        ),
      );
    }

    List<TopCountryRanked> _mapCountries(Response? r) {
      if (r == null) return <TopCountryRanked>[];
      final root = _asMap(r.data);
      final raw = _asList(root['data']).map((e) => TopCountry.fromJson(_asMap(e))).toList();
      return _rankTop<TopCountry, TopCountryRanked>(
        items: raw,
        limit: countryLimit,
        valueOf: (c) => _asDouble(c.totalFinalPrice),
        qtyOf: (c) => _asInt(c.totalQty),
        build: (c, vp, qp) => TopCountryRanked(
          country: c.country,
          totalQty: _asInt(c.totalQty),
          totalFinalPrice: _asDouble(c.totalFinalPrice),
          totalPartCodeCount: _asInt(c.totalPartCodeCount),
          valuePercentage: vp,
          qtyPercentage: qp,
        ),
      );
    }

    List<TopProductRanked> _mapProducts(Response? r) {
      if (r == null) return <TopProductRanked>[];
      final root = _asMap(r.data);
      final raw = _asList(root['data']).map((e) => TopProduct.fromJson(_asMap(e))).toList();
      return _rankTop<TopProduct, TopProductRanked>(
        items: raw,
        limit: productLimit,
        valueOf: (p) => _asDouble(p.totalFinalPrice),
        qtyOf: (p) => _asInt(p.totalQty),
        build: (p, vp, qp) => TopProductRanked(
          partCode: p.partCode,
          totalQty: _asInt(p.totalQty),
          totalFinalPrice: _asDouble(p.totalFinalPrice),
          valuePercentage: vp,
          qtyPercentage: qp,
        ),
      );
    }

    return TopTrioBundle(
      categories: _mapCats(responses[0]),
      countries: _mapCountries(responses[1]),
      products: _mapProducts(responses[2]),
      filterUsed: filter,
    );
  }

  /// ---------- Trio bundle fetch (fast + cached, now respects limits) ----------
  Future<TopTrioBundle> buildTopTrioFast({
    required DashboardFilter filter,
    int categoryLimit = 30,
    int countryLimit = 10,
    int productLimit = 10,
    bool preferCache = true,
    bool forceRefresh = false,
    CancelToken? cancelToken, // present for API symmetry
  }) async {
    // Fix #6: cache key includes limits
    final qp = {
      ...filter.toQuery(),
      'cl': categoryLimit,
      'col': countryLimit,
      'pl': productLimit,
    };
    final key = _cacheKey('/dashboard/top-trio', qp);
    final ttl = const Duration(minutes: 2);

    final cached = _cache.get<TopTrioBundle>(key);
    final fresh = _cache.isFresh(key);

    if (preferCache && cached != null && fresh && !forceRefresh) {
      return cached;
    }

    if (preferCache && cached != null && !fresh && !forceRefresh) {
      unawaited(() async {
        try {
          final c = await buildTopTrio(
            filter: filter,
            categoryLimit: categoryLimit,
            countryLimit: countryLimit,
            productLimit: productLimit,
            cancelToken: cancelToken,
          );
          _cache.put<TopTrioBundle>(key, c, ttl);
        } catch (_) {}
      }());
      return cached;
    }

    final now = await buildTopTrio(
      filter: filter,
      categoryLimit: categoryLimit,
      countryLimit: countryLimit,
      productLimit: productLimit,
      cancelToken: cancelToken,
    );
    _cache.put<TopTrioBundle>(key, now, ttl);
    return now;
  }

  // ===================== AM Sales Target (gauges) =============
  Future<AmSalesTargetYear> getAmSalesTarget({int? year, CancelToken? cancelToken}) async {
    final res = await _authedGet(_epAmTarget, cancelToken: cancelToken);
    if (res == null) return const AmSalesTargetYear.empty();

    final root = _asMap(res.data);
    final dataMap = _asMap(root['data']);
    final list =
    _asList(dataMap['target']).map((e) => AmSalesTargetYear.fromJson(_asMap(e))).toList();
    if (list.isEmpty) return const AmSalesTargetYear.empty();
    if (year == null) return list.first;
    return list.firstWhere(
          (y) => y.year == year,
      orElse: () => list.first,
    );
  }

  // (internal)
  Future<List<_QuarterBlock>> _getQuarterlySalesBlocks(int year, {CancelToken? cancelToken}) async {
    final res =
    await _authedGet(_epQuarterly, queryParameters: {'year': year}, cancelToken: cancelToken);
    if (res == null) return <_QuarterBlock>[];
    final root = _asMap(res.data);
    final data =
    _asList(root['data']).map((e) => _QuarterBlock.fromJson(_asMap(e))).toList();
    return data;
  }

  // -------------- Page prefetch bundle (everything in parallel) --------------
  Future<DashboardBundle> prefetchDashboard({
    required DashboardFilter filter,
    required int year,
    bool preferCache = true,
    bool forceRefresh = false,
    CancelToken? cancelToken,
  }) async {
    // OPTIONAL hard guard:
    // ensureDashboardView();

    final f1 = getOverallSalesFast(
      preferCache: preferCache,
      forceRefresh: forceRefresh,
      cancelToken: cancelToken,
    );
    final f2 = buildMonthlySeriesFast(
      year,
      preferCache: preferCache,
      forceRefresh: forceRefresh,
      cancelToken: cancelToken,
    );
    final f3 = buildTopTrioFast(
      filter: filter,
      preferCache: preferCache,
      forceRefresh: forceRefresh,
      cancelToken: cancelToken,
    );
    final f4 = getAmSalesTarget(year: filter.year ?? year, cancelToken: cancelToken);
    final f5 = fetchSalesMatrixFast(
      year,
      preferCache: preferCache,
      forceRefresh: false,
      cancelToken: cancelToken,
    );

    final r = await Future.wait([f1, f2, f3, f4, f5]);
    return DashboardBundle(
      overall: r[0] as OverallSalesData,
      monthly: r[1] as List<MonthlyPoint>,
      trio: r[2] as TopTrioBundle,
      amTarget: r[3] as AmSalesTargetYear,
      matrix: r[4] as List<SalesMatrixEntry>,
    );
  }
}

// ================= Models (existing + new) =================

class SalesBucket {
  final int totalQty;
  final double totalFinalPrice;
  const SalesBucket({required this.totalQty, required this.totalFinalPrice});
  factory SalesBucket.fromJson(Map<String, dynamic> j) => SalesBucket(
    totalQty: (j['totalQty'] as num?)?.toInt() ?? 0,
    totalFinalPrice: (j['totalFinalPrice'] as num?)?.toDouble() ?? 0.0,
  );
}

// ---------- UI label shims (keep UI code working) ----------
extension TopCategoryRankedLabel on TopCategoryRanked {
  String get categoryName => category.isEmpty ? 'Uncategorized' : category;
}

extension TopCountryRankedLabel on TopCountryRanked {
  String get countryName => country.isEmpty ? 'Unknown' : country;
}

extension TopProductRankedLabel on TopProductRanked {
  String get productName => partCode.isEmpty ? '—' : partCode;
}

class OverallSalesData {
  final SalesBucket thisWeek;
  final SalesBucket lastWeek;
  final SalesBucket currentMonth;
  final SalesBucket currentQuarter;
  final SalesBucket currentYear;
  final SalesBucket overallSales;
  const OverallSalesData({
    required this.thisWeek,
    required this.lastWeek,
    required this.currentMonth,
    required this.currentQuarter,
    required this.currentYear,
    required this.overallSales,
  });
}

// -------- Sales Matrix models
class SalesMatrixEntry {
  final String amId;
  final List<SalesMatrixYear> years;
  SalesMatrixEntry({required this.amId, required this.years});

  SalesMatrixEntry? pickYear(int year) {
    final y = years.firstWhere(
          (e) => e.year == year,
      orElse: () => const SalesMatrixYear.empty(),
    );
    if (y.year == -1) return null;
    return SalesMatrixEntry(amId: amId, years: [y]);
  }

  SalesMatrixYear get yearData => years.isNotEmpty ? years.first : const SalesMatrixYear.empty();

  factory SalesMatrixEntry.fromJson(Map<String, dynamic> j) {
    final arr = (j['target'] as List? ?? [])
        .map((e) => SalesMatrixYear.fromJson(e as Map<String, dynamic>))
        .toList();
    return SalesMatrixEntry(amId: (j['am'] ?? '').toString(), years: arr);
  }
}

class SalesMatrixYear {
  final int year;
  final QuarterBucket q1, q2, q3, q4;
  const SalesMatrixYear({
    required this.year,
    required this.q1,
    required this.q2,
    required this.q3,
    required this.q4,
  });

  const SalesMatrixYear.empty()
      : year = -1,
        q1 = const QuarterBucket.empty(),
        q2 = const QuarterBucket.empty(),
        q3 = const QuarterBucket.empty(),
        q4 = const QuarterBucket.empty();

  QuarterBucket quarter(int idx) => switch (idx) { 1 => q1, 2 => q2, 3 => q3, _ => q4 };

  factory SalesMatrixYear.fromJson(Map<String, dynamic> j) => SalesMatrixYear(
    year: int.tryParse('${j['year']}') ?? (j['year'] as num?)?.toInt() ?? -1,
    q1: QuarterBucket.fromJson((j['q1'] ?? const {}) as Map<String, dynamic>),
    q2: QuarterBucket.fromJson((j['q2'] ?? const {}) as Map<String, dynamic>),
    q3: QuarterBucket.fromJson((j['q3'] ?? const {}) as Map<String, dynamic>),
    q4: QuarterBucket.fromJson((j['q4'] ?? const {}) as Map<String, dynamic>),
  );
}

class QuarterBucket {
  final double target;
  final double sales;
  final MonthBucket m1, m2, m3;
  const QuarterBucket({
    required this.target,
    required this.sales,
    required this.m1,
    required this.m2,
    required this.m3,
  });

  const QuarterBucket.empty()
      : target = 0,
        sales = 0,
        m1 = const MonthBucket.empty(),
        m2 = const MonthBucket.empty(),
        m3 = const MonthBucket.empty();

  MonthBucket month(int idx) => switch (idx) { 1 => m1, 2 => m2, _ => m3 };

  factory QuarterBucket.fromJson(Map<String, dynamic> j) {
    final months = (j['months'] as Map<String, dynamic>? ?? const {});
    MonthBucket _mb(String k) =>
        MonthBucket.fromJson((months[k] ?? const {}) as Map<String, dynamic>);
    return QuarterBucket(
      target: (j['target'] as num?)?.toDouble() ?? 0.0,
      sales: (j['sales'] as num?)?.toDouble() ?? 0.0,
      m1: _mb('m1'),
      m2: _mb('m2'),
      m3: _mb('m3'),
    );
  }
}

class MonthBucket {
  final double target;
  final double sales;
  const MonthBucket({required this.target, required this.sales});
  const MonthBucket.empty() : target = 0.0, sales = 0.0;

  factory MonthBucket.fromJson(Map<String, dynamic> j) => MonthBucket(
    target: (j['target'] as num?)?.toDouble() ?? 0.0,
    sales: (j['sales'] as num?)?.toDouble() ?? 0.0,
  );
}

// -------- Monthly chart + Top customers
class MonthlyPoint {
  final int monthIndex;
  final String month;
  final String quarter;
  final double amountPct;
  final double qtyPct;
  final double value;
  final int qty;

  const MonthlyPoint({
    required this.monthIndex,
    required this.month,
    required this.quarter,
    required this.amountPct,
    required this.qtyPct,
    required this.value,
    required this.qty,
  });
}

class TopCompany {
  final String companyName;
  final Object? totalQty; // API can be int/num
  final Object totalFinalPrice; // API can be int/double
  final Object? totalUniquePartCodes;

  TopCompany({
    required this.companyName,
    required this.totalQty,
    required this.totalFinalPrice,
    required this.totalUniquePartCodes,
  });

  factory TopCompany.fromJson(Map<String, dynamic> j) => TopCompany(
    companyName: j['companyName'] ?? '',
    totalQty: j['totalQty'],
    totalFinalPrice: j['totalFinalPrice'] ?? 0,
    totalUniquePartCodes: j['totalUniquePartCodes'],
  );
}

class TopCompanyRanked {
  final String companyName;
  final int totalQty;
  final double totalFinalPrice;
  final double valuePercentage;
  final double qtyPercentage;

  TopCompanyRanked({
    required this.companyName,
    required this.totalQty,
    required this.totalFinalPrice,
    required this.valuePercentage,
    required this.qtyPercentage,
  });
}

// -------- NEW: Top AMs models
class TopAm {
  final String createdBy; // user id
  final Object? totalQty;
  final Object totalFinalPrice;
  final Object? totalPartCodeCount;

  TopAm({
    required this.createdBy,
    required this.totalQty,
    required this.totalFinalPrice,
    required this.totalPartCodeCount,
  });

  factory TopAm.fromJson(Map<String, dynamic> j) => TopAm(
    createdBy: (j['createdBy'] ?? '').toString(),
    totalQty: j['totalQty'],
    totalFinalPrice: j['totalFinalPrice'] ?? 0,
    totalPartCodeCount: j['totalPartCodeCount'],
  );
}

class TopAmRanked {
  final String amId;
  final String amLabel;
  final int totalQty;
  final double totalFinalPrice;
  final int totalPartCodeCount;
  final double valuePercentage;
  final double qtyPercentage;

  TopAmRanked({
    required this.amId,
    required this.amLabel,
    required this.totalQty,
    required this.totalFinalPrice,
    required this.totalPartCodeCount,
    required this.valuePercentage,
    required this.qtyPercentage,
  });
}

// -------- Top categories / products / countries
class TopCategory {
  final Object? totalQty;
  final Object totalFinalPrice;
  final Object? totalPartCodeCount;
  final String category;

  TopCategory({
    required this.totalQty,
    required this.totalFinalPrice,
    required this.totalPartCodeCount,
    required this.category,
  });

  factory TopCategory.fromJson(Map<String, dynamic> j) => TopCategory(
    totalQty: j['totalQty'],
    totalFinalPrice: j['totalFinalPrice'] ?? 0,
    totalPartCodeCount: j['totalPartCodeCount'],
    category: (j['category'] ?? '').toString(),
  );
}

class TopCategoryRanked {
  final String category;
  final int totalQty;
  final double totalFinalPrice;
  final int totalPartCodeCount;
  final double valuePercentage;
  final double qtyPercentage;

  TopCategoryRanked({
    required this.category,
    required this.totalQty,
    required this.totalFinalPrice,
    required this.totalPartCodeCount,
    required this.valuePercentage,
    required this.qtyPercentage,
  });
}

class TopProduct {
  final Object? totalQty;
  final Object totalFinalPrice;
  final String partCode;

  TopProduct({
    required this.totalQty,
    required this.totalFinalPrice,
    required this.partCode,
  });

  factory TopProduct.fromJson(Map<String, dynamic> j) => TopProduct(
    totalQty: j['totalQty'],
    totalFinalPrice: j['totalFinalPrice'] ?? 0,
    partCode: (j['partCode'] ?? '').toString(),
  );
}

class TopProductRanked {
  final String partCode;
  final int totalQty;
  final double totalFinalPrice;
  final double valuePercentage;
  final double qtyPercentage;

  TopProductRanked({
    required this.partCode,
    required this.totalQty,
    required this.totalFinalPrice,
    required this.valuePercentage,
    required this.qtyPercentage,
  });
}

class TopCountry {
  final Object? totalQty;
  final Object totalFinalPrice;
  final Object? totalPartCodeCount;
  final String country;

  TopCountry({
    required this.totalQty,
    required this.totalFinalPrice,
    required this.totalPartCodeCount,
    required this.country,
  });

  factory TopCountry.fromJson(Map<String, dynamic> j) => TopCountry(
    totalQty: j['totalQty'],
    totalFinalPrice: j['totalFinalPrice'] ?? 0,
    totalPartCodeCount: j['totalPartCodeCount'],
    country: (j['country'] ?? '').toString(),
  );
}

class TopCountryRanked {
  final String country;
  final int totalQty;
  final double totalFinalPrice;
  final int totalPartCodeCount;
  final double valuePercentage;
  final double qtyPercentage;

  TopCountryRanked({
    required this.country,
    required this.totalQty,
    required this.totalFinalPrice,
    required this.totalPartCodeCount,
    required this.valuePercentage,
    required this.qtyPercentage,
  });
}

// ---------- Trio bundle DTO ----------
class TopTrioBundle {
  final List<TopCategoryRanked> categories;
  final List<TopCountryRanked> countries;
  final List<TopProductRanked> products;
  final DashboardFilter filterUsed;

  const TopTrioBundle({
    required this.categories,
    required this.countries,
    required this.products,
    required this.filterUsed,
  });
}

// ---------- Full dashboard prefetch DTO ----------
class DashboardBundle {
  final OverallSalesData overall;
  final List<MonthlyPoint> monthly;
  final TopTrioBundle trio;
  final AmSalesTargetYear amTarget;
  final List<SalesMatrixEntry> matrix;
  const DashboardBundle({
    required this.overall,
    required this.monthly,
    required this.trio,
    required this.amTarget,
    required this.matrix,
  });
}

// ===================== AM Sales Target (gauges) =============
class AmSalesTargetYear {
  final int year;
  final AmQuarter q1, q2, q3, q4;
  const AmSalesTargetYear({
    required this.year,
    required this.q1,
    required this.q2,
    required this.q3,
    required this.q4,
  });

  const AmSalesTargetYear.empty()
      : year = -1,
        q1 = const AmQuarter.empty(),
        q2 = const AmQuarter.empty(),
        q3 = const AmQuarter.empty(),
        q4 = const AmQuarter.empty();

  AmQuarter quarter(int idx) => switch (idx) { 1 => q1, 2 => q2, 3 => q3, _ => q4 };

  factory AmSalesTargetYear.fromJson(Map<String, dynamic> j) => AmSalesTargetYear(
    year: (j['year'] as num?)?.toInt() ?? -1,
    q1: AmQuarter.fromJson((j['q1'] ?? const {}) as Map<String, dynamic>),
    q2: AmQuarter.fromJson((j['q2'] ?? const {}) as Map<String, dynamic>),
    q3: AmQuarter.fromJson((j['q3'] ?? const {}) as Map<String, dynamic>),
    q4: AmQuarter.fromJson((j['q4'] ?? const {}) as Map<String, dynamic>),
  );
}

class AmQuarter {
  final double target;
  final double sales;
  final AmMonth m1, m2, m3;

  const AmQuarter({
    required this.target,
    required this.sales,
    required this.m1,
    required this.m2,
    required this.m3,
  });

  const AmQuarter.empty()
      : target = 0,
        sales = 0,
        m1 = const AmMonth.empty(),
        m2 = const AmMonth.empty(),
        m3 = const AmMonth.empty();

  AmMonth month(int idx) => switch (idx) { 1 => m1, 2 => m2, _ => m3 };

  factory AmQuarter.fromJson(Map<String, dynamic> j) {
    final months = (j['months'] as Map<String, dynamic>? ?? const {});
    AmMonth _mb(String k) => AmMonth.fromJson((months[k] ?? const {}) as Map<String, dynamic>);
    return AmQuarter(
      target: (j['target'] as num?)?.toDouble() ?? 0.0,
      sales: (j['sales'] as num?)?.toDouble() ?? 0.0,
      m1: _mb('m1'),
      m2: _mb('m2'),
      m3: _mb('m3'),
    );
  }
}

class AmMonth {
  final double target;
  final double sales;
  const AmMonth({required this.target, required this.sales});
  const AmMonth.empty() : target = 0.0, sales = 0.0;

  factory AmMonth.fromJson(Map<String, dynamic> j) => AmMonth(
    target: (j['target'] as num?)?.toDouble() ?? 0.0,
    sales: (j['sales'] as num?)?.toDouble() ?? 0.0,
  );
}

// ============== Private parsing helpers ==============
class _QuarterBlock {
  final String quarter;
  final List<_MonthRow> months;
  _QuarterBlock({required this.quarter, required this.months});

  factory _QuarterBlock.fromJson(Map<String, dynamic> json) => _QuarterBlock(
    quarter: json['quarter'] ?? '',
    months: (json['months'] as List? ?? [])
        .map((e) => _MonthRow.fromJson(e as Map<String, dynamic>))
        .toList(),
  );
}

class _MonthRow {
  final int totalQty;
  final Object totalFinalPrice;
  final int monthIndex;
  final String month;
  final Object percentage;
  final Object qtypercentage;

  _MonthRow({
    required this.totalQty,
    required this.totalFinalPrice,
    required this.monthIndex,
    required this.month,
    required this.percentage,
    required this.qtypercentage,
  });

  factory _MonthRow.fromJson(Map<String, dynamic> j) => _MonthRow(
    totalQty: (j['totalQty'] as num?)?.toInt() ?? 0,
    totalFinalPrice: j['totalFinalPrice'] ?? 0,
    monthIndex: (j['monthIndex'] as num?)?.toInt() ?? 0, // 0..11 (API)
    month: (j['month'] ?? '').toString(),
    percentage: j['percentage'] ?? 0,
    qtypercentage: j['qtypercentage'] ?? 0,
  );
}

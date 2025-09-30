// lib/access_level/access_api.dart
import 'dart:async';
import 'package:dio/dio.dart';
import 'package:cookie_jar/cookie_jar.dart';

import '../products List/api_new.dart';
import 'access_models.dart';

/// Access Level API that reuses ApiService's Dio + CookieJar session.
class AccessApi {
  final ApiService _api;
  final Dio _dio;
  final CookieJar _cookieJar;

  // SWR caches
  List<UserAccess> _userCache = [];
  DateTime? _userCacheAt;

  List<DepartmentAccess> _deptCache = [];
  DateTime? _deptCacheAt;

  List<UserAccess> _customerCache = [];
  DateTime? _customerCacheAt;

  AccessApi(this._api)
      : _dio = _api.dio,
        _cookieJar = _api.cookieJar;

  // ---------------- USERS ----------------

  /// GET /access/user
  Future<List<UserAccess>> getUsers({bool forceRefresh = false}) async {
    await _api.ensureLogin();

    final now = DateTime.now();
    final fresh =
        _userCacheAt != null && now.difference(_userCacheAt!) < const Duration(minutes: 2);

    if (!forceRefresh && fresh && _userCache.isNotEmpty) {
      unawaited(_backgroundRefreshUsers());
      return _userCache;
    }
    return _fetchUsers();
  }

  Future<void> _backgroundRefreshUsers() async {
    try {
      await _fetchUsers();
    } catch (_) {/* ignore */}
  }

  Future<List<UserAccess>> _fetchUsers() async {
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

      final res = await _withRetry(() => _dio.get('/access/user', queryParameters: query));

      final rawList = (res.data is Map && res.data['data'] is List)
          ? (res.data['data'] as List<dynamic>)
          : const <dynamic>[];

      final batch = rawList.map((e) => UserAccess.fromJson(e as Map<String, dynamic>)).toList();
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
    _userCache = all;
    _userCacheAt = DateTime.now();
    return all;
  }

  /// POST /access/update-user
  /// Body: {"userId","tabName","value","label","accesschnage"}
  Future<void> updateUserAccess(UpdateAccessBody body) async {
    await _api.ensureLogin();

    final res = await _withRetry(
          () => _dio.post('/access/update-user', data: body.toJson()),
    );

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

  // -------------- CUSTOMERS (designation=customer) --------------

  /// GET /access/user?designation=customer[&page=&limit=&search=]
  Future<List<UserAccess>> getCustomers({
    bool forceRefresh = false,
    String? search,
  }) async {
    await _api.ensureLogin();

    final now = DateTime.now();
    final fresh =
        _customerCacheAt != null && now.difference(_customerCacheAt!) < const Duration(minutes: 2);

    if (!forceRefresh && fresh && _customerCache.isNotEmpty) {
      unawaited(_backgroundRefreshCustomers(search: search));
      return _customerCache;
    }
    return _fetchCustomers(search: search);
  }

  Future<void> _backgroundRefreshCustomers({String? search}) async {
    try {
      await _fetchCustomers(search: search);
    } catch (_) {/* ignore */}
  }

  Future<List<UserAccess>> _fetchCustomers({String? search}) async {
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

      final res = await _withRetry(() => _dio.get('/access/user', queryParameters: query));

      final rawList = (res.data is Map && res.data['data'] is List)
          ? (res.data['data'] as List<dynamic>)
          : const <dynamic>[];

      final batch = rawList.map((e) => UserAccess.fromJson(e as Map<String, dynamic>)).toList();
      all.addAll(batch);

      if (batch.length < 1000) stop = true;
      page++;
      if (batch.isEmpty && page > 2) stop = true;
    }

    all.sort((a, b) => a.id.compareTo(b.id));
    _customerCache = all;
    _customerCacheAt = DateTime.now();
    return all;
  }

  // ---------------- DEPARTMENTS ----------------

  /// GET /accesslevel/department
  Future<List<DepartmentAccess>> getDepartments({bool forceRefresh = false}) async {
    await _api.ensureLogin();

    final now = DateTime.now();
    final fresh =
        _deptCacheAt != null && now.difference(_deptCacheAt!) < const Duration(minutes: 5);

    if (!forceRefresh && fresh && _deptCache.isNotEmpty) {
      unawaited(_backgroundRefreshDepts());
      return _deptCache;
    }
    return _fetchDepartments();
  }

  Future<void> _backgroundRefreshDepts() async {
    try {
      await _fetchDepartments();
    } catch (_) {/* ignore */}
  }

  Future<List<DepartmentAccess>> _fetchDepartments() async {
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

      final res = await _withRetry(
            () => _dio.get('/accesslevel/department', queryParameters: query),
      );

      final rawList = (res.data is Map && res.data['data'] is List)
          ? (res.data['data'] as List<dynamic>)
          : const <dynamic>[];

      final batch = rawList.map((e) => DepartmentAccess.fromJson(e as Map<String, dynamic>)).toList();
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
    _deptCache = all;
    _deptCacheAt = DateTime.now();
    return all;
  }

  /// POST /accesslevel/update-department
  /// Body: {"userId","tabName","value","label","accesschnage"}
  Future<void> updateDepartmentAccess(UpdateAccessBody body) async {
    await _api.ensureLogin();

    final res = await _withRetry(
          () => _dio.post('/accesslevel/update-department', data: body.toJson()),
    );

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

  // ---------------- Retry helper ----------------
  Future<Response<dynamic>> _withRetry(Future<Response> Function() run) async {
    DioException? lastErr;
    for (var i = 0; i < 3; i++) {
      try {
        return await run();
      } on DioException catch (e) {
        lastErr = e;
        await Future.delayed(Duration(milliseconds: 200 * (i + 1)));
        final code = e.response?.statusCode ?? 0;
        if (e.type == DioExceptionType.badResponse && code >= 400) break;
      }
    }
    throw lastErr ?? Exception('Network error');
  }
}

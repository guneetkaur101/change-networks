// lib/teams/teams_api.dart
import 'dart:convert';
import 'dart:io';

import 'package:cookie_jar/cookie_jar.dart';
import 'package:dio/dio.dart';
import 'package:dio_cookie_manager/dio_cookie_manager.dart';

class UsersApi {
  // ===== Singleton =====
  static final UsersApi I = UsersApi._create();

  // ===== Config =====
  static const String _HOST = 'https://dev.api.change-networks.com';
  static const String _BASE = '$_HOST/api/v1';

  static const bool _DEBUG = true;

  final Dio _dio;
  final CookieJar _cookieJar;
  String? _bearer;
  String? _rawCookie; // provided by AuthProvider

  UsersApi._(this._dio, this._cookieJar) {
    _dio.interceptors.add(CookieManager(_cookieJar));
    _dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (opts, h) {
          // Inject auth on every request
          if (_bearer != null && _bearer!.isNotEmpty) {
            opts.headers['Authorization'] = 'Bearer $_bearer';
          }
          if (_rawCookie != null && _rawCookie!.isNotEmpty) {
            // Force cookie header for cookie-driven auth
            opts.headers[HttpHeaders.cookieHeader] = _rawCookie!;
          }
          if (_DEBUG) print('[REQ] ${opts.method} ${opts.uri}');
          h.next(opts);
        },
        onResponse: (res, h) {
          if (_DEBUG) {
            print('[RES] ${res.requestOptions.method} ${res.requestOptions.uri} → ${res.statusCode}');
          }
          h.next(res);
        },
        onError: (e, h) {
          if (_DEBUG) {
            print('[ERR] ${e.requestOptions.method} ${e.requestOptions.uri} → ${e.response?.statusCode} ${e.type} ${e.message}');
            if (e.response?.data != null) print(_pretty(e.response!.data));
          }
          h.next(e);
        },
      ),
    );
  }

  factory UsersApi._create() {
    final dio = Dio(
      BaseOptions(
        baseUrl: _BASE,
        connectTimeout: const Duration(seconds: 20),
        receiveTimeout: const Duration(seconds: 20),
        sendTimeout: const Duration(seconds: 20),
        headers: {
          HttpHeaders.contentTypeHeader: 'application/json',
          HttpHeaders.acceptHeader: 'application/json',
        },
        responseType: ResponseType.json,
      ),
    );
    return UsersApi._(dio, CookieJar());
  }

  // ===== Auth plumbed from AuthProvider =====
  void updateCookie(String? cookie) async {
    _rawCookie = cookie;
    if (cookie == null || cookie.isEmpty) {
      // Clear cookie jar too
      await _cookieJar.deleteAll();
      return;
    }
    // Also persist into cookie jar for any redirects / internal usage
    try {
      final parts = cookie.split(';');
      final kv = parts.isNotEmpty ? parts.first.trim() : '';
      if (kv.contains('=')) {
        final name = kv.substring(0, kv.indexOf('=')).trim();
        final value = kv.substring(kv.indexOf('=') + 1).trim();
        final c = Cookie(name, value)
          ..httpOnly = false
          ..secure = false
          ..path = '/';
        await _cookieJar.saveFromResponse(Uri.parse(_HOST), [c]);
        await _cookieJar.saveFromResponse(Uri.parse(_BASE), [c]);
      }
    } catch (_) {/* ignore */}
  }

  void updateBearer(String? token) {
    _bearer = token;
  }

  // ===== Access / Me =====
  /// Tolerant GET-me: supports the observed production path and a few fallbacks.
  Future<Map<String, dynamic>?> getMe() async {
    final candidates = <String>[
      '/admin/me',       // matches your sample exactly
      '/admin/get-me',
      '/admin/getMe',
      '/auth/me',
      '/me',
    ];
    for (final path in candidates) {
      try {
        final r = await _dio.get(path);
        if ((r.statusCode ?? 500) >= 400) continue;
        final data = r.data;
        if (data is Map) {
          // Shape: { success, message, data: {...} } OR just {...}
          final m = data['data'] is Map
              ? (data['data'] as Map).cast<String, dynamic>()
              : data.cast<String, dynamic>();
          return m;
        }
      } catch (_) {
        // try next path
      }
    }
    return null;
  }

  /// Returns the raw access string for teams, e.g. "access=EV;" or "access=V" or "access=NA"
  Future<String?> getAccessTeamsRaw() async {
    final me = await getMe();
    if (me == null) return null;
    final acc = (me['access'] as Map?)?.cast<String, dynamic>() ?? const {};
    return (acc['teams'] ?? acc['Teams'] ?? '').toString();
  }

  // ===== Users =====
  /// GET /users/get-all-users
  Future<List<User>> getAllUsers() async {
    final r = await _dio.get('/users/get-all-users');
    _ensureOk(r, 'Failed to load users');
    final list = (r.data is Map ? r.data['data'] : r.data) as List? ?? const [];
    return list.map((e) => User.fromJson((e as Map).cast<String, dynamic>())).toList();
  }

  Future<void> updateUserStatus({required String id, required bool active}) async {
    final r = await _dio.post('/users/update-user-status', data: {
      'id': id,
      'status': active ? 'active' : 'inActive',
    });
    _ensureOk(r, 'Failed to update status');
  }

  Future<void> deleteUser(String id) async {
    final r = await _dio.delete('/users/delete', queryParameters: {'id': id});
    _ensureOk(r, 'Failed to delete user');
  }

  Future<void> addUser({
    required String fullName,
    required String email,
    String? whatsapp,
    String? mobile,
    required String departmentId, // ID from dept API
    required String designation,
    required String role, // admin | manager | subAdmin
    required String password,
    required String confirmPassword,
    String userProfilePic = '',
  }) async {
    final r = await _dio.post('/users/add-user', data: {
      'fullName': fullName,
      'email': email,
      'whatsapp': whatsapp ?? '',
      'mobile': mobile ?? '',
      'department': departmentId, // ID for ADD
      'designation': designation,
      'role': role,
      'password': password,
      'confirmPassword': confirmPassword,
      'userProfilePic': userProfilePic,
    });
    _ensureOk(r, 'Failed to add user');
  }

  Future<void> editUser({
    required String id,
    required String fullName,
    required String email,
    String? whatsapp,
    String? mobile,
    required String deptName, // NAME for EDIT (backend expects name here)
    required String designation,
    required String role,
    String password = '',
    String userProfilePic = '',
  }) async {
    final r = await _dio.post('/users/edit-user', data: {
      '_id': id,
      'fullName': fullName,
      'email': email,
      'whatsapp': whatsapp ?? '',
      'mobile': mobile ?? '',
      'dept': deptName, // NAME here
      'designation': designation,
      'role': role,
      'password': password,
      'userProfilePic': userProfilePic,
    });
    _ensureOk(r, 'Failed to edit user');
  }

  // ===== Limits =====
  Future<UserLimits> getUserLimits(String userId) async {
    final r = await _dio.get('/admin/get-lock-limit', queryParameters: {'id': userId});
    _ensureOk(r, 'Failed to get limits');
    final data = (r.data as Map?)?['data'] as Map?;
    final lim = (data?['limits'] as Map?) ?? const <String, dynamic>{};
    return UserLimits.fromJson(lim.cast<String, dynamic>());
  }

  Future<void> updateUserLimits({
    required String userId,
    required int vip,
    required int po,
    required int quoted,
    required int prospects,
  }) async {
    final r = await _dio.put('/admin/update-lock-limit', queryParameters: {
      'id': userId, 'VIP': vip, 'PO': po, 'Quoted': quoted, 'Prospects': prospects,
    });
    _ensureOk(r, 'Failed to update user limits');
  }

  Future<void> updateAllUsersLimits({
    required int vip,
    required int po,
    required int quoted,
    required int prospects,
  }) async {
    final r = await _dio.put('/admin/update-lock-limit-all', queryParameters: {
      'VIP': vip, 'PO': po, 'Quoted': quoted, 'Prospects': prospects,
    });
    _ensureOk(r, 'Failed to update limits for all users');
  }

  // ===== Departments =====
  Future<List<Department>> getDepartments() async {
    final r = await _dio.get('/accesslevel/department');
    _ensureOk(r, 'Failed to load departments');
    final list = (r.data is Map ? r.data['data'] : r.data) as List? ?? const [];
    return list.map((e) => Department.fromJson((e as Map).cast<String, dynamic>())).toList();
  }

  // ===== Utils =====
  void _ensureOk(Response res, String fallbackMsg) {
    final ok = (res.statusCode ?? 500) < 400;
    if (!ok) {
      final msg = (res.data is Map && res.data['message'] != null)
          ? res.data['message'].toString()
          : fallbackMsg;
      throw DioException(requestOptions: res.requestOptions, response: res, message: msg);
    }
  }

  static String _pretty(dynamic data) {
    if (data == null) return 'null';
    try {
      if (data is String) return data.length > 2048 ? '${data.substring(0, 2048)}…' : data;
      final txt = const JsonEncoder.withIndent('  ').convert(data);
      return txt.length > 2048 ? '${txt.substring(0, 2048)}…' : txt;
    } catch (_) {
      final s = data.toString();
      return s.length > 2048 ? '${s.substring(0, 2048)}…' : s;
    }
  }
}

// ===== Models =====
class User {
  final String id;
  final String fullName;
  final String email;
  final String dept;
  final String designation;
  final String role;
  final String status;

  final UserLimits? limits;
  final DateTime? lastLoggedIn;
  final DateTime? lastLoggedOut;

  User({
    required this.id,
    required this.fullName,
    required this.email,
    required this.dept,
    required this.designation,
    required this.role,
    required this.status,
    this.limits,
    this.lastLoggedIn,
    this.lastLoggedOut,
  });

  factory User.fromJson(Map<String, dynamic> j) {
    DateTime? _dt(dynamic v) => v == null ? null : DateTime.tryParse(v.toString());
    return User(
      id: (j['_id'] ?? '').toString(),
      fullName: (j['fullName'] ?? '').toString(),
      email: (j['email'] ?? '').toString(),
      dept: (j['dept'] ?? '').toString(),
      designation: (j['designation'] ?? '').toString(),
      role: (j['role'] ?? '').toString(),
      status: (j['status'] ?? '').toString(),
      limits: (j['limits'] is Map)
          ? UserLimits.fromJson((j['limits'] as Map).cast<String, dynamic>())
          : null,
      lastLoggedIn: _dt(j['lastLoggedIn']),
      lastLoggedOut: _dt(j['lastLoggedOut']),
    );
  }
}

class Department {
  final String id, name;
  Department({required this.id, required this.name});
  factory Department.fromJson(Map<String, dynamic> j) =>
      Department(id: j['_id'].toString(), name: (j['dept'] ?? '').toString());
}

class UserLimits {
  final int vipLimit, vipLocked;
  final int poLimit, poLocked;
  final int quotedLimit, quotedLocked;
  final int prospectsLimit, prospectsLocked;

  UserLimits({
    required this.vipLimit,
    required this.vipLocked,
    required this.poLimit,
    required this.poLocked,
    required this.quotedLimit,
    required this.quotedLocked,
    required this.prospectsLimit,
    required this.prospectsLocked,
  });

  factory UserLimits.fromJson(Map<String, dynamic> j) {
    Map<String, dynamic> _b(String k) => (j[k] as Map?)?.cast<String, dynamic>() ?? {};
    int _i(Map v, String k) => (v[k] ?? 0) is int ? v[k] : int.tryParse('${v[k]}') ?? 0;
    final vip = _b('VIP'), po = _b('PO'), q = _b('Quoted'), pr = _b('Prospects');
    return UserLimits(
      vipLimit: _i(vip, 'limit'),      vipLocked: _i(vip, 'count'),
      poLimit: _i(po, 'limit'),        poLocked: _i(po, 'count'),
      quotedLimit: _i(q, 'limit'),     quotedLocked: _i(q, 'count'),
      prospectsLimit: _i(pr, 'limit'), prospectsLocked: _i(pr, 'count'),
    );
  }
}

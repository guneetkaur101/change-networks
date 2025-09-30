// lib/profile/profile_api.dart
import 'dart:io';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:cookie_jar/cookie_jar.dart';
import 'package:dio/dio.dart';
import 'package:dio_cookie_manager/dio_cookie_manager.dart';

// For AES-CBC password encryption (as per your reference)
import 'package:crypto/crypto.dart';
import 'package:encrypt/encrypt.dart' as encrypt;

/// ===== Models =====

class LimitCounter {
  final int limit;
  final int count;
  const LimitCounter({required this.limit, required this.count});

  factory LimitCounter.fromJson(Map<String, dynamic> j) => LimitCounter(
    limit: (j['limit'] ?? 0) is int ? j['limit'] : int.tryParse('${j['limit']}') ?? 0,
    count: (j['count'] ?? 0) is int ? j['count'] : int.tryParse('${j['count']}') ?? 0,
  );
}

class Profile {
  final String id;
  final String fullName;
  final String email;
  final String whatsapp;
  final String mobile;
  final String dept;
  final String designation;
  final String status;
  final String role;
  final String softDelete;
  final String userProfilePic;
  final Map<String, String> access;
  final Map<String, LimitCounter> limits;
  final DateTime? createdAt, updatedAt, lastLoggedIn, lastLoggedOut;

  const Profile({
    required this.id,
    required this.fullName,
    required this.email,
    required this.whatsapp,
    required this.mobile,
    required this.dept,
    required this.designation,
    required this.status,
    required this.role,
    required this.softDelete,
    required this.userProfilePic,
    required this.access,
    required this.limits,
    this.createdAt,
    this.updatedAt,
    this.lastLoggedIn,
    this.lastLoggedOut,
  });

  factory Profile.fromJson(Map<String, dynamic> j) {
    DateTime? p(v) { try { return DateTime.parse('$v').toLocal(); } catch (_) { return null; } }
    final accessRaw = (j['access'] ?? {}) as Map<String, dynamic>;
    final limitsRaw = (j['limits'] ?? {}) as Map<String, dynamic>;
    return Profile(
      id: (j['_id'] ?? j['id'] ?? '').toString(),
      fullName: (j['fullName'] ?? j['name'] ?? '').toString(),
      email: (j['email'] ?? '').toString(),
      whatsapp: (j['whatsapp'] ?? '').toString(),
      mobile: (j['mobile'] ?? '').toString(),
      dept: (j['dept'] ?? '').toString(),
      designation: (j['designation'] ?? '').toString(),
      status: (j['status'] ?? '').toString(),
      role: (j['role'] ?? '').toString(),
      softDelete: (j['softDelete'] ?? '').toString(),
      userProfilePic: (j['userProfilePic'] ?? '').toString(),
      access: {for (final e in accessRaw.entries) e.key: '${e.value}'},
      limits: {for (final e in limitsRaw.entries) e.key: LimitCounter.fromJson((e.value ?? {}) as Map<String, dynamic>)},
      createdAt: p(j['createdAt']),
      updatedAt: p(j['updatedAt']),
      lastLoggedIn: p(j['lastLoggedIn']),
      lastLoggedOut: p(j['lastLoggedOut']),
    );
  }
}

/// ===== Encryption (from your reference) =====
/// AES-256-CBC; key = sha256(secretKey); returns "ivHex:ctHex"
class EncryptionHelper {
  static String encryptPassword(String plainText, String secretKey) {
    final key = encrypt.Key.fromBase16(sha256.convert(utf8.encode(secretKey)).toString());
    final ivBytes = List<int>.generate(16, (_) => Random.secure().nextInt(256));
    final iv = encrypt.IV(Uint8List.fromList(ivBytes));
    final encrypter = encrypt.Encrypter(encrypt.AES(key, mode: encrypt.AESMode.cbc));
    final encrypted = encrypter.encrypt(plainText, iv: iv);
    return iv.base16 + ':' + encrypted.base16;
  }
}

/// ===== API (WL-style cookie session) =====
class ProfileApiService {
  static const String _base = 'https://dev.api.change-networks.com/api/v1';

  // Hardcoded credentials (login cookie)
  static const String _email = 'test3@gmail.com';
  static const String _password =
      '4232357dec613dde288dc132ae6882ab:bfeeec22d1eff899e2866db8dd75952f';

  // Must match backend's secretKey used in Node.js crypto (from your reference)
  static const String _secretKey =
      '7a2d70b731859b495206127586f6d877fc0f6dd41ebae3eff951f7ba2e1fc97e';

  final Dio _dio;
  final CookieJar _cookieJar;

  ProfileApiService._(this._dio, this._cookieJar);

  factory ProfileApiService() {
    final dio = Dio(
      BaseOptions(
        baseUrl: _base,
        headers: {HttpHeaders.contentTypeHeader: 'application/json'},
        validateStatus: (s) => s != null && s >= 200 && s < 500,
        connectTimeout: const Duration(seconds: 20),
        receiveTimeout: const Duration(seconds: 20),
        sendTimeout: const Duration(seconds: 20),
      ),
    );
    final jar = CookieJar();
    dio.interceptors.add(CookieManager(jar));
    dio.interceptors.add(LogInterceptor(
      requestBody: false, requestHeader: false, responseBody: false, responseHeader: false,
    ));
    return ProfileApiService._(dio, jar);
  }

  bool _is2xx(Response res) => (res.statusCode ?? 0) >= 200 && (res.statusCode ?? 0) < 300;

  bool _ok(Response res) {
    if (!_is2xx(res)) return false;
    final d = res.data;
    if (d is Map) {
      final msg = (d['message'] ?? d['msg'] ?? '').toString().toLowerCase();
      if (d['success'] == true) return true;
      if (msg.contains('success')) return true;
    }
    return true; // treat non-Map 2xx as ok
  }

  String _msg(Response res, {String fallback = 'Request failed'}) {
    final d = res.data;
    if (d is Map) {
      for (final k in const ['message', 'msg', 'error', 'detail', 'reason', 'status']) {
        final v = d[k];
        if (v is String && v.trim().isNotEmpty) return v;
        if (v is List && v.isNotEmpty) return v.join(', ');
      }
      return fallback;
    }
    if (d is List) return d.isEmpty ? fallback : d.join(', ');
    if (d is String && d.trim().isNotEmpty) return d;
    return fallback;
  }

  /// ---------- AUTH ----------
  Future<void> login() async {
    final res = await _dio.post('/admin/login', data: {'email': _email, 'password': _password});
    if (!_ok(res)) {
      throw Exception(_msg(res, fallback: 'Login failed'));
    }
  }

  Future<void> logout() async {
    try { await _cookieJar.deleteAll(); } catch (_) {}
  }

  /// ---------- PROFILE ----------
  Future<Profile> getProfile() async {
    final res = await _dio.get('/admin/me');
    if (_is2xx(res)) {
      final root = res.data;
      if (root is Map) {
        final success = root['success'] == true;
        final data = root['data'];
        if (success && data is Map<String, dynamic>) {
          return Profile.fromJson(data);
        }
      }
    }
    throw Exception(_msg(res, fallback: 'Fetch profile failed'));
  }

  Future<void> updateBasicInfo({
    required String fullName,
    required String whatsapp,
    required String mobile,
    String userProfilePic = '',
  }) async {
    final res = await _dio.put(
      '/admin/edit_profile_level_v1',
      data: {
        'fullName': fullName,
        'whatsapp': whatsapp,
        'mobile': mobile,
        'userProfilePic': userProfilePic,
      },
    );
    if (!_ok(res)) {
      throw Exception(_msg(res, fallback: 'Save failed'));
    }
  }

  /// ---------- PASSWORD (PUT /admin/update-pwd) ----------
  Future<void> changePassword({
    required String currentPlain,
    required String newPlain,
    required String confirmPlain,
  }) async {
    // Encrypt all three with the shared secret (AES-256-CBC; iv:ct hex)
    final encCurrent  = EncryptionHelper.encryptPassword(currentPlain, _secretKey);
    final encNew      = EncryptionHelper.encryptPassword(newPlain, _secretKey);
    final encConfirm  = EncryptionHelper.encryptPassword(confirmPlain, _secretKey);

    final res = await _dio.put(
      '/admin/update-pwd',
      data: {
        'currentPassword': encCurrent,
        'newPassword': encNew,
        'confirmPassword': encConfirm,
      },
    );
    if (!_ok(res)) {
      throw Exception(_msg(res, fallback: 'Change password failed'));
    }
  }
}

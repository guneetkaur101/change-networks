// lib/services/me_service.dart
import 'dart:convert';
import 'package:change_user/user_acess/user_me.dart';
import 'package:http/http.dart' as http;

import '../services/auth_service.dart';

class MeService {
  /// Normalizes a raw Set-Cookie string to a Cookie header.
  static String _toCookieHeader(String raw) {
    // Grabs all name=value pairs safely (ignores attributes like Path, HttpOnly, Expires, etc.)
    final reg = RegExp(r'(^|,)\s*([^=;,]+)=([^;,\r\n]+)');
    final pairs = <String>[];
    for (final m in reg.allMatches(raw)) {
      final name = m.group(2)?.trim();
      final value = m.group(3)?.trim();
      if (name != null && value != null) pairs.add('$name=$value');
    }
    return pairs.toSet().join('; ');
  }

  static Future<UserMe?> fetchMe(String cookieFromAuthProvider) async {
    final url = Uri.parse('${AuthService.baseUrl}/api/v1/admin/me');

    // Some backends work if you pass raw set-cookie back; normalize to be safe.
    final cookieHeader = cookieFromAuthProvider.contains('Path=')
        ? _toCookieHeader(cookieFromAuthProvider)
        : cookieFromAuthProvider;

    try {
      final resp = await http.get(url, headers: {
        'Cookie': cookieHeader,
      });
      if (resp.statusCode == 200) {
        final body = jsonDecode(resp.body) as Map<String, dynamic>;
        if (body['success'] == true) {
          return UserMe.fromJson(body);
        }
      }
    } catch (_) {
      // swallow; you'll still just see fewer tabs
    }
    return null;
  }
}

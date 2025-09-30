// lib/models/access_models.dart
import 'package:flutter/foundation.dart';

/// Parses strings like: "access=EV;col-price=EV;..."
class AccessFlags {
  final Map<String, String> raw;
  const AccessFlags(this.raw);

  factory AccessFlags.fromServer(Map<String, dynamic>? m) {
    if (m == null) return const AccessFlags({});
    return AccessFlags(m.map((k, v) => MapEntry(k, (v ?? '').toString())));
  }

  /// Returns 'EV' | 'V' | 'NA' | ''
  String getAccess(String moduleKey) {
    final def = raw[moduleKey] ?? '';
    for (final part in def.split(';')) {
      final kv = part.split('=');
      if (kv.length == 2 && kv[0].trim() == 'access') {
        return kv[1].trim();
      }
    }
    return '';
  }

  bool canView(String moduleKey) {
    final a = getAccess(moduleKey);
    return a == 'V' || a == 'EV';
  }

  bool visible(String moduleKey) => canView(moduleKey);
}

class UserMe {
  final String id;
  final String fullName;
  final String role;
  final AccessFlags access;

  UserMe({
    required this.id,
    required this.fullName,
    required this.role,
    required this.access,
  });

  factory UserMe.fromJson(Map<String, dynamic> json) {
    final d = json['data'] as Map<String, dynamic>? ?? {};
    return UserMe(
      id: (d['_id'] ?? '').toString(),
      fullName: (d['fullName'] ?? '').toString(),
      role: (d['role'] ?? '').toString(),
      access: AccessFlags.fromServer(d['access'] as Map<String, dynamic>?),
    );
  }
}

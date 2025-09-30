// lib/models/access_models.dart

class AccessFlags {
  final Map<String, String> raw;

  AccessFlags(this.raw);

  factory AccessFlags.fromJson(Map<String, dynamic> json) =>
      AccessFlags(json.map((k, v) => MapEntry(k, v?.toString() ?? '')));

  /// Extract "access=" code (EV|V|NA) from a module string like:
  /// "access=EV;col-price=EV;..."
  String getAccess(String moduleKey) {
    final def = raw[moduleKey] ?? '';
    for (final part in def.split(';')) {
      final kv = part.split('=');
      if (kv.length == 2 && kv[0].trim() == 'access') {
        return kv[1].trim();
      }
    }
    return 'NA';
  }

  /// Return a copy with the "access=" value of a given module replaced.
  AccessFlags copyWith({String? module, String? newAccess}) {
    if (module == null || newAccess == null) return this;
    final updated = Map<String, String>.from(raw);
    final old = updated[module] ?? '';
    final parts = old.isEmpty ? <String>[] : old.split(';');

    bool replaced = false;
    for (int i = 0; i < parts.length; i++) {
      final p = parts[i].trim();
      if (p.startsWith('access=')) {
        parts[i] = 'access=$newAccess';
        replaced = true;
        break;
      }
    }
    if (!replaced) parts.insert(0, 'access=$newAccess');
    updated[module] = parts.where((s) => s.isNotEmpty).join(';');

    return AccessFlags(updated);
  }
}

class UserAccess {
  final String id;
  final String fullName;
  final String email;
  final String dept;
  final String role;
  final String status;
  final AccessFlags access;

  UserAccess({
    required this.id,
    required this.fullName,
    required this.email,
    required this.dept,
    required this.role,
    required this.status,
    required this.access,
  });

  factory UserAccess.fromJson(Map<String, dynamic> json) => UserAccess(
    id: json['_id']?.toString() ?? '',
    fullName: json['fullName']?.toString() ?? '',
    email: json['email']?.toString() ?? '',
    dept: json['dept']?.toString() ?? '',
    role: json['role']?.toString() ?? '',
    status: json['status']?.toString() ?? '',
    access: AccessFlags.fromJson((json['access'] ?? {}) as Map<String, dynamic>),
  );

  UserAccess copyWith({AccessFlags? access}) => UserAccess(
    id: id,
    fullName: fullName,
    email: email,
    dept: dept,
    role: role,
    status: status,
    access: access ?? this.access,
  );
}

class DepartmentAccess {
  final String id;
  final String dept;
  final AccessFlags access;

  DepartmentAccess({
    required this.id,
    required this.dept,
    required this.access,
  });

  factory DepartmentAccess.fromJson(Map<String, dynamic> json) => DepartmentAccess(
    id: json['_id']?.toString() ?? '',
    dept: json['dept']?.toString() ?? '',
    access: AccessFlags.fromJson((json['access'] ?? {}) as Map<String, dynamic>),
  );

  DepartmentAccess copyWith({AccessFlags? access}) => DepartmentAccess(
    id: id,
    dept: dept,
    access: access ?? this.access,
  );
}

class UpdateAccessBody {
  final String userId;   // NOTE: API uses "userId" for both users and departments
  final String tabName;  // e.g. "priceList"
  final String value;    // "EV" | "V" | "NA"
  final String label;    // "edit" | "view" | "no"
  final String accesschnage;

  UpdateAccessBody({
    required this.userId,
    required this.tabName,
    required this.value,
    required this.label,
    this.accesschnage = 'access',
  });

  Map<String, dynamic> toJson() => {
    'userId': userId,
    'tabName': tabName,
    'value': value,
    'label': label,
    'accesschnage': accesschnage,
  };
}

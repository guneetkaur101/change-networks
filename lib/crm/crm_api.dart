// lib/services/crm_api.dart
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:excel/excel.dart';

/// =====================
/// Models
/// =====================

class AmUser {
  final String id;
  final String name;
  const AmUser({required this.id, required this.name});

  factory AmUser.fromJson(Map<String, dynamic> j) => AmUser(
    id: (j['_id'] ?? j['id'] ?? '').toString(),
    name: (j['fullName'] ?? j['name'] ?? '').toString(),
  );
}

class Customer {
  final String id;
  final String email;
  final String companyName;
  final String fullName;
  final String partnerType; // category/bucket
  final String status; // lock / lifecycle
  final String? amId;
  final String? amName;

  final String? secondaryEmail;
  final String? mobile;
  final String? whatsapp;
  final String? country;
  final String? state;
  final String? city;
  final String? countryIso2;

  final DateTime? createdAt;
  final DateTime? updatedAt;
  final DateTime? lockedAt;

  Customer({
    required this.id,
    required this.email,
    required this.companyName,
    required this.fullName,
    required this.partnerType,
    required this.status,
    this.amId,
    this.amName,
    this.secondaryEmail,
    this.mobile,
    this.whatsapp,
    this.country,
    this.state,
    this.city,
    this.countryIso2,
    this.createdAt,
    this.updatedAt,
    this.lockedAt,
  });

  factory Customer.fromJson(Map<String, dynamic> j) {
    DateTime? _dt(dynamic v) {
      if (v == null) return null;
      if (v is int) {
        // millis
        return DateTime.fromMillisecondsSinceEpoch(v);
      }
      return DateTime.tryParse(v.toString());
    }

    String? _firstSecondary(dynamic v) {
      if (v is List && v.isNotEmpty) {
        final e = v.first;
        if (e is Map && (e['email'] ?? '').toString().isNotEmpty) {
          return e['email'].toString();
        }
        return e.toString();
      }
      if (v is String && v.isNotEmpty) return v;
      return null;
    }

    final id = (j['_id'] ?? j['id'] ?? '').toString();

    // partnerType is messy on server: normalize the likely fields
    final partnerType = (j['partnerType'] ??
        j['category'] ??
        j['statusCategory'] ??
        j['type'] ??
        j['status'] ??
        '')
        .toString();

    // status / lock flag
    final status = (j['lockStatus'] ?? j['status'] ?? '').toString();

    // AM id/name may come in various shapes
    final amId = (() {
      final a = j['amId'] ?? j['am'] ?? j['am_id'];
      final s = (a ?? '').toString();
      return s.isEmpty ? null : s;
    })();

    final amName = (() {
      final a = j['amName'] ?? j['am_name'] ?? j['amname'];
      final s = (a ?? '').toString();
      return s.isEmpty ? null : s;
    })();

    return Customer(
      id: id,
      email: (j['email'] ?? '').toString(),
      companyName: (j['companyName'] ?? j['company'] ?? '').toString(),
      fullName:
      (j['fullName'] ?? j['name'] ?? j['companyName'] ?? '').toString(),
      partnerType: partnerType,
      status: status,
      amId: amId,
      amName: amName,
      secondaryEmail: _firstSecondary(j['secondaryEmail']),
      mobile:
      (j['mobile'] ?? '').toString().isEmpty ? null : j['mobile'].toString(),
      whatsapp: (j['whatsapp'] ?? '').toString().isEmpty
          ? null
          : j['whatsapp'].toString(),
      country: (j['country'] ?? '').toString().isEmpty
          ? null
          : j['country'].toString(),
      state:
      (j['state'] ?? '').toString().isEmpty ? null : j['state'].toString(),
      city: (j['city'] ?? '').toString().isEmpty ? null : j['city'].toString(),
      countryIso2: (j['countryIso2'] ?? j['iso2'] ?? '').toString().isEmpty
          ? null
          : (j['countryIso2'] ?? j['iso2']).toString(),
      createdAt: _dt(j['createdAt'] ?? j['created_at']),
      updatedAt: _dt(j['updatedAt'] ?? j['updated_at']),
      lockedAt: _dt(j['lockedAt'] ?? j['locked_date'] ?? j['lockedDate']),
    );
  }
}

class ImportSummary {
  final int totalRows;
  final int added;
  final int skipped;
  final int failed;
  final List<String> errors;

  ImportSummary({
    required this.totalRows,
    required this.added,
    required this.skipped,
    required this.failed,
    required this.errors,
  });

  @override
  String toString() => jsonEncode({
    'totalRows': totalRows,
    'added': added,
    'skipped': skipped,
    'failed': failed,
    'errors': errors,
  });
}

/// =====================
/// API Client (cookie-based)
/// =====================
class CrmApi {
  final Dio _dio;
  String? _cookie; // auth provider cookie

  static const _base = 'https://dev.api.change-networks.com/api/v1';

  CrmApi._(this._dio);

  factory CrmApi() {
    final dio = Dio(
      BaseOptions(
        baseUrl: _base,
        connectTimeout: const Duration(seconds: 20),
        receiveTimeout: const Duration(seconds: 20),
        sendTimeout: const Duration(seconds: 20),
        headers: {'Content-Type': 'application/json'},
        validateStatus: (s) => s != null && s >= 200 && s < 500,
      ),
    );
    return CrmApi._(dio);
  }

  /// Call this whenever AuthProvider cookie changes
  void updateCookie(String? cookie) {
    _cookie = cookie;
  }

  Options _withCookie([Options? inOpts]) {
    final o = inOpts ?? Options();
    final headers = Map<String, dynamic>.from(o.headers ?? {});
    if ((_cookie ?? '').isNotEmpty) {
      headers['Cookie'] = _cookie!;
    } else {
      headers.remove('Cookie');
    }
    return o.copyWith(headers: headers);
  }

  // -------- Endpoints (paths)
  static const _getCustomer = '/customer-list/get-customer';
  static const _getCustomerById = '/customer-list/get-customer-By-ID';
  static const _updateCustomers = '/customer-list/update-customers';
  static const _lockCustomer = '/customer-list/lock-customer';
  static const _unlockCustomer = '/customer-list/unlock-customer';
  static const _addCustomers = '/customer-list/add-customers';
  static const _salesAmInfo = '/admin/sales-am-info';
  static const _me = '/admin/me';

  /// Fetch AMs (id -> name)
  Future<List<AmUser>> getSalesAms() async {
    final r = await _dio.get(_salesAmInfo, options: _withCookie());
    final list = (r.data is Map ? r.data['data'] : r.data) as List? ?? const [];
    return list
        .map((e) => AmUser.fromJson(e as Map<String, dynamic>))
        .toList();
    // No throw on 401 — caller can degrade gracefully
  }

  /// List customers (paged)
  Future<List<Customer>> getCustomers({
    String? search,
    String? partnerType,
    String? status,
    int page = 1,
    int limit = 100,
    CancelToken? cancelToken,
  }) async {
    final q = <String, dynamic>{
      'page': page,
      'limit': limit,
      'perPage': limit,
      'size': limit,
    };
    if ((search ?? '').trim().isNotEmpty) q['search'] = search!.trim();
    if ((partnerType ?? '').trim().isNotEmpty) {
      q['partnerType'] = partnerType!.trim();
    }
    if ((status ?? '').trim().isNotEmpty) q['status'] = status!.trim();

    final r = await _dio.get(
      _getCustomer,
      queryParameters: q,
      cancelToken: cancelToken,
      options: _withCookie(),
    );
    final list = (r.data is Map ? r.data['data'] : r.data) as List? ?? const [];
    return list
        .map((e) => Customer.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  /// Fast Locked load: one big page via partnerType=Locked (server dependent).
  Future<List<Customer>> getLockedCustomersFast(
      {String? search, int limit = 1000}) async {
    final q = <String, dynamic>{
      'partnerType': 'Locked',
      'page': 1,
      'limit': limit,
      'perPage': limit,
      'size': limit,
      if ((search ?? '').trim().isNotEmpty) 'search': search!.trim(),
    };
    final r =
    await _dio.get(_getCustomer, queryParameters: q, options: _withCookie());
    final list = (r.data is Map ? r.data['data'] : r.data) as List? ?? const [];
    return list
        .map((e) => Customer.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  /// Optional background prefetch for Locked tab (subsequent pages)
  Future<List<Customer>> prefetchLockedRemaining(
      {int startPage = 2, int limit = 1000}) async {
    final List<Customer> all = [];
    int page = startPage;
    final Set<String> seen = {};
    while (true) {
      final q = {
        'partnerType': 'Locked',
        'page': page,
        'limit': limit,
        'perPage': limit,
        'size': limit,
      };
      final r =
      await _dio.get(_getCustomer, queryParameters: q, options: _withCookie());
      final list = (r.data is Map ? r.data['data'] : r.data) as List? ?? const [];
      if (list.isEmpty) break;
      for (final e in list) {
        final c = Customer.fromJson(e as Map<String, dynamic>);
        if (seen.add(c.id)) all.add(c);
      }
      if (list.length < limit) break;
      page++;
    }
    return all;
  }

  /// Details by ID
  Future<Customer> getCustomerById(String id) async {
    final r =
    await _dio.put(_getCustomerById, data: {'id': id}, options: _withCookie());
    final data =
    (r.data is Map ? r.data['data'] : r.data) as Map<String, dynamic>;
    return Customer.fromJson(data);
  }

  /// Update single customer (edit dialog).
  Future<void> upsertCustomer(Map<String, dynamic> input) async {
    final payload = <String, dynamic>{
      if (input['id'] != null) '_id': input['id'],
      'email': input['email'],
      'companyName': input['companyName'],
      'fullName': input['fullName'],
      // Map UI "partnerType" to server's status-like field for compatibility
      'status': input['partnerType'] ?? input['status'],
      if (input['am'] != null) 'amName': input['am'],
      if (input['amId'] != null) 'amId': input['amId'],
      if (input['mobile'] != null) 'mobile': input['mobile'],
      if (input['whatsapp'] != null) 'whatsapp': input['whatsapp'],
      if (input['country'] != null) 'country': input['country'],
      if (input['state'] != null) 'state': input['state'],
      if (input['city'] != null) 'city': input['city'],
      if (input['countryIso2'] != null) 'countryIso2': input['countryIso2'],
    };

    // normalize secondaryEmail
    final se = input['secondaryEmail'];
    if (se != null) {
      if (se is List && se.isNotEmpty) {
        final first = se.first;
        if (first is Map && first['email'] is String) {
          payload['secondaryEmail'] = first['email'];
        } else {
          payload['secondaryEmail'] = first.toString();
        }
      } else if (se is String) {
        payload['secondaryEmail'] = se;
      }
    }

    final r =
    await _dio.post(_updateCustomers, data: payload, options: _withCookie());
    final code = r.statusCode ?? 500;
    if (code < 200 || code >= 300) {
      final msg = (r.data is Map && r.data['message'] != null)
          ? r.data['message'].toString()
          : 'Update failed';
      throw Exception(msg);
    }
  }

  /// Add a single customer (status always "active")
  Future<void> addCustomer({
    required String email,
    required String companyName,
    required String amId,
    required String fullName,
    String? secondaryEmail,
    String? country,
    String? whatsapp,
    String? mobile,
    String? state,
    String? city,
    String? countryIso2,
  }) async {
    final payload = <String, dynamic>{
      'email': email.trim(),
      'companyName': companyName.trim(),
      'amId': amId.trim(),
      'status': 'active',
      'fullName': fullName.trim(),
      if (secondaryEmail != null && secondaryEmail.trim().isNotEmpty)
        'secondaryEmail': secondaryEmail.trim(),
      if (country != null) 'country': country,
      if (whatsapp != null) 'whatsapp': whatsapp,
      if (mobile != null) 'mobile': mobile,
      if (state != null) 'state': state,
      if (city != null) 'city': city,
      if (countryIso2 != null) 'countryIso2': countryIso2,
      // Some servers also expect:
      'am': amId.trim(),
    };

    final r =
    await _dio.post(_addCustomers, data: payload, options: _withCookie());

    final code = r.statusCode ?? 500;
    final okStatus = code >= 200 && code < 300;

    bool successFlag = true;
    String? serverMsg;

    if (r.data is Map) {
      final m = r.data as Map;
      successFlag = (m['success'] == true) ||
          ((m['message']?.toString().toLowerCase() ?? '')
              .contains('success'));
      serverMsg = m['message']?.toString();
    }

    if (!okStatus || !successFlag) {
      throw Exception(
          serverMsg?.isNotEmpty == true ? serverMsg : 'Unable to add customer');
    }
  }

  /// Lock / Unlock
  Future<Customer> lockCustomer(
      {required String id, required String customerType}) async {
    await _dio.post(
      _lockCustomer,
      queryParameters: {'id': id, 'customerType': customerType},
      data: {'id': id},
      options: _withCookie(),
    );
    return getCustomerById(id);
  }

  Future<Customer> unlockCustomer(
      {required String id, required String customerType}) async {
    await _dio.post(
      _unlockCustomer,
      queryParameters: {'id': id, 'customerType': customerType},
      data: {'id': id},
      options: _withCookie(),
    );
    return getCustomerById(id);
  }

  // -------- Access helpers

  /// Returns the whole `/admin/me` payload (or {} on failure)
  Future<Map<String, dynamic>> getMe() async {
    try {
      final r = await _dio.get(_me, options: _withCookie());
      if (r.data is Map) {
        final m = r.data as Map;
        return (m['data'] is Map)
            ? Map<String, dynamic>.from(m['data'])
            : Map<String, dynamic>.from(m);
      }
      return {};
    } catch (_) {
      return {};
    }
  }

  /// Convenience: returns "ACCESS=EV" / "ACCESS=V" / "ACCESS=NA" (or null if unknown)
  Future<String?> getAccessCustomerListRaw() async {
    final me = await getMe();
    dynamic access = me['access'];
    if (access is Map) {
      final raw = (access['customerList'] ?? '').toString();
      return raw.isEmpty ? null : raw;
    }
    // some backends return string directly
    if (access is String && access.isNotEmpty) return access;
    return null;
  }

  // =======================================================================
  // BULK IMPORT (XLSX / CSV) — uses cookie auth as well
  // =======================================================================

  Future<ImportSummary> importCustomersFromFile(
      File file, {
        void Function(int processed, int total, int rowNumber)? onProgress,
      }) async {
    final name = file.path.toLowerCase();
    final amMap = await _fetchAmNameToId(); // lowercased name (trimmed) -> id

    if (name.endsWith('.xlsx')) {
      return importCustomersFromExcel(
        file: file,
        amNameToId: amMap,
        onProgress: onProgress,
      );
    } else if (name.endsWith('.csv')) {
      final bytes = await file.readAsBytes();
      final csv = String.fromCharCodes(bytes);
      return importCustomersFromCsv(
        csv: csv,
        amNameToId: amMap,
        onProgress: onProgress,
      );
    } else {
      return ImportSummary(
        totalRows: 0,
        added: 0,
        skipped: 0,
        failed: 0,
        errors: ['Unsupported file type. Please use .xlsx or .csv'],
      );
    }
  }

  /// Excel importer (accepts headers like "Email ID", "Secondary Emails", "Mobile #", "Whatsapp")
  Future<ImportSummary> importCustomersFromExcel({
    required File file,
    required Map<String, String> amNameToId,
    void Function(int processed, int total, int rowNumber)? onProgress,
  }) async {
    final errors = <String>[];
    int added = 0, failed = 0, skipped = 0, totalRows = 0;

    final Uint8List bytes = await file.readAsBytes();
    final excel = Excel.decodeBytes(bytes);

    if (excel.tables.isEmpty) {
      return ImportSummary(
        totalRows: 0,
        added: 0,
        skipped: 0,
        failed: 0,
        errors: ['No worksheet found in file'],
      );
    }

    // Pick first non-empty sheet
    Sheet? sheet;
    for (final k in excel.tables.keys) {
      final s = excel.tables[k];
      if (s != null && s.maxRows > 0) {
        sheet = s;
        break;
      }
    }
    if (sheet == null || sheet.maxRows < 2) {
      return ImportSummary(
        totalRows: 0,
        added: 0,
        skipped: 0,
        failed: 0,
        errors: ['Sheet has no data rows (need header + at least 1 row)'],
      );
    }

    // Find header row (first row with >=2 non-empty cells)
    int headerRowIndex = 0;
    for (int r = 0; r < sheet.maxRows; r++) {
      final row = sheet.row(r);
      final nonEmpty = row.where((c) => _cellToString(c).isNotEmpty).length;
      if (nonEmpty >= 2) {
        headerRowIndex = r;
        break;
      }
    }

    // Build headers map using normalized header labels
    final headers = <String, int>{};
    final headerRow = sheet.row(headerRowIndex);
    for (int c = 0; c < headerRow.length; c++) {
      final label = _cellToString(headerRow[c]);
      if (label.isNotEmpty) headers[_norm(label)] = c;
    }

    // column index resolver with aliases (to match your sheet)
    int? _col(String name) {
      final wanted = _norm(name);
      final aliases = <String, List<String>>{
        'am': ['am', 'account manager'],
        'company name': ['company name', 'company'],
        'email': ['email', 'email id', 'emailid', 'email-id'],
        'secondary email': ['secondary email', 'secondary emails'],
        'whatsapp': ['whatsapp', 'whats app'],
        'mobile': ['mobile', 'mobile #', 'mobile no', 'mobile number', 'phone', 'phone #'],
        'country iso2': ['country iso2', 'iso2'],
      };

      // map wanted to canonical key if it's an alias
      String canon = wanted;
      for (final entry in aliases.entries) {
        if (entry.key == wanted || entry.value.contains(wanted)) {
          canon = entry.key;
          break;
        }
      }

      final candidates = <String>[
        wanted,
        if (aliases.containsKey(canon)) ...aliases[canon]!,
      ].map(_norm);

      for (final k in candidates) {
        if (headers.containsKey(k)) return headers[k];
      }
      return null;
    }

    String? _need(String want) =>
        _col(want) == null ? 'Missing column "$want"' : null;

    // Required columns per your sample
    final missing = <String>[];
    for (final col in ['Email ID', 'Company Name', 'AM', 'Full Name']) {
      final m = _need(col);
      if (m != null) missing.add(m);
    }
    if (missing.isNotEmpty) {
      return ImportSummary(
        totalRows: 0,
        added: 0,
        skipped: 0,
        failed: 0,
        errors: missing,
      );
    }

    String _get(String col, List<Data?> row) {
      final idx = _col(col);
      if (idx == null || idx >= row.length) return '';
      return _cellToString(row[idx]);
    }

    // Collect relevant rows (non-empty email or company)
    final dataStart = headerRowIndex + 1;
    final relevantRows = <int>[];
    for (int r = dataStart; r < sheet.maxRows; r++) {
      final row = sheet.row(r);
      final email = _get('Email ID', row);
      final company = _get('Company Name', row);
      if (email.isNotEmpty || company.isNotEmpty) relevantRows.add(r);
    }
    totalRows = relevantRows.length;

    int processed = 0;
    for (final r in relevantRows) {
      final row = sheet.row(r);
      final rowNum = r + 1; // Excel 1-based

      final email = _get('Email ID', row);
      final companyName = _get('Company Name', row);
      final amName = _get('AM', row);
      final fullName = _get('Full Name', row);

      final secondaryEmail = _get('Secondary Emails', row);
      final country = _get('Country', row);
      final whatsapp = _get('Whatsapp', row);
      final mobile = _get('Mobile #', row);
      final state = _get('State', row);
      final city = _get('City', row);
      final countryIso2 = _get('Country ISO2', row);

      if (email.isEmpty || companyName.isEmpty || amName.isEmpty || fullName.isEmpty) {
        skipped++;
        errors.add(
            'Row $rowNum: missing required (Email ID, Company Name, AM, Full Name).');
        processed++;
        onProgress?.call(processed, totalRows, rowNum);
        continue;
      }

      final amId = amNameToId[amName.trim().toLowerCase()];
      if (amId == null || amId.isEmpty) {
        skipped++;
        errors.add('Row $rowNum: AM "$amName" not found.');
        processed++;
        onProgress?.call(processed, totalRows, rowNum);
        continue;
      }

      try {
        await addCustomer(
          email: email,
          companyName: companyName,
          amId: amId,
          fullName: fullName,
          secondaryEmail: secondaryEmail.isEmpty ? null : secondaryEmail,
          country: country.isEmpty ? null : country,
          whatsapp: whatsapp.isEmpty ? null : whatsapp,
          mobile: mobile.isEmpty ? null : mobile,
          state: state.isEmpty ? null : state,
          city: city.isEmpty ? null : city,
          countryIso2: countryIso2.isEmpty ? null : countryIso2,
        );
        added++;
      } catch (e) {
        failed++;
        errors.add('Row $rowNum: API error: ${_shortErr(e)}');
      } finally {
        processed++;
        onProgress?.call(processed, totalRows, rowNum);
      }
    }

    return ImportSummary(
      totalRows: totalRows,
      added: added,
      skipped: skipped,
      failed: failed,
      errors: errors,
    );
  }

  /// CSV importer with AM **NAME** column (accepts same header names as Excel)
  Future<ImportSummary> importCustomersFromCsv({
    required String csv,
    required Map<String, String> amNameToId,
    void Function(int processed, int total, int rowNumber)? onProgress,
  }) async {
    final errors = <String>[];
    int added = 0, failed = 0, skipped = 0, totalRows = 0;

    List<List<String>> rows = _parseCsv(csv);
    if (rows.isEmpty) {
      return ImportSummary(
          totalRows: 0, added: 0, skipped: 0, failed: 0, errors: ['Empty CSV']);
    }

    final headers = rows.first.map(_norm).toList();

    int _idxAny(List<String> names) {
      for (final n in names) {
        final i = headers.indexOf(_norm(n));
        if (i >= 0) return i;
      }
      return -1;
    }

    // Required headers per your format
    final missing = <String>[];
    for (final col in ['Email ID', 'Company Name', 'AM', 'Full Name']) {
      final i = _idxAny([col, if (col == 'Email ID') 'Email']);
      if (i < 0) missing.add('Missing column "$col"');
    }
    if (missing.isNotEmpty) {
      return ImportSummary(
          totalRows: 0, added: 0, skipped: 0, failed: 0, errors: missing);
    }

    final iEmail = _idxAny(['Email ID', 'Email']);
    final iCompany = _idxAny(['Company Name', 'Company']);
    final iAm = _idxAny(['AM', 'Account Manager']);
    final iFull = _idxAny(['Full Name', 'Name']);

    final iSecondary = _idxAny(['Secondary Emails', 'Secondary Email']);
    final iCountry = _idxAny(['Country']);
    final iWhats = _idxAny(['Whatsapp', 'WhatsApp']);
    final iMobile = _idxAny(['Mobile #', 'Mobile', 'Phone', 'Phone #']);
    final iState = _idxAny(['State']);
    final iCity = _idxAny(['City']);
    final iIso2 = _idxAny(['Country ISO2', 'ISO2']);

    // Filter non-empty rows (email or company)
    final data = rows.skip(1).toList();
    final relevant = <List<String>>[];
    for (var r in data) {
      String _get(int i) => (i >= 0 && i < r.length) ? r[i].trim() : '';
      if (_get(iEmail).isNotEmpty || _get(iCompany).isNotEmpty) relevant.add(r);
    }
    totalRows = relevant.length;

    int processed = 0;
    for (int i = 0; i < relevant.length; i++) {
      final row = relevant[i];
      final rowNum = i + 2; // header is row 1

      String _get(int idx) =>
          (idx >= 0 && idx < row.length) ? row[idx].trim() : '';

      final email = _get(iEmail);
      final companyName = _get(iCompany);
      final amName = _get(iAm);
      final fullName = _get(iFull);

      final secondaryEmail = _get(iSecondary);
      final country = _get(iCountry);
      final whatsapp = _get(iWhats);
      final mobile = _get(iMobile);
      final state = _get(iState);
      final city = _get(iCity);
      final countryIso2 = _get(iIso2);

      if (email.isEmpty || companyName.isEmpty || amName.isEmpty || fullName.isEmpty) {
        skipped++;
        errors.add(
            'Row $rowNum: missing required (Email ID, Company Name, AM, Full Name).');
        processed++;
        onProgress?.call(processed, totalRows, rowNum);
        continue;
      }

      final amId = amNameToId[amName.trim().toLowerCase()];
      if (amId == null || amId.isEmpty) {
        skipped++;
        errors.add('Row $rowNum: AM "$amName" not found.');
        processed++;
        onProgress?.call(processed, totalRows, rowNum);
        continue;
      }

      try {
        await addCustomer(
          email: email,
          companyName: companyName,
          amId: amId,
          fullName: fullName,
          secondaryEmail: secondaryEmail.isEmpty ? null : secondaryEmail,
          country: country.isEmpty ? null : country,
          whatsapp: whatsapp.isEmpty ? null : whatsapp,
          mobile: mobile.isEmpty ? null : mobile,
          state: state.isEmpty ? null : state,
          city: city.isEmpty ? null : city,
          countryIso2: countryIso2.isEmpty ? null : countryIso2,
        );
        added++;
      } catch (e) {
        failed++;
        errors.add('Row $rowNum: API error: ${_shortErr(e)}');
      } finally {
        processed++;
        onProgress?.call(processed, totalRows, rowNum);
      }
    }

    return ImportSummary(
      totalRows: totalRows,
      added: added,
      skipped: skipped,
      failed: failed,
      errors: errors,
    );
  }

  // ---- Helpers ----

  Future<Map<String, String>> _fetchAmNameToId() async {
    final ams = await getSalesAms();
    // IMPORTANT: trim + lowercase to avoid trailing space mismatches
    return {for (final a in ams) a.name.trim().toLowerCase(): a.id};
  }

  String _norm(String s) => s.trim().toLowerCase();

  String _shortErr(Object e) {
    if (e is DioException) {
      final data = e.response?.data;
      if (data is Map && data['message'] != null) {
        return data['message'].toString();
      }
      return e.message ?? e.toString();
    }
    return e.toString();
  }

  // Convert Excel Data? -> String safely
  String _cellToString(Data? cell) {
    final cv = cell?.value;
    if (cv == null) return '';

    if (cv is TextCellValue) return (cv.value ?? '').toString().trim();
    if (cv is IntCellValue) return cv.value.toString();

    if (cv is DoubleCellValue) {
      final d = cv.value;
      if (d == d.truncateToDouble()) return d.toInt().toString();
      return d.toString();
    }

    if (cv is BoolCellValue) return cv.value ? 'true' : 'false';

    return cv.toString().trim();
  }

  // Minimal CSV parser supporting quotes and commas.
  List<List<String>> _parseCsv(String input) {
    final rows = <List<String>>[];
    final sb = StringBuffer();
    final current = <String>[];
    bool inQuotes = false;

    void addField() {
      current.add(sb.toString());
      sb.clear();
    }

    void addRow() {
      rows.add(List<String>.from(current));
      current.clear();
    }

    for (int i = 0; i < input.length; i++) {
      final ch = input[i];
      if (inQuotes) {
        if (ch == '"') {
          final nextIsQuote = (i + 1 < input.length) && input[i + 1] == '"';
          if (nextIsQuote) {
            sb.write('"');
            i++;
          } else {
            inQuotes = false;
          }
        } else {
          sb.write(ch);
        }
      } else {
        if (ch == '"') {
          inQuotes = true;
        } else if (ch == ',') {
          addField();
        } else if (ch == '\r') {
          // ignore
        } else if (ch == '\n') {
          addField();
          addRow();
        } else {
          sb.write(ch);
        }
      }
    }
    // flush tail
    addField();
    if (current.isNotEmpty) addRow();

    return rows
        .where((r) => r.isNotEmpty && r.join().trim().isNotEmpty)
        .toList();
  }
}

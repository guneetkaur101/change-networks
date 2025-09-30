// =============================================================
// FILE: lib/services/quote_matrix_api.dart
// =============================================================

import 'dart:convert';
import 'dart:io' show Cookie;
import 'package:dio/dio.dart';
import 'package:cookie_jar/cookie_jar.dart';
import 'package:dio_cookie_manager/dio_cookie_manager.dart';
import 'package:flutter/foundation.dart' show kIsWeb;

class QuoteMatrixApi {
  QuoteMatrixApi({Dio? dio})
      : _dio = (dio ??
      Dio(
        BaseOptions(
          baseUrl: _base,
          connectTimeout: const Duration(seconds: 8),
          receiveTimeout: const Duration(seconds: 12),
          sendTimeout: const Duration(seconds: 12),
        ),
      )) {
    _jar = CookieJar();
    _dio.interceptors.add(CookieManager(_jar));

    // Ensure cookies are sent on web (CORS with credentials)
    if (kIsWeb) {
      // Adapter-level
      try {
        (_dio.httpClientAdapter as dynamic).withCredentials = true;
      } catch (_) {}
      // Request-level (belt & suspenders)
      _dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            final extra = Map<String, Object?>.from(options.extra);
            extra.putIfAbsent('withCredentials', () => true);
            options.extra = extra;
            handler.next(options);
          },
        ),
      );
    }

    _dio.options.headers.addAll({
      'Accept': 'application/json',
      'Content-Type': 'application/json',
    });
  }

  static const String _base = 'https://dev.api.change-networks.com/api/v1';
  final Dio _dio;
  late final CookieJar _jar;

  // -------------------- AUTH --------------------

  /// Attach an existing session to Dio's CookieJar safely.
  /// Accepts either:
  /// - a clean "Cookie" header string like "k1=v1; k2=v2"
  /// - a raw "Set-Cookie" header value (with attributes like Expires, Path, etc.)
  /// - a multi-line header dump that may contain "Set-Cookie:" lines.
  ///
  /// IMPORTANT: saves cookies at the **origin root** ("/") so they apply to
  /// all paths (e.g., /api/v1, /quote/..., etc.). This fixes 401s when
  /// endpoints live outside the base path.
  void setSessionCookie(String raw) {
    // Never keep a manual Cookie header when using CookieManager.
    _dio.options.headers.remove('Cookie');

    // ORIGIN ROOT (scheme + host [+port], path '/')
    final origin = Uri.parse(_base);
    final originRoot = Uri(
      scheme: origin.scheme,
      host: origin.host,
      port: origin.hasPort ? origin.port : null,
      path: '/', // critical: cookie path scope = "/"
    );

    final cookies = <Cookie>[];

    Cookie? _cookieFromSetCookieLine(String line) {
      final s = line.trim();
      if (s.isEmpty) return null;
      final lower = s.toLowerCase();
      final valuePart =
      lower.startsWith('set-cookie:') ? s.substring(s.indexOf(':') + 1).trim() : s;

      // First "name=value" segment
      final nv = valuePart.split(';').first.trim();
      final eq = nv.indexOf('=');
      if (eq <= 0) return null;
      final name = nv.substring(0, eq).trim();
      final value = nv.substring(eq + 1).trim();

      if (name.isEmpty || value.isEmpty) return null;
      if (value.contains(' ') || name.contains(' ')) return null; // ignore attributes
      return Cookie(name, value);
    }

    final lines = raw
        .split(RegExp(r'\r?\n'))
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();

    if (lines.length > 1) {
      // Likely a header dump with multiple Set-Cookie lines
      for (final line in lines) {
        final c = _cookieFromSetCookieLine(line);
        if (c != null) cookies.add(c);
      }
    } else {
      final single = raw.trim();
      // Try Set-Cookie format first
      final c = _cookieFromSetCookieLine(single);
      if (c != null) {
        cookies.add(c);
      } else {
        // Try "Cookie" header style: k1=v1; k2=v2
        for (final part in single.split(';')) {
          final nv = part.trim();
          final eq = nv.indexOf('=');
          if (eq <= 0) continue;
          final name = nv.substring(0, eq).trim();
          final value = nv.substring(eq + 1).trim();
          if (name.isEmpty || value.isEmpty) continue;
          if (value.contains(' ')) continue;
          cookies.add(Cookie(name, value));
        }
      }
    }

    if (cookies.isEmpty) return; // don't set invalid cookies

    // Save cookies at ORIGIN ROOT so they apply to *all* endpoints on this host.
    _jar.saveFromResponse(originRoot, cookies);
  }

  Future<String> getQuoteMatrixAccess() async {
    final r = await _dio.get('/admin/me');
    final data = r.data is Map ? r.data['data'] : null;
    final accessMap = (data is Map) ? data['access'] as Map<String, dynamic>? : null;
    final raw = accessMap?['quoteMatrix']?.toString() ?? '';
    // raw looks like "access=EV" / "access=V" / "access=NA"
    final match = RegExp(r'access=(EV|V|NA)').firstMatch(raw);
    return match?.group(1) ?? 'NA';
  }

  Future<void> login({required String email, required String password}) async {
    final res = await _dio.post('/admin/login', data: {
      'email': email,
      'password': password,
    });
    if (res.statusCode != 200) {
      throw DioException(
        requestOptions: res.requestOptions,
        response: res,
        error: 'Login failed',
      );
    }
  }

  // -------------------- MATRIX (Weeks) --------------------
  Future<QuoteMatrixWeekly> getQuoteMatrix({String? search}) async {
    final res = await _dio.get(
      '/quote/get-quotematrix',
      queryParameters: {
        if (search != null && search.isNotEmpty) 'search': search,
      },
      // on web, the interceptor already injects withCredentials; this is harmless elsewhere
      options: Options(extra: const {'withCredentials': true}),
    );
    final data = _json(res);

    if (data is Map && data['success'] == true) {
      final d = data['data'];
      if (d is List) {
        return QuoteMatrixWeekly.fromYearWeeksList(
            List<Map<String, dynamic>>.from(d));
      }
      if (d is Map && d['years'] is List) {
        return QuoteMatrixWeekly.fromYearWeeksList(
            List<Map<String, dynamic>>.from(d['years']));
      }
    }
    if (data is List) {
      return QuoteMatrixWeekly.fromYearWeeksList(
          List<Map<String, dynamic>>.from(data));
    }
    throw Exception('Unexpected matrix response shape');
  }

  // -------------------- Quote details --------------------
  Future<QuoteDetail?> getQuoteDetails(String quoteId) async {
    final res = await _dio.put(
      '/quote/get-quote-product-by-id',
      data: {'ID': quoteId},
      options: Options(extra: const {'withCredentials': true}),
    );
    final data = _json(res);
    if (data is Map && data['success'] == true && data['data'] is Map) {
      return QuoteDetail.fromJson(Map<String, dynamic>.from(data['data']));
    }
    return null;
  }

  // -------------------- Status update (+ optional remark) --------------------
  /// Update quote status (review/open/won/lost/expired) with an optional remark.
  ///
  /// We send both `remark` and `statusReason` keys for compatibility with
  /// slightly different server schemas; the backend can ignore extras.
  Future<void> updateQuoteStatus({
    required String id,
    required String quoteStatus,
    String? remark,
  }) async {
    final qp = <String, dynamic>{
      'id': id,
      'quoteStatus': quoteStatus,
      if (remark != null && remark.isNotEmpty) 'remark': remark,
      if (remark != null && remark.isNotEmpty) 'statusReason': remark,
    };
    final res = await _dio.post(
      '/quote/update-quote-status',
      queryParameters: qp,
      options: Options(extra: const {'withCredentials': true}),
    );
    final data = _json(res);
    final ok = res.statusCode == 200 &&
        (data is Map
            ? (data['success'] == true || data['status'] == true)
            : true);
    if (!ok) {
      throw DioException(
        requestOptions: res.requestOptions,
        response: res,
        error: 'Failed to update status',
      );
    }
  }

  /// Delete a quote by id.
  Future<void> deleteQuote(String id) async {
    final res = await _dio.delete(
      '/quote/delete-quote-details/$id',
      options: Options(extra: const {'withCredentials': true}),
    );
    final data = _json(res);
    final ok = res.statusCode == 200 &&
        (data is Map
            ? (data['success'] == true || data['status'] == true)
            : true);
    if (!ok) {
      throw DioException(
        requestOptions: res.requestOptions,
        response: res,
        error: (data is Map && data['message'] is String)
            ? data['message']
            : 'Delete failed',
      );
    }
  }

  // ------------------- Quotes paging -------------------
  Future<_QuotesPage> getQuotesPage({
    required int page,
    String? status,
    String? search,
  }) {
    return _getQuotesPage(page: page, status: status, search: search);
  }

  Future<_QuotesPage> _getQuotesPage({
    required int page,
    String? status,
    String? search,
  }) async {
    final res = await _dio.get(
      '/quote/get-quotes',
      queryParameters: {
        'page': page,
        if (status != null && status.isNotEmpty) 'quoteStatus': status,
        if (search != null && search.isNotEmpty) 'search': search,
      },
      options: Options(extra: const {'withCredentials': true}),
    );
    final data = _json(res);
    final list = (data is Map && data['data'] is List)
        ? (data['data'] as List)
        : (data is List ? data : const []);
    final items = list
        .map((e) => QuoteSummary.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList();
    int totalPages = 1;
    if (data is Map) {
      final meta = data['meta'] ?? data['pagination'] ?? data['page'];
      if (meta is Map && meta['totalPages'] is num) {
        totalPages = (meta['totalPages'] as num).toInt();
      }
    }
    return _QuotesPage(items: items, totalPages: totalPages);
  }

  // ------------------- lookups -------------------
  Future<List<AccountManager>> getAccountManagers() async {
    final res = await _dio.get(
      '/admin/sales-am-info',
      options: Options(extra: const {'withCredentials': true}),
    );
    final data = _json(res);
    if (data is Map &&
        (data['success'] == true || data['status'] == true) &&
        data['data'] is List) {
      return (data['data'] as List)
          .map((e) => AccountManager.fromJson(Map<String, dynamic>.from(e)))
          .toList();
    }
    return const [];
  }

  // ------------------- RHS Aggregation -------------------
  Future<List<QuoteAggRow>> getQuoteProductsAgg({String? search}) async {
    final res = await _dio.get(
      '/quote/get-quote-product-list',
      queryParameters: {
        if (search != null && search.isNotEmpty) 'search': search,
      },
      options: Options(extra: const {'withCredentials': true}),
    );
    final data = _json(res);
    final list =
    (data is Map && data['data'] is List) ? (data['data'] as List) : const [];
    return list
        .map((e) => QuoteAggRow(
      key: (e['productCode'] ?? 'N/A').toString(),
      qty: ((e['sumOfAllQty'] ?? 0) as num).toInt(),
      value: ((e['sumOfAllTotalValues'] ?? 0) as num).toDouble(),
    ))
        .toList();
  }

  Future<List<QuoteAggRow>> getQuoteCountriesAgg({String? search}) async {
    final res = await _dio.get(
      '/quote/get-quote-country-list',
      queryParameters: {
        if (search != null && search.isNotEmpty) 'search': search,
      },
      options: Options(extra: const {'withCredentials': true}),
    );
    final data = _json(res);
    final list =
    (data is Map && data['data'] is List) ? (data['data'] as List) : const [];
    return list
        .map((e) => QuoteAggRow(
      key: (e['country'] ?? 'N/A').toString(),
      qty: ((e['totalQty'] ?? 0) as num).toInt(),
      value: ((e['totalFinalPrice'] ?? 0) as num).toDouble(),
    ))
        .toList();
  }

  Future<List<QuoteAggRow>> getQuoteAmsAgg({String? search}) async {
    final res = await _dio.get(
      '/quote/get-quote-am-list',
      queryParameters: {
        if (search != null && search.isNotEmpty) 'search': search,
      },
      options: Options(extra: const {'withCredentials': true}),
    );
    final data = _json(res);
    final list =
    (data is Map && data['data'] is List) ? (data['data'] as List) : const [];
    return list
        .map((e) => QuoteAggRow(
      key: (e['createdBy'] ?? '').toString(), // map to name in UI
      qty: ((e['totalQty'] ?? 0) as num).toInt(),
      value: ((e['totalFinalPrice'] ?? 0) as num).toDouble(),
    ))
        .toList();
  }

  // ------------------- helpers ------------------
  dynamic _json(Response res) =>
      res.data is String ? json.decode(res.data) : res.data;
}

// ============================= MODELS =============================

class QuoteMatrixWeekly {
  final List<QuoteYear> years;
  QuoteMatrixWeekly({required this.years});
  factory QuoteMatrixWeekly.fromYearWeeksList(List<Map<String, dynamic>> arr) {
    return QuoteMatrixWeekly(years: arr.map(QuoteYear.fromJson).toList());
  }
}

class QuoteYear {
  final int year;
  final List<QuoteWeek> weeks;
  QuoteYear({required this.year, required this.weeks});
  factory QuoteYear.fromJson(Map<String, dynamic> j) => QuoteYear(
    year: (j['year'] ?? 0) is int
        ? j['year']
        : int.tryParse('${j['year']}') ?? 0,
    weeks: (j['weeks'] as List? ?? const [])
        .map((e) => QuoteWeek.fromJson(Map<String, dynamic>.from(e)))
        .toList(),
  );
}

class QuoteWeek {
  final List<QuoteSummary> quotes;
  QuoteWeek({required this.quotes});
  factory QuoteWeek.fromJson(Map<String, dynamic> j) => QuoteWeek(
    quotes: (j['quotes'] as List? ?? const [])
        .map((e) => QuoteSummary.fromJson(Map<String, dynamic>.from(e)))
        .toList(),
  );
}

class QuoteSummary {
  final String id;
  final String quoteNo;
  final num totalPrice;
  final String? country;
  final String? createdBy;
  final String? assignedCustomer;
  final DateTime createdAt;
  final String? status; // review/open/won/lost/expired
  final String currency;
  QuoteSummary({
    required this.id,
    required this.quoteNo,
    required this.totalPrice,
    required this.createdAt,
    this.country,
    this.createdBy,
    this.assignedCustomer,
    this.status,
    this.currency = 'USD',
  });
  factory QuoteSummary.fromJson(Map<String, dynamic> j) {
    String? assigned;

    final ac = j['assignedCustomer'] ?? j['customer'] ?? j['customerInfo'];
    if (ac is Map) {
      assigned = (ac['companyName'] ??
          ac['customerName'] ??
          ac['name'] ??
          ac['fullName'] ??
          ac['title'] ??
          '')
          .toString();
    } else if (ac is String) {
      final isId =
      RegExp(r'^[a-f0-9]{24}$', caseSensitive: false).hasMatch(ac);
      if (!isId) assigned = ac;
    }
    assigned ??= (j['companyName'] ?? j['customerName'])?.toString();
    final status = (j['quoteStatus'] ??
        j['status'] ??
        j['state'] ??
        j['stage'] ??
        j['quote_status'])
        ?.toString();
    return QuoteSummary(
      id: (j['_id'] ?? j['id'] ?? '').toString(),
      quoteNo: (j['quoteNo'] ?? j['quote'] ?? '').toString(),
      totalPrice: j['totalPrice'] ?? j['value'] ?? j['grandTotal'] ?? 0,
      createdAt: DateTime.tryParse('${j['createdAt'] ?? ''}') ?? DateTime.now(),
      country: j['country']?.toString(),
      createdBy: j['createdBy']?.toString(),
      assignedCustomer: (assigned != null && assigned.trim().isNotEmpty)
          ? assigned.trim()
          : null,
      status: status?.toLowerCase(),
      currency: (j['currency'] ?? 'USD').toString(),
    );
  }
}

class QuoteDetail extends QuoteSummary {
  final List<QuoteProduct> products;
  final String? statusReason;
  QuoteDetail({
    required super.id,
    required super.quoteNo,
    required super.totalPrice,
    required super.createdAt,
    required this.products,
    super.country,
    super.createdBy,
    super.assignedCustomer,
    super.status,
    super.currency,
    this.statusReason,
  });
  factory QuoteDetail.fromJson(Map<String, dynamic> j) {
    final q = Map<String, dynamic>.from(j['quote'] ?? {});
    final productList = (j['products'] as List? ?? const [])
        .map((e) => QuoteProduct.fromJson(Map<String, dynamic>.from(e)))
        .toList();
    return QuoteDetail(
      id: (q['_id'] ?? '').toString(),
      quoteNo: (q['quoteNo'] ?? '').toString(),
      totalPrice: q['totalPrice'] ?? 0,
      createdAt: DateTime.tryParse('${q['createdAt'] ?? ''}') ?? DateTime.now(),
      products: productList,
      country: q['country']?.toString(),
      createdBy: q['createdBy']?.toString(),
      assignedCustomer: q['assignedCustomer']?.toString(),
      status: (q['quoteStatus'] as String?)?.toLowerCase(),
      currency: (q['currency'] ?? 'USD').toString(),
      statusReason: q['statusReason']?.toString(),
    );
  }
}

class QuoteProduct {
  final String id;
  final String model; // productCode
  final String description;
  final int qty;
  final double unitPrice;
  final double lineTotal;

  QuoteProduct({
    required this.id,
    required this.model,
    required this.description,
    required this.qty,
    required this.unitPrice,
    required this.lineTotal,
  });
  factory QuoteProduct.fromJson(Map<String, dynamic> j) {
    double parsePrice(dynamic p) {
      if (p is Map && p['value'] is num) return (p['value'] as num).toDouble();
      if (p is num) return p.toDouble();
      return 0.0;
    }

    return QuoteProduct(
      id: (j['_id'] ?? '').toString(),
      model: (j['productCode'] ?? 'N/A').toString(),
      description: (j['description'] ?? '').toString(),
      qty: (j['qty'] ?? 0) is int ? j['qty'] : int.tryParse('${j['qty']}') ?? 0,
      unitPrice: parsePrice(j['actualPrice']),
      lineTotal: parsePrice(j['totalPrice']),
    );
  }
}

class AccountManager {
  final String id;
  final String name;
  AccountManager({required this.id, required this.name});
  factory AccountManager.fromJson(Map<String, dynamic> j) => AccountManager(
    id: (j['_id'] ?? j['id'] ?? '').toString(),
    name: (j['fullName'] ?? j['name'] ?? '').toString(),
  );
}

class _QuotesPage {
  final List<QuoteSummary> items;
  final int totalPages;
  _QuotesPage({required this.items, required this.totalPages});
}

class QuoteAggRow {
  final String key; // productCode | country | amId
  final int qty;
  final double value;
  QuoteAggRow({required this.key, required this.qty, required this.value});
}

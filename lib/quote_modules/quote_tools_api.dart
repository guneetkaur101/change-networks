// =============================================================
// FILE: lib/services/quote_tools_api.dart
// UPDATES:
// - ADDED: getQuoteToolAccess() to fetch user permissions ('EV', 'V', 'NA').
// - REMOVED: Hardcoded email/password and login() method.
// - ADDED: setSessionCookie() to attach a session from AuthProvider.
// - Added richer CustomerOption fields: email, phone, whatsapp, amName
// - searchCustomers(): robust extraction for AM name (avoids ObjectId)
// - Added getSenders() to fetch sender list (fallback if API absent)
// =============================================================
import 'dart:convert';
import 'dart:io' show Cookie;
import 'package:dio/dio.dart';
import 'package:cookie_jar/cookie_jar.dart';
import 'package:dio_cookie_manager/dio_cookie_manager.dart';
import 'package:flutter/foundation.dart' show kIsWeb;

// ------------------------- MODELS (top-level) -------------------------
class ProductInfo {
  final String code;
  final String? description;
  final num? price; // can be null
  ProductInfo({required this.code, this.description, this.price});
  factory ProductInfo.fromGetProductData(Map<String, dynamic> j) {
    return ProductInfo(
      code: (j['procCode'] ?? '').toString(),
      description: (j['proDesc'] as String?)?.trim(),
      price: j['price'] is num ? j['price'] as num : null,
    );
  }

  factory ProductInfo.fromCiscoProducts(Map<String, dynamic> j) {
    return ProductInfo(
      code: (j['procCode'] ?? '').toString(),
      description: (j['proDesc'] as String?)?.trim(),
      price: j['price'] is num ? j['price'] as num : null,
    );
  }
}

class QuoteItem {
  String productCode;
  String description;
  int qty;
  num unitPrice;
  QuoteItem({
    required this.productCode,
    required this.description,
    required this.qty,
    required this.unitPrice,
  });
  num get lineTotal => qty * unitPrice;

  Map<String, dynamic> toAddPayload() => {
    'productCode': productCode,
    'description': description,
    'qty': qty,
    'actualPrice': unitPrice,
    'price': unitPrice,
    'finalPrice': unitPrice, // server may recompute
    'discountInPercent': 0,
    'dicountTotalPrice': 0,
    'totalPrice': lineTotal,
  };
}

class CustomerOption {
  final String id;
  final String name; // company
  final String? person; // contact name
  final String? country;

  // NEW: richer info for UI
  final String? email;
  final String? phone;
  final String? whatsapp;
  final String? amName; // Account Manager NAME (not id)

  CustomerOption({
    required this.id,
    required this.name,
    this.person,
    this.country,
    this.email,
    this.phone,
    this.whatsapp,
    this.amName,
  });
}

// ---------------------------- API CLASS ----------------------------
class QuoteToolsApi {
  QuoteToolsApi({Dio? dio})
      : _dio = (dio ??
      Dio(BaseOptions(
        baseUrl: _base,
        connectTimeout: const Duration(seconds: 8),
        receiveTimeout: const Duration(seconds: 12),
        sendTimeout: const Duration(seconds: 12),
        headers: const {
          'Accept': 'application/json',
          'Content-Type': 'application/json',
        },
      ))) {
    _jar = CookieJar();
    _dio.interceptors.add(CookieManager(_jar));
    if (kIsWeb) {
      try {
        (_dio.httpClientAdapter as dynamic).withCredentials = true;
      } catch (_) {}
    }
  }

  static const String _base = 'https://dev.api.change-networks.com/api/v1';

  late final Dio _dio;
  late final CookieJar _jar;

  // ---------- Helpers ----------
  /// Attach an existing session to Dio's CookieJar safely.
  /// Accepts: plain "Cookie" header, raw "Set-Cookie", or multi-line header dump.
  void setSessionCookie(String raw) {
    // Never keep a manual Cookie header when using CookieManager.
    _dio.options.headers.remove('Cookie');

    final uri = Uri.parse(_base);
    final cookies = <Cookie>[];

    Cookie? _fromSetCookieLine(String line) {
      final s = line.trim();
      if (s.isEmpty) return null;
      final lower = s.toLowerCase();
      final valuePart = lower.startsWith('set-cookie:')
          ? s.substring(s.indexOf(':') + 1).trim()
          : s;
      final nv = valuePart.split(';').first.trim(); // first "name=value"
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
      for (final line in lines) {
        final c = _fromSetCookieLine(line);
        if (c != null) cookies.add(c);
      }
    } else {
      final single = raw.trim();
      final c = _fromSetCookieLine(single);
      if (c != null) {
        cookies.add(c);
      } else {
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

    if (cookies.isEmpty) return; // avoid invalid cookies
    _jar.saveFromResponse(uri, cookies);
  }

  List _extractList(dynamic root, String key) {
    if (root is Map && root[key] is List) return root[key] as List;
    return const [];
  }

  Map<String, dynamic> _extractMap(dynamic root, String key) {
    if (root is Map && root[key] is Map<String, dynamic>) return root[key] as Map<String, dynamic>;
    return const {};
  }

  String? _str(dynamic v) {
    if (v == null) return null;
    final s = v.toString().trim();
    return s.isEmpty ? null : s;
  }

  bool _looksLikeMongoId(String s) =>
      RegExp(r'^[a-f0-9]{24}$', caseSensitive: false).hasMatch(s);

  String? _pickAmName(Map c) {
    // try nested manager object
    if (c['accountManager'] is Map) {
      final m = c['accountManager'] as Map;
      final n = _str(m['fullName']) ?? _str(m['name']);
      if (n != null) return n;
    }
    if (c['assignedAM'] is Map) {
      final m = c['assignedAM'] as Map;
      final n = _str(m['fullName']) ?? _str(m['name']);
      if (n != null) return n;
    }
    // try flat fields
    final candidates = <String?>[
      _str(c['amName']),
      _str(c['accountManagerName']),
      _str(c['assignedAMName']),
      _str(c['responsibleName']),
      _str(c['am']),
      _str(c['accountManager']),
    ];
    for (final n in candidates) {
      if (n != null && !_looksLikeMongoId(n)) return n;
    }
    return null;
  }

  String? _pickEmail(Map c) =>
      _str(c['email']) ??
          _str(c['emailAddress']) ?? _str(c['contactEmail']);

  String? _pickPhone(Map c) =>
      _str(c['phone']) ??
          _str(c['contactNumber']) ??
          _str(c['mobile']) ??
          _str(c['mobileNo']) ??
          _str(c['telephone']);

  String? _pickWhatsapp(Map c) =>
      _str(c['whatsapp']) ?? _str(c['whatsApp']) ?? _str(c['whatsappNumber']);
  // ---------- Endpoints ----------

  Future<String> getQuoteToolAccess() async {
    final res = await _dio.get('/admin/me');
    final data = res.data is Map ? res.data['data'] : null;
    final accessMap = (data is Map) ? data['access'] as Map<String, dynamic>? : null;

    final raw = accessMap?['quoteTool']?.toString() ?? '';
    // "access=EV" | "access=V" | "access=NA"
    final m = RegExp(r'access=(EV|V|NA)').firstMatch(raw);
    return m?.group(1) ?? 'NA';
  }

  /// GET /customer-list/get-customer to search for customers.
  Future<List<CustomerOption>> searchCustomers(String term) async {
    final query = term.trim();
    final r = await _dio.get('/customer-list/get-customer', queryParameters: {
      if (query.isNotEmpty) 'search': query,
    });
    final data = _extractList(r.data, 'data');
    final out = <CustomerOption>[];
    for (final raw in data) {
      if (raw is! Map || raw['_id'] == null) continue;
      final c = raw as Map<String, dynamic>;
      out.add(CustomerOption(
        id: c['_id'].toString(),
        name: (_str(c['companyName']) ?? 'Untitled'),
        person: _str(c['fullName']) ?? _str(c['contactName']) ?? _str(c['name']),
        country: _str(c['country']),
        email: _pickEmail(c),
        phone: _pickPhone(c),
        whatsapp: _pickWhatsapp(c),
        amName: _pickAmName(c),
      ));
    }
    return out;
  }

  /// GET /quote/get-quote-country-list
  Future<List<String>> getCountries() async {
    final r = await _dio.get('/quote/get-quote-country-list');
    final data = _extractList(r.data, 'data');
    return data
        .map((e) => (e['country'] ?? '').toString())
        .where((s) => s.isNotEmpty)
        .toList();
  }

  /// Optional: fetch sender list for "From" dropdown.
  /// If your backend uses another path, adjust below.
  Future<List<String>> getSenders() async {
    try {
      final r = await _dio.get('/quote/get-quote-sender-list');
      final data = _extractList(r.data, 'data');
      final out = <String>[];
      for (final e in data) {
        if (e is String) {
          if (e.trim().isNotEmpty) out.add(e.trim());
        } else if (e is Map) {
          final n = _str(e['name']) ??
              _str(e['title']) ?? _str(e['companyName']);
          if (n != null) out.add(n);
        }
      }
      return out;
    } catch (_) {
      return [];
    }
  }

  /// PUT /quote/get-product-data
  Future<List<ProductInfo>> fetchProductData(List<String> codes) async {
    if (codes.isEmpty) return [];
    final r = await _dio.put('/quote/get-product-data', data: {'procCode': codes});
    final data = _extractList(r.data, 'data');
    return data.map((e) => ProductInfo.fromGetProductData(e as Map<String, dynamic>)).toList();
  }

  /// POST /quote/add-quote-details
  Future<String> addQuote({
    required String quoteType,
    required List<String> exwork,
    required String currency,
    required String country,
    required String? assignedCustomerId,
    required bool applyVat,
    required num vatPercentage,
    required String customerType,
    required DateTime quotationDate,
    required String discountType,
    required num discountValue,
    required num shippingAmount,
    required String shippingType,
    required List<QuoteItem> products,
  }) async {
    final
    totalBefore = products.fold<num>(0, (p, e) => p + e.lineTotal);
    final discountAmt = discountType == '%' ?
    (totalBefore * (discountValue / 100)) : discountValue;
    final afterDiscount = (totalBefore - discountAmt).clamp(0, double.infinity);
    final vatAmt = applyVat ?
    afterDiscount * (vatPercentage / 100) : 0;
    final grand = afterDiscount + vatAmt + shippingAmount;
    final payload = {
      'quote_type': quoteType,
      'exwork': exwork,
      'currency': currency,
      'country': country,
      if (assignedCustomerId != null) 'assignedCustomer': assignedCustomerId,
      'vatPercentage': applyVat ?
      vatPercentage : 0,
      'customerType': customerType,
      'totalPrice': grand,
      'quotationDate': quotationDate.toUtc().toIso8601String(),
      'discountType': discountType,
      'discountValue': discountValue,
      'shippingAmount': shippingAmount,
      'shippingType': shippingType,
      'products': products.map((e) => e.toAddPayload()).toList(),
    };
    final r = await _dio.post('/quote/add-quote-details', data: payload);
    if (r.data is Map && r.data['success'] == true) {
      return (r.data['data'] ?? '').toString();
    }
    throw DioException(
      requestOptions: r.requestOptions,
      response: r,
      error: r.data,
      type: DioExceptionType.badResponse,
    );
  }
}
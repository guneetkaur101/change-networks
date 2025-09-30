// lib/services/order_matrix_api.dart

import 'dart:convert';
import 'dart:io' show Cookie; // Added this import
import 'package:cookie_jar/cookie_jar.dart';
import 'package:dio/dio.dart';
import 'package:dio_cookie_manager/dio_cookie_manager.dart';

/// Simple API client that keeps session cookies after /admin/login
class OrderMatrixApi {
  OrderMatrixApi({
    Dio? dio,
    this.baseUrl = 'https://dev.api.change-networks.com/api/v1',
  }) : _dio = dio ??
      Dio(
        BaseOptions(
          connectTimeout: const Duration(seconds: 15),
          receiveTimeout: const Duration(seconds: 20),
        ),
      ) {
    _cookieJar = CookieJar();
    _dio.interceptors.add(CookieManager(_cookieJar));
    _dio.options.headers.addAll({
      'Accept': 'application/json',
      'Content-Type': 'application/json',
    });
  }

  final String baseUrl;
  final Dio _dio;
  late final CookieJar _cookieJar;

  /// Attach an existing session to Dio's CookieJar safely.
  /// Accepts either:
  /// - a clean "Cookie" header string like "k1=v1; k2=v2"
  /// - a raw "Set-Cookie" header value (with attributes like Expires, Path, etc.)
  /// - a multi-line header dump that may contain "Set-Cookie:" lines.
  ///
  /// This method:
  /// 1) clears any manual 'Cookie' header (let CookieJar handle it),
  /// 2) parses name=value pairs, ignoring attributes,
  /// 3) saves them to the CookieJar for this baseUrl.
  void setSessionCookie(String raw) {
    // 0) Never keep a manual Cookie header when using CookieManager.
    _dio.options.headers.remove('Cookie');
    final uri = Uri.parse(baseUrl);
    final cookies = <Cookie>[];

    // Helper: take one Set-Cookie line or "name=value; ..." and extract the first name=value.
    Cookie? _cookieFromSetCookieLine(String line) {
      final s = line.trim();
      if (s.isEmpty) return null;
      // If it's a header line like "Set-Cookie: ...", strip the prefix.
      final lower = s.toLowerCase();
      final valuePart =
      lower.startsWith('set-cookie:') ? s.substring(s.indexOf(':') + 1).trim() : s;

      // First segment before ';' is "name=value"
      final nv = valuePart.split(';').first.trim();
      final eq = nv.indexOf('=');
      if (eq <= 0) return null;

      final name = nv.substring(0, eq).trim();
      final value = nv.substring(eq + 1).trim();
      if (name.isEmpty || value.isEmpty) return null;
      // Reject values that obviously look like attributes or have spaces
      if (value.contains(' ') || name.contains(' ')) return null;
      return Cookie(name, value);
    }

    // Strategy:
    // - If the string contains line breaks, treat each line separately (common in header dumps).
    // - Otherwise, try both:
    //    a) parse as one Set-Cookie line,
    //    b) parse as a ready-made Cookie header "k1=v1; k2=v2".
    final lines = raw.split(RegExp(r'\r?\n')).map((e) => e.trim()).where((e) => e.isNotEmpty).toList();

    if (lines.length > 1) {
      // Likely a header dump; pick lines that look like Set-Cookie or name=value;...
      for (final line in lines) {
        final c = _cookieFromSetCookieLine(line);
        if (c != null) cookies.add(c);
      }
    } else {
      final single = raw.trim();
      // Try as Set-Cookie format first
      final c = _cookieFromSetCookieLine(single);
      if (c != null) {
        cookies.add(c);
      } else {
        // Try as "Cookie" header: k1=v1; k2=v2
        for (final part in single.split(';')) {
          final nv = part.trim();
          final eq = nv.indexOf('=');
          if (eq <= 0) continue;
          final name = nv.substring(0, eq).trim();
          final value = nv.substring(eq + 1).trim();
          if (name.isEmpty || value.isEmpty) continue;
          if (value.contains(' ')) continue; // avoid attributes
          cookies.add(Cookie(name, value));
        }
      }
    }

    if (cookies.isEmpty) {
      // As a last resort, do nothing rather than setting an invalid header.
      // You can log a warning here if desired.
      return;
    }

    // Save cookies to the Jar for the API origin;
    // CookieManager will attach them correctly to future requests.
    _cookieJar.saveFromResponse(uri, cookies);
  }

  // --- ACCESS CONTROL ---------------------------------------------------------

  /// Fetch the current user's access string for Order module and return "EV" | "V" | "NA".
  Future<String> getOrderAccess() async {
    // Adjust the path if your backend differs (some stacks expose /admin/me)
    final url = '${baseUrl.replaceAll(RegExp(r'/$'), '')}/admin/me';
    final res = await _dio.get(url);

    // Expecting shape like: { data: { access: { order: "access=EV;..." }}, success: true }
    final data = res.data is String ? jsonDecode(res.data) : res.data;
    final accessMap = (data['data'] ?? const {})['access'] ?? const {};
    final raw = accessMap['order'] as String? ?? 'access=NA';

    // parse "access=EV;..." -> EV | V | NA
    final idx = raw.indexOf('access=');
    if (idx >= 0) {
      final after = raw.substring(idx + 'access='.length);
      final mode = after.split(';').first.trim().toUpperCase();
      if (mode == 'EV' || mode == 'V' || mode == 'NA') return mode;
    }
    return 'NA';
  }

  // ---- AUTH ---------------------------------------------------------------

  /// Call once at app start (required to avoid 401).
  Future<void> login({required String email, required String password}) async {
    final url = '$baseUrl/admin/login';
    final res =
    await _dio.post(url, data: {'email': email, 'password': password});
    if (res.statusCode != 200) {
      throw Exception('Login failed: ${res.statusCode}');
    }
  }

  // ---- ORDER MATRIX -------------------------------------------------------

  /// GET /order-matrix/orders
  Future<OrdersPage> getOrders(
      {int page = 1, int pageSize = 20, String? search}) async {
    final url = '$baseUrl/order-matrix/orders';
    final res = await _dio.get(url, queryParameters: {
      if (page > 1) 'page': page,
      if (pageSize != 20) 'limit': pageSize,
      if (search != null && search.isNotEmpty) 'search': search,
    });
    final data = _json(res);
    if (data['success'] != true) throw Exception('Failed to load orders');
    return OrdersPage.fromJson(data);
  }

  /// GET /order-matrix/order-details?orderId=...
  Future<OrderDetails> getOrderDetails(String orderId) async {
    final url = '$baseUrl/order-matrix/order-details';
    final res = await _dio.get(url, queryParameters: {'orderId': orderId});
    final data = _json(res);
    if (data['success'] != true) {
      throw Exception('Failed to load order details');
    }
    return OrderDetails.fromJson(data['data']);
  }

  /// GET /order-matrix/shipment-detail?shipmentId=...
  Future<ShipmentDetail> getShipmentDetail(String shipmentId) async {
    final url = '$baseUrl/order-matrix/shipment-detail';
    final res =
    await _dio.get(url, queryParameters: {'shipmentId': shipmentId});
    final data = _json(res);
    if (data['success'] != true) {
      throw Exception('Failed to load shipment detail');
    }
    return ShipmentDetail.fromJson(data['data']);
  }

  /// GET /order-matrix/get-order-details?orderID=...
  /// (Full order header + product arrays; different from /order-details)
  Future<Map<String, dynamic>> getOrderFull(String orderId) async {
    final url = '$baseUrl/order-matrix/get-order-details';
    final res = await _dio.get(url, queryParameters: {'orderID': orderId});
    final data = _json(res);
    if (data['success'] != true) {
      throw Exception('Failed to load full order');
    }
    // The API returns two different structures, so we combine them
    final orderData = Map<String, dynamic>.from(data['data']['orderData'] ?? {});
    orderData['productDetails'] = data['data']['orderProductData'] ?? [];
    return orderData;
  }

  /// POST /order-matrix/add-order
  Future<ApiResult> addOrder(Map<String, dynamic> payload) async {
    final url = '$baseUrl/order-matrix/add-order';
    final res = await _dio.post(url, data: payload);
    return ApiResult.fromJson(_json(res));
  }

  /// POST /order-matrix/update-order  (expects {orderID, data:{...}})
  Future<ApiResult> updateOrder({
    required String orderId,
    required Map<String, dynamic> data,
  }) async {
    final url = '$baseUrl/order-matrix/update-order';
    final res =
    await _dio.post(url, data: {'orderID': orderId, 'data': data});
    return ApiResult.fromJson(_json(res));
  }

  /// DELETE /order-matrix/delete-order-details?Id=...
  Future<ApiResult> deleteOrder(String orderId) async {
    final url = '$baseUrl/order-matrix/delete-order-details';
    final res = await _dio.delete(url, queryParameters: {'Id': orderId});
    final data = _json(res);
    if (data.containsKey('message') && data['message'] is Map) {
      return ApiResult.fromJson(data['message']);
    }
    return ApiResult.fromJson(data);
  }

  /// POST /order-matrix/change-order-status
  Future<ApiResult> changeOrderStatus({
    required String orderId,
    required String orderStatus,
  }) async {
    final url = '$baseUrl/order-matrix/change-order-status';
    final res = await _dio.post(url,
        data: {'orderStatus': orderStatus, 'orderId': orderId});
    return ApiResult.fromJson(_json(res));
  }

  /// POST /order-matrix/update-payment-status
  Future<ApiResult> updatePaymentStatus({
    required String orderId,
    required String paymentStatus,
  }) async {
    final url = '$baseUrl/order-matrix/update-payment-status';
    final res = await _dio.post(url,
        data: {'paymentStatus': paymentStatus, 'orderId': orderId});
    return ApiResult.fromJson(_json(res));
  }

  /// GET /order-matrix/get-invoice-data?orderId=...
  Future<Map<String, dynamic>> getInvoiceData({
    required String orderId,
    String invoiceType = 'Commercial',
  }) async {
    final url = '$baseUrl/order-matrix/get-invoice-data';
    final res = await _dio.get(url,
        queryParameters: {'orderId': orderId, 'invoiceType': invoiceType});
    final data = _json(res);
    if (data['success'] != true) {
      throw Exception('Invoice data fetch failed');
    }
    return Map<String, dynamic>.from(data['data'] ?? {});
  }

  // ---- SHIPMENT -----------------------------------------------------------

  /// POST /order-matrix/add-shipment
  Future<ApiResult> addShipment(Map<String, dynamic> payload) async {
    final url = '$baseUrl/order-matrix/add-shipment';
    final res = await _dio.post(url, data: payload);
    return ApiResult.fromJson(_json(res));
  }

  /// POST /order-matrix/update-shipment
  Future<ApiResult> updateShipment({
    required String orderId,
    required String orderShipmentId,
    required Map<String, dynamic> data,
  }) async {
    final url = '$baseUrl/order-matrix/update-shipment';
    final res = await _dio.post(url, data: {
      'orderId': orderId,
      'orderShipmentId': orderShipmentId,
      'data': data
    });
    return ApiResult.fromJson(_json(res));
  }

  /// DELETE /order-matrix/delete-shipment-details?id=...
  Future<ApiResult> deleteShipment(String shipmentId) async {
    final url = '$baseUrl/order-matrix/delete-shipment-details';
    final res = await _dio.delete(url, queryParameters: {'id': shipmentId});
    return ApiResult.fromJson(_json(res));
  }

  /// Derives a compact shipment header from the full order payload.
  Future<ShipmentHeader> getShipmentHeader(String orderId) async {
    final full = await getOrderFull(orderId);
    final list = (full['shipment'] as List?) ?? const [];
    int count = list.length;
    double total = 0;
    DateTime? latest;
    for (final s in list) {
      if (s is Map<String, dynamic>) {
        total += _asD(s['grandTotal']);
        final dt = DateTime.tryParse((s['shipedDate'] ?? '').toString());
        if (dt != null && (latest == null || dt.isAfter(latest))) latest = dt;
      }
    }
    if (count == 0) {
      total = _asD(full['grandTotal']);
      latest = DateTime.tryParse((full['orderAt'] ?? '').toString()) ?? latest;
    }
    return ShipmentHeader(count: count == 0 ? 1 : count, total: total, lastDate: latest);
  }

  // ---- CUSTOMER & ADMIN ---------------------------------------------------

  /// GET /admin/sales-am-info - Fetches all account managers.
  Future<List<AccountManager>> getAccountManagers() async {
    final url = '$baseUrl/admin/sales-am-info';
    try {
      final res = await _dio.get(url);
      final data = _json(res);
      if (data is Map && data['success'] == true && data['data'] is List) {
        return (data['data'] as List)
            .map((e) => AccountManager.fromJson(e))
            .toList();
      }
      return [];
    } catch (e) {
      throw Exception('Failed to load Account Managers: $e');
    }
  }

  /// GET /customer-list/get-customer - Search for customers.
  Future<List<CustomerOption>> searchCustomers(String query) async {
    if (query.isEmpty) return [];
    final url = '$baseUrl/customer-list/get-customer';
    try {
      final res = await _dio.get(url, queryParameters: {'search': query});
      final data = _json(res);
      if (data is Map && data['success'] == true && data['data'] is List) {
        return (data['data'] as List)
            .map((e) => CustomerOption.fromJson(e))
            .toList();
      }
      return [];
    } catch (e) {
      // Return empty on error to avoid breaking autocomplete UI
      return [];
    }
  }

  /// POST /customer-list/add-customers
  Future<ApiResult> addCustomer(Map<String, dynamic> payload) async {
    final url = '$baseUrl/customer-list/add-customers';
    final res = await _dio.post(url, data: payload);
    return ApiResult.fromJson(_json(res));
  }

  /// POST /customer-list/update-customers
  Future<ApiResult> updateCustomer(Map<String, dynamic> payload) async {
    final url = '$baseUrl/customer-list/update-customers';
    final res = await _dio.post(url, data: payload);
    return ApiResult.fromJson(_json(res));
  }

  // ---- DASHBOARD ANALYTICS & GROUPING -------------------------------------

  /// GET /order-matrix/get-contients-order-details
  Future<List<GroupRow>> getContinentDetails(
      {String duration = '1Y', String? search, String? condition}) async {
    final url = '$baseUrl/order-matrix/get-contients-order-details';
    final qp = <String, dynamic>{
      'duration': duration,
      if (search != null && search.isNotEmpty) 'search': search,
      if (condition != null && condition.isNotEmpty && condition != 'ALL') ...{
        'condition': condition,
        'conditionType': condition,
      },
    };
    final res = await _dio.get(url, queryParameters: qp);
    final data = _json(res);
    if (data['success'] != true) throw Exception('Failed to load continents');
    return (data['data'] as List).map((e) => GroupRow.continent(e)).toList();
  }

  /// GET /order-matrix/get-country-order-details
  Future<List<GroupRow>> getCountryDetails(
      {String duration = '1Y', String? search, String? condition}) async {
    final url = '$baseUrl/order-matrix/get-country-order-details';
    final qp = <String, dynamic>{
      'duration': duration,
      if (search != null && search.isNotEmpty) 'search': search,
      if (condition != null && condition.isNotEmpty && condition != 'ALL') ...{
        'condition': condition,
        'conditionType': condition,
      },
    };
    final res = await _dio.get(url, queryParameters: qp);
    final data = _json(res);
    if (data['success'] != true) throw Exception('Failed to load countries');
    return (data['data'] as List).map((e) => GroupRow.country(e)).toList();
  }

  /// GET /order-matrix/get-company-order-details
  Future<List<GroupRow>> getCompanyDetails(
      {String duration = '1Y', String? condition}) async {
    final url = '$baseUrl/order-matrix/get-company-order-details';
    final qp = <String, dynamic>{
      'duration': duration,
      if (condition != null && condition.isNotEmpty && condition != 'ALL') ...{
        'condition': condition,
        'conditionType': condition,
      },
    };
    final res = await _dio.get(url, queryParameters: qp);
    final data = _json(res);
    if (data['success'] != true) throw Exception('Failed to load companies');
    return (data['data'] as List).map((e) => GroupRow.company(e)).toList();
  }

  /// GET /order-matrix/get-product-order-details
  Future<List<GroupRow>> getProductDetails(
      {String duration = '1Y', String? search, String? condition}) async {
    final url = '$baseUrl/order-matrix/get-product-order-details';
    final qp = <String, dynamic>{
      'duration': duration,
      if (search != null && search.isNotEmpty) 'search': search,
      if (condition != null && condition.isNotEmpty && condition != 'ALL') ...{
        'condition': condition,
        'conditionType': condition,
      },
    };
    final res = await _dio.get(url, queryParameters: qp);
    final data = _json(res);
    if (data['success'] != true) throw Exception('Failed to load products');
    return (data['data'] as List).map((e) => GroupRow.product(e)).toList();
  }

  /// GET /order-matrix/get-am-order-details
  Future<List<GroupRow>> getAmDetails(
      {String duration = '1Y', String? condition}) async {
    final url = '$baseUrl/order-matrix/get-am-order-details';
    final qp = <String, dynamic>{
      'duration': duration,
      if (condition != null && condition.isNotEmpty && condition != 'ALL') ...{
        'condition': condition,
        'conditionType': condition,
      },
    };
    final res = await _dio.get(url, queryParameters: qp);
    final data = _json(res);
    if (data['success'] != true) throw Exception('Failed to load AM');
    return (data['data'] as List).map((e) => GroupRow.am(e)).toList();
  }

  // ---- HELPERS & MISC -----------------------------------------------------

  /// GET /order-matrix/product-list?search=...
  Future<List<ProductOption>> productList({required String search}) async {
    final url = '$baseUrl/order-matrix/product-list';
    final res = await _dio.get(url, queryParameters: {'search': search});
    final data = _json(res);
    if (data['success'] == true && data['data'] is List) {
      return (data['data'] as List)
          .map((e) => ProductOption.fromJson(e))
          .toList();
    }
    return const [];
  }

  /// GET /order-matrix/partner-bandk-details
  Future<List<PartnerBank>> partnerBankDetails() async {
    final url = '$baseUrl/order-matrix/partner-bandk-details';
    final res = await _dio.get(url);
    final data = _json(res);
    if (data['success'] == true && data['data'] is List) {
      return (data['data'] as List)
          .map((e) => PartnerBank.fromJson(e))
          .toList();
    }
    return const [];
  }

  dynamic _json(Response res) =>
      res.data is String ? json.decode(res.data) : res.data;
}

// ====================== MODELS ==============================================

class ApiResult {
  final bool success;
  final String message;
  final dynamic data;
  ApiResult({required this.success, required this.message, this.data});
  factory ApiResult.fromJson(Map<String, dynamic> j) => ApiResult(
    success: j['success'] == true,
    message: (j['message'] ?? '').toString(),
    data: j['data'],
  );
}

class OrdersPage {
  final List<OrderSummary> orders;
  final int total, totalPages, pageSize, currentPage;
  OrdersPage({
    required this.orders,
    required this.total,
    required this.totalPages,
    required this.pageSize,
    required this.currentPage,
  });
  factory OrdersPage.fromJson(Map<String, dynamic> json) {
    final data =
    (json['data'] as List).map((e) => OrderSummary.fromJson(e)).toList();
    final p = json['pagination'] ?? {};
    return OrdersPage(
      orders: data,
      total: p['totalDocuments'] ?? data.length,
      totalPages: p['totalPages'] ?? 1,
      pageSize: p['pageSize'] ?? data.length,
      currentPage: p['currentPage'] ?? 1,
    );
  }
}

class OrderSummary {
  final String id, orderNo, orderStatus, currency;
  final String? paymentStatus;
  final double grandTotal;
  final String companyName, country, customerId;
  final String assignedTo;
  final DateTime? orderAt;
  OrderSummary({
    required this.id,
    required this.orderNo,
    required this.orderStatus,
    required this.currency,
    required this.grandTotal,
    required this.companyName,
    required this.country,
    required this.customerId,
    this.paymentStatus,
    this.assignedTo = '',
    this.orderAt,
  });
  factory OrderSummary.fromJson(Map<String, dynamic> j) {
    final c = j['customerDetails'] ?? {};
    DateTime? dt;
    if (j['orderAt'] is String) dt = DateTime.tryParse(j['orderAt']);
    return OrderSummary(
      id: (j['_id'] ?? '').toString(),
      customerId: (j['customerId'] ?? c['_id'] ?? '').toString(),
      orderNo: (j['orderNo'] ?? '').toString(),
      orderStatus: (j['orderStatus'] ?? '').toString(),
      currency: (j['currency'] ?? 'USD').toString(),
      grandTotal: _asD(j['grandTotal']),
      companyName: (c['companyName'] ?? '').toString(),
      country: (c['country'] ?? '').toString(),
      paymentStatus: j['paymentStatus'] as String?,
      assignedTo: (() {
        final v = j['assignedTo'];
        if (v is String) return v;
        if (v is Map) {
          for (final k in ['_id', 'id', 'value']) {
            final s = v[k];
            if (s is String && s.isNotEmpty) return s;
          }
        }
        return '';
      })(),
      orderAt: dt,
    );
  }

  OrderSummary copyWith({
    String? id,
    String? orderNo,
    String? orderStatus,
    String? currency,
    String? paymentStatus,
    double? grandTotal,
    String? companyName,
    String? country,
    String? customerId,
    String? assignedTo,
    DateTime? orderAt,
  }) {
    return OrderSummary(
      id: id ?? this.id,
      orderNo: orderNo ?? this.orderNo,
      orderStatus: orderStatus ?? this.orderStatus,
      currency: currency ?? this.currency,
      paymentStatus: paymentStatus ?? this.paymentStatus,
      grandTotal: grandTotal ?? this.grandTotal,
      companyName: companyName ?? this.companyName,
      country: country ?? this.country,
      customerId: customerId ?? this.customerId,
      assignedTo: assignedTo ?? this.assignedTo,
      orderAt: orderAt ?? this.orderAt,
    );
  }
}

class OrderDetails {
  final OrderHead head;
  final List<OrderLine> lines;
  OrderDetails({required this.head, required this.lines});
  factory OrderDetails.fromJson(Map<String, dynamic> j) {
    final od = j['orderDetails'] ?? {};
    final groups = (j['orderProducts'] as List? ?? []);
    final lines = <OrderLine>[];
    for (final g in groups) {
      for (final p in (g['products'] as List? ?? [])) {
        lines.add(OrderLine.fromJson(p));
      }
    }
    return OrderDetails(head: OrderHead.fromJson(od), lines: lines);
  }

  OrderDetails copyWith({
    OrderHead? head,
    List<OrderLine>? lines,
  }) {
    return OrderDetails(
      head: head ?? this.head,
      lines: lines ?? this.lines,
    );
  }
}

class OrderHead {
  final String orderNo, status, currency;
  final String? paymentStatus;
  final double shipmentAmount, vatPct, vatAmount, grandTotal;
  OrderHead({
    required this.orderNo,
    required this.status,
    required this.currency,
    this.paymentStatus,
    required this.shipmentAmount,
    required this.vatPct,
    required this.vatAmount,
    required this.grandTotal,
  });
  factory OrderHead.fromJson(Map<String, dynamic> j) => OrderHead(
    orderNo: (j['orderNo'] ?? '').toString(),
    status: (j['orderStatus'] ?? '').toString(),
    currency: (j['currency'] ?? 'USD').toString(),
    paymentStatus: (j['paymentStatus'] as String?)?.trim(),
    shipmentAmount: _asD(j['shipmentAmount']),
    vatPct: _asD(j['vatPercentage']),
    vatAmount: _asD(j['vatAmount']),
    grandTotal: _asD(j['grandTotal']),
  );
  OrderHead copyWith({
    String? orderNo,
    String? status,
    String? currency,
    String? paymentStatus,
    double? shipmentAmount,
    double? vatPct,
    double? vatAmount,
    double? grandTotal,
  }) {
    return OrderHead(
      orderNo: orderNo ?? this.orderNo,
      status: status ?? this.status,
      currency: currency ?? this.currency,
      paymentStatus: paymentStatus ?? this.paymentStatus,
      shipmentAmount: shipmentAmount ?? this.shipmentAmount,
      vatPct: vatPct ?? this.vatPct,
      vatAmount: vatAmount ?? this.vatAmount,
      grandTotal: grandTotal ?? this.grandTotal,
    );
  }
}

class OrderLine {
  final String id, partCode, condition, description, category;
  final int orderQty, shipmentQty;
  final double unitPrice, linePrice;
  OrderLine({
    required this.id,
    required this.partCode,
    required this.orderQty,
    required this.shipmentQty,
    required this.unitPrice,
    required this.linePrice,
    required this.condition,
    required this.description,
    required this.category,
  });
  factory OrderLine.fromJson(Map<String, dynamic> j) => OrderLine(
    id: j['_id'] ?? '',
    partCode: j['partCode'] ?? j['productCode'] ?? '',
    orderQty: (j['orderQty'] ?? j['qty'] ?? 0) as int,
    shipmentQty: (j['shipmentQty'] ?? 0) as int,
    unitPrice: _asD(j['unitPrice']),
    linePrice: _asD(j['linePrice']),
    condition: j['conditionType'] ?? j['condition'] ?? '',
    description: j['description'] ?? '',
    category: j['category'] ?? '',
  );
}

class ShipmentDetail {
  final ShipmentHead head;
  final List<OrderLine> shippedLines;
  ShipmentDetail({required this.head, required this.shippedLines});
  factory ShipmentDetail.fromJson(Map<String, dynamic> j) {
    final head = ShipmentHead.fromJson(j['shipmentData'] ?? {});
    final blocks = (j['shipmentProduct'] as List? ?? []);
    final lines = <OrderLine>[];
    for (final b in blocks) {
      for (final p in (b['shipmentProduct'] as List? ?? [])) {
        lines.add(OrderLine.fromJson(p));
      }
    }
    return ShipmentDetail(head: head, shippedLines: lines);
  }
}

class ShipmentHead {
  final String no, currency, exWork;
  final double grandTotal;
  ShipmentHead({
    required this.no,
    required this.currency,
    required this.exWork,
    required this.grandTotal,
  });
  factory ShipmentHead.fromJson(Map<String, dynamic> j) => ShipmentHead(
    no: j['orderShipmentNo'] ?? '',
    currency: j['currency'] ?? '',
    exWork: j['exWork'] ?? '',
    grandTotal: _asD(j['grandTotal']),
  );
}

class GroupRow {
  GroupRow(
      {required this.title, required this.qty, required this.value, this.extra});
  final String title;
  final double qty;
  final double value;
  final Map<String, dynamic>? extra;
  factory GroupRow.continent(Map<String, dynamic> j) => GroupRow(
    title: j['continentCode'] ?? '',
    qty: _asD(j['totalQty']),
    value: _asD(j['totalFinalPrice']),
    extra: {'parts': j['totalPartCodeCount']},
  );
  factory GroupRow.country(Map<String, dynamic> j) => GroupRow(
    title: j['country'] ?? '',
    qty: _asD(j['totalQty']),
    value: _asD(j['totalFinalPrice']),
    extra: {'parts': j['totalPartCodeCount']},
  );
  factory GroupRow.company(Map<String, dynamic> j) => GroupRow(
    title: j['companyName'] ?? '',
    qty: _asD(j['totalQty']),
    value: _asD(j['totalFinalPrice']),
    extra: {'uniqueCodes': j['totalUniquePartCodes']},
  );
  factory GroupRow.product(Map<String, dynamic> j) => GroupRow(
    title: j['partCode'] ?? '',
    qty: _asD(j['totalQty']),
    value: _asD(j['totalFinalPrice']),
  );
  factory GroupRow.am(Map<String, dynamic> j) => GroupRow(
    title: j['createdBy'] ?? '',
    qty: _asD(j['totalQty']),
    value: _asD(j['totalFinalPrice']),
    extra: {'parts': j['totalPartCodeCount']},
  );
}

class ProductOption {
  final String id;
  final String modelNo;
  final String description;
  final String category;
  ProductOption({
    required this.id,
    required this.modelNo,
    required this.description,
    required this.category,
  });
  factory ProductOption.fromJson(Map<String, dynamic> j) => ProductOption(
    id: (j['_id'] ?? '').toString(),
    modelNo:
    (j['modelNo'] ?? j['productCode'] ?? j['partCode'] ?? '').toString(),
    description: (j['description'] ?? '').toString(),
    category: (j['category'] ?? '').toString(),
  );
}

class CustomerOption {
  final String id;
  final String companyName;
  final String country;
  final String amName;
  CustomerOption({required this.id, required this.companyName, required this.country, required this.amName});
  factory CustomerOption.fromJson(Map<String, dynamic> j) => CustomerOption(
    id: (j['_id'] ?? '').toString(),
    companyName: (j['companyName'] ?? '').toString(),
    country: (j['country'] ?? '').toString(),
    amName: (j['amName'] ?? '').toString(),
  );
}

class AccountManager {
  final String id;
  final String name;
  AccountManager({required this.id, required this.name});
  factory AccountManager.fromJson(Map<String, dynamic> j) => AccountManager(
    id: (j['_id'] ?? j['id'] ?? '').toString(),
    name: (j['name'] ?? j['fullName'] ?? '').toString(),
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
          other is AccountManager && runtimeType == other.runtimeType && id == other.id;

  @override
  int get hashCode => id.hashCode;
}

class PartnerBank {
  final String partnerId;
  final String partnerName;
  final List<BankDetail> bankDetails;
  PartnerBank(
      {required this.partnerId,
        required this.partnerName,
        required this.bankDetails});
  factory PartnerBank.fromJson(Map<String, dynamic> j) => PartnerBank(
    partnerId: (j['partnerId'] ?? '').toString(),
    partnerName: (j['partnerName'] ?? '').toString(),
    bankDetails: (j['bankDetails'] as List? ?? [])
        .map((e) => BankDetail.fromJson(e as Map<String, dynamic>))
        .toList(),
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
          other is PartnerBank &&
              runtimeType == other.runtimeType &&
              partnerId == other.partnerId;
  @override
  int get hashCode => partnerId.hashCode;
}

class BankDetail {
  final String id;
  final String shortName;
  final String currency;
  final String bankName;
  final String bankAddress;
  final String swiftCode;
  final String iban;
  BankDetail({
    required this.id,
    required this.shortName,
    required this.currency,
    required this.bankName,
    required this.bankAddress,
    required this.swiftCode,
    required this.iban,
  });
  factory BankDetail.fromJson(Map<String, dynamic> j) => BankDetail(
    id: (j['_id'] ?? '').toString(),
    shortName: (j['shortName'] ?? '').toString(),
    currency: (j['currency'] ?? '').toString(),
    bankName: (j['bankName'] ?? '').toString(),
    bankAddress: (j['bankAddress'] ?? '').toString(),
    swiftCode: (j['swiftCode'] ?? '').toString(),
    iban: (j['ibanMandatory'] ?? '').toString(),
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
          other is BankDetail && runtimeType == other.runtimeType && id == other.id;

  @override
  int get hashCode => id.hashCode;
}

class ShipmentHeader {
  final int count;
  final double total;
  final DateTime? lastDate;
  ShipmentHeader({required this.count, required this.total, required this.lastDate});
}

class OrderShipmentSummary {
  final String id;
  final String shipmentNo;
  final DateTime date;
  final double grandTotal;
  final String currency;
  OrderShipmentSummary({
    required this.id,
    required this.shipmentNo,
    required this.date,
    required this.grandTotal,
    required this.currency,
  });
  factory OrderShipmentSummary.fromJson(Map<String, dynamic> j) =>
      OrderShipmentSummary(
        id: (j['_id'] ?? '').toString(),
        shipmentNo: (j['orderShipmentNo'] ?? '').toString(),
        date: DateTime.tryParse(j['date'] ?? '') ?? DateTime.now(),
        grandTotal: _asD(j['grandTotal']),
        currency: (j['currency'] ?? 'USD').toString(),
      );
}

double _asD(dynamic v) {
  if (v == null) return 0;
  if (v is num) return v.toDouble();
  return double.tryParse('$v') ?? 0;
}
// lib/services/api_service.dart
import 'package:dio/dio.dart';
import 'package:dio_cookie_manager/dio_cookie_manager.dart';
import 'package:cookie_jar/cookie_jar.dart';

import 'Products_model.dart';



class ApiService {
  late final Dio _dio;
  late final CookieJar _cookieJar;
  bool _isLoggedIn = false;

  /// Expose the same Dio & CookieJar so other services (e.g., AccessApi)
  /// reuse the session cookies and interceptors.
  Dio get dio => _dio;
  CookieJar get cookieJar => _cookieJar;

  ApiService({
    Dio? dio,
    CookieJar? cookieJar,
  }) {
    _dio = dio ??
        Dio(
          BaseOptions(
            baseUrl: 'https://dev.api.change-networks.com/api/v1',
            headers: {"Content-Type": "application/json"},
            connectTimeout: const Duration(seconds: 8),
            receiveTimeout: const Duration(seconds: 20),
          ),
        );

    _cookieJar = cookieJar ?? CookieJar();

    // Add cookie manager only once
    final hasCookieMgr = _dio.interceptors.any((i) => i is CookieManager);
    if (!hasCookieMgr) {
      _dio.interceptors.add(CookieManager(_cookieJar));
    }

    // ✅ Add a logger once (helps surface real server errors in your console)
    final hasLogger = _dio.interceptors.any((i) => i is LogInterceptor);
    if (!hasLogger) {
      _dio.interceptors.add(LogInterceptor(
        requestBody: true,
        responseBody: true,
        requestHeader: false,
        responseHeader: false,
      ));
    }
  }

  /// Hardcoded login credentials (replace if needed)
  final String _email = "test@gmail.com";
  final String _password =
      "dca5f3ad8973a12efd62e0359be4bc86:55c030026caac586f3b9909e6d60ca32";

  /// Public so other layers can ensure session when needed.
  Future<void> ensureLogin() async {
    if (_isLoggedIn) return;

    try {
      final res = await _dio.post(
        '/admin/login',
        data: {
          "email": _email,
          "password": _password,
        },
      );

      final ok = (res.data is Map) && (res.data['success'] == true);
      if (!ok) {
        final msg = (res.data is Map) ? res.data['message'] : res.data?.toString();
        throw Exception('Login failed ${msg != null ? "– $msg" : ""}');
      }
      _isLoggedIn = true;
    } on DioException catch (e) {
      final status = e.response?.statusCode;
      final body = e.response?.data;
      throw Exception('Login failed (HTTP $status) ${body ?? e.message}');
    }
  }

  /// ✅ Allow services to clear cookies & force a re-login (e.g., after a 401).
  void forceRelogin() {
    _isLoggedIn = false;
    // Optional but handy to avoid stale cookies:
    try { _cookieJar.deleteAll(); } catch (_) {}
  }

  // ----------------- PRODUCT LIST APIs -----------------

  Future<List<Product>> getAllProducts({
    int page = 1,
    int limit = 20,
  }) async {
    await ensureLogin();
    final response = await _dio.post(
      '/product-list/get-product-details',
      data: {"page": page, "limit": limit},
    );

    if (response.data['success'] == true) {
      final list = (response.data['data'] as List)
          .map((e) => Product.fromJson(e))
          .toList();
      return List<Product>.from(list);
    }
    throw Exception('Failed to fetch products');
  }

  Future<void> addProduct(Product product) async {
    await ensureLogin();

    // IMPORTANT: send price as nested map so lvl1/lvl2 persist correctly.
    final payload = {
      "brand": product.brand,
      "exWork": product.exWork,
      "stockStatus": product.stockStatus,
      "conditionStatus": product.conditionStatus,
      "category": product.category,
      "series": product.series,
      "qty": product.qty,
      "modelNo": product.modelNo,
      "description": product.description,

      "lvl1": product.price.lvl1,
      "lvl2": product.price.lvl2,

      "remark": product.remark,
    };

    final res = await _dio.post('/product-list/product', data: payload);
    if (res.data['success'] != true) {
      throw Exception('Failed to add product');
    }
  }

  Future<void> updateProduct(Product product) async {
    await ensureLogin();

    final res = await _dio.post(
      '/product-list/update-product',
      data: {
        "id": product.id,
        "modelNo": product.modelNo,
        "description": product.description,
        "category": product.category,
        "series": product.series,
        "brand": product.brand,
        "exWork": product.exWork,
        "price": {
          "lvl1": product.price.lvl1,
          "lvl2": product.price.lvl2,
        },
        "qty": product.qty,
        "stockStatus": product.stockStatus,
        "conditionStatus": product.conditionStatus,
        "remark": product.remark,
      },
    );

    if (res.data['success'] != true) {
      throw Exception('Failed to update product');
    }
  }

  Future<void> deleteProduct(String objectId) async {
    await ensureLogin();

    final res = await _dio.post(
      '/product-list/delete-product',
      data: {"objectId": objectId},
    );

    if (res.data['success'] != true) {
      throw Exception('Failed to delete product');
    }
  }
}

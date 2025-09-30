import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import 'Products_model.dart';
import 'api_new.dart';

/// Minimal repository that persists a local JSON cache for fast UX.
/// No new dependencies (uses path_provider only).
class ProductRepository {
  final ApiService _api;
  ProductRepository({ApiService? api}) : _api = api ?? ApiService();

  Future<File> _cacheFile() async {
    final dir = await getApplicationDocumentsDirectory();
    return File('${dir.path}/products_cache.json');
    // You can version this filename later if needed.
  }

  Future<List<Product>> loadCache() async {
    try {
      final file = await _cacheFile();
      if (!await file.exists()) return [];
      final text = await file.readAsString();
      if (text.trim().isEmpty) return [];
      final List<dynamic> jsonList = json.decode(text);
      return jsonList.map((e) => Product.fromJson(e as Map<String, dynamic>)).toList();
    } catch (_) {
      return [];
    }
  }

  Future<void> saveCache(List<Product> products) async {
    try {
      final file = await _cacheFile();
      final jsonList = products.map<Map<String, dynamic>>((p) => p.toJson()).toList();
      await file.writeAsString(json.encode(jsonList));
    } catch (_) {
      // non-fatal
    }
  }

  /// Fetch all products (paged) from server.
  Future<List<Product>> fetchAllPaged({int limit = 200}) async {
    final List<Product> all = [];
    int page = 1;
    bool more = true;
    while (more) {
      final chunk = await _api.getAllProducts(page: page, limit: limit);
      if (chunk.isEmpty) {
        more = false;
      } else {
        all.addAll(chunk);
        page++;
      }
    }
    return all;
  }

  /// Server ops (you can keep calling ApiService directly too).
  Future<void> add(Product p) => _api.addProduct(p);
  Future<void> update(Product p) => _api.updateProduct(p);
  Future<void> delete(String id) => _api.deleteProduct(id);
}

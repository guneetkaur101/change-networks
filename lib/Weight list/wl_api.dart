// lib/Weight list/wl_api.dart
import 'dart:io';
import 'package:dio/dio.dart';

class WLApiService {
  static const String _base = 'https://dev.api.change-networks.com/api/v1';

  final Dio _dio;

  /// Construct with the already-authenticated cookie from AuthProvider.
  WLApiService({required String cookie})
      : _dio = Dio(BaseOptions(
    baseUrl: _base,
    headers: {
      HttpHeaders.contentTypeHeader: 'application/json',
      'Cookie': cookie, // <<— IMPORTANT
    },
    validateStatus: (s) => s != null && s >= 200 && s < 500,
  ));

  bool _is2xx(Response res) =>
      (res.statusCode ?? 0) >= 200 && (res.statusCode ?? 0) < 300;

  bool _ok(Response res) =>
      _is2xx(res) &&
          (res.data is Map &&
              (res.data['success'] == true ||
                  (res.data['message']?.toString().toLowerCase().contains('success') ?? false)));

  Future<List<Map<String, dynamic>>> getWeightList() async {
    final res = await _dio.get('/weight-list/get-weightList');
    if (_is2xx(res) && (res.data?['success'] == true)) {
      final List data = res.data['data'] ?? [];
      return data.cast<Map<String, dynamic>>();
    }
    throw Exception(res.data?['message'] ?? 'Fetch failed');
  }

  Future<void> addWeight({
    required String modelNo,
    required String dimensionCm,
    required num weightKg,
    required num weightLbs,
  }) async {
    final res = await _dio.post('/weight-list/add-weightList', data: {
      'dimensionCm': dimensionCm,
      'modelNo': modelNo,
      'weightKg': '$weightKg',
      'weightLbs': '$weightLbs',
    });
    if (!_ok(res)) throw Exception(res.data?['message'] ?? 'Add failed');
  }

  Future<void> updateWeight({
    required String id,
    required String modelNo,
    required String dimensionCm,
    required num weightKg,
    required num weightLbs,
  }) async {
    final res = await _dio.put('/weight-list/update-weightList', data: {
      'id': id,
      'modelNo': modelNo,
      'weightKg': weightKg,
      'weightLbs': weightLbs,
      'dimensionCm': dimensionCm,
    });
    if (!_ok(res)) throw Exception(res.data?['message'] ?? 'Update failed');
  }

  Future<int> updateWeights(List<Map<String, dynamic>> items) async {
    int ok = 0;
    for (final it in items) {
      try {
        await updateWeight(
          id: it['id'] as String,
          modelNo: it['modelNo'] as String,
          dimensionCm: it['dimensionCm'] as String,
          weightKg: it['weightKg'] as num,
          weightLbs: it['weightLbs'] as num,
        );
        ok++;
      } catch (_) {}
    }
    if (ok == 0) throw Exception('No rows updated');
    return ok;
  }

  Future<void> deleteWeight(String id) async {
    final res = await _dio.post('/weight-list/delete-weightList', data: {'objectId': id});
    if (!_ok(res)) throw Exception(res.data?['message'] ?? 'Delete failed');
  }

  Future<int> deleteWeights(List<String> ids) async {
    int ok = 0;
    for (final id in ids) {
      try {
        await deleteWeight(id);
        ok++;
      } catch (_) {}
    }
    if (ok == 0) throw Exception('No rows deleted');
    return ok;
  }
}

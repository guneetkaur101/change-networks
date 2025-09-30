// lib/promotion/promotion_api.dart
import 'package:dio/dio.dart';

import '../products List/api_new.dart';


class PromotionItem {
  final String id;
  final String brand;
  final String condition;
  final String category;
  final int? quantity;
  final String model;
  final num? china;
  final num? dubai;
  final num? dubaidollar;
  final String remark;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  PromotionItem({
    required this.id,
    required this.brand,
    required this.condition,
    required this.category,
    required this.quantity,
    required this.model,
    required this.china,
    required this.dubai,
    required this.dubaidollar,
    required this.remark,
    required this.createdAt,
    required this.updatedAt,
  });

  factory PromotionItem.fromJson(Map<String, dynamic> j) => PromotionItem(
    id: (j['_id'] ?? j['id'] ?? '').toString(),
    brand: (j['brand'] ?? '').toString(),
    condition: (j['condition'] ?? '').toString(),
    category: (j['category'] ?? '').toString(),
    quantity: j['quantity'] == null ? null : int.tryParse(j['quantity'].toString()),
    model: (j['model'] ?? '').toString(),
    china: j['china'] == null ? null : num.tryParse(j['china'].toString()),
    dubai: j['dubai'] == null ? null : num.tryParse(j['dubai'].toString()),
    dubaidollar: j['dubaidollar'] == null ? null : num.tryParse(j['dubaidollar'].toString()),
    remark: (j['remark'] ?? '').toString(),
    createdAt: j['createdAt'] != null ? DateTime.tryParse(j['createdAt'].toString()) : null,
    updatedAt: j['updatedAt'] != null ? DateTime.tryParse(j['updatedAt'].toString()) : null,
  );

  Map<String, dynamic> toJson() => {
    "brand": brand,
    "condition": condition,
    "category": category,
    "quantity": quantity,
    "model": model,
    "china": china,
    "dubai": dubai,
    "dubaidollar": dubaidollar,
    "remark": remark,
  };

  PromotionItem copyWith({
    String? id,
    String? brand,
    String? condition,
    String? category,
    int? quantity,
    String? model,
    num? china,
    num? dubai,
    num? dubaidollar,
    String? remark,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) {
    return PromotionItem(
      id: id ?? this.id,
      brand: brand ?? this.brand,
      condition: condition ?? this.condition,
      category: category ?? this.category,
      quantity: quantity ?? this.quantity,
      model: model ?? this.model,
      china: china ?? this.china,
      dubai: dubai ?? this.dubai,
      dubaidollar: dubaidollar ?? this.dubaidollar,
      remark: remark ?? this.remark,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }
}

class PromotionService {
  final ApiService api;
  PromotionService(this.api);

  Map<String, dynamic> _compact(Map<String, dynamic> m) {
    final mm = Map<String, dynamic>.from(m);
    mm.removeWhere((k, v) {
      if (v == null) return true;
      if (v is String && v.trim().isEmpty) return true;
      return false;
    });
    return mm;
  }

  Future<List<PromotionItem>> list() async {
    await api.ensureLogin();
    final res = await api.dio.post(
      '/promotion/get-promotion-lists',
      options: Options(validateStatus: (_) => true),
    );
    final ok = (res.data is Map) && (res.data['success'] == true);
    if (ok) {
      final list = (res.data['data'] as List)
          .map((e) => PromotionItem.fromJson(Map<String, dynamic>.from(e)))
          .toList();
      return List<PromotionItem>.from(list);
    }
    final msg = (res.data is Map) ? (res.data['message']?.toString() ?? '') : '';
    throw Exception('Failed to load promotions ${msg.isEmpty ? '(HTTP ${res.statusCode})' : msg}');
  }

  Future<PromotionItem> add(
      PromotionItem item, {
        String? availability,
        String? exWork,
        String? type,
        num? price,
      }) async {
    await api.ensureLogin();

    final payload = _compact({
      ...item.toJson(),
      "quantity": item.quantity ?? 0,
      "inDubai": "",
      "inChina": "",
      if (availability != null) "availability": availability,
      if (exWork != null) "exWork": exWork,
      if (type != null) "type": type,
      if (price != null) "price": price,
    });

    final res = await api.dio.post(
      '/promotion/add-promotion-data',
      data: payload,
      options: Options(validateStatus: (_) => true),
    );

    final data = res.data;
    final bool success = (data is Map) && (data['success'] == true);
    if (success) {
      final raw = data['data'];
      if (raw is Map) {
        return PromotionItem.fromJson(Map<String, dynamic>.from(raw));
      } else if (raw is List && raw.isNotEmpty) {
        return PromotionItem.fromJson(Map<String, dynamic>.from(raw.first));
      } else {
        // Fallback if API returns only an id/empty object
        return item.copyWith(
          id: (raw ?? '').toString(),
          createdAt: DateTime.now(),
          updatedAt: DateTime.now(),
        );
      }
    }

    String message = 'Add failed';
    if (data is Map) {
      if (data['message'] != null && data['message'].toString().trim().isNotEmpty) {
        message = data['message'].toString();
      } else if (data['errors'] != null) {
        message = data['errors'].toString();
      }
    } else if (data != null) {
      message = data.toString();
    }
    throw Exception(message);
  }

  Future<void> update(String id, PromotionItem item) async {
    await api.ensureLogin();
    final payload = _compact({
      "id": id,
      ...item.toJson(),
      "inDubai": "",
      "inChina": "",
    });

    final res = await api.dio.put(
      '/promotion/update-promotion-data',
      data: payload,
      options: Options(validateStatus: (_) => true),
    );

    final ok = (res.data is Map) && (res.data['success'] == true);
    if (!ok) {
      final msg = (res.data is Map) ? (res.data['message']?.toString() ?? '') : '';
      throw Exception('Update failed ${msg.isEmpty ? '(HTTP ${res.statusCode})' : msg}');
    }
  }

  Future<void> delete(String id) async {
    await api.ensureLogin();
    final res = await api.dio.delete(
      '/promotion/delete-promotion-data',
      data: {"id": id},
      options: Options(validateStatus: (_) => true),
    );

    final ok = (res.data is Map) && (res.data['success'] == true);
    if (!ok) {
      final msg = (res.data is Map) ? (res.data['message']?.toString() ?? '') : '';
      throw Exception('Delete failed ${msg.isEmpty ? '(HTTP ${res.statusCode})' : msg}');
    }
  }
}

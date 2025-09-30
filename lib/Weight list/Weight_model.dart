class WeightItem {
  final String id;
  final String modelNo;
  final num weightKg;
  final num weightLbs;
  final String dimensionCm; // empty string when missing

  WeightItem({
    required this.id,
    required this.modelNo,
    required this.weightKg,
    required this.weightLbs,
    required this.dimensionCm,
  });

  factory WeightItem.fromApi(Map<String, dynamic> json) {
    String _dimToString(dynamic dim) {
      if (dim == null) return '';
      if (dim is Map) {
        final x = dim['x']?.toString().trim();
        final y = dim['y']?.toString().trim();
        final z = dim['z']?.toString().trim();
        bool bad(String? v) => v == null || v.isEmpty || v.toLowerCase() == 'null';
        if (bad(x) || bad(y) || bad(z)) return '';
        return '${x}x${y}x${z}';
      }
      final s = dim.toString().trim();
      if (s.isEmpty) return '';
      if (s.toLowerCase().contains('null')) return '';
      return s;
    }

    num _num(dynamic v) => v is num ? v : num.tryParse(v?.toString() ?? '') ?? 0;

    return WeightItem(
      id: json['_id']?.toString() ?? '',
      modelNo: json['modelNo']?.toString() ?? '',
      weightKg: _num(json['weightKg']),
      weightLbs: _num(json['weightLbs']),
      dimensionCm: _dimToString(json['dimensionCm']),
    );
  }
}

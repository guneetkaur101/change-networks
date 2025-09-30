class StockProduct {
  final String id;
  final String modelNo;
  final String description;
  final String category;
  final String series;
  final String brand;
  // final String location;
  final double exWork;
  final double lvl1;
  final double lvl2;
  final int qty;
  final String stockStatus;
  final String conditionStatus;
  final String remark;
  bool isHovered;

  StockProduct({
    required this.id,
    required this.modelNo,
    required this.description,
    required this.category,
    required this.series,
    required this.brand,
    // required this.location,
    required this.exWork,
    required this.lvl1,
    required this.lvl2,
    required this.qty,
    required this.stockStatus,
    required this.conditionStatus,
    required this.remark,
    this.isHovered = false,
  });

  factory StockProduct.fromJson(Map<String, dynamic> json) {
    return StockProduct(
      id: json['_id'] ?? '',
      modelNo: json['modelNo'] ?? '',
      description: json['description'] ?? '',
      category: json['category'] ?? '',
      series: json['series'] ?? '',
      brand: json['brand'] ?? '',
      // location: json['location'] ?? '',
      exWork: double.tryParse(json['exWork'].toString()) ?? 0.0,
      lvl1: double.tryParse(json['price']?['lvl1']?.toString() ?? '0') ?? 0.0,
      lvl2: double.tryParse(json['price']?['lvl2']?.toString() ?? '0') ?? 0.0,
      qty: json['qty'] ?? 0,
      stockStatus: json['stockStatus'] ?? '',
      conditionStatus: json['conditionStatus'] ?? '',
      remark: json['remark'] ?? '',
      isHovered: false, // 👈 always false when creating from API
    );
  }

}

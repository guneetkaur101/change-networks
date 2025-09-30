class Product {
  final String id;
  final String brand;
  final String exWork;
  final int qty;
  final String modelNo;
  final String description;
  final String stockStatus;
  final String conditionStatus;
  final String category;
  final String series;
  final String remark;
  final Price price;

  Product({
    required this.id,
    required this.brand,
    required this.exWork,
    required this.qty,
    required this.modelNo,
    required this.description,
    required this.stockStatus,
    required this.conditionStatus,
    required this.category,
    required this.series,
    required this.remark,
    required this.price,
  });

  factory Product.fromJson(Map<String, dynamic> json) {
    print("Parsing product: ${json['modelNo']} - price: ${json['price']}");
    return Product(
      id: json['_id'] ?? '',
      brand: json['brand'] ?? '',
      exWork: json['exWork']?.toString() ?? '',
      qty: (json['qty'] as num?)?.toInt() ?? 0,
      modelNo: json['modelNo'] ?? '',
      description: json['description'] ?? '',
      stockStatus: json['stockStatus'] ?? '',
      conditionStatus: json['conditionStatus'] ?? '',
      category: json['category'] ?? '',
      series: json['series'] ?? '',
      remark: json['remark'] ?? '',
      price: Price.fromJson(json['price'] ?? {}),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      '_id': id,
      'brand': brand,
      'exWork': exWork,
      'qty': qty,
      'modelNo': modelNo,
      'description': description,
      'stockStatus': stockStatus,
      'conditionStatus': conditionStatus,
      'category': category,
      'series': series,
      'remark': remark,
      'price': price.toJson(),
    };
  }
}

class Price {
  final num? lvl1;
  final num? lvl2;

  Price({this.lvl1, this.lvl2});

  factory Price.fromJson(Map<String, dynamic> json) {
    print("Parsing price: $json");
    return Price(
      lvl1: json['lvl1'] as num?,
      lvl2: json['lvl2'] as num?,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'lvl1': lvl1,
      'lvl2': lvl2,
    };
  }
}

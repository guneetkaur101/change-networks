import 'dart:convert';
import 'package:http/http.dart' as http;
import '../models/stock_model.dart';
import 'dart:io';

class StockService {
  static const String baseUrl = 'https://dev.api.change-networks.com/api/v1/product-list';

  // Get all products (authorized)
  static Future<List<StockProduct>> getAllProducts(String cookie) async {
    final url = Uri.parse('$baseUrl/get-product-details');
    print("🔹 Fetching products from $url");
    try {
      final response = await http.post(
        url,
        headers: {
          'Content-Type': 'application/json',
          'Cookie': cookie, // send login cookie
        },
        body: jsonEncode({}),
      );

      print("Status code: ${response.statusCode}");
      // print("Response body: ${response.body}");

    if (response.statusCode == 200) {
      final Map<String, dynamic> data = jsonDecode(response.body);
      if (data['success'] == true) {
        final List products = data['data'];
        print("Products fetched: ${products.length}");
        return products.map((e) => StockProduct.fromJson(e)).toList();
      } else {
        print("API returned success=false");
        throw Exception('API returned success=false');
      }
    } else {
      print("Failed to load products: ${response.statusCode}");
      throw Exception('Failed to load products: ${response.statusCode}');
    }
  }catch (e) {
      print("Error in getAllProducts: $e");
      rethrow;
    }
  }

  // Delete product (authorized)
  static Future<void> deleteProduct(String id, String cookie) async {
    final url = Uri.parse('$baseUrl/delete/$id');

    final response = await http.delete(
      url,
      headers: {'Cookie': cookie},
    );

    if (response.statusCode != 200) {
      throw Exception('Failed to delete product');
    }
  }

  static Future<bool> addOrUploadProduct({
    Map<String, dynamic>? product,
    String? filePath,
    required String cookie,
  }) async {
    try {
      // 📂 Case 1: Upload file
      if (filePath != null && filePath.isNotEmpty) {
        final file = File(filePath);
        if (!file.existsSync()) {
          print("File does not exist: $filePath");
          return false;
        }

        print("Uploading file: $filePath");

        var request = http.MultipartRequest("POST", Uri.parse("$baseUrl/product"));
        request.headers["Cookie"] = cookie;
        request.files.add(await http.MultipartFile.fromPath("file", filePath));

        print("Headers: ${request.headers}");
        print("Files: ${request.files.map((f) => f.filename).toList()}");

        final streamedResponse = await request.send();
        final response = await http.Response.fromStream(streamedResponse);

        print("Status code: ${response.statusCode}");
        print("Response body: ${response.body}");

        if (response.statusCode == 200 || response.statusCode == 201) {
          final data = jsonDecode(response.body);
          return data["success"] == true;
        } else {
          print("Upload failed with status ${response.statusCode}");
          return false;
        }
      }

      // 📝 Case 2: Add single product (form)
      if (product != null) {
        print("Adding product: $product");
        final response = await http.post(
          Uri.parse("$baseUrl/product"),
          headers: {
            "Content-Type": "application/json",
            "Cookie": cookie,
          },
          body: jsonEncode(product),
        );

        print("Status code: ${response.statusCode}");
        print("Response body: ${response.body}");

        if (response.statusCode == 200 || response.statusCode == 201) {
          final data = jsonDecode(response.body);
          return data["success"] == true;
        } else {
          print("Add failed with status ${response.statusCode}");
          return false;
        }
      }

      throw Exception("Either product data or filePath must be provided.");
    } catch (e) {
      print("Error in addOrUploadProduct: $e");
      return false;
    }
  }


}



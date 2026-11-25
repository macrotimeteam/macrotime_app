import 'dart:convert';

import 'package:http/http.dart' as http;

class OpenFoodFactsService {
  static const _fields =
      'code,product_name,brands,serving_size,serving_quantity,'
      'serving_quantity_unit,ingredients_text,allergens_tags,nutriments';
  static const _headers = {
    'User-Agent':
        'MacroTime/1.0 (https://github.com/macrotimeteam/macrotime_app)',
  };

  Future<List<Map<String, dynamic>>> searchProducts(String productName) async {
    final query = productName.trim();
    if (query.length < 2) return [];
    final url = Uri.https('world.openfoodfacts.org', '/cgi/search.pl', {
      'search_terms': query,
      'search_simple': '1',
      'action': 'process',
      'json': '1',
      'page_size': '12',
      'fields': _fields,
    });
    final response = await http
        .get(url, headers: _headers)
        .timeout(const Duration(seconds: 15));
    if (response.statusCode != 200) {
      throw StateError('The food database is unavailable.');
    }
    final data = jsonDecode(response.body);
    final products = data is Map ? data['products'] : null;
    if (products is! List) return [];
    return [
      for (final product in products)
        if (product is Map<String, dynamic>) product,
    ];
  }

  Future<Map<String, dynamic>?> getProduct(String barcode) async {
    String code = barcode.trim();

    if (code.isEmpty || !RegExp(r'^[0-9]+$').hasMatch(code)) {
      throw ArgumentError('Enter a valid barcode');
    }

    Uri url = Uri.https(
      'world.openfoodfacts.org',
      '/api/v3/product/$code',
      {
        'fields': _fields,
      },
    );

    http.Response response = await http
        .get(
          url,
          headers: _headers,
        )
        .timeout(const Duration(seconds: 15));

    if (response.statusCode == 404) {
      return null;
    }

    if (response.statusCode != 200) {
      throw Exception('Food database unavailable: ${response.statusCode}');
    }

    dynamic data = jsonDecode(response.body);

    if (data is! Map || data['product'] is! Map) {
      return null;
    }

    return Map<String, dynamic>.from(data['product']);
  }
}

import 'dart:convert';

import 'package:http/http.dart' as http;

class OpenFoodFactsService {
  Future<Map<String, dynamic>?> getProduct(String barcode) async {
    String code = barcode.trim();

    if (code.isEmpty || !RegExp(r'^[0-9]+$').hasMatch(code)) {
      throw ArgumentError('Enter a valid barcode');
    }

    Uri url = Uri.https(
      'world.openfoodfacts.org',
      '/api/v3/product/$code',
      {
        'fields': 'code,product_name,brands,serving_size,serving_quantity,'
            'serving_quantity_unit,ingredients_text,allergens_tags,nutriments',
      },
    );

    http.Response response = await http.get(
      url,
      headers: {
        'User-Agent':
            'MacroTime/1.0 (https://github.com/macrotimeteam/macrotime_app)',
      },
    ).timeout(const Duration(seconds: 15));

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

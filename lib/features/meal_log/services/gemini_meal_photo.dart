import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:macro_time/core/firebase/verified_photo_callable.dart';

class GeminiMealPhoto {
  Future<Map<String, dynamic>> analyze(
    Uint8List photo, {
    required String description,
    required String label,
    required String modifiers,
  }) =>
      VerifiedPhotoCallable.call(
          'analyzeMealLogPhoto',
          {
            'imageBase64': base64Encode(photo),
            'mimeType': 'image/jpeg',
            'recognizeProducts': true,
            'description': description,
            'label': label,
            'modifiers': modifiers,
          },
          timeout: const Duration(seconds: 18));
}

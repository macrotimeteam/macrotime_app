import 'dart:convert';

import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_app_check/firebase_app_check.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import 'package:macro_time/firebase_options.dart';

class GeminiMealPhoto {
  static Future<FirebaseApp>? _initialization;

  Future<Map<String, dynamic>> analyze(
    Uint8List photo, {
    required String description,
    required String label,
    required String modifiers,
  }) async {
    final initialization = _initialization ??= _prepare();
    late final FirebaseApp app;
    try {
      app = await initialization;
    } catch (_) {
      if (identical(_initialization, initialization)) _initialization = null;
      rethrow;
    }

    final result = await FirebaseFunctions.instanceFor(
            app: app, region: 'us-central1')
        .httpsCallable('analyzeMealLogPhoto',
            options: HttpsCallableOptions(timeout: const Duration(seconds: 18)))
        .call<Map<String, dynamic>>({
      'imageBase64': base64Encode(photo),
      'mimeType': 'image/jpeg',
      'description': description,
      'label': label,
      'modifiers': modifiers,
    });
    return result.data;
  }

  static Future<FirebaseApp> _prepare() async {
    final app = Firebase.apps.isEmpty
        ? await Firebase.initializeApp(
            options: DefaultFirebaseOptions.currentPlatform)
        : Firebase.app();
    await FirebaseAppCheck.instanceFor(app: app).activate(
      appleProvider:
          kDebugMode ? AppleProvider.debug : AppleProvider.deviceCheck,
    );
    return app;
  }
}

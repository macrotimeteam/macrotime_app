import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:macro_time/core/firebase/firebase_bootstrap.dart';
import 'package:macro_time/firebase_options.dart';

class VerifiedPhotoCallable {
  static Future<FirebaseApp>? _initialization;

  static Future<Map<String, dynamic>> call(
    String name,
    Map<String, Object> data, {
    required Duration timeout,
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
        .httpsCallable(name, options: HttpsCallableOptions(timeout: timeout))
        .call<Map<String, dynamic>>(data);
    return result.data;
  }

  static Future<FirebaseApp> _prepare() => initializeFirebase(
        options: DefaultFirebaseOptions.currentPlatform,
        initializeApp: (options) async => Firebase.apps.isEmpty
            ? Firebase.initializeApp(options: options)
            : Firebase.app(),
      );
}

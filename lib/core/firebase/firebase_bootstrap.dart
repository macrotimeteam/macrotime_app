import 'package:firebase_app_check/firebase_app_check.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';

/// Initializes the default Firebase app, then its mobile App Check providers.
///
/// Call after Flutter binding initialization and only after configuring the
/// intended backend. Options must be supplied deliberately; this helper never
/// selects the retained historical Firebase project. The placeholder shell does
/// not call it. Web App Check requires separate provider configuration.
///
/// Initialization and attestation failures propagate to the caller. The optional
/// callbacks support offline tests without invoking Firebase or native plugins.
Future<FirebaseApp> initializeFirebase({
  required FirebaseOptions options,
  Future<FirebaseApp> Function(FirebaseOptions options)? initializeApp,
  Future<void> Function(
    FirebaseApp app, {
    required AndroidProvider androidProvider,
    required AppleProvider appleProvider,
  })? activateAppCheck,
}) async {
  final app = await (initializeApp ?? _initializeApp)(options);
  await (activateAppCheck ?? _activateAppCheck)(
    app,
    androidProvider:
        kDebugMode ? AndroidProvider.debug : AndroidProvider.playIntegrity,
    appleProvider: kDebugMode ? AppleProvider.debug : AppleProvider.appAttest,
  );
  return app;
}

Future<FirebaseApp> _initializeApp(FirebaseOptions options) =>
    Firebase.initializeApp(options: options);

Future<void> _activateAppCheck(
  FirebaseApp app, {
  required AndroidProvider androidProvider,
  required AppleProvider appleProvider,
}) =>
    FirebaseAppCheck.instanceFor(app: app).activate(
      androidProvider: androidProvider,
      appleProvider: appleProvider,
    );

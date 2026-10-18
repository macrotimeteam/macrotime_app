import 'dart:async';

import 'package:firebase_app_check/firebase_app_check.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:macro_time/core/firebase/firebase_bootstrap.dart';

class _FakeFirebaseApp extends Fake implements FirebaseApp {}

const _options = FirebaseOptions(
  apiKey: 'not-a-real-key',
  appId: 'offline-test-app',
  messagingSenderId: 'offline-test-sender',
  projectId: 'demo-macrotime-foundation',
);

void main() {
  test('waits for explicit app initialization and App Check before returning',
      () async {
    final app = _FakeFirebaseApp();
    final initialization = Completer<FirebaseApp>();
    final activation = Completer<void>();
    final activationStarted = Completer<void>();
    var returned = false;

    final result = initializeFirebase(
      options: _options,
      initializeApp: (options) {
        expect(options, same(_options));
        return initialization.future;
      },
      activateAppCheck: (
        initializedApp, {
        required androidProvider,
        required appleProvider,
      }) {
        expect(initializedApp, same(app));
        expect(androidProvider, AndroidProvider.debug);
        expect(appleProvider, AppleProvider.debug);
        activationStarted.complete();
        return activation.future;
      },
    ).then((value) {
      returned = true;
      return value;
    });

    await Future<void>.delayed(Duration.zero);
    expect(activationStarted.isCompleted, isFalse);
    expect(returned, isFalse);

    initialization.complete(app);
    await activationStarted.future;
    expect(returned, isFalse);

    activation.complete();
    expect(await result, same(app));
    expect(returned, isTrue);
  });

  test('initialization failure propagates and never activates App Check',
      () async {
    final failure = StateError('offline initialization failure');
    var activated = false;

    await expectLater(
      initializeFirebase(
        options: _options,
        initializeApp: (_) async => throw failure,
        activateAppCheck: (
          _, {
          required androidProvider,
          required appleProvider,
        }) async {
          activated = true;
        },
      ),
      throwsA(same(failure)),
    );
    expect(activated, isFalse);
  });

  test('App Check failure propagates instead of returning a ready app',
      () async {
    final failure = StateError('offline App Check failure');

    await expectLater(
      initializeFirebase(
        options: _options,
        initializeApp: (_) async => _FakeFirebaseApp(),
        activateAppCheck: (
          _, {
          required androidProvider,
          required appleProvider,
        }) async =>
            throw failure,
      ),
      throwsA(same(failure)),
    );
  });
}

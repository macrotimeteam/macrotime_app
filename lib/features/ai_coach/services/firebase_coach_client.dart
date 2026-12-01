import 'dart:async';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:macro_time/core/firebase/firebase_bootstrap.dart';
import 'package:macro_time/firebase_options.dart';
import 'package:macro_time/features/ai_coach/models/coach_context.dart';
import 'package:macro_time/features/ai_coach/models/coach_message.dart';
import 'package:macro_time/features/ai_coach/services/coach_client.dart';

typedef CoachTransport = Stream<StreamResponse> Function(
    Map<String, Object?> data);

class FirebaseCoachClient implements CoachClient {
  FirebaseCoachClient(
      {Future<void> Function()? prepare, CoachTransport? transport})
      : _prepare = prepare ?? prepareFirebase,
        _transport = transport ?? _call;
  final Future<void> Function() _prepare;
  final CoachTransport _transport;
  static Future<FirebaseApp>? _initialization;

  static Future<void> initialize() async {
    try {
      _initialization ??= initializeFirebase(
          options: DefaultFirebaseOptions.currentPlatform,
          initializeApp: (options) async => Firebase.apps.isEmpty
              ? Firebase.initializeApp(options: options)
              : Firebase.app());
      await _initialization;
    } catch (_) {
      _initialization = null;
      throw const CoachFailure(
          'Coach could not connect. Check your connection and retry.',
          retryable: true);
    }
  }

  static Future<void> prepareFirebase() async {
    await initialize();
    final user = await FirebaseAuth.instance.authStateChanges().first;
    if (user == null) {
      throw const CoachFailure(
          'Sign in to MacroTime to use Coach. Sign-in is not available in this build yet.');
    }
  }

  static Stream<StreamResponse> _call(Map<String, Object?> data) =>
      FirebaseFunctions.instanceFor(region: 'us-central1')
          .httpsCallable('coachChat',
              options:
                  HttpsCallableOptions(timeout: const Duration(seconds: 45)))
          .stream<Object?, Object?>(data);

  @override
  Stream<CoachEvent> reply(
      String message, List<CoachMessage> history, CoachContext context) async* {
    try {
      await _prepare();
      final now = DateTime.now();
      final date =
          '${now.year.toString().padLeft(4, '0')}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
      // Optional summaries stay local until the backend accepts their contracts.
      var finished = false;
      await for (final response in _transport({
        'message': message,
        'history': coachHistory(history),
        'currentDate': date,
        'selectedDate': date
      })) {
        if (finished) break;
        if (response is Chunk<Object?, Object?>) {
          final event = parseCoachChunk(response.partialData);
          if (event != null) yield event;
        } else if (response is Result<Object?, Object?>) {
          yield CoachEvent(
              CoachEventKind.answer, parseCoachAnswer(response.result.data));
          finished = true;
          break;
        }
      }
      if (!finished) {
        throw const CoachFailure('The answer was interrupted. Please retry.');
      }
    } on CoachFailure {
      rethrow;
    } on FirebaseFunctionsException catch (error) {
      throw CoachFailure(switch (error.code) {
        'unauthenticated' => 'Sign in to MacroTime to use Coach.',
        'permission-denied' =>
          'Coach access could not be verified. Please retry later.',
        'deadline-exceeded' => 'Coach took too long. Please retry.',
        'unavailable' =>
          'Coach is unavailable. Check your connection and retry.',
        'resource-exhausted' => 'Coach is busy. Please try again later.',
        'cancelled' => 'The response was cancelled. You can retry.',
        'failed-precondition' =>
          'The AI service is unavailable. Please try again later.',
        _ => 'Coach could not answer. Please retry.',
      });
    } catch (_) {
      throw const CoachFailure(
          'Coach could not connect. Check your connection and retry.');
    }
  }
}

CoachEvent? parseCoachChunk(Object? value) {
  if (value is! Map) {
    throw const CoachFailure(
        'Coach returned an unreadable response. Please retry.');
  }
  final type = value['type'];
  if (type == 'complete') return null;
  final text = value['text'];
  if (text is! String || text.length > 16000) {
    throw const CoachFailure(
        'Coach returned an unreadable response. Please retry.');
  }
  if (type == 'text_delta') return CoachEvent(CoachEventKind.delta, text);
  if (type == 'status' || type == 'thought_summary') {
    const allowed = {
      'Thinking…',
      'Preparing a quick answer…',
      'Considering portion sizes…',
      'Considering meal options…',
      'Considering your nutrition question…',
      'Preparing your answer…'
    };
    return allowed.contains(text)
        ? CoachEvent(CoachEventKind.status, text)
        : null;
  }
  throw const CoachFailure(
      'Coach returned an unreadable response. Please retry.');
}

String parseCoachAnswer(Object? value) {
  final text = value is Map ? value['message'] ?? value['reply'] : null;
  if (text is! String || text.trim().isEmpty || text.length > 64000) {
    throw const CoachFailure(
        'Coach returned an unreadable response. Please retry.');
  }
  return text;
}

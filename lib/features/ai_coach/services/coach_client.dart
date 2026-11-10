import 'package:macro_time/features/ai_coach/models/coach_context.dart';
import 'package:macro_time/features/ai_coach/models/coach_message.dart';

enum CoachEventKind { status, delta, answer }

class CoachEvent {
  const CoachEvent(this.kind, this.text);
  final CoachEventKind kind;
  final String text;
}

class CoachFailure implements Exception {
  const CoachFailure(this.message, {this.retryable = false});
  final String message;

  /// Used by structured planning recovery; ordinary chat remains manual retry.
  final bool retryable;
}

abstract interface class CoachClient {
  Stream<CoachEvent> reply(
      String message, List<CoachMessage> history, CoachContext context);
}

List<Map<String, String>> coachHistory(List<CoachMessage> messages) {
  var budget = 16000;
  final turns = <Map<String, String>>[];
  for (final message in messages.reversed.take(20)) {
    if (message.state != CoachMessageState.complete) continue;
    final length = message.text.length.clamp(0, budget.clamp(0, 4000));
    if (length == 0) break;
    turns.insert(0,
        {'role': message.role.name, 'text': message.text.substring(0, length)});
    budget -= length;
  }
  while (turns.isNotEmpty && turns.first['role'] != 'user') {
    turns.removeAt(0);
  }
  return turns;
}

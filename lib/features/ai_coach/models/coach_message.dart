enum CoachRole { user, assistant }

enum CoachMessageState { pending, complete, failed }

class CoachMessage {
  const CoachMessage(
      {required this.id,
      required this.role,
      required this.text,
      this.state = CoachMessageState.complete});
  final int id;
  final CoachRole role;
  final String text;
  final CoachMessageState state;
}

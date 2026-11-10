/// Ephemeral same-day event range; never a calendar entry or saved app data.
class MealScheduleEvent {
  const MealScheduleEvent(
      {required this.type,
      required this.startTime,
      required this.endTime,
      required this.availableAfterTime});
  final String type, startTime, endTime, availableAfterTime;
  Map<String, String> toJson() => {
        'type': type,
        'startTime': startTime,
        'endTime': endTime,
        'availableAfterTime': availableAfterTime
      };
}

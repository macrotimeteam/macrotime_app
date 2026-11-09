/// Clear planning requests only. Nutrition questions stay on ordinary chat.
bool isMealPlanningRequest(String input) {
  final text = input.toLowerCase().replaceAll(RegExp(r"[^a-z0-9\s]"), ' ');
  if (RegExp(
          r'\b(?:do not|don t|dont|never|stop)\s+(?:make|create|build|give|plan|suggest|generate)\b')
      .hasMatch(text)) {
    return false;
  }
  if (RegExp(r'\b(?:what|how|why|is|are|does)\b')
      .hasMatch(text.trim().split(RegExp(r'\s+')).first)) {
    return false;
  }
  final slots = ['breakfast', 'lunch', 'dinner', 'snack']
      .where((slot) => RegExp('\\b$slot\\b').hasMatch(text))
      .length;
  return RegExp(r'\b(?:make|create|build|give|plan|suggest|generate)\b')
          .hasMatch(text) &&
      (RegExp(r'\bmeal\s+plans?\b|\bplan\s+(?:my\s+)?meals\b|\bday\s+of\s+meals\b')
              .hasMatch(text) ||
          RegExp(r'\b(?:two|three|four|five|six|[2-9]|1[0-2])\s+meals\b')
              .hasMatch(text) ||
          slots >= 2);
}

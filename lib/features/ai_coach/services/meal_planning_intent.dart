/// Clear planning requests only. Nutrition questions stay on ordinary chat.
bool isKitchenOnlyMealRequest(String input) {
  final text = input.toLowerCase().replaceAll('-', ' ').trim();
  if (RegExp(r'^(?:what|how|why|is|are|does|do|should|would)\b')
      .hasMatch(text)) {
    return false;
  }
  return RegExp(
          r'\bkitchen only\b|\bonly (?:use |using |from )?(?:my |the )?kitchen\b|\buse (?:my |the )?kitchen ingredients only\b')
      .hasMatch(text);
}

/// Explicit consent removes the unavailable Kitchen restriction from generation
/// context; the user's original request and consent remain unchanged in chat.
String freelyPlanRequest(String input) {
  final remaining = input
      .replaceAll(
          RegExp(
              r'\b(?:use (?:my |the )?)?kitchen[ -]only\b|\bonly (?:use |using |from )?(?:my |the )?kitchen\b|\buse (?:my |the )?kitchen ingredients only\b',
              caseSensitive: false),
          '')
      .trim();
  final hasMealRequest = isMealPlanningRequest(remaining) ||
      RegExp(r'\b(?:breakfast|lunch|dinner|snack|meals?)\b',
              caseSensitive: false)
          .hasMatch(remaining);
  return '${hasMealRequest ? remaining : 'Plan my meals today'}. Plan freely.';
}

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
      (RegExp(r'\bmeal\s+plans?\b|\bplan\s+(?:my\s+)?meals\b|\bday\s+of\s+meals\b|\bmeals\s+for\s+(?:the\s+)?(?:entire|whole|full)\s+day\b')
              .hasMatch(text) ||
          RegExp(r'\b(?:two|three|four|five|six|[2-9]|1[0-2])\s+meals\b')
              .hasMatch(text) ||
          slots >= 2);
}

/// Immediate choice for an unambiguous new draft. Other requests still go
/// through Coach's semantic interpretation, including edits to active meals.
bool isClearNewPlanRequest(String input, {required bool hasCurrentPlan}) {
  final text =
      input.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), ' ').trim();
  if (RegExp(
          r'\b(?:i|we)(?: ve)? (?:(?:just|actually|already|only) )*(?:ate|eaten|had|ordered|got|grabbed)\b')
      .hasMatch(text)) {
    return false;
  }
  if (RegExp(
          r'\b(?:(?:(?:i|we) (?:really |now )?(?:like|love|hate|dislike|prefer|have|own|use)|(?:i|we) (?:don t|dont|do not|no longer) (?:like|have|own|use)|my favorite|remember that|add to my|put on my))\b')
      .hasMatch(text)) return false;
  if (isMealPlanningRequest(input)) return true;
  if (RegExp(r'\b(?:do not|don t|dont|never|stop)\s+(?:plan|make|create|generate)\b')
          .hasMatch(text) ||
      RegExp(r'^(?:what|how|why|is|are|does|should|would)\b').hasMatch(text)) {
    return false;
  }
  if (RegExp(r'\b(?:plan|make|create|build|give|suggest|generate)\b')
          .hasMatch(text) &&
      RegExp(r'\b(?:meals|meal plans?)\b').hasMatch(text)) {
    return true;
  }
  if (RegExp(
          r'\b(?:make|create|build|generate|start)\b.{0,40}\b(?:a\s+)?(?:new|another)\s+(?:meal\s+)?plan\b')
      .hasMatch(text)) {
    return true;
  }
  if (RegExp(
          r'\b(?:need|want)\b.{0,40}\bmeals?\b.{0,40}\b(?:for|on|today|tomorrow)\b')
      .hasMatch(text)) {
    return true;
  }
  return !hasCurrentPlan &&
      RegExp(r'^(?:please\s+)?plan\s+(?:my\s+)?(?:breakfast|lunch|dinner|snack|today|tomorrow)\b')
          .hasMatch(text);
}

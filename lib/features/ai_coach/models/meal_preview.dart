import 'dart:convert';
import 'package:macro_time/features/ai_coach/models/meal_nutrition.dart';
import 'package:macro_time/features/ai_coach/models/plan_validation.dart';
import 'package:macro_time/features/ai_coach/models/meal_planning_goals.dart';

class PreviewIngredient {
  PreviewIngredient.fromJson(Object? raw) {
    final map = planObject(raw);
    name = planText(map['name'], 120);
    displayName =
        map['displayName'] == null ? null : planText(map['displayName'], 64);
    amount = planNumber(map['amount']);
    if (amount == 0) {
      throw const FormatException('Ingredient amount must be positive');
    }
    unit = planText(map['unit'], 30);
    preparation =
        map['preparation'] == null ? null : planText(map['preparation'], 120);
    final reference = map['fdcId'];
    if (reference != null &&
        (reference is! int || reference <= 0 || unit != 'g')) {
      throw const FormatException('Invalid database food reference');
    }
    fdcId = reference as int?;
  }
  late final String name, unit;
  late final double amount;
  late final String? preparation, displayName;
  late final int? fdcId;
  Map<String, Object?> toJson() => {
        'name': name,
        if (displayName != null) 'displayName': displayName,
        'amount': amount,
        'unit': unit,
        if (preparation != null) 'preparation': preparation,
        if (fdcId != null) 'fdcId': fdcId,
      };
}

class MealPreview {
  MealPreview._retimed(MealPreview previous, String updatedTime)
      : id = previous.id {
    name = previous.name;
    slot = previous.slot;
    date = previous.date;
    time = updatedTime;
    serving = previous.serving;
    ingredients = previous.ingredients;
    instructions = previous.instructions;
    nutrition = previous.nutrition;
    source = previous.source;
    loggedEntryId = previous.loggedEntryId;
  }
  MealPreview.fromJson(Object? raw, {required this.id}) {
    final map = planObject(raw);
    name = planText(map['name'], 160);
    slot = planText(map['slot'], 20);
    if (!['breakfast', 'lunch', 'dinner', 'snack'].contains(slot)) {
      throw const FormatException('Invalid meal slot');
    }
    date = planDate(map['date']);
    time = map['time'] == null ? null : planText(map['time'], 5);
    if (time != null &&
        !RegExp(r'^(?:[01]\d|2[0-3]):[0-5]\d$').hasMatch(time!)) {
      throw const FormatException('Expected HH:mm');
    }
    serving = planText(map['serving'], 120);
    if (map['source'] case final rawSource?) {
      final info = planObject(rawSource);
      final url = Uri.tryParse(planText(info['url'], 400));
      if (url == null ||
          url.scheme != 'https' ||
          url.host.isEmpty ||
          map['ingredients'] is! List ||
          (map['ingredients'] as List).isNotEmpty ||
          map['instructions'] is! List ||
          (map['instructions'] as List).isNotEmpty) {
        throw const FormatException('Invalid logged food source');
      }
      final estimated = info['estimated'];
      if (estimated != null && estimated is! bool) {
        throw const FormatException('Invalid restaurant estimate');
      }
      source = (
        name: planText(info['name'], 120),
        url: url,
        brand: info['brand'] == null ? null : planText(info['brand'], 100),
        estimated: estimated == true
      );
      loggedEntryId = planText(map['loggedEntryId'], 200);
      ingredients = const [];
      instructions = const [];
    } else {
      source = null;
      loggedEntryId = null;
      ingredients = List.unmodifiable(
          planList(map['ingredients'], 32).map(PreviewIngredient.fromJson));
      instructions = List.unmodifiable(planList(map['instructions'], 20)
          .map((step) => planText(step, 1000)));
    }
    nutrition = MealNutrition.fromJson(map['nutrition']);
  }
  final String id;
  late final String name, slot, serving;
  late final String? time;
  late final DateTime? date;
  late final List<PreviewIngredient> ingredients;
  late final List<String> instructions;
  late final MealNutrition nutrition;
  late final ({String name, Uri url, String? brand, bool estimated})? source;
  late final String? loggedEntryId;

  String? get brand {
    final origin = source;
    if (origin == null) return null;
    if (origin.brand case final label?) return label;
    if (origin.estimated) return null;
    final host = origin.url.host.replaceFirst(RegExp(r'^www\.'), '');
    final domain = host.split('.').first.replaceAll(RegExp(r'[^a-z0-9]'), '');
    if (domain.length < 3) return null;
    final tokens = RegExp(r'[a-z0-9]+', caseSensitive: false).allMatches(name);
    var prefix = '';
    for (final token in tokens) {
      prefix += token[0]!.toLowerCase();
      if (!domain.startsWith(prefix)) return null;
      if (prefix == domain && token.end < name.length) {
        return name.substring(0, token.end);
      }
    }
    return null;
  }

  String itemName(String? brand) {
    if (brand == null) return name;
    final parts = RegExp(r'[a-z0-9]+', caseSensitive: false)
        .allMatches(brand)
        .map((match) => match[0])
        .join(r'[^a-z0-9]*');
    if (parts.isEmpty) return name;
    final prefix =
        RegExp('^$parts(?=[^a-z0-9])', caseSensitive: false).firstMatch(name);
    if (prefix == null) return name;
    final item = name
        .substring(prefix.end)
        .replaceFirst(RegExp(r'^[^a-z0-9]+', caseSensitive: false), '');
    return item.isEmpty ? name : item;
  }

  bool sharesMealTime(MealPreview other) =>
      date == other.date && slot == other.slot && time == other.time;

  Map<String, Object?> toJson() => {
        'name': name,
        if (source case final origin?)
          'source': {
            'name': origin.name,
            'url': origin.url.toString(),
            if (origin.estimated) 'estimated': true,
            if (origin.brand case final brand?) 'brand': brand,
          },
        if (loggedEntryId != null) 'loggedEntryId': loggedEntryId,
        'slot': slot,
        'date': date == null ? null : calendarDate(date!),
        'time': time,
        'serving': serving,
        'ingredients': ingredients.map((item) => item.toJson()).toList(),
        'instructions': instructions,
        'nutrition': nutrition.values,
      };
}

/// Ephemeral reviewed proposal; never a saved meal or a database record.
class MealPlanPreview {
  MealPlanPreview._(this.id, List<MealPreview> items,
      {required this.goals, required this.temporaryGoals})
      : meals = List.unmodifiable(items);
  MealPlanPreview.fromJson(Object? raw,
      {required this.id,
      this.goals = MealPlanningGoals.temporaryDefaults,
      this.temporaryGoals = true}) {
    if (utf8.encode(jsonEncode(raw)).length > 128000) {
      throw const FormatException('Response too large');
    }
    final map = planObject(raw);
    if (map['schemaVersion'] != 1) {
      throw const FormatException('Unsupported plan version');
    }
    final items = planList(map['meals'], 12);
    meals = List.unmodifiable([
      for (var i = 0; i < items.length; i++)
        MealPreview.fromJson(items[i], id: '$id-$i'),
    ]);
  }

  /// Tool responses preserve stable meal IDs and reuse unaffected immutable
  /// objects. Version changes are atomic after the entire result validates.
  factory MealPlanPreview.fromToolResult(Object? raw,
      {required String id,
      required MealPlanningGoals goals,
      required bool temporaryGoals,
      MealPlanPreview? previous}) {
    final root = planObject(raw);
    MealPlanPreview.fromJson(raw,
        id: id, goals: goals, temporaryGoals: temporaryGoals);
    final ids = <String>{};
    final meals = <MealPreview>[];
    for (final entry in planList(root['meals'], 12)) {
      final map = planObject(entry),
          mealId = planText(planObject(entry)['id'], 200);
      if (!RegExp(r'^[a-zA-Z0-9_-]+$').hasMatch(mealId) || !ids.add(mealId)) {
        throw const FormatException('Unknown or duplicate meal identity');
      }
      final meal = MealPreview.fromJson(map, id: mealId);
      final old = previous?.meals.where((m) => m.id == mealId).firstOrNull;
      if (old != null &&
          jsonEncode(old.toJson()) == jsonEncode(meal.toJson())) {
        meals.add(old);
      } else if (old != null &&
          meal.time != null &&
          jsonEncode({...old.toJson(), 'time': meal.time}) ==
              jsonEncode(meal.toJson())) {
        meals.add(MealPreview._retimed(old, meal.time!));
      } else {
        meals.add(meal);
      }
    }
    return MealPlanPreview._(id, meals,
        goals: goals, temporaryGoals: temporaryGoals);
  }
  final String id;
  final MealPlanningGoals goals;
  final bool temporaryGoals;

  /// Always derived from validated meals. Provider-supplied totals are ignored.
  Map<String, double> get totals => totalsFor(meals);

  static Map<String, double> totalsFor(Iterable<MealPreview> meals) =>
      Map.unmodifiable({
        for (final key in MealNutrition.macros)
          key: meals.fold<double>(
              0, (sum, meal) => sum + meal.nutrition.values[key]!),
      });
  late final List<MealPreview> meals;
  Map<String, Object?> toJson({bool includeMealIds = false}) => {
        'schemaVersion': 1,
        'meals': meals
            .map((meal) => {
                  if (includeMealIds) 'id': meal.id,
                  ...meal.toJson(),
                })
            .toList(),
      };

  /// Validate the entire replacement batch before constructing a new version.
  /// Unchanged meals are the same immutable objects, including all their IDs.
  MealPlanPreview applyReplacements(
    Object? raw, {
    required String newId,
    required Set<String> targetIds,
  }) {
    int bytes;
    try {
      bytes = utf8.encode(jsonEncode(raw)).length;
    } on JsonUnsupportedObjectError {
      throw const FormatException('Adjustment must contain finite JSON values');
    }
    if (newId == id || bytes > 128000) {
      throw const FormatException('Invalid adjustment version or size');
    }
    final root = planObject(raw);
    if (root.containsKey('timeUpdates') ||
        root['schemaVersion'] != 1 ||
        targetIds.isEmpty ||
        !targetIds.every((id) => meals.any((meal) => meal.id == id))) {
      throw const FormatException('Invalid adjustment targets');
    }
    final replacements = <String, MealPreview>{};
    for (final item in planList(root['replacements'], meals.length)) {
      final entry = planObject(item);
      final oldId = planText(entry['mealId'], 200);
      if (!targetIds.contains(oldId) || replacements.containsKey(oldId)) {
        throw const FormatException('Unknown or duplicate replacement ID');
      }
      final index = meals.indexWhere((meal) => meal.id == oldId);
      final previous = meals[index];
      final replacement =
          MealPreview.fromJson(entry['meal'], id: '$newId-$index');
      if (replacement.slot != previous.slot ||
          replacement.date != previous.date ||
          replacement.time != previous.time) {
        throw const FormatException('Replacement changed meal schedule');
      }
      replacements[oldId] = replacement;
    }
    if (replacements.length != targetIds.length) {
      throw const FormatException('Incomplete adjustment');
    }
    final updated = MealPlanPreview._(
        newId, meals.map((meal) => replacements[meal.id] ?? meal).toList(),
        goals: goals, temporaryGoals: temporaryGoals);
    // The combined result must still satisfy the original plan size/schema limits.
    MealPlanPreview.fromJson(updated.toJson(), id: newId);
    return updated;
  }

  /// A schedule patch cannot supply any recipe fields. Retimed meals reuse
  /// ingredient/instruction/nutrition objects and identity; history is immutable.
  MealPlanPreview applyTimeUpdates(Object? raw,
      {required String newId, required Set<String> targetIds}) {
    final root = planObject(raw);
    if (newId == id ||
        root['schemaVersion'] != 1 ||
        root.keys
            .any((key) => !['schemaVersion', 'timeUpdates'].contains(key)) ||
        utf8.encode(jsonEncode(raw)).length > 128000 ||
        targetIds.isEmpty ||
        !targetIds.every((id) => meals.any((meal) => meal.id == id))) {
      throw const FormatException('Invalid time patch');
    }
    final times = <String, String>{};
    for (final rawEntry in planList(root['timeUpdates'], meals.length)) {
      final entry = planObject(rawEntry);
      if (entry.keys.length != 2 ||
          entry.keys.any((key) => !['mealId', 'time'].contains(key))) {
        throw const FormatException('Time patches cannot change recipes');
      }
      final id = planText(entry['mealId'], 200),
          time = planText(entry['time'], 5);
      if (!targetIds.contains(id) ||
          times.containsKey(id) ||
          !RegExp(r'^(?:[01]\d|2[0-3]):[0-5]\d$').hasMatch(time)) {
        throw const FormatException('Invalid time update');
      }
      times[id] = time;
    }
    if (times.length != targetIds.length) {
      throw const FormatException('Incomplete time update');
    }
    final updated = MealPlanPreview._(
        newId,
        meals
            .map((meal) => times.containsKey(meal.id)
                ? MealPreview._retimed(meal, times[meal.id]!)
                : meal)
            .toList(),
        goals: goals,
        temporaryGoals: temporaryGoals);
    MealPlanPreview.fromJson(updated.toJson(), id: newId);
    return updated;
  }
}

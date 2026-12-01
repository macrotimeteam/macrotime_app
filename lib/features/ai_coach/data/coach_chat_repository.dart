import 'dart:convert';

import 'package:macro_time/features/ai_coach/data/coach_chat_storage_native.dart'
    if (dart.library.js_interop) 'package:macro_time/features/ai_coach/data/coach_chat_storage_web.dart';
import 'package:macro_time/features/ai_coach/models/coach_message.dart';
import 'package:macro_time/features/ai_coach/models/meal_planning_goals.dart';
import 'package:macro_time/features/ai_coach/models/meal_preview.dart';
import 'package:macro_time/features/ai_coach/models/plan_validation.dart';
import 'package:macro_time/features/meal_log/repositories/meal_log_storage.dart';

class CoachChat {
  const CoachChat({
    required this.id,
    required this.updatedAt,
    required this.messages,
    this.recentPlans = const [],
    this.savedPlanId,
    this.pendingJobId,
    this.planningChoice,
    this.planningPrompt,
  });

  final String id;
  final DateTime updatedAt;
  final List<CoachMessage> messages;
  final List<MealPlanPreview> recentPlans;
  final String? savedPlanId, pendingJobId, planningChoice, planningPrompt;

  String get title {
    final text = messages
        .where((message) => message.role == CoachRole.user)
        .firstOrNull
        ?.text
        .trim()
        .replaceAll(RegExp(r'\s+'), ' ');
    return text == null || text.isEmpty ? 'Meal planning chat' : text;
  }

  factory CoachChat.fromJson(Object? raw) {
    final json = planObject(raw);
    return CoachChat(
      id: json['id'] as String,
      updatedAt: DateTime.parse(json['updatedAt'] as String),
      messages: List.unmodifiable((json['messages'] as List).map(_readMessage)),
      recentPlans:
          List.unmodifiable((json['recentPlans'] as List).map(_readPlan)),
      savedPlanId: json['savedPlanId'] as String?,
      pendingJobId: json['pendingJobId'] as String?,
      planningChoice: json['planningChoice'] as String?,
      planningPrompt: json['planningPrompt'] as String?,
    );
  }

  Map<String, Object?> toJson() => {
        'id': id,
        'updatedAt': updatedAt.toUtc().toIso8601String(),
        'messages': messages.map(_writeMessage).toList(),
        'recentPlans': recentPlans.map(_writePlan).toList(),
        'savedPlanId': savedPlanId,
        'pendingJobId': pendingJobId,
        'planningChoice': planningChoice,
        'planningPrompt': planningPrompt,
      };
}

typedef CoachChatHistory = ({
  String? activeId,
  String? handledJobId,
  List<CoachChat> chats,
});

class CoachChatRepository {
  CoachChatRepository({Future<MealLogStorage> Function()? open})
      : _open = open ?? openCoachChatStorage;

  final Future<MealLogStorage> Function() _open;
  MealLogStorage? _storage;

  Future<CoachChatHistory> load() async {
    final storage = _storage ??= await _open();
    final raw = await storage.read();
    if (raw == null)
      return (activeId: null, handledJobId: null, chats: const <CoachChat>[]);
    final json = planObject(jsonDecode(raw));
    if (json['version'] != 1)
      throw const FormatException('Unknown chat history version');
    return (
      activeId: json['activeId'] as String?,
      handledJobId: json['handledJobId'] as String?,
      chats: (json['chats'] as List).map(CoachChat.fromJson).toList(),
    );
  }

  Future<void> save(CoachChatHistory history) async {
    final storage = _storage ??= await _open();
    await storage.write(jsonEncode({
      'version': 1,
      'activeId': history.activeId,
      'handledJobId': history.handledJobId,
      'chats': history.chats.map((chat) => chat.toJson()).toList(),
    }));
  }
}

Map<String, Object?> _writePlan(MealPlanPreview plan) => {
      'id': plan.id,
      'goals': plan.goals.toJson(),
      'temporaryGoals': plan.temporaryGoals,
      'plan': plan.toJson(includeMealIds: true),
    };

MealPlanPreview _readPlan(Object? raw) {
  final json = planObject(raw);
  return MealPlanPreview.fromToolResult(
    json['plan'],
    id: json['id'] as String,
    goals: MealPlanningGoals.fromJson(json['goals']),
    temporaryGoals: json['temporaryGoals'] as bool,
  );
}

Map<String, Object?> _writeMessage(CoachMessage message) => {
      'id': message.id,
      'role': message.role.name,
      'text': message.text,
      'state': message.state.name,
      if (message.plan case final plan?) 'plan': _writePlan(plan),
      if (message.loggedMeals.isNotEmpty)
        'loggedMeals': [
          for (final meal in message.loggedMeals)
            {'id': meal.id, ...meal.toJson()},
        ],
    };

CoachMessage _readMessage(Object? raw) {
  final json = planObject(raw);
  return CoachMessage(
    id: json['id'] as int,
    role: CoachRole.values.byName(json['role'] as String),
    text: json['text'] as String,
    state: CoachMessageState.values.byName(json['state'] as String),
    plan: json['plan'] == null ? null : _readPlan(json['plan']),
    loggedMeals: [
      for (final raw in (json['loggedMeals'] as List? ?? const []))
        MealPreview.fromJson(raw, id: planObject(raw)['id'] as String),
    ],
  );
}

import 'dart:async';
import 'package:macro_time/features/ai_coach/services/coach_meal_log.dart';
import 'package:macro_time/features/meal_log/models/meal_entry.dart';
import 'package:flutter/foundation.dart';
import 'package:macro_time/features/ai_coach/models/coach_context.dart';
import 'package:macro_time/features/ai_coach/models/coach_progress_kind.dart';
import 'package:macro_time/features/ai_coach/models/coach_message.dart';
import 'package:macro_time/features/ai_coach/models/meal_preview.dart';
import 'package:macro_time/features/ai_coach/models/pending_meal_plan_adjustment.dart';
import 'package:macro_time/features/ai_coach/models/meal_plan_adjustment_kind.dart';
import 'package:macro_time/features/ai_coach/services/meal_schedule_intent.dart';
import 'package:macro_time/features/ai_coach/services/coach_client.dart';
import 'package:macro_time/features/ai_coach/services/meal_plan_service.dart';
import 'package:macro_time/features/ai_coach/services/meal_planning_intent.dart';
import 'package:macro_time/features/ai_coach/services/meal_adjustment_intent.dart';
import 'package:macro_time/features/ai_coach/services/meal_plan_failures.dart';
import 'package:macro_time/features/ai_coach/services/coach_turn_service.dart';
import 'package:macro_time/features/ai_coach/models/meal_planning_goals.dart';
import 'dart:convert';
import 'package:macro_time/features/ai_coach/models/plan_validation.dart';

enum PlanningChoiceKind { mode, emptyKitchen }

enum PlanningMode { kitchen, free }

class PlanningChoice {
  const PlanningChoice(this.kind, this.messageId, this.requestId);
  final PlanningChoiceKind kind;
  final int messageId;
  final String requestId;
}

class CoachController extends ChangeNotifier {
  CoachController(this.client,
      {this.contextProvider,
      this.turnService,
      this.mealLog,
      this.mealPlanService,
      this.mealPlanAdjustmentService,
      this.planningContextProvider = const DefaultMealPlanningContextProvider(),
      // Covers the backend's 35s provider deadline, then up to two recoveries.
      // 3 * 40s + 0.9s + 1.8s backoff fits inside the 125s logical deadline.
      this.planAttemptTimeout = const Duration(seconds: 40),
      this.planTimeout = const Duration(seconds: 125),
      this.timeout = const Duration(seconds: 45)});
  final CoachClient client;

  /// Production uses model-selected tools for every message. The older
  /// injected chat/planning services remain compatible with existing clients.
  final CoachTurnService? turnService;
  final CoachMealLog? mealLog;
  Map<String, MealEntry>? _mealLogExpected;
  Map<String, Object?>? _toolRequest;
  MealPlanPreview? _toolBase;
  final _recentPlans = <MealPlanPreview>[];
  List<String> _focusMealIds = [];
  bool _toolTurn = false;
  PlanningChoice? planningChoice;
  CoachProgressKind progressKind = CoachProgressKind.conversation;

  // This only chooses waiting copy. The model decides and executes every action.
  CoachProgressKind _activityHint(String text) {
    if (RegExp(r'^(?:what|why|how|when|where|is|are|does|do)\b',
            caseSensitive: false)
        .hasMatch(text)) {
      return CoachProgressKind.conversation;
    }
    if (_currentPlan == null &&
        RegExp(r'\b(?:plan|create|generate|build|make)\b.*\b(?:meals?|plans?)\b|^plan (?:today|tomorrow)\b',
                caseSensitive: false)
            .hasMatch(text)) {
      return CoachProgressKind.generation;
    }
    if (_currentPlan != null) {
      if (RegExp(
              r'\b(?:move|reschedule|schedule|time|earlier|later|lunch break)\b',
              caseSensitive: false)
          .hasMatch(text)) {
        return CoachProgressKind.schedule;
      }
      if (RegExp(
              r'\b(?:change|adjust|replace|swap|less|fewer|more|vegetarian|portion|carbs|protein)\b',
              caseSensitive: false)
          .hasMatch(text)) {
        return CoachProgressKind.adjustment;
      }
    }
    return CoachProgressKind.conversation;
  }

  String _planConfirmation(CoachTurnResult result, bool hadPlan) {
    final message = result.message.trim();
    // A validated plan is represented by its cards. Reject prose, lists and
    // macro/meal recaps even when an older callable or model returns them.
    final recap = RegExp(
        r'\b(?:breakfast|lunch|dinner|snack)\s*[:\-]|\b(?:calories|macros|daily total|planned total)\s*:',
        caseSensitive: false);
    final mealSlots =
        RegExp(r'\b(?:breakfast|lunch|dinner|snack)\b', caseSensitive: false)
            .allMatches(message)
            .length;
    if (message.length <= 140 &&
        !message.contains('\n') &&
        mealSlots < 2 &&
        !recap.hasMatch(message) &&
        !RegExp(r'^\s*(?:[-*]|\d+[.)])\s').hasMatch(message)) {
      return message;
    }
    return hadPlan ? 'Updated your meal plan.' : 'Your meal plan is ready.';
  }

  void focusMeal(String id) {
    if (!busy && (_currentPlan?.meals.any((m) => m.id == id) ?? false)) {
      _focusMealIds = [id];
    }
  }

  final MealPlanService? mealPlanService;
  final MealPlanningContextProvider planningContextProvider;
  FutureOr<MealPlanningContext>? _planningContext;
  int? _currentPlanMessageId;
  int? get currentPlanMessageId => _currentPlanMessageId;
  final MealPlanAdjustmentService? mealPlanAdjustmentService;
  MealPlanPreview? _currentPlan;
  MealPlanPreview? get currentPlan => _currentPlan;
  bool get activePlanEditing => _currentPlan != null;
  // Snapshot for the entire logical request, including automatic/manual retry.
  MealPlanPreview? _adjustmentBase;
  PendingMealPlanAdjustment? _pendingAdjustment;
  PendingMealPlanAdjustment? get pendingAdjustment => _pendingAdjustment;
  String? _adjustmentMessage, _adjustmentClarification;
  MealPlanAdjustmentKind _adjustmentKind = MealPlanAdjustmentKind.recipe;
  bool get scheduling =>
      adjusting && _adjustmentKind == MealPlanAdjustmentKind.schedule;
  bool get adjusting => planning && _adjustmentBase != null;
  String? _localReply;
  String? _pendingFreePlanRequest;
  DateTime? _planDate;
  String? _planId;
  bool _planning = false;
  bool get planning => busy && _planning;
  int get planningRecovery => _planningRecovery;
  int _planningRecovery = 0;
  final Duration planAttemptTimeout, planTimeout;
  Timer? _attemptTimer, _retryTimer;
  Completer<MealPlanPreview>? _attemptResult;
  Completer<void>? _retryReady;
  MealPlanCancellation? _attemptCancellation;
  static const _planFailure =
      "Coach couldn't finish this meal plan. Please retry.";
  static const _retryDelays = [
    Duration(milliseconds: 900),
    Duration(milliseconds: 1800)
  ];
  final CoachContextProvider? contextProvider;
  final Duration timeout;
  final _messages = <CoachMessage>[];
  // Dismissed exchanges stay visible, but are not successful chat context.
  final _dismissedTurnIds = <int>{};
  List<CoachMessage> get messages => List.unmodifiable(_messages);
  bool busy = false;
  String status = 'Thinking…';
  String? error;
  CoachFailureReason? errorReason;
  var _id = 0;
  var _request = 0;
  var _disposed = false;
  StreamSubscription<CoachEvent>? _subscription;
  Timer? _timer;
  String? _lastPrompt;
  List<CoachMessage> _history = [];

  bool send(String input) {
    final text = input.trim();
    if (turnService != null) return _sendToolTurn(text);
    final discard = RegExp(r'^(?:discard|cancel)(?: this| the| my)? plan[.!]?$',
            caseSensitive: false)
        .hasMatch(text);
    if (_disposed ||
        busy ||
        text.isEmpty ||
        text.length > 4000 ||
        (error != null && !discard)) {
      return false;
    }
    _adjustmentBase = null;
    _adjustmentMessage = null;
    _adjustmentClarification = null;
    _localReply = null;
    _planningContext = null;
    _adjustmentKind = MealPlanAdjustmentKind.recipe;
    final kitchenOnly = isKitchenOnlyMealRequest(text);
    final choosesFree = _pendingFreePlanRequest != null &&
        RegExp(r'^(?:yes[, ]+)?plan freely[.!]?$', caseSensitive: false)
            .hasMatch(text);
    final restart = activePlanEditing &&
        RegExp(r'^start over[.!]?$', caseSensitive: false).hasMatch(text);
    final planningText = choosesFree
        ? _pendingFreePlanRequest!
        : restart
            ? 'Plan my meals today'
            : text;
    final recipeEdit = isMealPlanAdjustment(text, _currentPlan);
    final newPlan = choosesFree ||
        restart ||
        (isMealPlanningRequest(planningText) && !recipeEdit);
    final scheduleEdit = !newPlan &&
        (isMealPlanScheduleAdjustment(text, _currentPlan) ||
            (activePlanEditing &&
                !recipeEdit &&
                RegExp(r'\b(?:workout|gym|class|meeting|work|shift|meal time|before|after|earlier|later)\b',
                        caseSensitive: false)
                    .hasMatch(text)));
    final editing = !newPlan && (scheduleEdit || recipeEdit);
    final pending = _pendingAdjustment;
    if (discard && activePlanEditing) {
      _messages.removeWhere((message) =>
          message.id == _currentPlanMessageId && message.plan != null);
      _currentPlan = null;
      _currentPlanMessageId = null;
      _pendingAdjustment = null;
      _pendingFreePlanRequest = null;
      _localReply =
          'Plan discarded. You can ask Coach a question or request a new plan.';
    } else if (kitchenOnly) {
      _pendingAdjustment = null;
      _pendingFreePlanRequest = freelyPlanRequest(text);
      _localReply =
          'Your Kitchen is empty. Would you like to Plan Freely? Reply "Plan Freely" to continue.';
    } else if (pending != null && abandonsMealAdjustment(text)) {
      _pendingAdjustment = null;
      _localReply = 'Okay, your meal plan is unchanged.';
    } else if (newPlan || (!editing && isMealAdjustmentQuestion(text))) {
      _pendingAdjustment = null;
    } else if (pending != null &&
        identical(pending.basePlan, _currentPlan) &&
        (!editing ||
            pending.kind ==
                (scheduleEdit
                    ? MealPlanAdjustmentKind.schedule
                    : MealPlanAdjustmentKind.recipe))) {
      _adjustmentBase = pending.basePlan;
      _adjustmentMessage = pending.originalRequest;
      _adjustmentClarification = text;
      _adjustmentKind = pending.kind;
    } else if (editing) {
      _pendingAdjustment = null;
      _adjustmentBase = _currentPlan;
      _adjustmentMessage = text;
      _adjustmentKind = scheduleEdit
          ? MealPlanAdjustmentKind.schedule
          : MealPlanAdjustmentKind.recipe;
    }
    if (activePlanEditing &&
        !newPlan &&
        _adjustmentBase == null &&
        _localReply == null) {
      _localReply =
          'What would you like to change in this plan? Tell me the meal and the change.';
    }
    if (_adjustmentBase != null) {
      final schedule = _adjustmentKind == MealPlanAdjustmentKind.schedule
          ? resolveMealSchedule(_adjustmentMessage!, _adjustmentBase!,
              clarification: _adjustmentClarification)
          : null;
      final targets = schedule?.targetIds ??
          mealAdjustmentTargets(_adjustmentMessage!, _adjustmentBase!,
              clarification: _adjustmentClarification);
      final semanticSelection = schedule == null &&
          targets.isEmpty &&
          canSelectMealTargetsSemantically(
              _adjustmentMessage!, _adjustmentBase!,
              clarification: _adjustmentClarification);
      if ((targets.isEmpty && !semanticSelection) ||
          (schedule != null && !schedule.ready)) {
        _pendingAdjustment = PendingMealPlanAdjustment(
            basePlan: _adjustmentBase!,
            originalRequest: _adjustmentMessage!,
            kind: _adjustmentKind);
        _localReply =
            schedule?.question ?? 'Which meal would you like me to adjust?';
      } else {
        // The accepted request is frozen in the active snapshot for retries.
        _pendingAdjustment = null;
      }
    }
    if (!kitchenOnly && (choosesFree || newPlan || editing)) {
      _pendingFreePlanRequest = null;
    }
    _planning = _adjustmentBase != null || (mealPlanService != null && newPlan);
    _planDate = DateTime.now();
    _planId = 'preview-${DateTime.now().microsecondsSinceEpoch}-$_id';
    _history = _messages
        .where((message) => !_dismissedTurnIds.contains(message.id))
        .toList();
    _lastPrompt = planningText;
    _messages.add(CoachMessage(id: _id++, role: CoachRole.user, text: text));
    _messages.add(CoachMessage(
        id: _id++,
        role: CoachRole.assistant,
        text: '',
        state: CoachMessageState.pending));
    _start();
    return true;
  }

  void retry() {
    if (_disposed || busy || error == null || _lastPrompt == null) return;
    _replace('', CoachMessageState.pending);
    if (_toolTurn) {
      _startToolTurn();
      return;
    }
    _start();
  }

  bool _sendToolTurn(String text) {
    if (_disposed || busy || text.isEmpty || text.length > 4000) {
      return false;
    }
    if (error != null) dismissFailure();
    planningChoice = null;
    _toolTurn = true;
    _planning = false;
    _pendingAdjustment = null;
    _toolBase = _currentPlan;
    _mealLogExpected = null;
    progressKind = _activityHint(text);
    final requestId = 'turn-${DateTime.now().microsecondsSinceEpoch}-$_id';
    final recent = <Map<String, Object?>>[];
    for (final plan in _recentPlans.reversed.take(3)) {
      final item = {
        'versionId': plan.id,
        'plan': plan.toJson(includeMealIds: true)
      };
      if (jsonEncode([...recent, item]).length > 250000) break;
      recent.add(item);
    }
    _toolRequest = {
      'schemaVersion': 1,
      'requestId': requestId,
      'message': text,
      'currentDate': calendarDate(DateTime.now()),
      'history': coachHistory(
          _messages.where((m) => !_dismissedTurnIds.contains(m.id)).toList()),
      'current': _currentPlan == null
          ? null
          : {
              'versionId': _currentPlan!.id,
              'plan': _currentPlan!.toJson(includeMealIds: true)
            },
      'recentPlans': recent,
      'focusMealIds': List<String>.of(_focusMealIds),
      'fallbackGoals': MealPlanningGoals.temporaryDefaults.toJson(),
      'offerPlanningChoice': true,
    };
    _lastPrompt = text;
    _messages.add(CoachMessage(id: _id++, role: CoachRole.user, text: text));
    _messages.add(CoachMessage(
        id: _id++,
        role: CoachRole.assistant,
        text: '',
        state: CoachMessageState.pending));
    if (isClearNewPlanRequest(text, hasCurrentPlan: _currentPlan != null)) {
      _replace('How would you like me to plan your meals?',
          CoachMessageState.complete);
      planningChoice =
          PlanningChoice(PlanningChoiceKind.mode, _messages.last.id, requestId);
      notifyListeners();
    } else {
      _startToolTurn();
    }
    return true;
  }

  void _startToolTurn() {
    busy = true;
    error = null;
    errorReason = null;
    status = 'Thinking…';
    final request = ++_request;
    _timer = Timer(
        const Duration(seconds: 125),
        () => _fail(request,
            'Coach took too long. Retry this request to check its result.',
            reason: CoachFailureReason.timeout));
    notifyListeners();
    _runToolTurn(request);
  }

  Future<void> _runToolTurn(int request) async {
    try {
      if (mealLog != null && _mealLogExpected == null) {
        final snapshot = await mealLog!.readContext(_toolRequest!);
        if (!_active(request)) return;
        _toolRequest = {..._toolRequest!, ...snapshot.context};
        _mealLogExpected = snapshot.entries;
      }
      final result = await turnService!.run(_toolRequest!, _toolBase);
      if (!_active(request)) return;
      if (result.localChanges case final changes?) {
        await mealLog!.apply(changes, _mealLogExpected!);
      }
      if (!_active(request)) return;
      if (result.kind == CoachTurnKind.planningChoice ||
          result.kind == CoachTurnKind.kitchenEmpty) {
        _replace(result.message, CoachMessageState.complete);
        planningChoice = PlanningChoice(
            result.kind == CoachTurnKind.planningChoice
                ? PlanningChoiceKind.mode
                : PlanningChoiceKind.emptyKitchen,
            _messages.last.id,
            _toolRequest!['requestId'] as String);
        busy = false;
        _timer?.cancel();
        notifyListeners();
        return;
      }
      final hadPlan = _currentPlan != null;
      if (result.planChanged) {
        if (_currentPlan != null) {
          _recentPlans.add(_currentPlan!);
          if (_recentPlans.length > 3) _recentPlans.removeAt(0);
        }
        // Supersede the cards, retaining their completed action explanation as
        // conversation context for subsequent references and follow-ups.
        final previousIndex = _messages
            .indexWhere((m) => m.id == _currentPlanMessageId && m.plan != null);
        if (previousIndex >= 0) {
          final previous = _messages[previousIndex];
          _messages[previousIndex] = CoachMessage(
              id: previous.id,
              role: previous.role,
              text: previous.text,
              state: previous.state,
              loggedMeals: previous.loggedMeals);
        }
        _currentPlan = result.plan;
        _currentPlanMessageId = result.plan == null ? null : _messages.last.id;
      }
      _focusMealIds = List.of(result.focusMealIds);
      _replace(
          result.kind == CoachTurnKind.complete && result.plan != null
              ? _planConfirmation(result, hadPlan)
              : result.message,
          CoachMessageState.complete,
          plan: result.planChanged ? result.plan : null,
          loggedMeals: result.loggedMeals);
      busy = false;
      _timer?.cancel();
      notifyListeners();
    } catch (failure) {
      if (!_active(request)) return;
      if (failure is CoachSessionChanged) {
        _timer?.cancel();
        ++_request;
        _messages.clear();
        _currentPlan = null;
        _currentPlanMessageId = null;
        _recentPlans.clear();
        _focusMealIds = [];
        _toolRequest = null;
        planningChoice = null;
        _toolBase = null;
        _lastPrompt = null;
        _dismissedTurnIds.clear();
        error = null;
        errorReason = null;
        busy = false;
        _messages.add(CoachMessage(
            id: _id++, role: CoachRole.assistant, text: failure.message));
        notifyListeners();
        return;
      }
      _fail(
          request,
          failure is CoachFailure
              ? failure.message
              : 'Coach could not complete the request. Retry to check its result.');
    }
  }

  bool selectPlanningMode(PlanningMode mode) {
    final choice = planningChoice;
    if (_disposed ||
        busy ||
        choice == null ||
        choice.requestId != _toolRequest?['requestId'] ||
        choice.messageId != _messages.last.id ||
        (choice.kind == PlanningChoiceKind.emptyKitchen &&
            mode != PlanningMode.free)) {
      return false;
    }
    planningChoice = null;
    _toolRequest = {
      ..._toolRequest!,
      'planningMode': mode.name,
    }..remove('offerPlanningChoice');
    progressKind = CoachProgressKind.generation;
    _messages.add(CoachMessage(
        id: _id++,
        role: CoachRole.user,
        text: mode == PlanningMode.free ? 'Plan Freely' : 'Use Kitchen Only'));
    _messages.add(CoachMessage(
        id: _id++,
        role: CoachRole.assistant,
        text: '',
        state: CoachMessageState.pending));
    _startToolTurn();
    return true;
  }

  bool cancelPlanningChoice() {
    final choice = planningChoice;
    if (_disposed ||
        busy ||
        choice == null ||
        choice.messageId != _messages.last.id) {
      return false;
    }
    planningChoice = null;
    _replace("Okay, I won't make a meal plan.", CoachMessageState.complete);
    notifyListeners();
    return true;
  }

  void _replace(String text, CoachMessageState state,
      {MealPlanPreview? plan, List<MealPreview> loggedMeals = const []}) {
    final previous = _messages.last;
    _messages[_messages.length - 1] = CoachMessage(
        id: previous.id,
        role: CoachRole.assistant,
        text: text,
        state: state,
        plan: plan,
        loggedMeals: loggedMeals);
  }

  void _start() {
    busy = true;
    error = null;
    errorReason = null;
    status = 'Thinking…';
    _planningRecovery = 0;
    if (_localReply != null) {
      _replace(_localReply!, CoachMessageState.complete);
      busy = false;
      notifyListeners();
      return;
    }
    final request = ++_request;
    _timer = Timer(
        _planning ? planTimeout : timeout,
        () => _fail(
            request,
            _planning
                ? mealPlanFailure(CoachFailureReason.timeout,
                        adjustment: adjusting)
                    .message
                : 'Coach took too long. Please retry.',
            reason: CoachFailureReason.timeout));
    if (_planning) {
      status = scheduling
          ? 'Adjusting your meal times…'
          : adjusting
              ? 'Updating your meal plan…'
              : 'Planning your meals...';
    }
    notifyListeners();
    if (_planning) {
      _generatePlan(request);
    } else {
      _listen(request);
    }
  }

  Future<void> _generatePlan(int request) async {
    for (var attempt = 0; attempt < 3 && _active(request); attempt++) {
      try {
        final plan = await _runPlanAttempt();
        if (!_active(request)) return;
        _currentPlan = plan;
        _pendingAdjustment = null;
        // The plan is a working document: supersede only the old card message.
        // User requests, clarifications and ordinary assistant chat stay intact.
        _messages.removeWhere((message) =>
            message.id == _currentPlanMessageId && message.plan != null);
        _currentPlanMessageId = _messages.last.id;
        _replace(
            'Meal preview: ${plan.meals.map((meal) => meal.name).join(', ')}',
            CoachMessageState.complete,
            plan: plan);
        busy = false;
        _stopPlanningWork();
        notifyListeners();
        return;
      } catch (failure) {
        if (!_active(request)) return;
        if (failure is MealPlanClarification && _adjustmentBase != null) {
          _pendingAdjustment = PendingMealPlanAdjustment(
              basePlan: _adjustmentBase!,
              originalRequest: _adjustmentMessage!,
              kind: _adjustmentKind);
          _replace(failure.question, CoachMessageState.complete);
          busy = false;
          _stopPlanningWork();
          notifyListeners();
          return;
        }
        final safeFailure = failure is TimeoutException
            ? mealPlanFailure(CoachFailureReason.timeout,
                retryable: true, adjustment: adjusting)
            : failure;
        final retryable = safeFailure is CoachFailure && safeFailure.retryable;
        if (!retryable || attempt == 2) {
          _fail(
              request,
              safeFailure is CoachFailure &&
                      safeFailure.reason != CoachFailureReason.unknown
                  ? safeFailure.message
                  : retryable
                      ? _planFailure
                      : failure is CoachFailure
                          ? failure.message
                          : _planFailure,
              reason: safeFailure is CoachFailure
                  ? safeFailure.reason
                  : CoachFailureReason.unknown);
          return;
        }
        _planningRecovery++;
        notifyListeners();
        final ready = Completer<void>();
        _retryReady = ready;
        _retryTimer = Timer(_retryDelays[attempt], () {
          if (!ready.isCompleted) ready.complete();
        });
        await ready.future;
        if (identical(_retryReady, ready)) _retryReady = null;
      }
    }
  }

  Future<MealPlanPreview> _runPlanAttempt() async {
    final result = Completer<MealPlanPreview>();
    final cancellation = MealPlanCancellation();
    _attemptResult = result;
    _attemptCancellation = cancellation;
    _attemptTimer = Timer(planAttemptTimeout, () {
      cancellation.cancel();
      if (!result.isCompleted) {
        result
            .completeError(TimeoutException('Meal planning attempt timed out'));
      }
    });
    // Both handlers belong to this attempt, so a late response cannot complete
    // a later attempt or leave an unhandled asynchronous error after cancel.
    Future<MealPlanPreview>.sync(() {
      if (_adjustmentBase != null) {
        final service = mealPlanAdjustmentService;
        if (service == null) {
          throw const CoachFailure(
              'Meal plan adjustments are not available yet.');
        }
        return service.adjust(_adjustmentBase!, _adjustmentMessage!,
            localId: _planId!,
            clarification: _adjustmentClarification,
            kind: _adjustmentKind,
            cancellation: cancellation);
      }
      // Defaults are synchronous; a future Profile adapter may load asynchronously.
      // Freeze context once per logical generation, including all retries.
      final context = _planningContext ??=
          planningContextProvider.loadMealPlanningContext();
      Future<MealPlanPreview> generate(MealPlanningContext value) {
        if (cancellation.cancelled) {
          throw const CoachFailure('Response stopped. You can retry.');
        }
        return mealPlanService!.generate(_lastPrompt!,
            localId: _planId!,
            currentDate: _planDate!,
            context: value,
            cancellation: cancellation);
      }

      return context is MealPlanningContext
          ? generate(context)
          : context.then(generate);
    }).then((plan) {
      if (!result.isCompleted) result.complete(plan);
    }, onError: (Object error, StackTrace stack) {
      if (!result.isCompleted) result.completeError(error, stack);
    });
    try {
      return await result.future;
    } finally {
      if (identical(_attemptResult, result)) {
        _attemptTimer?.cancel();
        _attemptResult = null;
        _attemptCancellation = null;
      }
    }
  }

  void _stopPlanningWork() {
    _timer?.cancel();
    _attemptTimer?.cancel();
    _retryTimer?.cancel();
    _attemptCancellation?.cancel();
    final result = _attemptResult;
    if (result != null && !result.isCompleted) {
      result.completeError(
          const CoachFailure('Response stopped. You can retry.'));
    }
    final ready = _retryReady;
    if (ready != null && !ready.isCompleted) ready.complete();
    _retryReady = null;
  }

  Future<void> _listen(int request) async {
    try {
      var context = const CoachContext();
      try {
        context = await contextProvider?.load() ?? context;
      } catch (_) {/* Optional context is unavailable. */}
      if (!_active(request)) return;
      _subscription = client.reply(_lastPrompt!, _history, context).listen(
          (event) {
            if (!_active(request)) return;
            switch (event.kind) {
              case CoachEventKind.status:
                if (_messages.last.text.isEmpty) status = event.text;
              case CoachEventKind.delta:
                final text = _messages.last.text + event.text;
                if (text.length > 64000) {
                  _fail(request, 'The answer was too long. Please retry.');
                  return;
                }
                _replace(text, CoachMessageState.pending);
              case CoachEventKind.answer:
                if (event.text.trim().isEmpty || event.text.length > 64000) {
                  _fail(request,
                      'Coach returned an unreadable response. Please retry.');
                  return;
                }
                _replace(event.text, CoachMessageState.complete);
                busy = false;
                _timer?.cancel();
                _subscription?.cancel();
            }
            notifyListeners();
          },
          onError: (Object failure) => _fail(
              request,
              failure is CoachFailure
                  ? failure.message
                  : 'Coach could not answer. Please retry.'),
          onDone: () {
            if (_active(request)) {
              _fail(request, 'The answer was interrupted. Please retry.');
            }
          });
    } catch (_) {
      _fail(request, 'Coach could not connect. Please retry.');
    }
  }

  bool _active(int request) => !_disposed && busy && request == _request;
  void _fail(int request, String message,
      {CoachFailureReason reason = CoachFailureReason.unknown}) {
    if (!_active(request)) return;
    busy = false;
    error = message;
    errorReason = reason;
    _replace(_messages.last.text, CoachMessageState.failed);
    _stopPlanningWork();
    _subscription?.cancel();
    notifyListeners();
  }

  void cancel() {
    if (_disposed) return;
    final hadPending = _pendingAdjustment != null;
    _pendingAdjustment = null;
    _pendingFreePlanRequest = null;
    if (!busy) {
      if (hadPending) notifyListeners();
      return;
    }
    _fail(
        _request,
        _toolTurn
            ? 'Stopped waiting. A food log may still finish; retry this request to check.'
            : 'Response stopped. You can retry.');
    ++_request;
  }

  void dismissFailure() {
    if (busy || _disposed || error == null) return;
    _dismissedTurnIds.addAll(
        _messages.skip(_messages.length - 2).map((message) => message.id));
    error = null;
    errorReason = null;
    _pendingAdjustment = null;
    notifyListeners();
  }

  @override
  void dispose() {
    _pendingAdjustment = null;
    _disposed = true;
    ++_request;
    _stopPlanningWork();
    _subscription?.cancel();
    super.dispose();
  }
}

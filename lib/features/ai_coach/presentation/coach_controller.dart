import 'package:flutter/services.dart';
import 'dart:async';
import 'package:macro_time/features/ai_coach/data/coach_chat_repository.dart';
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
import 'package:macro_time/features/ai_coach/services/background_coach_plans.dart';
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
      this.backgroundPlans,
      this.chatRepository,
      this.mealLog,
      this.mealPlanService,
      this.mealPlanAdjustmentService,
      this.planningContextProvider = const DefaultMealPlanningContextProvider(),
      // Covers the backend's 35s provider deadline, then up to two recoveries.
      // 3 * 40s + 0.9s + 1.8s backoff fits inside the 125s logical deadline.
      this.planAttemptTimeout = const Duration(seconds: 40),
      this.planTimeout = const Duration(seconds: 125),
      this.timeout = const Duration(seconds: 45)}) {
    if (chatRepository == null) {
      _watchPlans();
    } else {
      _historyReady = false;
      addListener(_recordChat);
      unawaited(_loadChats());
    }
  }
  final CoachClient client;

  /// Production uses model-selected tools for every message. The older
  /// injected chat/planning services remain compatible with existing clients.
  final CoachTurnService? turnService;
  final CoachMealLog? mealLog;
  final BackgroundCoachPlans? backgroundPlans;
  StreamSubscription<CoachPlanJob?>? _planJobs;
  CoachPlanJob? _latestPlanJob;
  String? _backgroundId, _seenPlanJob, _finishingBackgroundId, _resettingJob;
  String? _lastResetJob;
  final CoachChatRepository? chatRepository;
  final _chats = <String, CoachChat>{};
  String? _activeChatId, _restoringChatJob, _handledJobId, _savedPlanId;
  bool _historyReady = true;
  bool historyUnavailable = false;
  Future<void> _chatWrites = Future.value();
  CoachChatHistory? _lastQueuedHistory;

  bool get historyReady => _historyReady;
  String? get activeChatId => _activeChatId;
  String? get savedPlanId => _savedPlanId;
  bool get revisingSavedPlan {
    final saved =
        _recentPlans.where((plan) => plan.id == _savedPlanId).firstOrNull;
    if (saved == null || _currentPlan == null) return false;
    return _currentPlan!.meals.any((meal) =>
        meal.loggedEntryId == null &&
        saved.meals.any((original) => original.id == meal.id));
  }

  List<CoachChat> get chats => _chats.values.toList()
    ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));

  Future<void> _loadChats() async {
    try {
      final history = await chatRepository!.load();
      if (_disposed) return;
      _chats.addEntries(history.chats.map((chat) => MapEntry(chat.id, chat)));
      _handledJobId = history.handledJobId;
      _lastQueuedHistory = history;
      if (_chats[history.activeId] case final active?) _activateChat(active);
    } catch (_) {
      if (!_disposed) historyUnavailable = true;
    } finally {
      if (!_disposed) {
        _historyReady = true;
        _watchPlans();
        notifyListeners();
      }
    }
  }

  void _watchPlans() {
    _planJobs =
        backgroundPlans?.watch().listen(_observePlanJob, onError: (Object _) {
      // The subscription reconnects automatically.
    });
  }

  void _recordChat() {
    if (chatRepository == null || !_historyReady || historyUnavailable) return;
    final pendingId = planAccepted ? _backgroundId : null;
    if (_messages.isNotEmpty &&
        (!busy || pendingId != null) &&
        _messages.any((m) => m.role == CoachRole.user)) {
      final id =
          _activeChatId ??= 'chat-${DateTime.now().microsecondsSinceEpoch}';
      final previous = _chats[id];
      final snapshot = List<CoachMessage>.unmodifiable(_messages
          .where((message) => !_dismissedTurnIds.contains(message.id)));
      final choice = planningChoice?.kind.name;
      if (previous == null ||
          !listEquals(previous.messages, snapshot) ||
          !listEquals(previous.recentPlans, _recentPlans) ||
          previous.savedPlanId != _savedPlanId ||
          previous.planningChoice != choice ||
          previous.pendingJobId != pendingId) {
        _chats[id] = CoachChat(
          id: id,
          updatedAt: DateTime.now(),
          messages: snapshot,
          recentPlans: List.unmodifiable(_recentPlans),
          savedPlanId: _savedPlanId,
          pendingJobId: pendingId,
          planningChoice: choice,
          planningPrompt: choice == null ? null : _lastPrompt,
        );
      }
    }
    final next =
        (activeId: _activeChatId, handledJobId: _handledJobId, chats: chats);
    final queued = _lastQueuedHistory;
    if (queued?.activeId == next.activeId &&
        queued?.handledJobId == next.handledJobId &&
        listEquals(queued?.chats, next.chats)) return;
    _lastQueuedHistory = next;
    _chatWrites = _chatWrites.then((_) async {
      try {
        await chatRepository!.save(next);
      } catch (_) {
        if (_disposed) return;
        _lastQueuedHistory = null;
      }
    });
  }

  Future<void> flushChatHistory() => _chatWrites;

  void markPlanSaved(String planId) {
    if (_currentPlan?.id != planId) return;
    _savedPlanId = planId;
    notifyListeners();
  }

  void _activateChat(CoachChat chat) {
    _activeChatId = chat.id;
    _savedPlanId = chat.savedPlanId;
    _messages.addAll(chat.messages);
    _recentPlans.addAll(chat.recentPlans);
    for (final message in chat.messages) {
      if (_id <= message.id) _id = message.id + 1;
      if (message.plan != null) {
        _currentPlan = message.plan;
        _currentPlanMessageId = message.id;
      }
    }
    if (_messages.lastOrNull?.state == CoachMessageState.failed &&
        _messages.length >= 2) {
      _dismissedTurnIds
          .addAll(_messages.skip(_messages.length - 2).map((m) => m.id));
    }
    if (chat.planningChoice case final choice?) {
      _toolTurn = true;
      _lastPrompt = chat.planningPrompt;
      final id = _newToolId();
      _toolRequest = _makeToolRequest(_lastPrompt!, id);
      planningChoice = PlanningChoice(
          PlanningChoiceKind.values.byName(choice), _messages.last.id, id);
    }
    if (chat.pendingJobId case final jobId?) {
      _restoringChatJob = jobId;
      _backgroundId = jobId;
      _planAccepted = true;
      busy = true;
      progressKind = CoachProgressKind.generation;
      _startJobExpiry(const Duration(minutes: 11));
    }
  }

  Timer? _jobExpiry;
  bool _planAccepted = false;
  bool _notificationsEnabled = false;
  bool get backgroundPlanning => busy && _backgroundId != null;
  bool get planAccepted => backgroundPlanning && _planAccepted;
  bool get planNotificationsEnabled => planAccepted && _notificationsEnabled;

  Future<CoachPlanNotification> enablePlanNotifications() =>
      _registerPlanNotification(requestPermission: true);

  Future<CoachPlanNotification> _registerPlanNotification(
      {required bool requestPermission}) async {
    final id = _backgroundId;
    if (id == null || !planAccepted) return CoachPlanNotification.unavailable;
    try {
      final status = await backgroundPlans!
          .registerNotification(id, requestPermission: requestPermission);
      if (status == CoachPlanNotification.enabled &&
          !_disposed &&
          id == _backgroundId) {
        _notificationsEnabled = true;
        notifyListeners();
      }
      return status;
    } catch (_) {
      return CoachPlanNotification.unavailable;
    }
  }

  void _acceptBackgroundPlan() {
    if (_planAccepted) return;
    _planAccepted = true;
    _startJobExpiry(const Duration(minutes: 11));
    notifyListeners();
  }

  void _observePlanJob(CoachPlanJob? job, {bool recoverRunning = false}) {
    if (_disposed ||
        (job != null && (job.id == _lastResetJob || job.id == _handledJobId)) ||
        (_resettingJob != null && (job == null || job.id == _resettingJob)))
      return;
    _latestPlanJob = job;
    if (job == null) {
      if (_seenPlanJob != null || _backgroundId != null) _resetToolSession();
      _seenPlanJob = null;
      return;
    }
    if (_restoringChatJob == job.id) {
      _restoringChatJob = null;
      _restoreBackgroundTurn(job, reuseMessages: true);
    } else if (job.id != _backgroundId) {
      // Restore the last turn on relaunch, but do not insert another device's
      // updates into an unrelated conversation that's already in progress.
      if (_seenPlanJob == job.id || (!recoverRunning && _messages.isNotEmpty)) {
        return;
      }
      _restoreBackgroundTurn(job);
    }
    _seenPlanJob = job.id;
    // A lost start response can race with a committed job. Its document is
    // authoritative, so resume the same bubble if the user is still here.
    if (!busy) {
      error = null;
      errorReason = null;
      busy = true;
      _replace('', CoachMessageState.pending);
    }
    if (job.pending) {
      _acceptBackgroundPlan();
      _startJobExpiry(job.expiresAt.difference(DateTime.now()));
      return;
    }
    _jobExpiry?.cancel();
    if (_finishingBackgroundId == job.id) return;
    if (job.phase == CoachPlanPhase.failed) {
      _backgroundId = null;
      if (chatRepository != null) _handledJobId = job.id;
      _fail(_request,
          job.failure ?? "Coach couldn't finish this meal plan. Try again.");
      return;
    }
    _finishingBackgroundId = job.id;
    unawaited(_finishBackgroundTurn(job, _request));
  }

  Future<void> _finishBackgroundTurn(CoachPlanJob job, int request) async {
    try {
      final result = job.readResult(_toolBase);
      await _applyKitchenEquipment(result);
      if (result.localChanges case final changes?) {
        final target = mealLog;
        final versions = job.expectedVersions;
        if (target == null || versions == null) {
          throw const FormatException('Missing Meal Log context');
        }
        await target.apply(changes, const {},
            expectedVersions: versions, details: _detailsFor(result));
      }
      final answer = await _localCoachAnswer(result, job.message);
      if (_active(request)) {
        _backgroundId = null;
        if (chatRepository != null) _handledJobId = job.id;
        _applyToolResult(result, messageOverride: answer);
      }
    } on StateError catch (error) {
      _fail(
          request,
          error.message == 'Cooking tools changed while Coach was working.'
              ? error.message.toString()
              : 'Meal Log changed while Coach was working. Send the request again to use the latest entries.');
    } catch (_) {
      _fail(request, 'Coach could not apply the result. Please try again.');
    } finally {
      if (_finishingBackgroundId == job.id) _finishingBackgroundId = null;
    }
  }

  Iterable<MealPreview> _detailsFor(CoachTurnResult result) sync* {
    yield* result.loggedMeals;
    yield* result.plan?.meals ?? const [];
  }

  void _startJobExpiry(Duration remaining) {
    _jobExpiry?.cancel();
    final id = _backgroundId;
    _jobExpiry = Timer(remaining, () {
      if (_backgroundId == id) {
        _fail(_request, "Coach couldn't finish this meal plan. Try again.");
      }
    });
  }

  void _restoreBackgroundTurn(CoachPlanJob job, {bool reuseMessages = false}) {
    _jobExpiry?.cancel();
    _toolTurn = true;
    _backgroundId = job.id;
    _planAccepted = false;
    _notificationsEnabled = false;
    final restored = job.basePlan;
    if (_messages.isEmpty && restored != null) {
      _currentPlan = restored;
      _currentPlanMessageId = _id;
      _messages.add(CoachMessage(
        id: _id++,
        role: CoachRole.assistant,
        text: 'Your meal plan',
        state: CoachMessageState.complete,
        plan: restored,
      ));
    }
    _toolBase = _currentPlan;
    _mealLogExpected = null;
    _lastPrompt = job.message;
    _toolRequest = {
      ..._makeToolRequest(job.message, job.id),
      if (job.mode == 'turn')
        'backgroundTurn': true
      else
        'planningMode': job.mode,
    };
    if (job.mode != 'turn') _toolRequest!.remove('offerPlanningChoice');
    if (!reuseMessages ||
        _messages.lastOrNull?.state != CoachMessageState.pending) {
      if (_messages.isNotEmpty &&
          _messages.last.role == CoachRole.assistant &&
          _messages.last.state == CoachMessageState.pending) {
        _messages.removeLast();
      }
      _messages.add(
          CoachMessage(id: _id++, role: CoachRole.user, text: job.message));
      if (job.mode != 'turn') {
        _messages.add(CoachMessage(
            id: _id++,
            role: CoachRole.user,
            text: job.mode == PlanningMode.free.name
                ? 'Plan Freely'
                : 'Use Kitchen Only'));
      }
      _messages.add(CoachMessage(
          id: _id++,
          role: CoachRole.assistant,
          text: '',
          state: CoachMessageState.pending));
    }
    planningChoice = null;
    progressKind = job.mode == 'turn'
        ? _activityHint(job.message)
        : CoachProgressKind.generation;
    error = null;
    errorReason = null;
    busy = true;
    ++_request;
  }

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
              r'\b(?:change|adjust|replace|swap|less|fewer|more|vegetarian|portion|carbs|protein|cook|bake|air fry|roast|grill)\b',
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

  void _rememberCurrentPlan() {
    final previous = _currentPlan;
    if (previous == null) return;
    _recentPlans.add(previous);
    if (_recentPlans.length > 3) _recentPlans.removeAt(0);
  }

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
  bool get blocksScans =>
      planning ||
      backgroundPlanning ||
      (busy && progressKind != CoachProgressKind.conversation);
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
    if (!_historyReady) return false;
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
      if (backgroundPlans != null &&
          _usesBackgroundTurn &&
          _latestPlanJob?.id == _toolRequest?['requestId']) {
        _toolRequest = {
          ..._makeToolRequest(_lastPrompt!, _newToolId()),
          if (_toolRequest!['backgroundTurn'] == true) 'backgroundTurn': true,
          if (_toolRequest!['planningMode'] case final mode?)
            'planningMode': mode,
        };
        if (_toolRequest!['planningMode'] != null)
          _toolRequest!.remove('offerPlanningChoice');
        _mealLogExpected = null;
      }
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
    final last = _messages.lastOrNull;
    final tomorrowReply = last?.role == CoachRole.assistant &&
        (last?.text.endsWith('Did you mean tomorrow?') ?? false) &&
        RegExp(r'^(?:yes(?:,? (?:please|tomorrow))?|tomorrow(?:,? please)?|yeah|yep)[.!]?$',
                caseSensitive: false)
            .hasMatch(text);
    final prompt = tomorrowReply ? 'Plan my meals for tomorrow' : text;
    final newPlan =
        isClearNewPlanRequest(prompt, hasCurrentPlan: _currentPlan != null);
    progressKind =
        newPlan ? CoachProgressKind.generation : _activityHint(prompt);
    final requestId = _newToolId();
    _restoringChatJob = null;
    _backgroundId = null;
    _toolRequest = _makeToolRequest(prompt, requestId);
    if (backgroundPlans != null &&
        mealLog != null &&
        !newPlan &&
        (_currentPlan != null ||
            progressKind != CoachProgressKind.conversation ||
            _couldReplan(text))) {
      _toolRequest!['backgroundTurn'] = true;
    }
    _lastPrompt = prompt;
    _messages.add(CoachMessage(id: _id++, role: CoachRole.user, text: text));
    _messages.add(CoachMessage(
        id: _id++,
        role: CoachRole.assistant,
        text: '',
        state: CoachMessageState.pending));
    if (newPlan && mealLog == null) {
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

  bool _couldReplan(String text) =>
      RegExp(r'\b(?:plan|replan|rework|rebalance|adjust|work around)\b',
              caseSensitive: false)
          .hasMatch(text);

  bool get _usesBackgroundTurn =>
      _toolRequest?['planningMode'] != null ||
      _toolRequest?['backgroundTurn'] == true;

  String _newToolId() => 'turn-${DateTime.now().microsecondsSinceEpoch}-$_id';

  Map<String, Object?> _makeToolRequest(String text, String requestId) {
    final recent = <Map<String, Object?>>[];
    for (final plan in _recentPlans.reversed.take(3)) {
      final item = {
        'versionId': plan.id,
        'plan': plan.toJson(includeMealIds: true)
      };
      if (jsonEncode([...recent, item]).length > 250000) break;
      recent.add(item);
    }
    return {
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
  }

  void _startToolTurn() {
    busy = true;
    error = null;
    errorReason = null;
    status = 'Thinking…';
    final request = ++_request;
    if (backgroundPlans != null && _usesBackgroundTurn) {
      _backgroundId = _toolRequest!['requestId'] as String;
      _planAccepted = false;
      _notificationsEnabled = false;
    } else {
      _timer = Timer(
          const Duration(seconds: 125),
          () => _fail(request,
              'Coach took too long. Retry this request to check its result.',
              reason: CoachFailureReason.timeout));
    }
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
      if (backgroundPlanning) {
        await backgroundPlans!.start(_toolRequest!);
        if (_active(request)) _acceptBackgroundPlan();
        return;
      }
      final result = await turnService!.run(_toolRequest!, _toolBase);
      if (!_active(request)) return;
      await _applyKitchenEquipment(result);
      if (!_active(request)) return;
      if (result.localChanges case final changes?) {
        await mealLog!
            .apply(changes, _mealLogExpected!, details: _detailsFor(result));
      }
      if (!_active(request)) return;
      if (_latestPlanJob case final job?
          when result.planChanged &&
              job.phase == CoachPlanPhase.ready &&
              _toolBase?.id == job.id) {
        unawaited(_retireBackgroundPlan(job.id));
      }
      final answer = await _localCoachAnswer(
          result, _toolRequest?['message'] as String? ?? '');
      if (_active(request)) _applyToolResult(result, messageOverride: answer);
    } catch (failure) {
      if (!_active(request)) return;
      if (failure is CoachSessionChanged) {
        _resetToolSession();
        return;
      }
      if (_latestPlanJob case final CoachPlanJob job
          when failure is CoachPlanAlreadyRunning && job.pending) {
        _observePlanJob(job, recoverRunning: true);
        return;
      }
      _fail(
          request,
          failure is CoachFailure
              ? failure.message
              : 'Coach could not complete the request. Retry to check its result.');
    }
  }

  Future<void> _applyKitchenEquipment(CoachTurnResult result) async {
    if (result.kitchenEquipmentUpdate case final update?) {
      final target = mealLog;
      if (target == null)
        throw const FormatException('Missing cooking tools context');
      await target.applyKitchenEquipment(update.previous, update.next);
    }
  }

  Future<void> _retireBackgroundPlan(String id) async {
    try {
      await backgroundPlans!.retire(id);
    } catch (_) {
      // The user's current draft is already updated locally.
    }
  }

  Future<String?> _localCoachAnswer(
      CoachTurnResult result, String question) async {
    if (!result.canAnswerOnDevice || question.trim().isEmpty) return null;
    const channel = MethodChannel('macrotime/food_vision');
    try {
      final answer = await channel.invokeMethod<String>('answerCoach', {
        'question': question,
      }).timeout(const Duration(seconds: 15));
      return answer?.trim().isNotEmpty == true ? answer!.trim() : null;
    } on Exception {
      return null;
    }
  }

  void _applyToolResult(CoachTurnResult result, {String? messageOverride}) {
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
      _rememberCurrentPlan();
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
        result.kind == CoachTurnKind.complete &&
                result.plan != null &&
                !result.restaurantOrderLogged
            ? _planConfirmation(result, hadPlan)
            : messageOverride ?? result.message,
        CoachMessageState.complete,
        plan: result.planChanged ? result.plan : null,
        loggedMeals: result.loggedMeals);
    busy = false;
    _timer?.cancel();
    notifyListeners();
  }

  bool get canResetChat =>
      !_disposed &&
      _historyReady &&
      _resettingJob == null &&
      (!busy || (planAccepted && _finishingBackgroundId == null));

  Future<bool> resetChat() => _switchChat(null, discard: true);

  Future<bool> newChat() => _switchChat(null);

  Future<bool> openChat(String id) =>
      id == _activeChatId ? Future.value(true) : _switchChat(id);

  Future<bool> deleteChat(String id) async {
    if (id == _activeChatId) return resetChat();
    if (_chats.remove(id) == null) return false;
    notifyListeners();
    await _chatWrites;
    return true;
  }

  Future<bool> _switchChat(String? nextId, {bool discard = false}) async {
    if (!canResetChat || (nextId != null && !_chats.containsKey(nextId)))
      return false;
    final jobId = _backgroundId ?? _latestPlanJob?.id;
    if (jobId != null &&
        backgroundPlans != null &&
        (chatRepository == null || busy || jobId != _handledJobId)) {
      final request = _request;
      _resettingJob = jobId;
      try {
        await backgroundPlans!.retire(jobId);
      } catch (_) {
        return false;
      } finally {
        _resettingJob = null;
      }
      if (_disposed || request != _request) return false;
      _lastResetJob = jobId;
      _handledJobId = jobId;
    }
    _latestPlanJob = null;
    _seenPlanJob = null;
    if (discard) {
      _chats.remove(_activeChatId);
    } else if (busy &&
        _messages.lastOrNull?.state == CoachMessageState.pending) {
      _replace('Meal planning stopped when you switched chats.',
          CoachMessageState.failed);
      busy = false;
      _recordChat();
    }
    _resetToolSession(message: null, notify: false);
    if (_chats[nextId] case final next?) _activateChat(next);
    notifyListeners();
    await _chatWrites;
    return true;
  }

  void _resetToolSession(
      {String? message = 'Your account changed. Start a new Coach request.',
      bool notify = true}) {
    _activeChatId = null;
    _savedPlanId = null;
    _restoringChatJob = null;
    _backgroundId = null;
    _planAccepted = false;
    _jobExpiry?.cancel();
    _timer?.cancel();
    _subscription?.cancel();
    _stopPlanningWork();
    ++_request;
    _messages.clear();
    _history = [];
    _mealLogExpected = null;
    _pendingAdjustment = null;
    _pendingFreePlanRequest = null;
    _planning = false;
    _planningRecovery = 0;
    _adjustmentBase = null;
    _adjustmentMessage = null;
    _adjustmentClarification = null;
    _localReply = null;
    _notificationsEnabled = false;
    _toolTurn = false;
    progressKind = CoachProgressKind.conversation;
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
    if (message != null) {
      _messages.add(
          CoachMessage(id: _id++, role: CoachRole.assistant, text: message));
    }
    if (notify) notifyListeners();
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
      ...(backgroundPlans == null
          ? _toolRequest!
          : _makeToolRequest(_lastPrompt!, _newToolId())),
      'planningMode': mode.name,
    }..remove('offerPlanningChoice');
    if (backgroundPlans != null) _mealLogExpected = null;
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
        _rememberCurrentPlan();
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
    if (_disposed || backgroundPlanning) return;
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
    _planJobs?.cancel();
    _jobExpiry?.cancel();
    ++_request;
    _stopPlanningWork();
    _subscription?.cancel();
    super.dispose();
  }
}

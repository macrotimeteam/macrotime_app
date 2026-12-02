import 'package:macro_time/features/ai_coach/data/coach_chat_repository.dart';
import 'package:macro_time/features/ai_coach/presentation/coach_chat_history_screen.dart';
import 'package:macro_time/features/ai_coach/presentation/meal_details_screen.dart';
import 'package:macro_time/features/ai_coach/services/coach_meal_log.dart';
import 'package:macro_time/features/ai_coach/widgets/meal_preview_card.dart';
import 'package:macro_time/features/ai_coach/widgets/meal_plan_review.dart';
import 'package:macro_time/features/ai_coach/widgets/coach_response_text.dart';
import 'package:macro_time/features/ai_coach/widgets/planning_status.dart';
import 'package:macro_time/features/ai_coach/widgets/animated_coach_status.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:macro_time/core/widgets/meal_planning_activity.dart';
import 'package:macro_time/core/theme/app_colors.dart';
import 'package:macro_time/core/theme/app_fonts.dart';
import 'package:macro_time/features/ai_coach/models/coach_message.dart';
import 'package:macro_time/features/ai_coach/models/coach_progress_kind.dart';
import 'package:macro_time/features/ai_coach/presentation/coach_controller.dart';
import 'package:macro_time/features/ai_coach/services/firebase_coach_client.dart';
import 'package:macro_time/features/ai_coach/services/meal_plan_service.dart';
import 'package:macro_time/features/ai_coach/services/coach_turn_service.dart';
import 'package:macro_time/features/ai_coach/services/background_coach_plans.dart';
import 'package:macro_time/features/grocery/services/plan_grocery_sync.dart';

enum _ChatMenu { newChat, history, reset }

class AiCoachScreen extends StatefulWidget {
  const AiCoachScreen(
      {super.key,
      this.controller,
      this.mealLog,
      this.chatRepository,
      this.active = true,
      this.onOpenCoach,
      this.onPlanSaved,
      this.reviewedPlanDestination});
  final CoachController? controller;
  final CoachMealLog? mealLog;
  final CoachChatRepository? chatRepository;
  final ReviewedMealPlanDestination? reviewedPlanDestination;
  final bool active;
  final VoidCallback? onOpenCoach;
  final ValueChanged<DateTime>? onPlanSaved;
  @override
  State<AiCoachScreen> createState() => _AiCoachScreenState();
}

class _AiCoachScreenState extends State<AiCoachScreen> {
  late final CoachController _coach;
  late final CoachMealLog _mealLog;
  final _input = TextEditingController();
  final _scroll = ScrollController();
  final _inputFocus = FocusNode();
  final _planKeys = <String, GlobalKey>{};
  String? _latestPlan;
  int _scrollEpoch = 0;
  bool _saving = false;
  bool _resetting = false;
  bool _askingNotifications = false;
  bool _wasPlanningInBackground = false;
  bool _dismissedDuringDrag = false;
  int? _dragPointer;
  Offset? _dragOrigin;
  bool _horizontalDrag = false;

  void _startDrag(PointerDownEvent event) {
    if (_dragPointer != null) return;
    _dragPointer = event.pointer;
    _dragOrigin = event.position;
    _dismissedDuringDrag = false;
    _horizontalDrag = false;
  }

  void _observeDrag(PointerMoveEvent event) {
    if (event.pointer != _dragPointer || _dragOrigin == null) return;
    final movement = event.position - _dragOrigin!;
    const threshold = 16.0;
    if (movement.dx.abs() >= threshold &&
        movement.dx.abs() >= movement.dy.abs()) {
      _horizontalDrag = true;
    }
    // Observe raw movement without competing with scrolling or text selection.
    if (_inputFocus.hasFocus &&
        !_dismissedDuringDrag &&
        !_horizontalDrag &&
        movement.dy >= threshold &&
        movement.dy > movement.dx.abs()) {
      _dismissedDuringDrag = true;
      FocusScope.of(context).unfocus();
    }
  }

  void _endDrag(PointerEvent event) {
    if (event.pointer != _dragPointer) return;
    _dragPointer = null;
    _dragOrigin = null;
    _dismissedDuringDrag = false;
    _horizontalDrag = false;
  }

  @override
  void initState() {
    super.initState();
    _mealLog = widget.mealLog ?? CoachMealLog();
    _coach = widget.controller ??
        CoachController(FirebaseCoachClient(),
            turnService: FirebaseCoachTurnService(),
            backgroundPlans: FirebaseBackgroundCoachPlans(),
            chatRepository: widget.chatRepository ?? CoachChatRepository(),
            mealLog: _mealLog);
    _coach.addListener(_updated);
  }

  Future<void> _savePlan() async {
    final plan = _coach.currentPlan;
    if (plan == null || _saving || plan.id == _coach.savedPlanId) return;
    final destination = widget.reviewedPlanDestination ??
        (widget.controller == null ? _mealLog : null);
    if (destination == null) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text(
              'Meal plan saving will be available when Meal Log is connected.')));
      return;
    }
    setState(() => _saving = true);
    try {
      await destination.saveReviewedPlan(plan);
      if (mounted) {
        _coach.markPlanSaved(plan.id);
        final dates = plan.meals
            .where((meal) => meal.loggedEntryId == null)
            .map((meal) => meal.date ?? DateTime.now())
            .toList()
          ..sort();
        widget.onPlanSaved?.call(dates.isEmpty ? DateTime.now() : dates.first);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(destination is CoachMealLog &&
                  destination.updatesGroceryWhenSaving
              ? 'Meal plan saved. Grocery list updated.'
              : 'Meal plan saved to Meal Log.'),
        ));
      }
    } on PlanGrocerySyncFailure {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text(
              'Meal plan saved. Tap Save Meal Plan again to retry Grocery.'),
        ));
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content:
                Text('The meal plan could not be saved. Please try again.')));
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  void didUpdateWidget(covariant AiCoachScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.active && oldWidget.active) {
      _coach.cancel();
      FocusScope.of(context).unfocus();
    }
  }

  void _updatePlanningActivity() {
    final activity = MealPlanningActivity.controller(context);
    if (activity == null || activity.value == _coach.blocksScans) return;
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) activity.value = _coach.blocksScans;
      });
    } else {
      activity.value = _coach.blocksScans;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _updatePlanningActivity();
  }

  void _updated() {
    if (!mounted) return;
    _updatePlanningActivity();
    final plan = _coach.messages.isEmpty ? null : _coach.messages.last.plan;
    final newPlan = plan != null && plan.id != _latestPlan;
    if (newPlan) {
      _latestPlan = plan.id;
      _planKeys.removeWhere((id, _) => id != plan.id);
      if (_wasPlanningInBackground && !widget.active) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || widget.active) return;
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
              content: const Text('Your meal plan is ready.'),
              action: widget.onOpenCoach == null
                  ? null
                  : SnackBarAction(
                      label: 'Open', onPressed: widget.onOpenCoach!)));
        });
      }
    }
    _wasPlanningInBackground = _coach.backgroundPlanning;
    setState(() {});
    final epoch = ++_scrollEpoch;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _positionConversation(epoch, planId: newPlan ? plan.id : null);
    });
  }

  void _positionConversation(int epoch, {String? planId, int layouts = 3}) {
    if (!mounted || !_scroll.hasClients || epoch != _scrollEpoch) return;
    if (_coach.messages.isEmpty) {
      _scroll.jumpTo(0);
      return;
    }
    final anchor = planId == null ? null : _planKeys[planId]?.currentContext;
    if (anchor != null) {
      Scrollable.ensureVisible(anchor);
      return;
    }
    // Lazy list extents can change while a tall plan and the next bubble are
    // measured. Follow the end for a bounded number of layouts, then align a
    // new plan at its heading. A newer response invalidates these callbacks.
    _scroll.jumpTo(_scroll.position.maxScrollExtent);
    if (layouts > 0) {
      WidgetsBinding.instance.addPostFrameCallback((_) =>
          _positionConversation(epoch, planId: planId, layouts: layouts - 1));
      WidgetsBinding.instance.scheduleFrame();
    }
  }

  void _send() {
    if (!_resetting && _coach.send(_input.text)) {
      _input.clear();
    }
  }

  void _clearDraftInput() {
    _input.clear();
    _latestPlan = null;
    _planKeys.clear();
  }

  Future<void> _chatAction(_ChatMenu action) async {
    if (_resetting) return;
    if (action == _ChatMenu.reset) {
      await _resetChat();
      return;
    }
    FocusScope.of(context).unfocus();
    if (action == _ChatMenu.history) {
      final opened = await Navigator.of(context).push<bool>(MaterialPageRoute(
        builder: (_) => CoachChatHistoryScreen(coach: _coach),
      ));
      if (mounted && opened == true) _clearDraftInput();
      return;
    }
    if (_coach.backgroundPlanning && !await confirmLeavingPlan(context)) return;
    if (!mounted) return;
    setState(() => _resetting = true);
    final opened = await _coach.newChat();
    if (!mounted) return;
    setState(() {
      _resetting = false;
      if (opened) _clearDraftInput();
    });
    if (!opened) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not start a new chat. Try again.')),
      );
    }
  }

  Future<void> _resetChat() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Reset chat?'),
        content: const Text(
            'This clears the conversation and its unsaved meal plan.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Reset chat')),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    FocusScope.of(context).unfocus();
    setState(() => _resetting = true);
    final reset = await _coach.resetChat();
    if (!mounted) return;
    setState(() {
      _resetting = false;
      if (reset) _clearDraftInput();
    });
    if (!reset) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not reset chat. Try again.')),
      );
    }
  }

  Future<void> _notifyWhenReady() async {
    setState(() => _askingNotifications = true);
    final status = await _coach.enablePlanNotifications();
    if (!mounted) return;
    setState(() => _askingNotifications = false);
    if (!_coach.backgroundPlanning || status == CoachPlanNotification.enabled) {
      return;
    }
    final message = status == CoachPlanNotification.permissionDenied
        ? 'Allow MacroTime notifications in your device settings, then tap Notify me again.'
        : 'MacroTime couldn’t register for notifications right now. Try again, or return to AI Coach for your plan.';
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  Widget _backgroundPlanStatus() {
    final progress = switch (_coach.progressKind) {
      CoachProgressKind.generation => 'Building your meal plan…',
      CoachProgressKind.adjustment ||
      CoachProgressKind.schedule =>
        'Updating your meal plan…',
      CoachProgressKind.conversation => 'Coach is working…',
    };
    return Semantics(
      liveRegion: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AnimatedCoachStatus(_coach.planAccepted ? progress : 'Starting…'),
          if (_coach.planAccepted) ...[
            const SizedBox(height: 8),
            const Text(
                'This may take a couple of minutes. You can leave and come back here.',
                style: AppFonts.body),
            if (_coach.planNotificationsEnabled)
              const Padding(
                padding: EdgeInsets.only(top: 8),
                child: Text('We’ll notify you when your plan is ready.'),
              )
            else if (FirebaseBackgroundCoachPlans.supportsNotifications)
              TextButton(
                onPressed: _askingNotifications ? null : _notifyWhenReady,
                child: const Text('Notify me'),
              ),
          ],
        ],
      ),
    );
  }

  @override
  void dispose() {
    _coach.removeListener(_updated);
    if (widget.controller == null) {
      _coach.dispose();
    } else {
      _coach.cancel();
    }
    _input.dispose();
    _inputFocus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Widget _chatMenu() => PopupMenuButton<_ChatMenu>(
        tooltip: 'Chat options',
        icon: const Icon(Icons.more_horiz),
        enabled: _coach.historyReady && !_resetting,
        onSelected: _chatAction,
        itemBuilder: (_) => [
          PopupMenuItem(
            value: _ChatMenu.newChat,
            enabled: _coach.canResetChat && !_saving,
            child: const ListTile(
                leading: Icon(Icons.add_comment_outlined),
                title: Text('New chat')),
          ),
          const PopupMenuItem(
            value: _ChatMenu.history,
            child: ListTile(
                leading: Icon(Icons.history), title: Text('Chat history')),
          ),
          if (_coach.messages.isNotEmpty)
            PopupMenuItem(
              value: _ChatMenu.reset,
              enabled: _coach.canResetChat && !_saving,
              child: const ListTile(
                  leading: Icon(Icons.restart_alt), title: Text('Reset chat')),
            ),
        ],
      );

  @override
  Widget build(BuildContext context) {
    return SafeArea(
        child: Column(children: [
      Stack(
        alignment: Alignment.centerRight,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
            child: Row(children: [
              const Icon(Icons.auto_awesome, color: AppColors.pine),
              const SizedBox(width: 12),
              Expanded(
                child: Semantics(
                  header: true,
                  child: const FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Text('AI Coach', style: AppFonts.sectionHeading),
                  ),
                ),
              ),
              if (_coach.chatRepository != null || _coach.messages.isNotEmpty)
                const SizedBox(width: 44),
            ]),
          ),
          if (_coach.chatRepository != null)
            Positioned(right: 16, child: _chatMenu())
          else if (_coach.messages.isNotEmpty)
            Positioned(
              right: 16,
              child: IconButton(
                tooltip: 'Reset chat',
                onPressed: _coach.canResetChat && !_saving && !_resetting
                    ? _resetChat
                    : null,
                icon: const Icon(Icons.restart_alt),
              ),
            ),
        ],
      ),
      Expanded(
          child: Listener(
              behavior: HitTestBehavior.translucent,
              onPointerDown: _startDrag,
              onPointerMove: _observeDrag,
              onPointerUp: _endDrag,
              onPointerCancel: _endDrag,
              child: ListView(
                  controller: _scroll,
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.manual,
                  children: [
                    if (_coach.messages.isEmpty)
                      const Padding(
                          padding:
                              EdgeInsets.symmetric(vertical: 28, horizontal: 8),
                          child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text('How can I help?',
                                    style: AppFonts.sectionHeading),
                                SizedBox(height: 12),
                                Text(
                                    'Ask about nutrition, portions or ideas for your next meal.',
                                    style: AppFonts.body),
                                SizedBox(height: 16),
                                Text(
                                    'Coach uses your signed-in MacroTime session.'),
                              ])),
                    for (final message in _coach.messages) ...[
                      Padding(
                          key: ValueKey(message.id),
                          padding: const EdgeInsets.only(bottom: 16),
                          child: message.plan != null
                              ? MealPlanReview(
                                  key: _planKeys.putIfAbsent(
                                      message.plan!.id, () => GlobalKey()),
                                  plan: message.plan!,
                                  additionalLoggedMeals: message.loggedMeals
                                      .where(message.showsLoggedMealInPlan)
                                      .toList(),
                                  summary: _coach.turnService != null
                                      ? message.text
                                      : null,
                                  onMealSelected: _coach.focusMeal,
                                  saved: message.plan!.id == _coach.savedPlanId,
                                  isRevision: _coach.revisingSavedPlan,
                                  onEditSaved: _coach.busy
                                      ? null
                                      : _inputFocus.requestFocus,
                                  showActions: message.plan!.id ==
                                          _coach.currentPlan?.id &&
                                      message.plan!.meals.any(
                                          (meal) => meal.loggedEntryId == null),
                                  onSave: _coach.busy ||
                                          _saving ||
                                          message.plan!.id == _coach.savedPlanId
                                      ? null
                                      : _savePlan)
                              : Align(
                                  alignment: message.role == CoachRole.user
                                      ? Alignment.centerRight
                                      : Alignment.centerLeft,
                                  child: Container(
                                      constraints:
                                          const BoxConstraints(maxWidth: 560),
                                      padding: const EdgeInsets.all(16),
                                      decoration: BoxDecoration(
                                          color: message.role == CoachRole.user
                                              ? AppColors.pine
                                              : Colors.white,
                                          borderRadius:
                                              BorderRadius.circular(18)),
                                      child:
                                          Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                        if (message.text.isNotEmpty)
                                          if (message.role ==
                                              CoachRole.assistant)
                                            CoachResponseText(message.text)
                                          else
                                            SelectableText(message.text,
                                                style: AppFonts.body.copyWith(
                                                    color: Colors.white)),
                                        if (_coach.planningChoice?.messageId ==
                                            message.id) ...[
                                          const SizedBox(height: 12),
                                          Wrap(
                                              spacing: 8,
                                              runSpacing: 8,
                                              children: [
                                                if (_coach
                                                        .planningChoice!.kind ==
                                                    PlanningChoiceKind.mode)
                                                  OutlinedButton(
                                                      onPressed: () => _coach
                                                          .selectPlanningMode(
                                                              PlanningMode
                                                                  .kitchen),
                                                      child: const Text(
                                                          'Use Kitchen Only')),
                                                FilledButton(
                                                    onPressed: () => _coach
                                                        .selectPlanningMode(
                                                            PlanningMode.free),
                                                    child: const Text(
                                                        'Plan Freely')),
                                                if (_coach
                                                        .planningChoice!.kind ==
                                                    PlanningChoiceKind
                                                        .emptyKitchen)
                                                  TextButton(
                                                      onPressed: _coach
                                                          .cancelPlanningChoice,
                                                      child:
                                                          const Text('Cancel')),
                                              ]),
                                        ],
                                        if (message.state ==
                                            CoachMessageState.pending)
                                          if (_coach.backgroundPlanning)
                                            _backgroundPlanStatus()
                                          else if (_coach.planning ||
                                              _coach.turnService != null)
                                            PlanningStatus(
                                                kind: _coach.turnService != null
                                                    ? _coach.progressKind
                                                    : CoachProgressKind
                                                        .generation,
                                                scheduling: _coach.scheduling,
                                                adjusting: _coach.adjusting,
                                                recovery:
                                                    _coach.planningRecovery)
                                          else
                                            AnimatedCoachStatus(
                                                message.text.isEmpty
                                                    ? _coach.status
                                                    : 'Receiving answer…'),
                                        if (message.role ==
                                                CoachRole.assistant &&
                                            message.state ==
                                                CoachMessageState.failed)
                                          const Text('Response incomplete'),
                                      ])))),
                      for (final meal in message.loggedMeals)
                        if (!message.showsLoggedMealInPlan(meal))
                          MealPreviewCard(
                              meal: meal,
                              onTap: () {
                                FocusScope.of(context).unfocus();
                                Navigator.of(context).push(
                                    MaterialPageRoute<void>(
                                        builder: (_) =>
                                            MealDetailsScreen(meal: meal)));
                              }),
                    ],
                    if (_coach.error != null)
                      Semantics(
                          liveRegion: true,
                          child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(_coach.error!, style: AppFonts.body),
                                Wrap(spacing: 12, children: [
                                  TextButton(
                                      onPressed: _coach.retry,
                                      child: const Text('Retry')),
                                  TextButton(
                                      onPressed: _coach.dismissFailure,
                                      child: const Text('Ask something else')),
                                ]),
                              ])),
                  ]))),
      if (_coach.busy && !_coach.backgroundPlanning)
        TextButton.icon(
            onPressed: _coach.cancel,
            icon: const Icon(Icons.stop_circle_outlined),
            label: const Text('Stop response')),
      Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
            Expanded(
                child: TextField(
                    focusNode: _inputFocus,
                    controller: _input,
                    minLines: 1,
                    maxLines: 4,
                    maxLength: 4000,
                    textInputAction: TextInputAction.send,
                    onSubmitted: (_) => _send(),
                    decoration: InputDecoration(
                        labelText: 'Message Coach',
                        hintText: _coach.turnService != null
                            ? 'Ask a question or change your plan'
                            : _coach.activePlanEditing
                                ? "Tell Coach what you'd like to change"
                                : 'Ask a nutrition question',
                        counterText: '',
                        filled: true,
                        fillColor: Colors.white,
                        border: const OutlineInputBorder(
                            borderRadius:
                                BorderRadius.all(Radius.circular(18)))))),
            const SizedBox(width: 8),
            IconButton.filled(
                tooltip: 'Send message',
                onPressed:
                    !_coach.historyReady || _coach.busy || _coach.error != null
                        ? null
                        : _send,
                icon: const Icon(Icons.arrow_upward)),
          ])),
    ]));
  }
}

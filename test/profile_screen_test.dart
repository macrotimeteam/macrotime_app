import 'package:flutter/cupertino.dart'
    show CupertinoDatePicker, CupertinoPicker;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:macro_time/core/widgets/meal_planning_activity.dart';
import 'package:image_picker/image_picker.dart';
import 'package:macro_time/core/firebase/account_store.dart';
import 'package:macro_time/core/theme/app_theme.dart';
import 'package:macro_time/features/ai_coach/services/coach_meal_log.dart';
import 'package:macro_time/features/meal_log/presentation/meal_log_screen.dart';
import 'package:macro_time/features/meal_log/models/meal_category.dart';
import 'package:macro_time/features/meal_log/repositories/meal_log_repository.dart';
import 'package:macro_time/features/meal_log/repositories/memory_meal_log_storage.dart';
import 'package:macro_time/features/profile/data/daily_tracking_repository.dart';
import 'package:macro_time/features/profile/data/food_data_central.dart';
import 'package:macro_time/features/profile/data/local_profile_repository.dart';
import 'package:macro_time/features/profile/data/schedule_photo_service.dart';
import 'package:macro_time/features/profile/models/daily_tracking.dart';
import 'package:macro_time/features/profile/models/nutrition_goals.dart';
import 'package:macro_time/features/profile/models/nutrition_goal_assessment.dart';
import 'package:macro_time/features/profile/models/schedule_block.dart';
import 'package:macro_time/features/profile/presentation/profile_screen.dart';
import 'package:macro_time/features/profile/presentation/schedules_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/load_app_fonts.dart';

class _FoodProfileStore extends Fake implements AccountStore {
  String? saved;

  @override
  Future<String?> read() async => saved;
}

Future<void> tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> enter(WidgetTester tester, String label, String value) async {
  await tester.enterText(find.widgetWithText(TextField, label), value);
  await tester.pumpAndSettle();
}

Future<void> chooseNumber(WidgetTester tester, String label, int wholeIndex,
    {int? partIndex}) async {
  await tap(tester, find.text(label));
  expect(tester.testTextInput.isVisible, isFalse);
  final wheels = find.byType(CupertinoPicker);
  final whole = tester.widget<CupertinoPicker>(wheels.first);
  whole.scrollController!.jumpToItem(wholeIndex);
  await tester.pumpAndSettle();
  if (partIndex != null) {
    final part = tester.widget<CupertinoPicker>(wheels.last);
    part.scrollController!.jumpToItem(partIndex);
    await tester.pumpAndSettle();
  }
  await tap(tester, find.text('Done'));
}

Future<void> chooseMealPreference(
    WidgetTester tester, MealCategory meal, ScheduleMealTiming choice) async {
  await tap(tester, find.byKey(ValueKey(meal)));
  await tap(tester, find.text(choice.label(meal)).last);
}

Future<DateTime> chooseBirthDate(WidgetTester tester) async {
  await tap(tester, find.text('Select date of birth'));
  expect(tester.testTextInput.isVisible, isFalse);
  final now = DateTime.now();
  final year = now.year - 35;
  final birthday = DateTime(year, now.month,
      now.day.clamp(1, DateUtils.getDaysInMonth(year, now.month)));
  tester
      .widget<CupertinoDatePicker>(find.byType(CupertinoDatePicker))
      .onDateTimeChanged(birthday);
  await tap(tester, find.text('Done'));
  return birthday;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadAppFonts);
  setUpAll(() async {
    await FoodDataCentral.load();
    await FoodDataCentral.loadSearchFoods();
  });
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<void> open(WidgetTester tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      home: const Scaffold(body: ProfileScreen()),
    ));
    await tester.pumpAndSettle();
  }

  testWidgets('Profile opens on starter targets with editing on separate pages',
      (tester) async {
    await LocalProfileRepository().saveNutritionGoals(
      LocalProfileRepository.localUserId,
      NutritionGoals(calories: 1900, protein: 130, carbs: 170, fat: 60),
    );
    await open(tester);
    expect(find.text('Profile'), findsOneWidget);
    expect(find.text('Daily nutrition goals'), findsOneWidget);
    expect(find.text('2,200'), findsOneWidget);
    expect(
        find.text('Temporary targets until you set your own.'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
    expect(find.text('Food Preferences'), findsOneWidget);
    final log = MealLogRepository(MemoryMealLogStorage());
    final context = await CoachMealLog(open: () async => log).readContext({
      'currentDate': '2026-11-30',
      'message': 'Plan my meals for today',
    });
    expect(context.context['fallbackGoals'], NutritionGoals.starter.toMap());
    expect(context.context['localGoals'], isNull);
  });

  testWidgets('guided setup reviews, saves, and reloads shared nutrition goals',
      (tester) async {
    await open(tester);
    final next = find.text('Continue');
    await tap(tester, find.text('Change goals'));
    await tap(tester, next);
    expect(find.text('Choose your date of birth.'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
    await tap(tester, find.text('Ask AI Coach'));
    await enter(tester, 'Ask about this question', 'How is age used?');
    expect(tester.testTextInput.isVisible, isTrue);
    await tap(tester, next);
    expect(tester.testTextInput.isVisible, isFalse);
    final birthDate = await chooseBirthDate(tester);
    await tap(tester, next);
    await tap(tester, find.text('Female equation'));
    await tap(tester, next);
    await tap(tester, find.text('Metric'));
    await chooseNumber(tester, 'Select height', 70);
    await tap(tester, next);
    await chooseNumber(tester, 'Select current weight', 45);
    await tap(tester, next);
    await tap(tester, find.text('Maintain weight'));
    await tap(tester, next);
    await chooseNumber(tester, 'Select workouts', 3);
    await tap(tester, next);
    await tap(tester, find.text('Lightly active'));
    await tap(tester, next);

    expect(find.text('Your answers'), findsOneWidget);
    expect(find.text('2,360'), findsOneWidget);
    final repository = LocalProfileRepository();
    const user = LocalProfileRepository.localUserId;
    expect(await repository.getNutritionGoals(user), isNull);
    await tap(tester, find.text('Save goals'));
    expect(find.text('2,360'), findsOneWidget);
    final answers = await repository.getGoalAssessment(user);
    expect(answers?.birthDate, birthDate);
    expect(answers?.age, 35);
    expect(answers?.weightKg, 75);
    expect(answers?.workoutsPerWeek, 3);
    final goals = (await repository.getNutritionGoals(user))!;
    expect(goals.calories, 2360);
    expect(goals.protein, 148);

    final log = MealLogRepository(MemoryMealLogStorage());
    final coach = CoachMealLog(open: () async => log);
    final snapshot = await coach.readContext({
      'currentDate': '2026-11-30',
      'message': 'Plan my meals today',
    });
    expect(snapshot.context['localGoals'], goals.toMap());

    await tap(tester, find.text('Change goals'));
    final localizations =
        MaterialLocalizations.of(tester.element(find.byType(Scaffold).last));
    expect(
        find.widgetWithText(
            OutlinedButton, localizations.formatFullDate(birthDate)),
        findsOneWidget);

    await tester.pumpWidget(MaterialApp(
      key: UniqueKey(),
      theme: AppTheme.light,
      home: MealLogScreen(
        repository: log,
        initialDate: DateTime(2026, 11, 30),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.text('0/2360'), findsOneWidget);
  });

  testWidgets('US units and target weight use wheels with no keyboard',
      (tester) async {
    await open(tester);
    final next = find.text('Continue');
    await tap(tester, find.text('Change goals'));
    await chooseBirthDate(tester);
    await tap(tester, next);
    await tap(tester, find.text('Female equation'));
    await tap(tester, next);
    await chooseNumber(tester, 'Select height', 2, partIndex: 8);
    expect(find.widgetWithText(OutlinedButton, '5 ft 8 in'), findsOneWidget);
    await tap(tester, next);
    await chooseNumber(tester, 'Select current weight', 99, partIndex: 5);
    expect(find.widgetWithText(OutlinedButton, '165.5 lb'), findsOneWidget);
    await tap(tester, next);
    await tap(tester, find.text('Lose weight'));
    await tap(tester, next);
    await chooseNumber(tester, 'Select target weight', 89, partIndex: 5);
    expect(find.widgetWithText(OutlinedButton, '155.5 lb'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
    expect(tester.testTextInput.isVisible, isFalse);
  });

  testWidgets('food preferences can add and remove searchable chips',
      (tester) async {
    await open(tester);
    await tap(tester, find.text('Food Preferences'));
    await tap(tester, find.text('Allergies'));
    await enter(tester, 'Search or enter a name', 'Peanuts');
    await tap(tester, find.widgetWithText(ListTile, 'Peanuts'));
    expect(find.widgetWithText(InputChip, 'Peanuts'), findsOneWidget);
    await tap(tester, find.byTooltip('Remove Peanuts'));
    expect(find.widgetWithText(InputChip, 'Peanuts'), findsNothing);
    await enter(tester, 'Search or enter a name', 'Sesame');
    await tap(tester, find.widgetWithText(ListTile, 'Sesame'));
    await tap(tester, find.text('Done'));
    await tap(tester, find.text('Save preferences'));
    final saved = await LocalProfileRepository()
        .getFoodProfile(LocalProfileRepository.localUserId);
    expect(saved?.allergies, ['Sesame']);
    expect(saved?.allergiesEstablished, true);
  });

  testWidgets('Profile shows a dislike already saved by Coach', (tester) async {
    final foodStore = _FoodProfileStore();
    final goalsStore = _FoodProfileStore();
    final profile = LocalProfileRepository(
      openAccountStore: (key) =>
          key == 'macrotime_profile_signed-in' ? foodStore : goalsStore,
      syncCoachFoodPreferences: () async {
        foodStore.saved = '{"likes":[],"dislikes":["salmon"]}';
      },
    );
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      home:
          Scaffold(body: ProfileScreen(profile: profile, userId: 'signed-in')),
    ));
    await tester.pumpAndSettle();
    await tap(tester, find.text('Food Preferences'));

    expect(find.widgetWithText(ListTile, 'Foods I dislike'), findsOneWidget);
    expect(find.text('salmon'), findsOneWidget);
  });

  testWidgets('dietary restrictions are selectable and sent to Coach',
      (tester) async {
    await open(tester);
    await tap(tester, find.text('Food Preferences'));
    await tap(tester, find.text('Dietary restrictions'));
    expect(find.byType(TextField), findsNothing);
    await tap(tester, find.widgetWithText(CheckboxListTile, 'Pescatarian'));
    await tap(tester, find.widgetWithText(CheckboxListTile, 'Dairy-free'));
    await tap(tester, find.text('Done'));
    await tap(tester, find.text('Save preferences'));

    final repository = MealLogRepository(MemoryMealLogStorage());
    final coach = CoachMealLog(open: () async => repository);
    final context = await coach.readContext({
      'currentDate': '2026-11-30',
      'message': 'Plan my lunch',
    });
    expect(
        (context.context['localFoodPreferences'] as Map)['dietaryPreferences'],
        ['Pescatarian', 'Dairy-free']);

    await tap(tester, find.text('Food Preferences'));
    await tap(tester, find.text('Dietary restrictions'));
    expect(
        tester
            .widget<CheckboxListTile>(
                find.widgetWithText(CheckboxListTile, 'Pescatarian'))
            .value,
        true);
    await tap(tester,
        find.widgetWithText(CheckboxListTile, 'No dietary restrictions'));
    await tap(tester, find.text('Done'));
    await tap(tester, find.text('Save preferences'));
    final cleared = await coach.readContext({
      'currentDate': '2026-11-30',
      'message': 'Plan my lunch',
    });
    expect(
        (cleared.context['localFoodPreferences'] as Map)['dietaryPreferences'],
        isEmpty);
  });

  testWidgets('daily weight reopens and can be updated without changing goals',
      (tester) async {
    await open(tester);
    await tap(tester, find.text('Weight Log'));
    await enter(tester, 'Weight', '180');
    await tap(tester, find.text('Save weight'));
    expect(find.text('180 lb'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tap(tester, find.text('Weight Log'));
    expect(tester.widget<TextField>(find.byType(TextField)).controller?.text,
        '180');
    await tap(tester, find.text('kg'));
    expect(tester.widget<TextField>(find.byType(TextField)).controller?.text,
        '81.65');
    await enter(tester, 'Weight', '81');
    await tap(tester, find.text('Save weight'));
    final entries = await DailyTrackingRepository.instance.loadWeights();
    expect(entries.values, [81]);
    expect(
        await LocalProfileRepository()
            .getConfirmedNutritionGoals(LocalProfileRepository.localUserId),
        isNull);
  });

  testWidgets('a shift asks whether the user can eat and reaches Coach',
      (tester) async {
    await open(tester);
    await tap(tester, find.text('Schedules'));
    await tap(tester, find.text('Work Schedule'));
    await tap(tester, find.text('Add shift'));
    await tap(tester, find.text('Start time'));
    await tap(tester, find.text('OK'));
    await tap(tester, find.text('End time'));
    await tap(tester, find.text('OK'));
    await tap(tester, find.text('Continue'));
    expect(find.text('Meal preferences'), findsOneWidget);
    expect(find.byKey(const ValueKey(MealCategory.dinner)), findsNothing);
    await chooseMealPreference(
        tester, MealCategory.lunch, ScheduleMealTiming.outside);
    await tap(tester, find.text('Save preferences'));
    expect(find.textContaining('Lunch · I can’t eat during these hours'),
        findsOneWidget);
    final now = DateTime.now();
    final repo = DailyTrackingRepository.instance;
    final previousDay = DateTime(now.year, now.month, now.day - 8);
    final overnight = WorkShift(
        date: previousDay,
        start: 1320,
        end: 360,
        mealAccess: WorkMealAccess.breakOnly,
        breakStart: 60,
        breakEnd: 90);
    await repo.saveShift(overnight);
    final log = MealLogRepository(MemoryMealLogStorage());
    final context = await CoachMealLog(open: () async => log).readContext({
      'currentDate': now.toIso8601String().substring(0, 10),
      'message': 'Plan my meals for today',
    });
    final shifts = context.context['workShifts'] as List;
    expect(shifts.first, overnight.toCoachJson());
    expect(shifts.last, containsPair('mealTiming', {'lunch': 'outside'}));
    expect(context.context.containsKey('weight'), isFalse);
  });

  test('birth date calculates completed years before and on the birthday', () {
    final birthday = DateTime(2000, 12, 1);
    expect(NutritionGoalAssessment.ageOn(birthday, DateTime(2026, 11, 30)), 25);
    expect(NutritionGoalAssessment.ageOn(birthday, DateTime(2026, 12, 1)), 26);
  });

  test('recurrence includes selected weekdays within its local date range', () {
    ScheduleBlock block(ScheduleRepeat repeat, {DateTime? end}) =>
        ScheduleBlock(
          id: 'schedule',
          kind: ScheduleKind.work,
          hours: WorkShift(
              date: DateTime(2026, 11, 30),
              start: 9 * 60,
              end: 17 * 60,
              mealAccess: WorkMealAccess.none),
          repeat: repeat,
          weekdays: const {DateTime.monday, DateTime.friday},
          endDate: end,
        );
    final week = block(ScheduleRepeat.thisWeek);
    expect(week.occurrenceOn(DateTime(2026, 12, 4)), isNotNull);
    expect(week.occurrenceOn(DateTime(2026, 12, 7)), isNull);
    final fortnight = block(ScheduleRepeat.twoWeeks);
    expect(fortnight.occurrenceOn(DateTime(2026, 12, 11)), isNotNull);
    expect(fortnight.occurrenceOn(DateTime(2026, 12, 12)), isNull);
    expect(fortnight.occurrenceOn(DateTime(2026, 12, 14)), isNull);
    final term = block(ScheduleRepeat.weekly, end: DateTime(2027, 1, 8));
    expect(term.occurrenceOn(DateTime(2027, 1, 8)), isNotNull);
    expect(term.occurrenceOn(DateTime(2027, 1, 11)), isNull);
  });

  testWidgets('weekday work shifts persist as one repeating entry',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      home: const ScheduleScreen(kind: ScheduleKind.work),
    ));
    await tester.pumpAndSettle();
    await tap(tester, find.text('Add shift'));
    await tap(tester, find.text('One day'));
    await tap(tester, find.text('For two weeks').last);
    await tap(tester, find.text('Select Monday–Friday'));
    await tap(tester, find.text('Start time'));
    await tap(tester, find.text('OK'));
    await tap(tester, find.text('End time'));
    await tap(tester, find.text('OK'));
    await tap(tester, find.text('Continue'));
    await chooseMealPreference(
        tester, MealCategory.lunch, ScheduleMealTiming.after);
    await tap(tester, find.text('Save preferences'));
    final saved =
        (await DailyTrackingRepository.instance.loadSchedules()).single;
    expect(saved.repeat, ScheduleRepeat.twoWeeks);
    expect(saved.weekdays, {1, 2, 3, 4, 5});
    expect(saved.mealTiming, {MealCategory.lunch: ScheduleMealTiming.after});
  });

  testWidgets('school cards hide old meal choices and save edits directly',
      (tester) async {
    final day = scheduleDay(DateTime.now());
    await DailyTrackingRepository.instance.saveSchedules([
      ScheduleBlock(
        id: 'first',
        kind: ScheduleKind.school,
        label: 'First class',
        hours: WorkShift(
            date: day,
            start: 510,
            end: 585,
            mealAccess: WorkMealAccess.anytime),
        mealTiming: const {MealCategory.breakfast: ScheduleMealTiming.during},
      ),
    ]);
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      home: const ScheduleScreen(kind: ScheduleKind.school),
    ));
    await tester.pumpAndSettle();

    expect(find.text('Meal windows'), findsNothing);
    expect(find.textContaining('Breakfast'), findsNothing);
    await tap(tester, find.text('First class'));
    await tap(tester, find.text('Save class'));
    expect(find.text('Meal preferences'), findsNothing);
    final saved =
        (await DailyTrackingRepository.instance.loadSchedules()).single;
    expect(saved.hours.mealAccess, WorkMealAccess.none);
    expect(saved.mealTiming, isEmpty);
  });

  testWidgets('school photo imports unlock when meal planning finishes',
      (tester) async {
    final planning = ValueNotifier(true);
    addTearDown(planning.dispose);
    await tester.pumpWidget(MealPlanningActivity(
      planning: planning,
      child: const MaterialApp(home: ScheduleScreen(kind: ScheduleKind.school)),
    ));
    await tester.pumpAndSettle();
    final import = find.widgetWithText(OutlinedButton, 'Import photos');
    expect(tester.widget<OutlinedButton>(import).onPressed, isNull);
    expect(find.text(MealPlanningActivity.scansPaused), findsOneWidget);

    planning.value = false;
    await tester.pumpAndSettle();
    expect(tester.widget<OutlinedButton>(import).onPressed, isNotNull);
    expect(find.text(MealPlanningActivity.scansPaused), findsNothing);
  });

  testWidgets('school photos save after date review without meal questions',
      (tester) async {
    final today = scheduleDay(DateTime.now());
    final end = scheduleDay(today, 45);
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      home: ScheduleScreen(
          kind: ScheduleKind.school,
          photos: _SchedulePhotoFake((kind, count) => count == 1
              ? const SchedulePhotoResult(entries: [
                  SchedulePhotoEntry(
                      start: 9 * 60,
                      end: 11 * 60,
                      weekdays: {1, 3},
                      label: 'Chemistry'),
                ])
              : SchedulePhotoResult(endDates: {
                  end
                }, entries: const [
                  SchedulePhotoEntry(
                      start: 12 * 60,
                      end: 13 * 60,
                      weekdays: {2},
                      label: 'Algebra'),
                  SchedulePhotoEntry(
                      start: 9 * 60,
                      end: 11 * 60,
                      weekdays: {3, 5},
                      label: 'Chemistry'),
                ]))),
    ));
    await tester.pumpAndSettle();
    await tap(tester, find.text('Import photos'));
    await tap(tester, find.text('Choose photos'));
    expect(find.text('Review schedule'), findsOneWidget);
    await tap(tester, find.text('Add more photos'));
    await tap(tester, find.text('Choose photos'));
    expect(find.text('Chemistry'), findsOneWidget);
    expect(find.text('Algebra'), findsOneWidget);
    await tap(tester, find.text('Chemistry'));
    expect(find.textContaining('End date'), findsNothing);
    expect(find.text('Meal preferences'), findsNothing);
    await tap(tester, find.text('Done'));
    expect(await DailyTrackingRepository.instance.loadSchedules(), isEmpty);

    await tap(tester, find.text('Continue'));
    expect(find.text('Schedule dates'), findsOneWidget);
    final locale =
        MaterialLocalizations.of(tester.element(find.text('Schedule dates')));
    expect(find.text('Start date · ${locale.formatShortDate(today)}'),
        findsOneWidget);
    expect(
        find.text('End date · ${locale.formatShortDate(end)}'), findsOneWidget);
    expect(find.text('Meal preferences'), findsNothing);

    await tap(tester, find.text('Save schedule'));
    expect(find.text('Meal preferences'), findsNothing);
    final blocks = await DailyTrackingRepository.instance.loadSchedules();
    expect(blocks.map((block) => block.endDate), everyElement(end));
    expect(blocks.map((block) => block.hours.date), everyElement(today));
    expect(
        blocks.map((block) => block.kind), everyElement(ScheduleKind.school));
    final chemistry = blocks.singleWhere((block) => block.label == 'Chemistry');
    expect(chemistry.weekdays, {1, 3, 5});
    expect(blocks.map((block) => block.mealTiming), everyElement(isEmpty));
    expect(blocks.map((block) => block.hours.mealAccess),
        everyElement(WorkMealAccess.none));

    final log = MealLogRepository(MemoryMealLogStorage());
    final coach = await CoachMealLog(open: () async => log).readContext({
      'currentDate': today.toIso8601String().substring(0, 10),
      'message': 'Plan meals around my classes',
    });
    final rows = (coach.context['workShifts'] as List).cast<Map>();
    expect(rows, isNotEmpty);
    expect(
        rows.every((row) =>
            row['kind'] == 'school' &&
            row['mealAccess'] == 'none' &&
            !row.containsKey('mealTiming')),
        isTrue);
  });

  testWidgets(
      'work photo keeps an unknown end date blank and skips meal questions',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      home: ScheduleScreen(
          kind: ScheduleKind.work,
          photos: _SchedulePhotoFake(
              (kind, count) => const SchedulePhotoResult(entries: [
                    SchedulePhotoEntry(
                        start: 14 * 60, end: 16 * 60, weekdays: {2, 4})
                  ]))),
    ));
    await tester.pumpAndSettle();
    await tap(tester, find.text('Import photos'));
    await tap(tester, find.text('Choose photos'));
    await tap(tester, find.text('Continue'));
    expect(find.text('Schedule dates'), findsOneWidget);
    expect(find.text('End date (optional)'), findsOneWidget);
    await tap(tester, find.text('Save schedule'));
    expect(find.text('Meal preferences'), findsNothing);
    final block =
        (await DailyTrackingRepository.instance.loadSchedules()).single;
    expect(block.endDate, isNull);
    expect(block.mealTiming, isEmpty);
  });

  testWidgets('food likes show matching USDA names while typing',
      (tester) async {
    await open(tester);
    await tap(tester, find.text('Food Preferences'));
    await tap(tester, find.text('Foods I like'));
    await tester.enterText(
        find.widgetWithText(TextField, 'Search or enter a name'), 'chicken br');
    await tester.pump();
    expect(find.text('Chicken Breast'), findsOneWidget);
  });

  testWidgets('Profile cooking tools persist and become a Coach constraint',
      (tester) async {
    await open(tester);
    expect(find.text('Search Food Database'), findsNothing);
    await tap(tester, find.text('Cooking tools'));
    await tap(tester, find.text('Air fryer'));
    await tap(tester, find.text('Rice cooker'));
    await tap(tester, find.text('Use only my cooking tools'));
    await tap(tester, find.text('Save cooking tools'));
    final log = MealLogRepository(MemoryMealLogStorage());
    final coach = CoachMealLog(open: () async => log);
    final snapshot = await coach.readContext({
      'currentDate': '2026-11-30',
      'message': 'Plan my meals today',
    });
    expect(snapshot.context['localKitchenEquipment'], {
      'tools': ['Air fryer', 'Rice cooker'],
      'onlyAvailable': true,
    });
    await tap(tester, find.text('Cooking tools'));
    expect(tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value,
        isTrue);
    expect(
        tester
            .widget<FilterChip>(find.widgetWithText(FilterChip, 'Oven'))
            .selected,
        isFalse);
  });

  testWidgets('profile and question page fit a narrow phone at 2x text',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 480);
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await open(tester);
    expect(find.text('Profile'), findsOneWidget);
    await tap(tester, find.text('Change goals'));
    expect(find.text('Set nutrition goals'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Select date of birth'),
      120,
      scrollable: find
          .descendant(
            of: find.byType(ListView),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tap(tester, find.text('Select date of birth'));
    expect(find.byType(CupertinoDatePicker), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

class _SchedulePhotoFake extends SchedulePhotoService {
  _SchedulePhotoFake(this._result);

  final SchedulePhotoResult Function(ScheduleKind, int) _result;
  int _calls = 0;

  @override
  Future<SchedulePhotoResult?> import(
      ScheduleKind kind, ImageSource source) async {
    expect(source, ImageSource.gallery);
    return _result(kind, ++_calls);
  }
}
